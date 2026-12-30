use futures_util::StreamExt;
use offhand_speech::Config;
use reqwest::{header, Client, StatusCode};
use serde::Serialize;
use sha2::{Digest, Sha256};
use std::{
    fs::{self, File},
    io::{self, Read, Write},
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc, Mutex,
    },
    time::{Duration, SystemTime},
};

use crate::{preferences::Preferences, store::message};

#[derive(Clone, Copy)]
pub(crate) enum Vocabulary {
    FunAsr,
    Qwen,
    Parakeet,
}

impl Vocabulary {
    // Match the tokenizers in the pinned GGUFs (docs-ai 037). Parakeet skips
    // unknown terms; a Qwen control token invalidates the entire prompt.
    pub(crate) fn accepts(self, word: &str) -> bool {
        match self {
            Self::Parakeet => word
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b" !\"$%&'*+,-./:=?^_".contains(&b)),
            _ if word.chars().any(char::is_control) || word.contains("<|") => false,
            Self::FunAsr => true,
            Self::Qwen => !word
                .split('<')
                .skip(1)
                .filter_map(|s| s.split_once('>'))
                .any(|(token, _)| qwen_control(token)),
        }
    }
}

fn qwen_control(token: &str) -> bool {
    matches!(
        token,
        "tts_pad" | "tts_text_bos" | "tts_text_eod" | "tts_text_bos_single"
    ) || token
        .strip_prefix("blank")
        .is_some_and(|id| !id.starts_with(['0', '+']) && matches!(id.parse::<u8>(), Ok(1..=27)))
}

#[derive(Serialize, Clone, Copy)]
#[serde(rename_all = "camelCase")]
pub struct Weight {
    pub id: &'static str,
    pub name: &'static str,
    repo: &'static str,
    revision: &'static str,
    file: &'static str,
    bytes: u64,
    hash: &'static str,
    /// A file with the same tensors and an older header, accepted if already installed.
    #[serde(skip)]
    earlier: Option<(u64, &'static str)>,
    memory_mb: u16,
    languages: &'static [&'static str],
    #[serde(skip)]
    pub(crate) vocabulary: Option<Vocabulary>,
}

const MULTI: &[&str] = &["zh", "en", "ja", "ko", "yue"];
// Conversions published by the authors of transcribe.cpp, pinned to a revision.
// The engine needs these exact architectures, not arbitrary GGUF files.
const WEIGHTS: &[Weight] = &[
    Weight {
        id: "parakeet-unified-en-0.6b-gguf",
        vocabulary: Some(Vocabulary::Parakeet),
        name: "Parakeet Unified EN",
        repo: "handy-computer/parakeet-unified-en-0.6b-gguf",
        revision: "843b1b175ace04f5a89d379c79e2518c0d065b25",
        file: "parakeet-unified-en-0.6b-Q4_K_M.gguf",
        bytes: 477_274_496,
        hash: "a8bf3de2b393bd14ead5a858c3748d5e3b07a20fdeabdd3b498fba4f463fa929",
        earlier: None,
        memory_mb: 900,
        languages: &["en"],
    },
    Weight {
        id: "sensevoice-small-gguf",
        vocabulary: None,
        name: "SenseVoice Small",
        repo: "handy-computer/SenseVoiceSmall-gguf",
        revision: "ff8f085a8fa2e5ccae0e849ef19ebc6dc18e608b",
        file: "SenseVoiceSmall-Q8_0.gguf",
        bytes: 252_684_608,
        hash: "6c759ee4c9748c9b3f7a5a60ca74f0f7e685fb9d45d1378fce7cfd62f59adf29",
        earlier: None,
        memory_mb: 350,
        languages: MULTI,
    },
    Weight {
        id: "nemotron-asr-streaming-0.6b-gguf",
        // Avoid the risk of displacing Chinese words with hints (docs-ai 037).
        vocabulary: None,
        name: "Nemotron 3.5 ASR",
        repo: "handy-computer/nemotron-3.5-asr-streaming-0.6b-gguf",
        revision: "53ce288f69326b415aeef030cfcb02a08a8096dd",
        file: "nemotron-3.5-asr-streaming-0.6b-Q4_K_M.gguf",
        bytes: 495_831_520,
        hash: "41c99fa5fb6f3d35f68e79adc3e755eca2232a8d921178bd647b71194792b8fd",
        earlier: None,
        memory_mb: 1050,
        languages: &["en", "es", "fr", "de", "pt", "it", "ru", "zh", "ja", "ko"],
    },
    Weight {
        id: "funasr-nano-2512-gguf",
        vocabulary: Some(Vocabulary::FunAsr),
        name: "Fun-ASR Nano",
        repo: "handy-computer/Fun-ASR-Nano-2512-gguf",
        revision: "3f66330195d91d51e9a70703bd21e570bdb19d75",
        file: "Fun-ASR-Nano-2512-Q8_0.gguf",
        bytes: 891_271_072,
        hash: "ae53d84740fafc1ed5ab1703a3dde994926a2be3ea8bf0ec40588dfea44a245f",
        earlier: Some((
            891_270_912,
            "681caef6df15a2c0e153b40ca7fe4087fdf65751fa5e6fe605d8a75dff969e61",
        )),
        memory_mb: 1400,
        languages: &["zh", "en", "ja"],
    },
    Weight {
        id: "qwen3-asr-0.6b-gguf",
        vocabulary: Some(Vocabulary::Qwen),
        name: "Qwen3-ASR 0.6B",
        repo: "handy-computer/Qwen3-ASR-0.6B-gguf",
        revision: "7e7c69a577fa2725dfedbe34b5e999336e30a19b",
        file: "Qwen3-ASR-0.6B-Q8_0.gguf",
        bytes: 850_423_456,
        hash: "f081b2d5e23bd669d92cc331d722a8a0681943b8e6f34b48996fd5c319b5acd8",
        earlier: None,
        memory_mb: 1500,
        languages: MULTI,
    },
    Weight {
        id: "qwen3-asr-1.7b-q4-gguf",
        vocabulary: Some(Vocabulary::Qwen),
        name: "Qwen3-ASR 1.7B · Q4",
        repo: "handy-computer/Qwen3-ASR-1.7B-gguf",
        revision: "0e0a596e3959c3f3f2ab7d443a5b6f0f4a4bba6f",
        file: "Qwen3-ASR-1.7B-Q4_K_M.gguf",
        bytes: 1_319_830_496,
        hash: "b7afe3674f653fa84f712ed2440353c6e7cf7f93697fef76b05a26538b24844e",
        earlier: None,
        memory_mb: 2300,
        languages: MULTI,
    },
    Weight {
        id: "qwen3-asr-1.7b-gguf",
        vocabulary: Some(Vocabulary::Qwen),
        name: "Qwen3-ASR 1.7B · Q5",
        repo: "handy-computer/Qwen3-ASR-1.7B-gguf",
        revision: "0e0a596e3959c3f3f2ab7d443a5b6f0f4a4bba6f",
        file: "Qwen3-ASR-1.7B-Q5_K_M.gguf",
        bytes: 1_517_290_464,
        hash: "034c557fe92ff8fcd9a9c041cbdaad347be0a86a58d3a348f63cf3f0180879d0",
        earlier: None,
        memory_mb: 2600,
        languages: MULTI,
    },
];

impl Weight {
    /// A download begun against the earlier file cannot be finished with this one.
    fn partial(&self, file: &Path) -> PathBuf {
        file.with_extension(if self.earlier.is_some() {
            "2.part"
        } else {
            "part"
        })
    }

    fn hash_for(&self, bytes: u64) -> Option<&'static str> {
        if bytes == self.bytes {
            return Some(self.hash);
        }
        self.earlier
            .filter(|(size, _)| *size == bytes)
            .map(|(_, hash)| hash)
    }
}

pub fn weight(id: &str) -> Result<Weight, String> {
    WEIGHTS
        .iter()
        .find(|w| w.id == id)
        .copied()
        .ok_or_else(|| "Unsupported recognition model".to_owned())
}

#[derive(Serialize)]
pub struct Installed {
    #[serde(flatten)]
    pub weight: Weight,
    pub installed: bool,
    pub partial: u64,
}

impl crate::Core {
    pub(super) fn delete_model(&self, active: &str, id: &str) -> Result<(), String> {
        self.models.delete(id, || {
            if active == id || self.engine.loaded().as_deref() == Some(id) {
                self.engine.unload();
            }
        })
    }
}

impl crate::App {
    pub(super) fn recognition_settings(
        &self,
    ) -> Result<(Preferences, Option<offhand_speech::Lease>), String> {
        // Keep a settings change from invalidating the model between the
        // preference snapshot and acquisition of its generation.
        let _guard = self.settings_lock.lock().unwrap();
        let prefs = self.core.store.prefs()?;
        let lease = (prefs.work_mode == "local").then(|| self.core.engine.hold());
        Ok((prefs, lease))
    }
}

fn can_preload(p: &Preferences, id: &str) -> bool {
    p.work_mode == "local" && p.model == id && p.idle != Some(0)
}

type Loading = tokio::task::JoinHandle<Result<(), String>>;

pub(super) fn preload(app: &crate::App, id: &str) -> Result<Loading, String> {
    let _starting = app.maintenance.try_read().map_err(|_| "app_busy")?;
    let core = app.core.clone();
    // Take the ticket before reading settings: any intervening selection
    // change invalidates it, including while the worker hashes a large file.
    let ticket = core
        .engine
        .begin_preload()
        .ok_or("Preload is disabled for this model")?;
    let prefs = core.store.prefs()?;
    if !can_preload(&prefs, id) {
        return Err("Preload is disabled for this model".into());
    }
    warm(core, ticket, prefs)
}

/// Load while the person is still speaking. Callers can drop the result:
/// recognition repeats a failed load and reports the error itself.
pub(super) fn preload_turn(
    core: &Arc<crate::Core>,
    lease: &offhand_speech::Lease,
    prefs: &Preferences,
) -> Result<Loading, String> {
    warm(core.clone(), lease.begin_preload(), prefs.clone())
}

fn warm(
    core: Arc<crate::Core>,
    ticket: offhand_speech::Preload,
    prefs: Preferences,
) -> Result<Loading, String> {
    // A warmup reads model files, not History. Keep moves and deletion out,
    // but let replay queue behind this same decoder instead of rejecting it.
    let files = core
        .models
        .warming
        .clone()
        .try_read_owned()
        .map_err(|_| "Model files are changing")?;
    Ok(crate::tasks::spawn_blocking(move || {
        let _files = files;
        core.engine.preload(ticket, &core.models.config(&prefs)?)
    }))
}

fn installed(path: &Path, w: Weight) -> Option<fs::Metadata> {
    path.metadata()
        .ok()
        .filter(|m| m.is_file() && w.hash_for(m.len()).is_some())
}

pub struct Models {
    dir: Mutex<PathBuf>,
    verified: Mutex<Option<(&'static str, SystemTime)>>,
    transfer: Mutex<Option<Arc<AtomicBool>>>,
    warming: Arc<tokio::sync::RwLock<()>>,
}

impl Models {
    pub fn new(dir: PathBuf) -> Result<Self, String> {
        fs::create_dir_all(&dir).map_err(message)?;
        // Nothing can finish a download that was begun against an earlier file.
        for w in WEIGHTS.iter().filter(|w| w.earlier.is_some()) {
            let _ = fs::remove_file(dir.join(w.file).with_extension("part"));
        }
        Ok(Self {
            dir: Mutex::new(dir),
            verified: Mutex::new(None),
            transfer: Mutex::new(None),
            warming: Arc::default(),
        })
    }
    pub fn list(&self) -> Vec<Installed> {
        let dir = self.dir.lock().unwrap();
        WEIGHTS
            .iter()
            .map(|&weight| {
                let file = dir.join(weight.file);
                Installed {
                    installed: installed(&file, weight).is_some(),
                    partial: weight
                        .partial(&file)
                        .metadata()
                        .map(|m| m.len())
                        .unwrap_or(0),
                    weight,
                }
            })
            .collect()
    }
    fn local_file(&self, p: &Preferences) -> Result<(Weight, PathBuf, fs::Metadata), String> {
        let w = weight(&p.model)?;
        let path = self.dir.lock().unwrap().join(w.file);
        let meta = installed(&path, w).ok_or_else(|| format!("model_missing:{}", w.name))?;
        Ok((w, path, meta))
    }
    pub fn ready_for_capture(&self, p: &Preferences) -> Result<(), String> {
        if p.work_mode == "local" {
            self.local_file(p)?;
        }
        Ok(())
    }
    pub fn config(&self, p: &Preferences) -> Result<Config, String> {
        let (w, path, meta) = self.local_file(p)?;
        let stamp = meta.modified().map_err(message)?;
        let mut cached = self.verified.lock().unwrap();
        if *cached != Some((w.id, stamp)) {
            verify(&path, w)?;
            *cached = Some((w.id, stamp));
        }
        Ok(Config {
            path,
            model: p.model.clone(),
            language: p.language.clone(),
            accelerator: p.accelerator.clone(),
            device: p.device.clone(),
        })
    }
    fn delete(&self, id: &str, release: impl FnOnce()) -> Result<(), String> {
        let _files = self.warming.try_write().map_err(|_| "model_loading")?;
        let transfer = self.transfer.lock().unwrap();
        if transfer.is_some() {
            return Err("model_downloading".into());
        }
        let w = weight(id)?;
        let path = self.dir.lock().unwrap().join(w.file);
        release();
        for file in [w.partial(&path), path] {
            if let Err(e) = fs::remove_file(file) {
                if e.kind() != io::ErrorKind::NotFound {
                    return Err(message(e));
                }
            }
        }
        *self.verified.lock().unwrap() = None;
        Ok(())
    }
    /// Copy every model file, save the new location, then delete the originals.
    /// If anything fails before `save` succeeds, the old folder stays in use, untouched.
    fn relocate(
        &self,
        weights: &[Weight],
        dest: &Path,
        release: impl FnOnce(),
        save: impl FnOnce(&Path) -> Result<(), String>,
    ) -> Result<PathBuf, String> {
        let _files = self.warming.try_write().map_err(|_| "model_loading")?;
        let transfer = self.transfer.lock().unwrap();
        if transfer.is_some() {
            return Err("model_downloading".into());
        }
        if !dest.is_absolute() {
            return Err("Use an absolute model path".into());
        }
        fs::create_dir_all(dest).map_err(message)?;
        let dest = dest.canonicalize().map_err(message)?;
        // Settings lists the models on the main thread, so do not keep the folder
        // locked while gigabytes are copied. `warming` already keeps out other changes.
        let old = self.dir.lock().unwrap().clone();
        if old.canonicalize().ok().as_ref() == Some(&dest) {
            return Ok(dest);
        }
        release();
        let mut staged = Vec::new();
        for w in weights {
            let from = old.join(w.file);
            for source in [w.partial(&from), from] {
                if !source.try_exists().map_err(message)? {
                    continue;
                }
                if !source.symlink_metadata().map_err(message)?.is_file() {
                    return Err("Expected a regular model file".into());
                }
                let name = source.file_name().unwrap();
                let target = dest.join(name);
                if target.try_exists().map_err(message)? {
                    return Err(format!(
                        "A file named {} already exists in the destination",
                        name.to_string_lossy()
                    ));
                }
                let mut out = tempfile::NamedTempFile::new_in(&dest).map_err(message)?;
                let mut input = File::open(&source).map_err(message)?;
                io::copy(&mut input, &mut out).map_err(message)?;
                out.as_file().sync_all().map_err(message)?;
                if source.extension().is_some_and(|e| e == "gguf") {
                    verify(out.path(), *w)?
                }
                staged.push((out, source, target));
            }
        }
        let mut moved = Vec::new();
        let apply = (|| {
            for (file, source, target) in staged {
                file.persist_noclobber(&target).map_err(message)?;
                moved.push((source, target));
            }
            save(&dest)
        })();
        if let Err(e) = apply {
            for (_, target) in moved {
                let _ = fs::remove_file(target);
            }
            return Err(e);
        }
        self.dir.lock().unwrap().clone_from(&dest);
        *self.verified.lock().unwrap() = None;
        for (source, _) in moved {
            let _ = fs::remove_file(source);
        }
        Ok(dest)
    }
    pub fn cancel(&self) {
        if let Some(flag) = self.transfer.lock().unwrap().as_ref() {
            flag.store(true, Ordering::Release)
        }
    }
    pub async fn download(
        &self,
        id: &str,
        source: &str,
        progress: impl Fn(u64, u64) + Send,
    ) -> Result<(), String> {
        let w = weight(id)?;
        let cancel = Arc::new(AtomicBool::new(false));
        {
            let mut active = self.transfer.lock().unwrap();
            if active.is_some() {
                return Err("model_downloading".into());
            }
            *active = Some(cancel.clone());
        }
        let result = self.fetch(w, source, &cancel, progress).await;
        self.transfer.lock().unwrap().take();
        result
    }
    // Return the byte offset to request, or the full size if already installed.
    async fn resume(
        &self,
        w: Weight,
        part: &Path,
        final_path: &Path,
        cancel: &AtomicBool,
    ) -> Result<u64, String> {
        let offset = match part.metadata() {
            Ok(m) => m.len(),
            Err(e) if e.kind() == io::ErrorKind::NotFound => 0,
            Err(e) => return Err(message(e)),
        };
        if offset < w.bytes {
            return Ok(offset);
        }
        if self.install(w, part, final_path, cancel).await? {
            Ok(w.bytes)
        } else {
            Ok(0)
        }
    }

    async fn install(
        &self,
        w: Weight,
        part: &Path,
        final_path: &Path,
        cancel: &AtomicBool,
    ) -> Result<bool, String> {
        let check = part.to_owned();
        let valid = tokio::task::spawn_blocking(move || matches_weight(&check, w))
            .await
            .map_err(message)??;
        if cancel.load(Ordering::Acquire) {
            return Err("download_paused".into());
        }
        if !valid {
            fs::remove_file(part).map_err(message)?;
            return Ok(false);
        }
        let stamp = part
            .metadata()
            .and_then(|m| m.modified())
            .map_err(message)?;
        fs::rename(part, final_path).map_err(message)?;
        *self.verified.lock().unwrap() = Some((w.id, stamp));
        Ok(true)
    }

    async fn fetch(
        &self,
        w: Weight,
        source: &str,
        cancel: &AtomicBool,
        progress: impl Fn(u64, u64),
    ) -> Result<(), String> {
        let final_path = self.dir.lock().unwrap().join(w.file);
        let part = w.partial(&final_path);
        let mut offset = self.resume(w, &part, &final_path, cancel).await?;
        if offset == w.bytes {
            progress(offset, w.bytes);
            return Ok(());
        }
        let host = match source {
            "HuggingFace Mirror" => "hf-mirror.com",
            _ => "huggingface.co",
        };
        let url = format!(
            "https://{host}/{}/resolve/{}/{}",
            w.repo, w.revision, w.file
        );
        let client = Client::builder()
            .connect_timeout(Duration::from_secs(15))
            .read_timeout(Duration::from_secs(30))
            .build()
            .map_err(message)?;
        let mut req = client.get(url);
        if offset > 0 {
            req = req.header(header::RANGE, format!("bytes={offset}-"));
        }
        let resp = req.send().await.map_err(|e| message(e.without_url()))?;
        match resp.status() {
            StatusCode::PARTIAL_CONTENT
                if resp
                    .headers()
                    .get(header::CONTENT_RANGE)
                    .and_then(|v| v.to_str().ok())
                    .is_some_and(|s| s.starts_with(&format!("bytes {offset}-"))) => {}
            StatusCode::OK => offset = 0,
            code => return Err(format!("Unexpected download response: {code}")),
        }
        if resp.content_length().is_some_and(|n| n != w.bytes - offset) {
            return Err("Model file size mismatch".into());
        }
        let mut file = File::options()
            .create(true)
            .write(true)
            .append(offset > 0)
            .truncate(offset == 0)
            .open(&part)
            .map_err(message)?;
        let mut stream = resp.bytes_stream();
        let mut last = std::time::Instant::now();
        while let Some(bytes) = stream.next().await {
            if cancel.load(Ordering::Acquire) {
                return Err("download_paused".into());
            }
            let bytes = bytes.map_err(|e| message(e.without_url()))?;
            offset += bytes.len() as u64;
            if offset > w.bytes {
                return Err("Download larger than expected".into());
            }
            file.write_all(&bytes).map_err(message)?;
            if last.elapsed() >= Duration::from_millis(125) || offset == w.bytes {
                progress(offset, w.bytes);
                last = std::time::Instant::now()
            }
        }
        file.sync_all().map_err(message)?;
        drop(file);
        if offset != w.bytes {
            return Err("download_interrupted".into());
        }
        if !self.install(w, &part, &final_path, cancel).await? {
            return Err(verification_error(w));
        }
        Ok(())
    }
}

pub async fn act(app: &crate::App, action: String, id: String) -> Result<(), String> {
    if action == "load" {
        return preload(app, &id)?.await.map_err(message)?;
    }
    let _guard = app
        .maintenance
        .clone()
        .try_read_owned()
        .map_err(|_| "app_busy")?;
    let core = &app.core;
    let prefs = core.store.prefs()?;
    match action.as_str() {
        "download" => {
            core.models
                .download(&id, &prefs.source, |bytes, total| {
                    app.shell.emit(
                        "download",
                        serde_json::json!({"id": id, "bytes": bytes, "total": total}),
                    );
                })
                .await
        }
        "pause" => {
            core.models.cancel();
            Ok(())
        }
        "delete" => {
            if app.busy.load(Ordering::Acquire) {
                return Err("dictation_running".into());
            }
            core.delete_model(&prefs.model, &id)
        }
        _ => Err("Unknown model operation".into()),
    }
}

pub async fn folder(
    app: &crate::App,
    action: String,
    path: Option<PathBuf>,
) -> Result<serde_json::Value, String> {
    let default = app.dir.join("models");
    let core = app.core.clone();
    let current = match action.as_str() {
        "get" => core.models.dir.lock().unwrap().clone(),
        "open" => {
            let dir = core.models.dir.lock().unwrap().clone();
            app.shell.open_path(&dir)?;
            dir
        }
        "move" | "reset" => {
            let guard = app
                .maintenance
                .clone()
                .try_write_owned()
                .map_err(|_| "dictation_running")?;
            let dest = if action == "reset" {
                default.clone()
            } else {
                path.ok_or("Select a folder")?
            };
            crate::tasks::spawn_blocking(move || {
                let _guard = guard;
                core.models.relocate(
                    WEIGHTS,
                    &dest,
                    || core.engine.unload(),
                    |dir| core.store.set("model_root", &dir),
                )
            })
            .await
            .map_err(message)??
        }
        _ => return Err("Unknown model directory action".into()),
    };
    Ok(serde_json::json!({"current":current,"default":default}))
}

fn matches_weight(path: &Path, w: Weight) -> Result<bool, String> {
    let mut file = File::open(path).map_err(message)?;
    let Some(expected) = w.hash_for(file.metadata().map_err(message)?.len()) else {
        return Ok(false);
    };
    let mut hash = Sha256::new();
    let mut buf = vec![0u8; 128 * 1024];
    loop {
        let len = file.read(&mut buf).map_err(message)?;
        if len == 0 {
            break;
        }
        hash.update(&buf[..len]);
    }
    Ok(format!("{:x}", hash.finalize()) == expected)
}

fn verification_error(w: Weight) -> String {
    format!("model_damaged:{}", w.name)
}

fn verify(path: &Path, w: Weight) -> Result<(), String> {
    if matches_weight(path, w)? {
        Ok(())
    } else {
        Err(verification_error(w))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn capture_requires_a_complete_local_file_but_does_not_hash_it() {
        let dir = tempfile::tempdir().unwrap();
        let models = Models::new(dir.path().to_owned()).unwrap();
        let mut prefs = Preferences {
            locale: "en".into(),
            ..Preferences::default()
        };
        let w = weight(&prefs.model).unwrap();
        let path = dir.path().join(w.file);
        let error = models.ready_for_capture(&prefs).unwrap_err();
        assert_eq!(error, format!("model_missing:{}", w.name));
        fs::write(path.with_extension("part"), b"partial").unwrap();
        assert!(models.ready_for_capture(&prefs).is_err());
        let file = File::create(&path).unwrap();
        file.set_len(w.bytes - 1).unwrap();
        assert!(models.ready_for_capture(&prefs).is_err());
        file.set_len(w.bytes).unwrap();
        models.ready_for_capture(&prefs).unwrap();
        drop(file);
        models.delete(w.id, || ()).unwrap();
        assert!(models.ready_for_capture(&prefs).is_err());
        prefs.work_mode = "cloud_api".into();
        models.ready_for_capture(&prefs).unwrap();
    }

    #[test]
    #[ignore = "OFFHAND_TEST_MODELS points at local SenseVoice weights"]
    fn rejected_deletion_does_not_cancel_an_existing_preload() {
        let dir = tempfile::tempdir().unwrap();
        let core = crate::Core {
            store: crate::store::Store::open(dir.path()).unwrap(),
            models: Models::new(dir.path().join("models")).unwrap(),
            engine: offhand_speech::Engine::new(),
        };
        let weights = Models::new(std::env::var_os("OFFHAND_TEST_MODELS").unwrap().into()).unwrap();
        let prefs = Preferences {
            accelerator: "cpu".into(),
            ..Default::default()
        };
        let ticket = core.engine.begin_preload().unwrap();
        let _warming = core.models.warming.try_read().unwrap();
        assert!(core.delete_model(&prefs.model, &prefs.model).is_err());
        core.engine
            .preload(ticket, &weights.config(&prefs).unwrap())
            .unwrap();
        assert_eq!(core.engine.loaded().as_ref(), Some(&prefs.model));
    }

    #[tokio::test]
    async fn a_failed_turn_preload_leaves_the_error_to_recognition() {
        let dir = tempfile::tempdir().unwrap();
        let core = Arc::new(crate::Core {
            store: crate::store::Store::open(dir.path()).unwrap(),
            models: Models::new(dir.path().join("models")).unwrap(),
            engine: offhand_speech::Engine::new(),
        });
        let prefs = Preferences::default();
        let lease = core.engine.hold();
        let early = preload_turn(&core, &lease, &prefs).unwrap().await.unwrap();
        assert_eq!(early.unwrap_err(), core.models.config(&prefs).unwrap_err());
        assert_eq!(core.engine.loaded(), None);
        // The files are free again for a download or a move.
        assert!(core.models.warming.try_write().is_ok());
    }

    #[test]
    fn startup_and_manual_preload_only_warm_the_active_local_model() {
        let mut prefs = Preferences::default();
        for idle in [None, Some(1), Some(3600)] {
            prefs.idle = idle;
            assert!(can_preload(&prefs, &prefs.model));
            assert!(!can_preload(&prefs, "other"));
        }
        prefs.idle = Some(0);
        assert!(!can_preload(&prefs, &prefs.model));
        prefs.idle = None;
        prefs.work_mode = "cloud_api".into();
        assert!(!can_preload(&prefs, &prefs.model));
    }

    #[tokio::test]
    async fn resume_installs_complete_verified_parts_and_restarts_corrupt_ones() {
        let dir = tempfile::tempdir().unwrap();
        let models = Models::new(dir.path().to_owned()).unwrap();
        let w = Weight {
            bytes: 3,
            hash: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
            ..WEIGHTS[0]
        };
        let path = dir.path().join(w.file);
        let part = path.with_extension("part");
        let cancel = AtomicBool::new(false);
        fs::write(&part, b"ab").unwrap();
        assert_eq!(models.resume(w, &part, &path, &cancel).await.unwrap(), 2);
        fs::write(&part, b"bad").unwrap();
        assert_eq!(models.resume(w, &part, &path, &cancel).await.unwrap(), 0);
        assert!(!path.exists() && !part.exists());

        fs::write(&part, b"abc").unwrap();
        cancel.store(true, Ordering::Release);
        assert!(models.resume(w, &part, &path, &cancel).await.is_err());
        assert!(part.exists() && !path.exists());
        cancel.store(false, Ordering::Release);
        assert_eq!(
            models.resume(w, &part, &path, &cancel).await.unwrap(),
            w.bytes
        );
        assert_eq!(fs::read(path).unwrap(), b"abc");
        assert!(!part.exists());
    }

    /// A folder with one complete three-byte model and one unfinished download.
    fn movable(root: &Path) -> (Models, [Weight; 2], PathBuf, PathBuf) {
        let models = Models::new(root.join("old")).unwrap();
        let old = models.dir.lock().unwrap().clone();
        let weights = [
            Weight {
                bytes: 3,
                hash: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
                earlier: None,
                ..WEIGHTS[0]
            },
            Weight {
                earlier: None,
                ..WEIGHTS[1]
            },
        ];
        let (full, part) = (
            weights[0].file.into(),
            weights[1].partial(weights[1].file.as_ref()),
        );
        fs::write(old.join(&full), b"abc").unwrap();
        fs::write(old.join(&part), b"unfinished").unwrap();
        fs::write(old.join("notes.txt"), b"mine").unwrap();
        (models, weights, full, part)
    }

    fn names(dir: &Path) -> Vec<String> {
        let mut names: Vec<_> = fs::read_dir(dir)
            .unwrap()
            .map(|e| e.unwrap().file_name().into_string().unwrap())
            .collect();
        names.sort();
        names
    }

    #[test]
    fn moving_the_folder_keeps_the_originals_until_the_new_location_is_saved() {
        let root = tempfile::tempdir().unwrap();
        let (models, weights, full, part) = movable(root.path());
        let (old, new) = (root.path().join("old"), root.path().join("a/new"));
        let mut released = false;
        let dest = models
            .relocate(
                &weights,
                &new,
                || released = true,
                |dir| {
                    assert!(models.dir.try_lock().is_ok(), "Settings would freeze");
                    for folder in [&old, dir] {
                        assert_eq!(fs::read(folder.join(&full)).unwrap(), b"abc");
                        assert_eq!(fs::read(folder.join(&part)).unwrap(), b"unfinished");
                    }
                    Ok(())
                },
            )
            .unwrap();
        assert!(released);
        assert_eq!(dest, new.canonicalize().unwrap());
        assert_eq!(*models.dir.lock().unwrap(), dest);
        // Only the app's own files move.
        assert_eq!(names(&old), ["notes.txt"]);
        assert_eq!(names(&new).len(), 2);

        let again = models.relocate(
            &weights,
            &new,
            || panic!("nothing to unload"),
            |_| panic!("nothing to save"),
        );
        assert_eq!(again.unwrap(), dest);
        assert_eq!(names(&new).len(), 2);
    }

    #[test]
    fn a_failed_move_leaves_the_old_folder_in_use_and_nothing_behind() {
        let root = tempfile::tempdir().unwrap();
        let (models, weights, full, part) = movable(root.path());
        let (old, new) = (root.path().join("old"), root.path().join("new"));
        let before = names(&old);
        let unchanged = |left: &[&str]| {
            assert_eq!(names(&old), before);
            assert_eq!(*models.dir.lock().unwrap(), old);
            assert_eq!(names(&new), left);
        };
        let attempt = |save: Result<(), String>| {
            models
                .relocate(&weights, &new, || (), |_| save)
                .unwrap_err()
        };

        assert_eq!(attempt(Err("disk full".into())), "disk full");
        unchanged(&[]);

        // The unfinished download is found after the complete model was copied.
        let taken = part.to_str().unwrap();
        fs::write(new.join(taken), b"someone else's").unwrap();
        assert!(attempt(Ok(())).contains(taken));
        unchanged(&[taken]);
        assert_eq!(fs::read(new.join(taken)).unwrap(), b"someone else's");
        fs::remove_file(new.join(taken)).unwrap();

        fs::write(old.join(&full), b"abd").unwrap();
        assert_eq!(attempt(Ok(())), verification_error(weights[0]));
        unchanged(&[]);
    }

    #[test]
    fn a_move_waits_for_loading_and_downloads() {
        let root = tempfile::tempdir().unwrap();
        let (models, weights, ..) = movable(root.path());
        let new = root.path().join("new");
        let refused = |dest: &Path| {
            models
                .relocate(&weights, dest, || panic!("unloaded"), |_| panic!("saved"))
                .unwrap_err()
        };
        {
            let _loading = models.warming.try_read().unwrap();
            assert!(refused(&new).contains("loading"));
        }
        *models.transfer.lock().unwrap() = Some(Arc::default());
        assert!(refused(&new).contains("download"));
        *models.transfer.lock().unwrap() = None;
        assert!(refused("relative".as_ref()).contains("absolute"));
        assert!(!new.exists());
    }

    #[test]
    fn an_accepted_earlier_build_stays_installed_but_is_checked_against_its_own_hash() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("weights");
        fs::write(&path, b"abc").unwrap();
        let abc = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad";
        let w = Weight {
            bytes: 4,
            hash: "current",
            earlier: Some((3, abc)),
            ..WEIGHTS[0]
        };
        assert!(installed(&path, w).is_some());
        verify(&path, w).unwrap();
        fs::write(&path, b"abd").unwrap();
        assert!(verify(&path, w).is_err());
        fs::write(&path, b"ab").unwrap();
        assert!(installed(&path, w).is_none());
        // Its unfinished download must not be continued with different bytes.
        assert_ne!(w.partial(&path), path.with_extension("part"));
        assert_eq!(WEIGHTS[0].partial(&path), path.with_extension("part"));
        let w = WEIGHTS.iter().find(|w| w.earlier.is_some()).unwrap();
        let path = dir.path().join(w.file);
        fs::write(path.with_extension("part"), b"earlier").unwrap();
        fs::write(w.partial(&path), b"current").unwrap();
        Models::new(dir.path().into()).unwrap();
        assert!(!path.with_extension("part").exists() && w.partial(&path).exists());
    }

    #[test]
    fn partial_or_same_length_wrong_file_is_not_activated() {
        let dir = tempfile::tempdir().unwrap();
        let models = Models::new(dir.path().to_owned()).unwrap();
        let prefs = Preferences::default();
        let w = weight(&prefs.model).unwrap();
        let path = dir.path().join(w.file);
        fs::write(path.with_extension("part"), b"partial").unwrap();
        assert!(models.config(&prefs).is_err());
        fs::write(&path, b"not weights").unwrap();
        assert!(models.config(&prefs).is_err());
        assert!(verify(&path, Weight { bytes: 11, ..w }).is_err());
        assert!(models
            .delete("../profile.sqlite3", || panic!(
                "invalid ID must not unload"
            ))
            .is_err());
        models.delete(w.id, || ()).unwrap();
        assert!(!path.exists() && !path.with_extension("part").exists());
    }
}
