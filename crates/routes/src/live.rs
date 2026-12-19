//! One websocket per recognition turn. The receive loop stays active even for
//! buffered uploads: several services reply to every packet of input.
use crate::{Captions, Cloud, Samples, Transcript};
use futures_util::{Sink, SinkExt, StreamExt};
use std::time::Duration;
use tokio::{
    io::{AsyncRead, AsyncWrite},
    time::{timeout, timeout_at, Instant},
};
use tokio_tungstenite::{
    tungstenite::{self, Message},
    WebSocketStream,
};
use uuid::Uuid;

mod doubao;
mod reply;
mod setup;
mod upload;

#[derive(Clone, Copy, PartialEq, Eq)]
enum Protocol {
    Doubao,
    Duplex(Uuid),
    Qwen { vad: bool },
    Omni,
    OpenAi,
    Gemini,
    Xai,
}

enum Input<'a> {
    Live(Samples),
    Buffered(&'a [i16]),
}

const UPLOAD_LIMIT: &str = "The service rejected the audio upload rate";

pub async fn transcribe(
    cloud: &Cloud,
    rx: Samples,
    caption: Captions,
) -> Result<Transcript, String> {
    recognize(cloud, Input::Live(rx), Some(&caption), true).await
}

/// The file dispatcher uses the same wire protocols, but chooses high-accuracy
/// nostream for Doubao and explicit commit instead of server VAD for Qwen ASR.
pub(crate) async fn buffered(cloud: &Cloud, pcm: &[i16]) -> Result<Transcript, String> {
    if pcm.is_empty() {
        return Err("No audio to transcribe".into());
    }
    let result = recognize(cloud, Input::Buffered(pcm), None, true).await;
    // DashScope enforces an undocumented burst allowance. Only replay a
    // buffered turn when the server specifically rejected the upload rate.
    if matches!(cloud.model.route, "qwen_omni" | "qwen_realtime")
        && matches!(&result, Err(message) if message == UPLOAD_LIMIT)
    {
        return recognize(cloud, Input::Buffered(pcm), None, false).await;
    }
    result
}

async fn recognize(
    cloud: &Cloud,
    input: Input<'_>,
    caption: Option<&Captions>,
    burst: bool,
) -> Result<Transcript, String> {
    let live = matches!(input, Input::Live(_));
    let protocol = match cloud.model.route {
        "doubao_v2" => Protocol::Doubao,
        "qwen_audio_stream" => Protocol::Duplex(Uuid::new_v4()),
        "qwen_realtime" => Protocol::Qwen { vad: live },
        "qwen_omni" => Protocol::Omni,
        "openai_live_transcribe" => Protocol::OpenAi,
        "gemini_live_transcribe" => Protocol::Gemini,
        "xai_stt" => Protocol::Xai,
        _ => return Err("This speech model has no WebSocket transport".into()),
    };
    let socket = timeout(Duration::from_secs(20), setup::open(cloud, protocol, live))
        .await
        .map_err(|_| "Speech service timed out while opening a session")??;
    let text = exchange(socket, protocol, input, caption, burst).await?;
    let executed = if live {
        cloud.model
    } else {
        crate::catalog::file_model(cloud.model)
    };
    Ok(Transcript {
        text,
        model: executed.api_model.into(),
        route: executed.route.into(),
    })
}

async fn send(
    sink: &mut (impl Sink<Message, Error = tungstenite::Error> + Unpin),
    frame: Message,
) -> Result<(), String> {
    timeout(Duration::from_secs(12), sink.send(frame))
        .await
        .map_err(|_| "Speech service stalled while sending audio")?
        .map_err(|_| "Speech connection lost while sending data".into())
}

async fn exchange<T: AsyncRead + AsyncWrite + Unpin>(
    socket: WebSocketStream<T>,
    protocol: Protocol,
    input: Input<'_>,
    caption: Option<&Captions>,
    burst: bool,
) -> Result<String, String> {
    let extra = match &input {
        Input::Live(_) => 0,
        Input::Buffered(pcm) => (pcm.len() as u64 / 32_000).min(150),
    };
    let final_wait = Duration::from_secs(extra + if protocol == Protocol::Omni { 60 } else { 20 });
    let (sink, mut stream) = socket.split();
    let sender = upload::run(sink, protocol, input, burst);
    tokio::pin!(sender);
    let mut deadline = None;
    let mut state = reply::State::default();
    // Neither half outlives this future. A close or error interrupts even a
    // blocked send, a pacing delay, or an idle microphone immediately.
    loop {
        let event = match deadline {
            None => tokio::select! {
                event = reply::next(&mut stream, protocol) => event?,
                result = &mut sender => {
                    result?;
                    deadline = Some(Instant::now() + final_wait);
                    continue;
                }
            },
            Some(end) => timeout_at(end, reply::next(&mut stream, protocol))
                .await
                .map_err(|_| "Speech service did not finalize the transcript in time")??,
        };
        let finishing = deadline.is_some();
        match state.apply(protocol, event, finishing)? {
            reply::Change::Done if finishing => return Ok(state.finish()),
            reply::Change::Done => {
                return Err("Speech service ended before the upload was complete".into())
            }
            reply::Change::Caption => {
                if let Some(emit) = caption {
                    emit(state.text.clone());
                }
            }
            reply::Change::Ignore => {}
        }
    }
}

#[cfg(test)]
mod tests;
