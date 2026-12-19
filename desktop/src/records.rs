mod correction;
mod export;
pub(crate) mod receipts;
#[cfg(test)]
mod tests;

use crate::{
    main_only,
    store::{message, now, read_pcm, Record, Store},
    State,
};
use chrono::{DateTime, Local, Timelike};
use regex::RegexBuilder;
use rusqlite::{params, Connection, OpenFlags};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::{
    collections::{BTreeMap, HashSet},
    path::PathBuf,
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc, LazyLock, Mutex,
    },
};
use tauri::{async_runtime::spawn_blocking, Emitter, Manager, WebviewWindow};

const CHANGED: &str = "This record changed or was deleted. Reopen it before continuing. / 记录已更改或删除，请重新打开。";
const BUSY: &str = "Wait for the current operation to finish. / 请等待当前操作完成。";

// A slow save destination or a large search must not hold up the recorder's
// commit. Each SELECT gets a consistent snapshot of the same WAL database.
fn reader(store: &Store) -> Result<Connection, String> {
    let path = store
        .lock()
        .path()
        .ok_or("History is unavailable")?
        .to_owned();
    Connection::open_with_flags(path, OpenFlags::SQLITE_OPEN_READ_ONLY).map_err(message)
}

fn field<'a>(record: &'a Record, names: &[&str]) -> &'a str {
    names
        .iter()
        .find_map(|key| record.meta.get(*key)?.as_str().filter(|v| !v.is_empty()))
        .unwrap_or("")
}

fn display_text(record: &Record) -> &str {
    if record.meta.get("isEmpty") == Some(&Value::Bool(true)) {
        ""
    } else if record.llm_text.is_empty() {
        &record.asr_text
    } else {
        &record.llm_text
    }
}

fn decode(data: &str) -> Result<Record, String> {
    let mut record: Record = serde_json::from_str(data).map_err(|_| "Invalid History entry")?;
    if !field(&record, &["asrCorrectionId"]).is_empty()
        && field(&record, &["correctionServer"]).is_empty()
    {
        record
            .meta
            .insert("correctionImported".into(), Value::Bool(true));
    }
    Ok(record)
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Filter {
    keyword: String,
    favorite_only: bool,
}

impl Filter {
    fn new(keyword: Option<String>, favorite_only: Option<bool>) -> Self {
        Self {
            keyword: keyword.unwrap_or_default(),
            favorite_only: favorite_only.unwrap_or(false),
        }
    }

    fn visit(
        &self,
        db: &Connection,
        limit: Option<u32>,
        mut offset: u32,
        mut emit: impl FnMut(Record) -> Result<(), String>,
    ) -> Result<u64, String> {
        let word = self.keyword.trim();
        let pattern = if word.is_empty() {
            None
        } else {
            Some(
                RegexBuilder::new(&regex::escape(word))
                    .case_insensitive(true)
                    .build()
                    .map_err(|_| "Search term is too long")?,
            )
        };
        // SQLite's lower() is ASCII only. With a search, paginate after
        // Unicode matching, not before. Never match the JSON field names.
        let (take, skip) = match pattern {
            None => (limit.map_or(-1, i64::from), std::mem::take(&mut offset)),
            Some(_) => (-1, 0),
        };
        let mut statement = db
            .prepare(
                "SELECT data FROM history
            WHERE (?1=0 OR json_extract(data,'$.favorite')=1)
            ORDER BY timestamp DESC, rowid DESC LIMIT ?2 OFFSET ?3",
            )
            .map_err(message)?;
        let mut rows = statement
            .query(params![self.favorite_only, take, skip])
            .map_err(message)?;
        let mut count = 0;
        while limit.is_none_or(|max| count < u64::from(max)) {
            let Some(row) = rows.next().map_err(message)? else {
                break;
            };
            let item = decode(row.get_ref(0).map_err(message)?.as_str().map_err(message)?)?;
            if let Some(re) = &pattern {
                if !re.is_match(&item.asr_text)
                    && !re.is_match(&item.llm_text)
                    && !re.is_match(&item.work_mode)
                    && !re.is_match(&item.id)
                    && !item
                        .meta
                        .values()
                        .any(|v| v.as_str().is_some_and(|s| re.is_match(s)))
                {
                    continue;
                }
                if offset > 0 {
                    offset -= 1;
                    continue;
                }
            }
            emit(item)?;
            count += 1;
        }
        Ok(count)
    }
}

#[tauri::command]
pub async fn query_history(
    window: WebviewWindow,
    state: tauri::State<'_, State>,
    limit: u32,
    offset: u32,
    keyword: Option<String>,
    favorite_only: Option<bool>,
) -> Result<Vec<Record>, String> {
    main_only(&window)?;
    let core = state.core.clone();
    spawn_blocking(move || {
        let mut records = Vec::new();
        Filter::new(keyword, favorite_only).visit(
            &reader(&core.store)?,
            Some(limit),
            offset,
            |record| {
                records.push(record);
                Ok(())
            },
        )?;
        Ok(records)
    })
    .await
    .map_err(message)?
}

#[derive(Default, Serialize)]
#[cfg_attr(test, derive(ts_rs::TS), ts(rename = "Totals"))]
#[serde(rename_all = "camelCase")]
pub struct Statistics {
    #[cfg_attr(test, ts(type = "number"))]
    characters: u64,
    seconds: f64,
    #[cfg_attr(test, ts(type = "number"))]
    count: u64,
    #[cfg_attr(test, ts(type = "number"))]
    transcripts: u64,
    active_days: usize,
    longest: f64,
    #[cfg_attr(test, ts(type = "number"))]
    first: i64,
    #[cfg_attr(test, ts(type = "number"))]
    last: i64,
    #[cfg_attr(test, ts(type = "number[]"))]
    hours: [u64; 24],
    #[cfg_attr(test, ts(type = "Record<string, number>"))]
    apps: BTreeMap<String, u64>,
    #[cfg_attr(test, ts(type = "Record<string, number>"))]
    modes: BTreeMap<String, u64>,
    #[cfg_attr(test, ts(type = "Record<string, number>"))]
    presets: BTreeMap<String, u64>,
}

fn totals(db: &Connection, since: Option<i64>) -> Result<Statistics, String> {
    let mut result = Statistics::default();
    let mut active_days = HashSet::new();
    // All saved attempts contribute to activity. Only takes with output
    // contribute to text, duration, and the per-transcript average.
    let mut statement = db.prepare("SELECT timestamp,
        CASE WHEN NOT coalesce(json_extract(data,'$.isEmpty'),0)
             AND coalesce(json_extract(data,'$.status'),'')!='processing'
             THEN coalesce(json_extract(data,'$.charCount'),0) ELSE 0 END,
        coalesce(nullif(json_extract(data,'$.durationSec'),0),nullif(json_extract(data,'$.asrDurationSec'),0),json_extract(data,'$.audioDurationSec'),0),
        coalesce(nullif(json_extract(data,'$.appName'),''),json_extract(data,'$.appId')),
        json_extract(data,'$.workMode'),
        coalesce(nullif(json_extract(data,'$.presetName'),''),nullif(json_extract(data,'$.promptPresetName'),''),
                 nullif(json_extract(data,'$.presetId'),''),json_extract(data,'$.promptPresetId'))
        FROM history WHERE timestamp>=?1").map_err(message)?;
    let mut rows = statement
        .query([since.unwrap_or(i64::MIN)])
        .map_err(message)?;
    while let Some(row) = rows.next().map_err(message)? {
        let timestamp: i64 = row.get(0).map_err(message)?;
        let characters = row.get::<_, u64>(1).map_err(message)?;
        if characters > 0 {
            let seconds = row.get::<_, f64>(2).map_err(message)?.max(0.);
            result.seconds += seconds;
            result.longest = result.longest.max(seconds);
            result.characters += characters;
            result.transcripts += 1;
        }
        if result.count == 0 || timestamp < result.first {
            result.first = timestamp;
        }
        if result.count == 0 || timestamp > result.last {
            result.last = timestamp;
        }
        result.count += 1;
        if let Some(instant) = DateTime::from_timestamp_millis(timestamp) {
            let local = instant.with_timezone(&Local);
            result.hours[local.hour() as usize] += 1;
            active_days.insert(local.date_naive());
        }
        for (index, counts) in [
            (3, &mut result.apps),
            (4, &mut result.modes),
            (5, &mut result.presets),
        ] {
            if let Ok(name) = row.get_ref(index).map_err(message)?.as_str() {
                if !name.is_empty() {
                    if let Some(count) = counts.get_mut(name) {
                        *count += 1;
                    } else {
                        counts.insert(name.to_owned(), 1);
                    }
                }
            }
        }
    }
    result.active_days = active_days.len();
    Ok(result)
}

#[tauri::command]
pub async fn statistics(
    window: WebviewWindow,
    state: tauri::State<'_, State>,
    since: Option<i64>,
) -> Result<Statistics, String> {
    main_only(&window)?;
    let core = state.core.clone();
    spawn_blocking(move || totals(&reader(&core.store)?, since))
        .await
        .map_err(message)?
}

// Do not let a deletion, second submission or transcript edit race a remote
// receipt. The mutex protects only the set, never the network operation.
static WRITING: LazyLock<Mutex<HashSet<Arc<str>>>> = LazyLock::new(Default::default);
struct Writing(Arc<str>);
impl Writing {
    fn begin(id: &str) -> Result<Self, String> {
        let id = Arc::<str>::from(id);
        if !WRITING.lock().unwrap().insert(id.clone()) {
            return Err(BUSY.into());
        }
        Ok(Self(id))
    }
}
impl Drop for Writing {
    fn drop(&mut self) {
        WRITING.lock().unwrap().remove(&self.0);
    }
}

pub(crate) fn remove(store: &Store, id: &str) -> Result<(), String> {
    let _writing = Writing::begin(id)?;
    store.delete(id)
}

fn load(db: &Connection, id: &str) -> Result<(String, Record), String> {
    let data: String = db
        .query_row("SELECT data FROM history WHERE id=?", [id], |row| {
            row.get(0)
        })
        .map_err(|_| CHANGED)?;
    let record = decode(&data)?;
    if record.id != id {
        return Err(CHANGED.into());
    }
    Ok((data, record))
}

fn replace(db: &Connection, before: &str, next: &Record) -> Result<(), String> {
    let affected = db
        .execute(
            "UPDATE history SET data=? WHERE id=? AND timestamp=? AND data=?",
            params![
                serde_json::to_string(next).map_err(message)?,
                next.id,
                next.timestamp,
                before
            ],
        )
        .map_err(message)?;
    if affected == 1 {
        Ok(())
    } else {
        Err(CHANGED.into())
    }
}

#[derive(Deserialize, Default)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Patch {
    favorite: Option<bool>,
    asr_text: Option<String>,
    llm_text: Option<String>,
}

fn edit(store: &Store, id: &str, patch: Patch) -> Result<(), String> {
    let _writing = Writing::begin(id)?;
    let db = store.lock();
    let (before, mut record) = load(&db, id)?;
    if let Some(value) = patch.favorite {
        record.favorite = value;
    }
    if patch.llm_text.is_some() || patch.asr_text.is_some() {
        if record.status == "processing" {
            return Err(BUSY.into());
        }
        if let Some(text) = patch.asr_text {
            if !field(&record, &["asrCorrectionId"]).is_empty() {
                return Err(CHANGED.into());
            }
            record.asr_text = text;
        }
        let text = if let Some(text) = patch.llm_text {
            record.llm_text = text;
            &record.llm_text
        } else if record.llm_text.is_empty() {
            &record.asr_text
        } else {
            &record.llm_text
        };
        record.char_count = text.chars().count();
        record
            .meta
            .insert("isEmpty".into(), json!(text.trim().is_empty()));
        record.meta.insert("manualEditedAt".into(), json!(now()));
    } else if patch.favorite.is_none() {
        return Err("No changes / 没有改动".into());
    }
    replace(&db, &before, &record)
}

#[tauri::command]
pub async fn edit_record(
    window: WebviewWindow,
    state: tauri::State<'_, State>,
    id: String,
    patch: Patch,
) -> Result<(), String> {
    main_only(&window)?;
    let core = state.core.clone();
    let guard = state
        .maintenance
        .clone()
        .try_read_owned()
        .map_err(|_| BUSY)?;
    spawn_blocking(move || {
        let _guard = guard;
        edit(&core.store, &id, patch)
    })
    .await
    .map_err(message)??;
    let _ = window.emit_to("main", "history-changed", ());
    Ok(())
}

struct Busy<'a>(&'a AtomicBool);
impl Drop for Busy<'_> {
    fn drop(&mut self) {
        self.0.store(false, Ordering::Release);
    }
}

fn retry(
    store: &Store,
    id: &str,
    recognize: impl FnOnce(Record, Vec<i16>) -> Result<Record, String>,
) -> Result<(), String> {
    let (before, mut original) = load(&store.lock(), id)?;
    if original.status == "processing" {
        return Err(BUSY.into());
    }
    let pcm = read_pcm(&store.recording(id)?)?;
    let timestamp = original.timestamp;
    let favorite = original.favorite;
    let duration = original.duration_sec;
    // A re-transcription changes the text, not ownership of a previous
    // submission. Keep its withdrawal information even if the route changes.
    let mut preserved = serde_json::Map::new();
    for key in [
        "asrCorrectionId",
        "asrCorrectedText",
        "asrCorrectionSubmittedAt",
        "correctionImported",
        "correctionServer",
        "asrCorrectionWithdrawnAt",
    ] {
        if let Some(value) = original.meta.remove(key) {
            preserved.insert(key.into(), value);
        }
    }
    let mut result = recognize(original, pcm)?;
    if result.id != id || result.timestamp != timestamp {
        return Err(CHANGED.into());
    }
    if result.status != "done"
        || (result.llm_text.trim().is_empty() && result.asr_text.trim().is_empty())
    {
        return Err(
            "No transcript returned. The original is unchanged. / 未返回转录文本，原记录未更改。"
                .into(),
        );
    }
    result.favorite = favorite;
    result.duration_sec = duration;
    result.has_audio = true;
    for key in [
        "manualEditedAt",
        "error",
        "failReason",
        "failReasonCode",
        "isEmpty",
    ] {
        result.meta.remove(key);
    }
    result.meta.extend(preserved);
    result.char_count = display_text(&result).chars().count();
    replace(&store.lock(), &before, &result)
}

#[tauri::command]
pub async fn retry_record(
    window: WebviewWindow,
    state: tauri::State<'_, State>,
    id: String,
) -> Result<(), String> {
    main_only(&window)?;
    let guard = state
        .maintenance
        .clone()
        .try_write_owned()
        .map_err(|_| BUSY)?;
    let app = window.app_handle().clone();
    spawn_blocking(move || {
        let _guard = guard;
        let state = app.state::<State>();
        state
            .busy
            .compare_exchange(false, true, Ordering::AcqRel, Ordering::Acquire)
            .map_err(|_| BUSY)?;
        let _busy = Busy(&state.busy);
        let core = &state.core;
        let (prefs, lease) = state.recognition_settings()?;
        retry(&core.store, &id, |record, pcm| {
            crate::pipeline::retry(core, prefs, lease, record, pcm)
        })
    })
    .await
    .map_err(message)??;
    let _ = window.emit_to("main", "history-changed", ());
    Ok(())
}

#[tauri::command]
pub async fn export_records(
    window: WebviewWindow,
    path: PathBuf,
    format: export::Format,
    id: Option<String>,
    keyword: Option<String>,
    favorite_only: Option<bool>,
) -> Result<(), String> {
    main_only(&window)?;
    let state = window.state::<State>();
    let core = state.core.clone();
    let guard = state
        .maintenance
        .clone()
        .try_read_owned()
        .map_err(|_| BUSY)?;
    spawn_blocking(move || {
        let _guard = guard;
        export::save(
            &core.store,
            &path,
            format,
            id.as_deref(),
            Filter::new(keyword, favorite_only),
        )
    })
    .await
    .map_err(message)?
}

#[tauri::command]
pub async fn correction(
    window: WebviewWindow,
    id: String,
    action: correction::Action,
    text: Option<String>,
    server: Option<String>,
    terms: Option<String>,
    consent: Option<bool>,
) -> Result<correction::Preview, String> {
    main_only(&window)?;
    let state = window.state::<State>();
    let core = state.core.clone();
    let guard = state
        .maintenance
        .clone()
        .try_read_owned()
        .map_err(|_| BUSY)?;
    let request = correction::Request {
        id,
        action,
        text,
        server,
        terms,
        consent: consent.unwrap_or(false),
    };
    let writing = request.reserve()?;
    let worker = core.clone();
    let prepared = spawn_blocking(move || request.prepare(&worker.store, || worker.device_id()))
        .await
        .map_err(message)??;
    let receipt = match prepared {
        correction::Prepared::Preview(info) => return Ok(info),
        correction::Prepared::Send(exchange) => exchange.send().await?,
    };
    let info = spawn_blocking(move || {
        let _guards = (guard, writing);
        receipt.save(&core.store)
    })
    .await
    .map_err(message)??;
    let _ = window.emit_to("main", "history-changed", ());
    Ok(info)
}
