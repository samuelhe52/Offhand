use super::{
    archive::{valid_id, Recordings},
    message, INVALID,
};
use crate::{
    records::receipts,
    store::{Record, Store},
};
use rusqlite::{params, Connection};
use serde_json::{json, Map, Value};
use std::collections::HashSet;

#[derive(Default)]
pub(super) struct Collections {
    history: Option<Vec<Record>>,
    archived: Vec<(&'static str, Value)>,
    pub imported_corrections: usize,
}

pub(super) const ARCHIVES: [&str; 2] = ["manualCorrections", "feedbackQueue"];

fn filter_meta(meta: &mut Map<String, Value>) -> Result<(), String> {
    let mut valid = true;
    meta.retain(|name, v| {
        if v.is_null() {
            return false;
        }
        valid &= match name.as_str() {
            "asrCorrectionId" | "asrCorrectedText" | "appId" | "appName" | "windowTitle"
            | "windowClass" | "processName" | "promptPresetId" | "promptPresetName"
            | "promptRuleId" | "promptSummary" | "styleSummary" | "presetId" | "presetName"
            | "action" | "error" | "failReason" | "failReasonCode" | "aiStatus" | "aiReason"
            | "aiSource" | "aiProvider" | "aiModel" | "asrProvider" | "asrModel" | "rawText"
            | "originalText" | "language" | "targetLanguage" => v.is_string(),
            "asrMs"
            | "llmMs"
            | "speechMs"
            | "audioDurationSec"
            | "asrDurationSec"
            | "manualEditedAt"
            | "asrCorrectionSubmittedAt" => v
                .as_f64()
                .is_some_and(|n| (0.0..=253_402_300_799_999.).contains(&n)),
            // Part of the next submission ID, not a grant or receipt. A
            // fractional timestamp would silently fall back to the old ID.
            "asrCorrectionWithdrawnAt" => v
                .as_i64()
                .is_some_and(|n| (1..=253_402_300_799_999).contains(&n)),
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

fn parse_record(
    store: &Store,
    mut value: Value,
    recordings: &mut Recordings,
) -> Result<Record, String> {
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
    let declared_server = record.meta.remove("correctionServer");
    filter_meta(&mut record.meta)?;
    if record
        .meta
        .get("asrCorrectionId")
        .and_then(Value::as_str)
        .is_some_and(|id| !id.trim().is_empty())
    {
        // The archive cannot supply a server or ownership. Only reattach
        // the destination profile's matching, still-active receipt.
        let local = receipts::server(&store.lock(), &record)?.filter(|server| {
            declared_server
                .as_ref()
                .is_none_or(|value| value.as_str() == Some(server.as_str()))
        });
        record
            .meta
            .insert("correctionImported".into(), json!(local.is_none()));
        if let Some(server) = local {
            record.meta.insert("correctionServer".into(), server.into());
        }
    } else {
        record.meta.remove("asrCorrectionId");
    }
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
    for (native, legacy) in [
        ("presetId", "promptPresetId"),
        ("presetName", "promptPresetName"),
    ] {
        if let Some(value) = record.meta.remove(native) {
            record.meta.insert(legacy.into(), value);
        }
    }
    record.has_audio = linked;
    if linked {
        record.meta.insert(
            "audioFilePath".into(),
            json!(format!("audio/{}.wav", record.id)),
        );
    }
    Ok(record)
}

impl Collections {
    pub(super) fn replaces_history(&self) -> bool {
        self.history.is_some()
    }

    pub fn parse(
        store: &Store,
        data: &mut Value,
        recordings: &mut Recordings,
        sections: &mut Vec<Value>,
    ) -> Result<Self, String> {
        let mut result = Self::default();
        if let Some(history) = data.get_mut("history") {
            let entries = history.as_array_mut().ok_or(INVALID)?;
            let mut records = Vec::with_capacity(entries.len());
            let mut ids = HashSet::with_capacity(entries.len());
            for entry in entries.drain(..) {
                let record = parse_record(store, entry, recordings)?;
                if !ids.insert(record.id.clone()) {
                    return Err(INVALID.into());
                }
                result.imported_corrections +=
                    usize::from(record.meta.get("correctionImported") == Some(&Value::Bool(true)));
                records.push(record);
            }
            sections.push(json!({"kind":"history", "total":records.len()}));
            result.history = Some(records);
        }
        for key in ARCHIVES {
            if let Some(value) = data.get_mut(key) {
                let entries = value.as_array_mut().ok_or(INVALID)?;
                let mut seen = HashSet::new();
                for item in entries.iter_mut() {
                    let fields = item.as_object_mut().ok_or(INVALID)?;
                    let id = fields
                        .get("id")
                        .and_then(Value::as_str)
                        .filter(|s| !s.trim().is_empty())
                        .ok_or(INVALID)?;
                    if !seen.insert(id.to_owned()) {
                        return Err(INVALID.into());
                    }
                    fields.retain(|key, v| match key.as_str() {
                        "snapshot" => {
                            if let Some(snapshot) = v.as_object_mut() {
                                snapshot.retain(|k, v| {
                                    matches!(
                                        k.as_str(),
                                        "asrText"
                                            | "llmText"
                                            | "asrMs"
                                            | "llmMs"
                                            | "durationSec"
                                            | "audioDurationSec"
                                            | "asrDurationSec"
                                            | "charCount"
                                            | "isEmpty"
                                    ) && !v.is_object()
                                        && !v.is_array()
                                });
                                true
                            } else {
                                false
                            }
                        }
                        "id" | "historyId" | "createdAt" | "issueType" | "note" | "status"
                        | "source" | "appId" | "appName" | "promptSummary" | "preferredKind"
                        | "originalAsrText" | "originalLlmText" | "editedAsrText"
                        | "editedLlmText" | "preferredText" => !v.is_array() && !v.is_object(),
                        _ => false,
                    });
                }
                sections.push(json!({"kind":key, "total":entries.len()}));
                result.archived.push((key, value.take()));
            }
        }
        Ok(result)
    }

    pub fn write(&self, db: &Connection) -> Result<(), String> {
        if let Some(history) = &self.history {
            db.execute("DELETE FROM history", []).map_err(message)?;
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
        for (key, values) in &self.archived {
            db.execute(
                "INSERT OR REPLACE INTO kv VALUES(?,?)",
                params![
                    format!("archived.{key}"),
                    serde_json::to_string(values).map_err(message)?
                ],
            )
            .map_err(message)?;
        }
        Ok(())
    }
}
