//! Only a preview minted by this process can authorize a restore. The archive
//! and its contents stay native; the webview gets counts and a one-use ticket.
mod archive;
mod config;
mod export;
mod records;
mod selected;
#[cfg(test)]
mod tests;

use crate::{
    preferences::Preferences,
    store::{message, Store},
    State,
};
use rusqlite::{params, Connection, OptionalExtension};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{
    fs::{self, File},
    io::{Read, Seek, Write},
    path::{Path, PathBuf},
    sync::{atomic::Ordering, Mutex},
};
use tauri::{AppHandle, Emitter, Manager, WebviewWindow};
use tauri_plugin_opener::OpenerExt;
use uuid::Uuid;

pub use export::{write_zip, Export};

const MAX_ZIP: u64 = 16 << 30;
const MAX_JSON: u64 = 64 << 20;
const CHANGED: &str = "backup_changed";
const INVALID: &str = "invalid_backup";
const BUSY: &str = "backup_busy";
const EXPIRED: &str = "backup_expired";
const ORIGINAL: &str = "original_backup";
const FOLDER_PREFIX: &str = "Clips-";

struct Transfers {
    root: PathBuf,
    pending: Mutex<Option<Ticket>>,
}

pub fn setup(app: &AppHandle) -> Result<(), String> {
    let root = app
        .path()
        .app_local_data_dir()
        .map_err(message)?
        .join("Restored recordings");
    fs::create_dir_all(&root).map_err(message)?;
    // An abrupt exit can leave a folder between create and SQL commit. Only
    // remove directories explicitly marked unfinished and never committed.
    let state = app.state::<State>();
    for entry in fs::read_dir(&root).map_err(message)? {
        let entry = entry.map_err(message)?;
        let Some(name) = entry.file_name().to_str().map(str::to_owned) else {
            continue;
        };
        if !name.starts_with(FOLDER_PREFIX) || !entry.file_type().map_err(message)?.is_dir() {
            continue;
        }
        let marker = entry.path().join(".incomplete");
        if marker.is_file() {
            if state.core.store.get::<bool>(&folder_key(&name))? {
                fs::remove_file(marker).map_err(message)?;
            } else {
                fs::remove_dir_all(entry.path()).map_err(message)?;
            }
        }
    }
    app.manage(Transfers {
        root,
        pending: Mutex::default(),
    });
    Ok(())
}

#[cfg(test)]
#[test]
fn remote_confirmation_rejects_replacement_or_deletion_after_preview() {
    let root = tempfile::tempdir().unwrap();
    let store = Store::open(root.path()).unwrap();
    let vault = Transfers {
        root: root.path().to_owned(),
        pending: Mutex::default(),
    };
    let path = root.path().join("download.zip");
    for status in [200, 404] {
        write_zip(&store, &path, false, false).unwrap();
        let mut changed = fs::read(&path).unwrap();
        changed[0] ^= 1; // identical length, no ETag
        let source = crate::webdav::Archive::fixture(status, changed);
        let preview = stage(&vault, &store, &path, Some(source)).unwrap();
        fs::remove_file(&path).unwrap();
        let ticket = vault.take(preview["token"].as_str().unwrap()).unwrap();
        assert_eq!(ticket.verify_source(None).unwrap_err(), CHANGED);
        assert!(vault.take(preview["token"].as_str().unwrap()).is_err());
    }
}

fn folder_key(name: &str) -> String {
    format!("restored.folder.{name}")
}

// Both counters are local to this long-lived connection. total_changes
// includes cascades and in-place edits; data_version also catches other writers.
#[derive(PartialEq, Eq)]
struct Revision(u64, i64);

fn revision(db: &Connection) -> Result<Revision, String> {
    let external = db
        .query_row("PRAGMA data_version", [], |row| row.get(0))
        .map_err(message)?;
    Ok(Revision(db.total_changes(), external))
}

fn prefs(db: &Connection) -> Result<Preferences, String> {
    let value: Option<String> = db
        .query_row("SELECT data FROM kv WHERE name='settings'", [], |r| {
            r.get(0)
        })
        .optional()
        .map_err(message)?;
    value
        .map(|s| serde_json::from_str(&s).map_err(message))
        .unwrap_or_else(|| Ok(Preferences::default()))
}

enum Source {
    File(PathBuf),
    WebDav(Box<crate::webdav::Archive>),
}

struct Ticket {
    token: String,
    source: Source,
    digest: [u8; 32],
    revision: Revision,
    old: Preferences,
    next: Preferences,
    confirm_mic: bool,
    collections: records::Collections,
    recordings: archive::Recordings,
}

impl Transfers {
    fn take(&self, token: &str) -> Result<Ticket, String> {
        let mut guard = self.pending.lock().unwrap();
        if guard.as_ref().is_some_and(|ticket| ticket.token == token) {
            Ok(guard.take().unwrap())
        } else {
            Err(EXPIRED.into())
        }
    }
}

fn copy_source(path: &Path, mut destination: impl Write, limit: u64) -> Result<[u8; 32], String> {
    let meta = fs::metadata(path).map_err(message)?;
    if !meta.is_file() || meta.len() > limit || meta.len() == 0 {
        return Err(INVALID.into());
    }
    let mut input = File::open(path).map_err(message)?.take(meta.len() + 1);
    let mut hash = Sha256::new();
    let mut buffer = [0u8; 64 * 1024];
    let mut size = 0;
    loop {
        let n = input.read(&mut buffer).map_err(message)?;
        if n == 0 {
            break;
        }
        let bytes = &buffer[..n];
        hash.update(bytes);
        destination.write_all(bytes).map_err(message)?;
        size += n as u64;
    }
    if size != meta.len() {
        return Err(CHANGED.into());
    }
    Ok(hash.finalize().into())
}

fn extension(path: &Path, ext: &str) -> bool {
    path.extension()
        .and_then(|s| s.to_str())
        .is_some_and(|s| s.eq_ignore_ascii_case(ext))
}

fn stage(
    transfers: &Transfers,
    store: &Store,
    path: &Path,
    archive: Option<crate::webdav::Archive>,
) -> Result<Value, String> {
    let remote = archive.is_some();
    let zip = remote || extension(path, "zip");
    if !zip && !extension(path, "json") {
        return Err(INVALID.into());
    }
    let mut private = tempfile::tempfile_in(&transfers.root).map_err(message)?;
    let digest = copy_source(path, &mut private, if zip { MAX_ZIP } else { MAX_JSON })?;
    private.rewind().map_err(message)?;
    let (mut data, mut recordings) = archive::read(private, zip)?;
    // The original SayIt (0.2.x) used the same envelope around different settings.
    if data["appVersion"]
        .as_str()
        .and_then(|v| semver::Version::parse(v).ok())
        .is_some_and(|v| v < semver::Version::new(0, 3, 0))
    {
        return Err(ORIGINAL.into());
    }
    let kind = match (zip, data["kind"].as_str(), data["formatVersion"].as_u64()) {
        (true, Some("full"), Some(1)) => "archive",
        (false, Some("config"), Some(1)) if data.get("scope").is_none() => "settings",
        (false, Some("config"), Some(2)) if data["scope"] == "selected" => "selected",
        _ => return Err(INVALID.into()),
    };
    let (old, stamp) = {
        let db = store.lock();
        (prefs(&db)?, revision(&db)?)
    };
    let mut sections = Vec::new();
    let confirm_mic = kind != "selected"
        && data["appSettings"]["selectedMic"]
            .as_str()
            .is_some_and(|s| !s.is_empty());
    let providers = kind != "selected" && config::has_providers(&data);
    let mut next = if kind == "selected" {
        selected::merge(&old, &data["items"], &mut sections)?
    } else {
        config::restore(&old, &mut data, &mut sections)?
    };
    let shortcuts = match next.check() {
        Ok(()) => Vec::new(),
        Err(error) if kind == "selected" => return Err(error),
        Err(_) => {
            let warnings = config::reconcile_shortcuts(&old, &mut next);
            next.check()?;
            warnings
        }
    };
    let shorter_retention = ((!zip || data.get("history").is_none())
        && next.audio_retention_days >= 0
        && (old.audio_retention_days < 0 || next.audio_retention_days < old.audio_retention_days))
        .then_some(next.audio_retention_days);
    let collections = if zip {
        records::Collections::parse(&mut data, &mut recordings, &mut sections)?
    } else {
        records::Collections::default()
    };
    if sections.is_empty() && recordings.is_empty() {
        return Err(INVALID.into());
    }
    let token = Uuid::new_v4().to_string();
    let preview = json!({
        "token": token, "kind": kind, "remote": remote, "sections": sections,
        "file": if remote { None } else { path.file_name().and_then(|s| s.to_str()) },
        "exportedAt": data["exportedAt"].as_str(),
        "mic": if confirm_mic { Some(&old.selected_mic) } else { None },
        "linked": recordings.linked(), "unlinked": recordings.unlinked(),
        "hotwords": selected::active_count(&next),
        "providers": providers,
        "shortcuts": shortcuts, "shorterRetention": shorter_retention,
    });
    let ticket = Ticket {
        token,
        old,
        next,
        confirm_mic,
        collections,
        recordings,
        revision: stamp,
        digest,
        source: match archive {
            Some(remote) => Source::WebDav(Box::new(remote)),
            None => Source::File(path.to_owned()),
        },
    };
    *transfers.pending.lock().unwrap() = Some(ticket);
    Ok(preview)
}

pub fn inspect(app: &AppHandle, path: &Path) -> Result<Value, String> {
    stage(
        &app.state::<Transfers>(),
        &app.state::<State>().core.store,
        path,
        None,
    )
}

pub(crate) fn inspect_remote(
    app: &AppHandle,
    path: &Path,
    source: crate::webdav::Archive,
) -> Result<Value, String> {
    stage(
        &app.state::<Transfers>(),
        &app.state::<State>().core.store,
        path,
        Some(source),
    )
}

impl Ticket {
    fn verify_source(&self, mic: Option<&str>) -> Result<(), String> {
        if self.confirm_mic && mic != Some(&self.old.selected_mic) {
            return Err(EXPIRED.into());
        }
        let same = match &self.source {
            Source::File(path) => {
                copy_source(path, std::io::sink(), MAX_ZIP).map_err(|_| CHANGED)? == self.digest
            }
            Source::WebDav(remote) => {
                tauri::async_runtime::block_on(remote.unchanged(&self.digest))
                    .map_err(|_| CHANGED)?
            }
        };
        same.then_some(()).ok_or_else(|| CHANGED.into())
    }

    fn activate(
        &mut self,
        store: &Store,
        root: &Path,
        runtime: impl Fn(&Preferences, &Preferences) -> Result<(), String>,
    ) -> Result<Option<String>, String> {
        let mut db = store.lock();
        let tx = db
            .transaction_with_behavior(rusqlite::TransactionBehavior::Immediate)
            .map_err(message)?;
        if revision(&tx)? != self.revision {
            return Err(CHANGED.into());
        }
        self.collections.write(&tx)?;
        let dir = self.recordings.write(&tx, root)?;
        let folder = dir.as_ref().map(|dir| {
            dir.path()
                .file_name()
                .unwrap()
                .to_string_lossy()
                .into_owned()
        });
        if let Some(name) = &folder {
            tx.execute("INSERT INTO kv VALUES(?,'true')", [folder_key(name)])
                .map_err(message)?;
            // Only these restored clips are portable, not files the user adds to the folder.
            tx.execute(
                "INSERT INTO kv VALUES(?,?)",
                params![
                    format!("restored.audio.{name}"),
                    serde_json::to_string(&self.recordings.loose_names()).map_err(message)?
                ],
            )
            .map_err(message)?;
        }
        tx.execute(
            "INSERT OR REPLACE INTO kv VALUES('settings',?)",
            params![serde_json::to_string(&self.next).map_err(message)?],
        )
        .map_err(message)?;
        runtime(&self.old, &self.next)?;
        if let Err(error) = tx.commit() {
            runtime(&self.next, &self.old)?;
            return Err(message(error));
        }
        if let Some(dir) = dir {
            // If interrupted here setup() sees the committed marker and keeps it.
            let _ = fs::remove_file(dir.keep().join(".incomplete"));
        }
        Ok(folder)
    }
}

#[tauri::command]
pub async fn backup_export(
    window: WebviewWindow,
    app: AppHandle,
    path: PathBuf,
    selection: Export,
) -> Result<(), String> {
    crate::main_only(&window)?;
    let state = app.state::<State>();
    let guard = state.maintenance.clone().read_owned().await;
    let core = state.core.clone();
    tauri::async_runtime::spawn_blocking(move || {
        let _guard = guard;
        export::local(
            &core.store,
            &app.state::<Transfers>().root,
            &path,
            selection,
            |progress| {
                let _ = app.emit_to("main", "backup-export-progress", progress);
            },
        )
    })
    .await
    .map_err(message)?
}

#[tauri::command]
pub async fn backup_inspect(
    window: WebviewWindow,
    app: AppHandle,
    path: PathBuf,
) -> Result<Value, String> {
    crate::main_only(&window)?;
    tauri::async_runtime::spawn_blocking(move || inspect(&app, &path))
        .await
        .map_err(message)?
}

#[tauri::command]
pub async fn backup_cancel(
    window: WebviewWindow,
    app: AppHandle,
    token: String,
) -> Result<(), String> {
    crate::main_only(&window)?;
    tauri::async_runtime::spawn_blocking(move || {
        let _ = app.state::<Transfers>().take(&token);
    })
    .await
    .map_err(message)
}

#[tauri::command]
pub async fn backup_apply(
    window: WebviewWindow,
    app: AppHandle,
    token: String,
    mic: Option<String>,
) -> Result<Value, String> {
    crate::main_only(&window)?;
    tauri::async_runtime::spawn_blocking(move || {
        let transfers = app.state::<Transfers>();
        let mut ticket = transfers.take(&token)?;
        let state = app.state::<State>();
        // Reject stale credentials before attempting any network I/O. Keep only
        // the DAV gate during the request; activate checks the revision again.
        let dav = app.state::<crate::webdav::Service>();
        let _dav = if matches!(ticket.source, Source::WebDav(_)) {
            let guard = dav.gate.try_lock().map_err(|_| BUSY)?;
            if revision(&state.core.store.lock())? != ticket.revision {
                return Err(CHANGED.into());
            }
            Some(guard)
        } else {
            None
        };
        ticket.verify_source(mic.as_deref())?;
        let _maintenance = state
            .maintenance
            .clone()
            .try_write_owned()
            .map_err(|_| BUSY)?;
        let _settings = state.settings_lock.lock().unwrap();
        if state.busy.load(Ordering::Acquire) {
            return Err(BUSY.into());
        }
        let folder = ticket.activate(&state.core.store, &transfers.root, |old, next| {
            crate::apply_runtime(&app, old, next)
        })?;
        // Identical row IDs can now refer to different WAVs. Notify the
        // player as soon as activation commits, before refreshing settings.
        let _ = app.emit_to(
            "main",
            "history-changed",
            json!({"replaced": ticket.collections.replaces_history()}),
        );
        // The preview promises absent History is untouched, even if a shorter
        // retention preference is imported. Leave expiry to normal maintenance.
        ticket.old.audio_retention_days = ticket.next.audio_retention_days;
        crate::after_save(&app, &ticket.old, &ticket.next)?;
        Ok(json!({"folder":folder, "path":folder.as_ref().map(|name|transfers.root.join(name))}))
    })
    .await
    .map_err(message)?
}

#[tauri::command]
pub async fn backup_open_folder(
    window: WebviewWindow,
    app: AppHandle,
    folder: String,
) -> Result<(), String> {
    crate::main_only(&window)?;
    tauri::async_runtime::spawn_blocking(move || {
        if !folder.starts_with(FOLDER_PREFIX)
            || !folder
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b == b'-')
            || !app
                .state::<State>()
                .core
                .store
                .get::<bool>(&folder_key(&folder))?
        {
            return Err(INVALID.into());
        }
        let path = app.state::<Transfers>().root.join(folder);
        if !fs::symlink_metadata(&path).map_err(message)?.is_dir() {
            return Err(INVALID.into());
        }
        app.opener()
            .open_path(path.to_string_lossy().into_owned(), None::<&str>)
            .map_err(message)
    })
    .await
    .map_err(message)?
}
