use offhand_keys::Binding;
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};

use crate::models::weight;

#[derive(Clone, Serialize, Deserialize)]
#[cfg_attr(test, derive(ts_rs::TS))]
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
    pub show_transcript_on_failure: bool,
    pub ready_sound_enabled: bool,
    pub history_enabled: bool,
    pub audio_retention_enabled: bool,
    #[cfg_attr(test, ts(type = "number"))]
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
    #[cfg_attr(test, ts(type = "number | null"))]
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
    #[cfg_attr(test, ts(skip))]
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
            show_transcript_on_failure: true,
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
fn effective_settings_expose_existing_replacements_but_respect_an_empty_list() {
    let prefs: Preferences = serde_json::from_str("{}").unwrap();
    assert_eq!(
        prefs.visible().extra["textReplacements"],
        crate::text::default_replacements()
    );
    let opted_out: Preferences = serde_json::from_str(r#"{"textReplacements":[]}"#).unwrap();
    assert_eq!(
        opted_out.visible().extra["textReplacements"],
        serde_json::json!([])
    );
}

impl Preferences {
    pub fn visible(mut self) -> Self {
        crate::credentials::redact(&mut self);
        self.extra
            .entry("textReplacements")
            .or_insert_with(crate::text::default_replacements);
        self.extra
            .entry("overlayShowDuration")
            .or_insert(Value::Bool(true));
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

    pub fn text<'a>(&'a self, key: &str, default: &'a str) -> &'a str {
        self.extra
            .get(key)
            .and_then(Value::as_str)
            .unwrap_or(default)
    }
    pub fn list(&self, key: &str) -> &[Value] {
        self.extra
            .get(key)
            .and_then(Value::as_array)
            .map_or(&[], Vec::as_slice)
    }
    pub fn flag(&self, key: &str, default: bool) -> bool {
        self.extra
            .get(key)
            .and_then(Value::as_bool)
            .unwrap_or(default)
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
