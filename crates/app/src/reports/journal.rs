use super::Occurrence;
use crate::{preferences::Preferences, store::message};
use chrono::{DateTime, Days, Local, NaiveDate, TimeDelta};
use serde::Serialize;
use serde_json::{json, Value};
use std::{
    collections::BTreeMap,
    fs::{self, OpenOptions},
    io::{Read, Write},
    path::{Path, PathBuf},
    sync::Mutex,
};

// A file is one local calendar day. Keep the newer half if a repeated fault
// fills today's log, so even 90 days stay well below the report size limit.
const FILE_LIMIT: usize = 256 * 1024;
const VIEW_LIMIT: usize = 200 * 1024;
static FILES: Mutex<()> = Mutex::new(());

pub(super) fn retention(p: &Preferences) -> u64 {
    p.extra
        .get("logRetentionDays")
        .and_then(Value::as_u64)
        .filter(|days| matches!(*days, 7 | 15 | 30 | 90))
        .unwrap_or(30)
}

#[derive(Serialize)]
pub(super) struct Entry {
    #[serde(skip)]
    time: DateTime<Local>,
    ts: String,
    level: &'static str,
    module: &'static str,
    title: &'static str,
}

impl Entry {
    // Use the same closed vocabulary on BOTH sides of the disk boundary. The
    // archive must never contain even a single unchecked line from a log file.
    pub(super) fn new(time: DateTime<Local>, level: &str, event: &str) -> Option<Self> {
        let level = match level {
            "info" => "info",
            "warn" => "warn",
            "error" => "error",
            _ => return None,
        };
        let (module, title) = match event {
            "startup" => ("app", "startup"),
            "profile_copied" => ("app", "profile_copied"),
            "interface_error" => ("app", "interface_error"),
            "capture_error" => ("recorder", "capture_error"),
            "recognition_error" => ("asr", "recognition_error"),
            "ai_error" => ("ai", "ai_error"),
            "timeout" => ("recorder", "timeout"),
            "paste_failed" => ("insertion", "paste_failed"),
            "copy_failed" => ("insertion", "copy_failed"),
            "storage_error" => ("storage", "storage_error"),
            "webdav_backup_failed" => ("webdav", "webdav_backup_failed"),
            _ => return None,
        };
        Some(Self {
            time,
            ts: time.format("%Y-%m-%d %H:%M:%S%.3f").to_string(),
            level,
            module,
            title,
        })
    }

    fn parse(line: &str) -> Option<Self> {
        let mut parts = line.split(' ');
        let time = DateTime::from_timestamp_millis(parts.next()?.parse().ok()?)?;
        let entry = Self::new(time.with_timezone(&Local), parts.next()?, parts.next()?)?;
        parts.next().is_none().then_some(entry)
    }

    fn write_line(&self, writer: &mut impl Write) -> Result<(), String> {
        writeln!(
            writer,
            "[{}] [{}] [{}] {}",
            self.ts, self.level, self.module, self.title
        )
        .map_err(message)
    }
}

pub(super) fn ensure_dir(dir: &Path) -> Result<(), String> {
    let mut builder = fs::DirBuilder::new();
    #[cfg(unix)]
    {
        use std::os::unix::fs::DirBuilderExt;
        builder.mode(0o700);
    }
    builder.recursive(true).create(dir).map_err(message)?;
    if !dir.symlink_metadata().map_err(message)?.is_dir() {
        return Err("Invalid log directory".into());
    }
    Ok(())
}

fn filename(day: NaiveDate) -> String {
    format!("offhand-{day}.log")
}

fn retained(dir: &Path, today: NaiveDate, days: u64) -> Result<Vec<PathBuf>, String> {
    ensure_dir(dir)?;
    let start = today - Days::new(days - 1);
    let mut paths = Vec::new();
    for item in fs::read_dir(dir).map_err(message)? {
        let item = item.map_err(message)?;
        if !item.file_type().map_err(message)?.is_file() {
            continue;
        }
        let name = item.file_name();
        let Some(name) = name.to_str() else {
            continue;
        };
        let Ok(day) = NaiveDate::parse_from_str(name, "offhand-%Y-%m-%d.log") else {
            continue;
        };
        if filename(day) != name {
            continue;
        }
        if day < start {
            fs::remove_file(item.path()).map_err(message)?;
        } else if day <= today {
            paths.push(item.path());
        }
    }
    paths.sort_unstable();
    Ok(paths)
}

pub(super) fn append(dir: &Path, days: u64, entry: Entry) -> Result<(), String> {
    let _guard = FILES.lock().map_err(message)?;
    let day = entry.time.date_naive();
    retained(dir, day, days)?;
    let path = dir.join(filename(day));
    if path.symlink_metadata().is_ok_and(|m| !m.is_file()) {
        return Err("Invalid log file".into());
    }
    let line = format!(
        "{} {} {}\n",
        entry.time.timestamp_millis(),
        entry.level,
        entry.title
    );
    let mut options = OpenOptions::new();
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    let mut file = options
        .append(true)
        .create(true)
        .open(&path)
        .map_err(message)?;
    let size = file.metadata().map_err(message)?.len();
    if size + line.len() as u64 <= FILE_LIMIT as u64 {
        return file.write_all(line.as_bytes()).map_err(message);
    }
    drop(file);
    let mut rotated = tempfile::NamedTempFile::new_in(dir).map_err(message)?;
    if size <= FILE_LIMIT as u64 {
        let bytes = fs::read(&path).map_err(message)?;
        let tail = &bytes[bytes.len() / 2..];
        if let Some(end) = tail.iter().position(|b| *b == b'\n') {
            rotated.write_all(&tail[end + 1..]).map_err(message)?;
        }
    }
    rotated.write_all(line.as_bytes()).map_err(message)?;
    rotated.persist(path).map_err(message)?;
    Ok(())
}

pub(super) struct Snapshot {
    pub entries: Vec<Entry>,
    pub summary: Value,
}

fn read_entries<'a>(
    path: &Path,
    bytes: &'a mut Vec<u8>,
    earliest: NaiveDate,
    now: DateTime<Local>,
) -> Result<impl DoubleEndedIterator<Item = Entry> + 'a, String> {
    bytes.clear();
    fs::File::open(path)
        .map_err(message)?
        .take(FILE_LIMIT as u64)
        .read_to_end(bytes)
        .map_err(message)?;
    Ok(bytes.split(|b| *b == b'\n').filter_map(move |line| {
        if line.len() > 64 {
            return None;
        }
        let entry = Entry::parse(std::str::from_utf8(line).ok()?)?;
        (entry.time.date_naive() >= earliest && entry.time <= now).then_some(entry)
    }))
}

// The log viewer needs the tail, not all retained events. Read newer files
// first, stopping as soon as the displayed line budget is exhausted.
pub(super) fn recent(dir: &Path, days: u64) -> Result<Value, String> {
    let _guard = FILES.lock().map_err(message)?;
    let now = Local::now();
    let paths = retained(dir, now.date_naive(), days)?;
    let earliest = now.date_naive() - Days::new(days - 1);
    let mut bytes = Vec::new();
    let mut display = Vec::new();
    let mut events = Vec::new();
    'files: for path in paths.iter().rev() {
        for event in read_entries(path, &mut bytes, earliest, now)?.rev() {
            let before = display.len();
            event.write_line(&mut display)?;
            if display.len() > VIEW_LIMIT {
                display.truncate(before);
                break 'files;
            }
            if events.len() < 120 {
                events.push(event);
            }
        }
    }
    let text = String::from_utf8(display).map_err(message)?;
    Ok(json!({"events": events, "text": text.trim_end()}))
}

pub(super) fn snapshot(
    dir: &Path,
    days: u64,
    occurrence: Occurrence,
    now: DateTime<Local>,
) -> Result<Snapshot, String> {
    let _guard = FILES.lock().map_err(message)?;
    let paths = retained(dir, now.date_naive(), days)?;
    let earliest = now.date_naive() - Days::new(days - 1);
    let mut entries = Vec::new();
    let mut errors = 0;
    let mut warnings = 0;
    let mut counts = BTreeMap::new();
    let mut bytes = Vec::new();
    for path in &paths {
        for entry in read_entries(path, &mut bytes, earliest, now)? {
            let date = entry.time.date_naive();
            match occurrence {
                Occurrence::Hour if entry.time < now - TimeDelta::hours(1) => continue,
                Occurrence::Today if date != now.date_naive() => continue,
                _ => {}
            }
            match entry.level {
                "error" => errors += 1,
                "warn" => warnings += 1,
                _ => {}
            }
            *counts.entry(entry.module).or_insert(0usize) += 1;
            entries.push(entry);
        }
    }
    drop(_guard);
    entries.sort_by_key(|e| e.time);
    let modules: Vec<_> = counts
        .into_iter()
        .map(|(module, count)| json!({"module": module, "count": count}))
        .collect();
    let platform = if cfg!(windows) {
        "win32"
    } else if cfg!(target_os = "macos") {
        "darwin"
    } else {
        std::env::consts::OS
    };
    let summary = json!({
        "generatedAt": now.format("%Y-%m-%d %H:%M:%S").to_string(),
        "retentionDays": days, "filesScanned": paths.len(), "totalTimelineEntries": entries.len(),
        "issueWindowLabel": occurrence.label(),
        "rangeStart": entries.first().map(|e| &e.ts), "rangeEnd": entries.last().map(|e| &e.ts),
        "systemInfo": {"platform": platform, "appVersion": env!("CARGO_PKG_VERSION")},
        "summary": {"errors": errors, "warnings": warnings, "modules": modules,
                    "lastError": entries.iter().rev().find(|e| e.level == "error")}
    });
    Ok(Snapshot { entries, summary })
}

impl Snapshot {
    pub(super) fn write_log(&self, writer: &mut impl Write) -> Result<(), String> {
        for entry in &self.entries {
            entry.write_line(writer)?;
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn scheduled_backup_failure_is_visible_without_server_details() {
        let dir = tempfile::tempdir().unwrap();
        let now = Local::now();
        let event = Entry::new(now, "error", "webdav_backup_failed").unwrap();
        append(dir.path(), 7, event).unwrap();
        let detail = "webdav_backup_failed https://user:secret@example.org/";
        assert!(Entry::new(now, "error", detail).is_none());
        let path = dir.path().join(filename(now.date_naive()));
        let mut file = OpenOptions::new().append(true).open(path).unwrap();
        writeln!(file, "{} error {detail}", now.timestamp_millis()).unwrap();

        let timeline = recent(dir.path(), 7).unwrap();
        assert_eq!(timeline["events"][0]["title"], "webdav_backup_failed");
        assert!(!timeline.to_string().contains("secret"));
        let view = snapshot(dir.path(), 7, Occurrence::Hour, now).unwrap();
        assert_eq!(view.summary["summary"]["errors"], 1);
        let mut report = Vec::new();
        view.write_log(&mut report).unwrap();
        let text = String::from_utf8(report).unwrap();
        assert!(text.contains("[webdav] webdav_backup_failed"));
        assert!(!text.contains("secret"));
    }

    #[test]
    fn limits_time_and_sanitizes_existing_files_before_display_and_packaging() {
        let dir = tempfile::tempdir().unwrap();
        let now = NaiveDate::from_ymd_opt(2026, 5, 17)
            .unwrap()
            .and_hms_opt(15, 0, 0)
            .unwrap()
            .and_local_timezone(Local)
            .earliest()
            .unwrap();
        let old = dir.path().join(filename(now.date_naive() - Days::new(7)));
        fs::write(&old, "expired").unwrap();
        let unrelated = dir.path().join("unrelated.log");
        fs::write(&unrelated, "leave in place").unwrap();
        for (minutes, level, title) in [
            (61, "info", "startup"),
            (60, "warn", "timeout"),
            (2, "error", "ai_error"),
        ] {
            append(
                dir.path(),
                7,
                Entry::new(now - TimeDelta::minutes(minutes), level, title).unwrap(),
            )
            .unwrap();
        }
        let path = dir.path().join(filename(now.date_naive()));
        let mut file = OpenOptions::new().append(true).open(path).unwrap();
        writeln!(
            file,
            "{} error storage_error secret\n{} warn secret",
            now.timestamp_millis(),
            now.timestamp_millis()
        )
        .unwrap();
        let view = snapshot(dir.path(), 7, Occurrence::Hour, now).unwrap();
        assert_eq!(view.summary["summary"]["warnings"], 1);
        assert_eq!(view.summary["summary"]["errors"], 1);
        let mut report = vec![];
        view.write_log(&mut report).unwrap();
        let text = String::from_utf8(report).unwrap();
        assert!(text.contains("timeout") && text.contains("ai_error"));
        assert!(!text.contains("secret") && !text.contains("startup"));
        assert!(Entry::new(now, "error", "storage_error secret").is_none());
        assert!(!old.exists() && unrelated.exists());
    }
}
