//! First launch only: copy what the app this one replaces has saved.
//! The old folder is only read, so the old app keeps working until it is removed.
use crate::store::message;
use rusqlite::{Connection, OpenFlags, OptionalExtension};
use serde_json::{json, Value};
use std::{
    fs, io,
    path::{Path, PathBuf},
};

/// UNTIL 0.6.0: this, `rename_locations`, and the warning about the old app on
/// Home. A debug build needs the rest.
const SAYIT_LOCAL: &str = "io.github.samuelhe52.sayit";
const OFFHAND: &str = "io.github.samuelhe52.offhand";
/// Debug builds of this app, which work on a copy of the real profile.
const DEV: &str = "io.github.samuelhe52.offhand.dev";
const PROFILE: &str = "profile.sqlite3";

fn copy_folder(from: &Path, to: &Path) -> io::Result<()> {
    if !from.is_dir() {
        return Ok(());
    }
    fs::create_dir_all(to)?;
    for entry in fs::read_dir(from)? {
        let entry = entry?;
        let target = to.join(entry.file_name());
        let kind = entry.file_type()?;
        if kind.is_dir() {
            copy_folder(&entry.path(), &target)?;
        } else if kind.is_file() && !target.exists() {
            // On APFS this shares the blocks, so a model takes no extra space. A
            // partial copy must not look finished after a crash.
            let staged = to.join(".copying");
            let copied = fs::copy(entry.path(), &staged).and_then(|_| fs::rename(&staged, target));
            if copied.is_err() {
                let _ = fs::remove_file(&staged);
            }
            copied?;
        }
    }
    Ok(())
}

fn read(db: &Connection, name: &str) -> Result<Value, String> {
    let saved: Option<String> = db
        .query_row("SELECT data FROM kv WHERE name=?1", [name], |row| {
            row.get(0)
        })
        .optional()
        .map_err(message)?;
    Ok(saved
        .and_then(|data| serde_json::from_str(&data).ok())
        .unwrap_or_default())
}

/// The identifier and name of the app that the profile in `dir` starts from.
pub fn previous(dir: &Path) -> (&'static str, &'static str) {
    if dir.ends_with(DEV) {
        (OFFHAND, "Offhand")
    } else {
        (SAYIT_LOCAL, "SayIt Local")
    }
}

/// Offhand stays in use beside a debug build. Backups from both would land in
/// one folder, where each deletes the other's once there are enough.
fn pause_backups(profile: &Path) -> Result<(), String> {
    let db = Connection::open(profile).map_err(message)?;
    let mut settings = read(&db, "settings")?;
    if settings["webdav.enabled"] == true {
        settings["webdav.enabled"] = json!(false);
        db.execute(
            "UPDATE kv SET data=?1 WHERE name='settings'",
            [settings.to_string()],
        )
        .map_err(message)?;
    }
    Ok(())
}

/// Two saved locations contain the old name. Kept as they are, this app would
/// download models into the old folder, and scheduled backups would stop.
fn rename_locations(profile: &Path, old: &Path) -> Result<(), String> {
    let db = Connection::open(profile).map_err(message)?;
    let root: Option<PathBuf> =
        serde_json::from_value(read(&db, "model_root")?).map_err(message)?;
    let inside = |dir: PathBuf| {
        dir.starts_with(old) || fs::canonicalize(old).is_ok_and(|old| dir.starts_with(old))
    };
    if root.is_some_and(inside) {
        db.execute("DELETE FROM kv WHERE name='model_root'", [])
            .map_err(message)?;
    }
    let mut settings = read(&db, "settings")?;
    // The person agreed to this server and account. Only the last folder changes.
    let folder = settings["webdav.confirmedFolder"]
        .as_str()
        .and_then(|url| url.strip_suffix("SayIt-Local/"))
        .map(|parent| format!("{parent}{}/", crate::webdav::FOLDER));
    if let Some(folder) = folder {
        settings["webdav.confirmedFolder"] = json!(folder);
        db.execute(
            "UPDATE kv SET data=?1 WHERE name='settings'",
            [settings.to_string()],
        )
        .map_err(message)?;
    }
    Ok(())
}

pub fn previous_profile(dir: &Path) -> Result<bool, String> {
    let old = dir.with_file_name(previous(dir).0);
    let source = old.join(PROFILE);
    let target = dir.join(PROFILE);
    if target.exists() || !source.is_file() {
        return Ok(false);
    }
    fs::create_dir_all(dir).map_err(message)?;
    // The old app may be running. This reads one consistent state, including changes
    // that are still in its write-ahead log.
    let staged = dir.join("profile.copying");
    match fs::remove_file(&staged) {
        Err(e) if e.kind() != io::ErrorKind::NotFound => return Err(message(e)),
        _ => {}
    }
    let db =
        Connection::open_with_flags(&source, OpenFlags::SQLITE_OPEN_READ_ONLY).map_err(message)?;
    db.busy_timeout(std::time::Duration::from_secs(5))
        .map_err(message)?;
    db.execute(
        "VACUUM INTO ?1",
        [staged.to_str().ok_or("Unsupported folder name")?],
    )
    .map_err(message)?;
    drop(db);
    // It holds API keys and transcripts, so keep it as private as the original.
    let access = fs::metadata(&source).map_err(message)?.permissions();
    fs::set_permissions(&staged, access).map_err(message)?;
    rename_locations(&staged, &old)?;
    if dir.ends_with(DEV) {
        pause_backups(&staged)?;
    }
    // Without these files the profile still works: a model can be downloaded again.
    // They come second, so that a large model cannot take the space the profile needs.
    for name in ["Restored recordings", "models"] {
        if let Err(e) = copy_folder(&old.join(name), &dir.join(name)) {
            eprintln!("{name} could not be copied: {e}");
        }
    }
    // The profile goes last: until it exists, the next launch starts the copy again.
    fs::rename(&staged, &target).map_err(message)?;
    Ok(true)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::store::Store;

    #[test]
    fn a_model_that_cannot_be_copied_does_not_stop_the_profile() {
        let root = tempfile::tempdir().unwrap();
        let old = root.path().join(SAYIT_LOCAL);
        let new = root.path().join(OFFHAND);
        drop(Store::open(&old).unwrap());
        fs::create_dir_all(old.join("models")).unwrap();
        fs::write(old.join("models/a.gguf"), b"weights").unwrap();
        // A folder with the temporary name makes the copy fail.
        fs::create_dir_all(new.join("models/.copying")).unwrap();
        assert!(previous_profile(&new).unwrap());
        assert!(new.join(PROFILE).is_file());
        assert!(!new.join("models/a.gguf").exists());
    }

    #[test]
    fn a_debug_build_starts_from_offhand_without_its_scheduled_backups() {
        let root = tempfile::tempdir().unwrap();
        let (old, new) = (root.path().join(OFFHAND), root.path().join(DEV));
        let running = Store::open(&old).unwrap();
        let folder = "https://dav.example/me/Offhand/";
        running
            .set(
                "settings",
                &json!({"theme":"dark","webdav.enabled":true,"webdav.confirmedFolder":folder}),
            )
            .unwrap();
        assert!(previous_profile(&new).unwrap());
        let copied = Store::open(&new).unwrap().prefs().unwrap();
        assert_eq!(copied.theme, "dark");
        assert_eq!(copied.text("webdav.confirmedFolder"), folder);
        assert_eq!(copied.extra["webdav.enabled"], false);
        assert_eq!(running.prefs().unwrap().extra["webdav.enabled"], true);
    }

    #[test]
    fn the_first_launch_copies_the_old_profile_and_leaves_it_alone() {
        let root = tempfile::tempdir().unwrap();
        let old = root.path().join(SAYIT_LOCAL);
        let new = root.path().join(OFFHAND);
        assert!(!previous_profile(&new).unwrap());
        assert!(!new.exists());

        // The old app is still open, so its latest change is only in the log file.
        let running = Store::open(&old).unwrap();
        running
            .set(
                "settings",
                &json!({"theme":"dark","activePresetId":"intent",
                    "webdav.confirmedFolder":"https://dav.example/me/SayIt-Local/"}),
            )
            .unwrap();
        running.set("model_root", &old.join("models")).unwrap();
        fs::create_dir_all(old.join("models")).unwrap();
        fs::write(old.join("models/a.gguf"), b"weights").unwrap();
        fs::create_dir_all(old.join("Restored recordings/Clips-1")).unwrap();
        fs::write(old.join("Restored recordings/Clips-1/a.wav"), b"wav").unwrap();
        #[cfg(unix)]
        let private = {
            use std::os::unix::fs::PermissionsExt;
            let private = fs::Permissions::from_mode(0o600);
            fs::set_permissions(old.join(PROFILE), private.clone()).unwrap();
            private
        };
        // An earlier attempt stopped part way.
        fs::create_dir_all(new.join("models")).unwrap();
        fs::write(new.join("models/.copying"), b"wei").unwrap();
        fs::write(new.join("profile.copying"), b"part").unwrap();

        assert!(previous_profile(&new).unwrap());
        assert_eq!(fs::read(new.join("models/a.gguf")).unwrap(), b"weights");
        assert!(new.join("Restored recordings/Clips-1/a.wav").is_file());
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let copied = fs::metadata(new.join(PROFILE)).unwrap().permissions();
            assert_eq!(copied.mode() & 0o777, private.mode());
        }
        assert!(!new.join("models/.copying").exists() && !new.join("profile.copying").exists());
        let moved = Store::open(&new).unwrap();
        assert_eq!(moved.prefs().unwrap().theme, "dark");
        assert_eq!(moved.prefs().unwrap().text("activePresetId"), "clean");
        assert_eq!(
            moved.prefs().unwrap().text("webdav.confirmedFolder"),
            "https://dav.example/me/Offhand/"
        );
        assert_eq!(moved.get::<Option<PathBuf>>("model_root").unwrap(), None);
        let vacuum: i64 = moved
            .lock()
            .query_row("PRAGMA auto_vacuum", [], |row| row.get(0))
            .unwrap();
        assert_eq!(vacuum, 2, "deleted recordings must still give space back");

        assert!(running
            .get::<Option<PathBuf>>("model_root")
            .unwrap()
            .is_some());
        // The old profile is untouched, and later launches never copy again.
        assert_eq!(running.prefs().unwrap().text("activePresetId"), "intent");
        moved.set("settings", &json!({"theme":"light"})).unwrap();
        assert!(!previous_profile(&new).unwrap());
        assert_eq!(moved.prefs().unwrap().theme, "light");
    }
}
