//! The running app: its profile, shortcuts, recorder and settings.
use crate::{
    adopt, backup, credentials, models, models::Models, preferences::Preferences, recorder,
    recorder::Message, reports, store::message, store::Store, system, view::Phase, webdav, Shell,
    View,
};
use offhand_keys::{Edge, Event, Listener};
use serde_json::{json, Map, Value};
use std::{
    ops::Deref,
    path::PathBuf,
    sync::{atomic::AtomicBool, mpsc, Arc, Mutex},
    thread,
    time::Duration,
};

pub(crate) struct Core {
    pub(crate) store: Store,
    pub(crate) models: Models,
    pub(crate) engine: offhand_speech::Engine,
}

pub struct State {
    pub(crate) core: Arc<Core>,
    pub(crate) keys: Mutex<Option<Listener>>,
    key_error: Mutex<String>,
    pub(crate) settings_lock: Mutex<()>,
    tx: mpsc::Sender<Message>,
    pub(crate) view: Mutex<View>,
    /// What the person selected in the result on screen.
    pub(crate) selected: Mutex<String>,
    pub(crate) busy: AtomicBool,
    pub(crate) maintenance: Arc<tokio::sync::RwLock<()>>,
    pub(crate) transfers: backup::Transfers,
    pub(crate) webdav: webdav::Service,
    pub(crate) dir: PathBuf,
    pub(crate) shell: Box<dyn Shell>,
}

#[derive(Clone)]
pub struct App(Arc<State>);

impl Deref for App {
    type Target = State;
    fn deref(&self) -> &State {
        &self.0
    }
}

/// How the app should appear after opening its profile.
pub struct Opened {
    pub app: App,
    pub chinese: bool,
    /// Start in the background if the login item or the settings ask for it.
    pub may_hide: bool,
    pub start_hidden: bool,
}

impl App {
    /// Opens the profile in `dir` and starts everything that runs behind the
    /// interface.
    pub fn open(dir: PathBuf, shell: impl Shell) -> Result<Opened, String> {
        let adopted = adopt::previous_profile(&dir)?;
        let store = Store::open(&dir)?;
        let mut prefs = store.prefs()?;
        // Reinstalling or disabling the OS login entry must not silently re-enable it.
        if let Ok(registered) = shell.opens_at_login() {
            if registered != prefs.launch_at_login {
                prefs.launch_at_login = registered;
                store.set("settings", &prefs)?;
            }
        }
        store.expire(prefs.audio_retention_days)?;
        let root: Option<PathBuf> = store.get("model_root")?;
        let models = Models::new(
            root.filter(|dir| dir.is_dir())
                .unwrap_or_else(|| dir.join("models")),
        )?;
        let (tx, rx) = mpsc::channel();
        let app = App::at_rest(dir, store, models, shell, tx.clone())?;
        app.core.engine.set_idle(prefs.idle);
        if offhand_platform::permissions(false) {
            app.connect(&prefs)
        }
        app.keep_connecting();
        #[cfg(target_os = "macos")]
        app.stop_on_terminate();
        webdav::start(app.clone());
        reports::log(&app, "info", "startup");
        if adopted {
            reports::log(&app, "info", "profile_copied");
        }
        recorder::start(app.clone(), rx, tx);
        drop(models::preload(&app, &prefs.model));
        Ok(Opened {
            app,
            chinese: chinese(&prefs.locale),
            // macOS asks for permissions again under the new name, so show the app once.
            may_hide: !adopted && prefs.onboarding_complete,
            start_hidden: prefs.start_hidden,
        })
    }

    /// Without shortcuts, a recorder or anything else that runs by itself.
    fn at_rest(
        dir: PathBuf,
        store: Store,
        models: Models,
        shell: impl Shell,
        tx: mpsc::Sender<Message>,
    ) -> Result<App, String> {
        let transfers = backup::Transfers::open(&dir, &store)?;
        Ok(App(Arc::new(State {
            core: Arc::new(Core {
                store,
                models,
                engine: offhand_speech::Engine::new(),
            }),
            keys: Mutex::new(None),
            key_error: Mutex::default(),
            settings_lock: Mutex::default(),
            tx,
            view: Mutex::default(),
            selected: Mutex::default(),
            busy: AtomicBool::new(false),
            maintenance: Arc::default(),
            transfers,
            webdav: webdav::Service::default(),
            dir,
            shell: Box::new(shell),
        })))
    }

    /// Ends the current dictation and unloads the speech engine. The process
    /// must not exit before this returns.
    pub fn stop(&self) {
        stop(&self.tx, &self.core)
    }

    #[cfg(target_os = "macos")]
    fn stop_on_terminate(&self) {
        use std::sync::{OnceLock, Weak};
        static RUNNING: OnceLock<(mpsc::Sender<Message>, Weak<Core>)> = OnceLock::new();
        extern "C" fn terminate() {
            if let Some((tx, core)) = RUNNING.get() {
                if let Some(core) = core.upgrade() {
                    stop(tx, &core);
                }
            }
        }
        let running = (self.tx.clone(), Arc::downgrade(&self.core));
        if RUNNING.set(running).is_ok() {
            offhand_platform::on_terminate(terminate);
        }
    }

    fn shortcuts(&self, prefs: &Preferences) -> Result<(), String> {
        if let Some(listener) = self.keys.lock().unwrap().as_ref() {
            return listener.replace(prefs.bindings());
        }
        let (send, keys) = mpsc::channel();
        let listener = offhand_keys::listen(prefs.bindings(), send)?;
        let tx = self.tx.clone();
        thread::spawn(move || {
            for key in keys {
                if tx.send(Message::Key(key)).is_err() {
                    break;
                }
            }
        });
        // Permission may arrive during a dictation. As in select_result, take
        // the view lock first so a phase change cannot miss the new listener.
        let view = self.view.lock().unwrap();
        listener.set_escape(view.escape());
        *self.keys.lock().unwrap() = Some(listener);
        Ok(())
    }

    fn connect(&self, prefs: &Preferences) {
        let error = self.shortcuts(prefs).err().unwrap_or_default();
        *self.key_error.lock().unwrap() = error;
    }

    /// An app that started in the menu bar has no page that would notice when
    /// the person allows the shortcuts later.
    fn keep_connecting(&self) {
        let app = self.clone();
        thread::spawn(move || {
            while app.keys.lock().unwrap().is_none() {
                thread::sleep(Duration::from_secs(2));
                if offhand_platform::permissions(false) {
                    if let Ok(prefs) = app.core.store.prefs() {
                        app.connect(&prefs)
                    }
                }
            }
        });
    }

    /// Leaves the keys to the interface while it records a new shortcut.
    pub fn pause_shortcuts(&self, paused: bool) {
        if let Some(keys) = self.keys.lock().unwrap().as_ref() {
            keys.set_paused(paused)
        }
    }

    pub(crate) fn apply_runtime(
        &self,
        old: &Preferences,
        next: &Preferences,
    ) -> Result<(), String> {
        next.check()?;
        let changes = |p: &Preferences| {
            p.bindings()
                .into_iter()
                .map(|b| (b.action, b.shortcut))
                .collect::<Vec<_>>()
        };
        let rebind = changes(old) != changes(next);
        if rebind && self.keys.lock().unwrap().is_some() {
            self.shortcuts(next)?
        }
        if old.launch_at_login != next.launch_at_login {
            if let Err(error) = self.shell.set_open_at_login(next.launch_at_login) {
                if rebind {
                    self.connect(old)
                }
                return Err(error);
            }
        }
        Ok(())
    }

    pub(crate) fn save(&self, old: &Preferences, next: &Preferences) -> Result<(), String> {
        self.apply_runtime(old, next)?;
        if let Err(error) = self.core.store.set("settings", next) {
            let _ = self.apply_runtime(next, old);
            return Err(error);
        }
        self.after_save(old, next)
    }

    pub(crate) fn after_save(&self, old: &Preferences, next: &Preferences) -> Result<(), String> {
        let engine = &self.core.engine;
        engine.set_idle(next.idle);
        if old.model != next.model
            || old.device != next.device
            || old.accelerator != next.accelerator
            || old.work_mode != next.work_mode
        {
            engine.unload();
        }
        if old.audio_retention_days != next.audio_retention_days {
            self.core.store.expire(next.audio_retention_days)?;
            self.shell.emit("history-changed", Value::Null);
        }
        if old.locale != next.locale {
            self.shell.localize(chinese(&next.locale));
        }
        self.shell.emit("preferences-changed", Value::Null);
        Ok(())
    }

    fn change(&self, edit: impl FnOnce(&mut Preferences)) -> Result<(), String> {
        let _guard = self.settings_lock.lock().unwrap();
        let prefs = self.core.store.prefs()?;
        let mut next = prefs.clone();
        edit(&mut next);
        self.save(&prefs, &next)
    }

    pub(crate) fn choose_preset(&self, id: &str) -> Result<(), String> {
        self.change(|prefs| {
            prefs.extra.insert("activePresetId".into(), json!(id));
        })
    }

    pub(crate) fn toggle_ai(&self) -> Result<(), String> {
        self.change(|prefs| prefs.ai_enabled = !prefs.ai_enabled)
    }

    pub(crate) fn preferences(&self) -> Result<Preferences, String> {
        let mut prefs = self.core.store.prefs()?;
        if let Ok(registered) = self.shell.opens_at_login() {
            prefs.launch_at_login = registered;
        }
        Ok(prefs.visible())
    }

    pub(crate) fn configure(&self, mut patch: Map<String, Value>) -> Result<Preferences, String> {
        let _guard = self.settings_lock.lock().unwrap();
        let mut prefs = self.core.store.prefs()?;
        if patch.contains_key("launchAtLogin") {
            prefs.launch_at_login = self.shell.opens_at_login()?;
        }
        if patch.keys().any(|k| k.starts_with("webdav.")) {
            return Err("Use WebDAV settings to confirm the backup destination".into());
        }
        credentials::resolve(&prefs, &mut patch)?;
        let next = prefs.with(patch)?;
        self.save(&prefs, &next)?;
        Ok(next.visible())
    }

    pub fn session(&self) -> View {
        self.view.lock().unwrap().clone()
    }

    /// Acts on the turn on screen when there is one, or else starts something.
    pub fn command(&self, action: &str, turn: Option<u64>) -> Result<(), String> {
        if !matches!(
            action,
            "cancel" | "dismiss" | "stop" | "toggle" | "ask" | "translate" | "toggle-default-ai"
        ) {
            return Err("Unknown action".into());
        }
        let key = Event {
            action: action.into(),
            edge: Edge::Down,
            turn: None,
        };
        self.tx
            .send(match turn {
                Some(turn) => Message::Control(turn, key),
                None => Message::Key(key),
            })
            .map_err(message)
    }

    pub(crate) fn copy_result(&self, turn: u64) -> Result<(), String> {
        let snapshot = self.view.lock().unwrap();
        if snapshot.turn != turn || snapshot.text.is_empty() {
            return Err("Result no longer available".into());
        }
        let text = snapshot.text.clone();
        drop(snapshot);
        let selected = self.selected.lock().unwrap().clone();
        if !selected.is_empty() {
            // The card stays open, to copy more of it.
            return self.shell.copy(selected);
        }
        self.shell.copy(text)?;
        self.tx.send(Message::Copied(turn)).map_err(message)
    }

    /// Whether the pointer is over the card, which then stays.
    pub(crate) fn hover_result(&self, turn: u64, over: bool) -> Result<(), String> {
        self.tx.send(Message::Hovered(turn, over)).map_err(message)
    }

    /// Ctrl+C goes to the app in use, which knows nothing of a selection in the
    /// card. So the card tells the core, also when nothing is selected anymore.
    pub(crate) fn select_result(&self, turn: u64, text: String) -> Result<(), String> {
        // Held to the end, so that the next phase takes the key back after this.
        let view = self.view.lock().unwrap();
        if view.turn != turn || view.text.is_empty() {
            return Err("Result no longer available".into());
        }
        let before = std::mem::replace(&mut *self.selected.lock().unwrap(), text.clone());
        if let Some(take) = copy_key(view.phase, &before, &text) {
            if let Some(listener) = self.keys.lock().unwrap().as_ref() {
                listener.set_copy_enabled(take);
            }
        }
        Ok(())
    }

    pub(crate) fn health(&self) -> Result<Value, String> {
        let (previous, name) = adopt::previous(&self.dir);
        Ok(json!({
            "permission": offhand_platform::permissions(false),
            "keys": self.keys.lock().unwrap().is_some(),
            "keyError": *self.key_error.lock().unwrap(),
            "loaded": self.core.engine.loaded(),
            "os": std::env::consts::OS,
            "version": env!("CARGO_PKG_VERSION"),
            "microphone": system::mic_permission(),
            "secureInput": system::secure_input(),
            "controlSettings": offhand_platform::control_settings(),
            "previousApp": offhand_platform::is_running(previous).then_some(name),
            "translocated": std::env::current_exe().is_ok_and(|path| {
                path.components().any(|part| part.as_os_str() == "AppTranslocation")
            }),
        }))
    }

    /// Whether the interface is in Chinese right now.
    pub fn in_chinese(&self) -> bool {
        self.core
            .store
            .prefs()
            .is_ok_and(|prefs| chinese(&prefs.locale))
    }

    pub(crate) fn remove(&self, id: &str) -> Result<(), String> {
        let _guard = self.maintenance.try_read().map_err(|_| "app_busy")?;
        self.core.store.delete(id)?;
        self.shell.emit("history-changed", Value::Null);
        Ok(())
    }

    /// The stored audio of one recording, as a WAV file. `clip-en` and
    /// `clip-zh` are the built-in clips of the speech test.
    pub fn recording(&self, id: &str) -> Result<Vec<u8>, String> {
        match id.strip_prefix("clip-") {
            Some(language) => Ok(crate::services::clip(language).to_vec()),
            None => self.core.store.recording(id),
        }
    }
}

/// Whether the card takes Ctrl+C from the app in use after its selection changed
/// from `before` to `now`, or gives it back. `None` leaves it where it is.
fn copy_key(phase: Phase, before: &str, now: &str) -> Option<bool> {
    if !now.is_empty() {
        return Some(true);
    }
    // Text that could not be typed has the key without a selection too, but only
    // in the app where the card opened. A selection may have moved it.
    (phase != Phase::Paste || !before.is_empty()).then_some(false)
}

fn stop(tx: &mpsc::Sender<Message>, core: &Core) {
    let (done, rx) = mpsc::channel();
    if tx.send(Message::Exit(done)).is_ok() {
        let _ = rx.recv_timeout(Duration::from_secs(2));
    }
    core.engine.shutdown();
}

/// Whether the interface is in Chinese, following the system when asked to.
pub(crate) fn chinese(locale: &str) -> bool {
    locale == "zh-CN"
        || (locale == "system"
            && sys_locale::get_locale().is_some_and(|lang| lang.starts_with("zh")))
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use std::path::Path;

    struct Clipboard(Arc<Mutex<Vec<String>>>);

    impl Shell for Clipboard {
        fn copy(&self, text: String) -> Result<(), String> {
            self.0.lock().unwrap().push(text);
            Ok(())
        }
        fn emit(&self, _: &str, _: Value) {}
        fn present(&self, _: &View) {}
        fn open_url(&self, _: &str) -> Result<(), String> {
            unreachable!()
        }
        fn open_path(&self, _: &Path) -> Result<(), String> {
            unreachable!()
        }
        fn reveal(&self, _: &Path) -> Result<(), String> {
            unreachable!()
        }
        fn opens_at_login(&self) -> Result<bool, String> {
            unreachable!()
        }
        fn set_open_at_login(&self, _: bool) -> Result<(), String> {
            unreachable!()
        }
        fn localize(&self, _: bool) {}
    }

    type Copied = Arc<Mutex<Vec<String>>>;

    fn resting(dir: &Path, tx: mpsc::Sender<Message>) -> (App, Copied) {
        let store = Store::open(dir).unwrap();
        let models = Models::new(dir.join("models")).unwrap();
        let copied = Copied::default();
        let shell = Clipboard(copied.clone());
        let app = App::at_rest(dir.to_owned(), store, models, shell, tx).unwrap();
        (app, copied)
    }

    /// An app at rest, and what it has copied so far.
    pub(crate) fn copying(dir: &Path) -> (App, Copied) {
        resting(dir, mpsc::channel().0)
    }

    #[test]
    fn copying_takes_what_is_selected_in_the_card_or_else_everything() {
        let folder = tempfile::tempdir().unwrap();
        let (tx, rx) = mpsc::channel();
        let (app, copied) = resting(folder.path(), tx);
        *app.view.lock().unwrap() = View {
            phase: Phase::Answer,
            turn: 3,
            text: "all of it".into(),
            ..View::default()
        };
        let ask = |name: &str, args: Value| {
            let (send, reply) = mpsc::channel();
            app.call(name, args, move |result| send.send(result.is_ok()).unwrap());
            reply.recv().unwrap()
        };

        assert!(ask("select_result", json!({"turn": 3, "text": "of it"})));
        assert!(ask("copy_result", json!({"turn": 3})));
        assert!(rx.try_recv().is_err(), "the card stays, to copy more");
        assert!(!ask("select_result", json!({"turn": 2, "text": "older"})));
        assert!(ask("select_result", json!({"turn": 3, "text": ""})));
        assert!(ask("copy_result", json!({"turn": 3})));
        assert!(matches!(rx.try_recv(), Ok(Message::Copied(3))));
        assert_eq!(*copied.lock().unwrap(), ["of it", "all of it"]);
    }

    #[test]
    fn ctrl_c_goes_back_to_the_app_in_use_when_a_selection_ends() {
        for phase in [Phase::Answer, Phase::Paste] {
            assert_eq!(copy_key(phase, "", "a word"), Some(true));
            assert_eq!(copy_key(phase, "a word", ""), Some(false));
        }
        // A click on the card selects nothing and changes nothing.
        assert_eq!(copy_key(Phase::Paste, "", ""), None);
    }
}
