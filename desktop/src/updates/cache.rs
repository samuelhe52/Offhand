use super::{trusted, Staged};
use std::{
    fs::{self, File},
    io::{self, Write},
    path::{Path, PathBuf},
};
use tauri_plugin_updater::{Update, Updater};

const MAX_MANIFEST: u64 = 4 << 20;
const MAX_ARTIFACT: u64 = 1 << 30;

pub(super) struct Cache {
    pub(super) manifest: PathBuf,
    pub(super) artifact: PathBuf,
}

impl Cache {
    pub(super) fn new(data: &Path) -> Self {
        Self {
            manifest: data.join("pending-update.json"),
            artifact: data.join("pending-update.bin"),
        }
    }

    // Write a newer release in a second slot. Until both files are committed
    // the first remains available, including for an install while downloading.
    fn alternate(data: &Path) -> Self {
        Self {
            manifest: data.join("pending-update-next.json"),
            artifact: data.join("pending-update-next.bin"),
        }
    }

    pub(super) fn next(data: &Path, pending: Option<&Staged>) -> Self {
        if pending.is_some_and(|p| p.cache.artifact.ends_with("pending-update.bin")) {
            Self::alternate(data)
        } else {
            Self::new(data)
        }
    }

    pub(super) fn latest(data: &Path, updater: &Updater, identifier: &str) -> Option<Staged> {
        let mut latest: Option<Staged> = None;
        for cache in [Self::new(data), Self::alternate(data)] {
            let Some((update, bytes)) = cache.restore(updater) else {
                continue;
            };
            if latest.as_ref().is_some_and(|previous| {
                !previous.older_than(&update.version).expect("plugin versions are semver")
            }) {
                cache.clear();
                continue;
            }
            let Ok(candidate) = Staged::validated(update, cache, &bytes, identifier) else {
                continue;
            };
            if let Some(previous) = latest.replace(candidate) {
                previous.cache.clear();
            }
        }
        latest
    }

    pub(super) fn clear(&self) {
        let _ = fs::remove_file(&self.manifest);
        let _ = fs::remove_file(&self.artifact);
    }

    // The single updater writes an empty slot. The manifest commits a fully
    // flushed artifact; a crash before that leaves nothing eligible to install.
    pub(super) fn save(&self, manifest: &serde_json::Value, bytes: &[u8]) -> io::Result<()> {
        let json = serde_json::to_vec(manifest)?;
        if json.len() as u64 > MAX_MANIFEST || bytes.len() as u64 > MAX_ARTIFACT {
            return Err(io::Error::other("Update exceeds cache limit"));
        }
        let result = write_new(&self.artifact, bytes).and_then(|_| write_new(&self.manifest, &json));
        if result.is_err() {
            self.clear();
        }
        result
    }

    pub(super) fn read_artifact(&self) -> io::Result<Vec<u8>> {
        read(&self.artifact, MAX_ARTIFACT)
    }

    pub(super) fn restore(&self, updater: &Updater) -> Option<(Update, Vec<u8>)> {
        let update = self.verified(updater);
        if update.is_none() {
            self.clear();
        }
        update
    }

    fn verified(&self, updater: &Updater) -> Option<(Update, Vec<u8>)> {
        let json = read(&self.manifest, MAX_MANIFEST).ok()?;
        // Re-select this platform and compare against the running version.
        // restore_update also requires the signature to bind the version.
        let update = updater.restore_update(serde_json::from_slice(&json).ok()?).ok()??;
        if !trusted(&update.download_url) {
            return None;
        }
        let bytes = self.read_artifact().ok()?;
        update.verify(&bytes).ok()?;
        Some((update, bytes))
    }
}

fn write_new(path: &Path, bytes: &[u8]) -> io::Result<()> {
    let mut file = File::create_new(path)?;
    file.write_all(bytes)?;
    file.sync_all()
}

fn read(path: &Path, limit: u64) -> io::Result<Vec<u8>> {
    let metadata = fs::symlink_metadata(path)?;
    if !metadata.is_file() || metadata.len() > limit {
        return Err(io::Error::other("Invalid pending update file"));
    }
    fs::read(path)
}
