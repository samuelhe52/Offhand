//! The UI consumes the same provider descriptions as the native dispatchers.
use serde::{Deserialize, Serialize};
use std::sync::Arc;

pub mod catalog;
pub mod files;
pub mod live;
pub mod writing;

#[cfg(test)]
mod contracts;

pub type Captions = Arc<dyn Fn(String) + Send + Sync>;
pub type Samples = tokio::sync::mpsc::UnboundedReceiver<Vec<i16>>;

#[derive(Serialize, Deserialize, Default, Clone)]
#[cfg_attr(test, derive(ts_rs::TS))]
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

#[derive(Serialize, Deserialize, Clone, Default)]
#[cfg_attr(test, derive(ts_rs::TS))]
#[serde(default, rename_all = "camelCase")]
pub struct AiProfile {
    pub id: String,
    pub provider: String,
    pub api_url: String,
    pub api_key: String,
    pub model: String,
}

#[derive(Serialize)]
#[cfg_attr(test, derive(ts_rs::TS))]
#[serde(rename_all = "camelCase")]
pub struct AiService {
    pub id: &'static str,
    pub name: &'static str,
    pub url: &'static str,
    pub models: &'static [&'static str],
    pub keyless: bool,
}

#[derive(Serialize, Clone, Copy)]
#[cfg_attr(test, derive(ts_rs::TS))]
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
