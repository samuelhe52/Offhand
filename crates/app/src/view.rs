use serde::Serialize;

/// One frame of the recording panel.
#[derive(Clone, Serialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct View {
    pub phase: &'static str,
    pub turn: u64,
    pub action: &'static str,
    pub elapsed_ms: u64,
    pub level: f32,
    pub cleanup: Option<bool>,
    pub detail: String,
    pub text: String,
    pub locale: String,
    pub wave: String,
    pub custom: serde_json::Value,
    pub width: String,
    pub show_time: bool,
    pub caption: String,
    pub remaining: u64,
    pub sources: Vec<String>,
}
