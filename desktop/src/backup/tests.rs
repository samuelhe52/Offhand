use super::*;
use crate::store::{read_pcm, Record};
use tempfile::TempDir;
use zip::{write::SimpleFileOptions, CompressionMethod, ZipWriter};

const BACKUP: &str = include_str!("../../../fixtures/backup.json");
const SETTINGS: &str = include_str!("../../../fixtures/settings.json");
const SELECTED: &str = include_str!("../../../fixtures/selected.json");
const ZH: &[u8] = include_bytes!("../../../fixtures/zh.wav");
const EN: &[u8] = include_bytes!("../../../fixtures/en.wav");

struct Fixture {
    dir: TempDir,
    vault: Transfers,
    db: Store,
}

impl Fixture {
    fn new() -> Self {
        let dir = tempfile::tempdir().unwrap();
        let db = Store::open(dir.path()).unwrap();
        let vault = Transfers {
            root: dir.path().into(),
            pending: Mutex::default(),
        };
        Self { dir, vault, db }
    }
    fn path(&self, name: &str) -> PathBuf {
        self.dir.path().join(name)
    }
    fn json(&self, raw: &str) -> PathBuf {
        let path = self.path("config.json");
        fs::write(&path, raw).unwrap();
        path
    }
    fn archive(&self, manifest: &Value, files: &[(&str, &[u8])]) -> PathBuf {
        let path = self.path("data.zip");
        let mut writer = ZipWriter::new(File::create(&path).unwrap());
        let options = SimpleFileOptions::default().compression_method(CompressionMethod::Stored);
        writer.start_file("backup.json", options).unwrap();
        serde_json::to_writer(&mut writer, manifest).unwrap();
        for (name, bytes) in files {
            writer.start_file(*name, options).unwrap();
            writer.write_all(bytes).unwrap();
        }
        writer.finish().unwrap();
        path
    }
    fn preview(&self, path: &Path) -> Value {
        stage(&self.vault, &self.db, path, None).unwrap()
    }
    fn ticket(&self, preview: &Value) -> Ticket {
        self.vault.take(preview["token"].as_str().unwrap()).unwrap()
    }
    fn apply(&self, preview: &Value) -> Option<String> {
        let mut ticket = self.ticket(preview);
        ticket.verify_source(preview["mic"].as_str()).unwrap();
        ticket
            .activate(&self.db, self.dir.path(), |_, _| Ok(()))
            .unwrap()
    }
    fn seed(&self, id: &str) {
        let p = self.db.prefs().unwrap();
        let mut r = Record {
            id: id.into(),
            timestamp: 1_700_000_000_001,
            asr_text: "existing".into(),
            status: "done".into(),
            ..Record::default()
        };
        self.db.begin(&p, &mut r, &[100, 200, 300]).unwrap();
    }
}

fn backup() -> Value {
    serde_json::from_str(BACKUP).unwrap()
}

pub(crate) fn restore_history(store: &Store, zip: &Path) -> Value {
    let staging = tempfile::tempdir().unwrap();
    let vault = Transfers {
        root: staging.path().into(),
        pending: Mutex::default(),
    };
    let preview = stage(&vault, store, zip, None).unwrap();
    let mut ticket = vault.take(preview["token"].as_str().unwrap()).unwrap();
    ticket.verify_source(preview["mic"].as_str()).unwrap();
    ticket
        .activate(store, staging.path(), |_, _| Ok(()))
        .unwrap();
    preview
}

#[test]
fn pre_receipt_local_submission_survives_restore_but_not_explicit_deletion() {
    let dir = tempfile::tempdir().unwrap();
    let db = Connection::open(dir.path().join("profile.sqlite3")).unwrap();
    db.execute_batch(
        "CREATE TABLE kv(name TEXT PRIMARY KEY, data TEXT NOT NULL);
         CREATE TABLE history(id TEXT PRIMARY KEY, timestamp INTEGER NOT NULL, data TEXT NOT NULL);
         INSERT INTO kv VALUES('device',json_quote('sayit-existing'));",
    )
    .unwrap();
    let entry = json!({
        "id":"old-fork", "timestamp":1000, "asrText":"a", "llmText":"a",
        "asrCorrectionId":"f".repeat(64), "asrCorrectionSubmittedAt":2000,
        "asrCorrectedText":"b", "correctionImported":false,
        "correctionServer":"https://original.invalid/root"
    });
    db.execute(
        "INSERT INTO history VALUES('old-fork',1000,?)",
        [entry.to_string()],
    )
    .unwrap();
    drop(db);
    let store = Store::open(dir.path()).unwrap();
    let zip = dir.path().join("old.zip");
    write_zip(&store, &zip, true, false).unwrap();
    assert_eq!(restore_history(&store, &zip)["corrections"], 0);
    let restored = store.list(1, 0).unwrap().pop().unwrap();
    assert_eq!(
        restored.meta["correctionServer"],
        "https://original.invalid/root"
    );
    crate::records::remove(&store, "old-fork").unwrap();
    drop(store);
    let reopened = Store::open(dir.path()).unwrap();
    assert_eq!(restore_history(&reopened, &zip)["corrections"], 1);
    let stale = reopened.list(1, 0).unwrap().pop().unwrap();
    assert_eq!(stale.meta["correctionImported"], true);
    assert!(!stale.meta.contains_key("correctionServer"));
}

#[test]
fn retired_local_models_never_block_the_rest_of_a_restore() {
    for (model, replacement) in [
        ("sensevoice-small", "sensevoice-small-gguf"),
        ("paraformer-zh", "sensevoice-small-gguf"),
        ("qwen3-asr-0.6b", "qwen3-asr-0.6b-gguf"),
    ] {
        let f = Fixture::new();
        let mut data = backup();
        data["appSettings"]["localAsr.modelId"] = json!(model);
        let path = f.archive(&data, &[("audio/zh.wav", ZH)]);
        let preview = f.preview(&path);
        f.apply(&preview);
        assert_eq!(f.db.prefs().unwrap().model, replacement);
        assert_eq!(f.db.recording("example-01").unwrap(), ZH);
    }
}

#[test]
fn foreign_shortcuts_keep_local_bindings_without_blocking_other_imports() {
    let f = Fixture::new();
    f.db.set(
        "settings",
        &json!({
            "shortcutHandsFree":"F6", "shortcutPTT":"F7", "shortcutAsk":"F8",
            "presetShortcuts":{"intent":"F9"}
        }),
    )
    .unwrap();
    let mut data = backup();
    let unavailable = if cfg!(target_os = "macos") {
        "CapsLock"
    } else {
        "MetaRight"
    };
    let settings = &mut data["appSettings"];
    settings["shortcutHandsFree"] = json!(unavailable);
    settings["shortcutPTT"] = json!("F6");
    settings["shortcutTranslate"] = json!("F8");
    settings["shortcutToggleAi"] = json!("F10");
    settings["presetShortcuts"] = json!({"intent":unavailable, "faithful":"F11"});
    let path = f.archive(&data, &[("audio/zh.wav", ZH)]);
    let preview = f.preview(&path);
    let warnings = preview["shortcuts"].as_array().unwrap();
    for (action, kept) in [
        ("toggle", "F6"),
        ("hold", "F7"),
        ("translate", ""),
        ("preset:intent", "F9"),
    ] {
        assert!(warnings
            .iter()
            .any(|w| w["action"] == action && w["kept"] == kept));
    }
    f.apply(&preview);
    let p = f.db.prefs().unwrap();
    assert_eq!(p.shortcut_hands_free, "F6");
    assert_eq!(p.shortcut_ptt, "F7");
    assert_eq!(p.shortcut_ask, "F8");
    assert!(p.shortcut_translate.is_empty());
    assert_eq!(p.shortcut_toggle_ai, "F10");
    assert_eq!(
        p.extra["presetShortcuts"],
        json!({"intent":"F9","faithful":"F11"})
    );
    assert_eq!(f.db.recording("example-01").unwrap(), ZH);
}

#[test]
fn settings_only_restore_discloses_shorter_retention_and_defaults_paste_recovery_on() {
    let f = Fixture::new();
    f.db.set(
        "settings",
        &json!({
            "showTranscriptOnFailure":false,"audioRetentionDays":-1,
            "protectClipboard":true,"pasteMethod":"appleScript"
        }),
    )
    .unwrap();
    f.seed("existing");
    f.apply(&f.preview(&f.json(SELECTED)));
    assert!(!f.db.prefs().unwrap().show_transcript_on_failure);
    let mut legacy: Value = serde_json::from_str(SETTINGS).unwrap();
    legacy["appSettings"]["audioRetentionDays"] = json!(7);
    let preview = f.preview(&f.json(&legacy.to_string()));
    assert_eq!(preview["shorterRetention"], 7);
    f.apply(&preview);
    let restored = f.db.prefs().unwrap();
    assert!(restored.show_transcript_on_failure);
    assert!(restored.protect_clipboard);
    assert_eq!(restored.paste_method, "appleScript");
    let mut archive = backup();
    archive.as_object_mut().unwrap().remove("history");
    archive["scope"] = json!({"includeHistory":false,"includeAudio":false});
    archive["appSettings"]["audioRetentionDays"] = json!(3);
    archive["appSettings"]["showTranscriptOnFailure"] = json!(false);
    archive["appSettings"]["protectClipboard"] = json!(false);
    archive["appSettings"]["pasteMethod"] = json!("directTyping");
    let path = f.archive(&archive, &[]);
    let preview = f.preview(&path);
    assert_eq!(preview["shorterRetention"], 3);
    f.apply(&preview);
    let restored = f.db.prefs().unwrap();
    assert!(!restored.show_transcript_on_failure);
    assert!(!restored.protect_clipboard);
    assert_eq!(restored.paste_method, "directTyping");
    assert!(f.preview(&path)["shorterRetention"].is_null());
    assert_eq!(
        read_pcm(&f.db.recording("existing").unwrap()).unwrap(),
        [100, 200, 300]
    );
}

#[test]
fn invalid_paste_preferences_are_rejected_before_restore() {
    let f = Fixture::new();
    for (key, value) in [("pasteMethod", "unknown"), ("protectClipboard", "false")] {
        let mut settings: Value = serde_json::from_str(SETTINGS).unwrap();
        settings["appSettings"][key] = json!(value);
        let path = f.json(&settings.to_string());
        assert!(stage(&f.vault, &f.db, &path, None).is_err());
    }
}

#[test]
fn selective_preset_names_do_not_shadow_built_in_choices() {
    let f = Fixture::new();
    let data = json!({"kind":"config", "formatVersion":2, "scope":"selected",
    "items":{"promptPresets":[
        {"name":"Intent cleanup", "systemPrompt":"Custom English"},
        {"name":"意图整理", "systemPrompt":"自定义整理"}
    ]}});
    let path = f.json(&data.to_string());
    f.apply(&f.preview(&path));
    let p = f.db.prefs().unwrap();
    let rows = &p.extra["promptPresets"];
    assert_eq!(rows[0]["name"], "Intent cleanup (Imported)");
    assert_eq!(rows[1]["name"], "意图整理 (Imported)");
    assert_eq!(f.preview(&path)["sections"][0]["skipped"], 2);
}

#[test]
fn restoring_old_history_starts_a_new_recording_retention_window() {
    let f = Fixture::new();
    let mut data = backup();
    data["history"][0]["timestamp"] = json!(1_600_000_000_000i64);
    data["appSettings"]["audioRetentionDays"] = json!(7);
    let path = f.archive(&data, &[("audio/zh.wav", ZH)]);
    f.apply(&f.preview(&path));
    fs::remove_file(path).unwrap();
    drop(f.db);

    let reopened = Store::open(f.dir.path()).unwrap();
    reopened
        .expire(reopened.prefs().unwrap().audio_retention_days)
        .unwrap();
    let row = reopened.list(1, 0).unwrap().pop().unwrap();
    assert_eq!(row.timestamp, 1_600_000_000_000);
    assert!(row.has_audio);
    assert_eq!(reopened.recording(&row.id).unwrap(), ZH);
}

#[test]
fn selection_edit_prompt_round_trips_through_settings_and_archive() {
    let source = Fixture::new();
    let key = "contextSelectionEditPrompt";
    let prompt = "只修改选中的文字。\nKeep line breaks.";
    let mut legacy: Value = serde_json::from_str(SETTINGS).unwrap();
    legacy["appSettings"][key] = json!(prompt);
    source.apply(&source.preview(&source.json(&legacy.to_string())));
    assert_eq!(source.db.prefs().unwrap().text(key, ""), prompt);

    let settings = source.path("out.json");
    export::local(
        &source.db,
        &source.vault.root,
        &settings,
        Export::Settings,
        |_| {},
    )
    .unwrap();
    let zip = source.path("out.zip");
    write_zip(&source.db, &zip, false, false).unwrap();
    for path in [settings, zip] {
        let destination = Fixture::new();
        destination.apply(&destination.preview(&path));
        assert_eq!(destination.db.prefs().unwrap().text(key, ""), prompt);
    }
    legacy["appSettings"][key] = json!(false);
    let invalid = source.json(&legacy.to_string());
    assert!(stage(&source.vault, &source.db, &invalid, None).is_err());
    assert_eq!(source.db.prefs().unwrap().text(key, ""), prompt);
}

#[test]
fn legacy_migration_preserves_local_ownership_and_merges_only_selected_items() {
    let f = Fixture::new();
    let old = json!({"selectedMic":"native", "server.url":"https://local.invalid", "webdav.enabled":false,
        "webdav.url":"https://local.invalid/chosen", "localAsr.gpuDevice":"native-card"});
    f.db.set("settings", &old).unwrap();
    f.db.set("correction-consent", &json!("approved")).unwrap();
    let mut data = backup();
    let s = &mut data["appSettings"];
    s["server.url"] = json!("https://different.invalid");
    s["webdav.enabled"] = json!(true);
    s["pendingUpdate"] = json!({"filePath":"bad"});
    s["localAsr.gpuDevice"] = json!("other-card");
    s["cloudAi.provider"] = json!("openai_compat");
    s["cloudAi.apiKey"] = json!("example-key");
    s["cloudAi.apiUrl"] = json!("https://my-provider.invalid/v1");
    s["cloudAi.model"] = json!("example-model");
    data["history"][0]["correctionServer"] = json!("old");
    data["history"][0]["correctionImported"] = json!(false);
    data["feedbackQueue"] =
        json!([{"id":"private", "status":"pending_backend", "deviceId":"foreign"}]);
    let file = f.archive(&data, &[("audio/zh.wav", ZH)]);
    let preview = f.preview(&file);
    assert_eq!(preview["mic"], "native");
    assert_eq!(preview["linked"], 1);
    let first = f.ticket(&preview);
    assert!(first.verify_source(None).is_err());
    assert!(first.verify_source(Some("legacy-browser-handle")).is_err());
    f.apply(&f.preview(&file));
    fs::remove_file(file).unwrap();
    let prefs = f.db.prefs().unwrap();
    assert_eq!(prefs.idle, Some(1800));
    assert_eq!(prefs.selected_mic, "native");
    assert_eq!(prefs.device, "native-card");
    for key in ["server.url", "webdav.url", "webdav.enabled"] {
        assert_eq!(prefs.extra[key], old[key]);
    }
    for key in ["pendingUpdate", "asrCorrectionConsentVersion"] {
        assert!(!prefs.extra.contains_key(key));
    }
    assert!(f.db.get::<Value>("correction-consent").unwrap().is_null());
    let provider = &prefs.extra["cloudAi.profiles"][0];
    assert_eq!(provider["id"], prefs.extra["cloudAi.activeProfileId"]);
    assert_eq!(provider["apiKey"], "example-key");
    assert_eq!(provider["apiUrl"], "https://my-provider.invalid/v1");
    let entry = f.db.list(1, 0).unwrap().pop().unwrap();
    assert_eq!(entry.meta["correctionImported"], true);
    assert!(
        !entry.meta.contains_key("correctionServer") && !entry.meta.contains_key("audioFilePath")
    );
    assert_eq!(f.db.recording(&entry.id).unwrap(), ZH);
    assert!(f.db.get::<Value>("feedbackQueue").unwrap().is_null());
    let pending = f.db.get::<Value>("archived.feedbackQueue").unwrap();
    assert_eq!(pending[0]["id"], "private");
    assert!(pending[0].get("deviceId").is_none());
    let preview = f.preview(&f.json(SELECTED));
    assert_eq!(preview["sections"][0]["updated"], 1);
    assert_eq!(preview["sections"][2]["added"], 1);
    f.apply(&preview);
    let p = f.db.prefs().unwrap();
    assert_eq!(
        p.extra["customHotwordThemes"][0]["words"],
        json!(["SayIt", "Tauri"])
    );
    assert_eq!(p.extra["customThemeActive"]["g1"], true);
    assert_eq!(
        p.extra["textReplacements"][0],
        json!({"id":"r1","from":"say it","to":"SayIt Pro","enabled":true})
    );
    assert_eq!(p.extra["promptPresets"][1]["name"], "Notes (Imported)");
    let repeat = f.preview(&f.json(SELECTED));
    assert!(repeat["sections"]
        .as_array()
        .unwrap()
        .iter()
        .all(|s| s["skipped"] == 1));
    f.apply(&f.preview(&f.json(SETTINGS)));
    let after = f.db.prefs().unwrap();
    assert_eq!(after.idle, None);
    assert_eq!(after.extra["promptPresets"][0]["id"], "p2");
    assert_eq!(after.extra["textReplacements"], p.extra["textReplacements"]);
    assert_eq!(f.db.recording(&entry.id).unwrap(), ZH);
}

#[test]
fn cloud_addresses_and_credentials_are_never_reassigned() {
    let f = Fixture::new();
    let raw = json!({"kind":"config", "formatVersion":1, "appSettings":{
        "cloudAi.profiles":[
            {"id":"first","provider":"deepseek","apiKey":"custom","apiUrl":"http://localhost:9000/v1"},
            {"id":"second","provider":"deepseek","apiKey":"private","apiUrl":"file:///bad"},
            {"id":"third","provider":"deepseek","apiKey":"key","baseUrl":"https://other.invalid"}
        ], "cloudAi.activeProfileId":"first",
        "cloudAsr.provider":"openai_compat", "cloudAsr.baseUrl":"https://my-provider.invalid",
        "cloudAsr.apiKey":"transcription-key", "cloudAsr.model":"custom"
    }});
    let preview = f.preview(&f.json(&raw.to_string()));
    assert_eq!(preview["sections"][0]["cleared"], 2);
    f.apply(&preview);
    let prefs = f.db.prefs().unwrap();
    let profiles = &prefs.extra["cloudAi.profiles"];
    assert_eq!(profiles[0]["apiUrl"], "http://localhost:9000/v1");
    assert_eq!(profiles[0]["apiKey"], "custom");
    for i in [1usize, 2] {
        assert_eq!(profiles[i]["apiUrl"], "");
        assert_eq!(profiles[i]["apiKey"], "");
        assert!(profiles[i].get("baseUrl").is_none());
    }
    let asr = &prefs.extra["cloudAsr.profiles"][0];
    assert_eq!(asr["apiUrl"], "https://my-provider.invalid");
    assert_eq!(asr["apiKey"], "transcription-key");
    assert_eq!(asr["model"], "custom");
}

#[test]
fn legacy_audio_directory_metadata_is_ignored_not_restored() {
    let f = Fixture::new();
    let path = f.archive(
        &backup(),
        &[
            ("audio/.DS_Store", b"finder metadata"),
            ("audio/zh.wav", ZH),
            ("audio/Thumbs.db", b"thumbnails"),
            ("audio/说明 notes.txt", b"notes"),
        ],
    );
    let preview = f.preview(&path);
    assert_eq!(preview["linked"], 1);
    assert_eq!(preview["unlinked"], 0);
    assert!(f.apply(&preview).is_none());
    assert_eq!(f.db.recording("example-01").unwrap(), ZH);
    assert_eq!(f.db.prefs().unwrap().idle, Some(1800));
    assert!(!f.path(".DS_Store").exists());
}

#[test]
fn corrupt_or_unsafe_second_member_cannot_partially_restore() {
    let f = Fixture::new();
    f.seed("existing");
    let file = f.archive(&backup(), &[("audio/zh.wav", ZH), ("audio/en.wav", EN)]);
    let mut bytes = fs::read(&file).unwrap();
    let start = bytes
        .windows(16)
        .rposition(|chunk| chunk == &EN[..16])
        .unwrap();
    bytes[start + 1000] ^= 1;
    fs::write(&file, bytes).unwrap();
    let rejected = |p: &Path| assert!(stage(&f.vault, &f.db, p, None).is_err());
    rejected(&file);
    rejected(&f.archive(&backup(), &[("audio/zh.wav", b"not a recording")]));
    for name in [
        "audio/../notes.txt",
        "audio/..\\notes.txt",
        "audio/clip.wav:notes.txt",
        "audio/CON.txt",
        "audio/subdir/notes.txt",
        "audio/.wav",
        "audio/../../escaped.wav",
        "audio/CON.wav",
        "audio/file.exe",
        "audio/x\\file.wav",
        "audio/ZH.wav",
    ] {
        rejected(&f.archive(&backup(), &[("audio/zh.wav", ZH), (name, EN)]));
    }
    let mut data = backup();
    for invalid in [json!(-1), json!(i64::MAX), json!("today")] {
        data["history"][0]["timestamp"] = invalid;
        rejected(&f.archive(&data, &[]));
    }
    assert_eq!(f.db.list(1, 0).unwrap()[0].id, "existing");
    assert_eq!(
        read_pcm(&f.db.recording("existing").unwrap()).unwrap(),
        [100, 200, 300]
    );
}

#[test]
fn one_shot_tickets_reject_changed_inputs_and_rollback_interruption() {
    let f = Fixture::new();
    f.seed("local");
    let path = f.json(SETTINGS);
    let preview = f.preview(&path);
    drop(f.ticket(&preview));
    assert!(f.vault.take(preview["token"].as_str().unwrap()).is_err());
    let ticket = f.ticket(&f.preview(&path));
    fs::write(&path, SELECTED).unwrap();
    assert!(ticket.verify_source(None).is_err());
    let mut stale = f.ticket(&f.preview(&path));
    f.db.set("settings", &json!({"theme":"dark"})).unwrap();
    assert_eq!(
        stale
            .activate(&f.db, f.dir.path(), |_, _| Ok(()))
            .unwrap_err(),
        CHANGED
    );
    let file = f.archive(&backup(), &[("audio/zh.wav", ZH), ("audio/en.wav", EN)]);
    let mut ticket = f.ticket(&f.preview(&file));
    let result = ticket.activate(&f.db, f.dir.path(), |_, _| Err("interrupted".into()));
    assert_eq!(result.unwrap_err(), "interrupted");
    assert_eq!(f.db.prefs().unwrap().theme, "dark");
    assert_eq!(
        read_pcm(&f.db.recording("local").unwrap()).unwrap(),
        [100, 200, 300]
    );
    assert!(!fs::read_dir(f.dir.path()).unwrap().any(|entry| entry
        .unwrap()
        .file_name()
        .to_string_lossy()
        .starts_with(FOLDER_PREFIX)));
}

#[test]
fn all_data_carries_unlinked_clips_without_associating_a_colliding_id() {
    let first = Fixture::new();
    first.seed("same");
    let original = first.db.recording("same").unwrap();
    let mut data = backup();
    data.as_object_mut().unwrap().remove("history");
    let zip = first.archive(&data, &[("audio/same.wav", ZH)]);
    let folder = first.apply(&first.preview(&zip)).unwrap();
    fs::write(first.path(&folder).join("not-in-the-import.wav"), EN).unwrap();
    let full = first.path("all.zip");
    export::local(&first.db, &first.vault.root, &full, Export::Full, |_| {}).unwrap();
    let other = Fixture::new();
    let preview = other.preview(&full);
    assert_eq!(preview["unlinked"], 1);
    let clips = other.apply(&preview).unwrap();
    assert_eq!(other.db.recording("same").unwrap(), original);
    let saved = fs::read_dir(other.path(&clips))
        .unwrap()
        .next()
        .unwrap()
        .unwrap();
    assert_eq!(fs::read(saved.path()).unwrap(), ZH);
}

#[test]
fn scopes_are_independent_across_profiles_and_downloads() {
    let source = Fixture::new();
    source.seed("same");
    for history in [true, false] {
        for audio in [true, false] {
            let target = Fixture::new();
            target.seed("same");
            target.seed("other");
            let path = source.path("download");
            write_zip(&source.db, &path, history, audio).unwrap();
            let download = crate::webdav::Archive::fixture(200, fs::read(&path).unwrap());
            let preview = stage(&target.vault, &target.db, &path, Some(download)).unwrap();
            fs::remove_file(path).unwrap();
            let folder = target.apply(&preview);
            assert_eq!(
                target.db.list(10, 0).unwrap().len(),
                if history { 1 } else { 2 }
            );
            assert_eq!(target.db.recording("same").is_ok(), !history || audio);
            assert_eq!(target.db.recording("other").is_ok(), !history);
            assert_eq!(folder.is_some(), !history && audio);
            if let Some(dir) = folder {
                let clip = fs::read(target.path(&dir).join("same.wav")).unwrap();
                assert_eq!(clip, source.db.recording("same").unwrap());
            }
        }
    }
    let target = Fixture::new();
    target.seed("example-01");
    target.apply(&target.preview(&target.archive(&backup(), &[])));
    assert!(target.db.recording("example-01").is_err());
    let mut data = backup();
    data["history"] = json!([]);
    target.apply(&target.preview(&target.archive(&data, &[])));
    assert!(target.db.list(1, 0).unwrap().is_empty());
}

#[test]
fn settings_json_does_not_export_machine_state_or_replace_history() {
    let source = Fixture::new();
    source.db.set("settings", &json!({
        "theme":"claude", "webdav.password":"local", "server.url":"https://my.invalid",
        "protectClipboard":true, "pasteMethod":"remoteTyping",
        "selectedMic":"local-input", "asrCorrectionConsentVersion":"1", "deviceId":"local-machine",
        "localAsr.unloadIdleSeconds":90, "pendingUpdate":{"filePath":"never"}, "textReplacements":[]
    })).unwrap();
    source.seed("source");
    let path = source.path("settings.json");
    export::local(
        &source.db,
        &source.vault.root,
        &path,
        Export::Settings,
        |_| {},
    )
    .unwrap();
    let data: Value = serde_json::from_slice(&fs::read(&path).unwrap()).unwrap();
    assert!(data.get("history").is_none());
    for key in [
        "webdav.password",
        "server.url",
        "selectedMic",
        "asrCorrectionConsentVersion",
        "deviceId",
        "pendingUpdate",
        "stats",
    ] {
        assert!(data["appSettings"].get(key).is_none());
    }
    let target = Fixture::new();
    target.seed("kept");
    target.apply(&target.preview(&path));
    let next = target.db.prefs().unwrap();
    assert_eq!(next.idle, Some(90));
    assert_eq!(next.theme, "claude");
    assert!(next.protect_clipboard);
    assert_eq!(next.paste_method, "remoteTyping");
    assert_eq!(next.extra["textReplacements"], json!([]));
    assert_eq!(target.db.list(1, 0).unwrap()[0].id, "kept");
    assert_eq!(
        read_pcm(&target.db.recording("kept").unwrap()).unwrap(),
        [100, 200, 300]
    );
}

#[test]
fn selected_json_excludes_credentials_and_preserves_unrelated_order() {
    let f = Fixture::new();
    f.db.set(
        "settings",
        &json!({"ask.searchApiKey":"private", "customThemeActive":{"x":false},
        "customHotwordThemes":[{"id":"x","name":"Travel","words":["Air"]}],
        "textReplacements":[{"id":"before","from":"original","to":"unchanged","enabled":false}]}),
    )
    .unwrap();
    let path = f.path("selected.json");
    export::local(
        &f.db,
        &f.vault.root,
        &path,
        Export::Selected {
            groups: vec!["x".into()],
            replacements: false,
            presets: vec![],
        },
        |_| {},
    )
    .unwrap();
    let payload: Value = serde_json::from_slice(&fs::read(&path).unwrap()).unwrap();
    assert_eq!(
        payload["items"],
        json!({"hotwordGroups":[{"name":"Travel","words":["Air"],"enabled":false}]})
    );
    assert!(payload.get("appSettings").is_none());
    f.apply(&f.preview(&f.json(SELECTED)));
    let settings = f.db.prefs().unwrap();
    assert_eq!(settings.extra["customHotwordThemes"][0]["name"], "Travel");
    let work = &settings.extra["customHotwordThemes"][1];
    assert_eq!(
        settings.extra["customThemeActive"][work["id"].as_str().unwrap()],
        false
    );
    let rules = &settings.extra["textReplacements"];
    assert_eq!(rules[0]["from"], "original");
    assert_eq!(rules[1]["enabled"], false);
}
