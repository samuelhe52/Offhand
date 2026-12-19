import json
import math
import time
from itertools import islice

from .storage import Rejection, Store, identity

_STORAGE_LIMIT = 128 * 1024**2


def _select(value, *, text: tuple, long_text: tuple, numbers: tuple, flag: str) -> dict:
    if not isinstance(value, dict):
        return {}
    result = {}
    for fields, length in ((text, 500), (long_text, 5000)):
        for key in fields:
            item = value.get(key)
            if isinstance(item, str):
                result[key] = item[:length]
    for key in numbers:
        item = value.get(key)
        if type(item) is int or (type(item) is float and math.isfinite(item)):
            result[key] = item
    if isinstance(value.get(flag), bool):
        result[flag] = value[flag]
    return result


def save(store: Store, address: str, body: dict) -> dict:
    device = body.get("machine_id")
    if not isinstance(device, str) or not 1 <= len(device.strip()) <= 128:
        raise Rejection(400, "machine_id required")
    machine = identity(device.strip())
    message = body.get("feedback_text")
    if not isinstance(message, str) or not 2 <= len(message.strip()) <= 1000:
        raise Rejection(400, "feedback_text must be 2-1000 chars")
    version = body.get("app_version")
    info = {"feedback_text": message.strip(), "app_version": version[:64] if isinstance(version, str) else ""}
    context = _select(
        body.get("context"),
        text=("work_mode", "asr_provider", "asr_model", "ai_provider", "ai_model", "ai_preset_name",
              "platform", "os_version", "system_locale"),
        long_text=("ai_system_prompt", "ai_prompt_append"), numbers=("cpu_cores", "memory_mb"), flag="ai_enabled",
    )
    if context:
        info["context"] = context
    raw = body.get("transcript")
    transcript = _select(
        raw,
        text=("app_name", "app_id", "window_title", "process_name", "window_class", "asr_provider",
              "ai_provider", "ai_model", "prompt_summary"),
        long_text=("asr_text", "ai_text"),
        numbers=("duration_sec", "asr_ms", "llm_ms", "audio_duration_sec", "char_count", "record_timestamp"),
        flag="is_empty",
    )
    if isinstance(raw, dict) and isinstance(words := raw.get("auto_applied_hotwords"), list):
        transcript["auto_applied_hotwords"] = list(islice((w[:64] for w in words if isinstance(w, str)), 200))
    if transcript:
        info["transcript"] = transcript
    details = json.dumps(info, separators=(",", ":"))
    with store.transaction() as db:
        now = int(time.time())
        recent, = db.execute("SELECT count(*) FROM feedback WHERE machine=? AND created>?",
                             (machine, now - 600)).fetchone()
        if recent >= 3:
            raise Rejection(429, "rate limited")
        used, = db.execute("SELECT total(size) FROM feedback").fetchone()
        if used + len(details) > _STORAGE_LIMIT:
            raise Rejection(507, "Feedback storage full")
        db.execute("INSERT INTO feedback(machine,ip,created,details,size) VALUES(?,?,?,?,?)",
                   (machine, identity(address), now, details, len(details)))
    return {"ok": True}
