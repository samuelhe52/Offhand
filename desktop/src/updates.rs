//! Speech profiles never supply release URLs or publisher keys.
mod cache;

use crate::{main_only, store::message, State};
use cache::Cache;
use semver::Version;
use serde::Serialize;
use std::{
    sync::{Arc, Mutex},
    time::Duration,
};
use tauri::{AppHandle, Emitter, Manager, WebviewWindow};
use tauri_plugin_updater::{Update, UpdaterExt};
use tokio::sync::{OwnedMutexGuard, OwnedRwLockWriteGuard, RwLock};

const KEY: Option<&str> = option_env!("SAYIT_UPDATE_PUBLIC_KEY");
const TIMEOUT: Duration = Duration::from_secs(180);
const BUSY: &str = "Finish dictation and file transfers first. / 请先完成听写和文件传输。";

#[derive(Clone, Serialize)]
pub struct Status {
    phase: &'static str,
    version: String,
    notes: String,
    percent: u8,
    checking: bool,
    detail: String,
}
impl Status {
    fn new(phase: &'static str) -> Self {
        Self {
            phase,
            version: String::new(),
            notes: String::new(),
            percent: 0,
            checking: false,
            detail: String::new(),
        }
    }
}
struct Staged {
    update: Update,
    cache: Cache,
}
impl Staged {
    fn older_than(&self, candidate: &str) -> Result<bool, String> {
        Ok(Version::parse(candidate).map_err(message)?
            > Version::parse(&self.update.version).map_err(message)?)
    }

    // Both download() and cache restoration authenticate these bytes and
    // their signed version first. Don't replace a fallback until the native
    // bundle has also passed validation. install() rechecks the same signature.
    fn validated(
        update: Update,
        cache: Cache,
        _bytes: &[u8],
        _identifier: &str,
    ) -> std::io::Result<Self> {
        #[cfg(target_os = "macos")]
        {
            use std::io::ErrorKind;
            let exe = tauri::utils::platform::current_exe()?;
            verify_candidate(_bytes, _identifier, &exe).inspect_err(|err| {
                if matches!(
                    err.kind(),
                    ErrorKind::InvalidData | ErrorKind::InvalidInput | ErrorKind::UnexpectedEof
                ) {
                    cache.clear();
                }
            })?;
        }
        Ok(Self { update, cache })
    }
}
struct Release {
    status: Status,
    staged: Option<Staged>,
}
impl Release {
    fn begin_check(&mut self) -> bool {
        if self.status.checking
            || !matches!(self.status.phase, "idle" | "latest" | "error" | "install_error" | "ready")
        {
            return false;
        }
        if self.staged.is_none() {
            self.status = Status::new("checking");
        }
        self.status.checking = true;
        true
    }

    fn ready(&mut self, staged: Staged) {
        if self.status.phase != "downloading" {
            self.status.version.clone_from(&staged.update.version);
            self.status.notes = staged.update.body.clone().unwrap_or_default();
        }
        self.status.phase = "ready";
        self.status.percent = 100;
        if let Some(previous) = self.staged.replace(staged) {
            previous.cache.clear();
        }
    }

    fn wants(&self, version: &str) -> Result<bool, String> {
        match &self.staged {
            Some(pending) => pending.older_than(version),
            None => Ok(self.status.phase == "checking"),
        }
    }

    fn finish_check(&mut self, result: Result<Option<Staged>, String>) {
        self.status.checking = false;
        // A user may have started installing the fallback while we waited
        // for the feed. Never overwrite the install result with check state.
        if !matches!(self.status.phase, "ready" | "checking" | "downloading") {
            return;
        }
        match result {
            Ok(Some(staged)) => self.ready(staged),
            _ if self.staged.is_some() => (),
            Ok(None) => self.status = Status::new("latest"),
            Err(_) => self.status = Status::new("error"),
        }
    }

    fn prevent_exit(&mut self, start: impl FnOnce(&mut Self) -> Result<(), String>) -> bool {
        match self.status.phase {
            "installing" => true,
            "ready" => start(self).is_ok(),
            _ => false,
        }
    }

    fn finish_install(&mut self, result: Result<(), String>) -> bool {
        if let Err(detail) = result {
            self.status.phase = "install_error";
            self.status.detail = detail;
            return false;
        }
        self.status.phase = "latest";
        true
    }
}
struct Channel(Mutex<Release>);

#[cfg(target_os = "macos")]
fn fork_bundle(exe: &std::path::Path) -> Option<std::path::PathBuf> {
    // The plugin falls back to replacing the executable's parent directory
    // outside a bundle. Check its actual destination, not just an .app ancestor.
    let target = tauri_plugin_updater::extract_path_from_executable(exe).ok()?;
    (target.ends_with("SayIt Local.app")
        && !target.iter().any(|part| part == "AppTranslocation")
        && exe.parent()? == target.join("Contents/MacOS"))
        .then_some(target)
}

#[cfg(target_os = "macos")]
fn valid_bundle(exe: &std::path::Path, identifier: &str) -> bool {
    let Some(target) = fork_bundle(exe) else {
        return false;
    };
    if !exe.is_file() || !exe.canonicalize().is_ok_and(|path| path == exe) {
        return false;
    }
    let Ok(output) = std::process::Command::new("/usr/bin/plutil")
        .args(["-convert", "json", "-o", "-"])
        .arg(target.join("Contents/Info.plist"))
        .output()
    else {
        return false;
    };
    output.status.success()
        && serde_json::from_slice::<serde_json::Value>(&output.stdout).is_ok_and(|info| {
            info["CFBundleIdentifier"] == identifier
                && info["CFBundleExecutable"]
                    .as_str()
                    .is_some_and(|name| exe.file_name() == Some(name.as_ref()))
        })
}

#[cfg(target_os = "macos")]
fn verify_candidate(bytes: &[u8], identifier: &str, exe: &std::path::Path) -> std::io::Result<()> {
    use std::io::{Error, ErrorKind};

    let invalid = |detail| Error::new(ErrorKind::InvalidData, detail);
    let temp = tempfile::tempdir()?;
    let root = temp.path().canonicalize()?;
    let bundle = root.join("SayIt Local.app");
    let mut archive = tar::Archive::new(flate2::read::GzDecoder::new(bytes));
    for entry in archive.entries()? {
        let mut entry = entry.map_err(|err| invalid(message(err)))?;
        // Tauri drops the first path component on install. Verify exactly
        // one such bundle, never a sibling or an entry outside the temp dir.
        if !entry.path()?.starts_with("SayIt Local.app") || !entry.unpack_in(&root)? {
            return Err(invalid("Unexpected update archive layout".into()));
        }
    }
    let binary = bundle
        .join("Contents/MacOS")
        .join(exe.file_name().ok_or_else(|| invalid("Missing executable".into()))?);
    if !valid_bundle(&binary, identifier) {
        return Err(invalid("The update does not contain a SayIt Local app bundle".into()));
    }
    let check = std::process::Command::new("/usr/bin/codesign")
        .args(["--verify", "--deep", "--strict"])
        .arg(&bundle)
        .output()?;
    if !check.status.success() {
        return Err(invalid(format!("codesign: {}", String::from_utf8_lossy(&check.stderr).trim())));
    }
    Ok(())
}

fn publish(app: &AppHandle, release: &Release) {
    let _ = app.emit_to("main", "update-status", &release.status);
}

pub(crate) fn refresh_tray(app: &AppHandle) {
    let Some(tray) = app.tray_by_id("sayit") else {
        return;
    };
    let Ok(prefs) = app.state::<State>().core.store.prefs() else {
        return;
    };
    let zh = crate::chinese(&prefs.locale);
    let Ok(menu) = crate::tray_menu(app, zh) else {
        return;
    };
    // Never hold the channel lock while making native menu calls.
    let version = app.state::<Channel>().0.lock().unwrap().staged.as_ref()
        .map(|staged| staged.update.version.clone());
    if let Some(version) = version {
        let label = if zh {
            format!("SayIt Local v{version} 已就绪，查看更新")
        } else {
            format!("SayIt Local v{version} ready — View update")
        };
        if let Ok(item) = tauri::menu::MenuItem::with_id(
            app, "update-about", &label, true, None::<&str>,
        ) {
            let _ = menu.prepend(&item);
        }
        let _ = tray.set_tooltip(Some(label));
    } else {
        let _ = tray.set_tooltip(Some("SayIt Local"));
    }
    let _ = tray.set_menu(Some(menu));
}

fn trusted(url: &reqwest::Url) -> bool {
    url.origin().ascii_serialization() == "https://github.com"
        && url
            .path()
            .starts_with("/samuelhe52/SayIt/releases/download/")
        && url.username().is_empty()
        && url.password().is_none()
}

async fn fetch(app: &AppHandle, key: &str) -> Result<Option<Staged>, String> {
    let data = app.path().app_local_data_dir().map_err(message)?;
    let channel = app.state::<Channel>();
    let builder = app.updater_builder().pubkey(key).timeout(TIMEOUT);
    // The plugin calls this *before* ShellExecuteW. Override its destructive
    // default: the running app must stay usable on launch failure. Neither
    // launch nor process exit confirms installation; prune on next startup.
    #[cfg(windows)]
    let builder = builder.on_before_exit(|| {});
    let updater = builder.build().map_err(message)?;
    let restore = channel.0.lock().unwrap().status.phase == "checking";
    let (updater, data) = if restore {
        let handle = app.clone();
        let (updater, data, pending) = tauri::async_runtime::spawn_blocking(move || {
            let pending = Cache::latest(&data, &updater, &handle.config().identifier);
            (updater, data, pending)
        })
        .await
        .map_err(message)?;
        if let Some(staged) = pending {
            let mut release = channel.0.lock().unwrap();
            release.ready(staged);
            publish(app, &release);
            drop(release);
            refresh_tray(app);
        }
        (updater, data)
    } else {
        (updater, data)
    };
    let Some(mut update) = updater.check().await.map_err(message)? else {
        return Ok(None);
    };
    if !trusted(&update.download_url) {
        return Err("Unexpected release URL".into());
    }
    let (cache, progress) = {
        let mut release = channel.0.lock().unwrap();
        if !release.wants(&update.version)? {
            return Ok(None);
        }
        // Keep the older verified update installable throughout the refresh.
        let progress = release.staged.is_none();
        if progress {
            release.status.phase = "downloading";
            release.status.version.clone_from(&update.version);
            release.status.notes = update.body.clone().unwrap_or_default();
            publish(app, &release);
        }
        (Cache::next(&data, release.staged.as_ref()), progress)
    };
    let mut n = 0u64;
    // In updater 2.14 the builder's timeout applies to the feed only.
    update.timeout = Some(TIMEOUT);
    let bytes = update
        .download(
            |count, total| {
                if !progress {
                    return;
                }
                n += count as u64;
                if let Some(total) = total.filter(|&t| t > 0) {
                    let percent = (n * 100 / total).min(99) as u8;
                    let mut release = channel.0.lock().unwrap();
                    if percent != release.status.percent {
                        release.status.percent = percent;
                        publish(app, &release);
                    }
                }
            },
            || {},
        )
        .await
        .map_err(message)?;
    let handle = app.clone();
    tauri::async_runtime::spawn_blocking(move || {
        let staged = Staged::validated(update, cache, &bytes, &handle.config().identifier)
            .map_err(message)?;
        staged.cache.save(&staged.update.raw_json, &bytes).map_err(message)?;
        Ok(Some(staged))
    })
    .await
    .map_err(message)?
}
async fn check(app: AppHandle, manual: bool) {
    let Some(key) = KEY.map(str::trim).filter(|s| !s.is_empty()) else {
        return;
    };
    let channel = app.state::<Channel>();
    {
        let mut release = channel.0.lock().unwrap();
        if (!manual && release.status.phase == "install_error") || !release.begin_check() {
            return;
        }
        publish(&app, &release);
    }
    let result = fetch(&app, key).await;
    let downloaded = matches!(result, Ok(Some(_)));
    let mut release = channel.0.lock().unwrap();
    release.finish_check(result);
    publish(&app, &release);
    drop(release);
    if downloaded {
        refresh_tray(&app);
    }
}
pub fn setup(app: &AppHandle) {
    let enabled = KEY.is_some_and(|k| !k.trim().is_empty());
    #[cfg(target_os = "macos")]
    let enabled = enabled
        && tauri::utils::platform::current_exe().is_ok_and(|exe| fork_bundle(&exe).is_some());
    app.manage(Channel(Mutex::new(Release {
        status: Status::new(if enabled { "idle" } else { "manual" }),
        staged: None,
    })));
    if enabled {
        let app = app.clone();
        tauri::async_runtime::spawn(async move {
            loop {
                check(app.clone(), false).await;
                tokio::time::sleep(Duration::from_secs(6 * 3600)).await;
            }
        });
    }
}
fn apply(_app: &AppHandle, staged: Staged) -> Result<(), String> {
    let bytes = staged.cache.read_artifact().map_err(message)?;
    #[cfg(target_os = "macos")]
    {
        // Use the same startup path as the plugin and recheck the on-disk
        // identity now: the bundle may have moved since the download.
        let exe = tauri::utils::platform::current_exe().map_err(message)?;
        if !valid_bundle(&exe, &_app.config().identifier) {
            return Err("Not an installed SayIt Local bundle".into());
        }
    }
    // install() verifies these exact bytes again before extraction.
    staged
        .update
        .restart_after_install(true)
        .install(bytes)
        .map_err(message)?;
    staged.cache.clear();
    Ok(())
}

fn reserve_install(
    service: &crate::webdav::Service,
    maintenance: &Arc<RwLock<()>>,
) -> Result<(OwnedMutexGuard<()>, OwnedRwLockWriteGuard<()>), &'static str> {
    // Match the restore lock order. Network transfers hold only the DAV
    // gate, so maintenance alone cannot exclude a running upload/download.
    let dav = service.gate.clone().try_lock_owned().map_err(|_| BUSY)?;
    let write = maintenance.clone().try_write_owned().map_err(|_| BUSY)?;
    Ok((dav, write))
}

fn install(app: &AppHandle, release: &mut Release) -> Result<(), String> {
    let state = app.state::<State>();
    let guard = reserve_install(&app.state::<crate::webdav::Service>(), &state.maintenance)?;
    if state.busy.load(std::sync::atomic::Ordering::Acquire) {
        return Err(BUSY.into());
    }
    let staged = release.staged.take().ok_or("Update unavailable")?;
    release.status.phase = "installing";
    publish(app, release);
    let handle = app.clone();
    tauri::async_runtime::spawn_blocking(move || {
        let _guard = guard;
        refresh_tray(&handle);
        let result = apply(&handle, staged);
        let channel = handle.state::<Channel>();
        let mut release = channel.0.lock().unwrap();
        if release.finish_install(result) {
            drop(release);
            handle.request_restart();
        } else {
            publish(&handle, &release);
            drop(release);
            crate::reveal(&handle);
        }
    });
    Ok(())
}

pub fn on_exit(app: &AppHandle, api: tauri::ExitRequestApi) {
    let Some(channel) = app.try_state::<Channel>() else {
        return;
    };
    let mut release = channel.0.lock().unwrap();
    if release.prevent_exit(|release| install(app, release)) {
        api.prevent_exit();
    }
}

#[tauri::command]
pub async fn update_action(
    app: AppHandle,
    window: WebviewWindow,
    action: String,
) -> Result<Status, String> {
    main_only(&window)?;
    match action.as_str() {
        "check" => check(app.clone(), true).await,
        "install" => install(&app, &mut app.state::<Channel>().0.lock().unwrap())?,
        "status" => (),
        _ => return Err("Unknown update action".into()),
    }
    let status = app.state::<Channel>().0.lock().unwrap().status.clone();
    Ok(status)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    use tauri::test::{mock_builder, mock_context, noop_assets};

    const TEST_KEY: &str = include_str!("../../fixtures/update/test.key.pub");
    const OTHER_KEY: &str = include_str!("../../fixtures/update/unrelated.key.pub");
    const ARTIFACT: &[u8] = include_bytes!("../../fixtures/update/artifact");

    fn updater(key: &str) -> tauri_plugin_updater::Updater {
        let mut context = mock_context(noop_assets());
        context.config_mut().plugins.0.insert(
            "updater".into(),
            json!({
                "pubkey": key,
                "requireSignedVersion": true,
                "endpoints": ["https://example.invalid/feed"]
            }),
        );
        let app = mock_builder()
            .plugin(tauri_plugin_updater::Builder::new().build())
            .build(context)
            .unwrap();
        app.updater_builder().pubkey(key).build().unwrap()
    }

    fn manifest(version: &str) -> serde_json::Value {
        json!({
            "url": "https://github.com/samuelhe52/SayIt/releases/download/v99.1.0/app.tar.gz",
            "version": version,
            "signature": include_str!("../../fixtures/update/artifact.sig"),
            "notes": "Offline release"
        })
    }

    #[test]
    fn only_signed_newer_fork_packages_may_be_installed() {
        let load = |key: &str, v: &str| updater(key).restore_update(manifest(v)).unwrap();
        let update = load(TEST_KEY, "99.1.0").unwrap();
        assert!(trusted(&update.download_url));
        assert!(!trusted(
            &"https://github.com/crosswk/SayIt/releases/download/v99.1.0/a"
                .parse()
                .unwrap()
        ));
        assert!(!trusted(
            &"https://example.org/install.exe".parse().unwrap()
        ));
        update.verify(ARTIFACT).unwrap();
        assert!(update.verify(&ARTIFACT[1..]).is_err());
        let mut changed = ARTIFACT.to_vec();
        changed[2] ^= 1;
        assert!(update.verify(&changed).is_err());
        assert!(load(OTHER_KEY, "99.1.0").unwrap().verify(ARTIFACT).is_err());
        assert!(load(TEST_KEY, "99.1.1").unwrap().verify(ARTIFACT).is_err());
        assert!(load(TEST_KEY, "0.0.0").is_none());
    }

    #[test]
    fn pending_update_survives_restart_and_rejects_changed_bytes() {
        let dir = tempfile::tempdir().unwrap();
        Cache::new(dir.path())
            .save(&manifest("99.1.0"), ARTIFACT)
            .unwrap();

        let cache = Cache::new(dir.path());
        let updater = updater(TEST_KEY);
        let (restored, _) = cache.restore(&updater).unwrap();
        assert_eq!(restored.version, "99.1.0");
        assert_eq!(restored.body.as_deref(), Some("Offline release"));
        std::fs::write(&cache.artifact, &ARTIFACT[1..]).unwrap();
        assert!(restored.verify(&cache.read_artifact().unwrap()).is_err());
        assert!(cache.restore(&updater).is_none());
        assert!(!cache.artifact.exists() && !cache.manifest.exists());
    }

    #[test]
    fn stale_invalid_and_incomplete_cache_entries_are_pruned() {
        let dir = tempfile::tempdir().unwrap();
        let cache = Cache::new(dir.path());
        let mut foreign = manifest("99.1.0");
        foreign["url"] = json!("https://example.org/installer");
        for (key, release) in [
            (TEST_KEY, foreign),
            (TEST_KEY, manifest("0.0.0")),
            (TEST_KEY, manifest("99.1.1")),
            (OTHER_KEY, manifest("99.1.0")),
        ] {
            cache.save(&release, ARTIFACT).unwrap();
            assert!(cache.restore(&updater(key)).is_none());
            assert!(!cache.artifact.exists() && !cache.manifest.exists());
        }
        std::fs::write(&cache.artifact, ARTIFACT).unwrap();
        assert!(cache.restore(&updater(TEST_KEY)).is_none());
        assert!(!cache.artifact.exists());
    }

    #[test]
    fn cached_update_survives_offline_checks_and_rejects_older_releases() {
        let dir = tempfile::tempdir().unwrap();
        let cache = Cache::new(dir.path());
        cache.save(&manifest("99.1.0"), ARTIFACT).unwrap();
        let updater = updater(TEST_KEY);
        let mut release = Release {
            status: Status::new("idle"),
            staged: None,
        };
        let (update, _) = cache.restore(&updater).unwrap();
        release.ready(Staged { update, cache });
        assert!(release.begin_check());
        assert!(!release.begin_check());
        release.finish_check(Err("offline".into()));
        assert_eq!(release.status.phase, "ready");
        assert_eq!(release.status.version, "99.1.0");
        assert!(!release.wants("99.0.9").unwrap());
        assert!(!release.wants("99.1.0").unwrap());
        assert!(release.wants("99.10.0").unwrap());

        // A partial newer download must never displace the verified copy.
        let next = Cache::next(dir.path(), release.staged.as_ref());
        std::fs::write(&next.artifact, &ARTIFACT[1..]).unwrap();
        assert!(next.restore(&updater).is_none());
        assert!(!next.artifact.exists());
        let pending = release.staged.as_ref().unwrap();
        assert_eq!(pending.cache.restore(&updater).unwrap().0.version, "99.1.0");
    }

    #[test]
    fn repeated_quit_waits_and_only_a_successful_install_restarts() {
        let mut release = Release {
            status: Status::new("installing"),
            staged: None,
        };
        for _ in 0..2 {
            assert!(release.prevent_exit(|_| panic!("already installing")));
        }
        let error = "Previous app kept at /Applications/SayIt Local (previous version).app";
        assert!(!release.finish_install(Err(error.into())));
        assert_eq!(release.status.phase, "install_error");
        assert_eq!(release.status.detail, error);
        assert!(!release.prevent_exit(|_| panic!("install failed")));
        assert!(release.finish_install(Ok(())));
        assert!(!release.prevent_exit(|_| panic!("already installed")));
    }

    #[test]
    fn updates_and_webdav_exclude_each_other_outside_snapshot_time() {
        let service = crate::webdav::Service::default();
        let maintenance = std::sync::Arc::default();
        let transfer = service.gate.try_lock().unwrap();
        assert!(reserve_install(&service, &maintenance).is_err());
        drop(transfer);
        let install = reserve_install(&service, &maintenance).unwrap();
        assert!(service.gate.try_lock().is_err());
        assert!(maintenance.try_read().is_err());
        drop(install);
        assert!(service.gate.try_lock().is_ok());
    }

    #[cfg(target_os = "macos")]
    #[test]
    fn a_signed_non_bundle_does_not_block_a_corrected_same_version() {
        let dir = tempfile::tempdir().unwrap();
        let cache = Cache::new(dir.path());
        cache.save(&manifest("99.1.0"), ARTIFACT).unwrap();
        let updater = updater(TEST_KEY);
        // Updater signature alone must not make a rejected package ready.
        assert!(Cache::latest(dir.path(), &updater, "io.github.samuelhe52.sayit").is_none());
        assert!(!cache.artifact.exists() && !cache.manifest.exists());
    }

    #[cfg(target_os = "macos")]
    #[test]
    fn a_translocated_fork_is_manual_only() {
        let exe = std::path::Path::new(
            "/private/var/folders/t/AppTranslocation/UUID/d/SayIt Local.app/Contents/MacOS/sayit-desktop",
        );
        assert!(fork_bundle(exe).is_none());
    }

    #[cfg(target_os = "macos")]
    #[test]
    fn only_the_running_fork_bundle_can_be_replaced() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().canonicalize().unwrap();
        let contents = root.join("SayIt Local.app/Contents");
        let exe = contents.join("MacOS/sayit-desktop");
        std::fs::create_dir_all(exe.parent().unwrap()).unwrap();
        std::fs::write(&exe, b"test").unwrap();
        let id = "io.github.samuelhe52.sayit";
        assert!(!valid_bundle(&root.join("target/release/sayit-desktop"), id));
        assert!(!valid_bundle(&exe, id));
        std::fs::write(
            contents.join("Info.plist"),
            format!(
                r#"<plist version="1.0"><dict>
                <key>CFBundleIdentifier</key><string>{id}</string>
                <key>CFBundleExecutable</key><string>sayit-desktop</string>
                </dict></plist>"#
            ),
        )
        .unwrap();
        assert!(valid_bundle(&exe, id));
        assert!(!valid_bundle(&exe, "other.product"));
        let archive = flate2::write::GzEncoder::new(Vec::new(), flate2::Compression::fast());
        let mut tar = tar::Builder::new(archive);
        tar.append_dir_all("SayIt Local.app", contents.parent().unwrap()).unwrap();
        let unsigned = tar.into_inner().unwrap().finish().unwrap();
        let err = verify_candidate(&unsigned, id, &exe).unwrap_err();
        assert!(err.to_string().contains("codesign"), "{err}");
        let renamed = root.join("Other.app");
        std::fs::rename(contents.parent().unwrap(), &renamed).unwrap();
        assert!(!valid_bundle(&renamed.join("Contents/MacOS/sayit-desktop"), id));
    }
}
