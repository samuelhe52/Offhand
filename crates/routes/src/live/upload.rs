use super::{doubao, send, Input, Protocol};
use base64::{engine::general_purpose::STANDARD, Engine};
use futures_util::Sink;
use serde_json::json;
use std::{mem, time::Duration};
use tokio::time::{sleep_until, Instant};
use tokio_tungstenite::tungstenite::{Error, Message};

const SAMPLES: usize = 1600; // 100 ms at 16 kHz

/// The output clock steps by 2/3 of an input sample. Keep the preceding
/// sample and phase across microphone blocks, without buffering the clip.
#[derive(Default)]
struct Upsampler {
    previous: Option<i32>,
    odd: bool,
}

impl Upsampler {
    fn append(&mut self, pcm: &[i16], out: &mut Vec<u8>) {
        out.reserve(pcm.len() * 3 + 2);
        for &current in pcm {
            if let Some(prev) = self.previous {
                let fraction = if self.odd { 2 } else { 1 };
                let value = prev + (i32::from(current) - prev) * fraction / 3;
                out.extend_from_slice(&(value as i16).to_le_bytes());
            }
            if !self.odd {
                out.extend_from_slice(&current.to_le_bytes());
            }
            self.previous = Some(current.into());
            self.odd = !self.odd;
        }
    }
}

#[derive(Default)]
pub(super) struct Encoder {
    bytes: Vec<u8>,
    upsampler: Upsampler,
}

impl Encoder {
    pub(super) fn audio(&mut self, protocol: Protocol, pcm: &[i16]) -> Result<Message, String> {
        self.bytes.clear();
        if protocol == Protocol::OpenAi {
            self.upsampler.append(pcm, &mut self.bytes);
        } else {
            self.bytes.reserve(pcm.len() * 2);
            for sample in pcm {
                self.bytes.extend_from_slice(&sample.to_le_bytes());
            }
        }
        // Base64 contains no JSON metacharacters. Encode directly into the
        // outgoing text frame instead of building a second copy in a Value.
        let (head, tail) = match protocol {
            Protocol::Doubao => return doubao::audio(&self.bytes, false),
            Protocol::Xai | Protocol::Duplex(_) => {
                return Ok(Message::binary(mem::take(&mut self.bytes)))
            }
            Protocol::Gemini => (
                r#"{"realtimeInput":{"audio":{"mimeType":"audio/pcm;rate=16000","data":""#,
                r#""}}}"#,
            ),
            _ => (r#"{"type":"input_audio_buffer.append","audio":""#, r#""}"#),
        };
        let mut body =
            String::with_capacity(head.len() + self.bytes.len().div_ceil(3) * 4 + tail.len());
        body.push_str(head);
        STANDARD.encode_string(&self.bytes, &mut body);
        body.push_str(tail);
        Ok(Message::text(body))
    }
}

// DashScope's realtime gateway limits wire bytes (including JSON/base64),
// not audio duration. Permit a short burst, then cap at 2 MB/s. Charge
// against an absolute clock so scheduler granularity does not add per frame.
struct Pacing {
    start: Instant,
    sent: u64,
    burst: u64,
}

impl Pacing {
    async fn charge(&mut self, bytes: usize) {
        self.sent += bytes as u64;
        if self.sent > self.burst {
            let due = self.start + Duration::from_nanos((self.sent - self.burst) * 500);
            if due > Instant::now() {
                sleep_until(due).await;
            }
        }
    }
}

pub(super) async fn run(
    mut sink: impl Sink<Message, Error = Error> + Unpin,
    protocol: Protocol,
    mut input: Input<'_>,
    burst: bool,
) -> Result<(), String> {
    let mut encoder = Encoder::default();
    let mut pacing = Pacing {
        start: Instant::now(),
        sent: 0,
        burst: if burst { 2_400_000 } else { 0 },
    };
    let mut packets = 0usize;
    if protocol == Protocol::Gemini {
        send(
            &mut sink,
            Message::text(r#"{"realtimeInput":{"activityStart":{}}}"#),
        )
        .await?;
    }
    // Reassemble short microphone callbacks, but send complete blocks (in
    // particular buffered recordings) directly from their caller's slices.
    let mut remainder = Vec::new();
    loop {
        let owned;
        let mut data = match &mut input {
            Input::Live(rx) => match rx.recv().await {
                Some(samples) => {
                    owned = samples;
                    owned.as_slice()
                }
                None => break,
            },
            Input::Buffered(pcm) if !pcm.is_empty() => mem::take(pcm),
            Input::Buffered(_) => break,
        };
        while !data.is_empty() {
            let chunk = if remainder.is_empty() && data.len() >= SAMPLES {
                let (first, rest) = data.split_at(SAMPLES);
                data = rest;
                first
            } else {
                let (first, rest) = data.split_at((SAMPLES - remainder.len()).min(data.len()));
                data = rest;
                remainder.extend_from_slice(first);
                if remainder.len() < SAMPLES {
                    break;
                }
                &remainder
            };
            let frame = encoder.audio(protocol, chunk)?;
            remainder.clear();
            if matches!(protocol, Protocol::Qwen { .. } | Protocol::Omni) {
                pacing.charge(frame.len()).await;
            }
            send(&mut sink, frame).await?;
            packets += 1;
            // A buffered upload can make many immediately-ready writes.
            // Give the read half a turn even on fast links.
            if packets.is_multiple_of(8) {
                tokio::task::yield_now().await;
            }
        }
    }
    if !remainder.is_empty() {
        send(&mut sink, encoder.audio(protocol, &remainder)?).await?;
    } else if packets == 0 {
        return Err("No audio to transcribe".into());
    }
    let end = match protocol {
        Protocol::Doubao => return send(&mut sink, doubao::audio(&[], true)?).await,
        Protocol::Duplex(task) => {
            json!({"header":{"action":"finish-task", "task_id":task.to_string(),
            "streaming":"duplex"}, "payload":{"input":{}}})
        }
        Protocol::Qwen { vad: true } => json!({"event_id":"finish", "type":"session.finish"}),
        Protocol::Gemini => json!({"realtimeInput":{"activityEnd":{}}}),
        Protocol::Xai => json!({"type":"audio.done"}),
        Protocol::Omni | Protocol::OpenAi | Protocol::Qwen { vad: false } => {
            json!({"type":"input_audio_buffer.commit"})
        }
    };
    send(&mut sink, Message::text(end.to_string())).await?;
    if protocol == Protocol::Omni {
        send(&mut sink, Message::text(r#"{"type":"response.create"}"#)).await?;
    }
    Ok(())
}
