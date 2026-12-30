use std::{mem::discriminant, sync::LazyLock};

use offhand_keys::Binding;
use serde::{Deserialize, Serialize};
use serde_json::{json, Map, Value};

use crate::{credentials, models::weight, store::message, styles};

/// Every setting that is not a field of `Preferences`, with its value until the
/// person changes it. The interface gets these with the settings, so no other
/// code names a default.
pub static DEFAULTS: LazyLock<Map<String, Value>> = LazyLock::new(|| {
    let Value::Object(settings) = json!({
        "accentColor": "#0a84ff",
        "colorStyle": "vivid",
        // How large the window draws everything, from 0.8 to 1.4.
        "interfaceScale": 0.9,
        "sidebarCollapsed": false,
        "usageRange": "7d",
        // Words a minute, which Usage compares dictation with.
        "typingSpeed": 50,
        "logRetentionDays": 30,

        "overlayWaveTheme": "black-rainbow",
        "overlayWaveCustom": {"mode": "gradient", "from": "#a78bfa", "to": "#f472b6"},
        "overlayWidth": "short",
        "overlayShowDuration": true,
        "streamingDisplayEnabled": false,

        "cloudAsr.profiles": [],
        "cloudAsr.activeProfileId": "",
        "cloudAsr.language": "auto",
        "cloudAi.profiles": [],
        "cloudAi.activeProfileId": "",
        // How the last test of each service went.
        "serviceChecks": {},

        // An empty prompt means the built-in one, and an empty service the one
        // in use for AI cleanup.
        "translate.targetLanguage": "en",
        "translate.prompt": "",
        "translate.aiProfileId": "",
        "ask.prompt": "",
        "ask.aiProfileId": "",
        "ask.searchMode": "auto",
        "ask.searchApiKey": "",
        "ask.useSelection": false,
        "contextSelectionEditPrompt": "",
        "contextSelectionAiProfileId": "",

        "ai.builtinPromptLanguage": "zh-CN",
        "aiPromptAppend": "",
        "injectHotwordsToPrompt": false,
        "activePresetId": styles::DEFAULT,
        "promptPresets": [],
        "presetShortcuts": {},
        // The built-in rules are off until the person saves them.
        "appPromptRules": [],

        "lowercaseAllCaps": true,
        "textPostProcess": {
            "autoSegment": true,
            "normalizeNumbers": true,
            "stripTrailingPunctuation": false,
            "punctuationToSpace": false,
        },
        "textReplacements": [],
        "customHotwordThemes": [],
        "customThemeActive": {},
        "builtinSetActive": {},
        "builtinSetWords": {},
        "builtinSetExtraWords": {},

        "webdav.url": "",
        "webdav.username": "",
        "webdav.password": "",
        "webdav.confirmedFolder": "",
        "webdav.confirmedUser": "",
        "webdav.enabled": false,
        "webdav.includeHistory": false,
        "webdav.includeAudio": false,
        "webdav.intervalHours": 24,
        "webdav.keepCount": 5,
        "webdav.lastAttemptAt": 0,
        "webdav.lastBackupAt": 0,
        "webdav.lastResult": null,
    }) else {
        unreachable!()
    };
    settings
});

#[derive(Clone, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Preferences {
    #[serde(rename = "ui.language")]
    pub locale: String,
    pub theme: String,
    pub work_mode: String,
    pub selected_mic: String,
    pub mic_noise_suppression: bool,
    pub mute_system_audio_while_recording: bool,
    pub paste_method: String,
    pub protect_clipboard: bool,
    pub ready_sound_enabled: bool,
    pub history_enabled: bool,
    pub audio_retention_enabled: bool,
    pub audio_retention_days: i64,
    pub shortcut_hands_free: String,
    #[serde(rename = "shortcutPTT")]
    pub shortcut_ptt: String,
    pub shortcut_toggle_ai: String,
    pub shortcut_translate: String,
    pub shortcut_ask: String,
    #[serde(rename = "localAsr.modelId")]
    pub model: String,
    #[serde(rename = "localAsr.language")]
    pub language: String,
    #[serde(rename = "localAsr.accelerator")]
    pub accelerator: String,
    #[serde(rename = "localAsr.gpuDevice")]
    pub device: String,
    #[serde(rename = "localAsr.unloadIdleSeconds")]
    pub idle: Option<u64>,
    #[serde(rename = "localAsr.downloadSource")]
    pub source: String,
    pub ai_enabled: bool,
    pub ai_min_duration_sec: f64,
    pub context_aware_writing_enabled: bool,
    pub launch_at_login: bool,
    pub start_hidden: bool,
    pub onboarding_complete: bool,
    #[serde(flatten)]
    pub extra: Map<String, Value>,
}

impl Default for Preferences {
    fn default() -> Self {
        Self {
            locale: "system".into(),
            theme: "system".into(),
            work_mode: "local".into(),
            selected_mic: String::new(),
            mic_noise_suppression: true,
            mute_system_audio_while_recording: false,
            paste_method: "standard".into(),
            protect_clipboard: false,
            ready_sound_enabled: true,
            history_enabled: true,
            audio_retention_enabled: true,
            audio_retention_days: -1,
            shortcut_hands_free: if cfg!(target_os = "macos") {
                "MetaRight"
            } else {
                "AltRight"
            }
            .into(),
            shortcut_ptt: String::new(),
            shortcut_toggle_ai: String::new(),
            shortcut_translate: String::new(),
            shortcut_ask: String::new(),
            model: "sensevoice-small-gguf".into(),
            language: "auto".into(),
            accelerator: "auto".into(),
            device: String::new(),
            idle: None,
            source: "HuggingFace".into(),
            ai_enabled: false,
            ai_min_duration_sec: 0.,
            context_aware_writing_enabled: false,
            launch_at_login: false,
            start_hidden: false,
            onboarding_complete: false,
            extra: Map::new(),
        }
    }
}

#[test]
fn a_setting_has_its_default_until_it_is_saved() {
    let saved = |settings: Value| serde_json::from_value::<Preferences>(settings).unwrap();
    let shown = |settings: Value| serde_json::to_value(saved(settings).visible()).unwrap();
    let new = shown(json!({}));
    for (key, default) in DEFAULTS.iter() {
        let secret = matches!(key.as_str(), "webdav.password" | "ask.searchApiKey");
        assert_eq!(new.get(key), (!secret).then_some(default), "{key}");
    }
    // Neither an empty text nor a value of another type is a choice.
    let odd = saved(json!({"overlayWidth":"","logRetentionDays":"7","overlayShowDuration":null}));
    assert_eq!(odd.text("overlayWidth"), "short");
    assert_eq!(odd.number("logRetentionDays"), 30);
    assert_eq!(
        shown(json!({"usageRange":"year"}))["usageRange"],
        new["usageRange"]
    );
    assert!(odd.flag("overlayShowDuration"));
    let part = shown(json!({"textPostProcess":{"autoSegment":false}}));
    assert_eq!(part["textPostProcess"]["autoSegment"], false);
    assert_eq!(part["textPostProcess"]["normalizeNumbers"], true);
    let warm = shown(json!({"theme":"claude"}));
    assert_eq!(warm["accentColor"], "#bd4c0a");
    let chosen = shown(json!({"theme":"claude","accentColor":"#e0457b"}));
    assert_eq!(chosen["accentColor"], "#e0457b");
}

#[test]
fn usage_range_survives_reopening_the_profile() {
    use crate::store::Store;
    let dir = tempfile::tempdir().unwrap();
    let db = Store::open(dir.path()).unwrap();
    let patch = Map::from_iter([("usageRange".into(), json!("all"))]);
    let prefs = db.prefs().unwrap().with(patch).unwrap();
    prefs.check().unwrap();
    db.set("settings", &prefs).unwrap();
    drop(db);
    let reopened = Store::open(dir.path()).unwrap();
    assert_eq!(
        reopened.prefs().unwrap().visible().extra["usageRange"],
        "all"
    );
}

#[test]
fn only_known_settings_can_be_saved() {
    let change = |patch: Value| Preferences::default().with(patch.as_object().unwrap().clone());
    let next = change(json!({"theme":"dark","overlayWidth":"long"})).unwrap();
    assert_eq!(
        (next.theme.as_str(), next.text("overlayWidth")),
        ("dark", "long")
    );
    assert!(change(json!({"overlayWith":"long"})).is_err());
    let sized = |scale: f64| change(json!({"interfaceScale":scale})).unwrap().check();
    assert!(sized(0.8).is_ok() && sized(1.4).is_ok());
    // Smaller or larger, the slider that puts it right could not be used.
    assert!(sized(0.).is_err() && sized(9.).is_err());
    assert!(change(json!({"typingSpeed":0})).unwrap().check().is_err());
    assert!(change(json!({"usageRange":"year"})).is_err());
}

fn usage_range(value: &Value) -> bool {
    matches!(value.as_str(), Some("today" | "7d" | "30d" | "all"))
}

impl Preferences {
    /// These settings with the ones in `patch` changed. Kept without a check, a
    /// misspelled one would never be read again.
    pub fn with(&self, patch: Map<String, Value>) -> Result<Self, String> {
        let mut all = serde_json::to_value(self).map_err(message)?;
        let settings = all.as_object_mut().unwrap();
        let known = |key: &String| DEFAULTS.contains_key(key) || settings.contains_key(key);
        if let Some(key) = patch.keys().find(|key| !known(key)) {
            return Err(format!("Unknown setting: {key}"));
        }
        if patch.get("usageRange").is_some_and(|v| !usage_range(v)) {
            return Err("Unsupported setting".into());
        }
        settings.extend(patch);
        serde_json::from_value(all).map_err(message)
    }

    /// What the interface sees: every setting, and no secret.
    pub fn visible(mut self) -> Self {
        for (key, default) in DEFAULTS.iter() {
            let value = if default.is_object() {
                Value::Object(self.parts(key))
            } else {
                self.value(key).clone()
            };
            self.extra.insert(key.clone(), value);
        }
        credentials::redact(&mut self);
        self
    }

    pub fn bindings(&self) -> Vec<Binding> {
        let base = [
            ("toggle", &self.shortcut_hands_free),
            ("hold", &self.shortcut_ptt),
            ("toggle-ai", &self.shortcut_toggle_ai),
            ("translate", &self.shortcut_translate),
            ("ask", &self.shortcut_ask),
        ]
        .into_iter()
        .map(|(action, key)| Binding {
            action: action.into(),
            shortcut: key.clone(),
            hold: action == "hold",
        });
        let presets = self
            .extra
            .get("presetShortcuts")
            .and_then(Value::as_object)
            .into_iter()
            .flatten()
            .filter_map(|(id, key)| {
                Some(Binding {
                    action: format!("preset:{id}"),
                    shortcut: key.as_str()?.into(),
                    hold: false,
                })
            });
        base.chain(presets).collect()
    }

    /// One of `DEFAULTS`, unless the person saved another value of that type.
    /// An empty text also means the default.
    pub fn value(&self, key: &str) -> &Value {
        let default = DEFAULTS.get(key);
        debug_assert!(default.is_some(), "{key} is missing from DEFAULTS");
        let default = default.unwrap_or(&Value::Null);
        match self.extra.get(key) {
            Some(saved) if key == "usageRange" && !usage_range(saved) => default,
            Some(saved)
                if default.is_null()
                    || discriminant(saved) == discriminant(default) && saved != "" =>
            {
                saved
            }
            // The old interface had a warm theme instead of accent colors.
            None if key == "accentColor" && self.theme == "claude" => {
                static WARM: LazyLock<Value> = LazyLock::new(|| "#bd4c0a".into());
                &WARM
            }
            _ => default,
        }
    }
    /// A setting with named parts, each saved or by default.
    pub fn parts(&self, key: &str) -> Map<String, Value> {
        let defaults = DEFAULTS.get(key).and_then(Value::as_object);
        let mut parts = defaults.cloned().unwrap_or_default();
        parts.extend(self.value(key).as_object().cloned().unwrap_or_default());
        parts
    }
    pub fn text(&self, key: &str) -> &str {
        self.value(key).as_str().unwrap_or_default()
    }
    pub fn list(&self, key: &str) -> &[Value] {
        self.value(key).as_array().map_or(&[], Vec::as_slice)
    }
    pub fn flag(&self, key: &str) -> bool {
        self.value(key).as_bool().unwrap_or_default()
    }
    pub fn number(&self, key: &str) -> i64 {
        self.value(key).as_i64().unwrap_or_default()
    }

    pub fn validated_paste_method(&self) -> Option<&str> {
        match self.paste_method.as_str() {
            method @ ("standard" | "appleScript" | "directTyping" | "remoteTyping") => Some(method),
            _ => None,
        }
    }

    pub fn check(&self) -> Result<(), String> {
        weight(&self.model)?;
        if self.idle.is_some_and(|n| n > 86_400)
            || !(0.0..=300.0).contains(&self.ai_min_duration_sec)
            || !(-1..=36500).contains(&self.audio_retention_days)
        {
            return Err("Time interval out of range".into());
        }
        let scale = self.value("interfaceScale").as_f64().unwrap_or_default();
        if !(0.8..=1.4).contains(&scale) || !(10..=300).contains(&self.number("typingSpeed")) {
            return Err("Unsupported setting".into());
        }
        if !matches!(self.work_mode.as_str(), "local" | "cloud_api")
            || self.validated_paste_method().is_none()
            || !matches!(self.accelerator.as_str(), "auto" | "gpu" | "cpu")
            || !matches!(self.locale.as_str(), "en" | "zh-CN" | "system")
            || !matches!(self.theme.as_str(), "light" | "dark" | "claude" | "system")
        {
            return Err("Unsupported setting".into());
        }
        offhand_keys::validate(&self.bindings())
    }
}
