use std::path::Path;
use std::sync::{
    atomic::{AtomicBool, Ordering},
    LazyLock,
};

use silero_vad_crs::SAMPLE_RATE as HZ;
use transcribe_cpp::{
    Backend, Device, DeviceType, Error, Feature, Itn, Model, ModelOptions, Pnc, RunOptions,
    Session, TimestampKind, Transcript,
};

use crate::{audio::Clip, Config};

// A graphics watchdog reset invalidates the process's native GPU registry.
// Recreating only the Session would put the next turn back on the lost device.
static GPU_LOST: AtomicBool = AtomicBool::new(false);

static BACKENDS: LazyLock<Result<(), String>> = LazyLock::new(|| {
    transcribe_cpp::disable_logging();
    transcribe_cpp::init_backends_default().map_err(|e| e.to_string())
});

fn adapters() -> impl Iterator<Item = (String, Device)> {
    transcribe_cpp::devices().into_iter().filter_map(|d| {
        if !matches!(d.device_type, DeviceType::Gpu | DeviceType::Igpu) {
            return None;
        }
        let id = d.device_id.clone().filter(|id| !id.is_empty());
        let id = id.unwrap_or_else(|| {
            let name = if d.description.is_empty() {
                &d.name
            } else {
                &d.description
            };
            format!("{}:{name}", d.kind)
        });
        Some((id, d))
    })
}

/// Persisted GPU choices. A missing adapter falls back to automatic selection;
/// never persist a native device handle, which is only valid in this process.
pub fn devices() -> Vec<String> {
    if BACKENDS.is_err() {
        return Vec::new();
    }
    adapters().map(|(id, _)| id).collect()
}

fn target(config: &Config) -> ModelOptions {
    let backend = match config.accelerator.as_str() {
        "gpu" if cfg!(target_os = "macos") => Backend::Metal,
        "gpu" if cfg!(windows) => Backend::Vulkan,
        _ => Backend::Auto,
    };
    let device = if config.device.is_empty() {
        None
    } else {
        adapters()
            .find(|(id, _)| *id == config.device)
            .map(|(_, device)| device)
    };
    ModelOptions {
        backend,
        device,
        no_mmap: detachable(&config.path),
        ..ModelOptions::default()
    }
}

fn cpu(config: &Config) -> ModelOptions {
    ModelOptions {
        backend: Backend::Cpu,
        no_mmap: detachable(&config.path),
        ..ModelOptions::default()
    }
}

/// The engine reads weights from the model file for as long as it is loaded, and
/// the system ends the app if that file vanishes. Copy the weights into memory
/// when they are on another drive, which may be unplugged or go offline.
fn detachable(model: &Path) -> bool {
    volume(model).is_none_or(|v| Some(v) != volume(&std::env::temp_dir()))
}

#[cfg(unix)]
fn volume(path: &Path) -> Option<u64> {
    use std::os::unix::fs::MetadataExt;
    std::fs::metadata(path).ok().map(|m| m.dev())
}

#[cfg(windows)]
fn volume(path: &Path) -> Option<u8> {
    use std::path::{Component, Prefix};
    match path.components().next()? {
        Component::Prefix(p) => match p.kind() {
            Prefix::Disk(letter) | Prefix::VerbatimDisk(letter) => {
                Some(letter.to_ascii_uppercase())
            }
            _ => None,
        },
        _ => None,
    }
}

pub(crate) enum Request<'a> {
    Preload,
    Decode(Clip<'a>),
}

pub(crate) struct Decoder {
    session: Session,
    languages: Vec<String>,
    options: RunOptions,
    limit: usize,
    gpu: bool,
}

impl Decoder {
    fn open(config: &Config, target: &ModelOptions) -> transcribe_cpp::Result<Self> {
        let model = Model::load_with(&config.path, target)?;
        let capabilities = model.capabilities()?;
        let session = model.session()?;
        let limit = window(
            capabilities.max_audio_ms,
            session.limits()?.effective_max_audio_ms,
        );
        let options = RunOptions {
            timestamps: TimestampKind::None,
            itn: if model.supports(Feature::Itn) {
                Itn::On
            } else {
                Itn::Default
            },
            pnc: if model.supports(Feature::Pnc) {
                Pnc::On
            } else {
                Pnc::Default
            },
            ..RunOptions::default()
        };
        Ok(Self {
            session,
            languages: capabilities.languages,
            options,
            limit,
            gpu: matches!(
                model.backend().as_str(),
                "metal" | "vulkan" | "cuda" | "gpu" | "sycl"
            ),
        })
    }

    /// Return a usable session to the caller even on a request error. Only a
    /// device failure invalidates it. A CPU replay starts from the first chunk
    /// with an empty transcript, so a late device loss cannot duplicate words.
    pub fn process(
        slot: &mut Option<Self>,
        config: &Config,
        request: Request<'_>,
        mut mark_loaded: impl FnMut(bool),
    ) -> Result<String, String> {
        BACKENDS.as_ref().map_err(Clone::clone)?;
        let mut cpu_only = GPU_LOST.load(Ordering::Relaxed) || config.accelerator == "cpu";
        if cpu_only && slot.as_ref().is_some_and(|d| d.gpu) {
            mark_loaded(false);
            *slot = None;
        }
        loop {
            let cold = slot.is_none();
            let mut gpu = !cpu_only;
            let attempt = (|| {
                if cold {
                    let options = if cpu_only {
                        cpu(config)
                    } else {
                        target(config)
                    };
                    *slot = Some(Self::open(config, &options)?);
                    mark_loaded(true);
                }
                let decoder = slot.as_mut().unwrap();
                gpu = decoder.gpu;
                match &request {
                    Request::Decode(clip) => {
                        decoder.options.language = language(&config.language, &decoder.languages);
                        decoder.decode(clip)
                    }
                    Request::Preload => {
                        if cold && gpu {
                            decoder.prime()?;
                        }
                        Ok(String::new())
                    }
                }
            })();
            match attempt {
                Err(error @ (Error::Backend(_) | Error::OutOfMemory(_))) if gpu && !cpu_only => {
                    if matches!(error, Error::Backend(_)) {
                        GPU_LOST.store(true, Ordering::Relaxed);
                    }
                    mark_loaded(false);
                    *slot = None;
                    cpu_only = true;
                }
                other => return other.map_err(|e| e.to_string()),
            }
        }
    }

    // The first real decode builds the graphics pipelines. Exercise decoder
    // as well as encoder on an explicit preload, never before an actual turn.
    fn prime(&mut self) -> transcribe_cpp::Result<()> {
        // The project's fixed PCM16 mono fixture has a canonical 44-byte WAV header.
        let samples: Vec<_> = include_bytes!("../../../fixtures/zh.wav")[44..]
            .as_chunks::<2>()
            .0
            .iter()
            .take(self.limit.min(2 * HZ))
            .map(|bytes| f32::from(i16::from_le_bytes([bytes[0], bytes[1]])) / 32_768.0)
            .collect();
        self.session.run(&samples, &self.options).map(|_| ())
    }

    fn decode(&mut self, clip: &Clip<'_>) -> transcribe_cpp::Result<String> {
        let mut input = Vec::new();
        let mut output = String::new();
        for part in clip.chunks(self.limit) {
            if part.iter().all(|&x| x == 0) {
                continue;
            }
            input.clear();
            input.extend(part.iter().map(|&v| f32::from(v) * clip.scale));
            let minimum = self.limit.min(HZ / 10);
            if input.len() < minimum {
                input.resize(minimum, 0.0);
            }
            let decoded = decode_chunk(&mut self.options, |options| {
                self.session.run(&input, options)
            })?;
            append(&mut output, decoded.text);
        }
        Ok(output)
    }
}

fn decode_chunk(
    options: &mut RunOptions,
    mut run: impl FnMut(&RunOptions) -> transcribe_cpp::Result<Transcript>,
) -> transcribe_cpp::Result<Transcript> {
    let decoded = heard(run(options))?;
    if !recites_vocabulary(&decoded.text, &options.vocabulary) {
        return Ok(decoded);
    }

    // Change only the prompt for this chunk. Restore it even on a device error
    // so the caller can replay the recording with the same hints. (docs-ai 017)
    let vocabulary = std::mem::take(&mut options.vocabulary);
    let retry = run(options);
    options.vocabulary = vocabulary;
    heard(retry)
}

fn recites_vocabulary(text: &str, vocabulary: &[String]) -> bool {
    if vocabulary.len() < 3 || text.is_empty() {
        return false;
    }

    // Ignore separators for coverage, but remember word boundaries so e.g.
    // "API" can't match inside "capital". Chinese and Japanese need no spaces.
    let mut letters = Vec::new();
    let mut boundary = Vec::new();
    let mut separated = true;
    for ch in text.chars().flat_map(char::to_lowercase) {
        if ch.is_alphanumeric() {
            let standalone = unspaced(ch);
            boundary.push(separated || standalone);
            letters.push(ch);
            separated = standalone;
        } else {
            separated = true;
        }
    }
    boundary.push(true);

    // Prefer the longest name at each start, regardless of vocabulary order.
    let mut longest = vec![0; letters.len()];
    let mut term = Vec::new();
    for hint in vocabulary {
        term.clear();
        term.extend(
            hint.chars()
                .flat_map(char::to_lowercase)
                .filter(|c| c.is_alphanumeric()),
        );
        if term.is_empty() {
            continue;
        }
        for (i, part) in letters.windows(term.len()).enumerate() {
            if boundary[i] && boundary[i + term.len()] && part == term {
                longest[i] = longest[i].max(term.len());
            }
        }
    }

    let mut distinct: [&[char]; 3] = [&[]; 3];
    let mut count = 0;
    let mut covered = 0;
    let mut i = 0;
    while i < letters.len() {
        let len = longest[i];
        if len == 0 {
            i += 1;
            continue;
        }
        let name = &letters[i..i + len];
        if count < distinct.len() && !distinct.contains(&name) {
            distinct[count] = name;
            count += 1;
        }
        covered += len;
        i += len;
    }
    count == distinct.len() && covered * 4 >= letters.len() * 3
}

/// The engine stops when one phrase keeps repeating, or when the text grows too long
/// for the audio, and reports an error with the words so far. A retry would stop at
/// the same place, so keep those words.
fn heard(result: transcribe_cpp::Result<Transcript>) -> transcribe_cpp::Result<Transcript> {
    match result {
        Err(
            Error::OutputRepetition {
                partial: Some(partial),
                ..
            }
            | Error::OutputTruncated {
                partial: Some(partial),
                ..
            },
        ) => Ok(*partial),
        other => other,
    }
}

// Cap single graphics submissions even on models advertising hours of context.
fn window(model_ms: i64, session_ms: i64) -> usize {
    let millis = [30_000, model_ms, session_ms]
        .into_iter()
        .filter(|&t| t > 0)
        .min()
        .unwrap();
    millis as usize * (HZ / 1000)
}

fn language(request: &str, available: &[String]) -> Option<String> {
    let request = request.trim();
    if request.is_empty() || request.eq_ignore_ascii_case("auto") {
        return None;
    }
    available
        .iter()
        .find(|code| code.eq_ignore_ascii_case(request))
        .or_else(|| {
            available.iter().find(|code| {
                code.split_once('-')
                    .is_some_and(|(base, _)| base.eq_ignore_ascii_case(request))
            })
        })
        .cloned()
}

fn append(output: &mut String, mut text: String) {
    // The native family decoders normally strip their own control tokens.
    // Remove leaked tokens, not arbitrary angle-bracketed text or comparisons.
    if let Some((prefix, suffix)) = text.split_once("<asr_text>") {
        if prefix.trim().is_empty() || prefix.trim_start().starts_with("language ") {
            text.drain(..text.len() - suffix.len());
        }
    }
    let mut cursor = 0;
    while let Some(index) = text[cursor..].find("<|") {
        let start = cursor + index;
        let Some(end) = text[start + 2..].find("|>") else {
            break;
        };
        text.drain(start..start + 2 + end + 2);
        cursor = start;
    }
    let words = text.trim();
    if words.is_empty() {
        return;
    }
    if output.is_empty() && words.len() == text.len() {
        *output = text;
        return;
    }
    if let (Some(left), Some(right)) = (output.chars().next_back(), words.chars().next()) {
        if !unspaced(left)
            && !unspaced(right)
            && !",.;:!?)]}".contains(right)
            && !"([{-".contains(left)
        {
            output.push(' ');
        }
    }
    output.push_str(words);
}

fn unspaced(ch: char) -> bool {
    matches!(ch, '\u{3000}'..='\u{30ff}' | '\u{3400}'..='\u{9fff}' | '\u{ff01}'..='\u{ff60}' | '\u{20000}'..='\u{323af}')
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn language_hints_use_only_advertised_codes() {
        let locales = ["en-GB".into(), "zh-CN".into(), "en".into()];
        assert_eq!(language("en", &locales).as_deref(), Some("en"));
        assert_eq!(language("zh", &locales).as_deref(), Some("zh-CN"));
        assert_eq!(language("ko", &locales), None);
        assert_eq!(language("auto", &locales), None);
    }

    #[test]
    fn an_early_stop_keeps_the_words_before_it() {
        let words = Transcript {
            text: "Testing, testing.".into(),
            ..Transcript::default()
        };
        let stopped = Error::OutputRepetition {
            message: String::new(),
            partial: Some(Box::new(words)),
        };
        assert_eq!(heard(Err(stopped)).unwrap().text, "Testing, testing.");
        let words = Transcript {
            text: "On and on".into(),
            ..Transcript::default()
        };
        let cut = Error::OutputTruncated {
            message: String::new(),
            partial: Some(Box::new(words)),
        };
        assert_eq!(heard(Err(cut)).unwrap().text, "On and on");
        let empty = Error::OutputRepetition {
            message: String::new(),
            partial: None,
        };
        assert!(heard(Err(empty)).is_err());
        assert!(heard(Err(Error::Backend("lost".into()))).is_err());
    }

    #[test]
    fn a_list_needs_three_distinct_whole_names_and_little_else() {
        let hints = ["OpenAI", "Rust", "API", "Open AI", "東京", "中文"].map(String::from);
        assert!(recites_vocabulary("OPEN-AI、東京中文。", &hints));
        assert!(recites_vocabulary("Rust, API, 東京 now", &hints));
        assert!(!recites_vocabulary("Rust, API, 東京 soon", &hints));
        assert!(!recites_vocabulary("Open AI, OpenAI, RUST", &hints));
        assert!(!recites_vocabulary("OpenAI, API, rusty", &hints));

        let overlapping = ["机器", "学习", "机器学习", "Rust"].map(String::from);
        assert!(!recites_vocabulary("机器学习、Rust", &overlapping));
    }

    #[test]
    fn only_the_recited_chunk_is_retried_without_hints() {
        let mut options = RunOptions {
            vocabulary: vec!["Swift".into(), "Rust".into(), "Dart".into()],
            language: Some("en".into()),
            ..RunOptions::default()
        };
        let mut responses = ["Swift, Rust, Dart.", "Just Rust.", "Thanks."].into_iter();
        let mut run = |opts: &RunOptions| {
            let text = responses.next().unwrap();
            assert_eq!(opts.language.as_deref(), Some("en"));
            assert_eq!(opts.vocabulary.is_empty(), text == "Just Rust.");
            Ok(Transcript {
                text: text.into(),
                ..Transcript::default()
            })
        };
        assert_eq!(
            decode_chunk(&mut options, &mut run).unwrap().text,
            "Just Rust."
        );
        assert_eq!(decode_chunk(&mut options, run).unwrap().text, "Thanks.");
    }

    #[test]
    fn a_device_loss_retrying_a_partial_list_reaches_gpu_fallback() {
        let mut options = RunOptions {
            vocabulary: vec!["Swift".into(), "Rust".into(), "Dart".into()],
            ..RunOptions::default()
        };
        let result = decode_chunk(&mut options, |opts| {
            if opts.vocabulary.is_empty() {
                return Err(Error::Backend("lost".into()));
            }
            Err(Error::OutputRepetition {
                message: String::new(),
                partial: Some(Box::new(Transcript {
                    text: "Swift, Rust, Dart, Swift, Rust, Dart".into(),
                    ..Transcript::default()
                })),
            })
        });
        assert!(matches!(result, Err(Error::Backend(_))));
        assert_eq!(options.vocabulary, ["Swift", "Rust", "Dart"]);
    }

    #[test]
    fn a_model_on_another_drive_is_copied_into_memory() {
        let here = std::env::temp_dir();
        assert!(!detachable(&here));
        // The device file system stands in for an external drive.
        #[cfg(unix)]
        for path in [here.join("missing.gguf").as_path(), Path::new("/dev/null")] {
            assert!(detachable(path));
        }
        #[cfg(windows)]
        assert!(detachable(Path::new(r"\\server\models\a.gguf")));
    }

    #[test]
    fn device_and_decoder_limits_both_apply() {
        assert_eq!(window(0, 0), 30 * HZ);
        assert_eq!(window(100_000, 10_500), 168_000);
        assert_eq!(window(8_000, 0), 8 * HZ);
    }

    #[test]
    fn join_chunks_without_leaking_tags_or_losing_literal_markup() {
        let mut text = String::new();
        for part in [
            "<|zh|><|NEUTRAL|>你好",
            "世界。<|itn|>",
            "<|nospeech|>",
            "language English<asr_text>Say",
            " <button> now.",
            "Thanks!",
        ] {
            append(&mut text, part.into());
        }
        assert_eq!(text, "你好世界。Say <button> now. Thanks!");
    }
}
