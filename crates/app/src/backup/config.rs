use super::{
    message,
    selected::{string, words},
    Preferences, INVALID,
};
use crate::styles::{self, BUILTIN};
use offhand_routes::{catalog, writing, AiProfile, Profile};
use serde_json::{json, Map, Value};
use std::collections::{HashMap, HashSet};

type Object = Map<String, Value>;

/// What a restored value must look like.
#[derive(Clone, Copy, PartialEq)]
enum Kind {
    /// A field of `Preferences`, which checks its own type.
    Field,
    Flag,
    Text,
    Days,
    Flags,
    Texts,
    /// `#rrggbb`, which the interface reads without another check.
    Color,
    WordLists,
    /// Checked by `validate_rows`.
    Rows,
    /// Rebuilt by `read_profiles`.
    Profiles,
    Wave,
}

// An allowlist, not a denylist: new machine and WebDAV fields
// must never become portable just because another subsystem starts saving them.
const PORTABLE: &[(&str, Kind)] = &[
    ("ui.language", Kind::Field),
    ("theme", Kind::Field),
    ("accentColor", Kind::Color),
    ("colorStyle", Kind::Text),
    ("workMode", Kind::Field),
    ("micNoiseSuppression", Kind::Field),
    ("muteSystemAudioWhileRecording", Kind::Field),
    ("pasteMethod", Kind::Field),
    ("protectClipboard", Kind::Field),
    ("showTranscriptOnFailure", Kind::Field),
    ("readySoundEnabled", Kind::Field),
    ("historyEnabled", Kind::Field),
    ("audioRetentionEnabled", Kind::Field),
    ("audioRetentionDays", Kind::Field),
    ("shortcutHandsFree", Kind::Field),
    ("shortcutPTT", Kind::Field),
    ("shortcutToggleAi", Kind::Field),
    ("shortcutTranslate", Kind::Field),
    ("shortcutAsk", Kind::Field),
    ("localAsr.modelId", Kind::Field),
    ("localAsr.language", Kind::Field),
    ("localAsr.accelerator", Kind::Field),
    ("localAsr.unloadIdleSeconds", Kind::Field),
    ("localAsr.downloadSource", Kind::Field),
    ("aiEnabled", Kind::Field),
    ("aiMinDurationSec", Kind::Field),
    ("contextAwareWritingEnabled", Kind::Field),
    ("launchAtLogin", Kind::Field),
    ("startHidden", Kind::Field),
    ("logRetentionDays", Kind::Days),
    ("translate.targetLanguage", Kind::Text),
    ("translate.prompt", Kind::Text),
    ("translate.aiProfileId", Kind::Text),
    ("ask.prompt", Kind::Text),
    ("ask.aiProfileId", Kind::Text),
    ("ask.searchMode", Kind::Text),
    ("ask.searchApiKey", Kind::Text),
    ("ask.useSelection", Kind::Flag),
    ("contextSelectionAiProfileId", Kind::Text),
    ("contextSelectionEditPrompt", Kind::Text),
    ("aiPromptAppend", Kind::Text),
    ("ai.builtinPromptLanguage", Kind::Text),
    ("cloudAi.profiles", Kind::Profiles),
    ("cloudAi.activeProfileId", Kind::Text),
    ("cloudAsr.profiles", Kind::Profiles),
    ("cloudAsr.activeProfileId", Kind::Text),
    ("cloudAsr.language", Kind::Text),
    ("overlayWaveTheme", Kind::Text),
    ("overlayWaveCustom", Kind::Wave),
    ("overlayShowDuration", Kind::Flag),
    ("overlayWidth", Kind::Text),
    ("streamingDisplayEnabled", Kind::Flag),
    ("injectHotwordsToPrompt", Kind::Flag),
    ("textPostProcess", Kind::Flags),
    ("textReplacements", Kind::Rows),
    ("activePresetId", Kind::Text),
    ("presetShortcuts", Kind::Texts),
    ("customHotwordThemes", Kind::Rows),
    ("customThemeActive", Kind::Flags),
    ("builtinSetActive", Kind::Flags),
    ("builtinSetWords", Kind::WordLists),
    ("builtinSetExtraWords", Kind::WordLists),
];

fn portable(key: &str) -> Option<Kind> {
    PORTABLE
        .iter()
        .find(|(name, _)| *name == key)
        .map(|&(_, kind)| kind)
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

fn read_profiles(s: &mut Object, prefix: &str, cleared: &mut usize) -> Result<(), String> {
    let asr = prefix == "cloudAsr";
    let profiles = format!("{prefix}.profiles");
    let active = format!("{prefix}.activeProfileId");
    let mut list = match s.remove(&profiles) {
        Some(Value::Array(rows)) => rows,
        Some(_) => return Err(INVALID.into()),
        None => {
            s.remove(&active);
            return Ok(());
        }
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
        if asr {
            let mut p: Profile = serde_json::from_value(value.take()).map_err(|_| INVALID)?;
            let model = catalog::resolve(&p).ok();
            if !allowed_url(&p.api_url)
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
            if !allowed_url(&p.api_url)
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

fn read_settings(mut s: Object, cleared: &mut usize) -> Result<Object, String> {
    // Version 0.3.0 wrote these two values and could select a private server.
    if text(&s, "ui.language") == "auto" {
        s.insert("ui.language".into(), json!("system"));
    }
    if text(&s, "workMode") == "server" {
        s.insert("workMode".into(), json!("local"));
        // The server did the cleanup. Do not hand the text to a saved provider instead.
        if text(&s, "server.aiSource") != "custom" {
            s.insert("aiEnabled".into(), json!(false));
        }
    }
    read_profiles(&mut s, "cloudAsr", cleared)?;
    read_profiles(&mut s, "cloudAi", cleared)?;
    s.retain(|key, _| portable(key).is_some());
    for (key, value) in &mut s {
        let every = |value: &Value, check: fn(&Value) -> bool| {
            value.as_object().is_some_and(|m| m.values().all(check))
        };
        let valid = match portable(key).unwrap() {
            Kind::Field | Kind::Profiles => true,
            Kind::Flag => value.is_boolean(),
            Kind::Text => value.is_string(),
            Kind::Color => value.as_str().is_some_and(|text| {
                text.strip_prefix('#').is_some_and(|hex| {
                    hex.len() == 6 && hex.bytes().all(|byte| byte.is_ascii_hexdigit())
                })
            }),
            Kind::Days => value.as_i64().is_some_and(|n| (-1..=36500).contains(&n)),
            Kind::Flags => every(value, Value::is_boolean),
            Kind::Texts => every(value, Value::is_string),
            Kind::WordLists => every(value, |list| words(list).is_ok()),
            Kind::Rows => {
                validate_rows(key, value)?;
                true
            }
            Kind::Wave => {
                if let Some(m) = value.as_object_mut() {
                    m.retain(|k, _| matches!(k.as_str(), "mode" | "from" | "to"));
                }
                every(value, Value::is_string)
            }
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
    let changed = |b: &offhand_keys::Binding| local.get(&b.action) != Some(&b.shortcut);
    bindings.retain(|b| !b.shortcut.is_empty());
    bindings.sort_by_key(changed);
    let mut fixed = bindings.partition_point(|b| !changed(b));
    while fixed < bindings.len() {
        let Some(i) =
            (fixed..bindings.len()).find(|&i| offhand_keys::validate(&bindings[..=i]).is_err())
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
    // The file keeps styles and app rules beside the settings that refer to them.
    let beside = ["promptPresets", "appPromptRules"];
    if let Some(Value::Object(mut settings)) = data.get_mut("appSettings").map(Value::take) {
        for key in beside {
            if let Some(rows) = data.get_mut(key) {
                settings.insert(key.into(), rows.take());
            }
        }
        styles::upgrade(&mut settings);
        for key in beside {
            if let Some(rows) = settings.remove(key) {
                data[key] = rows;
            }
        }
        data["appSettings"] = Value::Object(settings);
    }
    if let Some(value) = data.get_mut("appSettings") {
        let incoming = std::mem::take(value.as_object_mut().ok_or(INVALID)?);
        let count = incoming.len();
        let mut cleared = 0;
        let changes = read_settings(incoming, &mut cleared)?;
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
    for key in beside {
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
    s.retain(|key, _| portable(key).is_some());
    s.entry("textReplacements")
        .or_insert_with(crate::text::default_replacements);
    Ok(json!({"appSettings":settings, "promptPresets":presets, "appPromptRules":rules}))
}

#[test]
fn every_portable_setting_has_a_checked_type() {
    let fields = serde_json::to_value(Preferences::default()).unwrap();
    let mut seen = HashSet::new();
    for &(name, kind) in PORTABLE {
        assert!(seen.insert(name), "{name} is listed twice");
        // Preferences keeps a name it does not know without checking the value.
        assert_eq!(kind == Kind::Field, fields.get(name).is_some(), "{name}");
    }
}

/// The settings that belong to one computer, or that only say whether a secret
/// is saved.
#[cfg(test)]
const LEFT_OUT: &[&str] = &[
    "ask.hasSearchApiKey",
    "localAsr.gpuDevice",
    "onboardingComplete",
    "selectedMic",
    "webdav.hasPassword",
];

#[test]
fn every_setting_is_backed_up_or_left_out_on_purpose() {
    fn sources(dir: &std::path::Path, text: &mut String) {
        for entry in std::fs::read_dir(dir).unwrap() {
            let path = entry.unwrap().path();
            if path.is_dir() {
                sources(&path, text);
            } else {
                text.push_str(&std::fs::read_to_string(path).unwrap());
            }
        }
    }
    let mut pages = String::new();
    let lib = concat!(env!("CARGO_MANIFEST_DIR"), "/../../app/lib");
    sources(lib.as_ref(), &mut pages);
    let saved = regex::Regex::new(r"(?:save\(\{|PrefToggle\(\s*)'([^'$]+)'").unwrap();
    let mut names: HashSet<String> = saved
        .captures_iter(&pages)
        .map(|found| found[1].to_owned())
        .collect();
    assert!(names.len() > 20, "the pages save settings another way now");
    let known = serde_json::to_value(Preferences::default()).unwrap();
    names.extend(known.as_object().unwrap().keys().cloned());
    for name in names {
        assert!(
            portable(&name).is_some() != LEFT_OUT.contains(&name.as_str()),
            "{name} is missing from PORTABLE and LEFT_OUT, or is in both"
        );
    }
}
