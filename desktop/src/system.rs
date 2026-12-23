use crate::{main_only, store::message, State};
use serde_json::{json, Value};
use std::{
    path::PathBuf,
    sync::mpsc,
    time::{Duration, Instant},
};
use tauri::{AppHandle, WebviewWindow};
use tauri_plugin_opener::OpenerExt;

pub fn mic_permission() -> &'static str {
    #[cfg(target_os = "macos")]
    return offhand_input::microphone_permission();
    #[cfg(not(target_os = "macos"))]
    "authorized"
}

pub fn secure_input() -> bool {
    #[cfg(target_os = "macos")]
    {
        #[link(name = "Carbon", kind = "framework")]
        extern "C" {
            fn IsSecureEventInputEnabled() -> u8;
        }
        unsafe { IsSecureEventInputEnabled() != 0 }
    }
    #[cfg(not(target_os = "macos"))]
    false
}

#[tauri::command]
pub async fn grant(window: WebviewWindow, app: AppHandle, kind: String) -> Result<(), String> {
    main_only(&window)?;
    #[cfg(target_os = "macos")]
    {
        let pane = match kind.as_str() {
            "accessibility" => {
                if offhand_platform::permissions(true) {
                    return Ok(());
                }
                "Accessibility"
            }
            "microphone" => match mic_permission() {
                "authorized" => return Ok(()),
                "not_determined" => {
                    return tauri::async_runtime::spawn_blocking(offhand_input::authorize)
                        .await
                        .map_err(message)?
                }
                _ => "Microphone",
            },
            _ => return Err("Unknown permission".into()),
        };
        app.opener()
            .open_url(
                format!("x-apple.systempreferences:com.apple.preference.security?Privacy_{pane}"),
                None::<&str>,
            )
            .map_err(message)
    }
    #[cfg(not(target_os = "macos"))]
    {
        if kind != "microphone" {
            return Err("No such permission".into());
        }
        app.opener()
            .open_url("ms-settings:privacy-microphone", None::<&str>)
            .map_err(message)
    }
}

#[tauri::command]
pub async fn test_microphone(
    window: WebviewWindow,
    state: tauri::State<'_, State>,
) -> Result<f32, String> {
    main_only(&window)?;
    let p = state.core.store.prefs()?;
    tauri::async_runtime::spawn_blocking(move || {
        let (tx, rx) = mpsc::channel();
        let _stream = offhand_input::open(&p.selected_mic, p.mic_noise_suppression, tx)?;
        let end = Instant::now() + Duration::from_secs(3);
        let mut peak = None;
        while Instant::now() < end {
            match rx.recv_timeout(end.saturating_duration_since(Instant::now())) {
                Ok(offhand_input::Event::Samples(data)) => {
                    peak = peak.max(data.into_iter().map(i16::unsigned_abs).max())
                }
                Ok(offhand_input::Event::Fault(e)) => return Err(e),
                Err(mpsc::RecvTimeoutError::Timeout) => break,
                Err(_) => return Err("Microphone disconnected".into()),
            }
        }
        peak.map(|v| v as f32 / 32768.)
            .ok_or_else(|| "No microphone data".into())
    })
    .await
    .map_err(message)?
}

#[tauri::command]
pub async fn active_app(window: WebviewWindow) -> Result<Option<Value>, String> {
    main_only(&window)?;
    tauri::async_runtime::spawn_blocking(|| {
        offhand_platform::target(offhand_platform::TextRead::None)
            .ok()
            .map(|t| json!({"processName":t.process,"bundleId":t.bundle_id,"windowTitle":t.title}))
    })
    .await
    .map_err(message)
}

#[tauri::command]
pub fn open_link(app: AppHandle, url: String) -> Result<(), String> {
    let uri = reqwest::Url::parse(&url).map_err(message)?;
    if uri.scheme() != "https" || !uri.username().is_empty() || uri.password().is_some() {
        return Err("Open HTTPS links only".into());
    }
    app.opener()
        .open_url(uri.as_str(), None::<&str>)
        .map_err(message)
}

#[tauri::command]
pub fn reveal_file_in_folder(
    window: WebviewWindow,
    app: AppHandle,
    file_path: PathBuf,
) -> Result<(), String> {
    main_only(&window)?;
    app.opener().reveal_item_in_dir(file_path).map_err(message)
}

#[tauri::command]
pub fn read_words(window: WebviewWindow, path: PathBuf) -> Result<String, String> {
    main_only(&window)?;
    let m = path.metadata().map_err(message)?;
    if !m.is_file() || m.len() > 2_097_152 {
        return Err("Choose a text file under 2 MB".into());
    }
    std::fs::read_to_string(path).map_err(message)
}
#[tauri::command]
pub fn write_words(window: WebviewWindow, path: PathBuf, text: String) -> Result<(), String> {
    main_only(&window)?;
    std::fs::write(path, text).map_err(message)
}

#[tauri::command]
pub fn library(window: WebviewWindow) -> Result<Value, String> {
    main_only(&window)?;
    Ok(content().clone())
}

pub fn content() -> &'static Value {
    static LIBRARY: std::sync::LazyLock<Value> = std::sync::LazyLock::new(|| {
        let mut value: Value = serde_json::from_str(include_str!("../content/library.json"))
            .expect("embedded prompts");
        value["rules"] = serde_json::from_str(if cfg!(target_os = "macos") {
            include_str!("../content/macos.json")
        } else {
            include_str!("../content/windows.json")
        })
        .expect("embedded application rules");
        value["languages"] = serde_json::from_str(include_str!("../content/languages.json"))
            .expect("language names");
        value
    });
    &LIBRARY
}

#[tauri::command]
pub fn catalog() -> Value {
    json!({"asr":offhand_routes::catalog::models(),"ai":offhand_routes::writing::services()})
}
