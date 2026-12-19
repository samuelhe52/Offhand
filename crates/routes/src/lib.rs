//! The UI consumes the same provider descriptions as the native dispatchers.
use serde::{Deserialize, Serialize};
use std::sync::Arc;
use ts_rs::TS;

pub mod catalog;
pub mod files;
pub mod live;
pub mod managed;
pub mod writing;

pub type Captions = Arc<dyn Fn(String) + Send + Sync>;
pub type Samples = tokio::sync::mpsc::UnboundedReceiver<Vec<i16>>;

#[derive(Serialize, Deserialize, Default, Clone, TS)]
#[serde(default, rename_all = "camelCase")]
pub struct Profile {
    pub id: String,
    pub name: String,
    pub provider: String,
    pub model: String,
    pub api_url: String,
    pub api_key: String,
    pub app_id: String,
    pub console: String,
    pub other_key: String,
    pub workspace_id: String,
    pub protocol: String,
    pub omni_prompt: String,
}

#[derive(Serialize, Deserialize, Clone, Default, TS)]
#[serde(default, rename_all = "camelCase")]
pub struct AiProfile {
    pub id: String,
    pub provider: String,
    pub api_url: String,
    pub api_key: String,
    pub model: String,
}

#[derive(Serialize, TS)]
#[serde(rename_all = "camelCase")]
pub struct AiService {
    pub id: &'static str,
    pub name: &'static str,
    pub url: &'static str,
    pub models: &'static [&'static str],
    pub keyless: bool,
}

#[derive(Serialize, TS, Clone, Copy)]
#[serde(rename_all = "camelCase")]
pub struct Model {
    pub provider: &'static str,
    pub id: &'static str,
    pub route: &'static str,
    pub api_model: &'static str,
    pub live: bool,
    pub integrated: bool,
    pub custom_url: bool,
    pub workspace: bool,
    pub language: bool,
    pub live_keywords: &'static str,
    pub file_keywords: &'static str,
}

#[derive(Clone)]
pub struct Cloud {
    pub profile: Profile,
    pub language: String,
    pub words: Vec<String>,
    pub model: Model,
}

#[derive(Default)]
pub struct Transcript {
    pub text: String,
    pub model: String,
    pub route: String,
}

#[derive(Clone, Default)]
pub struct Context {
    pub before: String,
    pub selection: String,
    pub after: String,
}

#[derive(Clone, Default)]
pub struct ServerRequest {
    pub url: String,
    pub device_id: String,
    pub app_version: String,
    pub source: String,
    pub language: String,
    pub hotwords: Vec<String>,
    pub prompt: String,
    pub context: Option<Context>,
    pub disable_ai: bool,
    pub app: String,
    pub process: String,
    pub title: String,
}

pub struct Stop {
    pub disable_ai: bool,
    pub hold_ms: Option<u64>,
}

#[derive(Default)]
pub struct ManagedResult {
    pub raw: String,
    pub cleaned: String,
    pub model: String,
    pub engine: String,
    pub asr_ms: u64,
    pub llm_ms: u64,
    pub ai_available: bool,
    pub context_applied: bool,
    pub ai_status: String,
    pub ai_provider: String,
}
