"""Desktop and browser trial protocol. A connection can carry serial turns."""
from __future__ import annotations

import asyncio
import json
import logging
import secrets
import sqlite3
import time
from collections import Counter

from fastapi import FastAPI, WebSocket, WebSocketDisconnect

from .policy import Guard, Refusal, client_ip, section
from .stream_helpers.turn import BYTES_PER_SECOND, Turn, hold_ms, string
from .stream_helpers.usage import Usage, now_ms

_MAX_PCM = 10 * 1024 * 1024
_PROGRESS_SECONDS = 30
_DONE = {"type": "done"}
log = logging.getLogger("sayit.stream")
DESKTOP_ORIGINS = frozenset({'http://tauri.localhost','https://tauri.localhost','tauri://localhost'})


def desktop_origins(cfg: dict):
    # A page served by any process on a dev port must not get the desktop
    # lane unless the operator explicitly trusts those local dev servers.
    if (cfg.get('server') or {}).get('allow_desktop_dev') is True:
        return DESKTOP_ORIGINS | {'http://localhost:1420', 'http://127.0.0.1:1420'}
    return DESKTOP_ORIGINS


def _release(counts: Counter, ip: str):
    counts[ip] -= 1
    if not counts[ip]:
        del counts[ip]


async def _error(ws: WebSocket, refusal: Refusal):
    error = {"type": "error", "message": str(refusal)}
    if refusal.code:
        error["code"] = refusal.code
    await ws.send_json(error)
    await ws.send_json(_DONE)
    if refusal.code == "rejected":
        await ws.close(4003, "rejected")


class Connection:
    def __init__(self, ws: WebSocket, cfg: dict, usage: Usage, demos: Counter):
        self.ws = ws
        self.usage = usage
        self.guard = usage.guard
        self.key = client_ip(ws.scope, cfg)
        self.ip, self.internal = self.guard.identity(ws.scope)
        origins = ws.headers.getlist('origin')
        browser = bool(origins) and (len(origins) != 1 or origins[0].lower() not in desktop_origins(cfg))
        self.demo = browser or ws.query_params.get("client", "").strip().lower() == "web_demo"
        self.web = section(cfg.get("web_demo"))
        self.demos = demos
        self.turn: Turn | None = None
        self.device = ""
        self.live_since = None
        self.live_bytes = 0

    async def end(self, status: str | None = None):
        turn = self.turn
        if turn is None:
            return
        self.turn = None
        if self.demo:
            _release(self.demos, self.key)
        if status:
            await self.usage.update(turn.sid, status=status, audio_duration_ms=turn.duration_ms, ptt_hold_ms=turn.hold)

    async def start(self, data: dict, *, implicit: bool):
        await self.end("superseded")
        if self.demo:
            if not self.web.get("enabled", True):
                raise Refusal("当前部署未启用网页体验", "demo_disabled")
            cap = int(self.web.get("max_concurrency_per_ip") or 3)
            if self.demos[self.key] >= cap:
                raise Refusal(f"同一 IP 最多同时发起 {cap} 个体验请求", "demo_full")
        meta = section(data.get("client_meta"))
        version = string(meta.get("client_version", meta.get("clientVersion"))).strip()
        if not implicit and not self.demo:
            self.device = string(meta.get("device_id", meta.get("deviceId"))).strip()[:128]
        source = string(data.get("source", "live")).strip()
        if not self.internal:
            self.guard.check_start(self.demo, implicit, self.device, version, source)
        if self.demo:
            source = "web_demo"
        elif source not in ("live", "history_reprocess"):
            source = "nonlive"
        turn = Turn.begin(source, data)
        # Reserve before the database await; rejected starts and task cancellation
        # must release the same slot even if no turn ever becomes active.
        if self.demo:
            self.demos[self.key] += 1
        try:
            turn.sid = await self.usage.begin(self.ip, self.device, source, self.internal)
            self.turn = turn
        finally:
            if self.demo and self.turn is None:
                _release(self.demos, self.key)
        if source == "live" and self.live_since is None:
            self.live_since = self.turn.start

    def audio(self, chunk: bytes):
        turn = self.turn
        if turn is None or turn.paused:
            return
        size = turn.buffer.tell() + len(chunk)
        if size > _MAX_PCM:
            raise Refusal("Audio too long", "audio_too_long")
        paced = turn.source == "live" and self.guard.ratio and not self.internal
        if paced:
            self.live_bytes += len(chunk)
        if paced and not turn.pace_logged:
            # Spending the grace period anew on every short clip would let an
            # entire recording arrive at once by splitting it across starts.
            now = time.monotonic()
            for start, count in ((turn.start, size), (self.live_since, self.live_bytes)):
                if count / BYTES_PER_SECOND > (now - start) * self.guard.ratio + self.guard.grace:
                    self.guard.reject("pace", "live")
                    turn.pace_logged = True
                    break
        turn.buffer.write(chunk)

    async def stop(self, data: dict, engine, polisher):
        turn = self.turn
        if turn is not None:
            turn.hold = hold_ms(data)
            turn.veto |= bool(data.get("disable_ai"))
            if turn.defer_cleanup:
                # A deferred turn needs an explicit opt-in at stop.
                turn.veto |= data.get("disable_ai") is not False
                if not turn.veto:
                    turn.prompt = string(data.get("system_prompt"))
            if turn.source == "live" and turn.buffer.tell() and turn.hold is None and not self.internal:
                self.guard.reject("admission", "ptt")
            if self.demo:
                limit = int(self.web.get("max_duration_sec") or 300)
                if turn.buffer.tell() > limit * BYTES_PER_SECOND:
                    duration = f"{limit // 60} 分钟" if limit % 60 == 0 else f"{limit} 秒"
                    raise Refusal(f"单次体验最长支持 {duration}录音", "demo_too_long")
            work = turn.process(self.ws, engine, polisher, self.usage, self.internal)
            if self.demo:
                # A queued decoder can legitimately outlive the browser's idle
                # timeout. Signal progress only on the browser protocol.
                job = asyncio.create_task(work)
                try:
                    while not job.done():
                        _, pending = await asyncio.wait((job,), timeout=_PROGRESS_SECONDS)
                        if pending:
                            await self.ws.send_json({'type': 'processing'})
                    result = job.result()
                finally:
                    if not job.done():
                        job.cancel()
                        await asyncio.gather(job, return_exceptions=True)
            else:
                result = await work
            await self.end()
            if result is not None:
                await self.ws.send_json(result)
        await self.ws.send_json(_DONE)

    async def control(self, frame: str, engine, polisher):
        if len(frame) > 1024 * 1024:
            raise Refusal("Control message too long", "invalid_control")
        try:
            data = json.loads(frame)
        except (ValueError, RecursionError):
            return
        if not isinstance(data, dict):
            return
        cmd = data.get("cmd") or data.get("event")
        if cmd == "start":
            await self.start(data, implicit=False)
        elif cmd == "resume":
            if self.turn is None:
                await self.start({}, implicit=True)
            else:
                self.turn.paused = False
        elif cmd == "pause" and self.turn is not None:
            self.turn.paused = True
        elif cmd == "stop":
            await self.stop(data, engine, polisher)
        elif cmd == "ping":
            await self.ws.send_json({"type": "pong", "ts": now_ms()})
        elif cmd == "request_upload_token":
            token = self.ws.app.state.issue_upload_token()
            await self.ws.send_json({"type": "upload_token", "token": token})

    async def run(self, engine, polisher):
        ws = self.ws
        await ws.send_json({
            "type": "ready", "connection_id": secrets.token_hex(4),
            "client": "web_demo" if self.demo else "desktop",
            "asr": engine is not None, "llm": polisher is not None and polisher.available(self.demo),
            "capabilities": {"text_context": not self.demo, "deferred_cleanup": not self.demo},
        })
        while True:
            try:
                async with asyncio.timeout(300):
                    event = await ws.receive()
            except TimeoutError:
                await ws.close(4000, "idle timeout")
                return
            if event["type"] == "websocket.disconnect":
                return
            try:
                if event.get("bytes"):
                    self.audio(event["bytes"])
                elif event.get("text"):
                    await self.control(event["text"], engine, polisher)
            except Refusal as refusal:
                await self.end(refusal.status)
                await _error(ws, refusal)
                if refusal.code == "rejected":
                    return


def install(app: FastAPI, cfg: dict, engine, polisher) -> None:
    usage = Usage(cfg, Guard(cfg))
    connections = Counter()
    demos = Counter()

    @app.websocket("/ws/transcribe")
    async def transcribe(ws: WebSocket):
        await ws.accept()
        client = Connection(ws, cfg, usage, demos)
        if connections.total() >= 200:
            await ws.close(1013, "server at capacity")
            return
        if connections[client.key] >= 10:
            await ws.close(4029, "too many connections from this IP")
            return
        if client.demo and not client.internal:
            try:
                usage.guard.check_origin(ws.headers.getlist("origin"))
            except Refusal as refusal:
                await _error(ws, refusal)
                return
        connections[client.key] += 1
        try:
            await client.run(engine, polisher)
        except WebSocketDisconnect:
            pass
        except sqlite3.Error as exc:
            log.error("Usage storage unavailable kind=%s", type(exc).__name__)
            await client.end()
            await ws.close(1011, "usage storage unavailable")
        finally:
            _release(connections, client.key)
            await client.end("disconnected")
