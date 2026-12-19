"""Optional model SDKs. None is imported on the disabled or executable path."""

import logging
from pathlib import Path

import numpy as np

from .audio import RATE, Detector, speech_spans


_LOG = logging.getLogger(__name__)
_ROOT = Path(__file__).resolve().parents[1]


def load_vad(settings: dict, device: str) -> Detector:
    try:
        import torch
        from funasr import AutoModel

        model = AutoModel(model=settings.get('model') or 'fsmn-vad', device=device,
                          max_single_segment_time=int(settings.get('max_single_segment_time', 30000)),
                          disable_update=True, disable_pbar=True)
    except (ImportError, RuntimeError, OSError, ValueError, AssertionError):
        _LOG.warning('Speech detector unavailable; speech duration will be unknown')
        return lambda audio: None

    def detect(audio: np.ndarray):
        try:
            frames = model.generate(input=torch.from_numpy(audio), cache={}, is_final=True)
            return speech_spans(frames[0]['value'], len(audio)) if frames else None
        except (RuntimeError, ValueError, TypeError, IndexError, KeyError, OSError):
            _LOG.warning('Speech detection failed for a clip')
            return None

    return detect


_LANGUAGES = {
    'zh': 'Chinese', 'zh-cn': 'Chinese', '汉语': 'Chinese', '中文': 'Chinese',
    'en': 'English', '英文': 'English', 'ja': 'Japanese', '日文': 'Japanese',
    'yue': 'Cantonese', '粤语': 'Cantonese', 'ko': 'Korean', 'fr': 'French',
    'de': 'German', 'es': 'Spanish', 'it': 'Italian', 'pt': 'Portuguese',
    'ru': 'Russian', 'ar': 'Arabic', 'hi': 'Hindi', 'th': 'Thai', 'vi': 'Vietnamese',
}


def _language(code: str) -> str | None:
    key = code.strip().lower()
    return None if key in ('', 'auto') else _LANGUAGES.get(key, code.strip().capitalize())


class Qwen:
    engine = 'qwen3'

    def __init__(self, settings: dict, device: str):
        from qwen_asr import Qwen3ASRModel

        source = settings.get('model') or 'Qwen/Qwen3-ASR-1.7B'
        self.model = Path(source).name if Path(source).is_dir() else source
        self._asr = None
        if device.startswith('cuda'):
            try:
                self._asr = Qwen3ASRModel.LLM(
                    model=source, max_new_tokens=2048,
                    gpu_memory_utilization=float(settings.get('vllm_gpu_util', 0.5)),
                    max_model_len=int(settings.get('vllm_max_model_len', 16384)),
                )
            except (ImportError, RuntimeError, ValueError, OSError, AssertionError):
                _LOG.warning('vLLM unavailable; loading Qwen with Transformers')
        if self._asr is None:
            import torch

            dtype = torch.float32 if device == 'cpu' else torch.bfloat16
            self._asr = Qwen3ASRModel.from_pretrained(source, dtype=dtype, device_map=device, max_new_tokens=2048)

    def decode(self, segments: list[np.ndarray], language: str, context: str) -> list[str]:
        inputs = [(samples, RATE) for samples in segments]
        results = self._asr.transcribe(audio=inputs if len(inputs) > 1 else inputs[0],
                                       language=_language(language), context=context)
        return [result.text for result in results]


class FireRed:
    engine = 'firered'
    model = 'FireRedASR2-AED'

    def __init__(self, settings: dict, device: str):
        from fireredasr2s.fireredasr2.asr import FireRedAsr2, FireRedAsr2Config

        root = _ROOT / ((settings.get('firered') or {}).get('model_dir') or 'pretrained_models')
        gpu = device.startswith('cuda')
        if gpu:
            import torch
            torch.cuda.set_device(device if ':' in device else 0)
        config = FireRedAsr2Config(use_gpu=gpu, use_half=gpu)
        self._asr = FireRedAsr2.from_pretrained('aed', str(root / self.model), config)
        self._punctuate = None
        punctuation = root / 'FireRedPunc'
        if punctuation.is_dir():
            from fireredasr2s.fireredpunc.punc import FireRedPunc, FireRedPuncConfig

            self._punctuate = FireRedPunc.from_pretrained(str(punctuation), FireRedPuncConfig(use_gpu=gpu))

    def _one(self, audio: np.ndarray) -> str:
        peak = max(audio.max(), -audio.min())
        scale = 0.1 / peak if 0 < peak < 0.1 else 1.0
        samples = (audio * (32768 * scale)).astype(np.int16)
        result = self._asr.transcribe(['speech'], [(RATE, samples)])
        text = (result[0].get('text') or '').strip() if result else ''
        if not text or '<blank>' in text or '<sil>' in text:
            return ''
        if self._punctuate and (items := self._punctuate.process([text])):
            item = items[0]
            return (item.get('punc_text') or text) if isinstance(item, dict) else str(item)
        return text

    def decode(self, segments: list[np.ndarray], language: str, context: str) -> list[str]:
        # AED has neither a language override nor a hotword prompt.
        return [self._one(audio) for audio in segments]
