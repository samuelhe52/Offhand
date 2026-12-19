"""One private row per admitted turn; never persist input, output or editor data."""
from __future__ import annotations

import asyncio
import hashlib
import sqlite3
import time
import weakref
from dataclasses import dataclass
from pathlib import Path
from threading import Lock

from ..policy import Guard, Refusal, number, section

MINUTE = 60_000
HOUR = 60 * MINUTE
DAY = 24 * HOUR
_SCHEMA = """
CREATE TABLE IF NOT EXISTS usage_key (id INTEGER PRIMARY KEY, secret BLOB NOT NULL);
INSERT OR IGNORE INTO usage_key VALUES (1, randomblob(32));
CREATE TABLE IF NOT EXISTS usage_sessions (
    session_id INTEGER PRIMARY KEY AUTOINCREMENT,
    started_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
    source TEXT NOT NULL, internal INTEGER NOT NULL, ip BLOB NOT NULL, device BLOB,
    status TEXT NOT NULL DEFAULT 'recording', ptt_hold_ms INTEGER, audio_duration_ms INTEGER,
    charged_at INTEGER, charged_ms INTEGER, speech_ms INTEGER, asr_ms INTEGER, empty_at INTEGER,
    ai_status TEXT, ai_at INTEGER, ai_tokens INTEGER, llm_ms INTEGER
);
CREATE INDEX IF NOT EXISTS usage_age ON usage_sessions(updated_at);
CREATE INDEX IF NOT EXISTS usage_device ON usage_sessions(device, started_at);
CREATE INDEX IF NOT EXISTS usage_ip ON usage_sessions(ip, started_at);
CREATE INDEX IF NOT EXISTS usage_source ON usage_sessions(source, started_at);
"""


def now_ms() -> int:
    return time.time_ns() // 1_000_000


@dataclass(frozen=True, slots=True)
class Account:
    ip: bytes
    device: bytes | None
    source: str
    internal: bool

    @property
    def demo(self):
        return self.source == "web_demo"

    def groups(self):
        # Scope, predicate, parameters. Only these fixed fragments are used in SQL.
        if self.internal:
            yield "internal", "internal=1 AND ip=?", (self.ip,)
        elif self.demo:
            yield "demo_ip", "internal=0 AND source='web_demo' AND ip=?", (self.ip,)
            yield "demo_global", "internal=0 AND source='web_demo'", ()
        else:
            for key, value in self.identifiers():
                yield key, f"internal=0 AND source!='web_demo' AND {key}=?", (value,)
                if self.source != "live":
                    yield f"nonlive_{key}", f"internal=0 AND source!='web_demo' AND source!='live' AND {key}=?", (value,)

    def identifiers(self):
        if self.device:
            yield "device", self.device
        yield "ip", self.ip


class Usage:
    def __init__(self, cfg: dict, guard: Guard):
        self.guard = guard
        telemetry = section(cfg.get("telemetry"))
        days = telemetry.get("retention_days", section(cfg.get("logging")).get("retention_days", 14))
        persist = telemetry.get("enabled", True) and number(days) > 0
        self.enabled = bool(persist or guard.quota or guard.ai)
        if not self.enabled:
            return
        self.keep_ms = max(DAY, int(days * DAY)) if persist else DAY
        if persist:
            root = Path(cfg["data_dir"]).resolve()
            path = (root / (telemetry.get("db_path") or "usage.sqlite3")).resolve()
            if not path.is_relative_to(root) or path == root:
                raise ValueError("Telemetry database must be under data_dir")
            path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        else:
            # Enforcement must work across reconnects even with telemetry disabled.
            path = ":memory:"
        self._lock = Lock()
        self._db = sqlite3.connect(path, check_same_thread=False)
        weakref.finalize(self, self._db.close)
        if persist:
            path.chmod(0o600)
        self._db.executescript(_SCHEMA)
        self._key = self._db.execute("SELECT secret FROM usage_key WHERE id=1").fetchone()[0]
        with self._db:
            self._purge(now_ms())

    def _purge(self, now: int):
        self._db.execute("DELETE FROM usage_sessions WHERE updated_at <= ?", (now - self.keep_ms,))
        self._purge_at = now + HOUR

    def _digest(self, value: str) -> bytes:
        return hashlib.blake2b(value.encode(), key=self._key, digest_size=16).digest()

    async def begin(self, ip: str, device: str, source: str, internal: bool) -> int | None:
        if self.enabled:
            account = Account(self._digest(ip), self._digest(device) if device else None, source, internal)
            return await asyncio.to_thread(self._admit, account)
        return None

    def _admit(self, account: Account) -> int:
        # No competing connection or worker may see the old count between
        # checking the rolling limits and registering this start.
        with self._lock, self._db as db:
            db.execute("BEGIN IMMEDIATE")
            now = now_ms()
            if now >= self._purge_at:
                self._purge(now)
            if self.guard.quota:
                self._check(account, now, rate=False)
                self._check(account, now, rate=True)
            cursor = db.execute(
                "INSERT INTO usage_sessions(started_at,updated_at,source,internal,ip,device) VALUES(?,?,?,?,?,?)",
                (now, now, account.source, account.internal, account.ip, account.device),
            )
            return cursor.lastrowid

    def _check(self, account: Account, now: int, *, rate: bool):
        longest = 0
        global_demo = False
        for name, predicate, params in account.groups():
            if rate:
                specs = [("sessions_per_hour", HOUR, "started_at", "1"), ("sessions_per_day", DAY, "started_at", "1")]
                if name == "device":
                    specs.extend([("sessions_per_minute", MINUTE, "started_at", "1"), ("empty_per_hour", HOUR, "empty_at", "1")])
                elif name not in ("ip", "demo_ip", "demo_global"):
                    continue
            else:
                specs = [("minutes", DAY, "charged_at", "charged_ms")]
            for suffix, window, stamp, amount in specs:
                setting = f"{name}_{suffix}"
                cap = number(self.guard.quota.get(setting))
                limit = int(cap) if rate else round(cap * MINUTE)
                if not limit:
                    continue
                # Read newest first. When the running sum reaches the cap,
                # expiry of that row is exactly when this limit clears.
                rows = self._db.execute(
                    f"SELECT {stamp},{amount} FROM usage_sessions WHERE {predicate} AND {stamp}>? ORDER BY {stamp} DESC",
                    (*params, now - window),
                )
                for at, used in rows:
                    limit -= used
                    if limit <= 0:
                        if self.guard.hit("quota", setting, per_ip=name.endswith("ip")):
                            longest = max(longest, at + window - now)
                            global_demo |= name == "demo_global"
                        break
        if longest:
            raise Refusal.quota(longest, demo=account.demo, global_demo=global_demo, rate=rate)

    async def ai_blocked(self, sid: int | None, prompt_chars: int, internal: bool) -> bool:
        cap = number(self.guard.ai.get("max_system_prompt_chars"))
        if not internal and cap and prompt_chars > cap and self.guard.hit("ai_budget", "prompt"):
            return True
        if sid is None or not (self.guard.ai.get("device_tokens") or self.guard.ai.get("ip_tokens")):
            return False
        return await asyncio.to_thread(self._budget, sid)

    def _budget(self, sid: int) -> bool:
        with self._lock:
            row = self._db.execute("SELECT ip,device,source,internal FROM usage_sessions WHERE session_id=?", (sid,)).fetchone()
            if row is None:
                return True
            for key, value in Account(*row).identifiers():
                cap = number(self.guard.ai.get(f"{key}_tokens"))
                if cap:
                    used = self._db.execute(
                        f"SELECT COALESCE(SUM(ai_tokens),0) FROM usage_sessions WHERE {key}=? AND ai_at>?",
                        (value, now_ms() - DAY),
                    ).fetchone()[0]
                    if used >= cap and self.guard.hit("ai_budget", key, per_ip=key == "ip"):
                        return True
            return False

    async def update(self, sid: int | None, **values):
        if sid is not None:
            await asyncio.to_thread(self._update, sid, values)

    def _update(self, sid: int, values: dict):
        with self._lock, self._db as db:
            now = now_ms()
            if values.get("charged_ms"):
                values["charged_at"] = now
            if values.get("ai_tokens"):
                values["ai_at"] = now
            if values.pop("empty", False):
                values["empty_at"] = now
            columns = ",".join(f"{name}=?" for name in values)
            db.execute(f"UPDATE usage_sessions SET {columns},updated_at=? WHERE session_id=?", (*values.values(), now, sid))
