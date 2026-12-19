use super::{display_text, field, message, reader, Filter, Record, Store};
use chrono::{SecondsFormat, Utc};
use serde::Deserialize;
use std::{
    borrow::Cow,
    io::{BufWriter, Write},
    path::{Component, Path},
};
use tempfile::NamedTempFile;

#[derive(Clone, Copy, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Format {
    Txt,
    Json,
    Csv,
    Wav,
}

impl Format {
    fn extension(self) -> &'static str {
        match self {
            Self::Txt => "txt",
            Self::Json => "json",
            Self::Csv => "csv",
            Self::Wav => "wav",
        }
    }
}

pub(super) fn save(
    store: &Store,
    path: &Path,
    format: Format,
    id: Option<&str>,
    filter: Filter,
) -> Result<(), String> {
    let extension = format.extension();
    if !path.is_absolute()
        || path
            .components()
            .any(|part| matches!(part, Component::ParentDir))
        || !path
            .extension()
            .and_then(|v| v.to_str())
            .is_some_and(|v| v.eq_ignore_ascii_case(extension))
        || path.is_symlink()
        || (cfg!(windows)
            && path
                .file_name()
                .is_some_and(|name| name.to_string_lossy().contains(':')))
    {
        return Err(format!(
            "Choose a .{extension} file. / 请选择 .{extension} 文件。"
        ));
    }
    if matches!(format, Format::Wav) != id.is_some() {
        return Err("Choose one recording for WAV export. / 导出 WAV 时请选择一条录音。".into());
    }
    // Write beside the destination, not on top of an existing export. A failed
    // read, write or flush must leave the file the user chose intact.
    let mut file = NamedTempFile::new_in(path.parent().ok_or("Invalid path")?).map_err(message)?;
    {
        let mut out = BufWriter::new(file.as_file_mut());
        match format {
            Format::Wav => {
                let audio = store.recording(id.unwrap())?;
                out.write_all(&audio).map_err(message)?;
            }
            Format::Json => {
                let stamp = Utc::now().to_rfc3339_opts(SecondsFormat::Millis, true);
                write!(out, "{{\"exportedAt\":\"{stamp}\",\"filters\":").map_err(message)?;
                serde_json::to_writer(&mut out, &filter).map_err(message)?;
                out.write_all(b",\"records\":[").map_err(message)?;
                let mut first = true;
                let total = filter.visit(&reader(store)?, None, 0, |record| {
                    if !first {
                        out.write_all(b",").map_err(message)?;
                    }
                    first = false;
                    serde_json::to_writer(&mut out, &record).map_err(message)
                })?;
                writeln!(out, "],\"total\":{total}}}").map_err(message)?;
            }
            Format::Csv => {
                let mut csv = csv::WriterBuilder::new()
                    .has_headers(false)
                    .terminator(csv::Terminator::CRLF)
                    .from_writer(&mut out);
                csv.write_record([
                    "id",
                    "timestamp",
                    "favorite",
                    "appName",
                    "durationSec",
                    "charCount",
                    "asrText",
                    "llmText",
                    "promptPresetName",
                    "promptSummary",
                    "styleSummary",
                ])
                .map_err(message)?;
                filter.visit(&reader(store)?, None, 0, |record| {
                    csv_record(&mut csv, &record)
                })?;
                csv.flush().map_err(message)?;
            }
            Format::Txt => {
                filter.visit(&reader(store)?, None, 0, |record| {
                    let text = display_text(&record);
                    if !text.is_empty() {
                        writeln!(out, "{text}").map_err(message)?;
                    }
                    Ok(())
                })?;
            }
        }
        out.flush().map_err(message)?;
    }
    file.as_file().sync_all().map_err(message)?;
    file.persist(path).map_err(message)?;
    Ok(())
}

// CSV quoting escapes separators, but does not stop spreadsheet formulas.
fn cell(value: &str) -> Cow<'_, str> {
    if value.trim_start().starts_with(['=', '+', '-', '@']) || value.starts_with(['\t', '\r', '\n'])
    {
        Cow::Owned(format!("'{value}"))
    } else {
        Cow::Borrowed(value)
    }
}

fn csv_record(out: &mut csv::Writer<impl Write>, record: &Record) -> Result<(), String> {
    out.serialize((
        cell(&record.id),
        record.timestamp,
        record.favorite,
        cell(field(record, &["appName"])),
        record.duration_sec,
        record.char_count,
        cell(&record.asr_text),
        cell(&record.llm_text),
        cell(field(record, &["presetName", "promptPresetName"])),
        cell(field(record, &["promptSummary"])),
        cell(field(record, &["styleSummary"])),
    ))
    .map_err(message)
}
