//! One desktop turn per connection. Dropping the future drops both halves of the
//! socket; cancellation must never flush a partial recording with `stop`.
use crate::{Captions, ManagedResult, Samples, ServerRequest, Stop};
use futures_util::{stream::SplitSink, stream::SplitStream, SinkExt, StreamExt};
use serde_json::{json, Value};
use tokio::{
    net::TcpStream,
    sync::oneshot,
    time::{sleep_until, timeout, Duration, Instant},
};
use tokio_tungstenite::{
    connect_async_with_config,
    tungstenite::{protocol::WebSocketConfig, Message},
    MaybeTlsStream, WebSocketStream,
};
use url::Url;

mod protocol;
use protocol::{admission, final_result, start, Ready};
#[cfg(test)]
mod tests;

type Socket = WebSocketStream<MaybeTlsStream<TcpStream>>;
type Reader = SplitStream<Socket>;
type Writer = SplitSink<Socket, Message>;
const ROUTE: &str = "/ws/transcribe";
const HANDSHAKE: Duration = Duration::from_secs(12);
const WRITE_TIMEOUT: Duration = Duration::from_secs(10);
const FINAL_TIMEOUT: Duration = Duration::from_secs(120);
const DISCONNECTED: &str = "Speech server disconnected before completing transcription";
const CANCELED: &str = "Transcription canceled";
const INVALID_ADDRESS: &str =
    "Enter an HTTP(S) or WS(S) speech server address without credentials, query, or fragment";

/// Both the HTTP root and the full transcription URL are valid settings. Never
/// join an absolute path onto a reverse proxy's root: that drops its prefix.
pub fn http_base(url: &str) -> Result<String, String> {
    let input = url.trim();
    let (_, rest) = input.split_once("://").ok_or(INVALID_ADDRESS)?;
    let authority = rest.split('/').next().unwrap_or_default();
    if authority.is_empty()
        || authority.contains('@')
        || input.contains('\\')
        || input.chars().any(|c| c.is_control() || c.is_whitespace())
    {
        return Err(INVALID_ADDRESS.into());
    }
    let mut parsed = Url::parse(input).map_err(|_| INVALID_ADDRESS)?;
    if !parsed.has_host()
        || parsed.port() == Some(0)
        || !parsed.username().is_empty()
        || parsed.password().is_some()
        || parsed.query().is_some()
        || parsed.fragment().is_some()
    {
        return Err(INVALID_ADDRESS.into());
    }
    let scheme = match parsed.scheme() {
        "https" | "wss" => "https",
        "http" | "ws" => "http",
        _ => return Err(INVALID_ADDRESS.into()),
    };
    parsed.set_scheme(scheme).map_err(|_| INVALID_ADDRESS)?;
    let root = parsed.as_str().trim_end_matches('/');
    Ok(root
        .strip_suffix(ROUTE)
        .unwrap_or(root)
        .trim_end_matches('/')
        .to_owned())
}

async fn connect(url: &str) -> Result<(Writer, Reader, Ready), String> {
    let base = http_base(url)?;
    let endpoint = format!("ws{}{ROUTE}", &base[4..]);
    timeout(HANDSHAKE, async {
        let config = WebSocketConfig {
            max_message_size: Some(1024 * 1024),
            max_frame_size: Some(1024 * 1024),
            ..Default::default()
        };
        let (socket, _) = connect_async_with_config(endpoint, Some(config), true)
            .await
            .map_err(|_| {
                "Could not connect to the speech server; check its address and TLS certificate"
            })?;
        let (writer, mut reader) = socket.split();
        let ready = Ready::parse(receive(&mut reader).await?)?;
        Ok((writer, reader, ready))
    })
    .await
    .map_err(|_| "Speech server did not become ready in time")?
}

pub async fn probe(url: &str) -> Result<Value, String> {
    let (_, _, ready) = connect(url).await?;
    Ok(ready.report)
}

async fn receive(reader: &mut Reader) -> Result<Value, String> {
    loop {
        match reader.next().await {
            Some(Ok(Message::Text(text))) => {
                let event: Value =
                    serde_json::from_str(&text).map_err(|_| "Invalid speech server response")?;
                match event["type"].as_str() {
                    Some("pong") => continue,
                    Some("error") => return Err(protocol::failure(&event).into()),
                    Some(_) => return Ok(event),
                    None => return Err("Missing speech server event type".into()),
                }
            }
            // Tungstenite queues the matching Pong and flushes it on the next read.
            Some(Ok(Message::Ping(_) | Message::Pong(_))) => continue,
            Some(Ok(Message::Close(Some(close)))) => {
                return Err(match u16::from(close.code) {
                    1013 => "Speech server is at capacity; try again later",
                    4029 => "Too many speech server connections; try again later",
                    4003 => "Speech server rejected this recording",
                    4000 => "Speech server closed an idle connection",
                    _ => DISCONNECTED,
                }
                .into())
            }
            Some(Ok(Message::Binary(_))) => {
                return Err("Unexpected binary speech server response".into())
            }
            _ => return Err(DISCONNECTED.into()),
        }
    }
}

async fn send(writer: &mut Writer, frame: Message) -> Result<(), String> {
    timeout(WRITE_TIMEOUT, writer.send(frame))
        .await
        .map_err(|_| "Speech server stopped receiving audio")?
        .map_err(|_| DISCONNECTED.to_owned())
}

const BATCH: usize = 3200; // 200 ms, including a shorter last packet before stop
const MAX_SAMPLES: usize = 10 * 1024 * 1024 / 2; // server's 10 MiB PCM limit

async fn upload(writer: &mut Writer, mut rx: Samples, live: bool) -> Result<usize, String> {
    let started = Instant::now();
    let mut total = 0;
    let mut packet = Vec::new();
    while let Some(samples) = rx.recv().await {
        if samples.len() > MAX_SAMPLES - total {
            return Err("Recording exceeds the speech server audio limit".into());
        }
        let mut remaining = &samples[..];
        while !remaining.is_empty() {
            if packet.is_empty() {
                packet.reserve(BATCH * 2);
            }
            let count = (BATCH - packet.len() / 2).min(remaining.len());
            packet.extend(remaining[..count].iter().flat_map(|s| s.to_le_bytes()));
            total += count;
            remaining = &remaining[count..];
            if packet.len() == BATCH * 2 {
                send_pcm(writer, std::mem::take(&mut packet), live, started, total).await?;
            }
        }
    }
    if !packet.is_empty() {
        send_pcm(writer, packet, live, started, total).await?;
    }
    Ok(total)
}

async fn send_pcm(
    writer: &mut Writer,
    packet: Vec<u8>,
    live: bool,
    started: Instant,
    samples: usize,
) -> Result<(), String> {
    if live {
        // Capture may have queued seconds of data during TLS/ready. Pace that
        // backlog from *start*, as measured by the server, not microphone open.
        let target = started + Duration::from_nanos(samples as u64 * 62_500);
        if target > Instant::now() {
            sleep_until(target).await;
        }
    }
    send(writer, Message::Binary(packet)).await
}

fn caption_event(event: &Value, caption: &Captions, last: &mut String) -> Result<(), String> {
    match event["type"].as_str() {
        Some("asr" | "partial") => {
            let text = event["text"]
                .as_str()
                .ok_or("Invalid speech server caption")?;
            if text != last.as_str() {
                last.clear();
                last.push_str(text);
                caption(text.to_owned());
            }
        }
        Some("done" | "final") => {
            return Err("Speech server ended transcription prematurely".into())
        }
        _ => (), // extension or repeated ready; never restart a turn
    }
    Ok(())
}

pub async fn transcribe(
    request: ServerRequest,
    rx: Samples,
    stop: oneshot::Receiver<Stop>,
    caption: Captions,
) -> Result<ManagedResult, String> {
    transcribe_live(request, rx, stop, caption, None).await
}

/// Acknowledge only streams that can accept a cleanup prompt at stop.
/// Older servers retain their one-way disable_ai veto.
pub async fn transcribe_live(
    mut request: ServerRequest,
    rx: Samples,
    mut stop: oneshot::Receiver<Stop>,
    caption: Captions,
    deferred: Option<oneshot::Sender<()>>,
) -> Result<ManagedResult, String> {
    let live = admission(&request)?;
    // Stop may already be known for History, or arrive during the handshake.
    // In either case withhold prompt and context if cleanup was vetoed.
    let (connected, early) = {
        let connecting = connect(&request.url);
        tokio::pin!(connecting);
        tokio::select! {
            biased;
            value = &mut stop => {
                let value = value.map_err(|_| CANCELED)?;
                (connecting.await?, Some(value))
            }
            value = &mut connecting => (value?, None),
        }
    };
    let (mut writer, mut reader, ready) = connected;
    let prompt = deferred
        .filter(|_| {
            live && ready.deferred_cleanup && request.disable_ai && request.context.is_none()
        })
        .map(|ack| {
            let _ = ack.send(());
            std::mem::take(&mut request.prompt)
        });
    let mut veto =
        (request.disable_ai && prompt.is_none()) || early.as_ref().is_some_and(|s| s.disable_ai);
    let (frame, policy) = start(request, &ready, veto, prompt.is_some())?;
    let mut last = String::new();
    let (stop, samples) = {
        let recording = async {
            tokio::try_join!(
                async {
                    match early {
                        Some(stop) => Ok(stop),
                        None => stop.await.map_err(|_| CANCELED.to_owned()),
                    }
                },
                async {
                    send(&mut writer, frame).await?;
                    upload(&mut writer, rx, live).await
                }
            )
        };
        tokio::pin!(recording);
        loop {
            tokio::select! {
                result = &mut recording => break result?,
                event = receive(&mut reader) => caption_event(&event?, &caption, &mut last)?,
            }
        }
    };
    veto |= stop.disable_ai;
    let mut message = json!({"cmd":"stop", "disable_ai": veto || !policy.enabled});
    if !veto && policy.enabled {
        if let Some(prompt) = prompt {
            message["system_prompt"] = prompt.into();
        }
    }
    if live && samples > 0 {
        let hold = stop
            .hold_ms
            .ok_or("Live transcription requires the recording hold time")?;
        message["usage_meta"] = json!({"ptt_hold_ms":hold});
    }
    send(&mut writer, Message::Text(message.to_string())).await?;
    timeout(FINAL_TIMEOUT, async {
        loop {
            let event = receive(&mut reader).await?;
            match event["type"].as_str() {
                Some("final") => return final_result(event, &ready, policy, veto),
                // The original server deliberately sends only done for <300 ms.
                Some("done") if samples < 4800 => {
                    return Ok(ManagedResult {
                        ai_available: ready.llm,
                        ai_status: "skipped".into(),
                        ..Default::default()
                    })
                }
                _ => caption_event(&event, &caption, &mut last)?,
            }
        }
    })
    .await
    .map_err(|_| "Timed out waiting for the speech server result")?
}
