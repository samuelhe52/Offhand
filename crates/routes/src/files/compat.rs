use super::{http, samples, wav_part, Error, FileResult, Target};
use crate::catalog::Protocol;
use bytes::Bytes;
use reqwest::{multipart::Form, Url};

// Whisper conditions on a sample of prior text, not a command to add punctuation.
const PUNCTUATION: &str = "以下是中文转写，使用全角标点，例如逗号、句号和问号。The following is an English transcript with half-width punctuation, such as commas, periods, and question marks.";

impl Target<'_> {
    pub(super) async fn compat(&self, pcm: &[i16]) -> FileResult<(&'static str, String)> {
        let base = http::base_url(match (self.base, self.route) {
            ("", "groq_whisper") => "https://api.groq.com/openai/v1",
            ("", "openai_transcribe") => "https://api.openai.com/v1",
            (base, _) => base,
        })?;
        let wav = Bytes::from(samples(pcm, true));
        if self.route != "openai_compat" {
            return Ok((self.route, self.multipart(&base, &wav).await?));
        }
        let profile = &self.cloud.profile;
        if let Some(protocol) = Protocol::selected(profile) {
            return self.attempt(protocol, &base, &wav).await;
        }

        // Probe with the actual recording once. A transport failure, redirect, bad
        // credentials or a rate limit is not evidence of the wrong audio protocol.
        let mut failure = Error::Unexpected;
        for protocol in [Protocol::Transcriptions, Protocol::Chat, Protocol::Standard] {
            match self.attempt(protocol, &base, &wav).await {
                Ok(result) => {
                    protocol.remember(profile);
                    return Ok(result);
                }
                Err(e @ Error::Http(404 | 405))
                    if matches!(failure, Error::Unexpected | Error::Http(404 | 405)) =>
                {
                    failure = e
                }
                Err(Error::Http(404 | 405)) => (),
                Err(
                    e @ (Error::Http(400 | 415 | 422 | 501)
                    | Error::PromptDenied
                    | Error::Unexpected),
                ) => failure = e,
                Err(e) => return Err(e),
            }
        }
        Err(failure)
    }

    async fn attempt(
        &self,
        protocol: Protocol,
        base: &Url,
        wav: &Bytes,
    ) -> FileResult<(&'static str, String)> {
        match protocol {
            Protocol::Transcriptions => {
                Ok(("openai_compat_transcribe", self.multipart(base, wav).await?))
            }
            Protocol::Chat => Ok(("openai_chat_audio", self.chat(base, wav, false).await?)),
            Protocol::Standard => Ok((
                "openai_chat_audio_standard",
                self.chat(base, wav, true).await?,
            )),
        }
    }

    async fn multipart(&self, base: &Url, wav: &Bytes) -> FileResult<String> {
        let url = http::endpoint(base, "audio/transcriptions");
        let custom = self.route == "openai_compat";
        let mut prompt = true;
        loop {
            let mut form = Form::new()
                .part("file", wav_part(wav)?)
                .text("model", self.model.to_owned())
                .text("response_format", "json");
            if prompt {
                form = form.text("prompt", PUNCTUATION);
            }
            if let Some(lang) = self.language {
                form = form.text("language", lang.to_owned());
            }
            let req = self.post(url.clone())?.multipart(form);
            match http::text(req, custom).await {
                Err(Error::PromptDenied) if prompt => prompt = false,
                result => return result,
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use crate::{catalog, files, Cloud, Profile};
    use tokio::{
        io::{AsyncReadExt, AsyncWriteExt},
        net::TcpListener,
    };

    // A loopback gateway accepts only standard chat audio. Inspect what was
    // uploaded, including the second call after successful negotiation.
    #[tokio::test]
    async fn auto_remembers_standard_audio_without_crossing_protocols() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let profile = Profile {
            provider: "openai_compat".into(),
            model: "custom-stt".into(),
            api_url: format!("http://{}/v1", listener.local_addr().unwrap()),
            ..Profile::default()
        };
        let cloud = Cloud {
            model: catalog::resolve(&profile).unwrap(),
            profile,
            language: "ur".into(),
            words: vec!["SayIt".into()],
        };
        let gateway = async {
            for attempt in 0..4 {
                let (mut stream, _) = listener.accept().await.unwrap();
                let mut request = Vec::new();
                let mut byte = [0];
                while !request.ends_with(b"\r\n\r\n") {
                    stream.read_exact(&mut byte).await.unwrap();
                    request.push(byte[0]);
                }
                let headers = String::from_utf8(request).unwrap().to_ascii_lowercase();
                assert!(!headers.contains("authorization:"));
                let len = headers
                    .lines()
                    .find_map(|l| l.strip_prefix("content-length: "))
                    .unwrap()
                    .parse()
                    .unwrap();
                let mut body = vec![0; len];
                stream.read_exact(&mut body).await.unwrap();
                let (status, response) = if attempt == 0 {
                    assert!(headers.starts_with("post /v1/audio/transcriptions "));
                    let form = String::from_utf8_lossy(&body);
                    assert!(form.contains("name=\"language\"\r\n\r\nur"));
                    assert!(form.contains("custom-stt"));
                    ("404 Not Found", "{}")
                } else {
                    assert!(headers.starts_with("post /v1/chat/completions "));
                    let body: serde_json::Value = serde_json::from_slice(&body).unwrap();
                    let audio = &body["messages"][1]["content"][0]["input_audio"];
                    assert_eq!(body["model"], "custom-stt");
                    if attempt == 1 {
                        assert!(audio
                            .as_str()
                            .unwrap()
                            .starts_with("data:audio/wav;base64,UklG"));
                        assert_eq!(body["asr_options"]["language"], "ur");
                        ("400 Bad Request", "{}")
                    } else {
                        assert!(audio["data"].as_str().unwrap().starts_with("UklG"));
                        assert_eq!(audio["format"], "wav");
                        assert!(body.get("asr_options").is_none());
                        let system = body["messages"][0]["content"][0]["text"].as_str().unwrap();
                        assert!(system.contains("ur") && system.contains("SayIt"));
                        ("200 OK", r#"{"choices":[{"message":{"content":"heard"}}]}"#)
                    }
                };
                let response = format!("HTTP/1.1 {status}\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: {}\r\n\r\n{response}", response.len());
                stream.write_all(response.as_bytes()).await.unwrap();
            }
        };
        let client = async {
            for _ in 0..2 {
                let result = files::transcribe(&cloud, &[1, 2]).await.unwrap();
                assert_eq!(result.text, "heard");
                assert_eq!(result.route, "openai_chat_audio_standard");
                assert_eq!(result.model, "custom-stt");
            }
            assert_eq!(
                catalog::resolve(&cloud.profile).unwrap().file_keywords,
                "instruction"
            );
        };
        tokio::time::timeout(std::time::Duration::from_secs(3), async {
            tokio::join!(gateway, client);
        })
        .await
        .unwrap();
    }
}
