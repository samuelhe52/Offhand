import asyncio
import sys

import numpy as np
import pytest

from trial.engines import engine_for
from trial.inference.audio import RATE, Clip, chunks, prepare, speech_spans


def test_disabled_or_missing_command_is_not_advertised(tmp_path):
    command = [str(tmp_path / 'missing')]
    for settings in ({}, {'engine': False}, {'engine': 'off', 'command': command},
                     {'engine': 'command', 'command': command}, {'engine': 'command', 'command': 'a | b'}):
        assert engine_for({'asr': settings}) is None


def test_bundled_recognizer_requires_readable_gguf(tmp_path, monkeypatch):
    executable = tmp_path / 'sayit-asr'
    executable.write_text('#!/bin/sh\nexit 1\n', encoding='ascii')
    executable.chmod(0o700)
    cfg = {'asr': {'engine': 'command', 'command': [str(executable)]}}
    monkeypatch.delenv('SAYIT_SENSEVOICE_GGUF', raising=False)
    assert engine_for(cfg) is None
    model = tmp_path / 'speech.gguf'
    monkeypatch.setenv('SAYIT_SENSEVOICE_GGUF', str(model))
    assert engine_for(cfg) is None
    model.write_bytes(b'not the weights')
    assert engine_for(cfg) is None
    model.write_bytes(b'GGUF' + (3).to_bytes(4, 'little'))
    assert engine_for(cfg) is not None


def test_command_streams_binary_pcm_and_language_as_one_argument():
    script = '''
import json, sys
assert sys.argv[1:] == ['fixed arg', '--language', 'en US; echo unexpected']
assert sys.stdin.buffer.read() == bytes.fromhex('0080 0000 ff7f') * 320
print(json.dumps(dict(text='你好', model='local', engine='gguf', speech_ms=50, private='ignored')))
'''
    argv = [sys.executable, '-c', script, 'fixed arg']
    engine = engine_for({'asr': {'engine': 'command', 'command': argv}})
    pcm = bytes.fromhex('0080 0000 ff7f') * 320
    reply = asyncio.run(engine.recognize(pcm, 'en US; echo unexpected', []))
    assert reply == {'text': '你好', 'model': 'local', 'engine': 'gguf', 'speech_ms': 50}


@pytest.mark.parametrize('script', [
    "import sys; sys.exit('private path')",
    "print('private transcript')",
    "print('{\"text\":\"private transcript\"}')",
    "print('{}'); print('{}')",
])
def test_command_never_returns_partial_results_or_stderr(script):
    engine = engine_for({'asr': {'engine': 'command', 'command': [sys.executable, '-c', script]}})
    with pytest.raises(RuntimeError) as exc:
        asyncio.run(engine.recognize(b'\0\0', 'auto', []))
    assert 'private' not in str(exc.value)


def test_overlapping_turns_do_not_share_dictionary_or_failure(monkeypatch, tmp_path):
    from trial.inference import speech

    (tmp_path / 'hotwords.txt').write_text('# household vocabulary\nSimone\n', encoding='utf-8')
    monkeypatch.setenv('SAYIT_ASR_LANGUAGE', 'English')

    class Decoder:
        engine = 'qwen3'
        model = 'local'

        def decode(self, segments, language, context):
            if language == 'bad':
                raise ValueError('invalid language')
            result = {('English', 'Simone'): 'Call Simone', ('English', ''): 'Call someone',
                      ('en', 'Simon'): 'Call Simon'}[language, context]
            return [result for _ in segments]

    monkeypatch.setattr(speech, 'Qwen', lambda settings, device: Decoder())
    monkeypatch.setattr(speech, 'load_vad', lambda settings, device: lambda samples: [(0, RATE)])
    cfg = {'asr': {'engine': 'qwen3', 'batch_max_size': 4}, 'paths': {'prompt_dir': tmp_path}}
    engine = engine_for(cfg)
    pcm = (4000 * np.sin(np.arange(RATE) * 0.1)).astype('<i2').tobytes()

    async def run():
        return await asyncio.gather(
            engine.recognize(pcm, None, None),
            engine.recognize(pcm, 'bad', []),
            engine.recognize(pcm, None, []),
            engine.recognize(pcm, 'en', ['Simon']),
            return_exceptions=True,
        )

    default, rejected, unbiased, personal = asyncio.run(run())
    assert isinstance(rejected, RuntimeError)
    assert [item['text'] for item in (default, unbiased, personal)] == ['Call Simone', 'Call someone', 'Call Simon']
    assert personal['speech_ms'] == 1000


@pytest.mark.parametrize('incomplete', [True, False])
def test_batch_recovery_keeps_only_complete_individual_transcripts(monkeypatch, incomplete):
    from trial.inference import speech

    class Decoder:
        engine = 'qwen3'
        model = 'local'

        def decode(self, segments, language, context):
            if len(segments) > 1:
                if incomplete:
                    return ['wrong turn']
                raise RuntimeError('batch failed')
            marker = round(float(segments[0][0]) * 32768)
            if marker == 2000:
                raise RuntimeError('single failure')
            return [{1000: 'first speaker', 3000: 'last speaker'}[marker]]

    monkeypatch.setattr(speech, 'Qwen', lambda settings, device: Decoder())
    monkeypatch.setattr(speech, 'load_vad', lambda settings, device: lambda samples: [(0, RATE)])
    engine = engine_for({'asr': {'engine': 'qwen3', 'batch_max_size': 3}})

    async def run():
        return await asyncio.gather(*(
            engine.recognize(np.full(RATE, level, dtype='<i2').tobytes(), 'en', [])
            for level in (1000, 2000, 3000)
        ), return_exceptions=True)

    first, failed, last = asyncio.run(run())
    assert first['text'] == 'first speaker'
    assert isinstance(failed, RuntimeError)
    assert last['text'] == 'last speaker'


def test_pause_splitting_preserves_audio_without_inflating_speech_time():
    waveform = np.arange(80 * RATE + 3, dtype=np.float32)
    spans = speech_spans([(39_000, 40_000), (-100, 500), (39_500, 40_500), (43_500, 45_000),
                          (79_500, 82_000)], len(waveform))
    assert Clip(waveform, spans, '', False).speech_ms == 4000
    parts = list(chunks(waveform, spans))
    assert len(parts[0]) == 42 * RATE
    assert all(np.shares_memory(waveform, part) for part in parts)
    np.testing.assert_array_equal(np.concatenate(parts), waveform)


def test_unavailable_vad_keeps_long_audio_bounded_and_speech_unknown():
    waveform = np.ones(121 * RATE, dtype=np.float32)
    waveform[57 * RATE:58 * RATE] = 0
    pieces = list(chunks(waveform, None))
    assert 57 * RATE < len(pieces[0]) < 58 * RATE
    assert max(map(len, pieces)) <= 100 * RATE
    assert sum(map(len, pieces)) == len(waveform)
    assert Clip(waveform, None, '', False).speech_ms is None


def test_hotword_bias_and_noise_filter_are_based_on_signal():
    pcm = (3000 * np.sin(np.arange(2 * RATE) * (2 * np.pi * 160 / RATE))).astype('<i2').tobytes()
    words = ['SayIt', 'SQLite', 'Codex', 'Claude', 'OpenAI']
    clip = prepare(pcm, words, lambda audio: [(0, RATE)])
    assert clip.context == ' '.join(words)
    for single in ('Codex.', 'Claude.'):
        assert clip.transcript(single,'enforce',None)==single
    assert clip.transcript('SayIt、SQLite、Codex，Claude，OpenAI。', 'off', None) == ''
    assert clip.transcript('<|zh|>用 SayIt 输入文字。', 'enforce', None) == '用 SayIt 输入文字。'
    click = np.zeros(RATE, dtype='<i2')
    click[400] = 15000
    weak = prepare(click.tobytes(), words, lambda audio: [])
    assert weak.context == ''
    assert weak.transcript('谢谢收看。', 'enforce', None) == ''
    assert weak.transcript('香蕉是一种美味又健康的水果。', 'enforce', lambda audio: []) == ''


def test_guard_distinguishes_quiet_speech_from_impossible_rate(caplog):
    clip = Clip(np.full(RATE * 3, 0.001, dtype=np.float32), [], '', True)
    text = 'one two three four five six seven eight nine'

    def recovered(audio):
        assert audio.max() > 0.09
        return [(0, 2 * RATE)]

    assert clip.transcript(text, 'enforce', recovered) == text
    assert clip.speech_ms == 0
    assert clip.transcript(text, 'enforce', lambda _: None) == text
    clip.spans = [(0, RATE // 3)]
    assert clip.transcript(text, 'enforce', None) == ''
    with caplog.at_level('INFO'):
        assert clip.transcript(text, 'log', None) == text
    assert 'reason=rate' in caplog.text and text not in caplog.text
