import hashlib
import json
import re
import struct
import time
from typing import BinaryIO

from starlette.datastructures import FormData, UploadFile

from .storage import Rejection, Store, identity, store_bytes

_AUDIO_LIMIT = 10 * 1024**2
_STORAGE_LIMIT = 5 * 1024**3
_WINDOWS = (("machine", 3600, 10), ("machine", 86400, 30), ("ip", 86400, 60))
_INVALID_TEXT = re.compile(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]")


def _check_id(value: str):
    if not re.fullmatch(r"[A-Za-z0-9_-]{8,64}", value):
        raise Rejection(400, "bad_correction_id", message="Invalid correction id")


def _owner(value) -> bytes:
    if not isinstance(value, str) or not 1 <= len(value.strip()) <= 128:
        raise Rejection(400, "machine_id_required", message="machine_id is required")
    return identity(value.strip())


def _duration(stream: BinaryIO, size: int) -> int:
    if size < 44:
        raise Rejection(400, "audio_too_short", message="WAV file is too short")
    magic, _, kind = struct.unpack("<4sI4s", stream.read(12))
    if (magic, kind) != (b"RIFF", b"WAVE"):
        raise Rejection(400, "audio_not_wav", message="Not a RIFF/WAVE file")
    formatted = False
    while stream.tell() + 8 <= size:
        tag, length = struct.unpack("<4sI", stream.read(8))
        position = stream.tell()
        if position + length > size:
            raise Rejection(400, "audio_truncated", message="Truncated WAV chunk")
        if tag == b"fmt ":
            if length < 16 or formatted:
                raise Rejection(400, "audio_bad_format", message="Malformed fmt chunk")
            fmt, channels, hz, _, _, bits = struct.unpack("<HHIIHH", stream.read(16))
            if fmt != 1:
                raise Rejection(400, "audio_not_pcm", message="Only uncompressed PCM is accepted")
            if (channels, hz, bits) != (1, 16000, 16):
                raise Rejection(400, "audio_bad_params", message="Expected 16000Hz mono 16-bit")
            formatted = True
        elif tag == b"data":
            if not formatted:
                raise Rejection(400, "audio_bad_format", message="data chunk before fmt chunk")
            # Some streaming encoders leave the data chunk size at zero.
            count = length or size - position
            if not count:
                raise Rejection(400, "audio_empty", message="WAV contains no audio data")
            if count % 2:
                raise Rejection(400, "audio_truncated", message="Incomplete sample")
            return count // 32
        stream.seek(position + length + length % 2)
    raise Rejection(400, "audio_no_data", message="WAV has no data chunk")


def _words(value: str) -> list[str]:
    if not value:
        return []
    try:
        items = json.loads(value)
    except (ValueError, RecursionError):
        return []
    if not isinstance(items, list):
        return []
    result = []
    remaining = 4000
    for item in items:
        if not isinstance(item, str) or not (word := item.strip()[:64]):
            continue
        remaining -= len(word)
        if remaining < 0:
            break
        result.append(word)
        if len(result) == 200:
            break
    return result


def submit(store: Store, address: str, fields: FormData, audio: UploadFile) -> dict:
    def field(key: str, default: str = "") -> str:
        return fields.get(key, default).strip().replace("\r\n", "\n").replace("\r", "\n")

    machine = _owner(field("machine_id"))
    ip = identity(address)
    key = field("correction_id")
    _check_id(key)
    if field("work_mode", "server") != "server":
        raise Rejection(400, "unsupported_work_mode", message="Only server-mode recognition results are accepted")
    before, after = field("original_asr_text"), field("corrected_text")
    small, large = sorted((len(before), len(after)))
    if not small:
        raise Rejection(400, "empty_text", message="original_asr_text and corrected_text must be non-empty")
    if large > 5000:
        raise Rejection(400, "text_too_long", message="Texts must be at most 5000 chars")
    if _INVALID_TEXT.search(before) or _INVALID_TEXT.search(after):
        raise Rejection(400, "text_has_control_chars", message="Texts must not contain control characters")
    if before == after:
        raise Rejection(400, "no_change", message="corrected_text is identical to original_asr_text")
    if large > max(30, 3 * small):
        raise Rejection(400, "length_mismatch", message="corrected_text length is implausible for this sample")

    size = audio.size
    if size > _AUDIO_LIMIT:
        raise Rejection(413, "audio_too_large", message=f"Audio must be at most {_AUDIO_LIMIT} bytes")
    duration = _duration(audio.file, size)
    audio.file.seek(0)
    digest = hashlib.file_digest(audio.file, "sha256").digest()
    details = json.dumps({
        "original_asr_text": before, "corrected_text": after, "duration_ms": duration,
        "app_version": field("app_version")[:64], "client_record_id": field("client_record_id")[:64],
        "asr_provider": field("asr_provider")[:128], "language": field("language")[:32],
        "hotwords": _words(field("hotwords")), "consent_version": field("consent_version")[:32],
    })
    result = {"correction_id": key, "withdraw_days": 30}
    with store.transaction() as db:
        previous = db.execute("SELECT machine FROM corrections WHERE correction_id=?", (key,)).fetchone()
        if previous:
            if previous[0] != machine:
                raise Rejection(403, "forbidden", message="This correction belongs to another machine")
            return {**result, "status": "duplicate"}
        same = db.execute("SELECT correction_id FROM corrections WHERE machine=? AND digest=?",
                          (machine, digest)).fetchone()
        if same:
            raise Rejection(409, "already_submitted", correction_id=same[0],
                            message="This recording has already been submitted")
        now = int(time.time())
        for column, window, limit in _WINDOWS:
            count, = db.execute(f"SELECT count(*) FROM corrections WHERE {column}=? AND created>?",
                                (machine if column == "machine" else ip, now - window)).fetchone()
            if count >= limit:
                raise Rejection(429, "rate_limited", message=f"Too many corrections ({limit} per {window}s)")
        used, = db.execute("SELECT total(size) FROM corrections").fetchone()
        if used + size > _STORAGE_LIMIT:
            raise Rejection(507, "storage_full", message="Correction storage is full")
        row = db.execute(
            "INSERT INTO corrections(correction_id,machine,ip,created,details,digest,size,audio) "
            "VALUES(?,?,?,?,?,?,?,zeroblob(?))", (key, machine, ip, now, details, digest, size, size),
        )
        store_bytes(db, "corrections", "audio", row.lastrowid, audio.file)
    return {**result, "status": "received", "duration_ms": duration}


def withdraw(store: Store, key: str, body: dict) -> dict:
    _check_id(key)
    owner = _owner(body.get("machine_id"))
    with store.transaction() as db:
        found = db.execute("SELECT machine,withdrawn FROM corrections WHERE correction_id=?", (key,)).fetchone()
        if not found:
            raise Rejection(404, "not_found", message="Correction not found")
        if owner != found[0]:
            raise Rejection(403, "forbidden", message="This correction belongs to another machine")
        if found[1] is None:
            # Keep the tombstone for retries and rate limits, never the sample or its annotations.
            db.execute("UPDATE corrections SET withdrawn=?, audio=NULL, details=NULL, size=0 WHERE correction_id=?",
                       (int(time.time()), key))
    return {"correction_id": key, "status": "withdrawn"}
