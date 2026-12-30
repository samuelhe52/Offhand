use crate::{store::message, tasks::spawn_blocking, App};
use serde_json::{json, Value};
use std::{
    path::PathBuf,
    sync::mpsc,
    time::{Duration, Instant},
};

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

pub async fn grant(app: &App, kind: String) -> Result<(), String> {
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
                    return spawn_blocking(offhand_input::authorize)
                        .await
                        .map_err(message)?
                }
                _ => "Microphone",
            },
            _ => return Err("Unknown permission".into()),
        };
        app.shell.open_url(&format!(
            "x-apple.systempreferences:com.apple.preference.security?Privacy_{pane}"
        ))
    }
    #[cfg(not(target_os = "macos"))]
    {
        if kind != "microphone" {
            return Err("No such permission".into());
        }
        app.shell.open_url("ms-settings:privacy-microphone")
    }
}

pub async fn test_microphone(app: &App) -> Result<f32, String> {
    let p = app.core.store.prefs()?;
    spawn_blocking(move || {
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
                Err(_) => return Err("microphone_lost".into()),
            }
        }
        peak.map(|v| v as f32 / 32768.)
            .ok_or_else(|| "microphone_silent".into())
    })
    .await
    .map_err(message)?
}

pub async fn active_app() -> Result<Option<Value>, String> {
    spawn_blocking(|| {
        offhand_platform::target(offhand_platform::TextRead::None)
            .ok()
            .map(|t| json!({"processName":t.process,"bundleId":t.bundle_id,"windowTitle":t.title}))
    })
    .await
    .map_err(message)
}

pub fn open_link(app: &App, url: &str) -> Result<(), String> {
    let uri = reqwest::Url::parse(url).map_err(message)?;
    if uri.scheme() != "https" || !uri.username().is_empty() || uri.password().is_some() {
        return Err("Open HTTPS links only".into());
    }
    app.shell.open_url(uri.as_str())
}

const WORD_FILE_BYTES: u64 = 2 * 1024 * 1024;

pub fn read_words(path: PathBuf) -> Result<String, String> {
    let m = path.metadata().map_err(message)?;
    if !m.is_file() || m.len() > WORD_FILE_BYTES {
        return Err("word_file_too_large".into());
    }
    std::fs::read_to_string(path).map_err(message)
}
pub fn write_words(path: PathBuf, text: String) -> Result<(), String> {
    std::fs::write(path, text).map_err(message)
}

pub fn content() -> &'static Value {
    static LIBRARY: std::sync::LazyLock<Value> = std::sync::LazyLock::new(|| {
        let mut value: Value = serde_json::from_str(include_str!("../content/library.json"))
            .expect("embedded prompts");
        value["wordFileBytes"] = WORD_FILE_BYTES.into();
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

pub fn catalog() -> Value {
    json!({"asr":offhand_routes::catalog::models(),"ai":offhand_routes::writing::services()})
}
