from __future__ import annotations

import io
import json
import logging
import re
import secrets
import time
from dataclasses import dataclass, field

import httpx
import numpy as np

from ..policy import Refusal, section
from .usage import Usage

BYTES_PER_SECOND = 32_000
log = logging.getLogger("sayit.stream")


def string(value) -> str:
    # JSON can contain isolated surrogate escapes that are invalid in UTF-8.
    if not isinstance(value, str):
        return ""
    if re.search(r"[\ud800-\udfff]", value):
        raise Refusal("Invalid control message", "invalid_control")
    return value


def hold_ms(payload: dict) -> int | None:
    usage = section(payload.get("usage_meta"))
    value = usage.get("ptt_hold_ms", usage.get("pttHoldMs"))
    if isinstance(value, str) and re.fullmatch(r"[0-9]{1,19}", value):
        value = int(value)
    return value if type(value) is int and 0 <= value < 2**63 else None


def _editor(value) -> dict | None:
    data = section(value)
    selected = string(data.get("selected_text", data.get("selectedText")))
    if (data.get("selection_truncated", data.get("selectionTruncated"))
            or len(selected) > 6000 or "\0" in selected):
        # Never offer to replace a whole selection based on just a prefix.
        return None
    before = string(data.get("text_before", data.get("textBefore"))).replace("\0", "")[-500:]
    after = string(data.get("text_after", data.get("textAfter"))).replace("\0", "")[:300]
    if not (before or selected or after):
        return None
    return {"source": string(data.get("source"))[:64], "text_before": before,
            "selected_text": selected, "text_after": after}


def _elapsed(start: float) -> int:
    return round((time.monotonic() - start) * 1000)


def _failure(exc: Exception) -> Refusal:
    ref = secrets.token_hex(4)
    # Exceptions can embed command arguments, prompts, endpoints or paths.
    log.error("Recognition failed ref=%s kind=%s", ref, type(exc).__name__)
    timeout = isinstance(exc, (TimeoutError, httpx.TimeoutException))
    reason = "Server processing timed out" if timeout else "Internal server error"
    return Refusal(f"{reason} (ref: {ref})", "pipeline_exception")


def _empty_result(text: str) -> bool:
    chars = (c for c in text if c.isalnum())
    next(chars, None)
    return next(chars, None) is None


@dataclass(slots=True)
class Turn:
    source: str
    language: str | None
    words: list[str] | None
    prompt: str
    context: dict | None
    compare: bool
    veto: bool
    defer_cleanup: bool = False
    sid: int | None = None
    start: float = field(default_factory=time.monotonic)
    buffer: io.BytesIO = field(default_factory=io.BytesIO)
    paused: bool = False
    pace_logged: bool = False
    hold: int | None = None

    @classmethod
    def begin(cls, source: str, data: dict):
        demo = source == "web_demo"
        words = data.get("hotwords")
        if not isinstance(words, list) or not all(isinstance(word, str) and string(word) == word for word in words):
            words = None
        prompt = None if demo else data.get("system_prompt")
        if prompt is not None and not isinstance(prompt, str):
            # Keep structured content subject to the same character budget.
            try:
                prompt = json.dumps(prompt, ensure_ascii=False)
            except RecursionError:
                raise Refusal("Invalid control message", "invalid_control") from None
        return cls(source, string(data.get("language")) or None, words, string(prompt),
                   None if demo else _editor(data.get("text_context")),
                   bool(data.get("compare")), bool(data.get("disable_ai")),
                   source == "live" and data.get("defer_cleanup") is True)

    @property
    def duration_ms(self):
        return self.buffer.tell() // 32

    async def _recognize(self, engine, words) -> tuple[dict, int]:
        start = time.monotonic()
        try:
            result = await engine.recognize(self.buffer.getvalue(), self.language, words)
        except Exception as exc:
            # The private backend can be a subprocess or an arbitrary model runtime.
            raise _failure(exc) from None
        return result, _elapsed(start)

    async def _polish(self, polisher, usage: Usage, internal: bool, final: dict) -> int:
        raw = final["asr_text"]
        demo = self.source == "web_demo"
        tokens = 0
        if self.veto or not raw:
            status = "skipped"
        elif polisher is None or not polisher.available(demo):
            status = "unavailable"
        elif await usage.ai_blocked(self.sid, len(self.prompt), internal):
            status = "skipped"
            final["llm_skipped"] = "quota"
        else:
            start = time.monotonic()
            try:
                result = await polisher.clean(raw, demo=demo, prompt=self.prompt, context=self.context, words=self.words)
                tokens = result.get("tokens")
                if not result["text"].strip():
                    raise ValueError("Empty response")
            except Exception as exc:
                status = "failed"
                tokens = getattr(exc, "tokens", tokens)
                final["llm_debug"]["error"] = "CleanupFailed"
                log.warning("Cleanup failed kind=%s", type(exc).__name__)
            else:
                status = "applied"
                final["llm_text"] = result["text"]
                final["llm_debug"] = {"provider": result["provider"], "model": result["model"]}
            final["llm_ms"] = _elapsed(start)
            if type(tokens) is not int or not 0 < tokens < 2**63:
                context = self.context or {}
                tokens = len(raw) + len(self.prompt) + sum(len(context.get(k, "")) for k in ("text_before", "text_after", "selected_text"))
                if status == "applied":
                    tokens += len(final["llm_text"])
        final["ai_status"] = status
        if self.context:
            final["context_applied"] = status == "applied"
            if self.context["selected_text"] and status != "applied" and raw:
                # Older clients insert llm_text directly: a spoken command must
                # never replace the original selection when editing fails.
                final["llm_text"] = self.context["selected_text"]
                final["llm_debug"]["selected_edit_skipped"] = True
        return tokens

    async def process(self, ws, engine, polisher, usage: Usage, internal: bool) -> dict | None:
        size = self.buffer.tell()
        details = {"audio_duration_ms": self.duration_ms, "ptt_hold_ms": self.hold}
        if size % 2:
            raise Refusal("Invalid PCM audio", "invalid_audio")
        if size < 9600:
            await usage.update(self.sid, status="short_audio" if size else "empty_audio", **details)
            return None
        samples = np.frombuffer(self.buffer.getvalue(), dtype="<i2")
        silent = samples.max() < 328 and samples.min() > -328
        duration = round(size / BYTES_PER_SECOND, 2)
        if silent:
            result = {"text": "", "speech_ms": 0}
            elapsed = 0
        else:
            if engine is None:
                raise Refusal("ASR not loaded", "pipeline_error")
            # Once inference starts its cost is incurred even if the caller goes away.
            charge = self.duration_ms * (2 if self.compare else 1)
            await usage.update(self.sid, status="recognizing", charged_ms=charge, **details)
            usage.guard.count("audio", charge)
            result, elapsed = await self._recognize(engine, self.words)
        text = result["text"].strip()
        speech_ms = result.get("speech_ms")
        debug = {"silent": True} if silent else {"speech_ms": speech_ms}
        timing = {"asr_ms": elapsed, "duration_sec": duration, "asr_debug": debug}
        await ws.send_json({"type": "asr", "text": text, **timing})
        final = {"type": "final", "asr_text": text, "llm_text": text, "llm_ms": 0, "llm_debug": {},
                 "asr_engine": result.get("engine", ""), "asr_model": result.get("model", ""),
                 "context_applied": None, "speech_ms": speech_ms, **timing}
        tokens = await self._polish(polisher, usage, internal, final)
        usage.guard.count("tokens", tokens)
        status = "silent_audio" if silent else ("success" if text else "empty_result")
        await usage.update(self.sid, status=status, speech_ms=speech_ms, asr_ms=elapsed,
                           empty=not silent and _empty_result(text),
                           ai_status=final["ai_status"], ai_tokens=tokens,
                           llm_ms=final["llm_ms"], **details)
        if self.compare and not silent:
            comparison, ms = await self._recognize(engine, [])
            final["compare_no_hotwords"] = {"asr_text": comparison["text"], "asr_ms": ms}
        return final
