use super::Target;
use reqwest::{Client, IntoUrl, RequestBuilder, Url};
use serde_json::Value;
use std::{fmt, sync::LazyLock, time::Duration};

pub(super) type Result<T, E = Error> = std::result::Result<T, E>;

// No reqwest errors, untrusted status lines or response excerpts leave this module.
#[derive(Debug)]
pub(super) enum Error {
    Http(u16),
    PromptDenied,
    Transport(&'static str),
    Invalid(&'static str),
    Unexpected,
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Http(status) => {
                let reason = match status {
                    300..=399 => "Endpoint redirected the request; configure its final address",
                    401 | 403 => "API key rejected or model access denied",
                    402 => "Insufficient credit",
                    404 | 405 => "Check the recognition endpoint and model",
                    413 => "Recording exceeds the upload limit",
                    429 => "Quota or request limit reached",
                    500..=599 => "Speech recognition service unavailable",
                    _ => "Speech recognition request rejected",
                };
                write!(f, "{reason} (HTTP {status})")
            }
            Self::Transport(detail) | Self::Invalid(detail) => f.write_str(detail),
            Self::Unexpected => f.write_str("The server returned no valid transcription field"),
            Self::PromptDenied => f.write_str("The endpoint rejected the transcription prompt"),
        }
    }
}

impl From<reqwest::Error> for Error {
    fn from(e: reqwest::Error) -> Self {
        if e.is_builder() {
            Self::Invalid("Invalid speech recognition address or request headers")
        } else if e.is_timeout() {
            Self::Transport("Speech recognition timed out")
        } else if e.is_connect() {
            Self::Transport("Could not connect to the speech recognition service")
        } else {
            Self::Transport("Connection interrupted during transcription")
        }
    }
}

static CLIENT: LazyLock<reqwest::Result<Client>> = LazyLock::new(|| {
    Client::builder()
        .redirect(reqwest::redirect::Policy::none())
        .connect_timeout(Duration::from_secs(10))
        .timeout(Duration::from_secs(180))
        .build()
});

impl Target<'_> {
    pub(super) fn post(&self, url: impl IntoUrl) -> Result<RequestBuilder> {
        let client = CLIENT
            .as_ref()
            .map_err(|_| Error::Invalid("Cannot initialize secure HTTP transport"))?;
        let req = client.post(url);
        let key = self.cloud.profile.api_key.trim();
        Ok(match self.route {
            "mimo" => req.header("api-key", key),
            "gemini_transcribe" => req.header("x-goog-api-key", key),
            "openai_compat" if key.is_empty() => req,
            _ => req.bearer_auth(key),
        })
    }
}

pub(super) fn base_url(base: &str) -> Result<Url> {
    let invalid = || Error::Invalid("A valid HTTP or HTTPS recognition address is required");
    let url = Url::parse(base).map_err(|_| invalid())?;
    if !matches!(url.scheme(), "http" | "https")
        || !url.has_host()
        || !url.username().is_empty()
        || url.password().is_some()
        || url.fragment().is_some()
    {
        return Err(invalid());
    }
    Ok(url)
}

// Work on the path alone. An address may already contain either complete route,
// or a versioned prefix and query parameters belonging to a gateway.
pub(super) fn endpoint(base: &Url, path: &str) -> Url {
    let mut url = base.clone();
    let prefix = base.path().trim_end_matches('/');
    let prefix = prefix
        .strip_suffix("/audio/transcriptions")
        .or_else(|| prefix.strip_suffix("/chat/completions"))
        .unwrap_or(prefix);
    url.set_path(&format!("{prefix}/{path}"));
    url
}

fn rejects_prompt(bytes: &[u8]) -> bool {
    let body = String::from_utf8_lossy(bytes).to_ascii_lowercase();
    body.contains("prompt")
        && [
            "unknown",
            "unexpected",
            "not allowed",
            "unsupported",
            "extra",
            "invalid",
            "not supported",
        ]
        .iter()
        .any(|word| body.contains(word))
}

async fn body(mut response: reqwest::Response) -> Result<Vec<u8>> {
    const MAX: usize = 4 * 1024 * 1024;
    let mut data =
        Vec::with_capacity(response.content_length().unwrap_or(0).min(MAX as u64) as usize);
    while let Some(chunk) = response.chunk().await? {
        if data.len() + chunk.len() > MAX {
            return Err(Error::Invalid(
                "Transcription response exceeds the size limit",
            ));
        }
        data.extend_from_slice(&chunk);
    }
    Ok(data)
}

pub(super) async fn send(req: RequestBuilder, custom_multipart: bool) -> Result<Value> {
    let response = req.send().await?;
    let status = response.status();
    if !status.is_success() {
        if custom_multipart
            && matches!(status.as_u16(), 400 | 422)
            && rejects_prompt(&body(response).await?)
        {
            return Err(Error::PromptDenied);
        }
        return Err(Error::Http(status.as_u16()));
    }
    let content = response
        .headers()
        .get(reqwest::header::CONTENT_TYPE)
        .and_then(|h| h.to_str().ok());
    let plain = custom_multipart && content.is_none_or(|value| value.starts_with("text/plain"));
    let bytes = body(response).await?;
    if plain {
        // Some local Whisper wrappers return raw UTF-8 despite response_format=json.
        // Don't insert an HTML gateway page or malformed JSON into a document.
        let text = std::str::from_utf8(&bytes)
            .map_err(|_| Error::Unexpected)?
            .trim();
        if !text.starts_with(['{', '[', '<']) {
            return Ok(serde_json::json!({"text":text}));
        }
    }
    let data: Value = serde_json::from_slice(&bytes).map_err(|_| Error::Unexpected)?;
    if data.get("error").is_some_and(|value| !value.is_null()) {
        return Err(Error::Invalid("The service reported a recognition error"));
    }
    Ok(data)
}

pub(super) async fn text(req: RequestBuilder, custom_multipart: bool) -> Result<String> {
    let data = send(req, custom_multipart).await?;
    data["text"]
        .as_str()
        .map(|s| s.trim().to_owned())
        .ok_or(Error::Unexpected)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn gateway_query_stays_out_of_paths_and_errors() {
        let url =
            base_url("https://gateway.invalid/team/v1/chat/completions/?api-version=42").unwrap();
        assert_eq!(
            endpoint(&url, "audio/transcriptions").as_str(),
            "https://gateway.invalid/team/v1/audio/transcriptions?api-version=42"
        );
        assert!(!base_url("https://user:secret@gateway.invalid/")
            .unwrap_err()
            .to_string()
            .contains("secret"));
        assert!(base_url("file:///voice").is_err());
    }
}
