use super::{doubao, Protocol, UPLOAD_LIMIT};
use futures_util::{Stream, StreamExt};
use serde_json::Value;
use tokio_tungstenite::tungstenite::{Error, Message};

const INVALID: &str = "Invalid recognition response from the speech service";
const DROPPED: &str = "Speech connection closed before the final result";

pub(super) struct Event {
    pub data: Value,
    pub last: bool, // Doubao's terminal flag is in the binary envelope.
}

impl Event {
    pub fn kind(&self) -> &str {
        if self
            .data
            .get("setupComplete")
            .or_else(|| self.data.get("setup_complete"))
            .is_some()
        {
            return "setupComplete";
        }
        self.data
            .get("type")
            .or_else(|| self.data.pointer("/header/event"))
            .and_then(Value::as_str)
            .unwrap_or_default()
    }

    fn check(&self, protocol: Protocol) -> Result<(), String> {
        if let Protocol::Duplex(task) = protocol {
            if let Some(id) = self.data.pointer("/header/task_id").and_then(Value::as_str) {
                if id.parse() != Ok(task) {
                    return Err("DashScope replied for a different task".into());
                }
            }
        }
        let failed = matches!(
            self.kind(),
            "task-failed" | "error" | "conversation.item.input_audio_transcription.failed"
        ) || !self.data["error"].is_null()
            || (self.data.get("code").is_some()
                && self.data.get("message").is_some()
                && protocol != Protocol::Doubao);
        if !failed {
            return Ok(());
        }
        // Neither error messages nor arbitrary codes are safe to echo. They
        // may include audio, keys, URL parameters or the entire input prompt.
        let error = self.data.get("error").unwrap_or(&self.data);
        let code = error
            .get("code")
            .or_else(|| self.data.pointer("/header/error_code"));
        let reason = match code.and_then(Value::as_str) {
            Some(
                "invalid_api_key" | "InvalidApiKey" | "InvalidApiKeyError" | "UNAUTHENTICATED",
            ) => "Speech service rejected the API key",
            Some(
                "insufficient_quota" | "rate_limit_exceeded" | "RESOURCE_EXHAUSTED" | "Throttling",
            ) => "Speech service quota or rate limit reached",
            Some("model_not_found" | "ModelNotFound" | "AccessDenied") => {
                "Speech model is unavailable for this account"
            }
            _ if error["message"].as_str().is_some_and(upload_limit) => UPLOAD_LIMIT,
            _ => "Speech service rejected the recognition request",
        };
        Err(reason.into())
    }
}

fn upload_limit(message: &str) -> bool {
    message.contains("Input traffic exceeds") || message.contains("input traffic exceeds")
}

pub(super) async fn next(
    stream: &mut (impl Stream<Item = Result<Message, Error>> + Unpin),
    protocol: Protocol,
) -> Result<Event, String> {
    loop {
        let frame = stream.next().await.ok_or(DROPPED)?.map_err(|_| DROPPED)?;
        let (data, last) = match frame {
            Message::Close(reason) => {
                if reason.as_ref().is_some_and(|f| upload_limit(&f.reason)) {
                    return Err(UPLOAD_LIMIT.into());
                }
                return Err(DROPPED.into());
            }
            Message::Ping(_) | Message::Pong(_) | Message::Frame(_) => continue,
            Message::Binary(bytes) if protocol == Protocol::Doubao => doubao::decode(&bytes)?,
            Message::Text(_) if protocol == Protocol::Doubao => return Err(INVALID.into()),
            // Gemini may use binary frames containing UTF-8 JSON.
            Message::Binary(bytes) => (serde_json::from_slice(&bytes).map_err(|_| INVALID)?, false),
            Message::Text(text) => (serde_json::from_str(&text).map_err(|_| INVALID)?, false),
        };
        let event = Event { data, last };
        event.check(protocol)?;
        return Ok(event);
    }
}

#[derive(Debug, PartialEq, Eq)]
pub(super) enum Change {
    Ignore,
    Caption,
    Done,
}

/// `text[..confirmed]` is final for previous sentences. Full interim results
/// replace just the open suffix, while delta events extend it. Only xAI has
/// an additional boundary for locked fragments within the open sentence.
#[derive(Default)]
pub(super) struct State {
    pub text: String,
    confirmed: usize,
    locked: usize,
    gemini_final: bool,
    omni_input: String,
}

impl State {
    pub fn finish(mut self) -> String {
        self.text.truncate(self.text.trim_end().len());
        let leading = self.text.len() - self.text.trim_start().len();
        if leading > 0 {
            self.text.drain(..leading);
        }
        self.text
    }

    fn replace(&mut self, value: &str, complete: bool) {
        self.text.truncate(self.confirmed);
        self.text.push_str(value);
        if complete {
            self.confirmed = self.text.len();
        }
    }

    pub fn apply(
        &mut self,
        protocol: Protocol,
        event: Event,
        finishing: bool,
    ) -> Result<Change, String> {
        let data = &event.data;
        let kind = event.kind();
        match protocol {
            Protocol::Doubao => {
                let text = data
                    .pointer("/result/text")
                    .and_then(Value::as_str)
                    .unwrap_or_default();
                let changed = !text.is_empty() && self.text != text;
                if changed {
                    self.replace(text, false);
                }
                if event.last {
                    return Ok(Change::Done);
                }
                if !changed {
                    return Ok(Change::Ignore);
                }
            }
            Protocol::Duplex(_) => match kind {
                "task-finished" => return Ok(Change::Done),
                "result-generated" => {
                    let sentence = &data["payload"]["output"]["sentence"];
                    let text = sentence["text"].as_str().unwrap_or_default();
                    if text.is_empty() {
                        return Ok(Change::Ignore);
                    }
                    self.replace(text, sentence["sentence_end"] == true);
                }
                _ => return Ok(Change::Ignore),
            },
            Protocol::OpenAi | Protocol::Qwen { .. } => {
                let vad = protocol == Protocol::Qwen { vad: true };
                match kind {
                    "session.finished" if vad => return Ok(Change::Done),
                    "conversation.item.input_audio_transcription.text" => {
                        let text = data["text"].as_str().unwrap_or_default();
                        let stash = data["stash"].as_str().unwrap_or_default();
                        if text.is_empty() && stash.is_empty() {
                            return Ok(Change::Ignore);
                        }
                        self.replace(text, false);
                        self.text.push_str(stash);
                    }
                    "conversation.item.input_audio_transcription.delta" => {
                        let delta = data["delta"].as_str().ok_or(INVALID)?;
                        if delta.is_empty() {
                            return Ok(Change::Ignore);
                        }
                        self.text.push_str(delta);
                    }
                    "conversation.item.input_audio_transcription.completed" => {
                        let text = data["transcript"].as_str().ok_or(INVALID)?;
                        self.text.truncate(self.confirmed);
                        if vad && !self.text.is_empty() && !text.is_empty() {
                            self.text.push('，');
                        }
                        self.text.push_str(text);
                        self.confirmed = self.text.len();
                        // A VAD utterance is not the end of the recording.
                        if !vad && finishing {
                            return Ok(Change::Done);
                        }
                    }
                    _ => return Ok(Change::Ignore),
                }
            }
            Protocol::Gemini => return self.gemini(data, finishing),
            Protocol::Xai => return self.xai(kind, data),
            Protocol::Omni => return self.omni(kind, data),
        }
        Ok(Change::Caption)
    }

    fn gemini(&mut self, data: &Value, finishing: bool) -> Result<Change, String> {
        let Some(content) = data
            .get("serverContent")
            .or_else(|| data.get("server_content"))
        else {
            return Ok(Change::Ignore);
        };
        let text = |name, alias| {
            content
                .get(name)
                .or_else(|| content.get(alias))
                .and_then(|value| value.get("text"))
                .and_then(Value::as_str)
        };
        let final_text = text("inputTranscription", "input_transcription");
        let complete = [
            "generationComplete",
            "generation_complete",
            "turnComplete",
            "turn_complete",
        ]
        .iter()
        .any(|key| {
            content
                .get(*key)
                .is_some_and(|flag| flag == true || flag.is_object())
        });

        // If the service still splits speech before activityEnd, a delayed
        // boundary cannot identify which segment it belongs to. Fail closed
        // so the caller can transcribe the whole clip instead.
        if !finishing && (final_text.is_some() || complete) {
            return Err("Gemini ended a speech segment before the recording ended".into());
        }
        let mut action = Change::Ignore;
        if let Some(value) = final_text {
            self.replace(value, true);
            self.gemini_final = true;
            action = Change::Caption;
        } else if let Some(value) = text("interimInputTranscription", "interim_input_transcription")
        {
            self.replace(value, false);
            self.gemini_final = false;
            action = Change::Caption;
        }
        if complete {
            if !self.gemini_final {
                return Err("Gemini ended the turn without a confirmed transcript".into());
            }
            return Ok(Change::Done);
        }
        Ok(action)
    }

    fn xai(&mut self, kind: &str, data: &Value) -> Result<Change, String> {
        let text = data["text"].as_str().unwrap_or_default().trim();
        if kind == "transcript.done" {
            if !text.is_empty() {
                self.text.clear();
                self.text.push_str(text);
            }
            return Ok(Change::Done);
        }
        if kind != "transcript.partial" || text.is_empty() {
            return Ok(Change::Ignore);
        }
        let sentence = data["speech_final"] == true;
        self.text.truncate(if sentence {
            self.confirmed
        } else {
            self.locked
        });
        if self.text.ends_with(|c: char| c.is_ascii())
            && text.starts_with(|c: char| c.is_ascii_alphanumeric())
        {
            self.text.push(' ');
        }
        self.text.push_str(text);
        if sentence || data["is_final"] == true {
            self.locked = self.text.len();
        }
        if sentence {
            self.confirmed = self.locked;
        }
        Ok(Change::Caption)
    }

    fn omni(&mut self, kind: &str, data: &Value) -> Result<Change, String> {
        match kind {
            "conversation.item.input_audio_transcription.completed" => {
                if let Some(transcript) = data["transcript"].as_str() {
                    self.omni_input.push_str(transcript);
                }
            }
            "response.text.delta"
            | "response.output_text.delta"
            | "response.audio_transcript.delta" => {
                self.text.push_str(data["delta"].as_str().ok_or(INVALID)?);
            }
            "response.text.done"
            | "response.output_text.done"
            | "response.audio_transcript.done" => {
                if let Some(value) = output_text(data) {
                    self.replace(value, false);
                }
            }
            "response.done" => {
                let response = &data["response"];
                if response["status"]
                    .as_str()
                    .is_some_and(|s| s != "completed")
                    || !response["error"].is_null()
                {
                    return Err("Omni did not complete its response".into());
                }
                if let Some(outputs) = response["output"].as_array() {
                    let mut parts = outputs
                        .iter()
                        .filter_map(|item| item["content"].as_array())
                        .flatten()
                        .filter_map(output_text)
                        .peekable();
                    if parts.peek().is_some() {
                        self.text.clear();
                        self.text.extend(parts);
                    }
                }
                if self.text.trim().is_empty() {
                    self.text = std::mem::take(&mut self.omni_input);
                }
                return Ok(Change::Done);
            }
            _ => {}
        }
        Ok(Change::Ignore)
    }
}

fn output_text(data: &Value) -> Option<&str> {
    ["text", "transcript"]
        .into_iter()
        .filter_map(|key| data[key].as_str())
        .find(|value| !value.is_empty())
}
