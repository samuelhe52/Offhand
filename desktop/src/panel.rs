#[cfg(windows)]
use offhand_app::App;
use offhand_app::View;
use offhand_platform::Area;
use std::sync::Mutex;
#[cfg(windows)]
use std::time::{Duration, Instant};
use tauri::{AppHandle, Emitter, Manager, WebviewWindow};

#[derive(Clone, Copy, PartialEq)]
enum Layout {
    Hidden,
    Pill(u16),
    Caption,
    Message,
    Card,
}

fn layout_of(view: &View) -> Layout {
    match view.phase {
        "idle" | "" => Layout::Hidden,
        // Dismiss the overlay before the keyboard command. The recorder
        // remains busy and Escape stays active until delivery settles.
        #[cfg(target_os = "macos")]
        "inserting" => Layout::Hidden,
        "paste" | "answer" | "translation_error" => Layout::Card,
        "error" | "grace" | "empty" | "muted" | "interrupted" | "timeout" => Layout::Message,
        "recording" | "processing" if !view.caption.is_empty() => Layout::Caption,
        _ => Layout::Pill(match view.width.as_str() {
            "medium" => 280,
            "long" => 360,
            _ => 200,
        }),
    }
}

fn frame(area: Area, layout: Layout, zoom: f64) -> (f64, f64, f64, f64) {
    let (w, h): (f64, f64) = match layout {
        Layout::Pill(w) => (w as f64, 74.),
        Layout::Caption => (440., 184.),
        Layout::Message => (414., 150.),
        _ => (470., 318.),
    };
    let width = (w * zoom).min(area.width);
    let height = (h * zoom).min((area.height - 18.).max(1.));
    (
        area.x + (area.width - width) * 0.5,
        area.y + area.height - height - 18.,
        width,
        height,
    )
}

#[cfg(any(windows, test))]
fn physical_to_local(origin: (f64, f64), mouse: (f64, f64), scale: f64) -> (f64, f64) {
    ((mouse.0 - origin.0) / scale, (mouse.1 - origin.1) / scale)
}

/// The Windows text size setting enlarges CSS pixels beyond the display's scale.
#[cfg(any(windows, test))]
fn css_zoom(ratio: f64, scale: f64) -> f64 {
    let zoom = ratio / scale;
    if zoom.is_finite() && zoom > 0. {
        zoom.clamp(0.5, 4.)
    } else {
        1.
    }
}

/// An overlay on Windows has to be kept on top of other topmost windows, on the
/// display with the pointer, as large as its text and out of the foreground.
#[cfg(windows)]
struct Keeper {
    area: Area,
    zoom: f64,
    seen: f64,
    editor: usize,
    checked: Option<Instant>,
}
#[cfg(windows)]
static KEEPER: Mutex<Keeper> = Mutex::new(Keeper {
    area: Area {
        x: 0.,
        y: 0.,
        width: 0.,
        height: 0.,
    },
    zoom: 1.,
    seen: 1.,
    editor: 0,
    checked: None,
});

#[cfg(windows)]
fn keep(panel: &WebviewWindow, ratio: f64) -> tauri::Result<()> {
    let layout = layout_of(&panel.state::<App>().session());
    if layout == Layout::Hidden {
        return Ok(());
    }
    let own = panel.hwnd()?.0 as usize;
    let zoom = css_zoom(ratio, panel.scale_factor()?);
    let mut keeper = KEEPER.lock().unwrap();
    let front = offhand_platform::foreground();
    if front != own {
        keeper.editor = front;
    }
    let due = keeper
        .checked
        .is_none_or(|t| t.elapsed() >= Duration::from_millis(400));
    if due {
        keeper.checked = Some(Instant::now());
    }
    if due || front == own {
        offhand_platform::raise(own, keeper.editor);
    }
    // Just after a move the page still reports the previous display's ratio.
    let resized = (zoom - keeper.seen).abs() < 0.01 && (zoom - keeper.zoom).abs() >= 0.01;
    keeper.seen = zoom;
    if resized {
        keeper.zoom = zoom;
    }
    // A card stays where it is, so that the pointer can reach it.
    let moved =
        due && layout != Layout::Card && offhand_platform::area().is_some_and(|a| a != keeper.area);
    drop(keeper);
    if resized || moved {
        place(panel, layout);
    }
    Ok(())
}

/// WebView2 brings a window back with the last frame it painted, so let the page
/// paint its empty view before hiding it.
#[cfg(windows)]
fn hide_blank(app: &AppHandle, panel: WebviewWindow) {
    let _ = panel.set_ignore_cursor_events(true);
    let app = app.clone();
    std::thread::spawn(move || {
        std::thread::sleep(Duration::from_millis(80));
        let _ = app.run_on_main_thread(move || {
            let layout = layout_of(&panel.state::<App>().session());
            if layout == Layout::Hidden {
                let _ = panel.hide();
            }
        });
    });
}

fn place(panel: &WebviewWindow, layout: Layout) {
    #[cfg(windows)]
    let mut scale = None;
    let area = offhand_platform::area().or_else(|| {
        let screen = panel.primary_monitor().ok().flatten()?;
        let rect = screen.work_area();
        #[cfg(windows)]
        {
            scale = Some(screen.scale_factor());
        }
        let scale = screen.scale_factor();
        Some(Area {
            x: rect.position.x as f64 / scale,
            y: rect.position.y as f64 / scale,
            width: rect.size.width as f64 / scale,
            height: rect.size.height as f64 / scale,
        })
    });
    let Some(area) = area else {
        return;
    };
    #[cfg(target_os = "macos")]
    if let Ok(ptr) = panel.ns_window() {
        let (x, y, w, h) = frame(area, layout, 1.);
        offhand_platform::set_frame(ptr as usize, x, y, w, h);
    }
    #[cfg(windows)]
    {
        let dpi = scale.unwrap_or_else(offhand_platform::monitor_scale);
        let zoom = {
            let mut keeper = KEEPER.lock().unwrap();
            keeper.area = area;
            keeper.zoom
        };
        let (x, y, w, h) = frame(area, layout, zoom);
        // Reaching a display with another scale resizes the window on the way,
        // so repeat the same frame once it is there.
        for _ in 0..2 {
            let _ = panel.set_position(tauri::PhysicalPosition::new(
                (x * dpi).round() as i32,
                (y * dpi).round() as i32,
            ));
            let _ = panel.set_size(tauri::PhysicalSize::new(
                (w * dpi).ceil() as u32,
                (h * dpi).ceil() as u32,
            ));
        }
    }
}

fn accepts(rects: &[[f64; 4]], (x, y): (f64, f64)) -> bool {
    rects
        .iter()
        .any(|&[left, top, right, bottom]| x >= left && x < right && y >= top && y < bottom)
}

/// Lets clicks through the panel unless the pointer is over one of `rects`.
#[cfg_attr(not(windows), allow(unused_variables))]
pub fn hit(
    window: &WebviewWindow,
    rects: Vec<[f64; 4]>,
    ratio: f64,
    previous: Option<bool>,
) -> tauri::Result<bool> {
    #[cfg(windows)]
    keep(window, ratio)?;
    #[cfg(target_os = "macos")]
    let hit = offhand_platform::window_pointer(window.ns_window()? as usize)
        .is_some_and(|point| accepts(&rects, point));
    #[cfg(windows)]
    let hit = {
        let origin = window.inner_position()?;
        let mouse = window.cursor_position()?;
        let point = physical_to_local(
            (origin.x.into(), origin.y.into()),
            (mouse.x, mouse.y),
            ratio,
        );
        accepts(&rects, point)
    };
    if Some(hit) != previous {
        window.set_ignore_cursor_events(!hit)?;
    }
    Ok(hit)
}

/// The layout and turn on screen.
pub struct Panel(Mutex<(Layout, u64)>);

impl Default for Panel {
    fn default() -> Self {
        Self(Mutex::new((Layout::Hidden, 0)))
    }
}

impl Panel {
    pub fn send(&self, app: &AppHandle, view: &View) {
        let layout = layout_of(view);
        let next = (layout, view.turn);
        let previous = std::mem::replace(&mut *self.0.lock().unwrap(), next);
        let _ = app.emit("session", view);
        if next == previous {
            return;
        }
        let Some(panel) = app.get_webview_window("overlay") else {
            return;
        };
        #[cfg(windows)]
        if layout == Layout::Hidden {
            return hide_blank(app, panel);
        }
        let _ = app.run_on_main_thread(move || {
            if layout == Layout::Hidden {
                let _ = panel.hide();
                return;
            }
            place(&panel, layout);
            // tao shows windows with SW_SHOW, which may also activate them.
            #[cfg(windows)]
            let editor = offhand_platform::foreground();
            let _ = panel.show();
            #[cfg(windows)]
            if let Ok(window) = panel.hwnd() {
                KEEPER.lock().unwrap().editor = editor;
                offhand_platform::raise(window.0 as usize, editor);
            }
        });
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn negative_screen_origins_and_high_dpi_keep_clear_space_click_through() {
        let buttons = [[4., 40., 30., 66.], [178., 40., 204., 66.]];
        let hit = |mouse| accepts(&buttons, physical_to_local((-1200., 20.), mouse, 2.));
        assert!(!hit((-1000., 110.)));
        assert!(hit((-1180., 110.)));
        assert!(hit((-840., 110.)));
    }
    #[test]
    fn content_points_use_fractional_css_bounds_without_display_scaling() {
        let button = [[178.5, 40., 204., 66.]];
        assert!(accepts(&button, (178.5, 40.)));
        assert!(accepts(&button, (203.5, 65.5)));
        assert!(!accepts(&button, (178., 40.)));
        assert!(!accepts(&button, (204., 66.)));
    }
    #[test]
    fn a_larger_windows_text_size_grows_the_overlay_upwards_within_the_display() {
        let area = Area {
            x: 0.,
            y: 0.,
            width: 1707.,
            height: 879.,
        };
        // 123% on a 150% display, as measured by WebView2.
        let zoom = css_zoom(1.8427, 1.5);
        let (_, top, _, height) = frame(area, Layout::Pill(200), 1.);
        let (_, zoomed_top, width, zoomed) = frame(area, Layout::Pill(200), zoom);
        assert_eq!(zoomed_top + zoomed, top + height);
        assert!(zoomed / zoom >= 74. && width / zoom >= 200.);
        let (x, y, w, h) = frame(area, Layout::Card, 4.);
        assert!(x >= 0. && y >= 0. && x + w <= 1707. && y + h <= 879.);
        assert_eq!(css_zoom(0., 1.5), 1.);
        assert_eq!(css_zoom(1.5, 0.), 1.);
    }
    #[test]
    fn a_card_and_a_pill_share_the_same_bottom_edge_on_offset_displays() {
        for (x, y, width, height) in [
            (0., 30., 1280., 740.),
            (-1728., -132., 1728., 1024.),
            (1440., 170., 1920., 980.),
        ] {
            for layout in [
                Layout::Card,
                Layout::Pill(200),
                Layout::Message,
                Layout::Caption,
                Layout::Pill(360),
            ] {
                let (left, top, w, h) = frame(
                    Area {
                        x,
                        y,
                        width,
                        height,
                    },
                    layout,
                    1.,
                );
                assert_eq!(top + h, y + height - 18.);
                assert_eq!(left + w / 2., x + width / 2.);
            }
        }
    }
}
