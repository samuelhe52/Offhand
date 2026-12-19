//! Buffered recognition, including the full-recording retry after lost captions.
mod compat;
mod deepseek;
mod http;
mod json;

use crate::{catalog, Cloud, Transcript};
use bytes::Bytes;
use reqwest::multipart::{Form, Part};
use std::time::Duration;

use http::{Error, Result as FileResult};

const RATE: usize = 16_000;

pub fn valid_base_url(value: &str) -> bool {
    http::base_url(value).is_ok()
}

pub async fn transcribe(cloud: &Cloud, pcm: &[i16]) -> Result<Transcript, String> {
    if pcm.is_empty() {
        return Ok(Transcript::default());
    }
    if matches!(
        cloud.model.route,
        "doubao_v2" | "qwen_audio_stream" | "qwen_realtime" | "qwen_omni"
    ) {
        return crate::live::buffered(cloud, pcm).await;
    }
    let model = catalog::file_model(cloud.model);
    if model.provider != "openai_compat" && cloud.profile.api_key.trim().is_empty() {
        return Err("Missing speech recognition API key".into());
    }
    let selected = cloud.profile.model.trim();
    let wire = if model.provider == "openai_compat" && !selected.is_empty() {
        selected
    } else {
        model.api_model
    };
    let language = cloud.language.trim();
    let target = Target {
        cloud,
        model: wire,
        route: model.route,
        base: if model.custom_url {
            cloud.profile.api_url.trim()
        } else {
            ""
        },
        language: (model.language && !matches!(language, "" | "auto")).then_some(language),
    };
    let (route, text) = target
        .run(pcm)
        .await
        .map_err(|e| format!("{}: {e}", model.provider))?;
    Ok(Transcript {
        text,
        model: wire.into(),
        route: route.into(),
    })
}

struct Target<'a> {
    cloud: &'a Cloud,
    route: &'static str,
    model: &'a str,
    base: &'a str,
    language: Option<&'a str>,
}

impl Target<'_> {
    async fn run(&self, pcm: &[i16]) -> FileResult<(&'static str, String)> {
        let text = match self.route {
            "deepseek_asr" => deepseek::transcribe(self, pcm).await?,
            catalog::XAI_REST => self.xai(pcm).await?,
            "groq_whisper" | "openai_transcribe" | "openai_compat" => {
                return self.compat(pcm).await
            }
            "mimo" | "qwen" | "qwen_chat_audio" | "gemini_transcribe" | "openrouter_transcribe" => {
                self.json(pcm).await?
            }
            _ => return Err(Error::Invalid("Unsupported file recognition protocol")),
        };
        Ok((self.route, text))
    }

    async fn xai(&self, pcm: &[i16]) -> FileResult<String> {
        let mut form = Form::new()
            .text("model", self.model.to_owned())
            .text("audio_format", "pcm")
            .text("sample_rate", "16000");
        if let Some(code) = self.language {
            form = form.text("language", code.to_owned());
        }
        for word in catalog::keywords(&self.cloud.words)
            .filter(|w| w.chars().count() <= 50)
            .take(100)
        {
            form = form.text("keyterm", word.to_owned());
        }
        // xAI ignores fields that follow the file, and expects headerless PCM.
        let file = Part::bytes(samples(pcm, false))
            .file_name("audio.pcm")
            .mime_str("application/octet-stream")
            .map_err(|_| Error::Invalid("Cannot encode PCM upload"))?;
        let request = self
            .post("https://api.x.ai/v1/stt")?
            .timeout(Duration::from_secs(
                (30 + pcm.len() as u64 / 32_000).min(300),
            ))
            .multipart(form.part("file", file));
        http::text(request, false).await
    }
}

fn samples(pcm: &[i16], wav: bool) -> Vec<u8> {
    let size = std::mem::size_of_val(pcm);
    let mut buffer = Vec::with_capacity(size + if wav { 44 } else { 0 });
    if wav {
        buffer.extend_from_slice(b"RIFF");
        buffer.extend_from_slice(&(36 + size as u32).to_le_bytes());
        buffer.extend_from_slice(b"WAVEfmt \x10\0\0\0\x01\0\x01\0");
        buffer.extend_from_slice(&(RATE as u32).to_le_bytes());
        buffer.extend_from_slice(&((RATE * 2) as u32).to_le_bytes());
        buffer.extend_from_slice(b"\x02\0\x10\0data");
        buffer.extend_from_slice(&(size as u32).to_le_bytes());
    }
    for sample in pcm {
        buffer.extend_from_slice(&sample.to_le_bytes());
    }
    buffer
}

fn wav_part(wav: &Bytes) -> FileResult<Part> {
    Part::stream_with_length(wav.clone(), wav.len() as u64)
        .file_name("audio.wav")
        .mime_str("audio/wav")
        .map_err(|_| Error::Invalid("Cannot encode WAV upload"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn headerless_and_wave_routes_encode_the_same_little_endian_samples() {
        let pcm = [i16::MIN, -1, i16::MAX];
        let wav = samples(&pcm, true);
        assert_eq!(&wav[4..8], &42_u32.to_le_bytes());
        assert_eq!(&wav[24..28], &16_000_u32.to_le_bytes());
        assert_eq!(&wav[40..44], &6_u32.to_le_bytes());
        assert_eq!(&wav[44..], &[0, 128, 255, 255, 255, 127]);
        assert_eq!(&wav[44..], samples(&pcm, false));
    }
}
