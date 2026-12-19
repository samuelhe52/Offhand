"""Private submissions. Bytes and metadata share a transaction and a lifetime."""

import hashlib
import shutil
import sqlite3
from contextlib import closing, contextmanager
from pathlib import Path
from typing import BinaryIO


class Rejection(Exception):
    def __init__(self, status: int, error: str, **fields):
        super().__init__(error)
        self.status = status
        self.body = {"error": error, **fields}


def identity(value: str) -> bytes:
    try:
        return hashlib.sha256(value.encode()).digest()
    except UnicodeEncodeError as exc:
        raise Rejection(400, "Invalid identifier") from exc


_SCHEMA = """
CREATE TABLE IF NOT EXISTS corrections (
    correction_id TEXT PRIMARY KEY, machine BLOB NOT NULL, ip BLOB NOT NULL,
    created INTEGER NOT NULL, withdrawn INTEGER,
    details TEXT, digest BLOB, size INTEGER NOT NULL, audio BLOB,
    UNIQUE (machine, digest)
);
CREATE INDEX IF NOT EXISTS corrections_by_machine ON corrections(machine, created);
CREATE INDEX IF NOT EXISTS corrections_by_ip ON corrections(ip, created);
CREATE TABLE IF NOT EXISTS feedback (
    machine BLOB NOT NULL, ip BLOB NOT NULL, created INTEGER NOT NULL,
    details TEXT NOT NULL, size INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS feedback_by_machine ON feedback(machine, created);
CREATE TABLE IF NOT EXISTS diagnostics (
    ticket_id TEXT PRIMARY KEY, status_json TEXT NOT NULL,
    size INTEGER NOT NULL, archive BLOB
);
-- Cover quota queries without scanning the pages containing submissions.
CREATE INDEX IF NOT EXISTS correction_sizes ON corrections(size);
CREATE INDEX IF NOT EXISTS feedback_sizes ON feedback(size);
CREATE INDEX IF NOT EXISTS report_sizes ON diagnostics(size);
"""


class Store:
    def __init__(self, data_dir: str):
        folder = Path(data_dir) / "submissions"
        folder.mkdir(mode=0o700, parents=True, exist_ok=True)
        self.path = folder / "private.sqlite3"
        if folder.is_symlink() or self.path.is_symlink():
            raise ValueError("Private submission storage cannot use symbolic links")
        folder.chmod(0o700)
        with closing(sqlite3.connect(self.path)) as connection:
            self.path.chmod(0o600)
            connection.executescript(_SCHEMA)

    @contextmanager
    def transaction(self, *, write: bool = True):
        try:
            with closing(sqlite3.connect(self.path, timeout=10)) as db, db:
                if write:
                    # Serialize check-and-reserve across workers. No WAL with old
                    # copies of the audio after the owner withdraws a sample.
                    db.execute("PRAGMA secure_delete=ON")
                    db.execute("BEGIN IMMEDIATE")
                yield db
        except (sqlite3.Error, OSError) as exc:
            raise Rejection(503, "storage_unavailable", message="Storage is not available") from exc


def store_bytes(db: sqlite3.Connection, table: str, column: str, row: int, source: BinaryIO):
    source.seek(0)
    with db.blobopen(table, column, row) as target:
        shutil.copyfileobj(source, target, length=256 * 1024)
