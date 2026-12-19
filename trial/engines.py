"""Private trial inference boundary. A disabled engine never imports a model SDK."""

import asyncio
import json
import logging
import math
import os
import shutil
from typing import Protocol

from .inference.writing import Polisher as Polisher


class Engine(Protocol):
    async def recognize(self, pcm: bytes, language: str | None, words: list[str] | None) -> dict: ...


class _Command:
    def __init__(self, settings: dict, language: str):
        command = settings.get('command')
        if not isinstance(command, list) or not command or not all(isinstance(arg, str) for arg in command):
            raise ValueError('Expected an ASR argument vector')
        executable = shutil.which(command[0])
        if not executable:
            raise ValueError('ASR executable not found')
        if os.path.basename(executable).lower() in ('sayit-asr', 'sayit-asr.exe'):
            model = os.getenv('SAYIT_SENSEVOICE_GGUF')
            if not model or not os.path.isfile(model):
                raise ValueError('Missing SenseVoice model')
            with open(model, 'rb') as weights:
                if weights.read(4) != b'GGUF':
                    raise ValueError('Not a GGUF model')
        self._argv = [executable, *command[1:]]
        self._language = language
        self._timeout = float(settings.get('timeout_sec', 180))
        if not math.isfinite(self._timeout) or self._timeout <= 0:
            raise ValueError('Invalid command timeout')
        self._slots = asyncio.Semaphore(max(1, int(settings.get('max_concurrency', 1))))

    async def _invoke(self, pcm: bytes, language: str) -> dict:
        proc = await asyncio.create_subprocess_exec(
            *self._argv, '--language', language,
            stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.DEVNULL,
        )
        try:
            async with asyncio.timeout(self._timeout):
                stdout, _ = await proc.communicate(pcm)
        finally:
            if proc.returncode is None:
                proc.kill()
                await proc.wait()
        if proc.returncode or b'\n' in stdout.rstrip(b'\r\n'):
            raise ValueError('Invalid command output')
        data = json.loads(stdout)
        if not isinstance(data, dict) or not all(isinstance(data.get(k), str) for k in ('text', 'model', 'engine')):
            raise ValueError('Invalid command result')
        duration = data.get('speech_ms')
        if duration is not None and (type(duration) is not int or not 0 <= duration < 2**63):
            raise ValueError('Invalid speech duration')
        return {'text': data['text'].strip(), 'model': data['model'], 'engine': data['engine'], 'speech_ms': duration}

    async def recognize(self, pcm: bytes, language: str | None, words: list[str] | None) -> dict:
        if len(pcm) % 2:
            raise ValueError('Incomplete PCM sample')
        async with self._slots:
            try:
                return await self._invoke(pcm, self._language if language is None else language)
            except TimeoutError:
                raise TimeoutError('Speech recognition timed out') from None
            except (ValueError, TypeError, OSError):
                raise RuntimeError('Speech recognition failed') from None


def engine_for(cfg: dict) -> Engine | None:
    settings = cfg.get('asr') or {}
    engine = str(settings.get('engine') or 'off').strip().lower()
    if engine == 'off':
        return None
    language = os.getenv('SAYIT_ASR_LANGUAGE') or settings.get('language') or 'Chinese'
    try:
        if engine == 'command':
            return _Command(settings, language)
        if engine in ('qwen3', 'firered'):
            from .inference.speech import SpeechEngine

            return SpeechEngine(cfg, engine, language)
    except (ImportError, RuntimeError, OSError, ValueError, TypeError, AssertionError) as error:
        logging.getLogger(__name__).warning('ASR unavailable (%s)', type(error).__name__)
        return None
    logging.getLogger(__name__).warning('Unsupported ASR engine')
    return None
