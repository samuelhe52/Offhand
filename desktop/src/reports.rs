mod archive;
mod journal;

use crate::{main_only, preferences::Preferences, store::message as err, State};
use chrono::Local;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::path::PathBuf;
use tauri::{
    ipc::{InvokeBody, Request},
    AppHandle, Manager, WebviewWindow,
};
use tauri_plugin_dialog::DialogExt;
use tauri_plugin_opener::OpenerExt;

#[derive(Clone, Copy, Deserialize, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Occurrence {
    #[serde(rename = "within_1h")]
    Hour,
    Today,
    Older,
}

impl Occurrence {
    fn label(self) -> &'static str {
        match self {
            Self::Hour => "Within 1 hour",
            Self::Today => "Today",
            Self::Older => "Earlier",
        }
    }
}

fn log_dir(app: &AppHandle) -> Result<PathBuf, String> {
    Ok(app.path().app_local_data_dir().map_err(err)?.join("logs"))
}

pub fn log(app: &AppHandle, level: &str, event: &str) {
    let Some(entry) = journal::Entry::new(Local::now(), level, event) else {
        return;
    };
    let app = app.clone();
    tauri::async_runtime::spawn_blocking(move || {
        let Ok(dir) = log_dir(&app) else {
            return;
        };
        let days = app
            .try_state::<State>()
            .and_then(|s| s.core.store.prefs().ok())
            .as_ref()
            .map_or(30, journal::retention);
        // Diagnostics failures must not feed back into storage error logging.
        let _ = journal::append(&dir, days, entry);
    });
}

#[tauri::command]
pub async fn open_log_folder(window: WebviewWindow, app: AppHandle) -> Result<(), String> {
    main_only(&window)?;
    tauri::async_runtime::spawn_blocking(move || {
        let dir = log_dir(&app)?;
        journal::ensure_dir(&dir)?;
        app.opener()
            .open_path(dir.to_string_lossy().into_owned(), None::<&str>)
            .map_err(err)
    })
    .await
    .map_err(err)?
}

#[tauri::command]
pub async fn diagnostic_log(
    window: WebviewWindow,
    app: AppHandle,
    state: tauri::State<'_, State>,
) -> Result<Value, String> {
    main_only(&window)?;
    let core = state.core.clone();
    tauri::async_runtime::spawn_blocking(move || {
        let days = journal::retention(&core.store.prefs()?);
        let mut result = journal::recent(&log_dir(&app)?, days)?;
        result["memoryMb"] =
            json!(memory_stats::memory_stats().map(|m| m.physical_mem / (1024 * 1024)));
        Ok(result)
    })
    .await
    .map_err(err)?
}

#[tauri::command]
pub async fn diagnostic_preview(
    window: WebviewWindow,
    app: AppHandle,
    state: tauri::State<'_, State>,
    occurrence: Occurrence,
) -> Result<Value, String> {
    main_only(&window)?;
    let core = state.core.clone();
    tauri::async_runtime::spawn_blocking(move || {
        let p = core.store.prefs()?;
        let mut result = journal::snapshot(
            &log_dir(&app)?,
            journal::retention(&p),
            occurrence,
            Local::now(),
        )?
        .summary;
        result["settings"] = archive::settings(&p);
        Ok(result)
    })
    .await
    .map_err(err)?
}

fn chinese(p: &Preferences) -> bool {
    p.locale == "zh-CN"
        || (p.locale == "system" && sys_locale::get_locale().is_some_and(|s| s.starts_with("zh")))
}

/// Returns false when the save dialog is dismissed.
#[tauri::command]
pub async fn diagnostic_report(
    window: WebviewWindow,
    app: AppHandle,
    state: tauri::State<'_, State>,
    request: Request<'_>,
) -> Result<bool, String> {
    main_only(&window)?;
    let InvokeBody::Raw(raw) = request.body() else {
        return Err("Invalid report".into());
    };
    let (form, payload) = archive::parse(raw)?;
    let core = state.core.clone();
    let payload = payload.to_vec();
    tauri::async_runtime::spawn_blocking(move || {
        let p = core.store.prefs()?;
        let name = format!("offhand-diagnostics-{}.zip", Local::now().date_naive());
        let Some(path) = app
            .dialog()
            .file()
            .set_file_name(name)
            .add_filter(
                if chinese(&p) {
                    "诊断包"
                } else {
                    "Diagnostics archive"
                },
                &["zip"],
            )
            .blocking_save_file()
        else {
            return Ok(false);
        };
        let path = path.into_path().map_err(err)?;
        if !path
            .extension()
            .is_some_and(|ext| ext.eq_ignore_ascii_case("zip"))
        {
            return Err("ZIP extension required".into());
        }
        let view = journal::snapshot(
            &log_dir(&app)?,
            journal::retention(&p),
            form.occurrence,
            Local::now(),
        )?;
        let mut out = tempfile::NamedTempFile::new_in(path.parent().ok_or("Invalid destination")?)
            .map_err(err)?;
        archive::pack(&mut out, &p, &view, &form, &payload)?;
        out.persist(path).map_err(err)?;
        Ok(true)
    })
    .await
    .map_err(err)?
}
