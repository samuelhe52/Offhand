mod export;
#[cfg(test)]
mod tests;

use crate::{
    store::{message, now, read_pcm, Record, Store},
    tasks::spawn_blocking,
    App,
};
use chrono::{DateTime, Local, Timelike};
use regex::RegexBuilder;
use rusqlite::{params, Connection, OpenFlags};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::{
    collections::BTreeMap,
    path::PathBuf,
    sync::atomic::{AtomicBool, Ordering},
};

const CHANGED: &str = "record_changed";
const BUSY: &str = "app_busy";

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
    serde_json::from_str(data).map_err(|_| "Invalid History entry".into())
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
                "SELECT data FROM dictations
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

fn canceled(db: &Connection, limit: u32, offset: u32) -> Result<Vec<Record>, String> {
    let mut statement = db
        .prepare(
            "SELECT data FROM history WHERE json_extract(data,'$.status')='canceled'
             ORDER BY timestamp DESC, rowid DESC LIMIT ? OFFSET ?",
        )
        .map_err(message)?;
    let mut rows = statement.query([limit, offset]).map_err(message)?;
    let mut records = Vec::new();
    while let Some(row) = rows.next().map_err(message)? {
        records.push(decode(
            row.get_ref(0).map_err(message)?.as_str().map_err(message)?,
        )?);
    }
    Ok(records)
}
pub async fn query_history(
    app: &App,
    limit: u32,
    offset: u32,
    keyword: Option<String>,
    favorite_only: Option<bool>,
    canceled_only: bool,
) -> Result<Vec<Record>, String> {
    let core = app.core.clone();
    spawn_blocking(move || {
        if canceled_only {
            return canceled(&reader(&core.store)?, limit, offset);
        }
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

/// What the interface shows of a time of History.
#[derive(Default, Serialize)]
pub struct Statistics {
    /// By the day in the person's own time zone, such as `2026-12-24`.
    days: BTreeMap<String, Day>,
    /// Today's words by local hour, even when Home asks for all of History.
    hours: [u64; 24],
    /// How many dictations each app and each style had.
    apps: BTreeMap<String, u64>,
    presets: BTreeMap<String, u64>,
}

#[derive(Default, Serialize)]
pub struct Day {
    count: u64,
    words: u64,
    /// The words again, by how long they take to type.
    typed: f64,
    /// Seconds of speech, and then of waiting for the text.
    talking: f64,
    waiting: f64,
}

/// A Chinese character takes about two thirds of the keys of an English word:
/// three letters of pinyin and, for every other one, the space that picks it.
const CHARACTER: f64 = 2. / 3.;

/// How many words `text` has, and how many English words take as long to type.
/// As in a word processor, each Chinese character counts as a word.
fn count_words(text: &str) -> (u64, f64) {
    let (mut words, mut characters, mut inside) = (0u64, 0u64, false);
    for c in text.chars() {
        if matches!(c, '\u{3040}'..='\u{30ff}' | '\u{3400}'..='\u{9fff}' | '\u{f900}'..='\u{faff}' | '\u{20000}'..='\u{3ffff}')
        {
            characters += 1;
            inside = false;
        } else if c.is_alphanumeric() {
            words += u64::from(!inside);
            inside = true;
        } else if !matches!(c, '\'' | '’' | '-' | '_' | '.' | '\u{300}'..='\u{36f}') {
            // Those stand inside of words, as in "don't" and "3.14", or are
            // accents.
            inside = false;
        }
    }
    (
        words + characters,
        words as f64 + characters as f64 * CHARACTER,
    )
}

fn totals(db: &Connection, since: Option<i64>) -> Result<Statistics, String> {
    totals_on(db, since, Local::now().date_naive())
}

fn totals_on(
    db: &Connection,
    since: Option<i64>,
    today: chrono::NaiveDate,
) -> Result<Statistics, String> {
    let mut result = Statistics::default();
    // Every attempt counts as one. Only those with a text say how long the
    // person talked and waited. An edit of selected text counts by what was
    // said, because the person had written the rest before. An
    // answer takes its time however the question is asked.
    let mut statement = db.prepare("SELECT timestamp,
        CASE WHEN NOT coalesce(json_extract(data,'$.isEmpty'),0)
             AND coalesce(json_extract(data,'$.status'),'')!='processing'
             THEN coalesce(CASE WHEN json_extract(data,'$.action')='selection' THEN NULL
                           ELSE nullif(json_extract(data,'$.llmText'),'') END,
                           json_extract(data,'$.asrText'),'') ELSE '' END,
        coalesce(nullif(json_extract(data,'$.durationSec'),0),nullif(json_extract(data,'$.asrDurationSec'),0),json_extract(data,'$.audioDurationSec'),0),
        coalesce(json_extract(data,'$.asrMs'),0)
            +CASE WHEN json_extract(data,'$.action')='ask' THEN 0 ELSE coalesce(json_extract(data,'$.llmMs'),0) END,
        coalesce(nullif(json_extract(data,'$.appName'),''),json_extract(data,'$.appId')),
        coalesce(nullif(json_extract(data,'$.presetName'),''),nullif(json_extract(data,'$.promptPresetName'),''),
                 nullif(json_extract(data,'$.presetId'),''),json_extract(data,'$.promptPresetId'))
        FROM dictations WHERE timestamp>=?1").map_err(message)?;
    let mut rows = statement
        .query([since.unwrap_or(i64::MIN)])
        .map_err(message)?;
    while let Some(row) = rows.next().map_err(message)? {
        let Some(instant) = DateTime::from_timestamp_millis(row.get(0).map_err(message)?) else {
            continue;
        };
        let local = instant.with_timezone(&Local);
        let day = result
            .days
            .entry(local.date_naive().to_string())
            .or_default();
        day.count += 1;
        let (words, typed) = row
            .get_ref(1)
            .map_err(message)?
            .as_str()
            .map_or((0, 0.), count_words);
        if words > 0 {
            day.words += words;
            day.typed += typed;
            day.talking += row.get::<_, f64>(2).map_err(message)?.max(0.);
            day.waiting += row.get::<_, f64>(3).map_err(message)?.max(0.) / 1000.;
            if local.date_naive() == today {
                result.hours[local.hour() as usize] += words;
            }
        }
        for (index, counts) in [(4, &mut result.apps), (5, &mut result.presets)] {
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
    Ok(result)
}

pub async fn statistics(app: &App, since: Option<i64>) -> Result<Statistics, String> {
    let core = app.core.clone();
    spawn_blocking(move || totals(&reader(&core.store)?, since))
        .await
        .map_err(message)?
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
    let db = store.lock();
    let (before, mut record) = load(&db, id)?;
    if record.status == "canceled" {
        return Err(CHANGED.into());
    }
    if let Some(value) = patch.favorite {
        record.favorite = value;
    }
    if patch.llm_text.is_some() || patch.asr_text.is_some() {
        if record.status == "processing" {
            return Err(BUSY.into());
        }
        if let Some(text) = patch.asr_text {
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
        return Err("record_unchanged".into());
    }
    replace(&db, &before, &record)
}

pub async fn edit_record(app: &App, id: String, patch: Patch) -> Result<(), String> {
    let core = app.core.clone();
    let guard = app.maintenance.clone().try_read_owned().map_err(|_| BUSY)?;
    spawn_blocking(move || {
        let _guard = guard;
        edit(&core.store, &id, patch)
    })
    .await
    .map_err(message)??;
    app.shell.emit("history-changed", Value::Null);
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
    let (before, original) = load(&store.lock(), id)?;
    if original.status == "processing" {
        return Err(BUSY.into());
    }
    let pcm = read_pcm(&store.recording(id)?)?;
    let timestamp = original.timestamp;
    let favorite = original.favorite;
    let duration = original.duration_sec;
    let mut result = recognize(original, pcm)?;
    if result.id != id || result.timestamp != timestamp {
        return Err(CHANGED.into());
    }
    if result.status != "done"
        || (result.llm_text.trim().is_empty() && result.asr_text.trim().is_empty())
    {
        return Err("nothing_heard_again".into());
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
    result.char_count = display_text(&result).chars().count();
    replace(&store.lock(), &before, &result)
}

pub async fn retry_record(app: &App, id: String) -> Result<(), String> {
    let guard = app
        .maintenance
        .clone()
        .try_write_owned()
        .map_err(|_| BUSY)?;
    let handle = app.clone();
    spawn_blocking(move || {
        let _guard = guard;
        handle
            .busy
            .compare_exchange(false, true, Ordering::AcqRel, Ordering::Acquire)
            .map_err(|_| BUSY)?;
        let _busy = Busy(&handle.busy);
        let core = &handle.core;
        let (prefs, lease) = handle.recognition_settings()?;
        retry(&core.store, &id, |record, pcm| {
            crate::pipeline::retry(core, prefs, lease, record, pcm)
        })
    })
    .await
    .map_err(message)??;
    app.shell.emit("history-changed", Value::Null);
    Ok(())
}

pub async fn export_records(
    app: &App,
    path: PathBuf,
    format: export::Format,
    id: Option<String>,
    keyword: Option<String>,
    favorite_only: Option<bool>,
) -> Result<(), String> {
    let core = app.core.clone();
    let guard = app.maintenance.clone().try_read_owned().map_err(|_| BUSY)?;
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
