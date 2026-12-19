"""Coalesce concurrent turns without sharing language or dictionary context."""

import asyncio
from collections import deque
from dataclasses import dataclass

from .audio import chunks, prepare
from .models import FireRed, Qwen, load_vad
from .prompts import hotwords


@dataclass(slots=True)
class _Turn:
    pcm: bytes
    language: str
    words: list[str]
    result: asyncio.Future


class SpeechEngine:
    def __init__(self, cfg: dict, engine: str, default_language: str):
        settings = cfg['asr']
        device = settings.get('device') or 'cuda:0'
        self._model = (Qwen if engine == 'qwen3' else FireRed)(settings, device)
        self._detect = load_vad(cfg.get('vad') or {}, device)
        self._words = hotwords(cfg) if engine == 'qwen3' else []
        self._language = default_language
        guard = settings.get('halluc_guard', 'enforce')
        self._guard = 'off' if guard is False else str(guard).lower()
        self._capacity = max(1, int(settings.get('batch_max_size', 32)))
        self._delay = max(0, int(settings.get('batch_wait_ms', 60))) / 1000
        self._pending = deque()
        self._worker = None
        self._full = asyncio.Event()

    async def recognize(self, pcm: bytes, language: str | None, words: list[str] | None) -> dict:
        if len(pcm) % 2:
            raise ValueError('Incomplete PCM sample')
        future = asyncio.get_running_loop().create_future()
        self._pending.append(_Turn(pcm, self._language if language is None else language,
                                   self._words if words is None else words, future))
        if len(self._pending) >= self._capacity:
            self._full.set()
        if self._worker is None:
            self._worker = asyncio.create_task(self._drain())
        return await future

    async def _drain(self):
        # Serialize SDK access even if the requesting socket was cancelled. The
        # worker exits when idle, so there is no service-lifetime thread to reap.
        try:
            while self._pending:
                if len(self._pending) < self._capacity and self._delay:
                    self._full.clear()
                    try:
                        async with asyncio.timeout(self._delay):
                            await self._full.wait()
                    except TimeoutError:
                        pass
                turns = [self._pending.popleft() for _ in range(min(len(self._pending), self._capacity))]
                live = [turn for turn in turns if not turn.result.cancelled()]
                if not live:
                    continue
                try:
                    replies = await asyncio.to_thread(self._decode, live)
                except Exception:
                    # SDKs have their own error classes. Release every queued
                    # caller, without exposing model errors or the other inputs.
                    replies = [None] * len(live)
                for turn, reply in zip(live, replies, strict=True):
                    if not turn.result.done():
                        if reply is None:
                            turn.result.set_exception(RuntimeError('Speech recognition failed'))
                        else:
                            turn.result.set_result(reply)
        finally:
            self._worker = None

    def _batch(self, segments: list, language: str, context: str) -> list[str | None]:
        try:
            results = self._model.decode(segments, language, context)
            if len(results) != len(segments):
                raise RuntimeError('Incomplete recognition batch')
            return results
        except Exception:
            # No reliable mapping survives a partial SDK response. Decode each
            # segment independently once, preserving its original position.
            if len(segments) == 1:
                return [None]
        return [self._batch([segment], language, context)[0] for segment in segments]

    def _decode(self, turns: list[_Turn]) -> list[dict | None]:
        groups = {}
        clips = []
        fragments = [[] for _ in turns]
        for i, turn in enumerate(turns):
            words = turn.words if self._model.engine == 'qwen3' else []
            clip = prepare(turn.pcm, words, self._detect)
            clips.append(clip)
            if clip is not None:
                group = groups.setdefault((turn.language, clip.context), [])
                group.extend((i, part) for part in chunks(clip.audio, clip.spans) if part.any())

        failed = set()
        width = self._capacity if self._model.engine == 'qwen3' else 1
        for (language, context), group in groups.items():
            for start in range(0, len(group), width):
                batch = group[start:start + width]
                results = self._batch([part for _, part in batch], language, context)
                for (index, _), text in zip(batch, results, strict=True):
                    if text is None:
                        failed.add(index)
                    else:
                        fragments[index].append(text)

        replies = []
        for i, clip in enumerate(clips):
            if i in failed:
                replies.append(None)
                continue
            text = clip.transcript(''.join(fragments[i]), self._guard, self._detect) if clip else ''
            replies.append({'text': text, 'speech_ms': clip.speech_ms if clip else 0,
                            'engine': self._model.engine, 'model': self._model.model})
        return replies
