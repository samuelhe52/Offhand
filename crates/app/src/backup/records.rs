use super::{
    archive::{valid_id, Recordings},
    message, INVALID,
};
use crate::store::Record;
use rusqlite::{params, Connection};
use serde_json::{json, Map, Value};
use std::collections::HashSet;

#[derive(Default)]
pub(super) struct Collections {
    history: Option<Vec<Record>>,
}

fn filter_meta(meta: &mut Map<String, Value>) -> Result<(), String> {
    let mut valid = true;
    meta.retain(|name, v| {
        if v.is_null() {
            return false;
        }
        valid &= match name.as_str() {
            "appId" | "appName" | "windowTitle" | "windowClass" | "processName"
            | "promptPresetId" | "promptPresetName" | "promptRuleId" | "promptSummary"
            | "styleSummary" | "presetId" | "presetName" | "action" | "error" | "failReason"
            | "failReasonCode" | "aiStatus" | "aiReason" | "aiSource" | "aiProvider"
            | "aiModel" | "asrProvider" | "asrModel" | "asrCorrectedText" | "rawText"
            | "originalText" | "language" | "targetLanguage" => v.is_string(),
            "asrMs" | "llmMs" | "speechMs" | "audioDurationSec" | "asrDurationSec"
            | "manualEditedAt" => v
                .as_f64()
                .is_some_and(|n| (0.0..=253_402_300_799_999.).contains(&n)),
            "isEmpty" | "canceled" | "truncated" => v.is_boolean(),
            "autoAppliedHotwords" | "sources" => {
                v.as_array().is_some_and(|a| a.iter().all(Value::is_string))
            }
            _ => return false,
        };
        true
    });
    if !valid {
        return Err(INVALID.into());
    }
    // Entries that began in the original app keep its two preset fields.
    for (legacy, native) in [
        ("promptPresetId", "presetId"),
        ("promptPresetName", "presetName"),
    ] {
        if let Some(value) = meta.remove(legacy) {
            meta.entry(native).or_insert(value);
        }
    }
    Ok(())
}

fn parse_record(mut value: Value, recordings: &mut Recordings) -> Result<Record, String> {
    let obj = value.as_object_mut().ok_or(INVALID)?;
    let path = obj.remove("audioFilePath").unwrap_or(Value::Null);
    if !obj.contains_key("timestamp")
        || !obj.contains_key("asrText")
        || !obj.contains_key("llmText")
        || !(path.is_null() || path.is_string())
    {
        return Err(INVALID.into());
    }
    let mut record: Record = serde_json::from_value(value).map_err(|_| INVALID)?;
    if !valid_id(&record.id)
        || !(0..=253_402_300_799_999).contains(&record.timestamp)
        || !(0.0..=86_400.).contains(&record.duration_sec)
        || record.char_count > (64 << 20)
    {
        return Err(INVALID.into());
    }
    filter_meta(&mut record.meta)?;
    if record.status.is_empty() {
        record.status = if record.meta.get("isEmpty").and_then(Value::as_bool) == Some(true) {
            record
                .meta
                .get("failReasonCode")
                .and_then(Value::as_str)
                .unwrap_or("no_text")
        } else {
            "done"
        }
        .into();
    } else if record.status == "processing" {
        record.status = "interrupted".into();
    }
    record.has_audio = recordings.link(&record.id, path.as_str().unwrap_or(""))?;
    Ok(record)
}

pub(super) fn export_record(mut record: Record, linked: bool) -> Result<Record, String> {
    if !valid_id(&record.id) {
        return Err(INVALID.into());
    }
    filter_meta(&mut record.meta)?;
    record.has_audio = linked;
    if linked {
        record.meta.insert(
            "audioFilePath".into(),
            json!(format!("audio/{}.wav", record.id)),
        );
    }
    Ok(record)
}

pub(super) fn canceled_ids(db: &Connection) -> Result<HashSet<String>, String> {
    let mut query = db
        .prepare("SELECT id FROM history WHERE json_extract(data,'$.status')='canceled'")
        .map_err(message)?;
    let ids = query.query_map([], |row| row.get(0)).map_err(message)?;
    ids.collect::<Result<_, _>>().map_err(message)
}

impl Collections {
    pub(super) fn replaces_history(&self) -> bool {
        self.history.is_some()
    }

    pub fn parse(
        data: &mut Value,
        recordings: &mut Recordings,
        sections: &mut Vec<Value>,
        canceled: &HashSet<String>,
    ) -> Result<Self, String> {
        let mut result = Self::default();
        if let Some(history) = data.get_mut("history") {
            let entries = history.as_array_mut().ok_or(INVALID)?;
            let mut records = Vec::with_capacity(entries.len());
            let mut ids = HashSet::with_capacity(entries.len());
            for mut entry in entries.drain(..) {
                let id = entry["id"].as_str().ok_or(INVALID)?;
                if !ids.insert(id.to_owned()) {
                    return Err(INVALID.into());
                }
                // A snapshot can predate cancellation. Assign the imported
                // row its own ID before linking any audio from the archive.
                if canceled.contains(id) {
                    entry["id"] = json!(uuid::Uuid::new_v4().to_string());
                }
                records.push(parse_record(entry, recordings)?);
            }
            sections.push(json!({"kind":"history", "total":records.len()}));
            result.history = Some(records);
        }
        Ok(result)
    }

    pub fn write(&self, db: &Connection) -> Result<(), String> {
        if let Some(history) = &self.history {
            // Canceled clips are local only, outside the set being replaced (docs-ai 035).
            db.execute(
                "DELETE FROM history WHERE json_extract(data,'$.status') IS NOT 'canceled'",
                [],
            )
            .map_err(message)?;
            let mut insert = db
                .prepare("INSERT INTO history VALUES(?,?,?)")
                .map_err(message)?;
            for record in history.iter().rev() {
                insert
                    .execute(params![
                        record.id,
                        record.timestamp,
                        serde_json::to_string(record).map_err(message)?
                    ])
                    .map_err(message)?;
            }
        }
        Ok(())
    }
}
