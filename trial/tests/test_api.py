import asyncio
import io
import json
import sqlite3
import struct
import zipfile
from contextlib import closing

import pytest
from fastapi.testclient import TestClient

from trial.http_api import corrections, diagnostics
from trial.main import create_app


@pytest.fixture
def config(tmp_path):
    return {
        "data_dir": str(tmp_path / "private"),
        "paths": {"releases_dir": str(tmp_path / "public"), "notices_dir": str(tmp_path / "notices")},
        "server": {"cors_origins": ["*"], "body_limits": {"feedback_kib": 1, "asr_corrections_mib": 1}},
        "guard": {"use_real_ip": True, "trusted_proxies": ["127.0.0.1/32"]},
        "asr": {"engine": ""}, "llm": {"desktop": "", "web_demo": ""},
    }


@pytest.fixture
def client(config):
    with TestClient(create_app(config), client=("192.0.2.2", 12345)) as http:
        yield http


def stored(tmp_path, query):
    with closing(sqlite3.connect(tmp_path / "private/submissions/private.sqlite3")) as db:
        return db.execute(query).fetchone()


def wav(ms=120, rate=16000):
    pcm = b"\x01\x00" * (16 * ms)
    fmt = struct.pack("<4sIHHIIHH", b"fmt ", 16, 1, 1, rate, rate * 2, 2, 16)
    # Odd length chunk + pad. Audio is not necessarily at offset 44.
    contents = b"WAVE" + fmt + b"LIST\x03\0\0\0abc\0" + struct.pack("<4sI", b"data", len(pcm)) + pcm
    return struct.pack("<4sI", b"RIFF", len(contents)) + contents


def submit(client, audio=None, **changes):
    fields = {"machine_id": "mine", "correction_id": "corr-0001", "consent_version": "1",
              "work_mode": "server", "original_asr_text": "their", "corrected_text": "there",
              "hotwords": '["there", 0, null]', **changes}
    return client.post("/api/asr-corrections", data=fields,
                       files={"audio": ("../../sample.wav", wav() if audio is None else audio, "audio/wav")})


def test_correction_owner_retry_and_private_withdrawal(client, tmp_path, config):
    result = submit(client)
    assert result.json() == {"correction_id": "corr-0001", "status": "received", "withdraw_days": 30,
                             "duration_ms": 120}
    assert submit(client).json()["status"] == "duplicate"
    duplicate = submit(client, correction_id="corr-0002")
    assert duplicate.status_code == 409 and duplicate.json()["correction_id"] == "corr-0001"
    url = "/api/asr-corrections/corr-0001/withdraw"
    assert client.post(url, json={"machine_id": "someone else"}).status_code == 403
    details, audio = stored(tmp_path, "SELECT details,audio FROM corrections")
    assert audio == wav() and json.loads(details)["hotwords"] == ["there"]
    assert json.loads(details)["consent_version"] == "1"
    with TestClient(create_app(config)) as reopened:
        for _ in range(2):
            assert reopened.post(url, json={"machine_id": "mine"}).json()["status"] == "withdrawn"
    assert stored(tmp_path, "SELECT details,audio,size FROM corrections") == (None, None, 0)
    assert not list(tmp_path.rglob("*.wav"))


@pytest.mark.parametrize(("changes", "code"), [
    ({"audio": wav()[:-1]}, "audio_truncated"),
    ({"audio": wav(rate=8000)}, "audio_bad_params"),
    ({"audio": b""}, "audio_too_short"),
    ({"correction_id": "../../not-here"}, "bad_correction_id"),
    ({"original_asr_text": "a\nb", "corrected_text": "a\r\nb"}, "no_change"),
    ({"work_mode": "local"}, "unsupported_work_mode"),
    ({"corrected_text": "bad\x00text"}, "text_has_control_chars"),
    ({"corrected_text": "x" * 31}, "length_mismatch"),
])
def test_rejected_sample_does_not_reserve_id(client, changes, code):
    error = submit(client, **changes)
    assert error.status_code == 400 and error.json()["error"] == code
    assert submit(client).json()["status"] == "received"


def test_withdrawal_releases_storage_but_not_submission_limit(client, monkeypatch):
    monkeypatch.setattr(corrections, "_STORAGE_LIMIT", len(wav()))
    monkeypatch.setattr(corrections, "_WINDOWS", (("machine", 3600, 1),))
    assert submit(client).status_code == 200
    other = {"machine_id": "other", "correction_id": "corr-0002"}
    assert submit(client, **other).status_code == 507
    response = client.post("/api/asr-corrections/corr-0001/withdraw", json={"machine_id": "mine"})
    assert response.status_code == 200
    assert submit(client, audio=wav(50), correction_id="corr-0003").status_code == 429
    assert submit(client, **other).status_code == 200


def test_feedback_is_opt_in_typed_and_rate_limited(client, tmp_path):
    payload = {"machine_id": "a", "feedback_text": "  why?  ",
               "context": {"cpu_cores": True, "ai_enabled": False, "secret": "irrelevant"},
               "transcript": {"auto_applied_hotwords": ["sample", {}], "text_context": "irrelevant"}}
    assert client.post("/api/feedback", json=[]).status_code == 400
    assert client.post("/api/feedback", content=b'{"machine_id":"\\ud800","feedback_text":"ok"}').status_code == 400
    assert client.post("/api/feedback", json={**payload, "machine_id": 8}).status_code == 400
    for _ in range(3):
        assert client.post("/api/feedback", json=payload).json() == {"ok": True}
    assert client.post("/api/feedback", json=payload).status_code == 429
    data = json.loads(stored(tmp_path, "SELECT details FROM feedback")[0])
    assert data["context"] == {"ai_enabled": False}
    assert data["transcript"] == {"auto_applied_hotwords": ["sample"]}
    assert data["feedback_text"] == "why?"


def package(**files):
    data = io.BytesIO()
    with zipfile.ZipFile(data, "w", compression=zipfile.ZIP_DEFLATED) as archive:
        for name, value in files.items():
            archive.writestr(name, value)
    return data.getvalue()


def report(client, archive, **headers):
    return client.post("/api/diagnostics", headers=headers, files={"diagnostics": ("report.zip", archive)})


def test_diagnostics_token_archive_and_limited_status(client, tmp_path):
    content = package(**{
        "manifest.json": '{"systemInfo":{"platform":"darwin"},"description":"private"}',
        "summary.json": '{"summary":{"errors":2,"warnings":1},"filesScanned":5,"totalTimelineEntries":42}',
        "timeline.json": '[{"module":"recorder","message":"private"}]',
        "images/1.png": b"private",
    })
    header = {"Authorization": "Bearer " + client.app.state.issue_upload_token()}
    accepted = report(client, content, **header)
    assert accepted.json()["index"] == {"errors": 2, "warnings": 1, "files_scanned": 5, "timeline_entries": 42}
    assert report(client, content, **header).status_code == 401
    key = accepted.json()["ticket_id"]
    response = client.get(f"/api/diagnostics/{key}")
    assert response.json()["platform"] == "darwin" and "private" not in response.text
    assert stored(tmp_path, "SELECT archive FROM diagnostics")[0] == content
    assert client.get("/api/diagnostics/not-valid").status_code == 400
    assert client.get("/api/diagnostics/" + "0" * 32).status_code == 404


def test_unsafe_archive_private_and_no_expansion(client, tmp_path, monkeypatch):
    monkeypatch.setattr(diagnostics, "_MAX_EXPANDED", 256)
    for raw in [b"not zip", package(**{"../outside": "text"}), package(**{"logs/app.log": "0" * 257})]:
        rejected = report(client, raw)
        assert rejected.status_code == 400
        info = client.get("/api/diagnostics/" + rejected.json()["ticket_id"]).json()
        assert info["status"] == "invalid" and str(tmp_path) not in info["error"]
    assert stored(tmp_path, "SELECT sum(length(archive)) FROM diagnostics") == (0,)
    assert not (tmp_path / "outside").exists()


def test_diagnostics_rate_ignores_untrusted_forwarding(client):
    for n in range(6):
        result = report(client, package(log="ok"), **{"X-Forwarded-For": f"192.0.2.{n + 1}"})
        assert result.status_code == (200 if n < 5 else 429)


def test_local_updates_only_and_notice_refresh(client, tmp_path):
    releases = tmp_path / "public/win32/x64"
    releases.mkdir(parents=True)
    manifest = releases / "latest.yml"
    manifest.write_text('version: 1.2.3\npath: setup file.exe\nfiles:\n  - url: setup file.exe\n')
    endpoint = "/api/desktop-updates/win32/x64/"
    assert client.get("/api/public/config").json()["download_url"] is None
    installer = releases / "setup file.exe"
    installer.write_bytes(b"synthetic installer")
    info = client.get("/api/public/config").json()
    assert info["download_version"] == "1.2.3"
    assert client.get(info["download_url"]).content == installer.read_bytes()
    data = client.get(endpoint + "manifest").json()
    assert data["files"][0]["download_path"] == endpoint + "setup%20file.exe"
    assert client.get(data["download_path"]).content == installer.read_bytes()
    assert client.get(endpoint + "latest.yml").headers["cache-control"] == "no-store"
    private = tmp_path / "private/submissions/private.sqlite3"
    (releases / "alias.exe").symlink_to(private)
    assert client.get(endpoint + "alias.exe").status_code == 404
    assert client.get(endpoint + "%2E%2E/%2E%2E/%2E%2E/private/submissions/private.sqlite3").status_code == 404
    (tmp_path / "notices").mkdir()
    source = tmp_path / "notices/notice.json"
    source.write_text('{"id":"one"}')
    assert client.get("/api/notice").json() == {"id": "one"}
    source.write_text("{")
    assert client.get("/api/notice").json() == {}


def test_counted_limit_on_chunked_multipart_and_understated_json(client, tmp_path):
    async def send(path, headers, chunks):
        messages = []
        iterator = iter(enumerate(chunks, 1))

        async def receive():
            i, data = next(iterator)
            return {"type": "http.request", "body": data, "more_body": i < len(chunks)}

        async def write(event):
            messages.append(event)

        scope = {"type": "http", "method": "POST", "scheme": "http", "path": path, "query_string": b"",
                 "headers": headers + [(b"origin", b"http://tauri.localhost")], "client": ("192.0.2.7", 80),
                 "http_version": "1.1", "server": ("localhost", 8080)}
        await client.app(scope, receive, write)
        assert messages[0]["status"] == 413
        assert b"access-control-allow-origin" in dict(messages[0]["headers"])
        return json.loads(messages[1]["body"])["error"]

    json_error = asyncio.run(send("/api/feedback", [(b"content-length", b"20")], [
        b'{"machine_id":"a","feedback_text":"ok"}', b" " * 1024,
    ]))
    assert json_error == "payload too large"
    assert stored(tmp_path, "SELECT count(*) FROM feedback") == (0,)
    audio_error = asyncio.run(send("/api/asr-corrections", [(b"content-type", b"multipart/form-data; boundary=x")], [
        b'--x\r\nContent-Disposition: form-data; name="audio"; filename="a.wav"\r\n\r\n',
        *([b"0" * 65536] * 16), b"\r\n--x--\r\n",
    ]))
    assert audio_error == "audio_too_large"
