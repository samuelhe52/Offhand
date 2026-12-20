use super::{Feedback, History, Host, Message, Turn, Update};
use crate::{panel::View, preferences::Preferences, State};
use std::sync::{
    atomic::Ordering,
    mpsc::{Receiver, Sender},
};
use tauri::{AppHandle, Emitter, Manager};

// Live capture and synchronous History retries share the desktop executor.
pub(crate) fn runtime() -> tokio::runtime::Handle {
    let tauri::async_runtime::RuntimeHandle::Tokio(handle) = tauri::async_runtime::handle();
    handle
}

struct Desktop {
    app: AppHandle,
    view: View,
}

pub fn start(app: AppHandle, rx: Receiver<Message>, tx: Sender<Message>) {
    let state = app.state::<State>();
    let core = state.core.clone();
    let maintenance = state.maintenance.clone();
    let view = View {
        phase: "idle",
        ..View::default()
    };
    super::spawn(Desktop { app, view }, core, maintenance, rx, tx);
}

impl Host for Desktop {
    fn recognition_settings(&self) -> Result<(Preferences, Option<sayit_speech::Lease>), String> {
        self.app.state::<State>().recognition_settings()
    }

    fn choose_preset(&self, id: &str) -> Result<(), String> {
        crate::choose_preset(&self.app, id)
    }

    fn toggle_ai(&self) -> Result<(), String> {
        crate::toggle_ai(&self.app)
    }

    fn copy_result(&self, turn: Turn) -> Result<(), String> {
        crate::copy_result(self.app.clone(), self.app.state::<State>(), turn)
    }

    fn availability(&self, prefs: &Preferences, available: bool) {
        let _ = crate::services::availability(&self.app, prefs, available);
    }

    fn log(&self, level: &str, event: &str) {
        crate::reports::log(&self.app, level, event);
    }

    fn history(&self, change: History) {
        match change {
            History::Changed => {
                let _ = self.app.emit_to("main", "history-changed", ());
            }
            History::Removed => {
                let _ = self.app.emit("history-changed", ());
            }
            History::RecordingFailed => {
                self.log("error", "storage_error");
                let _ = self
                    .app
                    .emit_to("main", "storage-error", "Could not save this recording");
            }
            History::ResultFailed => {
                let _ = self
                    .app
                    .emit_to("main", "storage-error", "Could not save the result");
            }
        }
    }

    fn present(&mut self, update: Update<'_>) {
        let previous = self.view.phase;
        if !apply(&mut self.view, update) {
            return;
        }
        let state = self.app.state::<State>();
        let phase = self.view.phase;
        if phase != previous {
            if let Some(listener) = state.keys.lock().unwrap().as_ref() {
                listener.set_cleanup_enabled(phase == "recording" && self.view.cleanup.is_some());
                listener.set_cancel_enabled(phase != "idle");
                listener.set_copy_enabled(phase == "paste");
            }
            state.busy.store(
                matches!(
                    phase,
                    "preparing" | "recording" | "processing" | "grace" | "inserting"
                ),
                Ordering::Release,
            );
        }
        state.panel.send(&self.app, self.view.clone());
    }
}

// Return true only when the overlay should receive a new frame.
fn apply(view: &mut View, update: Update<'_>) -> bool {
    view.phase =
        match update {
            Update::Turn { id, action, prefs } => {
                *view = View {
                turn: id,
                action,
                locale: prefs.locale.clone(),
                theme: prefs.theme.clone(),
                detail: if action == "translate" {
                    prefs.text("translate.targetLanguage", "en").into()
                } else {
                    String::new()
                },
                wave: prefs.text("overlayWaveTheme", "black-rainbow").into(),
                width: prefs.text("overlayWidth", "short").into(),
                custom: prefs.extra.get("overlayWaveCustom").cloned().unwrap_or_else(|| {
                    serde_json::json!({"mode":"gradient","from":"#60a5fa","to":"#e879f9"})
                }),
                show_time: prefs.flag("overlayShowDuration", true),
                ..View::default()
            };
                return false;
            }
            Update::Idle => {
                view.text.clear();
                view.detail.clear();
                view.caption.clear();
                view.sources.clear();
                view.remaining = 0;
                view.level = 0.;
                view.elapsed_ms = 0;
                "idle"
            }
            Update::Preparing => "preparing",
            Update::Recording {
                elapsed_ms,
                level,
                cleanup,
            } => {
                view.cleanup = cleanup;
                view.elapsed_ms = elapsed_ms;
                view.level = level;
                "recording"
            }
            Update::Caption(text) => {
                view.caption = text;
                // While recording the next meter tick will publish the caption.
                return view.phase == "processing";
            }
            Update::Processing => {
                view.remaining = 0;
                "processing"
            }
            Update::Writing => {
                view.detail = "ai".into();
                "processing"
            }
            Update::Grace(remaining) => {
                view.remaining = remaining;
                "grace"
            }
            Update::Inserting => "inserting",
            Update::CopyFailed(detail) => {
                view.detail = detail;
                "paste"
            }
            Update::Feedback(feedback) => {
                let (phase, text, detail) = match feedback {
                    Feedback::Interrupted => ("interrupted", String::new(), String::new()),
                    Feedback::Muted => ("muted", String::new(), String::new()),
                    Feedback::Timeout => ("timeout", String::new(), String::new()),
                    Feedback::Empty => ("empty", String::new(), String::new()),
                    Feedback::Error(detail) => ("error", String::new(), detail),
                    Feedback::Paste { text, detail } => ("paste", text, detail),
                    Feedback::TranslationError { text, detail } => {
                        ("translation_error", text, detail)
                    }
                    Feedback::Answer {
                        text,
                        question,
                        sources,
                    } => {
                        view.sources = sources;
                        ("answer", text, question)
                    }
                };
                view.text = text;
                view.detail = detail;
                phase
            }
        };
    if view.phase != "recording" {
        view.cleanup = None;
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn captions_follow_meter_frames_until_the_microphone_closes() {
        let mut view = View::default();
        apply(&mut view, Update::Preparing);
        assert!(!apply(&mut view, Update::Caption("partial".into())));
        assert!(apply(
            &mut view,
            Update::Recording {
                elapsed_ms: 600,
                level: 0.4,
                cleanup: Some(true),
            }
        ));
        assert_eq!(view.caption, "partial");
        assert_eq!(view.cleanup, Some(true));
        apply(&mut view, Update::Processing);
        assert_eq!(view.cleanup, None);
        assert!(apply(&mut view, Update::Caption("complete".into())));
        assert_eq!(view.caption, "complete");
        assert_eq!(view.phase, "processing");
    }

    #[test]
    fn answer_clears_grace_countdown_and_dismissal_removes_private_content() {
        let mut view = View::default();
        apply(&mut view, Update::Grace(8));
        apply(&mut view, Update::Processing);
        assert_eq!(view.remaining, 0);
        apply(
            &mut view,
            Update::Feedback(Feedback::Answer {
                text: "answer".into(),
                question: "question".into(),
                sources: vec!["source".into()],
            }),
        );
        assert_eq!(view.detail, "question");
        assert_eq!(view.text, "answer");
        assert_eq!(view.sources, ["source"]);
        apply(&mut view, Update::Idle);
        assert!(view.text.is_empty() && view.detail.is_empty() && view.sources.is_empty());
    }
}
