use crate::{
    policy,
    preferences::Preferences,
    store::{message, read_pcm},
    tasks::spawn_blocking,
    App,
};
use offhand_routes::{files, writing, Model, Profile};
use serde_json::{json, Value};
use std::{
    sync::Arc,
    time::{Duration, Instant},
};

/// The Words page shows the same selection the local decoder receives.
pub fn active_model(app: &App) -> Result<Value, String> {
    let p = app.core.store.prefs()?;
    if p.work_mode != "cloud_api" {
        return Ok(policy::local_hints(&p).map_or(Value::Null, |hints| {
            json!({
                "hints": hints.words,
                "asciiOnly": hints.ascii_only,
                "limit": policy::LOCAL_HINT_LIMIT,
            })
        }));
    }
    Ok(json!(policy::cloud(&p, Vec::new()).ok().map(|c| Model {
        live: policy::live_eligible(&c),
        ..c.model
    })))
}
/// How the service for Ask anything can search the web, or null without one.
pub fn search_options(app: &App, profile_id: String) -> Result<Value, String> {
    let profile = policy::ask_profile(&app.core.store.prefs()?, &profile_id);
    Ok(profile.map_or(Value::Null, |profile| {
        let search = policy::search_support(&profile);
        json!({"model":profile.model,"builtin":search.builtin,"reuseKey":search.reuse_key})
    }))
}

/// Answers how many milliseconds a search took.
pub async fn test_search(app: &App, key: String, profile_id: String) -> Result<u64, String> {
    let key = if key.trim().is_empty() {
        let p = app.core.store.prefs()?;
        let profile = policy::ask_profile(&p, &profile_id);
        let saved = p.text("ask.searchApiKey").trim();
        if !saved.is_empty() {
            saved.to_owned()
        } else {
            profile
                .filter(|p| policy::search_support(p).reuse_key)
                .ok_or("search_key_missing")?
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
        .post(offhand_routes::writing::SEARCH_URL)
        .bearer_auth(key.trim())
        .json(&json!({"query":"Offhand","ori_question":"Offhand","count":1}))
        .send()
        .await
        .map_err(|_| "search_unreachable")?;
    if !r.status().is_success()
        || !r
            .json::<Value>()
            .await
            .map_err(|_| "Invalid search response")?["results"]
            .is_array()
    {
        return Err("search_key_refused".into());
    }
    Ok(start.elapsed().as_millis() as u64)
}

async fn recognize_sample(
    p: &Preferences,
    profile: Profile,
    pcm: &[i16],
) -> Result<offhand_routes::Transcript, String> {
    // The sample picker selects audio, never an override of the recognition language.
    let client = policy::cloud_profile(p, profile, Vec::new())?;
    if policy::live_eligible(&client) && p.flag("streamingDisplayEnabled") {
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

/// The clip that the speech test recognizes.
pub fn clip(language: &str) -> &'static [u8] {
    if language == "zh" {
        include_bytes!("../../../fixtures/zh.wav")
    } else {
        include_bytes!("../../../fixtures/en.wav")
    }
}

pub async fn test_service(
    app: &App,
    kind: String,
    profile_id: Option<String>,
    language: Option<String>,
) -> Result<Value, String> {
    let _access = app
        .maintenance
        .clone()
        .try_read_owned()
        .map_err(|_| "app_busy")?;
    let core = app.core.clone();
    let (p, lease) = if kind == "local" {
        app.recognition_settings()?
    } else {
        (core.store.prefs()?, None)
    };
    let lang = language.as_deref().unwrap_or("en");
    let start = Instant::now();
    let result = |text: String, model: String, route: String| json!({"elapsedMs":start.elapsed().as_millis(),"text":text,"model":model,"route":route});
    let id = profile_id.as_deref().unwrap_or_default();
    if kind == "ai" {
        let ai = policy::configured(policy::service(&p, "cloudAi.profiles", id)?)
            .ok_or("ai_service_incomplete")?;
        let text = writing::generate(&ai, "Reply only with OK.", "Connection test", None).await?;
        return Ok(result(text, ai.model, ai.provider));
    }
    let pcm = read_pcm(clip(lang))?;
    match kind.as_str() {
        "local" => {
            let lease = lease.ok_or("Select local recognition before testing a model")?;
            let name = p.model.clone();
            let text = spawn_blocking(move || {
                let config = core.models.config(&p)?;
                let analysis = offhand_speech::analyze(&pcm).ok();
                let hints = policy::local_hints(&p).map(|h| h.words).unwrap_or_default();
                lease.decode(&config, &pcm, analysis.as_ref(), hints, || false)
            })
            .await
            .map_err(message)??;
            if text.trim().is_empty() {
                return Err("no_speech".into());
            }
            Ok(result(text, name, "local".into()))
        }
        "asr" => {
            let profile = policy::speech_profile(policy::service(&p, "cloudAsr.profiles", id)?)
                .map_err(|_| "speech_service_incomplete")?;
            let r = recognize_sample(&p, profile, &pcm).await?;
            Ok(result(r.text, r.model, r.route))
        }
        _ => Err("Unknown service type".into()),
    }
}
