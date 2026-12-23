//! First launch only: copy what this app saved under its previous name, SayIt Local.
//! The old folder is only read, so the old app keeps working until it is removed.
use crate::store::message;
use rusqlite::{Connection, OpenFlags};
use std::{fs, io, path::Path};

const PREVIOUS: &str = "io.github.samuelhe52.sayit";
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
            fs::copy(entry.path(), &staged)?;
            fs::rename(staged, target)?;
        }
    }
    Ok(())
}

pub fn previous_profile(dir: &Path) -> Result<bool, String> {
    let old = dir.with_file_name(PREVIOUS);
    let source = old.join(PROFILE);
    let target = dir.join(PROFILE);
    if target.exists() || !source.is_file() {
        return Ok(false);
    }
    fs::create_dir_all(dir).map_err(message)?;
    // Without its files the profile still works: a model can be downloaded again.
    let files = ["models", "Restored recordings"]
        .into_iter()
        .try_for_each(|name| copy_folder(&old.join(name), &dir.join(name)));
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
    // The profile goes last: until it exists, the next launch starts the copy again.
    fs::rename(&staged, &target).map_err(message)?;
    if let Err(e) = files {
        eprintln!("Some files could not be copied: {e}");
    }
    Ok(true)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::store::Store;
    use serde_json::json;

    #[test]
    fn the_first_launch_copies_the_old_profile_and_leaves_it_alone() {
        let root = tempfile::tempdir().unwrap();
        let old = root.path().join(PREVIOUS);
        let new = root.path().join("io.github.samuelhe52.offhand");
        assert!(!previous_profile(&new).unwrap());
        assert!(!new.exists());

        // The old app is still open, so its latest change is only in the log file.
        let running = Store::open(&old).unwrap();
        running
            .set(
                "settings",
                &json!({"theme":"dark","activePresetId":"intent"}),
            )
            .unwrap();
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
        assert_eq!(moved.prefs().unwrap().text("activePresetId", ""), "clean");
        let vacuum: i64 = moved
            .lock()
            .query_row("PRAGMA auto_vacuum", [], |row| row.get(0))
            .unwrap();
        assert_eq!(vacuum, 2, "deleted recordings must still give space back");

        // The old profile is untouched, and later launches never copy again.
        assert_eq!(
            running.prefs().unwrap().text("activePresetId", ""),
            "intent"
        );
        moved.set("settings", &json!({"theme":"light"})).unwrap();
        assert!(!previous_profile(&new).unwrap());
        assert_eq!(moved.prefs().unwrap().theme, "light");
    }
}
