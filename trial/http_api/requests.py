import asyncio
import time
from collections import OrderedDict
from contextlib import asynccontextmanager

from starlette.datastructures import Headers, UploadFile
from starlette.formparsers import MultiPartException, MultiPartParser
from starlette.requests import Request
from starlette.responses import JSONResponse

from ..policy import client_ip
from .storage import Rejection


class BodyLimit(MultiPartException):
    """Trigger multipart's cleanup before returning the endpoint-specific 413."""


class RequestGuard:
    def __init__(self, app, *, cfg: dict):
        self.app = app
        self.cfg = cfg
        self.buckets = OrderedDict()
        limits = cfg.get("server", {}).get("body_limits") or {}

        def limit(name: str, default: int):
            size = limits.get(name)
            if type(size) is not int or size <= 0:
                size = default
            return size * (1024**2 if name.endswith("_mib") else 1024)

        self.default = (limit("default_kib", 1024), {"error": "payload too large"})
        self.limits = {
            "/api/feedback": (limit("feedback_kib", 512), {"error": "payload too large"}),
            "/api/diagnostics": (limit("diagnostics_mib", 52), {"error": "Diagnostics package is too large"}),
            "/api/asr-corrections": (limit("asr_corrections_mib", 11),
                                     {"error": "audio_too_large", "message": "Request body is too large"}),
        }

    def allow(self, address: str) -> bool:
        now = time.monotonic()
        tokens, prior = self.buckets.pop(address, (30, now))
        available = min(30, tokens + (now - prior) * 2)
        accepted = available >= 1
        self.buckets[address] = (available - accepted, now)
        if len(self.buckets) > 10000:
            self.buckets.popitem(last=False)
        return accepted

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http" or scope["path"] == "/healthz":
            return await self.app(scope, receive, send)
        address = client_ip(scope, self.cfg)
        if not self.allow(address):
            return await JSONResponse({"error": "rate limit exceeded"}, 429)(scope, receive, send)
        scope.setdefault("state", {})["request_ip"] = address
        limit, error = self.limits.get(scope["path"], self.default)
        declared = Headers(scope=scope).get("content-length", "").strip()
        if not declared.isascii() or not declared.isdecimal():
            declared = "0"
        size = int(declared) if len(declared) < 20 else 3 * limit
        received = 0
        more = size <= limit * 2

        async def read():
            nonlocal received, more
            event = await receive()
            if event["type"] == "http.request":
                more = event.get("more_body", False)
                received += len(event.get("body", b""))
                if received > limit:
                    raise BodyLimit("Request body is too large")
            return event

        if size <= limit:
            try:
                return await self.app(scope, read, send)
            except BodyLimit:
                pass

        # Finish modestly oversized uploads before closing so a TCP reset does
        # not hide the 413. Never spool, parse or drain an unbounded stream.
        async def reject(event):
            nonlocal more, received
            if event["type"] == "http.response.body":
                try:
                    async with asyncio.timeout(10):
                        while more and received < 2 * limit:
                            part = await receive()
                            received += len(part.get("body", b""))
                            more = part.get("more_body", False)
                except TimeoutError:
                    pass
            await send(event)

        await JSONResponse(error, 413, headers={"Connection": "close"})(scope, receive, reject)


async def json_object(request: Request) -> dict:
    try:
        data = await request.json()
    except (ValueError, RecursionError):
        data = None
    if not isinstance(data, dict):
        raise Rejection(400, "request body must be a JSON object")
    return data


@asynccontextmanager
async def upload(request: Request, key: str):
    # Own parsing rather than using FastAPI File/Form dependencies, which
    # translate read errors to generic 400s before the handler can see them.
    if request.headers.get("content-type", "").split(";", 1)[0].strip().lower() != "multipart/form-data":
        raise Rejection(422, f"{key} file required")
    parser = MultiPartParser(request.headers, request.stream(), max_files=1, max_fields=16, max_part_size=65536)
    try:
        try:
            fields = await parser.parse()
        except BodyLimit:
            raise
        except (MultiPartException, ValueError) as exc:
            raise Rejection(400, "Invalid multipart request") from exc
        file = fields.get(key)
        if not isinstance(file, UploadFile):
            raise Rejection(422, f"{key} file required")
        yield fields, file
    finally:
        # Starlette closes spools on MultiPartException but not on disconnect
        # or a syntax error from python-multipart before a FormData exists.
        for spool in parser._files_to_close_on_error:
            spool.close()
