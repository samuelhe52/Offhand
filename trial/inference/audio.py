"""16 kHz signal preparation shared by the two in-process recognizers."""

import logging
import re
from collections.abc import Callable, Iterable, Iterator
from dataclasses import dataclass
from itertools import pairwise

import numpy as np


RATE = 16_000
Spans = list[tuple[int, int]]
Detector = Callable[[np.ndarray], Spans | None]
_HANN = np.hanning(512).astype(np.float32)
_UNITS = re.compile(r"[\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af]|[a-zA-Z0-9]+(?:[.'’][a-zA-Z0-9]+)*")
_LOG = logging.getLogger(__name__)


def speech_spans(milliseconds: Iterable[tuple[int, int]], samples: int) -> Spans:
    """Clamp and union VAD intervals. Keep sample offsets, not padded chunk lengths."""
    spans = []
    for left, right in sorted(milliseconds):
        start = max(int(left) * 16, 0)
        end = min(int(right) * 16, samples)
        if end <= start:
            continue
        if spans and start <= spans[-1][1]:
            start, previous = spans.pop()
            end = max(end, previous)
        spans.append((start, end))
    return spans


def _duration(spans: Spans | None) -> int | None:
    if spans is None:
        return None
    return sum(end - start for start, end in spans) // 16


def _quiet_cut(audio: np.ndarray, target: int) -> int:
    # Look for the quietest 100 ms close to the target, preferring the center
    # on flat audio. This only examines the search window, not the entire clip.
    step = RATE // 10
    start = target - 5 * RATE
    frames = audio[start:target + 5 * RATE].reshape(-1, step)
    power = np.einsum('ij,ij->i', frames, frames)
    if power.min() == power.max():
        return target
    return start + int(power.argmin()) * step + step // 2


def chunks(audio: np.ndarray, spans: Spans | None) -> Iterator[np.ndarray]:
    """Keep the waveform intact. A missed syllable at a VAD boundary is still audio."""
    if len(audio) <= 60 * RATE:
        if len(audio):
            yield audio
        return
    gaps = [(end + start) // 2 for (_, end), (start, _) in pairwise(spans or ()) if start - end >= RATE]
    pos = 0
    while len(audio) - pos > 60 * RATE:
        remaining = len(audio) - pos
        target = pos + (remaining // 2 if remaining < 90 * RATE else 60 * RATE)
        candidates = (cut for cut in gaps if pos + 10 * RATE <= cut <= min(pos + 100 * RATE, len(audio) - 10 * RATE))
        cut = min(candidates, key=lambda point: abs(point - target), default=None)
        if cut is None:
            if remaining <= 100 * RATE:
                break
            cut = _quiet_cut(audio, target)
        yield audio[pos:cut]
        pos = cut
    if pos < len(audio):
        yield audio[pos:]


def _voice_band(audio: np.ndarray) -> bool:
    if len(audio) < 512:
        return False
    windows = np.lib.stride_tricks.sliding_window_view(audio, 512)
    spectra = np.fft.rfft(windows[::max(256, len(windows) // 200)] * _HANN)
    power = np.abs(spectra) ** 2
    # At 16 kHz each bin spans 31.25 Hz. Speech is concentrated in 85–3400 Hz.
    return power[:, 3:109].sum() > 0.5 * power.sum()


def _pitched(audio: np.ndarray) -> bool:
    """Look for at least half a second of voicing above this clip's noise floor."""
    if len(audio) < RATE // 2:
        return False
    frames = np.lib.stride_tricks.sliding_window_view(audio, 640)[::160]
    level = frames.var(axis=1)
    active = level > 4 * np.percentile(level, 20) + 1e-12
    if active.sum() < 50:
        return False
    count = 0
    for offset in range(0, len(frames), 128):
        block = frames[offset:offset + 128][active[offset:offset + 128]]
        if not len(block):
            continue
        block -= block.mean(axis=1, keepdims=True)
        # Zero padding prevents wraparound in the 40–200 sample pitch lags.
        spectrum = np.fft.rfft(block, n=1024)
        ac = np.fft.irfft(np.abs(spectrum) ** 2)
        count += int((ac[:, 40:201].max(axis=1) > 0.55 * ac[:, 0]).sum())
        if count >= 50:
            return True
    return False


def _recites(text: str, context: str) -> bool:
    if not context:
        return False
    vocabulary = set(context.casefold().split())
    # Match the release's token boundaries. A final ASCII period belongs to
    # the transcript, not the bare hotword a recognizer might hallucinate.
    words = re.findall(r"[^\s。，、？！；：,?!;:]+", text.casefold())
    run = hits = 0
    for word in words:
        if word not in vocabulary:
            run = 0
            continue
        run += 1
        hits += 1
        if run >= 5:
            return True
    return (hits >= 3 and 5 * hits >= 4 * len(words)) or (
        hits > 0 and hits == len(words) and len(' '.join(words)) <= 6
    )


@dataclass(slots=True)
class Clip:
    audio: np.ndarray
    spans: Spans | None
    context: str
    weak: bool

    @property
    def speech_ms(self) -> int | None:
        return _duration(self.spans)

    def _implausible(self, text: str, detect: Detector) -> str | None:
        duration = self.speech_ms
        if duration is None or len(self.audio) >= 30 * RATE:
            return None
        units = sum(1 for _ in _UNITS.finditer(text))
        if not units:
            return None
        if duration == 0:
            # A quiet speaker may only register after gain. This recheck is for
            # the noise guard alone; never add it to the measured speech time.
            rms = np.sqrt(np.dot(self.audio, self.audio) / len(self.audio))
            gained = self.audio * (0.1 / max(float(rms), 1e-9))
            np.clip(gained, -1, 1, out=gained)
            duration = _duration(detect(gained))
            if duration is None:
                return None
            if duration == 0:
                return None if _pitched(self.audio) else 'no_voice'
        if units >= 8 and units * 1000 > duration * 15:
            return 'rate'
        return None

    def transcript(self, raw: str, mode: str, detect: Detector) -> str:
        text = re.sub(r'<\|[^|]*\|>', '', raw).strip()
        if not any(char.isalnum() for char in text):
            return ''
        if (self.weak and len(text) <= 10) or (len(text) <= 2 and len(self.audio) < RATE):
            return ''
        if _recites(text, self.context):
            return ''
        if mode != 'off' and (reason := self._implausible(text, detect)):
            _LOG.info('halluc guard mode=%s reason=%s speech_ms=%s', mode, reason, self.speech_ms)
            if mode != 'log':
                return ''
        return text


def prepare(pcm: bytes, words: list[str], detect: Detector) -> Clip | None:
    if not pcm:
        return None
    audio = np.frombuffer(pcm, dtype='<i2').astype(np.float32)
    audio *= 1 / 32768
    peak = max(audio.max(), -audio.min())
    if not peak or (peak < 0.01 and len(audio) < 1.5 * RATE):
        return None
    spans = detect(audio)
    quiet = peak < 0.02 and np.dot(audio, audio) < len(audio) * 0.002**2
    weak = not spans if spans is not None else quiet or not _voice_band(audio)
    context = '' if weak or quiet else ' '.join(words)
    return Clip(audio, spans, context, weak)
