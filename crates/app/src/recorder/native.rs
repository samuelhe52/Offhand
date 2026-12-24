use super::{Feedback, History, Host, Message, Turn, Update};
use crate::{preferences::Preferences, store::MAX_SECONDS, view::Phase, App, View};
use serde_json::Value;
use std::sync::{
    atomic::Ordering,
    mpsc::{Receiver, Sender},
};

struct Desktop {
    app: App,
    view: View,
}

pub(crate) fn start(app: App, rx: Receiver<Message>, tx: Sender<Message>) {
    let core = app.core.clone();
    let maintenance = app.maintenance.clone();
    let view = app.session();
    super::spawn(Desktop { app, view }, core, maintenance, rx, tx);
}

impl Host for Desktop {
    fn recognition_settings(&self) -> Result<(Preferences, Option<offhand_speech::Lease>), String> {
        self.app.recognition_settings()
    }

    fn choose_preset(&self, id: &str) -> Result<(), String> {
        self.app.choose_preset(id)
    }

    fn toggle_ai(&self) -> Result<(), String> {
        self.app.toggle_ai()
    }

    fn copy_result(&self, turn: Turn) -> Result<(), String> {
        self.app.copy_result(turn)
    }

    fn log(&self, level: &str, event: &str) {
        crate::reports::log(&self.app, level, event);
    }

    fn history(&self, change: History) {
        let shell = &self.app.shell;
        match change {
            History::Changed => shell.emit("history-changed", Value::Null),
            History::RecordingFailed => {
                self.log("error", "storage_error");
                shell.emit("storage-error", "Could not save this recording".into());
            }
            History::ResultFailed => {
                shell.emit("storage-error", "Could not save the result".into());
            }
        }
    }

    fn present(&mut self, update: Update<'_>) {
        let previous = self.view.phase;
        if !apply(&mut self.view, update) {
            return;
        }
        let phase = self.view.phase;
        if phase != previous {
            if let Some(listener) = self.app.keys.lock().unwrap().as_ref() {
                listener
                    .set_cleanup_enabled(phase == Phase::Recording && self.view.cleanup.is_some());
                listener.set_cancel_enabled(phase != Phase::Idle);
                listener.set_copy_enabled(phase == Phase::Paste);
            }
            self.app.busy.store(phase.busy(), Ordering::Release);
        }
        *self.app.view.lock().unwrap() = self.view.clone();
        self.app.shell.present(&self.view);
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
                detail: if action == "translate" {
                    prefs.text("translate.targetLanguage", "en").into()
                } else {
                    String::new()
                },
                wave: prefs.text("overlayWaveTheme", "black-rainbow").into(),
                width: prefs.text("overlayWidth", "short").into(),
                custom: prefs.extra.get("overlayWaveCustom").cloned().unwrap_or_else(|| {
                    serde_json::json!({"mode":"gradient","from":"#a78bfa","to":"#f472b6"})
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
                Phase::Idle
            }
            Update::Preparing => Phase::Preparing,
            Update::Recording {
                elapsed_ms,
                level,
                cleanup,
            } => {
                view.cleanup = cleanup;
                view.elapsed_ms = elapsed_ms;
                view.seconds_left = u64::from(MAX_SECONDS).saturating_sub(elapsed_ms / 1000);
                view.level = level;
                Phase::Recording
            }
            Update::Caption(text) => {
                view.caption = text;
                // While recording the next meter tick will publish the caption.
                return view.phase == Phase::Processing;
            }
            Update::Processing => {
                view.remaining = 0;
                Phase::Processing
            }
            Update::Writing => {
                view.detail = "ai".into();
                Phase::Processing
            }
            Update::Grace(remaining) => {
                view.remaining = remaining;
                Phase::Grace
            }
            Update::Inserting => Phase::Inserting,
            Update::CopyFailed(detail) => {
                view.detail = detail;
                Phase::Paste
            }
            Update::Feedback(feedback) => {
                let (phase, text, detail) = match feedback {
                    Feedback::Interrupted => (Phase::Interrupted, String::new(), String::new()),
                    Feedback::Muted => (Phase::Muted, String::new(), String::new()),
                    Feedback::Timeout => (Phase::Timeout, String::new(), String::new()),
                    Feedback::Empty => (Phase::Empty, String::new(), String::new()),
                    Feedback::Error(detail) => (Phase::Error, String::new(), detail),
                    Feedback::Paste { text, detail } => (Phase::Paste, text, detail),
                    Feedback::TranslationError { text, detail } => {
                        (Phase::TranslationError, text, detail)
                    }
                    Feedback::Answer {
                        text,
                        question,
                        sources,
                    } => {
                        view.sources = sources;
                        (Phase::Answer, text, question)
                    }
                };
                view.text = text;
                view.detail = detail;
                phase
            }
        };
    if view.phase != Phase::Recording {
        view.cleanup = None;
    }
    view.thinking =
        view.phase == Phase::Processing && (view.detail == "ai" || view.action != "dictate");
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
        assert_eq!(view.phase, Phase::Processing);
    }

    #[test]
    fn a_recording_says_when_it_will_stop() {
        let mut view = View::default();
        for (elapsed_ms, left) in [(0, 300), (299_900, 1), (301_000, 0)] {
            let update = Update::Recording {
                elapsed_ms,
                level: 0.,
                cleanup: None,
            };
            apply(&mut view, update);
            assert_eq!(view.seconds_left, left);
        }
    }

    #[test]
    fn the_ai_is_at_work_only_once_there_is_something_for_it() {
        let mut view = View {
            action: "dictate",
            ..View::default()
        };
        apply(&mut view, Update::Processing);
        assert!(!view.thinking);
        apply(&mut view, Update::Writing);
        assert!(view.thinking);
        apply(&mut view, Update::Inserting);
        assert!(!view.thinking);
        view.action = "ask";
        view.detail.clear();
        apply(&mut view, Update::Processing);
        assert!(view.thinking);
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
