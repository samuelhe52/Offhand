use sayit_platform::Area;
use serde::Serialize;
use std::sync::Mutex;
use tauri::{AppHandle, Emitter, Manager};

#[derive(Clone, Serialize, Default)]
#[cfg_attr(test, derive(ts_rs::TS))]
#[serde(rename_all = "camelCase")]
pub struct View {
    pub phase: &'static str,
    #[cfg_attr(test, ts(type = "number"))]
    pub turn: u64,
    pub action: &'static str,
    #[cfg_attr(test, ts(type = "number"))]
    pub elapsed_ms: u64,
    pub level: f32,
    pub cleanup: Option<bool>,
    pub detail: String,
    pub text: String,
    pub locale: String,
    pub theme: String,
    pub wave: String,
    #[cfg_attr(test, ts(type = "CustomWave"))]
    pub custom: serde_json::Value,
    pub width: String,
    pub show_time: bool,
    pub caption: String,
    #[cfg_attr(test, ts(type = "number"))]
    pub remaining: u64,
    pub sources: Vec<String>,
}

#[derive(Clone, Copy, PartialEq)]
enum Layout {
    Hidden,
    Pill(u16),
    Caption,
    Message,
    Card,
}

impl View {
    fn layout(&self) -> Layout {
        match self.phase {
            "idle" | "" => Layout::Hidden,
            // Dismiss the overlay before the keyboard command. The recorder
            // remains busy and Escape stays active until delivery settles.
            #[cfg(target_os = "macos")]
            "inserting" => Layout::Hidden,
            "paste" | "answer" | "translation_error" => Layout::Card,
            "error" | "grace" | "empty" | "muted" | "interrupted" | "timeout" => Layout::Message,
            "recording" | "processing" if !self.caption.is_empty() => Layout::Caption,
            _ => Layout::Pill(match self.width.as_str() {
                "medium" => 280,
                "long" => 360,
                _ => 200,
            }),
        }
    }
}

fn frame(area: Area, layout: Layout) -> (f64, f64, f64, f64) {
    let (w, h): (f64, f64) = match layout {
        Layout::Pill(w) => (w as f64, 74.),
        Layout::Caption => (440., 184.),
        Layout::Message => (414., 150.),
        _ => (470., 318.),
    };
    let width = w.min(area.width);
    let height = h.min((area.height - 18.).max(1.));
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

fn accepts(rects: &[[f64; 4]], (x, y): (f64, f64)) -> bool {
    rects
        .iter()
        .any(|&[left, top, right, bottom]| x >= left && x < right && y >= top && y < bottom)
}

#[tauri::command]
pub fn overlay_hit(
    window: tauri::WebviewWindow,
    rects: Vec<[f64; 4]>,
    previous: Option<bool>,
) -> tauri::Result<bool> {
    if window.label() != "overlay" {
        return Ok(false);
    }
    #[cfg(target_os = "macos")]
    let hit = sayit_platform::window_pointer(window.ns_window()? as usize)
        .is_some_and(|point| accepts(&rects, point));
    #[cfg(windows)]
    let hit = {
        let origin = window.inner_position()?;
        let mouse = window.cursor_position()?;
        let point = physical_to_local(
            (origin.x.into(), origin.y.into()),
            (mouse.x, mouse.y),
            window.scale_factor()?,
        );
        accepts(&rects, point)
    };
    if Some(hit) != previous {
        window.set_ignore_cursor_events(!hit)?;
    }
    Ok(hit)
}

pub struct Panel(pub Mutex<View>);
impl Panel {
    pub fn send(&self, app: &AppHandle, view: View) {
        let mut previous = self.0.lock().unwrap();
        let layout = view.layout();
        let move_frame = layout != previous.layout() || previous.turn != view.turn;
        *previous = view.clone();
        drop(previous);
        let _ = app.emit("session", &view);
        if !move_frame {
            return;
        }
        let Some(panel) = app.get_webview_window("overlay") else {
            return;
        };
        let _ = app.run_on_main_thread(move || {
            if layout == Layout::Hidden {
                let _ = panel.hide();
                return;
            }
            #[cfg(windows)]
            let mut scale = None;
            let area = sayit_platform::area().or_else(|| {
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
            if let Some(area) = area {
                let (x, y, w, h) = frame(area, layout);
                #[cfg(target_os = "macos")]
                if let Ok(ptr) = panel.ns_window() {
                    sayit_platform::set_frame(ptr as usize, x, y, w, h);
                }
                #[cfg(windows)]
                {
                    let dpi = scale.unwrap_or_else(sayit_platform::monitor_scale);
                    let _ = panel.set_position(tauri::PhysicalPosition::new(
                        (x * dpi).round() as i32,
                        (y * dpi).round() as i32,
                    ));
                    let _ = panel.set_size(tauri::PhysicalSize::new(
                        (w * dpi).round() as u32,
                        (h * dpi).round() as u32,
                    ));
                }
            }
            let _ = panel.show();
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
                );
                assert_eq!(top + h, y + height - 18.);
                assert_eq!(left + w / 2., x + width / 2.);
            }
        }
    }
}
