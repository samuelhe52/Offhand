use crate::View;
use serde_json::Value;
use std::path::Path;

/// What the core needs from the app around it. Calls can come from any thread.
pub trait Shell: Send + Sync + 'static {
    /// Tells the main window that something changed.
    fn emit(&self, event: &str, payload: Value);
    /// Shows one frame of the recording panel.
    fn present(&self, view: &View);
    fn copy(&self, text: String) -> Result<(), String>;
    fn open_url(&self, url: &str) -> Result<(), String>;
    fn open_path(&self, path: &Path) -> Result<(), String>;
    fn reveal(&self, path: &Path) -> Result<(), String>;
    fn opens_at_login(&self) -> Result<bool, String>;
    fn set_open_at_login(&self, on: bool) -> Result<(), String>;
    /// The interface language changed, so menus need their other names.
    fn localize(&self, chinese: bool);
}
