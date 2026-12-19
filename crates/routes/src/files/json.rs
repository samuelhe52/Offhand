use super::{http, samples, Error, FileResult, Target};
use crate::catalog;
use base64::{engine::general_purpose::STANDARD, Engine};
use reqwest::{RequestBuilder, Url};
use serde_json::{json, Value};
use std::collections::HashSet;

fn data_url(wav: &[u8]) -> Value {
    let prefix = "data:audio/wav;base64,";
    let mut s = String::with_capacity(prefix.len() + wav.len().div_ceil(3) * 4);
    s.push_str(prefix);
    STANDARD.encode_string(wav, &mut s);
    Value::String(s)
}

fn standard_audio(wav: &[u8]) -> Value {
    let mut audio = json!({"format":"wav"});
    audio["data"] = Value::String(STANDARD.encode(wav));
    audio
}

fn gemini_url(base: &str, model: &str) -> FileResult<Url> {
    let mut url = http::base_url(if base.is_empty() {
        "https://generativelanguage.googleapis.com"
    } else {
        base
    })?;
    let path = url.path().trim_end_matches('/');
    let prefix = if let Some((root, _)) = path.rsplit_once("/models/") {
        format!("{root}/models")
    } else if path.ends_with("/models") {
        path.to_owned()
    } else if path.ends_with("/v1beta") || path.ends_with("/v1") {
        format!("{path}/models")
    } else {
        format!("{path}/v1beta/models")
    };
    url.set_path(&format!("{prefix}/{model}:generateContent"));
    Ok(url)
}

impl Target<'_> {
    pub(super) async fn json(&self, pcm: &[i16]) -> FileResult<String> {
        let wav = samples(pcm, true);
        let req = self.json_request(&wav)?;
        drop(wav);
        let data = http::send(req, false).await?;
        match self.route {
            "gemini_transcribe" => gemini_text(&data),
            "openrouter_transcribe" => data["text"]
                .as_str()
                .map(|s| s.trim().to_owned())
                .ok_or(Error::Unexpected),
            "qwen" => {
                let text = chat_text(&data["output"])?;
                Ok(if hotword_echo(&text, &self.cloud.words) {
                    String::new()
                } else {
                    text
                })
            }
            _ => chat_text(&data),
        }
    }

    fn json_request(&self, wav: &[u8]) -> FileResult<RequestBuilder> {
        let model = self.model;
        match self.route {
            "qwen" => {
                let terms = catalog::keywords(&self.cloud.words)
                    .collect::<Vec<_>>()
                    .join(", ");
                let mut body = json!({"model":model, "input":{"messages":[
                    {"role":"system","content":[{"text":terms}]},
                    {"role":"user","content":[{}]}
                ]}, "parameters":{"asr_options":{"enable_itn":true}}});
                body["input"]["messages"][1]["content"][0]["audio"] = data_url(wav);
                Ok(self.post("https://dashscope.aliyuncs.com/api/v1/services/aigc/multimodal-generation/generation")?.json(&body))
            }
            "qwen_chat_audio" => {
                let base = if self.base.is_empty() {
                    "https://dashscope.aliyuncs.com/compatible-mode/v1"
                } else {
                    self.base
                };
                let url = http::endpoint(&http::base_url(base)?, "chat/completions");
                Ok(self.post(url)?.json(&self.chat_body(wav, false)))
            }
            "mimo" => {
                let mut body = json!({"model":model,"messages":[
                    {"role":"user","content":[{"type":"input_audio"}]}
                ],"asr_options":{"language":"auto"}});
                body["messages"][0]["content"][0]["input_audio"]["data"] = data_url(wav);
                Ok(self
                    .post("https://api.xiaomimimo.com/v1/chat/completions")?
                    .json(&body))
            }
            "openrouter_transcribe" => {
                let base = if self.base.is_empty() {
                    "https://openrouter.ai/api/v1"
                } else {
                    self.base
                };
                let url = http::endpoint(&http::base_url(base)?, "audio/transcriptions");
                let mut body = json!({"model":model, "temperature":0,"response_format":"json"});
                body["input_audio"] = standard_audio(wav);
                if let Some(code) = self.language {
                    body["language"] = json!(code);
                }
                Ok(self
                    .post(url)?
                    .header("HTTP-Referer", "https://sayitapp.site")
                    .header("X-Title", "SayIt")
                    .json(&body))
            }
            "gemini_transcribe" => {
                let url = gemini_url(self.base, model)?;
                let mut prompt = String::from("Transcribe the audio verbatim with natural punctuation. Output only the transcript, without commentary, labels, timestamps or quotation marks. Output nothing if there is no intelligible speech.");
                if let Some(code) = self.language {
                    prompt.push_str(" The audio language code is ");
                    prompt.push_str(code);
                    prompt.push('.');
                }
                let mut seen = HashSet::new();
                for (index, term) in self
                    .cloud
                    .words
                    .iter()
                    .map(|word| word.trim())
                    .filter(|term| !term.is_empty() && seen.insert(term.to_lowercase()))
                    .take(100)
                    .enumerate()
                {
                    prompt.push_str(if index == 0 {
                        " Spell these terms as written if heard: "
                    } else {
                        ", "
                    });
                    prompt.push_str(term);
                }
                let mut body = json!({"contents":[{"role":"user","parts":[
                    {"text":prompt},{"inline_data":{"mime_type":"audio/wav"}}
                ]}],"generationConfig":{"temperature":0}});
                body["contents"][0]["parts"][1]["inline_data"]["data"] =
                    Value::String(STANDARD.encode(wav));
                Ok(self.post(url)?.json(&body))
            }
            _ => Err(Error::Invalid("Unsupported JSON recognition protocol")),
        }
    }

    pub(super) async fn chat(&self, base: &Url, wav: &[u8], standard: bool) -> FileResult<String> {
        let url = http::endpoint(base, "chat/completions");
        let req = self.post(url)?.json(&self.chat_body(wav, standard));
        chat_text(&http::send(req, false).await?)
    }

    fn chat_body(&self, wav: &[u8], standard: bool) -> Value {
        let mut instruction = if self.cloud.model.integrated {
            catalog::omni_instruction(self.cloud)
        } else {
            let mut prompt = if standard || self.model.to_ascii_lowercase().contains("omni") {
                catalog::TRANSCRIBE.to_owned()
            } else {
                String::new()
            };
            catalog::append_keywords(&mut prompt, &self.cloud.words);
            prompt
        };
        let mut body = json!({"model":self.model});
        if let Some(code) = self.language {
            if standard {
                instruction.push_str("\n\n音频的语言代码是 ");
                instruction.push_str(code);
                instruction.push_str("，按这个语言转写。");
            } else {
                body["asr_options"] = json!({"language":code});
            }
        }
        let mut messages = Vec::with_capacity(2);
        if !instruction.is_empty() {
            messages.push(json!({"role":"system","content":[{"type":"text","text":instruction}]}));
        }
        let mut user = json!({"role":"user","content":[{"type":"input_audio"}]});
        user["content"][0]["input_audio"] = if standard {
            standard_audio(wav)
        } else {
            data_url(wav)
        };
        messages.push(user);
        body["messages"] = Value::Array(messages);
        body
    }
}

fn chat_text(data: &Value) -> FileResult<String> {
    let choice = &data["choices"][0];
    if matches!(
        choice["finish_reason"].as_str(),
        Some("length" | "content_filter")
    ) || choice["message"]["refusal"].is_string()
    {
        return Err(Error::Invalid(
            "The service did not complete the transcription",
        ));
    }
    match &choice["message"]["content"] {
        Value::String(text) => Ok(text.trim().to_owned()),
        Value::Array(parts) => collect_parts(parts, |p| p["text"].as_str().or_else(|| p.as_str())),
        _ => Err(Error::Unexpected),
    }
}

fn gemini_text(data: &Value) -> FileResult<String> {
    let candidate = &data["candidates"][0];
    if data["promptFeedback"]["blockReason"].is_string()
        || candidate["finishReason"]
            .as_str()
            .is_some_and(|s| s != "STOP")
    {
        return Err(Error::Invalid(
            "Gemini blocked or stopped the transcription before completion",
        ));
    }
    let parts = candidate["content"]["parts"]
        .as_array()
        .ok_or(Error::Unexpected)?;
    collect_parts(parts, |part| {
        if part["thought"] == true {
            return None;
        }
        part["audioTranscription"]["text"]
            .as_str()
            .or_else(|| part["text"].as_str())
    })
}

fn collect_parts(parts: &[Value], field: impl Fn(&Value) -> Option<&str>) -> FileResult<String> {
    let mut texts = parts.iter().filter_map(field);
    let first = texts.next().ok_or(Error::Unexpected)?;
    let mut result = first.trim_start().to_owned();
    result.extend(texts);
    result.truncate(result.trim_end().len());
    Ok(result)
}

// A short or unclear utterance can make DashScope repeat its entire vocabulary.
// Never suppress one- or two-term utterances, nor a list with additional content.
fn hotword_echo(text: &str, words: &[String]) -> bool {
    if words.len() < 3 || text.is_empty() {
        return false;
    }
    let normalized = |s: &str| {
        s.chars()
            .filter(|c| !c.is_whitespace() && !"、,，;；。.·/|\\".contains(*c))
            .flat_map(char::to_lowercase)
            .collect::<String>()
    };
    let mut rest = normalized(text);
    let mut terms = catalog::keywords(words)
        .map(normalized)
        .filter(|w| !w.is_empty())
        .collect::<Vec<_>>();
    terms.sort_unstable_by_key(|term| std::cmp::Reverse(term.len()));
    let mut distinct = 0;
    for term in terms {
        if rest.contains(&term) {
            distinct += 1;
            rest = rest.replace(&term, "");
        }
    }
    if distinct < 3 {
        return false;
    }
    for conjunction in ["以及", "还有", "和", "与", "跟", "及", "and"] {
        if rest.is_empty() {
            break;
        }
        rest = rest.replace(conjunction, "");
    }
    rest.is_empty()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{Cloud, Profile};

    #[test]
    fn integrated_http_keeps_short_clip_instructions() {
        let profile = Profile {
            provider: "qwen".into(),
            model: "qwen3.8-omni-flash".into(),
            omni_prompt: " custom\nstyle  ".into(),
            ..Profile::default()
        };
        let model = catalog::resolve(&profile).unwrap();
        let cloud = Cloud {
            profile,
            model,
            words: vec![],
            language: "en".into(),
        };
        let target = Target {
            cloud: &cloud,
            route: model.route,
            model: model.api_model,
            base: "",
            language: None,
        };
        let body = target.chat_body(&samples(&[123], true), false);
        assert_eq!(
            body["messages"][0]["content"][0]["text"],
            " custom\nstyle  "
        );
        assert!(body.get("asr_options").is_none());
    }

    #[test]
    fn gemini_joins_transcript_parts_but_never_returns_a_blocked_partial() {
        let mut response = json!({"candidates":[{"finishReason":"STOP", "content":{"parts":[
            {"audioTranscription":{"text":"A"}}, {"thought":true,"text":"private"}, {"text":" B"}
        ]}}]});
        assert_eq!(gemini_text(&response).unwrap(), "A B");
        response["candidates"][0]["finishReason"] = json!("SAFETY");
        assert!(gemini_text(&response).is_err());
        assert!(gemini_text(&json!({})).is_err());
        assert_eq!(
            gemini_url("https://gateway.invalid/prefix/v1beta/models", "stt")
                .unwrap()
                .path(),
            "/prefix/v1beta/models/stt:generateContent"
        );
    }

    #[test]
    fn qwen_list_echo_is_not_a_sentence() {
        let words = ["SayIt".into(), "LLM".into(), "LiteLLM".into()];
        assert!(hotword_echo("LLM、LiteLLM 以及 SayIt。", &words));
        assert!(!hotword_echo("LLM 和 SayIt", &words));
        assert!(!hotword_echo("比较 LLM、LiteLLM 和 SayIt。", &words));
    }
}
