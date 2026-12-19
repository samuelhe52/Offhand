use crate::{Cloud, Model, Profile};
use std::collections::{HashMap, HashSet};
use std::hash::{BuildHasher, RandomState};
use std::sync::{LazyLock, Mutex};

const fn model(
    provider: &'static str,
    route: &'static str,
    id: &'static str,
    keywords: &'static str,
) -> Model {
    Model {
        provider,
        route,
        id,
        api_model: id,
        live: false,
        integrated: false,
        custom_url: false,
        workspace: false,
        language: false,
        live_keywords: keywords,
        file_keywords: keywords,
    }
}

const fn file(provider: &'static str, route: &'static str, id: &'static str) -> Model {
    Model {
        language: true,
        custom_url: true,
        ..model(provider, route, id, "none")
    }
}

const fn router(id: &'static str) -> Model {
    file("openrouter", "openrouter_transcribe", id)
}

const fn audio_stream(id: &'static str) -> Model {
    Model {
        live: true,
        workspace: true,
        ..model("qwen", "qwen_audio_stream", id, "vocabulary")
    }
}

// Omni's realtime API takes an entire clip and has no live caption path.
const fn omni(id: &'static str, api_model: &'static str) -> Model {
    Model {
        integrated: true,
        api_model,
        ..model("qwen", "qwen_omni", id, "instruction")
    }
}

const OPENAI_FILE: Model = file("openai", "openai_transcribe", "gpt-transcribe");
const GEMINI_FILE: Model = Model {
    language: true,
    custom_url: true,
    ..model(
        "google",
        "gemini_transcribe",
        "gemini-3.5-transcribe",
        "instruction",
    )
};
const QWEN_FILE: Model = model("qwen", "qwen", "qwen3-asr-flash", "context");
const AUDIO_30: Model = audio_stream("qwen-audio-3.0-asr-flash-streaming");
const OMNI_PLUS: Model = omni("qwen3.5-omni-plus", "qwen3.5-omni-plus-realtime");
const OMNI_FLASH: Model = omni("qwen3.5-omni-flash", "qwen3.5-omni-flash-realtime");

// Order is significant: the first model in each group is the choice for a new profile.
static MODELS: &[Model] = &[
    Model {
        live: true,
        api_model: "bigmodel",
        ..model("doubao", "doubao_v2", "Doubao-Seed-ASR-2.0", "context")
    },
    audio_stream("qwen-audio-3.1-asr-flash-streaming"),
    AUDIO_30,
    QWEN_FILE,
    Model {
        live: true,
        workspace: true,
        ..model(
            "qwen",
            "qwen_realtime",
            "qwen3-asr-flash-realtime",
            "context",
        )
    },
    Model {
        integrated: true,
        custom_url: true,
        ..model(
            "qwen",
            "qwen_chat_audio",
            "qwen3.8-omni-flash",
            "instruction",
        )
    },
    omni("qwen3.8-omni-flash-realtime", "qwen3.8-omni-flash-realtime"),
    OMNI_PLUS,
    OMNI_FLASH,
    model("mimo", "mimo", "mimo-v2.5-asr", "none"),
    model("deepseek", "deepseek_asr", "deepseek-asr", "none"),
    file("groq", "groq_whisper", "whisper-large-v3-turbo"),
    file("groq", "groq_whisper", "whisper-large-v3"),
    OPENAI_FILE,
    file("openai", "openai_transcribe", "gpt-4o-transcribe"),
    file("openai", "openai_transcribe", "gpt-4o-mini-transcribe"),
    file("openai", "openai_transcribe", "whisper-1"),
    Model {
        live: true,
        language: true,
        live_keywords: "vocabulary",
        file_keywords: OPENAI_FILE.file_keywords,
        ..model(
            "openai",
            "openai_live_transcribe",
            "gpt-live-transcribe",
            "none",
        )
    },
    GEMINI_FILE,
    Model {
        live: true,
        file_keywords: GEMINI_FILE.file_keywords,
        ..model(
            "google",
            "gemini_live_transcribe",
            "gemini-3.5-transcribe-live",
            "none",
        )
    },
    router("openai/gpt-transcribe"),
    router("qwen/qwen3-asr-flash-2026-02-10"),
    router("qwen/qwen3-asr-1.7b"),
    router("qwen/qwen3-asr-0.6b"),
    router("microsoft/mai-transcribe-2"),
    router("google/chirp-3"),
    router("microsoft/mai-transcribe-1.5"),
    router("openai/gpt-4o-transcribe"),
    router("openai/gpt-4o-mini-transcribe"),
    router("openai/whisper-large-v3-turbo"),
    router("openai/whisper-large-v3"),
    router("openai/whisper-1"),
    router("deepgram/nova-3"),
    router("meta/muse-voice-transcribe-1.0"),
    router("x-ai/grok-stt-1.0"),
    router("mistralai/voxtral-mini-transcribe"),
    router("mistralai/voxtral-small-24b-2507-stt"),
    router("mistralai/voxtral-mini-3b-2507"),
    router("nvidia/parakeet-tdt-0.6b-v3"),
    router("nvidia/nemotron-3.5-asr-streaming-multilingual-0.6b"),
    router("fish-audio/transcribe-1"),
    Model {
        live: true,
        language: true,
        ..model("xai", "xai_stt", "grok-voice-transcribe-2.0", "vocabulary")
    },
    file("openai_compat", "openai_compat", "whisper-1"),
];

pub fn models() -> &'static [Model] {
    MODELS
}

// These models keep their wire name across both transports. History and
// connection tests need distinct route IDs even when the model is unchanged.
pub(crate) const XAI_REST: &str = "xai_stt_rest";
const BUFFERED_ROUTES: &[(&str, &str)] = &[
    ("xai_stt", XAI_REST),
    ("doubao_v2", "doubao_v2_nostream"),
    ("qwen_audio_stream", "qwen_audio_stream_buffered"),
    ("qwen_realtime", "qwen_realtime_buffered"),
];

// Both the old dispatch keys and the new platform IDs occur in saved profiles.
// A missing model on an old key retains its old default, not today's first choice.
pub fn resolve(profile: &Profile) -> Result<Model, String> {
    let provider = profile.provider.trim();
    let key = BUFFERED_ROUTES
        .iter()
        .find_map(|&(live, buffered)| (buffered == provider).then_some(live))
        .unwrap_or(provider);
    let default = match key {
        "qwen" | "aliyun" => QWEN_FILE,
        "qwen_audio_stream" => AUDIO_30,
        "qwen_omni_plus" | "qwen_omni_35_plus" => OMNI_PLUS,
        "qwen_omni" | "qwen_omni_flash" | "qwen_omni_turbo" | "qwen_omni_35_flash" => OMNI_FLASH,
        _ => {
            let key = match key {
                "openai_compat_transcribe" | "openai_chat_audio" | "openai_chat_audio_standard" => {
                    "openai_compat"
                }
                _ => key,
            };
            MODELS
                .iter()
                .find(|m| m.provider == key || m.route == key)
                .copied()
                .ok_or_else(|| "Unknown speech recognition provider".to_owned())?
        }
    };
    let selected = profile.model.trim();
    if default.provider == "openai_compat" {
        // Custom names are unbounded user data and must never become &'static str.
        // Only the default is static; the transport reads the entered name directly.
        let mut result = default;
        if selected.is_empty() && matches!(key, "openai_chat_audio" | "openai_chat_audio_standard")
        {
            result.id = QWEN_FILE.id;
            result.api_model = QWEN_FILE.api_model;
        }
        if matches!(
            Protocol::selected(profile),
            Some(Protocol::Chat | Protocol::Standard)
        ) {
            result.live_keywords = "instruction";
            result.file_keywords = "instruction";
        }
        return Ok(result);
    }
    if default.provider == "qwen"
        && matches!(
            selected,
            "qwen3-omni-flash"
                | "qwen-omni-turbo"
                | "qwen3-omni-flash-realtime"
                | "qwen-omni-turbo-realtime"
        )
    {
        return Ok(OMNI_FLASH);
    }
    Ok(MODELS
        .iter()
        .find(|m| m.provider == default.provider && (m.id == selected || m.api_model == selected))
        .copied()
        .unwrap_or(default))
}

/// Resolve the actual upload transport without inheriting a stale proxy.
pub(crate) fn file_model(selected: Model) -> Model {
    if !selected.live {
        return selected;
    }
    let file = match selected.route {
        "openai_live_transcribe" => OPENAI_FILE,
        "gemini_live_transcribe" => GEMINI_FILE,
        key => {
            let Some(route) = BUFFERED_ROUTES
                .iter()
                .find_map(|&(live, buffered)| (live == key).then_some(buffered))
            else {
                return selected;
            };
            Model { route, ..selected }
        }
    };
    Model {
        live: false,
        custom_url: false,
        language: selected.language,
        ..file
    }
}

pub(crate) fn keywords(words: &[String]) -> impl Iterator<Item = &str> {
    let mut seen = HashSet::new();
    words
        .iter()
        .map(|w| w.trim())
        .filter(move |w| !w.is_empty() && seen.insert(*w))
}

pub(crate) const TRANSCRIBE: &str = "你是语音转写器。逐字转写音频，适当添加标点。不要回答问题、翻译或解释。只输出转写内容；听不清时不要编造。";

pub(crate) fn append_keywords(instruction: &mut String, words: &[String]) {
    for (i, word) in keywords(words).enumerate() {
        instruction.push_str(if i == 0 {
            "\n\n请特别注意以下专业术语/词汇的识别："
        } else {
            " "
        });
        instruction.push_str(word);
    }
}

pub(crate) fn omni_instruction(cloud: &Cloud) -> String {
    let saved = &cloud.profile.omni_prompt;
    let mut instruction = if saved.trim().is_empty() {
        TRANSCRIBE.to_owned()
    } else {
        saved.clone()
    };
    append_keywords(&mut instruction, &cloud.words);
    instruction
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) enum Protocol {
    Transcriptions,
    Chat,
    Standard,
}

// Retain only a process-local fingerprint, not a URL that may contain credentials.
static PROTOCOLS: LazyLock<Mutex<HashMap<u64, Protocol>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));
static HASHER: LazyLock<RandomState> = LazyLock::new(RandomState::new);

impl Protocol {
    fn cache_key(p: &Profile) -> u64 {
        HASHER.hash_one((p.api_url.trim(), p.model.trim(), p.provider.trim()))
    }

    pub(crate) fn selected(p: &Profile) -> Option<Self> {
        match p.protocol.trim() {
            "transcriptions" => Some(Self::Transcriptions),
            "chat" => Some(Self::Chat),
            "chat_standard" => Some(Self::Standard),
            _ => PROTOCOLS.lock().ok()?.get(&Self::cache_key(p)).copied(),
        }
    }

    pub(crate) fn remember(self, p: &Profile) {
        if let Ok(mut cache) = PROTOCOLS.lock() {
            cache.insert(Self::cache_key(p), self);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn saved(provider: &str, model: &str) -> Profile {
        Profile {
            provider: provider.into(),
            model: model.into(),
            ..Profile::default()
        }
    }

    #[test]
    fn old_keys_keep_choices_and_retired_omni_stays_integrated() {
        assert_eq!(
            resolve(&saved("qwen_audio_stream", "")).unwrap().id,
            AUDIO_30.id
        );
        assert_eq!(
            resolve(&saved("groq_whisper", "whisper-large-v3"))
                .unwrap()
                .api_model,
            "whisper-large-v3"
        );
        let old = resolve(&saved("qwen", "qwen-omni-turbo")).unwrap();
        assert!(old.integrated && !old.live && !old.custom_url);
        assert_eq!(old.api_model, "qwen3.5-omni-flash-realtime");
        assert_eq!(
            resolve(&saved("qwen_omni_35_plus", "")).unwrap().api_model,
            "qwen3.5-omni-plus-realtime"
        );
        assert!(resolve(&saved("unknown", "whisper-1")).is_err());
    }

    #[test]
    fn buffered_retry_is_distinguishable_even_when_the_model_does_not_change() {
        for &selected in models().iter().filter(|m| m.live) {
            let buffered = file_model(selected);
            assert_ne!(buffered.route, selected.route, "{}", selected.id);
            assert!(!buffered.live);
            let restored = resolve(&saved(buffered.route, buffered.api_model)).unwrap();
            assert_eq!(file_model(restored).route, buffered.route);
            assert_eq!(restored.api_model, buffered.api_model);
            if selected.provider == "qwen"
                || selected.provider == "doubao"
                || selected.provider == "xai"
            {
                assert_eq!(buffered.api_model, selected.api_model);
                assert_eq!(restored.route, selected.route);
            }
        }
    }

    #[test]
    fn fallback_never_inherits_an_old_proxy() {
        for (key, wire, live, file) in [
            (
                "openai_live_transcribe",
                "gpt-transcribe",
                "vocabulary",
                "none",
            ),
            (
                "gemini_live_transcribe",
                "gemini-3.5-transcribe",
                "none",
                "instruction",
            ),
        ] {
            let selected = resolve(&saved(key, "")).unwrap();
            let actual = file_model(selected);
            assert_eq!(actual.api_model, wire);
            assert!(selected.live && !actual.live && !actual.custom_url);
            assert_eq!((selected.live_keywords, actual.file_keywords), (live, file));
        }
    }
}
