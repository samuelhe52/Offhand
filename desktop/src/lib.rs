mod backup;
#[cfg(test)]
mod contracts;
mod credentials;
mod delivery;
mod models;
mod panel;
mod pipeline;
mod policy;
mod preferences;
mod recognition;
mod recorder;
mod records;
mod reports;
mod services;
mod store;
mod system;
mod text;
mod updates;
mod webdav;

use models::Models;
use panel::{Panel, View};
use preferences::Preferences;
use recorder::Message;
use sayit_keys::{Edge, Event, Listener};
use serde_json::{json, Map, Value};
use std::{
    sync::{
        atomic::{AtomicBool, Ordering},
        mpsc, Arc, Mutex,
    },
    thread,
};
use store::{message, Store};
use tauri::{
    menu::{Menu, MenuItem},
    tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent},
    AppHandle, Emitter, Manager, WebviewWindow,
};
use tauri_plugin_autostart::ManagerExt as AutoStart;
use tauri_plugin_clipboard_manager::ClipboardExt;

struct Core {
    store: Store,
    models: Models,
    engine: sayit_speech::Engine,
}

impl Core {
    fn device_id(&self) -> Result<String, String> {
        let db = self.store.lock();
        db.execute(
            "INSERT OR IGNORE INTO kv(name,data) VALUES('device',json_quote(?))",
            [format!("sayit-{}", uuid::Uuid::new_v4())],
        )
        .map_err(message)?;
        db.query_row(
            "SELECT json_extract(data,'$') FROM kv WHERE name='device'",
            [],
            |r| r.get(0),
        )
        .map_err(message)
    }
}

struct State {
    core: Arc<Core>,
    keys: Mutex<Option<Listener>>,
    key_error: Mutex<String>,
    settings_lock: Mutex<()>,
    tx: mpsc::Sender<Message>,
    panel: Panel,
    busy: AtomicBool,
    maintenance: Arc<tokio::sync::RwLock<()>>,
}

impl State {
    fn shortcuts(&self, p: &Preferences) -> Result<(), String> {
        let mut current = self.keys.lock().unwrap();
        if let Some(listener) = current.as_ref() {
            return listener.replace(p.bindings());
        }
        let (send, keys) = mpsc::channel();
        let listener = sayit_keys::listen(p.bindings(), send)?;
        let tx = self.tx.clone();
        thread::spawn(move || {
            for key in keys {
                if tx.send(Message::Key(key)).is_err() {
                    break;
                }
            }
        });
        *current = Some(listener);
        Ok(())
    }
    fn connect(&self, p: &Preferences) {
        let error = self.shortcuts(p).err().unwrap_or_default();
        *self.key_error.lock().unwrap() = error;
    }
    fn send(&self, action: &str) -> Result<(), String> {
        self.tx
            .send(Message::Key(Event {
                action: action.into(),
                edge: Edge::Down,
            }))
            .map_err(message)
    }
}

fn main_only(window: &WebviewWindow) -> Result<(), String> {
    if window.label() == "main" {
        Ok(())
    } else {
        Err("Open SayIt Local to use this command".into())
    }
}

fn apply_runtime(app: &AppHandle, old: &Preferences, next: &Preferences) -> Result<(), String> {
    let state = app.state::<State>();
    next.check()?;
    let changes = |p: &Preferences| {
        p.bindings()
            .into_iter()
            .map(|b| (b.action, b.shortcut))
            .collect::<Vec<_>>()
    };
    let rebind = changes(old) != changes(next);
    if rebind && state.keys.lock().unwrap().is_some() {
        state.shortcuts(next)?
    }
    if old.launch_at_login != next.launch_at_login {
        let result = if next.launch_at_login {
            app.autolaunch().enable()
        } else {
            app.autolaunch().disable()
        };
        if let Err(e) = result {
            if rebind {
                state.connect(old)
            }
            return Err(message(e));
        }
    }
    Ok(())
}
fn save(app: &AppHandle, old: &Preferences, next: &Preferences) -> Result<(), String> {
    apply_runtime(app, old, next)?;
    if let Err(e) = app.state::<State>().core.store.set("settings", next) {
        let _ = apply_runtime(app, next, old);
        return Err(e);
    }
    after_save(app, old, next)
}
fn after_save(app: &AppHandle, old: &Preferences, next: &Preferences) -> Result<(), String> {
    let state = app.state::<State>();
    let engine = &state.core.engine;
    engine.set_idle(next.idle);
    if old.model != next.model
        || old.device != next.device
        || old.accelerator != next.accelerator
        || old.work_mode != next.work_mode
    {
        engine.unload();
    }
    if old.audio_retention_days != next.audio_retention_days {
        state.core.store.expire(next.audio_retention_days)?;
        let _ = app.emit_to("main", "history-changed", ());
    }
    if old.locale != next.locale {
        #[cfg(target_os = "macos")]
        app.set_menu(application_menu(app, chinese(&next.locale)).map_err(message)?)
            .map_err(message)?;
        updates::refresh_tray(app);
    }
    let _ = app.emit_to("main", "preferences-changed", ());
    Ok(())
}
fn choose_preset(app: &AppHandle, id: &str) -> Result<(), String> {
    let state = app.state::<State>();
    let _guard = state.settings_lock.lock().unwrap();
    let prefs = state.core.store.prefs()?;
    let mut next = prefs.clone();
    next.extra.insert("activePresetId".into(), json!(id));
    save(app, &prefs, &next)
}
fn toggle_ai(app: &AppHandle) -> Result<(), String> {
    let state = app.state::<State>();
    let _guard = state.settings_lock.lock().unwrap();
    let prefs = state.core.store.prefs()?;
    let mut next = prefs.clone();
    next.ai_enabled = !next.ai_enabled;
    save(app, &prefs, &next)
}

#[tauri::command]
fn preferences(
    window: WebviewWindow,
    state: tauri::State<'_, State>,
) -> Result<Preferences, String> {
    main_only(&window)?;
    let mut p = state.core.store.prefs()?;
    if let Ok(registered) = window.app_handle().autolaunch().is_enabled() {
        p.launch_at_login = registered;
    }
    Ok(p.visible())
}
#[tauri::command]
fn configure(
    window: WebviewWindow,
    app: AppHandle,
    state: tauri::State<'_, State>,
    mut patch: Map<String, Value>,
) -> Result<Preferences, String> {
    main_only(&window)?;
    let _guard = state.settings_lock.lock().unwrap();
    let mut prefs = state.core.store.prefs()?;
    if patch.contains_key("launchAtLogin") {
        prefs.launch_at_login = app.autolaunch().is_enabled().map_err(message)?;
    }
    if patch.keys().any(|k| k.starts_with("webdav.")) {
        return Err("Use WebDAV settings to confirm the backup destination".into());
    }
    credentials::resolve(&prefs, &mut patch)?;
    let mut merged = serde_json::to_value(&prefs).map_err(message)?;
    merged.as_object_mut().unwrap().extend(patch);
    let next: Preferences = serde_json::from_value(merged).map_err(message)?;
    save(&app, &prefs, &next)?;
    Ok(next.visible())
}
#[tauri::command]
fn session(state: tauri::State<'_, State>) -> View {
    state.panel.0.lock().unwrap().clone()
}
#[tauri::command]
fn command(
    window: WebviewWindow,
    state: tauri::State<'_, State>,
    action: String,
    turn: Option<u64>,
) -> Result<(), String> {
    if !matches!(action.as_str(), "cancel" | "dismiss" | "stop") {
        main_only(&window)?;
        if !matches!(
            action.as_str(),
            "toggle" | "ask" | "translate" | "toggle-default-ai"
        ) {
            return Err("Unknown action".into());
        }
    }
    if let Some(turn) = turn {
        return state
            .tx
            .send(Message::Control(
                turn,
                Event {
                    action,
                    edge: Edge::Down,
                },
            ))
            .map_err(message);
    }
    main_only(&window)?;
    state.send(&action)
}
#[tauri::command]
fn copy_result(app: AppHandle, state: tauri::State<'_, State>, turn: u64) -> Result<(), String> {
    let snapshot = state.panel.0.lock().unwrap();
    if snapshot.turn != turn || snapshot.text.is_empty() {
        return Err("Result no longer available".into());
    }
    let text = snapshot.text.clone();
    drop(snapshot);
    app.clipboard().write_text(text).map_err(message)?;
    state.tx.send(Message::Copied(turn)).map_err(message)
}
#[tauri::command]
fn copy_text(window: WebviewWindow, app: AppHandle, text: String) -> Result<(), String> {
    main_only(&window)?;
    app.clipboard().write_text(text).map_err(message)
}
#[tauri::command]
fn shortcut_edit(
    window: WebviewWindow,
    state: tauri::State<'_, State>,
    paused: bool,
) -> Result<(), String> {
    main_only(&window)?;
    if let Some(keys) = state.keys.lock().unwrap().as_ref() {
        keys.set_paused(paused)
    };
    Ok(())
}
#[tauri::command]
fn health(
    window: WebviewWindow,
    state: tauri::State<'_, State>,
    prompt: bool,
    reconnect: bool,
) -> Result<Value, String> {
    main_only(&window)?;
    let permission = sayit_platform::permissions(prompt);
    if reconnect && permission {
        state.connect(&state.core.store.prefs()?)
    }
    Ok(
        json!({"permission":permission,"keys":state.keys.lock().unwrap().is_some(),"keyError":*state.key_error.lock().unwrap(),
        "loaded":state.core.engine.loaded(),"os":std::env::consts::OS,"version":window.app_handle().package_info().version.to_string(),
        "sourceRevision":option_env!("SAYIT_SOURCE_REVISION").filter(|v|v.len()==40&&v.bytes().all(|b|b.is_ascii_hexdigit())),
        "microphone":system::mic_permission(),"secureInput":system::secure_input(),
        "controlSettings":sayit_platform::control_settings(),
        "translocated":std::env::current_exe().is_ok_and(|p|p.components().any(|part|part.as_os_str()=="AppTranslocation"))}),
    )
}
#[tauri::command]
async fn devices(window: WebviewWindow) -> Result<Vec<sayit_input::Device>, String> {
    main_only(&window)?;
    tauri::async_runtime::spawn_blocking(sayit_input::devices)
        .await
        .map_err(message)?
}
#[tauri::command]
async fn accelerators(window: WebviewWindow) -> Result<Vec<String>, String> {
    main_only(&window)?;
    tauri::async_runtime::spawn_blocking(sayit_speech::devices)
        .await
        .map_err(message)
}
#[tauri::command]
fn weights(state: tauri::State<'_, State>) -> Vec<models::Installed> {
    state.core.models.list()
}
#[tauri::command]
async fn model(
    window: WebviewWindow,
    app: AppHandle,
    state: tauri::State<'_, State>,
    action: String,
    id: String,
) -> Result<(), String> {
    main_only(&window)?;
    if action == "load" {
        return models::preload(&state, &id)?.await.map_err(message)?;
    }
    let _guard = state
        .maintenance
        .clone()
        .try_read_owned()
        .map_err(|_| "Please finish the current operation")?;
    let core = state.core.clone();
    let prefs = core.store.prefs()?;
    match action.as_str() {
        "download" => {
            core.models
                .download(&id, &prefs.source, |bytes, total| {
                    let _ = app.emit_to(
                        "main",
                        "download",
                        json!({"id":id,"bytes":bytes,"total":total}),
                    );
                })
                .await
        }
        "pause" => {
            core.models.cancel();
            Ok(())
        }
        "unload" => {
            core.engine.unload();
            Ok(())
        }
        "delete" => {
            if state.busy.load(Ordering::Acquire) {
                return Err("Wait until dictation finishes".into());
            }
            core.delete_model(&prefs.model, &id)
        }
        _ => Err("Unknown model operation".into()),
    }
}
#[tauri::command]
async fn recording(
    window: WebviewWindow,
    state: tauri::State<'_, State>,
    id: String,
) -> Result<tauri::ipc::Response, String> {
    main_only(&window)?;
    state
        .core
        .store
        .recording(&id)
        .map(tauri::ipc::Response::new)
}
#[tauri::command]
fn remove_record(
    window: WebviewWindow,
    state: tauri::State<'_, State>,
    id: String,
) -> Result<(), String> {
    main_only(&window)?;
    let _guard = state
        .maintenance
        .try_read()
        .map_err(|_| "Please finish the current operation")?;
    records::remove(&state.core.store, &id)
}

// The single-instance socket can receive requests while the profile is
// opening, before the main window exists or Start Hidden has been applied.
enum Launch {
    Opening,
    ShowRequested,
    Ready,
}

impl Launch {
    fn request_show(&mut self) -> bool {
        if matches!(self, Self::Ready) {
            return true;
        }
        *self = Self::ShowRequested;
        false
    }

    fn finish(&mut self) -> bool {
        matches!(std::mem::replace(self, Self::Ready), Self::ShowRequested)
    }
}

#[test]
fn a_second_launch_overrides_start_hidden_even_while_opening_the_profile() {
    let mut hidden = Launch::Opening;
    assert!(!hidden.finish());
    assert!(hidden.request_show());

    let mut opening = Launch::Opening;
    assert!(!opening.request_show());
    assert!(!opening.request_show());
    assert!(opening.finish());
    assert!(opening.request_show());
}

fn request_show(app: &AppHandle) {
    if app.state::<Mutex<Launch>>().lock().unwrap().request_show() {
        reveal(app);
    }
}

fn reveal(app: &AppHandle) {
    #[cfg(target_os = "macos")]
    let _ = app.set_activation_policy(tauri::ActivationPolicy::Regular);
    if let Some(main) = app.get_webview_window("main") {
        let _ = main.unminimize();
        let _ = main.show();
        let _ = main.set_focus();
    }
}
fn chinese(locale: &str) -> bool {
    locale == "zh-CN"
        || (locale == "system"
            && sys_locale::get_locale().is_some_and(|lang| lang.starts_with("zh")))
}
#[cfg(target_os = "macos")]
fn application_menu(app: &AppHandle, zh: bool) -> tauri::Result<Menu<tauri::Wry>> {
    use tauri::menu::{PredefinedMenuItem as Native, Submenu};
    let label = |en: &'static str, cn: &'static str| if zh { cn } else { en };
    let sayit = Submenu::with_items(
        app,
        "SayIt Local",
        true,
        &[
            &MenuItem::with_id(
                app,
                "app-about",
                label("About SayIt Local", "关于 SayIt Local"),
                true,
                None::<&str>,
            )?,
            &Native::separator(app)?,
            &MenuItem::with_id(
                app,
                "app-settings",
                label("Settings…", "设置…"),
                true,
                Some("CmdOrCtrl+,"),
            )?,
            &Native::separator(app)?,
            &Native::services(app, Some(label("Services", "服务")))?,
            &Native::separator(app)?,
            &Native::hide(app, Some(label("Hide SayIt Local", "隐藏 SayIt Local")))?,
            &Native::hide_others(app, Some(label("Hide Others", "隐藏其他")))?,
            &Native::show_all(app, Some(label("Show All", "全部显示")))?,
            &Native::separator(app)?,
            // AppKit's built-in terminate: bypasses ExitRequested and the pending updater.
            &MenuItem::with_id(
                app,
                "app-quit",
                label("Quit SayIt Local", "退出 SayIt Local"),
                true,
                Some("CmdOrCtrl+Q"),
            )?,
        ],
    )?;
    // WKWebView depends on the native edit menu for standard text shortcuts.
    let edit = Submenu::with_items(
        app,
        label("Edit", "编辑"),
        true,
        &[
            &Native::undo(app, Some(label("Undo", "撤销")))?,
            &Native::redo(app, Some(label("Redo", "重做")))?,
            &Native::separator(app)?,
            &Native::cut(app, Some(label("Cut", "剪切")))?,
            &Native::copy(app, Some(label("Copy", "拷贝")))?,
            &Native::paste(app, Some(label("Paste", "粘贴")))?,
            &Native::select_all(app, Some(label("Select All", "全选")))?,
        ],
    )?;
    let window = Submenu::with_items(
        app,
        label("Window", "窗口"),
        true,
        &[
            &Native::minimize(app, Some(label("Minimize", "最小化")))?,
            &Native::maximize(app, Some(label("Zoom", "缩放")))?,
            &Native::separator(app)?,
            &Native::close_window(app, Some(label("Close Window", "关闭窗口")))?,
        ],
    )?;
    Menu::with_items(app, &[&sayit, &edit, &window])
}

fn tray_menu(app: &AppHandle, zh: bool) -> tauri::Result<Menu<tauri::Wry>> {
    let label = |en: &'static str, cn: &'static str| if zh { cn } else { en };
    let item = |id: &str, title: &str| MenuItem::with_id(app, id, title, true, None::<&str>);
    let show = item("open", label("Open SayIt Local", "打开 SayIt Local"))?;
    let capture = item("toggle", label("Start / stop dictation", "开始或停止听写"))?;
    let ai = item(
        "toggle-default-ai",
        label("Toggle default AI cleanup", "切换默认 AI 整理"),
    )?;
    let quit = item("quit", label("Quit", "退出"))?;
    Menu::with_items(app, &[&show, &capture, &ai, &quit])
}
fn tray(app: &AppHandle, zh: bool) -> tauri::Result<()> {
    let menu = tray_menu(app, zh)?;
    let tray = TrayIconBuilder::with_id("sayit");
    #[cfg(target_os = "macos")]
    let tray = tray.icon_templated(tauri::image::Image::from_bytes(include_bytes!(
        "../icons/tray-template.png"
    ))?);
    #[cfg(not(target_os = "macos"))]
    let tray = tray.icon(tauri::image::Image::from_bytes(include_bytes!(
        "../icons/tray-32.png"
    ))?);
    tray.tooltip("SayIt Local")
        .menu(&menu)
        .show_menu_on_left_click(cfg!(target_os = "macos"))
        .on_menu_event(|app, e| match e.id.as_ref() {
            "open" => reveal(app),
            "update-about" => {
                reveal(app);
                let _ = app.emit_to("main", "open-sheet", "about");
            }
            "quit" => app.exit(0),
            action @ ("toggle" | "toggle-default-ai") => {
                let _ = app.state::<State>().send(action);
            }
            _ => (),
        })
        .on_tray_icon_event(|tray, e| {
            if !cfg!(target_os = "macos")
                && matches!(
                    e,
                    TrayIconEvent::Click {
                        button: MouseButton::Left,
                        button_state: MouseButtonState::Up,
                        ..
                    }
                )
            {
                reveal(tray.app_handle())
            }
        })
        .build(app)?;
    Ok(())
}

fn stop_native(tx: &mpsc::Sender<Message>, core: &Core) {
    let (done, rx) = mpsc::channel();
    if tx.send(Message::Exit(done)).is_ok() {
        let _ = rx.recv_timeout(std::time::Duration::from_secs(2));
    }
    core.engine.shutdown();
}

#[cfg(target_os = "macos")]
fn on_terminate(state: &State) {
    use std::sync::{OnceLock, Weak};
    static DESKTOP: OnceLock<(mpsc::Sender<Message>, Weak<Core>)> = OnceLock::new();
    extern "C" fn terminate() {
        if let Some((tx, core)) = DESKTOP.get() {
            if let Some(core) = core.upgrade() {
                stop_native(tx, &core);
            }
        }
    }
    if DESKTOP
        .set((state.tx.clone(), Arc::downgrade(&state.core)))
        .is_ok()
    {
        sayit_platform::on_terminate(terminate);
    }
}

fn setup(app: &mut tauri::App) -> Result<(), Box<dyn std::error::Error>> {
    #[cfg(windows)]
    if let Some(main) = app.get_webview_window("main") {
        main.set_decorations(false)?;
    }
    let path = app.path().app_local_data_dir()?;
    let store = Store::open(&path)?;
    let mut prefs = store.prefs()?;
    // Reinstalling or disabling the OS login entry must not silently re-enable it.
    if let Ok(registered) = app.autolaunch().is_enabled() {
        if registered != prefs.launch_at_login {
            prefs.launch_at_login = registered;
            store.set("settings", &prefs)?;
        }
    }
    store.expire(prefs.audio_retention_days)?;
    let engine = sayit_speech::Engine::new();
    engine.set_idle(prefs.idle);
    let root: Option<std::path::PathBuf> = store.get("model_root")?;
    let core = Arc::new(Core {
        store,
        engine,
        models: Models::new(
            root.filter(|dir| dir.is_dir())
                .unwrap_or_else(|| path.join("models")),
        )?,
    });
    let (tx, rx) = mpsc::channel();
    let state = State {
        core,
        keys: Mutex::new(None),
        key_error: Mutex::new(String::new()),
        settings_lock: Mutex::new(()),
        tx: tx.clone(),
        busy: AtomicBool::new(false),
        maintenance: Arc::default(),
        panel: Panel(Mutex::new(View {
            phase: "idle",
            ..View::default()
        })),
    };
    if sayit_platform::permissions(false) {
        state.connect(&prefs)
    }
    #[cfg(target_os = "macos")]
    on_terminate(&state);
    app.manage(state);
    backup::setup(app.handle())?;
    updates::setup(app.handle());
    webdav::start(app.handle().clone());
    reports::log(app.handle(), "info", "startup");
    recorder::start(app.handle().clone(), rx, tx);
    drop(models::preload(&app.state::<State>(), &prefs.model));
    #[cfg(target_os = "macos")]
    {
        app.set_menu(application_menu(app.handle(), chinese(&prefs.locale))?)?;
        app.on_menu_event(|app, event| {
            let sheet = match event.id().as_ref() {
                "app-settings" => "general",
                "app-about" => "about",
                "app-quit" => return app.exit(0),
                _ => return,
            };
            reveal(app);
            let _ = app.emit_to("main", "open-sheet", sheet);
        });
    }
    tray(app.handle(), chinese(&prefs.locale))?;
    updates::refresh_tray(app.handle());
    let hidden = prefs.onboarding_complete
        && (prefs.start_hidden || std::env::args().any(|a| a == "--background"));
    #[cfg(target_os = "macos")]
    if hidden {
        app.handle()
            .set_activation_policy(tauri::ActivationPolicy::Accessory)?;
    }
    let requested = app.state::<Mutex<Launch>>().lock().unwrap().finish();
    if !hidden || requested {
        reveal(app.handle())
    }
    Ok(())
}

pub fn run() {
    let app = tauri::Builder::default()
        .manage(Mutex::new(Launch::Opening))
        .plugin(tauri_plugin_single_instance::init(|app, args, _| {
            if !args.iter().any(|arg| arg == "--background") {
                request_show(app)
            }
        }))
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_updater::Builder::new().build())
        .plugin(tauri_plugin_opener::init())
        .plugin(tauri_plugin_clipboard_manager::init())
        .plugin(
            tauri_plugin_autostart::Builder::new()
                .arg("--background")
                .app_name("SayIt Local")
                .build(),
        )
        .setup(setup)
        .on_window_event(|window, event| {
            if window.label() == "main" {
                if let tauri::WindowEvent::CloseRequested { api, .. } = event {
                    api.prevent_close();
                    let _ = window.hide();
                    #[cfg(target_os = "macos")]
                    let _ = window
                        .app_handle()
                        .set_activation_policy(tauri::ActivationPolicy::Accessory);
                }
                if matches!(event, tauri::WindowEvent::Focused(false)) {
                    if let Some(state) = window.try_state::<State>() {
                        if let Some(keys) = state.keys.lock().unwrap().as_ref() {
                            keys.set_paused(false)
                        }
                    }
                }
            }
        })
        .invoke_handler(tauri::generate_handler![
            preferences,
            configure,
            session,
            command,
            panel::overlay_hit,
            copy_result,
            copy_text,
            shortcut_edit,
            health,
            system::grant,
            system::test_microphone,
            system::active_app,
            system::open_link,
            system::reveal_file_in_folder,
            system::read_words,
            system::write_words,
            system::library,
            system::catalog,
            updates::update_action,
            services::active_model,
            services::test_service,
            services::test_search,
            models::model_folder,
            devices,
            accelerators,
            weights,
            model,
            records::query_history,
            records::statistics,
            records::edit_record,
            records::retry_record,
            records::export_records,
            records::correction,
            reports::feedback,
            reports::notice,
            reports::diagnostic_log,
            reports::open_log_folder,
            reports::diagnostic_preview,
            reports::diagnostic_report,
            backup::backup_export,
            backup::backup_inspect,
            backup::backup_apply,
            backup::backup_cancel,
            backup::backup_open_folder,
            webdav::webdav_configure,
            webdav::webdav_list,
            webdav::webdav_restore,
            webdav::webdav_backup_now,
            webdav::webdav_progress,
            recording,
            remove_record
        ])
        .build(tauri::generate_context!())
        .expect("Cannot start SayIt Local");
    app.run(|app, event| match event {
        #[cfg(target_os = "macos")]
        tauri::RunEvent::Reopen { .. } => request_show(app),
        tauri::RunEvent::ExitRequested { api, .. } => updates::on_exit(app, api),
        tauri::RunEvent::Exit => {
            let state = app.state::<State>();
            stop_native(&state.tx, &state.core);
        }
        _ => (),
    });
}
