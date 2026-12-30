use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};
use serde_json::{json, Map, Value};
use std::{
    io::Cursor,
    path::Path,
    sync::{Mutex, MutexGuard},
    time::{SystemTime, UNIX_EPOCH},
};
use uuid::Uuid;

use crate::preferences::Preferences;

pub fn now() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis() as i64
}
pub fn message(e: impl std::fmt::Display) -> String {
    e.to_string()
}

/// Recordings are 16-bit mono at this rate everywhere in the app.
pub const SAMPLE_RATE: u32 = 16_000;
pub const MAX_SECONDS: u32 = 300;
/// The longest clip a file may hold. A recording can run slightly past the limit.
pub const MAX_CLIP: u32 = SAMPLE_RATE * (MAX_SECONDS + 1);

pub fn wav(pcm: &[i16]) -> Result<Vec<u8>, String> {
    let mut out = Vec::with_capacity(44 + pcm.len() * 2);
    let spec = hound::WavSpec {
        channels: 1,
        sample_rate: SAMPLE_RATE,
        bits_per_sample: 16,
        sample_format: hound::SampleFormat::Int,
    };
    let mut writer = hound::WavWriter::new(Cursor::new(&mut out), spec).map_err(message)?;
    let mut samples = writer.get_i16_writer(pcm.len() as u32);
    for &sample in pcm {
        samples.write_sample(sample);
    }
    samples.flush().map_err(message)?;
    writer.finalize().map_err(message)?;
    Ok(out)
}

pub fn read_pcm(bytes: &[u8]) -> Result<Vec<i16>, String> {
    let mut reader = hound::WavReader::new(Cursor::new(bytes)).map_err(message)?;
    let spec = reader.spec();
    if spec.channels != 1
        || spec.sample_rate != SAMPLE_RATE
        || spec.bits_per_sample != 16
        || reader.duration() > MAX_CLIP
        || reader.duration() == 0
    {
        return Err("Expected 16 kHz, 16-bit mono WAV, up to five minutes".into());
    }
    reader
        .samples()
        .collect::<Result<Vec<i16>, _>>()
        .map_err(message)
}

#[derive(Serialize, Deserialize, Default, Clone)]
#[serde(default, rename_all = "camelCase")]
pub struct Record {
    pub id: String,
    pub timestamp: i64,
    pub asr_text: String,
    pub llm_text: String,
    pub duration_sec: f64,
    pub char_count: usize,
    pub work_mode: String,
    pub favorite: bool,
    pub status: String,
    pub has_audio: bool,
    #[serde(flatten)]
    pub meta: Map<String, Value>,
}

impl Record {
    pub fn new(prefs: &Preferences, count: usize, action: &str) -> Self {
        Self {
            id: Uuid::new_v4().to_string(),
            timestamp: now(),
            duration_sec: count as f64 / f64::from(SAMPLE_RATE),
            work_mode: prefs.work_mode.clone(),
            status: "processing".to_owned(),
            meta: Map::from_iter([("action".into(), json!(action))]),
            ..Default::default()
        }
    }
}

pub struct Store {
    db: Mutex<Connection>,
}

pub(crate) const INSERT_AUDIO: &str = "INSERT INTO audio(id,wav,saved_at) VALUES(?,?,?)";

// Recheck the live settings under the same lock as the write. The recorder
// holds a snapshot taken before the microphone opened.
fn retention(db: &Connection) -> Result<(bool, bool), String> {
    db.query_row(
        "SELECT coalesce(json_extract(data,'$.historyEnabled'),1),
                coalesce(json_extract(data,'$.audioRetentionEnabled'),1)
         FROM kv WHERE name='settings'",
        [],
        |row| Ok((row.get(0)?, row.get(1)?)),
    )
    .optional()
    .map(|settings| settings.unwrap_or((true, true)))
    .map_err(message)
}

fn reclaim_recording_pages(db: &Connection) -> rusqlite::Result<()> {
    let free: i64 = db.query_row("PRAGMA freelist_count", [], |r| r.get(0))?;
    if free == 0 {
        return Ok(());
    }

    let mode: i64 = db.query_row("PRAGMA auto_vacuum", [], |r| r.get(0))?;
    if mode == 0 {
        // Older profiles have no pointer map. Convert once, after expiry
        // has removed the old WAVs, not on every launch or retention change.
        db.execute_batch("PRAGMA auto_vacuum=INCREMENTAL; VACUUM;")?;
    } else {
        // SQLite yields one row per freed page. Stepping the pragma only
        // once would leave all but the first page on the freelist.
        let mut stmt = db.prepare("PRAGMA incremental_vacuum")?;
        let mut pages = stmt.raw_query();
        while pages.next()?.is_some() {}
    }

    // Do not stall a snapshot reader to truncate the WAL. If one is active,
    // SQLite defers the checkpoint until it can release those pages safely.
    let timeout: u64 = db.query_row("PRAGMA busy_timeout", [], |r| r.get(0))?;
    db.busy_timeout(std::time::Duration::ZERO)?;
    let result = db.query_row("PRAGMA wal_checkpoint(TRUNCATE)", [], |_| Ok(()));
    db.busy_timeout(std::time::Duration::from_millis(timeout))?;
    result
}

// UNTIL 0.6.0. Version 0.3.0 could use a private server. Its settings, identifiers and
// submission receipts have no owner any more. A server that also handled AI
// cleanup must not hand that text to a saved provider without being asked.
fn retire_server_mode(db: &Connection) -> Result<(), String> {
    let used: bool = db
        .query_row(
            "SELECT EXISTS(SELECT 1 FROM sqlite_master WHERE name='correction_receipts')",
            [],
            |row| row.get(0),
        )
        .map_err(message)?;
    if used {
        db.execute_batch(
            "BEGIN;
             UPDATE history SET data=json_remove(data,'$.asrCorrectionId',
                '$.asrCorrectionSubmittedAt','$.asrCorrectionWithdrawnAt','$.correctionServer','$.correctionImported')
                WHERE data LIKE '%\"asrCorrection%' OR data LIKE '%\"correction%';
             DROP TABLE correction_receipts;
             COMMIT;",
        )
        .map_err(message)?;
    }
    db.execute_batch(
        "BEGIN;
         DELETE FROM kv WHERE name IN
            ('device','feedback-id','correction-consent','archived.manualCorrections','archived.feedbackQueue');
         UPDATE kv SET data=json_set(data,'$.aiEnabled',json('false'))
            WHERE name='settings' AND json_extract(data,'$.workMode')='server'
            AND json_extract(data,'$.\"server.aiSource\"') IS NOT 'custom';
         UPDATE kv SET data=json_set(data,'$.workMode','local')
            WHERE name='settings' AND json_extract(data,'$.workMode')='server';
         UPDATE kv SET data=json_remove(data,'$.\"server.url\"','$.\"server.language\"',
            '$.\"server.aiSource\"','$.\"server.aiAvailable\"','$.dismissedNoticeIds')
            WHERE name='settings' AND (data LIKE '%\"server.%' OR data LIKE '%\"dismissedNoticeIds\"%');
         COMMIT;",
    )
    .map_err(message)
}

// UNTIL 0.6.0, with `styles::upgrade`.
fn upgrade_styles(db: &Connection) -> Result<(), String> {
    let saved: Option<String> = db
        .query_row("SELECT data FROM kv WHERE name='settings'", [], |row| {
            row.get(0)
        })
        .optional()
        .map_err(message)?;
    let Some(serde_json::Value::Object(before)) =
        saved.and_then(|data| serde_json::from_str(&data).ok())
    else {
        return Ok(());
    };
    let mut after = before.clone();
    crate::styles::upgrade(&mut after);
    if after != before {
        let data = serde_json::Value::Object(after).to_string();
        db.execute("UPDATE kv SET data=?1 WHERE name='settings'", [data])
            .map_err(message)?;
    }
    Ok(())
}

impl Store {
    pub fn open(dir: &Path) -> Result<Self, String> {
        std::fs::create_dir_all(dir).map_err(message)?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            std::fs::set_permissions(dir, std::fs::Permissions::from_mode(0o700))
                .map_err(message)?;
        }
        let db = Connection::open(dir.join("profile.sqlite3")).map_err(message)?;
        if db
            .query_row("PRAGMA page_count", [], |r| r.get::<_, i64>(0))
            .map_err(message)?
            == 0
        {
            db.execute_batch("PRAGMA auto_vacuum=INCREMENTAL")
                .map_err(message)?;
        }
        db.execute_batch("PRAGMA journal_mode=WAL; PRAGMA foreign_keys=ON; PRAGMA secure_delete=ON;
            CREATE TABLE IF NOT EXISTS kv(name TEXT PRIMARY KEY, data TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS history(id TEXT PRIMARY KEY, timestamp INTEGER NOT NULL, data TEXT NOT NULL);
            CREATE INDEX IF NOT EXISTS recent ON history(timestamp DESC);
            CREATE INDEX IF NOT EXISTS canceled_recent ON history(timestamp DESC)
                WHERE json_extract(data,'$.status')='canceled';
            CREATE VIEW IF NOT EXISTS dictations AS SELECT rowid AS rowid,* FROM history
                WHERE json_extract(data,'$.status') IS NOT 'canceled';
            CREATE TABLE IF NOT EXISTS audio(id TEXT PRIMARY KEY REFERENCES history(id) ON DELETE CASCADE, wav BLOB NOT NULL, saved_at INTEGER);
            UPDATE history SET data=json_set(data, '$.status','interrupted') WHERE json_extract(data,'$.status')='processing';").map_err(message)?;
        // Old rows used History time. Leave their age implicit instead of
        // rewriting every WAV or giving the entire library a fresh lifetime.
        let has_age: bool = db
            .query_row(
                "SELECT EXISTS(SELECT 1 FROM pragma_table_info('audio') WHERE name='saved_at')",
                [],
                |row| row.get(0),
            )
            .map_err(message)?;
        if !has_age {
            db.execute_batch("ALTER TABLE audio ADD COLUMN saved_at INTEGER")
                .map_err(message)?;
        }
        db.execute_batch("CREATE INDEX IF NOT EXISTS audio_age ON audio(saved_at,id)")
            .map_err(message)?;
        retire_server_mode(&db)?;
        upgrade_styles(&db)?;
        Ok(Self { db: Mutex::new(db) })
    }

    pub fn lock(&self) -> MutexGuard<'_, Connection> {
        self.db.lock().expect("profile lock poisoned")
    }

    pub fn get<T: serde::de::DeserializeOwned + Default>(&self, name: &str) -> Result<T, String> {
        let data: Option<String> = self
            .lock()
            .query_row("SELECT data FROM kv WHERE name=?", [name], |row| row.get(0))
            .optional()
            .map_err(message)?;
        match data {
            None => Ok(T::default()),
            Some(s) => serde_json::from_str(&s).map_err(message),
        }
    }
    pub fn set(&self, name: &str, value: &impl Serialize) -> Result<(), String> {
        self.lock()
            .execute(
                "INSERT OR REPLACE INTO kv VALUES(?,?)",
                params![name, serde_json::to_string(value).map_err(message)?],
            )
            .map_err(message)?;
        Ok(())
    }
    pub fn prefs(&self) -> Result<Preferences, String> {
        self.get("settings")
    }

    // Audio and its owning row commit before the recognizer can disconnect or time out.
    pub fn begin(
        &self,
        prefs: &Preferences,
        record: &mut Record,
        pcm: &[i16],
    ) -> Result<(), String> {
        if !prefs.history_enabled {
            return Ok(());
        }
        let mut db = self.lock();
        let tx = db.transaction().map_err(message)?;
        let (history, audio) = retention(&tx)?;
        let keep_audio = audio && prefs.audio_retention_enabled;
        if !history || (record.status == "canceled" && !keep_audio) {
            return Ok(());
        }
        let data = keep_audio.then(|| wav(pcm)).transpose()?;
        record.has_audio = data.is_some();
        tx.execute(
            "INSERT INTO history VALUES(?,?,?)",
            params![
                record.id,
                record.timestamp,
                serde_json::to_string(record).map_err(message)?
            ],
        )
        .map_err(message)?;
        if let Some(audio) = data {
            tx.execute(INSERT_AUDIO, params![record.id, audio, now()])
                .map_err(message)?;
        }
        tx.commit().map_err(message)
    }
    // Keep the existing clip and its original expiry. A missing clip (including
    // one deleted during recognition) must never be rebuilt from the job.
    pub fn cancel_processing(&self, id: &str) -> Result<(), String> {
        let db = self.lock();
        if retention(&db)? == (true, true) {
            let kept = db
                .execute(
                    "UPDATE history SET data=json_set(data,'$.status','canceled','$.favorite',json('false'))
                     WHERE id=?1 AND json_extract(data,'$.status')='processing'
                     AND EXISTS(SELECT 1 FROM audio WHERE id=?1)",
                    [id],
                )
                .map_err(message)?;
            if kept == 1 {
                return Ok(());
            }
        }
        db.execute(
            "DELETE FROM history WHERE id=? AND json_extract(data,'$.status')='processing'",
            [id],
        )
        .map_err(message)?;
        Ok(())
    }
    pub fn finish(&self, record: &Record) -> Result<(), String> {
        let db = self.lock();
        if !retention(&db)?.0 {
            db.execute("DELETE FROM history WHERE id=?", [&record.id])
                .map_err(message)?;
            return Ok(());
        }
        // Never recreate an entry that the user deleted during recognition.
        db.execute("UPDATE history SET data=json_set(?1,'$.hasAudio',json(iif(EXISTS(SELECT 1 FROM audio WHERE id=?2),'true','false')),'$.favorite',json(iif(json_extract(data,'$.favorite'),'true','false'))) WHERE id=?2",
            params![serde_json::to_string(record).map_err(message)?,record.id]).map_err(message)?;
        Ok(())
    }
    #[cfg(test)]
    pub fn list(&self, limit: u32, offset: u32) -> Result<Vec<Record>, String> {
        let db = self.lock();
        let mut stmt = db
            .prepare(
                "SELECT data FROM history ORDER BY timestamp DESC, rowid DESC LIMIT ? OFFSET ?",
            )
            .map_err(message)?;
        let rows = stmt
            .query_map([limit, offset], |row| row.get::<_, String>(0))
            .map_err(message)?;
        rows.map(|r| serde_json::from_str(&r.map_err(message)?).map_err(message))
            .collect()
    }
    pub fn recording(&self, id: &str) -> Result<Vec<u8>, String> {
        self.lock()
            .query_row("SELECT wav FROM audio WHERE id=?", [id], |row| row.get(0))
            .map_err(|_| "Recording unavailable".to_owned())
    }
    pub fn delete(&self, id: &str) -> Result<(), String> {
        self.lock()
            .execute("DELETE FROM history WHERE id=?", [id])
            .map_err(message)?;
        Ok(())
    }
    pub fn expire(&self, days: i64) -> Result<(), String> {
        if days < 0 {
            return Ok(());
        }
        self.expire_before(now() - 86_400_000 * days)
    }

    fn expire_before(&self, before: i64) -> Result<(), String> {
        let mut db = self.lock();
        let tx = db.transaction().map_err(message)?;
        {
            let mut remove = tx
                .prepare(
                    "DELETE FROM audio WHERE saved_at < ?1
                 OR (saved_at IS NULL AND id IN (SELECT id FROM history WHERE timestamp < ?1))
                 RETURNING id",
                )
                .map_err(message)?;
            let mut discard = tx
                .prepare(
                    "DELETE FROM history WHERE id=? AND json_extract(data,'$.status')='canceled'",
                )
                .map_err(message)?;
            let mut clear = tx
                .prepare(
                    "UPDATE history SET data=json_set(data,'$.hasAudio',json('false')) WHERE id=?",
                )
                .map_err(message)?;
            let mut ids = remove.query([before]).map_err(message)?;
            while let Some(row) = ids.next().map_err(message)? {
                let id = row.get_ref(0).map_err(message)?.as_str().map_err(message)?;
                if discard.execute([id]).map_err(message)? == 0 {
                    clear.execute([id]).map_err(message)?;
                }
            }
        }
        tx.commit().map_err(message)?;
        // The deletion already committed. A busy or nearly full disk can
        // defer compaction until the next expiry without blocking startup.
        match reclaim_recording_pages(&db) {
            Err(e)
                if matches!(
                    e.sqlite_error_code(),
                    Some(
                        rusqlite::ErrorCode::DatabaseBusy
                            | rusqlite::ErrorCode::DatabaseLocked
                            | rusqlite::ErrorCode::DiskFull
                    )
                ) =>
            {
                Ok(())
            }
            result => result.map_err(message),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn canceled_clips_require_both_opt_ins_at_capture_and_cancellation() {
        let dir = tempfile::tempdir().unwrap();
        let db = Store::open(dir.path()).unwrap();
        let enabled = Preferences::default();
        for disabled in [
            Preferences {
                history_enabled: false,
                ..Preferences::default()
            },
            Preferences {
                audio_retention_enabled: false,
                ..Preferences::default()
            },
        ] {
            for (start, end) in [(&enabled, &disabled), (&disabled, &enabled)] {
                db.set("settings", start).unwrap();
                let mut pending = Record::new(start, 100, "dictate");
                db.begin(start, &mut pending, &[1; 100]).unwrap();
                db.set("settings", end).unwrap();
                db.cancel_processing(&pending.id).unwrap();
                let mut canceled = Record::new(start, 100, "dictate");
                canceled.status = "canceled".into();
                db.begin(start, &mut canceled, &[1; 100]).unwrap();
                assert!(db.list(1, 0).unwrap().is_empty());
                assert!(db.recording(&pending.id).is_err());
                assert!(db.recording(&canceled.id).is_err());
            }
        }
    }

    #[test]
    fn canceled_clips_expire_with_their_rows_and_never_reappear() {
        let dir = tempfile::tempdir().unwrap();
        let db = Store::open(dir.path()).unwrap();
        let prefs = Preferences::default();
        let pending = || {
            let mut item = Record::new(&prefs, 100, "dictate");
            db.begin(&prefs, &mut item, &[1; 100]).unwrap();
            item.id
        };
        let expired = pending();
        let deleted = pending();
        let canceled = pending();
        db.delete(&deleted).unwrap();
        db.cancel_processing(&deleted).unwrap();
        db.cancel_processing(&canceled).unwrap();
        db.expire_before(now() + 1).unwrap();
        db.cancel_processing(&expired).unwrap();
        assert!(db.list(1, 0).unwrap().is_empty());
        assert!(db.recording(&canceled).is_err());
    }

    #[test]
    fn disabling_history_while_recognition_runs_discards_the_pending_turn() {
        let dir = tempfile::tempdir().unwrap();
        let db = Store::open(dir.path()).unwrap();
        let mut settings = Preferences::default();
        let mut item = Record::new(&settings, 16000, "dictate");
        db.begin(&settings, &mut item, &[1; 16000]).unwrap();
        assert!(db.recording(&item.id).is_ok());
        settings.history_enabled = false;
        db.set("settings", &settings).unwrap();
        item.asr_text = "private after stop".into();
        db.finish(&item).unwrap();
        assert!(db.list(1, 0).unwrap().is_empty());
        assert!(db.recording(&item.id).is_err());
    }

    #[test]
    fn a_profile_that_used_server_mode_opens_in_local_mode_with_its_history() {
        let dir = tempfile::tempdir().unwrap();
        let db = Store::open(dir.path()).unwrap();
        db.set(
            "settings",
            &json!({"workMode":"server","server.url":"https://old.invalid","server.aiSource":"managed","aiEnabled":true,"theme":"dark","activePresetId":"faithful"}),
        )
        .unwrap();
        db.set("device", &"offhand-old").unwrap();
        let mut item = Record::new(&db.prefs().unwrap(), 16000, "dictate");
        item.status = "done".into();
        item.asr_text = "a correction to keep".into();
        item.meta
            .insert("correctionServer".into(), json!("https://old.invalid"));
        item.meta
            .insert("asrCorrectedText".into(), json!("typed by hand"));
        db.begin(&Preferences::default(), &mut item, &[1; 16000])
            .unwrap();
        db.lock()
            .execute_batch("CREATE TABLE correction_receipts(correction_id TEXT)")
            .unwrap();
        drop(db);

        let db = Store::open(dir.path()).unwrap();
        let prefs = db.prefs().unwrap();
        prefs.check().unwrap();
        assert_eq!(prefs.work_mode, "local");
        assert!(
            !prefs.ai_enabled,
            "the server did the cleanup, not a provider"
        );
        assert_eq!(prefs.theme, "dark");
        assert_eq!(prefs.text("activePresetId"), "light");
        assert!(!prefs.extra.keys().any(|key| key.starts_with("server.")));
        assert!(db.get::<Value>("device").unwrap().is_null());
        assert!(db.recording(&item.id).is_ok());
        let saved = db.list(1, 0).unwrap().remove(0);
        assert_eq!(saved.asr_text, item.asr_text);
        assert!(!saved.meta.contains_key("correctionServer"));
        assert_eq!(saved.meta["asrCorrectedText"], "typed by hand");
        db.set(
            "settings",
            &json!({"workMode":"server","server.aiSource":"custom","aiEnabled":true}),
        )
        .unwrap();
        db.delete(&item.id).unwrap();
        assert!(db.list(1, 0).unwrap().is_empty());
        drop(db);
        let prefs = Store::open(dir.path()).unwrap().prefs().unwrap();
        assert!(prefs.work_mode == "local" && prefs.ai_enabled);
    }

    #[test]
    fn disable_retention_before_stop_wins() {
        let dir = tempfile::tempdir().unwrap();
        let db = Store::open(dir.path()).unwrap();
        let start = Preferences::default();
        for keep in [true, false] {
            let mut item = Record::new(&start, 9000, "dictate");
            db.set(
                "settings",
                &Preferences {
                    history_enabled: keep,
                    audio_retention_enabled: false,
                    ..start.clone()
                },
            )
            .unwrap();
            db.begin(&start, &mut item, &[1; 9000]).unwrap();
            assert!(db.recording(&item.id).is_err());
            assert_eq!(
                db.list(10, 0).unwrap().iter().any(|r| r.id == item.id),
                keep
            );
        }
    }
    #[test]
    fn crash_on_stop_keeps_one_retryable_clip_unless_disabled() {
        for (history, audio) in [(true, true), (true, false), (false, true), (false, false)] {
            let dir = tempfile::tempdir().unwrap();
            let prefs = Preferences {
                history_enabled: history,
                audio_retention_enabled: audio,
                ..Preferences::default()
            };
            let db = Store::open(dir.path()).unwrap();
            let pcm = [1, -5, 400, 30_000, -20_000];
            let mut item = Record::new(&prefs, pcm.len(), "dictate");
            db.begin(&prefs, &mut item, &pcm).unwrap();
            drop(db);
            let db = Store::open(dir.path()).unwrap();
            let records = db.list(5, 0).unwrap();
            assert_eq!(records.len(), usize::from(history));
            if history {
                assert_eq!(records[0].status, "interrupted");
                assert_eq!(records[0].has_audio, audio)
            }
            if history && audio {
                assert_eq!(read_pcm(&db.recording(&item.id).unwrap()).unwrap(), pcm)
            } else {
                assert!(db.recording(&item.id).is_err())
            }
            db.delete(&item.id).unwrap();
            item.asr_text = "late".into();
            db.finish(&item).unwrap();
            assert!(db.list(5, 0).unwrap().is_empty());
            assert!(db.recording(&item.id).is_err());
        }
    }
    #[test]
    fn upgrade_preserves_existing_recording_ages_without_resetting_on_reopen() {
        let dir = tempfile::tempdir().unwrap();
        let db = Connection::open(dir.path().join("profile.sqlite3")).unwrap();
        db.execute_batch(
            "CREATE TABLE history(id TEXT PRIMARY KEY, timestamp INTEGER NOT NULL, data TEXT NOT NULL);
             CREATE TABLE audio(id TEXT PRIMARY KEY REFERENCES history(id) ON DELETE CASCADE, wav BLOB NOT NULL);",
        ).unwrap();
        for (id, age_days) in [("older", 10), ("recent", 1)] {
            let row = Record {
                id: id.into(),
                timestamp: now() - age_days * 86_400_000,
                has_audio: true,
                ..Record::default()
            };
            db.execute(
                "INSERT INTO history VALUES(?,?,?)",
                params![id, row.timestamp, serde_json::to_string(&row).unwrap()],
            )
            .unwrap();
            db.execute(
                "INSERT INTO audio VALUES(?,?)",
                params![id, wav(&[42]).unwrap()],
            )
            .unwrap();
        }
        drop(db);
        drop(Store::open(dir.path()).unwrap());
        let db = Store::open(dir.path()).unwrap();
        db.expire(7).unwrap();
        assert!(db.recording("older").is_err());
        assert_eq!(read_pcm(&db.recording("recent").unwrap()).unwrap(), [42]);
        let records = db.list(2, 0).unwrap();
        assert!(records[0].has_audio);
        assert!(!records[1].has_audio);
    }

    #[test]
    fn expiry_returns_recording_space_and_keeps_transcripts_and_recent_audio() {
        for upgrade in [false, true] {
            let dir = tempfile::tempdir().unwrap();
            let file = dir.path().join("profile.sqlite3");
            if upgrade {
                let old = Connection::open(&file).unwrap();
                old.execute_batch(
                    "PRAGMA auto_vacuum=NONE;
                     CREATE TABLE kv(name TEXT PRIMARY KEY, data TEXT NOT NULL);",
                )
                .unwrap();
            }
            let db = Store::open(dir.path()).unwrap();
            let prefs = Preferences::default();
            let mut old = Record::new(&prefs, 524_288, "dictate");
            old.asr_text = "keep this text".into();
            old.status = "done".into();
            db.begin(&prefs, &mut old, &vec![7; 524_288]).unwrap();
            db.lock()
                .execute("UPDATE audio SET saved_at=0 WHERE id=?", [&old.id])
                .unwrap();
            let mut recent = Record::new(&prefs, 4, "dictate");
            recent.status = "done".into();
            db.begin(&prefs, &mut recent, &[1, 2, 3, 4]).unwrap();
            drop(db);

            let bytes = || {
                std::fs::metadata(&file).unwrap().len()
                    + std::fs::metadata(dir.path().join("profile.sqlite3-wal"))
                        .map_or(0, |m| m.len())
            };
            let before = bytes();
            let db = Store::open(dir.path()).unwrap();
            db.expire(7).unwrap();
            assert!(
                bytes() + 900_000 < before,
                "recording storage not released (upgrade={upgrade})"
            );
            let saved = db
                .list(2, 0)
                .unwrap()
                .into_iter()
                .find(|r| r.id == old.id)
                .unwrap();
            assert_eq!(saved.asr_text, "keep this text");
            assert!(!saved.has_audio);
            assert_eq!(
                read_pcm(&db.recording(&recent.id).unwrap()).unwrap(),
                [1, 2, 3, 4]
            );
        }
    }

    #[test]
    fn expiry_during_recognition_keeps_text_without_a_dangling_player() {
        let dir = tempfile::tempdir().unwrap();
        let db = Store::open(dir.path()).unwrap();
        let prefs = Preferences::default();
        let mut old = Record::new(&prefs, 8_000, "dictate");
        db.begin(&prefs, &mut old, &[0; 8000]).unwrap();
        db.expire_before(now() + 86_400_000).unwrap();
        old.asr_text = "recovered".into();
        old.status = "done".into();
        db.finish(&old).unwrap();
        let saved = db.list(1, 0).unwrap().remove(0);
        assert_eq!(saved.asr_text, "recovered");
        assert!(!saved.has_audio);
        assert!(db.recording(&saved.id).is_err());
    }
}
