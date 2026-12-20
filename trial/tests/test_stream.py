from contextlib import closing
import sqlite3

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient
from starlette.websockets import WebSocketDisconnect

from trial.policy import client_ip
from trial.stream import install
from trial.stream_helpers import usage


PATH = "/ws/transcribe"
DEMO = f"{PATH}?client=web_demo"
DEVICE = "sayit-a0ca290d-cd1e-4629-a98f-5944e38ba9fd"
START = {"cmd": "start", "client_meta": {"device_id": DEVICE, "client_version": "0.2.7"}, "source": "live"}
STOP = {"cmd": "stop", "usage_meta": {"ptt_hold_ms": 951}}
PCM = b"\x00\x08\x00\xf8" * 4000  # 500 ms at 16 kHz
ENFORCE = {"mode": "enforce"}


class Speech:
    def __init__(self):
        self.audio = []
        self.text = "private transcript"
        self.error = None

    async def recognize(self, pcm, language, words):
        self.audio.append((pcm, language, words))
        if self.error:
            raise self.error
        return {"text": self.text, "engine": "local", "model": "small", "speech_ms": 333}


class Cleanup:
    def __init__(self):
        self.requests = []
        self.fail = False

    def available(self, demo):
        return True

    async def clean(self, text, **request):
        self.requests.append(request)
        if self.fail:
            raise RuntimeError("sensitive provider response")
        return {"text": text.upper(), "provider": "local", "model": "editor", "tokens": 30}


@pytest.fixture
def service(tmp_path):
    speech, cleanup = Speech(), Cleanup()

    def make(*, guard=None, web=None, telemetry=None, no_ai=False, no_asr=False):
        cfg = {"data_dir": str(tmp_path), "guard": guard or {}, "web_demo": web or {},
               "telemetry": telemetry or {"enabled": False}}
        app = FastAPI()
        install(app, cfg, None if no_asr else speech, None if no_ai else cleanup)
        return TestClient(app, client=("127.0.0.1", 8123))

    return make, speech, cleanup


def complete(ws, start=START, stop=STOP, audio=PCM):
    ws.send_json(start)
    ws.send_bytes(audio)
    ws.send_json(stop)
    caption, final, done = [ws.receive_json() for _ in range(3)]
    assert (caption["type"], final["type"], done["type"]) == ("asr", "final", "done")
    assert caption["text"] == final["asr_text"]
    return final


def refused(ws, code):
    error = ws.receive_json()
    assert error["type"] == "error" and error.get("code") == code
    assert ws.receive_json()["type"] == "done"
    if code == "rejected":
        with pytest.raises(WebSocketDisconnect) as close:
            ws.receive_json()
        assert close.value.code == 4003
    return error["message"]


def test_live_pause_hands_free_hold_and_history(service):
    make, speech, cleanup = service
    with make(guard={"admission": ENFORCE}).websocket_connect(PATH) as ws:
        ready = ws.receive_json()
        assert ready["client"] == "desktop" and ready["capabilities"]["text_context"]
        ws.send_json({**START, "hotwords": ["SayIt"], "language": "auto", "disable_ai": True})
        ws.send_bytes(PCM[:7000])
        ws.send_json({"event": "pause"})
        ws.send_bytes(PCM)
        ws.send_json({"cmd": "resume"})
        ws.send_bytes(PCM[7000:])
        ws.send_json({**STOP, "disable_ai": False})
        assert ws.receive_json()["type"] == "asr"
        assert ws.receive_json()["ai_status"] == "skipped"
        assert ws.receive_json()["type"] == "done"
        assert speech.audio == [(PCM, "auto", ["SayIt"])]
        replay = complete(ws, {**START, "source": "history_reprocess"}, {"cmd": "stop", "disable_ai": True})
        assert replay["llm_text"] == speech.text and not cleanup.requests
        assert complete(ws)["llm_text"] == speech.text.upper()
        # A previous turn's hold duration cannot satisfy this live stop.
        ws.send_json(START)
        ws.send_bytes(b"\x01\x00")
        ws.send_json({"cmd": "stop"})
        refused(ws, "rejected")
        assert len(speech.audio) == 3


@pytest.mark.parametrize("message", [
    {"cmd": "resume"}, {**START, "source": "custom"}, {**START, "client_meta": {}},
    {**START, "client_meta": {"device_id": DEVICE, "client_version": "1.0-beta"}},
])
def test_bad_start_rejected_before_audio(service, message):
    make, speech, _ = service
    with make(guard={"admission": ENFORCE}).websocket_connect(PATH) as ws:
        ws.receive_json()
        ws.send_json(message)
        refused(ws, "rejected")
    assert not speech.audio


def test_browser_cannot_select_the_desktop_lane(service):
    make, _, _ = service
    with make() as client:
        with client.websocket_connect(PATH, headers={'Origin':'https://demo.invalid'}) as ws:
            assert not ws.receive_json()['capabilities']['text_context']
        with client.websocket_connect(PATH, headers={'Origin':'tauri://localhost'}) as ws:
            assert ws.receive_json()['capabilities']['text_context']


def test_origin_and_browser_context_isolation(service):
    make, _, cleanup = service
    origin = "https://demo.invalid"
    guard = {"web_demo": {**ENFORCE, "allowed_origins": [origin + "/"]}, "admission": ENFORCE}
    with make(guard=guard) as client:
        with client.websocket_connect(DEMO) as ws:
            refused(ws, "rejected")
        with client.websocket_connect(DEMO, headers={"Origin": origin}) as ws:
            ready = ws.receive_json()
            assert ready["client"] == "web_demo" and not ready["capabilities"]["text_context"]
            start = {"cmd": "start", "text_context": {"selected_text": "private"}, "system_prompt": "private"}
            result = complete(ws, start, {"cmd": "stop"})
            assert result["context_applied"] is None
            assert cleanup.requests[0]["demo"]
            assert not cleanup.requests[0]["prompt"] and cleanup.requests[0]["context"] is None


def test_web_slots_recovered_on_disconnect_and_duration_refusal(service):
    make, speech, _ = service
    with make(web={"max_concurrency_per_ip": 1, "max_duration_sec": 1}) as client:
        with client.websocket_connect(DEMO) as ws:
            ws.receive_json()
            with client.websocket_connect(DEMO) as other:
                other.receive_json()
                other.send_json(START)
                other.send_json({"cmd": "ping"})
                assert other.receive_json()["type"] == "pong"
                ws.send_json(START)
                assert "同时" in refused(ws, None)
            ws.send_json(START)
            ws.send_bytes(PCM * 3)
            ws.send_json(STOP)
            assert "最长" in refused(ws, None)
            assert not speech.audio
            assert complete(ws)["duration_sec"] == 0.5


def test_selection_safety_and_empty_text(service, caplog):
    make, speech, cleanup = service
    context = {"textBefore": "x" * 600 + "!", "textAfter": "!" + "x" * 400, "selectedText": "old"}
    start = {**START, "text_context": context, "system_prompt": "private prompt"}
    with make().websocket_connect(PATH) as ws:
        ws.receive_json()
        assert complete(ws, start)["context_applied"]
        received = cleanup.requests[0]["context"]
        assert received["text_before"] == "x" * 499 + "!"
        assert received["text_after"] == "!" + "x" * 299
        cleanup.fail = True
        result = complete(ws, start)
        assert result["llm_text"] == "old" and not result["context_applied"]
        result = complete(ws)
        assert result["ai_status"] == "failed" and result["llm_text"] == speech.text
        assert "sensitive provider" not in str(result) + caplog.text
        speech.text = ""
        assert complete(ws)["llm_text"] == ""
        assert len(cleanup.requests) == 3


def test_disabled_engines_report_actual_capabilities(service):
    make, speech, _ = service
    with make(no_ai=True).websocket_connect(PATH) as ws:
        assert not ws.receive_json()["llm"]
        assert complete(ws)["llm_text"] == speech.text
    with make(no_asr=True).websocket_connect(PATH) as ws:
        assert not ws.receive_json()["asr"]
        ws.send_json(START)
        ws.send_bytes(PCM)
        ws.send_json(STOP)
        assert refused(ws, None) == "ASR not loaded"


def test_pace_accumulates_between_live_turns_only(service):
    make, speech, _ = service
    pace = {**ENFORCE, "max_ratio": 0.001, "grace_sec": 0.75}
    with make(guard={"pace": pace}).websocket_connect(PATH) as ws:
        ws.receive_json()
        complete(ws, {**START, "source": "history_reprocess"}, audio=PCM * 3)
        complete(ws)
        ws.send_json(START)
        ws.send_bytes(PCM)
        refused(ws, "rejected")
        assert len(speech.audio) == 2


def test_escaped_quota_and_retry_window(service, monkeypatch):
    make, speech, _ = service
    clock = 10_000_000
    monkeypatch.setattr(usage, "now_ms", lambda: clock)
    guard = {"quota": {**ENFORCE, "device_sessions_per_minute": 1}}
    with make(guard=guard) as client:
        with client.websocket_connect(PATH) as ws:
            ws.receive_json()
            complete(ws)
        with client.websocket_connect(PATH) as ws:
            ws.receive_json()
            clock += 59_000
            ws.send_json(START)
            assert "rate limit" in refused(ws, "quota")
            ws.send_bytes(PCM)
            ws.send_json(STOP)
            assert ws.receive_json()["type"] == "done"
            ws.send_json({"cmd": "resume"})
            refused(ws, "quota")
            clock += 1_000
            complete(ws)
    assert len(speech.audio) == 2


def test_billing_before_asr_and_sanitized_timeout(service, caplog):
    make, speech, _ = service
    speech.error = TimeoutError("private path")
    with make(guard={"quota": {**ENFORCE, "device_minutes": 0.008}}).websocket_connect(PATH) as ws:
        ws.receive_json()
        ws.send_json(START)
        ws.send_bytes(PCM)
        ws.send_json(STOP)
        message = refused(ws, None)
        assert "timed out" in message and "private path" not in message + caplog.text
        ws.send_json(START)
        assert "quota" in refused(ws, "quota")


def test_ai_tokens_and_prompt_limits_never_block_asr(service):
    make, speech, cleanup = service
    guard = {"ai_budget": {**ENFORCE, "max_system_prompt_chars": 4, "device_tokens": 30}}
    with make(guard=guard).websocket_connect(PATH) as ws:
        ws.receive_json()
        assert complete(ws, {**START, "system_prompt": "12345"})["llm_skipped"] == "quota"
        assert complete(ws, {**START, "system_prompt": "1234"})["ai_status"] == "applied"
        result = complete(ws)
        assert result["llm_skipped"] == "quota" and result["llm_text"] == speech.text
        assert len(speech.audio) == 3 and len(cleanup.requests) == 1


def test_demo_global_quota_separate_from_desktop(service):
    make, _, _ = service
    guard = {"quota": {**ENFORCE, "demo_global_sessions_per_hour": 1}}
    with make(guard=guard) as client:
        with client.websocket_connect(DEMO) as ws:
            ws.receive_json()
            complete(ws)
            ws.send_json(START)
            assert "网页体验" in refused(ws, "quota")
        with client.websocket_connect(PATH) as ws:
            ws.receive_json()
            complete(ws)


def test_accounting_survives_restart_without_private_content(service, tmp_path, monkeypatch):
    make, speech, _ = service
    clock = 1_800_000_000_000
    monkeypatch.setattr(usage, "now_ms", lambda: clock)
    guard = {"quota": {**ENFORCE, "device_minutes": 0.008}}
    config = {"enabled": True, "retention_days": 1, "db_path": "events.sqlite3"}
    with make(guard=guard, telemetry=config).websocket_connect(PATH) as ws:
        ws.receive_json()
        complete(ws, {**START, "system_prompt": "private prompt", "text_context": {"text_before": "private editor"}})
    with make(guard=guard, telemetry=config).websocket_connect(PATH) as ws:
        ws.receive_json()
        ws.send_json(START)
        refused(ws, "quota")
    with closing(sqlite3.connect(tmp_path / "events.sqlite3")) as db:
        assert db.execute("SELECT audio_duration_ms,ptt_hold_ms,speech_ms,ai_tokens FROM usage_sessions").fetchall() == [(500, 951, 333, 30)]
        dump = "".join(db.iterdump())
        assert all(value not in dump for value in (DEVICE, "127.0.0.1", speech.text, "private prompt", "private editor"))
        clock += 86_400_001
        with make(guard=guard, telemetry=config).websocket_connect(PATH) as ws:
            ws.receive_json()
            complete(ws)
        assert db.execute("SELECT started_at FROM usage_sessions").fetchall() == [(clock,)]


def test_direct_listener_quota_uses_the_socket_not_the_forwarded_header(service):
    make, _, _ = service
    with make(guard={'quota':{**ENFORCE,'demo_ip_sessions_per_hour':1}}) as client:
        with client.websocket_connect(DEMO,headers={'x-forwarded-for':'192.0.2.1'}) as ws:
            ws.receive_json()
            complete(ws)
        with client.websocket_connect(DEMO,headers={'x-forwarded-for':'192.0.2.2'}) as ws:
            ws.receive_json()
            ws.send_json(START)
            ws.send_json(STOP)
            refused(ws,'quota')


def test_slow_demo_keeps_the_browser_waiting_for_its_final(service,monkeypatch):
    import asyncio
    from threading import Event
    from trial import stream
    make, speech, _ = service
    release = Event()
    monkeypatch.setattr(stream,'_PROGRESS_SECONDS',0.01,raising=False)
    async def blocked(*args):
        await asyncio.to_thread(release.wait,0.5)
        return {'text':'slow take','speech_ms':320}
    speech.recognize=blocked
    with make().websocket_connect(DEMO) as ws:
        ws.receive_json()
        ws.send_json(START)
        ws.send_bytes(PCM)
        ws.send_json(STOP)
        first=ws.receive_json()
        release.set()
        assert first['type']=='processing'
        while (message:=ws.receive_json())['type']=='processing':
            pass
        assert message['type']=='asr'
        assert ws.receive_json()['asr_text']=='slow take'
        assert ws.receive_json()['type']=='done'


def test_internal_admission_and_demo_quota_use_verified_address(service):
    make, _, _ = service
    guard = {"use_real_ip": True, "trusted_proxies": ["127.0.0.1"], "allow_ips": ["192.0.2.5"],
             "admission": ENFORCE, "quota": {**ENFORCE, "demo_ip_sessions_per_hour": 1}}
    outsider = {"x-forwarded-for": "192.0.2.5, 203.0.113.9"}
    with make(guard=guard) as client:
        with client.websocket_connect(PATH, headers=outsider) as ws:
            ws.receive_json()
            ws.send_json({"cmd": "start"})
            refused(ws, "rejected")
        with client.websocket_connect(PATH, headers={"x-forwarded-for": "192.0.2.5"}) as ws:
            ws.receive_json()
            complete(ws, {"cmd": "start"}, {"cmd": "stop"})
        with client.websocket_connect(DEMO, headers=outsider) as ws:
            ws.receive_json()
            complete(ws)
        with client.websocket_connect(DEMO, headers={"x-forwarded-for": "203.0.113.9"}) as ws:
            ws.receive_json()
            ws.send_json(START)
            refused(ws, "quota")


def test_history_compare_bills_both_passes_without_reusing_hotwords(service):
    make, speech, _ = service
    with make(guard={"quota": {**ENFORCE, "nonlive_device_minutes": 0.015}}).websocket_connect(PATH) as ws:
        ws.receive_json()
        start = {**START, "source": "history_reprocess", "hotwords": ["SayIt"], "compare": True}
        result = complete(ws, start)
        assert result["compare_no_hotwords"]["asr_text"] == speech.text
        assert [words for _, _, words in speech.audio] == [["SayIt"], []]
        ws.send_json(start)
        refused(ws, "quota")
        complete(ws)


def test_only_recognized_empty_results_consume_empty_quota(service):
    make, speech, cleanup = service
    speech.text = "嗯。"
    with make(guard={"quota": {**ENFORCE, "device_empty_per_hour": 1}}).websocket_connect(PATH) as ws:
        ws.receive_json()
        ws.send_json(START)
        ws.send_bytes(PCM[:200])
        ws.send_json(STOP)
        assert ws.receive_json()["type"] == "done"
        silent = complete(ws, audio=bytes(len(PCM)))
        assert silent["asr_text"] == "" and not speech.audio and not cleanup.requests
        complete(ws)
        ws.send_json(START)
        refused(ws, "quota")


def test_proxy_chain_does_not_trust_client_supplied_prefix():
    guard = {"use_real_ip": True, "trusted_proxies": ["10.0.0.0/8", "::1"]}
    scope = {"client": ("::ffff:10.0.0.9", 443), "headers": [
        (b"x-forwarded-for", b"192.0.2.3, 203.0.113.6:7788"),
        (b"x-forwarded-for", b"[::1]:444, 10.0.0.2"), (b"x-real-ip", b"192.0.2.4")]}
    assert client_ip(scope, {}) == "10.0.0.9"
    assert client_ip(scope, {"guard": guard}) == "203.0.113.6"
    scope["headers"].append((b"x-forwarded-for", b"invalid"))
    assert client_ip(scope, {"guard": guard}) == "10.0.0.9"
    scope["client"] = ("198.51.100.101", 443)
    assert client_ip(scope, {"guard": guard}) == "198.51.100.101"


def test_deferred_cleanup_needs_explicit_consent_and_respects_limits(service):
    make, speech, cleanup = service
    guard = {"ai_budget": {**ENFORCE, "max_system_prompt_chars": 4}}
    start = {**START, "defer_cleanup": True}
    enable = {**STOP, "disable_ai": False, "system_prompt": "edit"}
    with make(guard=guard).websocket_connect(PATH) as ws:
        assert ws.receive_json()["capabilities"]["deferred_cleanup"]
        assert complete(ws, start, STOP)["ai_status"] == "skipped"
        assert complete(ws, start, {**enable, "disable_ai": True})["ai_status"] == "skipped"
        assert complete(ws, {**start, "disable_ai": True}, enable)["ai_status"] == "skipped"
        assert complete(ws, start, {**enable, "system_prompt": "12345"})["llm_skipped"] == "quota"
        assert complete(ws, start, enable)["llm_text"] == speech.text.upper()
        assert len(cleanup.requests) == 1
        assert cleanup.requests[0]["prompt"] == "edit"
