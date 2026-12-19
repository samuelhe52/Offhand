mod archive;
mod journal;
mod notices;

use crate::{main_only, preferences::Preferences, store::message as err, State};
use chrono::Local;
use reqwest::{multipart, Client, Response};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::{path::PathBuf, time::Duration};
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

fn destination(p: &Preferences, expected: &str) -> Result<String, String> {
    let saved = p.text("server.url", "").trim();
    if saved.is_empty() || saved != expected.trim() {
        return Err("Server changed or not configured".into());
    }
    sayit_routes::managed::http_base(saved)
}

fn client(seconds: u64) -> Result<Client, String> {
    Client::builder()
        .redirect(reqwest::redirect::Policy::none())
        .timeout(Duration::from_secs(seconds))
        .connect_timeout(Duration::from_secs(8))
        .build()
        .map_err(|_| "Network unavailable".into())
}

async fn small_json(mut response: Response) -> Result<Value, String> {
    let mut bytes = Vec::new();
    while let Some(chunk) = response.chunk().await.map_err(|_| "Invalid response")? {
        if bytes.len() + chunk.len() > 64 * 1024 {
            return Err("Response too large".into());
        }
        bytes.extend_from_slice(&chunk);
    }
    serde_json::from_slice(&bytes).map_err(|_| "Invalid response".into())
}

#[tauri::command]
pub async fn notice(
    window: WebviewWindow,
    state: tauri::State<'_, State>,
    server: String,
    locale: String,
) -> Result<Option<Value>, String> {
    main_only(&window)?;
    let p = state.core.store.prefs()?;
    let base = destination(&p, &server)?;
    let response = client(8)?
        .get(format!("{base}/api/notice"))
        .header("Cache-Control", "no-store")
        .send()
        .await
        .map_err(|_| "Notice unavailable")?;
    if !response.status().is_success() {
        return Ok(None);
    }
    Ok(notices::display(
        small_json(response).await?,
        &locale,
        env!("CARGO_PKG_VERSION"),
        chrono::Utc::now(),
    ))
}

fn chinese(p: &Preferences) -> bool {
    p.locale == "zh-CN"
        || (p.locale == "system" && sys_locale::get_locale().is_some_and(|s| s.starts_with("zh")))
}

fn feedback_body(text: &str, attachment: Option<Value>, zh: bool) -> Result<Value, String> {
    let text = text.trim();
    match text.chars().count() {
        0..=1 => {
            return Err(if zh {
                "请输入至少 2 个字的反馈"
            } else {
                "Write at least 2 characters"
            }
            .into())
        }
        1001.. => {
            return Err(if zh {
                "反馈内容不能超过 1000 字"
            } else {
                "Feedback can't exceed 1,000 characters"
            }
            .into())
        }
        _ => {}
    }
    let transcript = if let Some(value) = attachment {
        let field = |k: &str| {
            value[k]
                .as_str()
                .map(|s| s.chars().take(5000).collect::<String>())
                .ok_or("Invalid transcript")
        };
        let seconds = value["duration_sec"]
            .as_f64()
            .filter(|v| *v >= 0.0)
            .ok_or("Invalid transcript duration")?;
        json!({"asr_text": field("asr_text")?, "ai_text": field("ai_text")?, "duration_sec": seconds})
    } else {
        Value::Null
    };
    Ok(
        json!({"feedback_text": text, "transcript": transcript,"app_version":env!("CARGO_PKG_VERSION")}),
    )
}

fn feedback_id(store: &crate::store::Store) -> Result<String, String> {
    let db = store.lock();
    db.execute(
        "INSERT OR IGNORE INTO kv(name,data) VALUES('feedback-id',json_quote(?))",
        [uuid::Uuid::new_v4().to_string()],
    )
    .map_err(err)?;
    db.query_row(
        "SELECT json_extract(data,'$') FROM kv WHERE name='feedback-id'",
        [],
        |row| row.get(0),
    )
    .map_err(err)
}

#[tauri::command]
pub async fn feedback(
    window: WebviewWindow,
    state: tauri::State<'_, State>,
    message: String,
    server: String,
    transcript: Option<Value>,
) -> Result<(), String> {
    main_only(&window)?;
    let p = state.core.store.prefs()?;
    let zh = chinese(&p);
    let base = destination(&p, &server).map_err(|_| {
        if zh {
            "请确认私有服务器地址"
        } else {
            "Check the private server address"
        }
    })?;
    let mut body = feedback_body(&message, transcript, zh)?;
    body["machine_id"] = feedback_id(&state.core.store)?.into();
    let response = client(25)?
        .post(format!("{base}/api/feedback"))
        .json(&body)
        .send()
        .await
        .map_err(|_| {
            if zh {
                "网络错误，请稍后重试"
            } else {
                "Network error. Try again in a moment."
            }
        })?;
    match response.status().as_u16() {
        200..=299 => Ok(()),
        429 => Err(if zh {
            "发送太频繁，请稍后再试"
        } else {
            "You're sending feedback too often. Try again shortly."
        }
        .into()),
        code => Err(if zh {
            format!("发送失败 ({code})")
        } else {
            format!("Sending failed ({code})")
        }),
    }
}

#[tauri::command]
pub async fn diagnostic_report(
    window: WebviewWindow,
    app: AppHandle,
    state: tauri::State<'_, State>,
    request: Request<'_>,
) -> Result<Option<String>, String> {
    main_only(&window)?;
    let InvokeBody::Raw(raw) = request.body() else {
        return Err("Invalid report".into());
    };
    let (form, payload) = archive::parse(raw)?;
    let core = state.core.clone();
    let payload = payload.to_vec();
    let server = form.server.clone();
    let packed = tauri::async_runtime::spawn_blocking(move || {
        let p = core.store.prefs()?;
        let save_path = if let Some(server) = &form.server {
            if p.work_mode != "server" {
                return Err("Server mode required".into());
            }
            destination(&p, server)?;
            None
        } else {
            let name = format!("sayit-diagnostics-{}.zip", Local::now().date_naive());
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
                return Ok(None);
            };
            let path = path.into_path().map_err(err)?;
            if !path
                .extension()
                .is_some_and(|ext| ext.eq_ignore_ascii_case("zip"))
            {
                return Err("ZIP extension required".into());
            }
            Some(path)
        };
        let view = journal::snapshot(
            &log_dir(&app)?,
            journal::retention(&p),
            form.occurrence,
            Local::now(),
        )?;
        if let Some(path) = save_path {
            let mut out =
                tempfile::NamedTempFile::new_in(path.parent().ok_or("Invalid destination")?)
                    .map_err(err)?;
            archive::pack(&mut out, &p, &view, &form, &payload)?;
            out.persist(path).map_err(err)?;
            Ok(Some(Vec::new()))
        } else {
            let mut out = std::io::Cursor::new(Vec::new());
            archive::pack(&mut out, &p, &view, &form, &payload)?;
            Ok::<_, String>(Some(out.into_inner()))
        }
    })
    .await
    .map_err(err)??;
    let Some(bytes) = packed else {
        return Ok(None);
    };
    let Some(server) = server else {
        return Ok(Some("saved".into()));
    };
    // Recheck after image processing. A settings change must never retarget an upload.
    let p = state.core.store.prefs()?;
    if p.work_mode != "server" {
        return Err("Server mode required".into());
    }
    let base = destination(&p, &server)?;
    let file = multipart::Part::bytes(bytes)
        .file_name("diagnostics.zip")
        .mime_str("application/zip")
        .map_err(err)?;
    let response = client(90)?
        .post(format!("{base}/api/diagnostics"))
        .multipart(multipart::Form::new().part("diagnostics", file))
        .send()
        .await
        .map_err(|_| "Network unavailable")?;
    if !response.status().is_success() {
        return Err(format!("HTTP {}", response.status().as_u16()));
    }
    let result = small_json(response).await?;
    let id = result["ticket_id"]
        .as_str()
        .filter(|s| {
            !s.is_empty()
                && s.len() <= 128
                && s.bytes()
                    .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_'))
        })
        .ok_or("Missing ticket")?;
    Ok(Some(id.to_owned()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn feedback_rate_limit_token_is_stable_and_distinct_from_usage() {
        let dir = tempfile::tempdir().unwrap();
        let open = || crate::store::Store::open(dir.path()).unwrap();
        let id = feedback_id(&open()).unwrap();
        assert_eq!(feedback_id(&open()).unwrap(), id);
        assert_ne!(id, "anonymous");
        assert!(open().get::<Option<String>>("device").unwrap().is_none());
        let other = tempfile::tempdir().unwrap();
        assert_ne!(
            id,
            feedback_id(&crate::store::Store::open(other.path()).unwrap()).unwrap()
        );
    }
    #[test]
    fn feedback_forwards_only_visible_fields_and_requires_the_confirmed_server() {
        let mut p = Preferences::default();
        p.extra.insert(
            "server.url".into(),
            json!("wss://example.invalid/prefix/ws/transcribe"),
        );
        assert_eq!(
            destination(&p, p.text("server.url", "")).unwrap(),
            "https://example.invalid/prefix"
        );
        assert!(destination(&p, "https://elsewhere.invalid").is_err());
        let body = feedback_body(
            "  report  ",
            Some(json!({
                "asr_text": "原文", "ai_text": "result", "duration_sec": 1.4,
                "window_title": "secret", "prompt_summary": "secret"
            })),
            false,
        )
        .unwrap();
        assert_eq!(
            body["transcript"],
            json!({"asr_text": "原文", "ai_text": "result", "duration_sec": 1.4})
        );
        assert_eq!(body["feedback_text"], "report");
        assert_eq!(body["app_version"], env!("CARGO_PKG_VERSION"));
        assert!(feedback_body("test", None, false).unwrap()["transcript"].is_null());
        assert!(feedback_body(" x  ", None, false).is_err());
    }
}
