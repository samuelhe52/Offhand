use crate::{
    main_only, policy,
    preferences::Preferences,
    store::{message, read_pcm},
    State,
};
use offhand_routes::{files, writing, Model, Profile};
use serde_json::{json, Value};
use std::{
    sync::Arc,
    time::{Duration, Instant},
};
use tauri::WebviewWindow;

#[tauri::command]
pub fn active_model(
    window: WebviewWindow,
    state: tauri::State<'_, State>,
) -> Result<Option<Model>, String> {
    main_only(&window)?;
    let p = state.core.store.prefs()?;
    if p.work_mode != "cloud_api" {
        return Ok(None);
    }
    Ok(policy::cloud(&p, Vec::new()).ok().map(|c| Model {
        live: policy::live_eligible(&c),
        ..c.model
    }))
}
#[tauri::command]
pub async fn test_search(
    window: WebviewWindow,
    state: tauri::State<'_, State>,
    key: String,
    profile_id: String,
    preview: bool,
) -> Result<Value, String> {
    main_only(&window)?;
    let key = if preview || key.trim().is_empty() {
        let p = state.core.store.prefs()?;
        let profile = policy::ask_profile(&p, &profile_id);
        if preview {
            return Ok(profile.map_or(Value::Null, |profile| {
                let search = policy::search_support(&profile);
                json!({"model":profile.model,"builtin":search.builtin,"reuseKey":search.reuse_key})
            }));
        }
        let saved = p.text("ask.searchApiKey", "").trim();
        if !saved.is_empty() {
            saved.to_owned()
        } else {
            profile
                .filter(|p| policy::search_support(p).reuse_key)
                .ok_or("Enter a DeepSeek search key")?
                .api_key
        }
    } else {
        key
    };
    let start = Instant::now();
    let r = reqwest::Client::builder()
        .timeout(Duration::from_secs(15))
        .redirect(reqwest::redirect::Policy::none())
        .build()
        .map_err(message)?
        .post("https://api.deepseek.com/v1/tools/search")
        .bearer_auth(key.trim())
        .json(&json!({"query":"Offhand","ori_question":"Offhand","count":1}))
        .send()
        .await
        .map_err(|_| "Search request failed")?;
    if !r.status().is_success()
        || !r
            .json::<Value>()
            .await
            .map_err(|_| "Invalid search response")?["results"]
            .is_array()
    {
        return Err("Search test failed. Check your key.".into());
    }
    Ok(json!(start.elapsed().as_millis() as u64))
}

async fn recognize_sample(
    p: &Preferences,
    profile: Profile,
    pcm: &[i16],
) -> Result<offhand_routes::Transcript, String> {
    // The sample picker selects audio, never an override of the recognition language.
    let client = policy::cloud_profile(p, profile, Vec::new())?;
    if policy::live_eligible(&client) && p.flag("streamingDisplayEnabled", false) {
        let (tx, rx) = tokio::sync::mpsc::unbounded_channel();
        let _ = tx.send(pcm.to_vec());
        drop(tx);
        if let Ok(result) = offhand_routes::live::transcribe(&client, rx, Arc::new(|_| {})).await {
            return Ok(result);
        }
    }
    files::transcribe(&client, pcm).await
}

#[tokio::test]
async fn profile_check_sends_the_configured_language_not_the_clip_language() {
    use tokio::io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader};
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let profile = Profile {
        provider: "openai_compat".into(),
        api_url: format!("http://{}/v1", listener.local_addr().unwrap()),
        model: "custom".into(),
        ..Default::default()
    };
    let mut p = Preferences::default();
    p.extra.insert("cloudAsr.language".into(), json!("ur"));
    let serve = async {
        let mut conn = BufReader::new(listener.accept().await.unwrap().0);
        let mut len = 0;
        loop {
            let mut line = String::new();
            assert!(conn.read_line(&mut line).await.unwrap() > 0);
            if line == "\r\n" {
                break;
            }
            if let Some(value) = line.to_lowercase().strip_prefix("content-length:") {
                len = value.trim().parse().unwrap();
            }
        }
        let mut bytes = vec![0; len];
        conn.read_exact(&mut bytes).await.unwrap();
        assert!(String::from_utf8_lossy(&bytes).contains("name=\"language\"\r\n\r\nur\r\n"));
        conn.get_mut().write_all(b"HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Type: application/json\r\nContent-Length: 13\r\n\r\n{\"text\":\"ok\"}").await.unwrap();
    };
    let (result, ()) = tokio::time::timeout(Duration::from_secs(3), async {
        tokio::join!(recognize_sample(&p, profile, &[20; 16000]), serve)
    })
    .await
    .unwrap();
    assert_eq!(result.unwrap().text, "ok");
}

#[tauri::command]
pub async fn test_service(
    window: WebviewWindow,
    state: tauri::State<'_, State>,
    kind: String,
    profile_id: Option<String>,
    language: Option<String>,
) -> Result<Value, String> {
    main_only(&window)?;
    let _access = state
        .maintenance
        .clone()
        .try_read_owned()
        .map_err(|_| "Please finish the current operation")?;
    let core = state.core.clone();
    let (p, lease) = if kind == "local" {
        state.recognition_settings()?
    } else {
        (core.store.prefs()?, None)
    };
    let lang = language.as_deref().unwrap_or("en");
    let start = Instant::now();
    let result = |text: String, model: String, route: String| json!({"elapsedMs":start.elapsed().as_millis(),"text":text,"model":model,"route":route});
    let id = profile_id.as_deref().unwrap_or_default();
    if kind == "ai" {
        let ai = policy::configured(policy::service(&p, "cloudAi.profiles", id)?)
            .ok_or("Complete the AI service settings first. / 请先补全 AI 服务设置。")?;
        let text = writing::generate(&ai, "Reply only with OK.", "Connection test", None).await?;
        return Ok(result(text, ai.model, ai.provider));
    }
    let pcm = read_pcm(if lang == "zh" {
        include_bytes!("../../fixtures/zh.wav")
    } else {
        include_bytes!("../../fixtures/en.wav")
    })?;
    match kind.as_str() {
        "local" => {
            let lease = lease.ok_or("Select local recognition before testing a model")?;
            let name = p.model.clone();
            let text = tauri::async_runtime::spawn_blocking(move || {
                let config = core.models.config(&p)?;
                let analysis = offhand_speech::analyze(&pcm).ok();
                lease.decode(&config, &pcm, analysis.as_ref(), || false)
            })
            .await
            .map_err(message)??;
            if text.trim().is_empty() {
                return Err("No speech recognized".into());
            }
            Ok(result(text, name, "local".into()))
        }
        "asr" => {
            let profile = policy::speech_profile(policy::service(&p, "cloudAsr.profiles", id)?)
                .map_err(|_| {
                    "Complete the speech service settings first. / 请先补全语音识别服务设置。"
                })?;
            let r = recognize_sample(&p, profile, &pcm).await?;
            Ok(result(r.text, r.model, r.route))
        }
        _ => Err("Unknown service type".into()),
    }
}
