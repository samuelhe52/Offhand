use super::{
    archive::valid_id, config, extension, message, prefs, records, selected, Store, INVALID,
    MAX_JSON, MAX_ZIP,
};
use crate::store::Record;
use rusqlite::{Connection, OpenFlags, OptionalExtension};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::{
    fs::File,
    io::{Read, Seek, Write},
    path::{Path, PathBuf},
    time::Instant,
};
use tempfile::NamedTempFile;
use zip::{write::SimpleFileOptions, CompressionMethod, ZipWriter};

#[derive(Deserialize)]
#[serde(tag = "mode", rename_all = "camelCase")]
pub enum Export {
    Settings,
    Selected {
        groups: Vec<String>,
        replacements: bool,
        presets: Vec<String>,
    },
    Full,
}

#[derive(Clone, Default, Serialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct Progress {
    phase: &'static str,
    processed_files: u64,
    processed_bytes: u64,
    total_files: u64,
    total_bytes: u64,
    percent: u64,
}

fn manifest(mut value: Value, kind: &str, version: u8) -> Value {
    value["kind"] = json!(kind);
    value["formatVersion"] = json!(version);
    value["appVersion"] = json!(env!("CARGO_PKG_VERSION"));
    value["exportedAt"] = json!(chrono::Utc::now().to_rfc3339());
    value
}

fn snapshot(store: &Store) -> Result<Connection, String> {
    // A WAL read transaction keeps the settings, records and clips consistent
    // without holding the app's writer mutex while compressing gigabytes.
    let path = store.lock().path().map(PathBuf::from).ok_or(INVALID)?;
    let db =
        Connection::open_with_flags(path, OpenFlags::SQLITE_OPEN_READ_ONLY).map_err(message)?;
    db.execute_batch("BEGIN").map_err(message)?;
    Ok(db)
}

fn zip_manifest(db: &Connection, history: bool, audio: bool) -> Result<Vec<u8>, String> {
    let mut data = manifest(config::export(prefs(db)?)?, "full", 1);
    data["scope"] = json!({"includeHistory":history, "includeAudio":audio});
    if history {
        let (seconds, chars): (f64, i64) = db.query_row(
            "SELECT total(json_extract(data,'$.durationSec')),coalesce(sum(json_extract(data,'$.charCount')),0) FROM history",
            [], |r| Ok((r.get(0)?, r.get(1)?))
        ).map_err(message)?;
        data["appSettings"]["stats"] = json!({"totalDurationSec":seconds,"totalChars":chars});
        for key in records::ARCHIVES {
            let archived: Option<String> = db
                .query_row(
                    "SELECT data FROM kv WHERE name=?",
                    [format!("archived.{key}")],
                    |row| row.get(0),
                )
                .optional()
                .map_err(message)?;
            data[key] = match archived {
                Some(raw) => serde_json::from_str(&raw).map_err(message)?,
                None => json!([]),
            };
        }
    }
    // Append History one record at a time. Hold only the encoded manifest and
    // one record instead of a second full, expanded copy of every transcript.
    let mut bytes = serde_json::to_vec(&data).map_err(message)?;
    if history {
        bytes.pop();
        bytes.extend_from_slice(b",\"history\":[");
        let mut stmt = db.prepare("SELECT data, ?1 AND EXISTS(SELECT 1 FROM audio WHERE audio.id=history.id) FROM history ORDER BY timestamp DESC, rowid DESC").map_err(message)?;
        let mut rows = stmt.query([audio]).map_err(message)?;
        let mut separator = false;
        while let Some(row) = rows.next().map_err(message)? {
            let record: Record =
                serde_json::from_str(row.get_ref(0).map_err(message)?.as_str().map_err(message)?)
                    .map_err(message)?;
            let entry = records::export_record(record, row.get(1).map_err(message)?)?;
            if separator {
                bytes.push(b',');
            }
            separator = true;
            serde_json::to_writer(&mut bytes, &entry).map_err(message)?;
            if bytes.len() > MAX_JSON as usize {
                return Err(INVALID.into());
            }
        }
        bytes.extend_from_slice(b"]}");
    }
    if bytes.len() > MAX_JSON as usize {
        return Err(INVALID.into());
    }
    Ok(bytes)
}

// A local All Data export includes previously unlinked clips. WebDAV is a
// separate opt-in for History audio; don't upload folder contents there.
fn loose_clips(db: &Connection, root: &Path) -> Result<Vec<(PathBuf, u64)>, String> {
    let mut clips = Vec::new();
    let mut stmt = db
        .prepare("SELECT name,data FROM kv WHERE name GLOB 'restored.audio.Clips-*'")
        .map_err(message)?;
    let mut rows = stmt.query([]).map_err(message)?;
    while let Some(row) = rows.next().map_err(message)? {
        let key: String = row.get(0).map_err(message)?;
        let name = key
            .strip_prefix("restored.audio.")
            .filter(|n| valid_id(n))
            .ok_or(INVALID)?;
        let dir = root.join(name);
        if !dir.try_exists().map_err(message)? || !dir.symlink_metadata().map_err(message)?.is_dir()
        {
            continue;
        }
        let names: Vec<String> =
            serde_json::from_str(row.get_ref(1).map_err(message)?.as_str().map_err(message)?)
                .map_err(message)?;
        for name in names {
            if !super::archive::safe_name(&name) {
                return Err(INVALID.into());
            }
            let path = dir.join(name);
            if !path.try_exists().map_err(message)? {
                continue;
            }
            let meta = path.symlink_metadata().map_err(message)?;
            if !meta.is_file() {
                continue;
            }
            if meta.len() > super::archive::MAX_WAV || clips.len() >= 200_000 {
                return Err(INVALID.into());
            }
            clips.push((path, meta.len()));
        }
    }
    Ok(clips)
}

fn pack(
    store: &Store,
    file: &mut File,
    history: bool,
    audio: bool,
    folder: Option<&Path>,
    mut emit: impl FnMut(Progress),
) -> Result<(), String> {
    let mut progress = Progress {
        phase: "packingData",
        percent: 3,
        ..Default::default()
    };
    emit(progress.clone());
    let db = snapshot(store)?;
    let data = zip_manifest(&db, history, audio)?;
    let mut zip = ZipWriter::new(file);
    let options = SimpleFileOptions::default()
        .compression_method(CompressionMethod::Deflated)
        .unix_permissions(0o600);
    zip.start_file("backup.json", options).map_err(message)?;
    zip.write_all(&data).map_err(message)?;
    let length = data.len() as u64;
    drop(data);
    if audio {
        (progress.total_files, progress.total_bytes) = db
            .query_row(
                "SELECT count(*),coalesce(sum(length(wav)),0) FROM audio",
                [],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .map_err(message)?;
        let loose = folder
            .map(|root| loose_clips(&db, root))
            .transpose()?
            .unwrap_or_default();
        progress.total_files += loose.len() as u64;
        progress.total_bytes += loose.iter().map(|(_, len)| len).sum::<u64>();
        if progress.total_bytes + length > MAX_ZIP || progress.total_files > 200_000 {
            return Err(INVALID.into());
        }
        progress.phase = "packingAudio";
        progress.percent = 10;
        emit(progress.clone());
        let mut stmt = db
            .prepare("SELECT id,wav FROM audio ORDER BY rowid")
            .map_err(message)?;
        let mut rows = stmt.query([]).map_err(message)?;
        let mut last = Instant::now();
        while let Some(row) = rows.next().map_err(message)? {
            let id = row.get_ref(0).map_err(message)?.as_str().map_err(message)?;
            if !valid_id(id) {
                return Err(INVALID.into());
            }
            let wav = row
                .get_ref(1)
                .map_err(message)?
                .as_blob()
                .map_err(message)?;
            zip.start_file(format!("audio/{id}.wav"), options)
                .map_err(message)?;
            zip.write_all(wav).map_err(message)?;
            progress.processed_files += 1;
            progress.processed_bytes += wav.len() as u64;
            if last.elapsed().as_millis() >= 120 || progress.processed_files == progress.total_files
            {
                progress.percent = 10 + 86 * progress.processed_bytes / progress.total_bytes.max(1);
                emit(progress.clone());
                last = Instant::now();
            }
        }
        let mut buffer = Vec::new();
        for (path, len) in loose {
            buffer.clear();
            File::open(path)
                .map_err(message)?
                .take(len + 1)
                .read_to_end(&mut buffer)
                .map_err(message)?;
            if buffer.len() as u64 != len {
                return Err(super::CHANGED.into());
            }
            super::archive::validate_wav(&buffer)?;
            // Give every unlinked member an independent key, even if multiple
            // imports shared a basename with each other or a current History ID.
            zip.start_file(format!("audio/{}.wav", uuid::Uuid::new_v4()), options)
                .map_err(message)?;
            zip.write_all(&buffer).map_err(message)?;
            progress.processed_files += 1;
            progress.processed_bytes += len;
            if last.elapsed().as_millis() >= 120 || progress.processed_files == progress.total_files
            {
                progress.percent = 10 + 86 * progress.processed_bytes / progress.total_bytes.max(1);
                emit(progress.clone());
                last = Instant::now();
            }
        }
    }
    progress.phase = "finalizing";
    progress.percent = 98;
    emit(progress);
    let file = zip.finish().map_err(message)?;
    if file.metadata().map_err(message)?.len() > MAX_ZIP {
        return Err(INVALID.into());
    }
    Ok(())
}

pub fn write_zip(store: &Store, path: &Path, history: bool, audio: bool) -> Result<(), String> {
    // The DAV caller owns this temporary file (including failed uploads).
    let mut file = File::create(path).map_err(message)?;
    pack(store, &mut file, history, audio, None, |_| {})
}

pub(super) fn local(
    store: &Store,
    root: &Path,
    path: &Path,
    selection: Export,
    emit: impl FnMut(Progress),
) -> Result<(), String> {
    let ext = if matches!(selection, Export::Full) {
        "zip"
    } else {
        "json"
    };
    if !extension(path, ext) || !path.is_absolute() {
        return Err(INVALID.into());
    }
    let mut draft = NamedTempFile::new_in(path.parent().ok_or(INVALID)?).map_err(message)?;
    let file = draft.as_file_mut();
    match selection {
        Export::Full => pack(store, file, true, true, Some(root), emit)?,
        settings => {
            let prefs = store.prefs()?;
            let data = if let Export::Selected {
                groups,
                replacements,
                presets,
            } = settings
            {
                let items = selected::export(&prefs, &groups, replacements, &presets)?;
                manifest(json!({"scope":"selected", "items":items}), "config", 2)
            } else {
                manifest(config::export(prefs)?, "config", 1)
            };
            let mut writer = std::io::BufWriter::new(file);
            serde_json::to_writer_pretty(&mut writer, &data).map_err(message)?;
            writer.flush().map_err(message)?;
            if writer.stream_position().map_err(message)? > MAX_JSON {
                return Err(INVALID.into());
            }
        }
    }
    draft.as_file().sync_all().map_err(message)?;
    draft.persist(path).map_err(message)?;
    Ok(())
}
