//! A backup can identify a submission, never grant the right to withdraw it.
//! Keep receipts independently of History replacement, without audio or text.
use super::{field, message, now, Record, CHANGED};
use rusqlite::{params, Connection, OptionalExtension};
use serde_json::Value;

pub(crate) fn initialize(db: &Connection) -> Result<(), String> {
    let exists: bool = db
        .query_row(
            "SELECT EXISTS(SELECT 1 FROM sqlite_schema WHERE type='table' AND name='correction_receipts')",
            [],
            |row| row.get(0),
        )
        .map_err(message)?;
    if exists {
        return Ok(());
    }
    // Older fork versions wrote these fields only on a confirmed local POST.
    // Import stripped the server and marked foreign submissions as imported.
    // Run this migration exactly once, before any new archive is processed.
    let tx = db.unchecked_transaction().map_err(message)?;
    tx.execute_batch(
        "CREATE TABLE correction_receipts(
            correction_id TEXT PRIMARY KEY, history_id TEXT NOT NULL,
            recorded_at INTEGER NOT NULL, submitted_at INTEGER NOT NULL,
            server TEXT NOT NULL, installation TEXT NOT NULL
         );
         INSERT INTO correction_receipts
         SELECT json_extract(h.data,'$.asrCorrectionId'), h.id, h.timestamp,
                json_extract(h.data,'$.asrCorrectionSubmittedAt'),
                json_extract(h.data,'$.correctionServer'), k.data
         FROM history h JOIN kv k ON k.name='device'
         WHERE json_type(h.data,'$.correctionImported')='false'
           AND json_type(h.data,'$.asrCorrectionSubmittedAt')='integer'
           AND json_type(h.data,'$.correctionServer')='text'
           AND length(json_extract(h.data,'$.asrCorrectionId'))=64
           AND json_extract(h.data,'$.asrCorrectionId') NOT GLOB '*[^0-9a-f]*';",
    )
    .map_err(message)?;
    tx.commit().map_err(message)
}

pub(super) fn register(db: &Connection, record: &Record, machine: &str) -> Result<i64, String> {
    let id = field(record, &["asrCorrectionId"]);
    let server = field(record, &["correctionServer"]);
    let submitted = now();
    let inserted = db.execute(
        "INSERT INTO correction_receipts(correction_id,history_id,recorded_at,submitted_at,server,installation)
         SELECT ?1,?2,?3,?4,?5,data FROM kv WHERE name='device' AND json_extract(data,'$')=?6
         ON CONFLICT(correction_id) DO NOTHING",
        params![id, record.id, record.timestamp, submitted, server, machine],
    ).map_err(message)?;
    if inserted == 1 {
        return Ok(submitted);
    }

    // History may have been restored to before this submission. Reattach
    // the original timestamp so later backups still match the same receipt.
    db.query_row(
        "SELECT r.submitted_at FROM correction_receipts r
         JOIN kv k ON k.name='device' AND k.data=r.installation
         WHERE r.correction_id=?1 AND r.history_id=?2 AND r.recorded_at=?3
           AND r.server=?4 AND json_extract(k.data,'$')=?5",
        params![id, record.id, record.timestamp, server, machine],
        |row| row.get(0),
    )
    .optional()
    .map_err(message)?
    .ok_or_else(|| CHANGED.into())
}

pub(crate) fn server(db: &Connection, record: &Record) -> Result<Option<String>, String> {
    let Some(submitted) = record.meta.get("asrCorrectionSubmittedAt").and_then(Value::as_i64) else {
        return Ok(None);
    };
    let mut lookup = db.prepare_cached(
        "SELECT r.server FROM correction_receipts r
         JOIN kv k ON k.name='device' AND k.data=r.installation
         WHERE r.correction_id=?1 AND r.history_id=?2 AND r.recorded_at=?3 AND r.submitted_at=?4",
    ).map_err(message)?;
    lookup.query_row(
        params![field(record, &["asrCorrectionId"]), record.id, record.timestamp, submitted],
        |row| row.get(0),
    ).optional().map_err(message)
}

pub(super) fn withdraw(db: &Connection, record: &Record, confirmed: &str) -> Result<(), String> {
    if server(db, record)?.as_deref() != Some(confirmed) {
        return Err(CHANGED.into());
    }
    db.execute(
        "DELETE FROM correction_receipts WHERE correction_id=?",
        [field(record, &["asrCorrectionId"])],
    ).map_err(message)?;
    Ok(())
}
