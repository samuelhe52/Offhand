"""Validate reports in place; no archive member ever becomes a filesystem path."""

import json
import re
import secrets
import stat
import struct
import time
import zipfile
import zlib
from collections import OrderedDict, deque
from typing import BinaryIO

from starlette.datastructures import UploadFile

from .storage import Rejection, Store, store_bytes

_MAX_ARCHIVE = 50 * 1024**2
_MAX_EXPANDED = 80 * 1024**2
_STORAGE_LIMIT = 500 * 1024**2
_FILES_LIMIT = 200


class Admission:
    """Per-service, accessed synchronously from the HTTP and WebSocket event loop."""

    def __init__(self):
        self.tokens = OrderedDict()
        self.hits = OrderedDict()

    def issue(self) -> str:
        now = time.monotonic()
        while self.tokens and (len(self.tokens) >= 10000 or next(iter(self.tokens.values())) <= now):
            self.tokens.popitem(last=False)
        key = secrets.token_hex(16)
        self.tokens[key] = now + 300
        return key

    def check(self, address: str, authorization: str):
        now = time.monotonic()
        if authorization:
            scheme, _, key = authorization.partition(" ")
            if scheme.lower() != "bearer" or self.tokens.pop(key.strip(), 0) <= now:
                raise Rejection(401, "Invalid or expired upload token")
        recent = self.hits.setdefault(address, deque())
        self.hits.move_to_end(address)
        if len(self.hits) > 10000:
            self.hits.popitem(last=False)
        while recent and recent[0] <= now - 3600:
            recent.popleft()
        if len(recent) >= 5:
            raise Rejection(429, "Upload rate limit exceeded (max 5 per hour)")
        recent.append(now)


class InvalidArchive(Exception):
    pass


def _bound_directory(stream: BinaryIO, size: int):
    # ZipFile constructs all ZipInfo objects before returning. Bound that work
    # first, including archives whose only payload is an enormous directory.
    stream.seek(max(0, size - 65535 - 22 - 20))
    tail = stream.read()
    start = tail.rfind(b"PK\x05\x06")
    if start < 0 or len(tail) - start < 22:
        raise zipfile.BadZipFile()
    entries, directory_size = struct.unpack_from("<HI", tail, start + 10)
    if entries > _FILES_LIMIT or directory_size > 1024**2:
        raise InvalidArchive("Too many files in diagnostics archive")
    if start >= 20 and tail[start - 20:start - 16] == b"PK\x06\x07":
        raise InvalidArchive("Unexpected ZIP64 directory in diagnostics archive")


def _contents(stream: BinaryIO, size: int) -> dict:
    _bound_directory(stream, size)
    metadata = {}
    with zipfile.ZipFile(stream) as archive:
        infos = archive.infolist()
        if len(infos) > _FILES_LIMIT:
            raise InvalidArchive("Too many files in diagnostics archive")
        if sum(entry.file_size for entry in infos) > _MAX_EXPANDED:
            raise InvalidArchive("Diagnostics archive is too large after extraction")
        seen = set()
        for entry in infos:
            path = entry.orig_filename.removesuffix("/")
            kind = stat.S_IFMT(entry.external_attr >> 16)
            if (kind not in (0, stat.S_IFREG, stat.S_IFDIR) or re.search(r"[:\\\x00-\x1f]", path)
                    or any(segment in ("", ".", "..") for segment in path.split("/"))
                    or path.casefold() in seen):
                raise InvalidArchive("Unsafe file path in diagnostics archive")
            seen.add(path.casefold())
            if entry.flag_bits & 1 or entry.compress_type not in (zipfile.ZIP_DEFLATED, zipfile.ZIP_STORED):
                raise InvalidArchive("Unsupported diagnostics archive format")
            with archive.open(entry) as member:
                if entry.filename in {"manifest.json", "summary.json", "timeline.json"} and entry.file_size <= 1024**2:
                    raw = member.read()
                    try:
                        metadata[path] = json.loads(raw)
                    except (ValueError, RecursionError):
                        continue
                else:
                    # Verify the CRC of every attachment without retaining expanded bytes.
                    while member.read(128 * 1024):
                        pass
    return metadata


def _object(value) -> dict:
    return value if isinstance(value, dict) else {}


def _label(value):
    if isinstance(value, str) and len(value) <= 128 and value.isprintable():
        return value
    return None


def _count(value):
    return value if type(value) is int and value >= 0 else None


def _index(meta: dict) -> dict:
    manifest = _object(meta.get("manifest.json"))
    system = _object(manifest.get("systemInfo"))
    report = _object(meta.get("summary.json"))
    counts = _object(report.get("summary"))
    timeline = meta.get("timeline.json")
    recent = []
    if isinstance(timeline, list):
        # Tickets are opaque but not authenticated. Never echo free-form logs,
        # descriptions, settings, screenshots, or other arbitrary report fields.
        for item in timeline[-5:]:
            event = {k: v for k in ("ts", "level", "module", "title")
                     if (v := _label(_object(item).get(k))) and re.fullmatch(r"[\w:. -]+", v)}
            if event:
                recent.append(event)
    return {
        "app_version": _label(system.get("appVersion")), "platform": _label(system.get("platform")),
        "issue_window_label": _label(manifest.get("issueWindowLabel")), "latest_timeline": recent,
        "summary": {"errors": _count(counts.get("errors")), "warnings": _count(counts.get("warnings")),
                    "files_scanned": _count(report.get("filesScanned")),
                    "timeline_entries": _count(report.get("totalTimelineEntries"))},
    }


def submit(store: Store, upload: UploadFile) -> dict:
    if not (upload.filename or "").lower().endswith(".zip"):
        raise Rejection(400, "Only .zip diagnostics packages are accepted")
    size = upload.size
    if size > _MAX_ARCHIVE:
        raise Rejection(413, "Diagnostics package exceeds 50MB")
    key = secrets.token_hex(16)
    record = {"ticket_id": key, "received_at": int(time.time()), "zip_size": size}
    try:
        record.update(_index(_contents(upload.file, size)), status="received")
    except InvalidArchive as exc:
        record.update(status="invalid", error_code="invalid_archive", error=str(exc))
    except (zipfile.BadZipFile, EOFError, ValueError, NotImplementedError, zlib.error, struct.error):
        record.update(status="invalid", error_code="bad_zip", error="Not a valid zip file")

    status_json = json.dumps(record, separators=(",", ":"))
    retained = size if record["status"] == "received" else 0
    cost = retained + len(status_json)
    with store.transaction() as db:
        used, = db.execute("SELECT total(size) FROM diagnostics").fetchone()
        if used + cost > _STORAGE_LIMIT:
            raise Rejection(507, "Diagnostics storage full")
        row = db.execute("INSERT INTO diagnostics(ticket_id,status_json,size,archive) VALUES(?,?,?,zeroblob(?))",
                         (key, status_json, cost, retained))
        if retained:
            store_bytes(db, "diagnostics", "archive", row.lastrowid, upload.file)
    if not retained:
        raise Rejection(400, record["error"], ticket_id=key)
    return {"ticket_id": key, "message": "Diagnostics package received", "size": size, "index": record["summary"]}


def status(store: Store, key: str) -> dict:
    if not re.fullmatch("[a-f0-9]{32}", key):
        raise Rejection(400, "Invalid ticket ID format")
    with store.transaction(write=False) as db:
        found = db.execute("SELECT status_json FROM diagnostics WHERE ticket_id=?", (key,)).fetchone()
    if not found:
        raise Rejection(404, "Ticket not found")
    return json.loads(found[0])
