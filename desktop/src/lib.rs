mod panel;

use offhand_app::{panel_may, App, Report, Shell, View};
use panel::Panel;
use serde_json::Value;
use std::{path::Path, sync::Mutex};
use tauri::{
    ipc::{Invoke, InvokeBody, InvokeResolver, Response},
    menu::{Menu, MenuItem},
    tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent},
    AppHandle, Emitter, Manager, Wry,
};
use tauri_plugin_autostart::ManagerExt as AutoStart;
use tauri_plugin_clipboard_manager::ClipboardExt;
use tauri_plugin_dialog::DialogExt;
use tauri_plugin_opener::OpenerExt;

fn message(error: impl std::fmt::Display) -> String {
    error.to_string()
}

struct Desktop {
    app: AppHandle,
    panel: Panel,
}

impl Shell for Desktop {
    fn emit(&self, event: &str, payload: Value) {
        let _ = self.app.emit_to("main", event, payload);
    }
    fn present(&self, view: &View) {
        self.panel.send(&self.app, view);
    }
    fn copy(&self, text: String) -> Result<(), String> {
        self.app.clipboard().write_text(text).map_err(message)
    }
    fn open_url(&self, url: &str) -> Result<(), String> {
        self.app
            .opener()
            .open_url(url, None::<&str>)
            .map_err(message)
    }
    fn open_path(&self, path: &Path) -> Result<(), String> {
        self.app
            .opener()
            .open_path(path.to_string_lossy(), None::<&str>)
            .map_err(message)
    }
    fn reveal(&self, path: &Path) -> Result<(), String> {
        self.app.opener().reveal_item_in_dir(path).map_err(message)
    }
    fn opens_at_login(&self) -> Result<bool, String> {
        self.app.autolaunch().is_enabled().map_err(message)
    }
    fn set_open_at_login(&self, on: bool) -> Result<(), String> {
        let login = self.app.autolaunch();
        if on { login.enable() } else { login.disable() }.map_err(message)
    }
    fn localize(&self, chinese: bool) {
        #[cfg(target_os = "macos")]
        if let Ok(menu) = application_menu(&self.app, chinese) {
            let _ = self.app.set_menu(menu);
        }
        refresh_tray(&self.app, chinese);
    }
}

/// Passes a page's request to the core, apart from the few that need a window,
/// a dialog or raw bytes.
fn handle(invoke: Invoke<Wry>) -> bool {
    let Invoke {
        message: request,
        resolver,
        ..
    } = invoke;
    let page = request.webview_ref().label().to_owned();
    let handle = request.webview_ref().app_handle().clone();
    let Some(app) = handle.try_state::<App>().map(|app| app.inner().clone()) else {
        resolver.reject("Offhand is still starting");
        return true;
    };
    let name = request.command();
    let args = match request.payload() {
        InvokeBody::Json(args) => args.clone(),
        InvokeBody::Raw(raw) if page == "main" && name == "diagnostic_report" => {
            save_report(handle, &app, raw, resolver);
            return true;
        }
        InvokeBody::Raw(_) => {
            resolver.reject("Unexpected data");
            return true;
        }
    };
    if page == "overlay" && name == "overlay_hit" {
        resolver.respond(overlay_hit(&handle, &args).map_err(Into::into));
    } else if page != "main" && !panel_may(name, &args) {
        resolver.reject("Open Offhand to use this command");
    } else if name == "recording" {
        let id = args["id"].as_str().unwrap_or_default().to_owned();
        tauri::async_runtime::spawn_blocking(move || {
            resolver.respond(app.recording(&id).map(Response::new).map_err(Into::into))
        });
    } else {
        app.call(name, args, move |reply| {
            resolver.respond(reply.map_err(Into::into))
        });
    }
    true
}

fn overlay_hit(app: &AppHandle, args: &Value) -> Result<bool, String> {
    let window = app
        .get_webview_window("overlay")
        .ok_or("The panel is closed")?;
    let rects = serde_json::from_value(args["rects"].clone()).map_err(message)?;
    let ratio = args["ratio"].as_f64().unwrap_or(1.);
    panel::hit(&window, rects, ratio, args["previous"].as_bool()).map_err(message)
}

/// Replies false when the save dialog is dismissed.
fn save_report(handle: AppHandle, app: &App, raw: &[u8], resolver: InvokeResolver<Wry>) {
    let report = match app.report(raw) {
        Ok(report) => report,
        Err(error) => return resolver.reject(error),
    };
    let label = if app.in_chinese() {
        "诊断包"
    } else {
        "Diagnostics archive"
    };
    tauri::async_runtime::spawn_blocking(move || {
        let path = handle
            .dialog()
            .file()
            .set_file_name(Report::file_name())
            .add_filter(label, &["zip"])
            .blocking_save_file();
        let saved = path.map_or(Ok(false), |path| {
            let path = path.into_path().map_err(message)?;
            report.save(&path).map(|()| true)
        });
        resolver.respond(saved.map_err(Into::into));
    });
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
#[cfg(target_os = "macos")]
fn application_menu(app: &AppHandle, zh: bool) -> tauri::Result<Menu<tauri::Wry>> {
    use tauri::menu::{PredefinedMenuItem as Native, Submenu};
    let label = |en: &'static str, cn: &'static str| if zh { cn } else { en };
    let offhand = Submenu::with_items(
        app,
        "Offhand",
        true,
        &[
            &MenuItem::with_id(
                app,
                "app-about",
                label("About Offhand", "关于 Offhand"),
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
            &Native::hide(app, Some(label("Hide Offhand", "隐藏 Offhand")))?,
            &Native::hide_others(app, Some(label("Hide Others", "隐藏其他")))?,
            &Native::show_all(app, Some(label("Show All", "全部显示")))?,
            &Native::separator(app)?,
            // AppKit's built-in terminate: bypasses ExitRequested.
            &MenuItem::with_id(
                app,
                "app-quit",
                label("Quit Offhand", "退出 Offhand"),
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
    Menu::with_items(app, &[&offhand, &edit, &window])
}

fn tray_menu(app: &AppHandle, zh: bool) -> tauri::Result<Menu<tauri::Wry>> {
    let label = |en: &'static str, cn: &'static str| if zh { cn } else { en };
    let item = |id: &str, title: &str| MenuItem::with_id(app, id, title, true, None::<&str>);
    let show = item("open", label("Open Offhand", "打开 Offhand"))?;
    let capture = item("toggle", label("Start / stop dictation", "开始或停止听写"))?;
    let ai = item(
        "toggle-default-ai",
        label("Toggle default AI cleanup", "切换默认 AI 整理"),
    )?;
    let quit = item("quit", label("Quit", "退出"))?;
    Menu::with_items(app, &[&show, &capture, &ai, &quit])
}
fn refresh_tray(app: &AppHandle, zh: bool) {
    if let (Some(tray), Ok(menu)) = (app.tray_by_id("offhand"), tray_menu(app, zh)) {
        let _ = tray.set_menu(Some(menu));
    }
}

// Windows scales a tray icon poorly, so start from the size it will show.
#[cfg(not(target_os = "macos"))]
fn tray_icon(app: &AppHandle) -> tauri::Result<tauri::image::Image<'static>> {
    let scale = app
        .primary_monitor()?
        .map_or(1., |screen| screen.scale_factor());
    tauri::image::Image::from_bytes(match scale {
        1.75.. => include_bytes!("../icons/tray-32.png").as_slice(),
        1.375.. => include_bytes!("../icons/tray-24.png"),
        1.125.. => include_bytes!("../icons/tray-20.png"),
        _ => include_bytes!("../icons/tray-16.png"),
    })
}
fn tray(app: &AppHandle, zh: bool) -> tauri::Result<()> {
    let menu = tray_menu(app, zh)?;
    let tray = TrayIconBuilder::with_id("offhand");
    #[cfg(target_os = "macos")]
    let tray = tray.icon_templated(tauri::image::Image::from_bytes(include_bytes!(
        "../icons/tray-template.png"
    ))?);
    #[cfg(not(target_os = "macos"))]
    let tray = tray.icon(tray_icon(app)?);
    tray.tooltip("Offhand")
        .menu(&menu)
        .show_menu_on_left_click(cfg!(target_os = "macos"))
        .on_menu_event(|app, e| match e.id.as_ref() {
            "open" => reveal(app),
            "quit" => app.exit(0),
            action @ ("toggle" | "toggle-default-ai") => {
                let _ = app.state::<App>().command(action, None);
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

fn setup(app: &mut tauri::App) -> Result<(), Box<dyn std::error::Error>> {
    #[cfg(windows)]
    if let Some(main) = app.get_webview_window("main") {
        main.set_decorations(false)?;
    }
    let opened = App::open(
        app.path().app_local_data_dir()?,
        Desktop {
            app: app.handle().clone(),
            panel: Panel::default(),
        },
    )?;
    app.manage(opened.app);
    #[cfg(target_os = "macos")]
    {
        app.set_menu(application_menu(app.handle(), opened.chinese)?)?;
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
    tray(app.handle(), opened.chinese)?;
    let background = std::env::args().any(|arg| arg == "--background");
    let hidden = opened.may_hide && (opened.start_hidden || background);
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
        .plugin(tauri_plugin_opener::init())
        .plugin(tauri_plugin_clipboard_manager::init())
        .plugin(
            tauri_plugin_autostart::Builder::new()
                .arg("--background")
                .app_name("Offhand")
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
                    if let Some(app) = window.try_state::<App>() {
                        app.pause_shortcuts(false)
                    }
                }
            }
        })
        .invoke_handler(handle)
        .build(tauri::generate_context!())
        .expect("Cannot start Offhand");
    app.run(|app, event| match event {
        #[cfg(target_os = "macos")]
        tauri::RunEvent::Reopen { .. } => request_show(app),
        tauri::RunEvent::Exit => app.state::<App>().stop(),
        _ => (),
    });
}
