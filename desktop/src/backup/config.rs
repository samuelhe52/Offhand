use super::{
    message,
    selected::{string, words, BUILTIN},
    Preferences, INVALID,
};
use sayit_routes::{catalog, writing, AiProfile, Profile};
use serde_json::{json, Map, Value};
use std::collections::{HashMap, HashSet};
use uuid::Uuid;

type Object = Map<String, Value>;

// An allowlist, not a denylist: new machine, consent, DAV and updater fields
// must never become portable just because another subsystem starts saving them.
fn portable(key: &str) -> bool {
    matches!(
        key,
        "ui.language"
            | "theme"
            | "workMode"
            | "micNoiseSuppression"
            | "muteSystemAudioWhileRecording"
            | "pasteMethod"
            | "protectClipboard"
            | "showTranscriptOnFailure"
            | "readySoundEnabled"
            | "historyEnabled"
            | "audioRetentionEnabled"
            | "audioRetentionDays"
            | "logRetentionDays"
            | "shortcutHandsFree"
            | "shortcutPTT"
            | "shortcutToggleAi"
            | "shortcutTranslate"
            | "shortcutAsk"
            | "localAsr.modelId"
            | "localAsr.language"
            | "localAsr.accelerator"
            | "localAsr.unloadIdleSeconds"
            | "localAsr.downloadSource"
            | "aiEnabled"
            | "aiMinDurationSec"
            | "contextAwareWritingEnabled"
            | "launchAtLogin"
            | "startHidden"
            | "translate.targetLanguage"
            | "translate.prompt"
            | "translate.aiProfileId"
            | "ask.prompt"
            | "ask.aiProfileId"
            | "ask.searchMode"
            | "ask.searchApiKey"
            | "ask.useSelection"
            | "contextSelectionAiProfileId"
            | "contextSelectionEditPrompt"
            | "aiPromptAppend"
            | "ai.builtinPromptLanguage"
            | "cloudAi.profiles"
            | "cloudAi.activeProfileId"
            | "cloudAsr.profiles"
            | "cloudAsr.activeProfileId"
            | "cloudAsr.language"
            | "server.aiSource"
            | "server.language"
            | "overlayWaveTheme"
            | "overlayWaveCustom"
            | "overlayShowDuration"
            | "overlayWidth"
            | "streamingDisplayEnabled"
            | "injectHotwordsToPrompt"
            | "textPostProcess"
            | "textReplacements"
            | "activePresetId"
            | "presetShortcuts"
            | "customHotwordThemes"
            | "customThemeActive"
            | "builtinSetActive"
            | "builtinSetWords"
            | "builtinSetExtraWords"
    )
}

pub(super) fn has_providers(data: &Value) -> bool {
    data["appSettings"].as_object().is_some_and(|s| {
        s.keys().any(|k| {
            k.starts_with("cloudAi.") || k.starts_with("cloudAsr.") && k != "cloudAsr.language"
        })
    })
}

fn text<'a>(s: &'a Object, key: &str) -> &'a str {
    s.get(key).and_then(Value::as_str).unwrap_or("")
}

fn allowed_url(raw: &str) -> bool {
    raw.is_empty()
        || reqwest::Url::parse(raw).is_ok_and(|url| {
            matches!(url.scheme(), "http" | "https")
                && url.has_host()
                && url.username().is_empty()
                && url.password().is_none()
                && url.fragment().is_none()
        })
}

fn migrate_profiles(s: &mut Object, prefix: &str, cleared: &mut usize) -> Result<(), String> {
    let asr = prefix == "cloudAsr";
    let profiles = format!("{prefix}.profiles");
    let active = format!("{prefix}.activeProfileId");
    let mut list = match s.remove(&profiles) {
        Some(Value::Array(rows)) => Some(rows),
        Some(_) => return Err(INVALID.into()),
        None => None,
    };
    let get = |key: &str| text(s, &format!("{prefix}.{key}"));
    if list.as_ref().is_none_or(Vec::is_empty)
        && !get("provider").is_empty()
        && (!get("apiKey").is_empty() || !get("model").is_empty())
    {
        let base = get("baseUrl");
        let api = get("apiUrl");
        if !base.is_empty() && !api.is_empty() && base != api {
            return Err(INVALID.into());
        }
        let mut row = json!({"id":Uuid::new_v4().to_string(), "provider":get("provider"), "model":get("model"),
            "apiUrl":if api.is_empty() {base} else {api}, "apiKey":get("apiKey")});
        if asr {
            row["appId"] = json!(get("appId"));
            row["workspaceId"] = json!(get("qwen.workspaceId"));
            row["omniPrompt"] = json!(get("omniSystemPrompt"));
            row["protocol"] = json!(get("protocol"));
        }
        list = Some(vec![row]);
    }
    let Some(mut list) = list else {
        s.remove(&active);
        return Ok(());
    };
    let mut ids = HashSet::new();
    for value in &mut list {
        let id = string(value, "id")?;
        string(value, "provider")?;
        if !ids.insert(id.to_owned()) {
            return Err(INVALID.into());
        }
        // Addresses and credentials move together as a typed profile. No
        // unknown nested runtime overrides are passed through to the client.
        let foreign_base = value["baseUrl"].as_str().is_some_and(|s| !s.is_empty())
            && value["apiUrl"].as_str().is_none_or(str::is_empty);
        if asr {
            let mut p: Profile = serde_json::from_value(value.take()).map_err(|_| INVALID)?;
            let model = catalog::resolve(&p).ok();
            if foreign_base
                || !allowed_url(&p.api_url)
                || (!p.api_url.is_empty() && model.is_some_and(|m| !m.custom_url))
            {
                p.api_url.clear();
                p.api_key.clear();
                p.other_key.clear();
                p.app_id.clear();
                *cleared += 1;
            }
            if p.console.is_empty() {
                p.console = if p.app_id.is_empty() { "new" } else { "legacy" }.into();
            }
            if p.protocol.is_empty() {
                p.protocol = "auto".into();
            }
            if let Some(model) = model {
                p.provider = model.provider.into();
                if model.provider != "openai_compat" || p.model.is_empty() {
                    p.model = model.id.into();
                }
            }
            *value = serde_json::to_value(p).map_err(message)?;
        } else {
            let mut p: AiProfile = serde_json::from_value(value.take()).map_err(|_| INVALID)?;
            if foreign_base
                || !allowed_url(&p.api_url)
                || (p.provider == "openai_compat" && p.api_url.is_empty() && !p.api_key.is_empty())
            {
                p.api_url.clear();
                p.api_key.clear();
                *cleared += 1;
            } else if p.api_url.is_empty() && p.provider != "openai_compat" {
                if let Some(service) = writing::services()
                    .iter()
                    .find(|provider| provider.id == p.provider)
                {
                    p.api_url = service.url.into();
                }
            }
            *value = serde_json::to_value(p).map_err(message)?;
        }
    }
    if !ids.contains(text(s, &active)) {
        let id = list.first().and_then(|p| p["id"].as_str()).unwrap_or("");
        s.insert(active, json!(id));
    }
    s.insert(profiles, Value::Array(list));
    Ok(())
}

fn validate_rows(key: &str, array: &mut Value) -> Result<(), String> {
    let rows = array.as_array_mut().ok_or(INVALID)?;
    let mut ids = HashSet::new();
    for row in rows {
        let id = string(row, "id")?.to_owned();
        let builtin = key == "promptPresets" && BUILTIN.contains(&id.as_str());
        let language = if builtin {
            let lang = row["builtinPromptLanguage"].as_str().unwrap_or("zh-CN");
            if !matches!(lang, "zh-CN" | "en") {
                return Err(INVALID.into());
            }
            lang
        } else {
            ""
        };
        if !ids.insert((id, language.to_owned())) {
            return Err(INVALID.into());
        }
        if key != "textReplacements" {
            string(row, "name")?;
        }
        let fields = row.as_object_mut().ok_or(INVALID)?;
        let mut valid = true;
        fields.retain(|k, v| {
            valid &= match k.as_str() {
                "id"
                | "name"
                | "systemPrompt"
                | "builtinPromptLanguage"
                | "builtinPromptBaseHash"
                | "appId"
                | "promptAppend"
                | "presetId"
                | "from"
                | "to" => v.is_string(),
                "builtin" | "enabled" => v.is_boolean(),
                "words" => words(v).is_ok(),
                "matcher" => {
                    if let Some(matcher) = v.as_object_mut() {
                        matcher.retain(|k, _| {
                            matches!(
                                k.as_str(),
                                "processNames"
                                    | "windowTitleIncludes"
                                    | "windowClasses"
                                    | "automationIds"
                            )
                        });
                        matcher.values().all(|list| words(list).is_ok())
                    } else {
                        false
                    }
                }
                _ => return false,
            };
            true
        });
        if !valid {
            return Err(INVALID.into());
        }
        match key {
            "promptPresets" => {
                if !builtin {
                    fields.remove("builtin");
                }
                string(row, "systemPrompt")?;
            }
            "appPromptRules" => {
                string(row, "appId")?;
            }
            "customHotwordThemes" => {
                if !fields.contains_key("words") {
                    return Err(INVALID.into());
                }
            }
            "textReplacements" => {
                fields.entry("enabled").or_insert(json!(true));
                fields.entry("to").or_insert(json!(""));
                string(row, "from")?;
            }
            _ => unreachable!(),
        }
    }
    Ok(())
}

fn migrate(mut s: Object, old: &Preferences, cleared: &mut usize) -> Result<Object, String> {
    // Before the switch existed, failed pastes always showed the transcript.
    s.entry("showTranscriptOnFailure")
        .or_insert(Value::Bool(true));
    if text(&s, "ui.language") == "auto" {
        s.insert("ui.language".into(), json!("system"));
    }
    // The old ONNX families are known legacy settings, not malformed archives.
    // Do not look for or try to execute their weights on this installation.
    let replacement = match text(&s, "localAsr.modelId") {
        "qwen3-asr-0.6b" => Some("qwen3-asr-0.6b-gguf"),
        "funasr-nano" | "funasr-nano-int8" => Some("funasr-nano-2512-gguf"),
        "sensevoice-small" | "paraformer-zh" | "whisper-tiny" | "whisper-base"
        | "whisper-small" | "whisper-medium" | "fire-red-asr2-ctc" | "fire-red-asr2-aed" => {
            Some("sensevoice-small-gguf")
        }
        _ => None,
    };
    if let Some(model) = replacement {
        s.insert("localAsr.modelId".into(), model.into());
    }
    if !s.contains_key("localAsr.unloadIdleSeconds") {
        if let Some(minutes) = s.remove("localAsr.unloadIdleMinutes") {
            let minutes = minutes.as_u64().filter(|m| *m <= 1440).ok_or(INVALID)?;
            s.insert(
                "localAsr.unloadIdleSeconds".into(),
                json!((minutes > 0).then_some(minutes * 60)),
            );
        }
    }
    migrate_profiles(&mut s, "cloudAsr", cleared)?;
    migrate_profiles(&mut s, "cloudAi", cleared)?;
    if let Some(manual) = s.remove("manualHotwords") {
        let list = words(&manual)?;
        if !list.is_empty() {
            let id = Uuid::new_v4().to_string();
            let groups = s.entry("customHotwordThemes").or_insert_with(|| {
                old.extra
                    .get("customHotwordThemes")
                    .cloned()
                    .unwrap_or_else(|| json!([]))
            });
            groups.as_array_mut().ok_or(INVALID)?.push(json!({"id":id,"name":if old.locale=="zh-CN" {"手动热词"} else {"Manual hotwords"},"words":list}));
            let active = s.entry("customThemeActive").or_insert_with(|| {
                old.extra
                    .get("customThemeActive")
                    .cloned()
                    .unwrap_or_else(|| json!({}))
            });
            active
                .as_object_mut()
                .ok_or(INVALID)?
                .insert(id, json!(true));
        }
    }
    s.retain(|key, _| portable(key));
    for (key, value) in &mut s {
        let valid = match key.as_str() {
            "cloudAi.profiles" | "cloudAsr.profiles" => true,
            "customHotwordThemes" | "textReplacements" => {
                validate_rows(key, value)?;
                true
            }
            "presetShortcuts" => value
                .as_object()
                .is_some_and(|m| m.values().all(Value::is_string)),
            "builtinSetWords" | "builtinSetExtraWords" => value
                .as_object()
                .is_some_and(|m| m.values().all(|list| words(list).is_ok())),
            "customThemeActive" | "builtinSetActive" | "textPostProcess" => value
                .as_object()
                .is_some_and(|m| m.values().all(Value::is_boolean)),
            "overlayWaveCustom" => {
                if let Some(m) = value.as_object_mut() {
                    m.retain(|k, _| matches!(k.as_str(), "mode" | "from" | "to"));
                    m.values().all(Value::is_string)
                } else {
                    false
                }
            }
            "overlayShowDuration"
            | "streamingDisplayEnabled"
            | "injectHotwordsToPrompt"
            | "ask.useSelection" => value.is_boolean(),
            "logRetentionDays" => value.as_i64().is_some_and(|n| (-1..=36500).contains(&n)),
            "localAsr.unloadIdleSeconds" => value.is_null() || value.is_u64(),
            "translate.targetLanguage"
            | "translate.prompt"
            | "translate.aiProfileId"
            | "ask.prompt"
            | "ask.aiProfileId"
            | "ask.searchMode"
            | "ask.searchApiKey"
            | "contextSelectionAiProfileId"
            | "contextSelectionEditPrompt"
            | "aiPromptAppend"
            | "ai.builtinPromptLanguage"
            | "cloudAi.activeProfileId"
            | "cloudAsr.activeProfileId"
            | "cloudAsr.language"
            | "server.aiSource"
            | "server.language"
            | "overlayWaveTheme"
            | "overlayWidth"
            | "activePresetId" => value.is_string(),
            _ => !value.is_array() && !value.is_object(),
        };
        if !valid {
            return Err(INVALID.into());
        }
    }
    Ok(s)
}

// Resolve only incompatible shortcuts. Preserve unchanged local bindings
// first; if a rejected shortcut reclaims its old key, reconsider any imported
// shortcut that depended on that key being free.
pub(super) fn reconcile_shortcuts(old: &Preferences, next: &mut Preferences) -> Vec<Value> {
    let local: HashMap<_, _> = old
        .bindings()
        .into_iter()
        .map(|b| (b.action, b.shortcut))
        .collect();
    let mut warnings = Vec::new();
    let mut bindings = next.bindings();
    let changed = |b: &sayit_keys::Binding| local.get(&b.action) != Some(&b.shortcut);
    bindings.retain(|b| !b.shortcut.is_empty());
    bindings.sort_by_key(changed);
    let mut fixed = bindings.partition_point(|b| !changed(b));
    while fixed < bindings.len() {
        let Some(i) =
            (fixed..bindings.len()).find(|&i| sayit_keys::validate(&bindings[..=i]).is_err())
        else {
            break;
        };
        let binding = &bindings[i];
        let action = binding.action.as_str();
        let kept = local.get(action).cloned().unwrap_or_default();
        let mut preset = None;
        match action {
            "toggle" => next.shortcut_hands_free.clone_from(&kept),
            "hold" => next.shortcut_ptt.clone_from(&kept),
            "toggle-ai" => next.shortcut_toggle_ai.clone_from(&kept),
            "translate" => next.shortcut_translate.clone_from(&kept),
            "ask" => next.shortcut_ask.clone_from(&kept),
            _ => {
                let Some(id) = action.strip_prefix("preset:") else {
                    break;
                };
                let Some(map) = next
                    .extra
                    .get_mut("presetShortcuts")
                    .and_then(Value::as_object_mut)
                else {
                    break;
                };
                if let Some(value) = local.get(action) {
                    map.insert(id.into(), json!(value));
                } else {
                    map.remove(id);
                }
                preset = next
                    .extra
                    .get("promptPresets")
                    .and_then(Value::as_array)
                    .and_then(|items| items.iter().find(|row| row["id"] == id))
                    .and_then(|row| row["name"].as_str());
            }
        }
        warnings.push(
            json!({"action":action,"attempted":binding.shortcut,"kept":kept,"preset":preset}),
        );
        if kept.is_empty() {
            bindings.remove(i);
        } else {
            bindings[i].shortcut = kept;
            bindings[fixed..=i].rotate_right(1);
            fixed += 1;
        }
    }
    warnings
}

pub(super) fn restore(
    old: &Preferences,
    data: &mut Value,
    sections: &mut Vec<Value>,
) -> Result<Preferences, String> {
    let mut merged = serde_json::to_value(old).map_err(message)?;
    let destination = merged.as_object_mut().unwrap();
    if let Some(value) = data.get_mut("appSettings") {
        let incoming = std::mem::take(value.as_object_mut().ok_or(INVALID)?);
        let count = incoming.len();
        let mut cleared = 0;
        let changes = migrate(incoming, old, &mut cleared)?;
        sections.push(json!({"kind":"appSettings","total":changes.len(),"ignored":count.saturating_sub(changes.len()),"cleared":cleared}));
        for (key, kind) in [
            ("customHotwordThemes", "hotwordGroups"),
            ("textReplacements", "textReplacements"),
        ] {
            if let Some(rows) = changes.get(key).and_then(Value::as_array) {
                sections.push(json!({"kind":kind,"total":rows.len()}));
            }
        }
        destination.extend(changes);
    }
    for key in ["promptPresets", "appPromptRules"] {
        if let Some(array) = data.get_mut(key) {
            validate_rows(key, array)?;
            sections.push(json!({"kind":key,"total":array.as_array().unwrap().len()}));
            destination.insert(key.into(), array.take());
        }
    }
    serde_json::from_value(merged).map_err(|_| INVALID.into())
}

pub(super) fn export(p: Preferences) -> Result<Value, String> {
    let mut settings = serde_json::to_value(p).map_err(message)?;
    let s = settings.as_object_mut().unwrap();
    let presets = s.remove("promptPresets").unwrap_or_else(|| json!([]));
    let rules = s.remove("appPromptRules").unwrap_or_else(|| json!([]));
    s.retain(|key, _| portable(key));
    s.entry("textReplacements")
        .or_insert_with(crate::text::default_replacements);
    if s["ui.language"] == "system" {
        s.insert("ui.language".into(), json!("auto"));
    }
    if let Some(seconds) = s.get("localAsr.unloadIdleSeconds") {
        let minutes = seconds.as_u64().map_or(0, |v| v.div_ceil(60));
        s.insert("localAsr.unloadIdleMinutes".into(), json!(minutes));
    }
    for prefix in ["cloudAi", "cloudAsr"] {
        let id = text(s, &format!("{prefix}.activeProfileId"));
        let Some(p) = s
            .get(&format!("{prefix}.profiles"))
            .and_then(Value::as_array)
            .and_then(|rows| rows.iter().find(|row| row["id"] == id))
            .cloned()
        else {
            continue;
        };
        if prefix == "cloudAi" {
            for key in ["model", "provider", "apiKey", "apiUrl"] {
                s.insert(format!("cloudAi.{key}"), p[key].clone());
            }
        } else {
            let profile: Profile = serde_json::from_value(p).map_err(message)?;
            if let Ok(m) = catalog::resolve(&profile) {
                s.insert("cloudAsr.provider".into(), json!(m.route));
                s.insert(
                    "cloudAsr.model".into(),
                    json!(if m.provider == "openai_compat" {
                        profile.model.as_str()
                    } else {
                        m.api_model
                    }),
                );
            }
            s.insert("cloudAsr.apiKey".into(), json!(profile.api_key));
            s.insert(
                "cloudAsr.appId".into(),
                json!(if profile.console == "legacy" {
                    profile.app_id.as_str()
                } else {
                    ""
                }),
            );
            s.insert("cloudAsr.baseUrl".into(), json!(profile.api_url));
            s.insert("cloudAsr.protocol".into(), json!(profile.protocol));
            s.insert(
                "cloudAsr.qwen.workspaceId".into(),
                json!(profile.workspace_id),
            );
            s.insert(
                "cloudAsr.omniSystemPrompt".into(),
                json!(profile.omni_prompt),
            );
        }
    }
    Ok(json!({"appSettings":settings, "promptPresets":presets, "appPromptRules":rules}))
}
