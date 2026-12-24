use serde::Serialize;

/// One frame of the recording panel.
#[derive(Clone, Serialize, Default)]
#[cfg_attr(test, derive(ts_rs::TS))]
#[serde(rename_all = "camelCase")]
pub struct View {
    pub phase: &'static str,
    #[cfg_attr(test, ts(type = "number"))]
    pub turn: u64,
    pub action: &'static str,
    #[cfg_attr(test, ts(type = "number"))]
    pub elapsed_ms: u64,
    pub level: f32,
    pub cleanup: Option<bool>,
    pub detail: String,
    pub text: String,
    pub locale: String,
    pub wave: String,
    #[cfg_attr(test, ts(type = "CustomWave"))]
    pub custom: serde_json::Value,
    pub width: String,
    pub show_time: bool,
    pub caption: String,
    #[cfg_attr(test, ts(type = "number"))]
    pub remaining: u64,
    pub sources: Vec<String>,
}
