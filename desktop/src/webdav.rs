mod address;
mod listing;
mod transport;

use crate::{
    preferences::Preferences,
    store::{message, now},
    State,
};
use reqwest::Url;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::{sync::Mutex, time::Duration};
use tauri::{async_runtime::spawn_blocking, AppHandle, Emitter, Manager, WebviewWindow};
use tempfile::{NamedTempFile, TempPath};
pub(crate) use transport::Archive;
use transport::Remote;

#[derive(Default)]
pub(crate) struct Service {
    pub(crate) gate: std::sync::Arc<tokio::sync::Mutex<()>>,
    current: Mutex<Option<Progress>>,
}

#[derive(Clone, Copy, Serialize)]
pub struct Progress {
    phase: &'static str,
    percent: u8,
}

fn progress(app: &AppHandle, phase: &'static str, percent: u8) {
    let value = (!phase.is_empty()).then_some(Progress { phase, percent });
    *app.state::<Service>().current.lock().unwrap() = value;
    let _ = app.emit_to("main", "webdav-backup-progress", value);
}

#[tauri::command]
pub fn webdav_progress(window: WebviewWindow, app: AppHandle) -> Result<Option<Progress>, String> {
    crate::main_only(&window)?;
    let value = *app.state::<Service>().current.lock().unwrap();
    Ok(value)
}

#[derive(Deserialize)]
pub struct Login {
    url: String,
    username: String,
    password: String,
}

impl Login {
    fn validate(&self) -> Result<Url, String> {
        let dir = address::directory(&self.url)?;
        let user = self.username.trim();
        if user.is_empty()
            || user.contains(':')
            || user.chars().any(char::is_control)
            || self.password.is_empty()
        {
            return Err("credentialsEmpty".into());
        }
        Ok(dir)
    }

    // Exact address shown beside the confirmation control. The actual request
    // target is constructed independently from validated URL path segments.
    fn destination(&self) -> String {
        format!(
            "{}/{}/",
            self.url.trim().trim_end_matches('/'),
            address::FOLDER
        )
    }
}

#[derive(Deserialize)]
pub struct Settings {
    login: Login,
    confirmed: Option<String>,
    enabled: bool,
    history: bool,
    audio: bool,
    hours: i64,
    keep: usize,
}

impl Settings {
    fn from_prefs(p: &Preferences) -> Self {
        let login = Login {
            url: p.text("webdav.url", "").into(),
            username: p.text("webdav.username", "").into(),
            password: p.text("webdav.password", "").into(),
        };
        let confirmed = (p.text("webdav.confirmedUser", "") == login.username)
            .then(|| p.text("webdav.confirmedFolder", "").to_owned());
        Self {
            login,
            confirmed,
            enabled: p.flag("webdav.enabled", false),
            history: p.flag("webdav.includeHistory", false),
            audio: p.flag("webdav.includeAudio", false),
            hours: number(p, "webdav.intervalHours", 24),
            keep: number(p, "webdav.keepCount", 5) as usize,
        }
    }

    fn validate(&self, write: bool) -> Result<(), String> {
        self.login.validate()?;
        if (write || self.enabled || self.confirmed.is_some())
            && self.confirmed.as_deref() != Some(self.login.destination().as_str())
        {
            return Err("unconfirmed".into());
        }
        if !matches!(self.keep, 1 | 3 | 5 | 10) || !matches!(self.hours, 24 | 72 | 168) {
            return Err("invalidSchedule".into());
        }
        Ok(())
    }

    fn apply(&self, prefs: &mut Preferences) {
        let user = self.login.username.trim();
        let url = self.login.url.trim();
        if prefs.text("webdav.url", "") != url || prefs.text("webdav.username", "") != user {
            for key in [
                "webdav.lastResult",
                "webdav.lastAttemptAt",
                "webdav.lastBackupAt",
            ] {
                prefs.extra.remove(key);
            }
        }
        for (key, value) in [
            ("webdav.url", json!(url)),
            ("webdav.username", json!(user)),
            ("webdav.password", json!(self.login.password)),
            ("webdav.confirmedFolder", json!(self.confirmed)),
            (
                "webdav.confirmedUser",
                json!(self.confirmed.as_ref().map(|_| user)),
            ),
            ("webdav.enabled", json!(self.enabled)),
            ("webdav.includeHistory", json!(self.history)),
            ("webdav.includeAudio", json!(self.audio)),
            ("webdav.intervalHours", json!(self.hours)),
            ("webdav.keepCount", json!(self.keep)),
        ] {
            prefs.extra.insert(key.into(), value);
        }
    }
}

fn number(p: &Preferences, key: &str, default: i64) -> i64 {
    p.extra.get(key).and_then(Value::as_i64).unwrap_or(default)
}

fn due(p: &Preferences, time: i64) -> bool {
    const HOUR: i64 = 3_600_000;
    if !p.flag("webdav.enabled", false) {
        return false;
    }
    let attempt = number(p, "webdav.lastAttemptAt", 0);
    let success = number(p, "webdav.lastBackupAt", 0);
    let hours = number(p, "webdav.intervalHours", 24).clamp(1, 168);
    (attempt <= success || time.saturating_sub(attempt) >= HOUR)
        && (success == 0 || time.saturating_sub(success) >= hours * HOUR)
}

fn update(app: &AppHandle, change: impl FnOnce(&mut Preferences)) -> Result<(), String> {
    let state = app.state::<State>();
    let _guard = state.settings_lock.lock().unwrap();
    let old = state.core.store.prefs()?;
    let mut next = old.clone();
    change(&mut next);
    crate::save(app, &old, &next)
}

#[tauri::command]
pub async fn webdav_configure(
    window: WebviewWindow,
    app: AppHandle,
    settings: Option<Settings>,
) -> Result<(), String> {
    crate::main_only(&window)?;
    let service = app.state::<Service>();
    let _gate = service.gate.try_lock().map_err(|_| "busy")?;
    let _read = app.state::<State>().maintenance.clone().read_owned().await;
    if let Some(config) = &settings {
        config.validate(false)?
    }
    let handle = app.clone();
    spawn_blocking(move || {
        update(&handle, |prefs| match settings {
            Some(config) => config.apply(prefs),
            None => prefs.extra.retain(|key, _| !key.starts_with("webdav.")),
        })
    })
    .await
    .map_err(message)?
}

#[tauri::command]
pub async fn webdav_list(
    window: WebviewWindow,
    login: Login,
    local: bool,
) -> Result<Vec<listing::Entry>, String> {
    crate::main_only(&window)?;
    Remote::connect(&login)?.list(local).await
}

fn temporary(app: &AppHandle) -> Result<NamedTempFile, String> {
    let folder = app.path().app_local_data_dir().map_err(|_| "disk")?;
    tempfile::Builder::new()
        .prefix(".dav-")
        .suffix(".zip")
        .tempfile_in(folder)
        .map_err(|_| "disk".into())
}

#[tauri::command]
pub async fn webdav_restore(
    window: WebviewWindow,
    app: AppHandle,
    login: Login,
    local: bool,
    name: String,
    size: Option<u64>,
) -> Result<Value, String> {
    crate::main_only(&window)?;
    let service = app.state::<Service>();
    let _gate = service.gate.try_lock().map_err(|_| "busy")?;
    let remote = Remote::connect(&login)?;
    let handle = app.clone();
    let (file, path) = spawn_blocking(move || temporary(&handle))
        .await
        .map_err(message)??
        .into_parts();
    let source = remote
        .download(local, &name, size, tokio::fs::File::from_std(file))
        .await?;
    let _read = app.state::<State>().maintenance.clone().read_owned().await;
    let handle = app.clone();
    spawn_blocking(move || crate::backup::inspect_remote(&handle, &path, source))
        .await
        .map_err(message)?
}

async fn snapshot(
    maintenance: std::sync::Arc<tokio::sync::RwLock<()>>,
    pack: impl FnOnce() -> Result<TempPath, String> + Send + 'static,
) -> Result<TempPath, String> {
    let guard = maintenance.read_owned().await;
    spawn_blocking(move || {
        let _guard = guard;
        pack()
    })
    .await
    .map_err(|_| "packing")?
}

async fn upload(app: &AppHandle, settings: &Settings, name: &str) -> Result<(u64, bool), String> {
    let remote = Remote::connect(&settings.login)?;
    let (history, audio) = (settings.history, settings.audio);
    progress(app, if audio { "packingAudio" } else { "packingData" }, 5);
    let handle = app.clone();
    let path = snapshot(app.state::<State>().maintenance.clone(), move || {
        let path = temporary(&handle)?.into_temp_path();
        crate::backup::write_zip(&handle.state::<State>().core.store, &path, history, audio)
            .map_err(|_| "packing")?;
        Ok(path)
    })
    .await?;
    let bytes = tokio::fs::metadata(&path).await.map_err(|_| "disk")?.len();
    if bytes == 0 {
        return Err("packing".into());
    }
    if bytes > transport::MAX_ARCHIVE {
        return Err("largeArchive".into());
    }
    let cleaned = remote
        .publish(app, &path, bytes, name, settings.keep)
        .await?;
    Ok((bytes, cleaned))
}

async fn run(app: &AppHandle, scheduled: bool) -> Result<(), String> {
    let service = app.state::<Service>();
    let _gate = service.gate.try_lock().map_err(|_| "busy")?;
    let state = app.state::<State>();
    let core = state.core.clone();
    let settings = spawn_blocking(move || {
        let p = core.store.prefs()?;
        if scheduled && !due(&p, now()) {
            return Ok::<_, String>(None);
        }
        let settings = Settings::from_prefs(&p);
        settings.validate(true)?;
        Ok(Some(settings))
    })
    .await
    .map_err(message)??;
    let Some(settings) = settings else {
        return Ok(());
    };
    let name = address::new_name();
    let mut result = json!({"ok": false, "at": now(), "fileName": name, "bytes": 0,
        "includeHistory": settings.history, "includeAudio": settings.audio, "error": "interrupted"});
    // Persist before packing so a crash cannot leave a stale success or retry loop.
    let handle = app.clone();
    let pending = result.clone();
    spawn_blocking(move || {
        update(&handle, |p| {
            p.extra
                .insert("webdav.lastAttemptAt".into(), pending["at"].clone());
            p.extra.insert("webdav.lastResult".into(), pending);
        })
    })
    .await
    .map_err(message)??;
    progress(app, "preparing", 1);
    let outcome = upload(app, &settings, &name).await;
    result["at"] = json!(now());
    match &outcome {
        Ok((bytes, cleaned)) => {
            result["ok"] = json!(true);
            result["bytes"] = json!(bytes);
            result["error"] = Value::Null;
            result["cleanupFailed"] = json!(!cleaned);
        }
        Err(error) => result["error"] = json!(error),
    }
    let handle = app.clone();
    let saved = spawn_blocking(move || {
        update(&handle, |p| {
            if result["ok"] == true {
                p.extra
                    .insert("webdav.lastBackupAt".into(), result["at"].clone());
            }
            p.extra.insert("webdav.lastResult".into(), result);
        })
    })
    .await;
    progress(app, "", 0);
    saved.map_err(message)??;
    outcome.map(|_| ())
}

#[tauri::command]
pub async fn webdav_backup_now(window: WebviewWindow, app: AppHandle) -> Result<(), String> {
    crate::main_only(&window)?;
    run(&app, false).await
}

pub fn start(app: AppHandle) {
    app.manage(Service::default());
    tauri::async_runtime::spawn(async move {
        tokio::time::sleep(Duration::from_secs(120)).await;
        loop {
            if let Err(error) = run(&app, true).await {
                if error != "busy" {
                    crate::reports::log(&app, "error", "webdav_backup_failed");
                }
            }
            tokio::time::sleep(Duration::from_secs(15 * 60)).await;
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn history_can_be_retranscribed_while_a_packed_backup_is_in_flight() {
        let root = tempfile::tempdir().unwrap();
        let store = crate::store::Store::open(root.path()).unwrap();
        let maintenance = std::sync::Arc::new(tokio::sync::RwLock::new(()));
        let path = NamedTempFile::new_in(root.path()).unwrap().into_temp_path();
        let packed = snapshot(maintenance.clone(), move || {
            crate::backup::write_zip(&store, &path, true, false)?;
            Ok(path)
        })
        .await
        .unwrap();
        let _retranscribe = maintenance.try_write_owned().unwrap();
        assert!(packed.is_file());
    }

    #[test]
    fn credentials_do_not_authorize_any_writes_or_follow_edits() {
        let mut p = Preferences::default();
        for (key, value) in [
            ("webdav.url", "https://example.org/old/"),
            ("webdav.username", "a"),
            ("webdav.password", "fixture"),
        ] {
            p.extra.insert(key.into(), json!(value));
        }
        assert!(Settings::from_prefs(&p).validate(true).is_err());
        p.extra.insert(
            "webdav.confirmedFolder".into(),
            json!("https://example.org/old/SayIt-Local/"),
        );
        p.extra.insert("webdav.confirmedUser".into(), json!("a"));
        Settings::from_prefs(&p).validate(true).unwrap();
        p.extra.insert("webdav.username".into(), json!("b"));
        assert!(Settings::from_prefs(&p).validate(true).is_err());
        p.extra.insert("webdav.username".into(), json!("a"));
        p.extra
            .insert("webdav.url".into(), json!("https://example.org/other/"));
        assert!(Settings::from_prefs(&p).validate(true).is_err());
    }

    #[test]
    fn scheduled_failures_back_off_without_resetting_daily_interval() {
        const HOUR: i64 = 3_600_000;
        let mut p = Preferences::default();
        assert!(!due(&p, HOUR));
        p.extra.insert("webdav.enabled".into(), json!(true));
        assert!(due(&p, HOUR));
        p.extra.insert("webdav.lastBackupAt".into(), json!(HOUR));
        assert!(!due(&p, 25 * HOUR - 1));
        assert!(due(&p, 25 * HOUR));
        p.extra
            .insert("webdav.lastAttemptAt".into(), json!(25 * HOUR));
        assert!(!due(&p, 26 * HOUR - 1));
        assert!(due(&p, 26 * HOUR));
    }
}
