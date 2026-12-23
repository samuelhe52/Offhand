use super::{doubao, reply, send, Protocol};
use crate::{catalog, Cloud};
use serde_json::{json, Value};
use std::collections::HashSet;
use tokio::net::TcpStream;
use tokio_tungstenite::{
    connect_async_with_config,
    tungstenite::{
        client::IntoClientRequest,
        http::{HeaderValue, Request},
        protocol::WebSocketConfig,
        Error, Message,
    },
    MaybeTlsStream, WebSocketStream,
};
use url::Url;

pub(super) type Socket = WebSocketStream<MaybeTlsStream<TcpStream>>;

pub(super) async fn open(cloud: &Cloud, protocol: Protocol, live: bool) -> Result<Socket, String> {
    if cloud.profile.api_key.trim().is_empty() {
        return Err("Missing speech service API key".into());
    }
    if protocol == Protocol::Doubao {
        return doubao::open(cloud, live).await;
    }
    let mut socket = connect(request(cloud, protocol)?)
        .await
        .map_err(handshake_error)?;
    if protocol == Protocol::Omni {
        wait_ready(&mut socket, protocol, "session.created").await?;
    }
    if let Some(config) = configuration(cloud, protocol) {
        send(&mut socket, Message::text(config.to_string())).await?;
    }
    let expected = match protocol {
        Protocol::Duplex(_) => "task-started",
        Protocol::Gemini => "setupComplete",
        Protocol::Xai => "transcript.created",
        _ => "session.updated",
    };
    wait_ready(&mut socket, protocol, expected).await?;
    Ok(socket)
}

async fn wait_ready(socket: &mut Socket, protocol: Protocol, expected: &str) -> Result<(), String> {
    loop {
        let event = reply::next(socket, protocol).await?;
        let kind = event.kind();
        if kind == expected
            || (protocol == Protocol::OpenAi && kind == "transcription_session.updated")
        {
            return Ok(());
        }
        if matches!(
            kind,
            "session.finished" | "task-finished" | "transcript.done" | "response.done"
        ) {
            return Err("Speech session ended before accepting its configuration".into());
        }
    }
}

// A websocket upgrade is a single request. In particular, never follow a
// redirect with credentials or include a URL, body, or close reason in errors.
pub(super) async fn connect(request: Request<()>) -> Result<Socket, Error> {
    let config = WebSocketConfig {
        max_message_size: Some(8 * 1024 * 1024),
        max_frame_size: Some(8 * 1024 * 1024),
        ..Default::default()
    };
    connect_async_with_config(request, Some(config), true)
        .await
        .map(|(socket, _)| socket)
}

pub(super) fn handshake_error(error: Error) -> String {
    match error {
        Error::Http(response) => match response.status().as_u16() {
            401 | 403 => "Speech service rejected the credentials or model access".into(),
            429 => "Speech service quota or connection limit reached".into(),
            status => format!("Speech service refused the WebSocket upgrade (HTTP {status})"),
        },
        Error::Tls(_) => "Could not establish a secure speech connection".into(),
        _ => "Could not connect to the speech service".into(),
    }
}

pub(super) fn upgrade(url: &str) -> Result<Request<()>, String> {
    let mut request = url
        .into_client_request()
        .map_err(|_| "Invalid speech service address")?;
    request.headers_mut().insert(
        "user-agent",
        HeaderValue::from_static(concat!("Offhand/", env!("CARGO_PKG_VERSION"))),
    );
    Ok(request)
}

pub(super) fn credential(value: &str) -> Result<HeaderValue, String> {
    let mut header =
        HeaderValue::from_str(value).map_err(|_| "Invalid characters in speech credentials")?;
    header.set_sensitive(true);
    Ok(header)
}

fn language(cloud: &Cloud) -> Option<&str> {
    let language = cloud.language.trim();
    (cloud.model.language && !language.is_empty() && language != "auto").then_some(language)
}

fn dashscope(workspace: &str, path: &str) -> Result<Url, String> {
    let host = if workspace.is_empty() {
        "dashscope.aliyuncs.com".to_owned()
    } else {
        // An ID can occupy one DNS label, never supply an authority or path.
        if workspace.len() > 63
            || workspace.starts_with('-')
            || workspace.ends_with('-')
            || !workspace
                .bytes()
                .all(|c| c.is_ascii_alphanumeric() || c == b'-')
        {
            return Err("Invalid DashScope workspace ID".into());
        }
        format!("{workspace}.cn-beijing.maas.aliyuncs.com")
    };
    Url::parse(&format!("wss://{host}/api-ws/v1/{path}"))
        .map_err(|_| "Invalid DashScope workspace ID".into())
}

pub(super) fn request(cloud: &Cloud, protocol: Protocol) -> Result<Request<()>, String> {
    let key = cloud.profile.api_key.trim();
    let workspace = cloud.profile.workspace_id.trim();
    let model = cloud.model.api_model;
    let url = match protocol {
        Protocol::OpenAi => {
            Url::parse("wss://api.openai.com/v1/realtime?intent=transcription").unwrap()
        }
        Protocol::Gemini => {
            let mut url = Url::parse("wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent").unwrap();
            url.query_pairs_mut().append_pair("key", key);
            url
        }
        Protocol::Xai => {
            let mut url = Url::parse("wss://api.x.ai/v1/stt").unwrap();
            let mut query = url.query_pairs_mut();
            query
                .append_pair("model", model)
                .append_pair("sample_rate", "16000")
                .append_pair("encoding", "pcm")
                .append_pair("interim_results", "true");
            if let Some(lang) = language(cloud) {
                query.append_pair("language", lang);
            }
            for term in catalog::keywords(&cloud.words)
                .filter(|w| w.chars().count() <= 50)
                .take(100)
            {
                query.append_pair("keyterm", term);
            }
            drop(query);
            url
        }
        Protocol::Duplex(_) => dashscope(workspace, "inference")?,
        Protocol::Qwen { .. } | Protocol::Omni => {
            let mut url = dashscope(
                if protocol == Protocol::Omni {
                    ""
                } else {
                    workspace
                },
                "realtime",
            )?;
            url.query_pairs_mut().append_pair("model", model);
            url
        }
        Protocol::Doubao => unreachable!(),
    };
    let mut request = upgrade(url.as_str())?;
    let headers = request.headers_mut();
    if protocol != Protocol::Gemini {
        headers.insert("authorization", credential(&format!("Bearer {key}"))?);
    }
    if protocol == Protocol::OpenAi {
        headers.insert("openai-beta", HeaderValue::from_static("realtime=v1"));
    }
    if matches!(protocol, Protocol::Duplex(_)) && !workspace.is_empty() {
        headers.insert("x-dashscope-workspace", credential(workspace)?);
    }
    Ok(request)
}

fn vocabulary(cloud: &Cloud) -> impl Iterator<Item = &str> {
    let mut seen = HashSet::new();
    cloud
        .words
        .iter()
        .map(|w| w.trim())
        .filter(move |word| !word.is_empty() && seen.insert(word.to_lowercase()))
}

pub(super) fn configuration(cloud: &Cloud, protocol: Protocol) -> Option<Value> {
    let model = cloud.model.api_model;
    Some(match protocol {
        Protocol::OpenAi => {
            let mut transcription = json!({"model": model, "delay":"low"});
            if let Some(lang) = language(cloud) {
                transcription["language"] = json!(lang);
            }
            let words: Vec<_> = vocabulary(cloud)
                .filter(|w| !w.contains(['<', '>', '\n', '\r']))
                .take(100)
                .collect();
            if !words.is_empty() {
                transcription["keywords"] = json!(words);
            }
            json!({"type":"session.update", "session": {"type":"transcription", "audio":{"input":{
                "format":{"type":"audio/pcm", "rate":24000}, "transcription":transcription, "turn_detection":null
            }}}})
        }
        // One client-delimited activity per recording. Automatic VAD can
        // otherwise complete a pause while later speech is still in flight.
        Protocol::Gemini => json!({"setup":{
            "model": format!("models/{}", model.trim_start_matches("models/")),
            "generationConfig":{"responseModalities":["TEXT"]}, "inputAudioTranscription":{},
            "realtimeInputConfig":{"automaticActivityDetection":{"disabled":true}}
        }}),
        Protocol::Duplex(task) => {
            let mut parameters = json!({"format":"pcm", "sample_rate":16000});
            let words: serde_json::Map<_, _> = vocabulary(cloud)
                .take(100)
                .map(|w| (w.to_owned(), json!(4)))
                .collect();
            if !words.is_empty() {
                parameters["vocabulary"] = Value::Object(words);
            }
            json!({"header":{"action":"run-task", "task_id":task.to_string(), "streaming":"duplex"},
                "payload":{"task_group":"audio", "task":"asr", "function":"recognition",
                    "model":model, "parameters":parameters, "input":{}}})
        }
        Protocol::Qwen { vad } => {
            let mut transcription = json!({"language":"zh"});
            let words: Vec<_> = catalog::keywords(&cloud.words).collect();
            if !words.is_empty() {
                transcription["corpus"] = json!({"text": words.join(" ")});
            }
            let detection = if vad {
                json!({"type":"server_vad", "threshold":0.0, "silence_duration_ms":400})
            } else {
                Value::Null
            };
            json!({"type":"session.update", "event_id":"init_session", "session":{
                "modalities":["text"], "input_audio_format":"pcm", "sample_rate":16000,
                "input_audio_transcription":transcription, "turn_detection":detection
            }})
        }
        // 3.8 validates voice on response.create even for text-only output.
        Protocol::Omni => json!({"type":"session.update", "session":{
            "modalities":["text"], "instructions":catalog::omni_instruction(cloud),
            "input_audio_format":"pcm", "turn_detection":null, "audio":{"output":{"voice":"Tina"}}
        }}),
        Protocol::Xai | Protocol::Doubao => return None,
    })
}
