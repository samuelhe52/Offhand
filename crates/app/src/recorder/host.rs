use super::{Feedback, History, Update};
use crate::{
    store::MAX_SECONDS,
    view::{CardAppearance, Phase},
    App, View,
};
use serde_json::Value;
use std::sync::atomic::Ordering;

/// What the recorder tells the rest of the app.
pub(super) struct Host {
    pub(super) app: App,
    view: View,
    appearance: Option<CardAppearance>,
}

impl Host {
    pub(super) fn new(app: App) -> Self {
        let view = app.session();
        Host {
            app,
            view,
            appearance: None,
        }
    }

    pub(super) fn log(&self, level: &str, event: &str) {
        crate::reports::log(&self.app, level, event);
    }

    pub(super) fn history(&self, change: History) {
        let shell = &self.app.shell;
        match change {
            History::Changed => shell.emit("history-changed", Value::Null),
            History::RecordingFailed => {
                self.log("error", "storage_error");
                shell.emit("storage-error", "recording_not_saved".into());
            }
            History::ResultFailed => {
                shell.emit("storage-error", "result_not_saved".into());
            }
        }
    }

    pub(super) fn present(&mut self, update: Update<'_>) {
        // Use the same settings snapshot as the pill, without cloning and
        // sending card colors on every microphone tick.
        if let Update::Turn { prefs, .. } = &update {
            self.appearance = Some(CardAppearance {
                accent_color: prefs.text("accentColor").into(),
                color_style: prefs.text("colorStyle").into(),
            });
        } else if matches!(update, Update::Feedback(_)) {
            self.view.appearance = self.appearance.take();
        }
        let previous = self.view.phase;
        if !apply(&mut self.view, update) {
            return;
        }
        let phase = self.view.phase;
        // First, because `select_result` trusts it.
        *self.app.view.lock().unwrap() = self.view.clone();
        if phase != previous {
            self.app.selected.lock().unwrap().clear();
            if let Some(listener) = self.app.keys.lock().unwrap().as_ref() {
                listener
                    .set_cleanup_enabled(phase == Phase::Recording && self.view.cleanup.is_some());
                listener.set_escape(self.view.escape());
                listener.set_copy_enabled(phase == Phase::Paste);
            }
            self.app.busy.store(phase.busy(), Ordering::Release);
        }
        self.app.shell.present(&self.view);
    }
}

// Return true only when the overlay should receive a new frame.
fn apply(view: &mut View, update: Update<'_>) -> bool {
    view.phase = match update {
        Update::Turn { id, action, prefs } => {
            *view = View {
                turn: id,
                action,
                locale: prefs.locale.clone(),
                detail: if action == "translate" {
                    prefs.text("translate.targetLanguage").into()
                } else {
                    String::new()
                },
                wave: prefs.text("overlayWaveTheme").into(),
                width: prefs.text("overlayWidth").into(),
                custom: prefs.parts("overlayWaveCustom").into(),
                show_time: prefs.flag("overlayShowDuration"),
                ..View::default()
            };
            return false;
        }
        Update::Idle => {
            view.appearance = None;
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
        Update::CancelHint(show) => {
            view.cancel_hint = show;
            view.phase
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
            view.phase
        }
        Update::Feedback(feedback) => {
            let (phase, text, detail) = match feedback {
                Feedback::Interrupted => (Phase::Interrupted, String::new(), String::new()),
                Feedback::Muted => (Phase::Muted, String::new(), String::new()),
                Feedback::Timeout => (Phase::Timeout, String::new(), String::new()),
                Feedback::Empty => (Phase::Empty, String::new(), String::new()),
                Feedback::FormattedEmpty => (Phase::Empty, String::new(), "formatted".into()),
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
    if !view.phase.busy() {
        view.cancel_hint = false;
    }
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
    fn a_failed_paste_keeps_the_turns_appearance_through_insertion() {
        let folder = tempfile::tempdir().unwrap();
        let (app, _) = crate::app::tests::copying(folder.path());
        let mut host = Host::new(app);
        let prefs = serde_json::from_value(serde_json::json!({
            "accentColor": "#e0457b", "colorStyle": "soft"
        }))
        .unwrap();
        host.present(Update::Turn {
            id: 1,
            action: "dictate",
            prefs: &prefs,
        });
        host.present(Update::Processing);
        host.present(Update::Inserting);
        let inserting = serde_json::to_value(host.app.session()).unwrap();
        assert_eq!(inserting["busy"], true);
        #[cfg(target_os = "macos")]
        assert_eq!(inserting["kind"], "working");
        #[cfg(windows)]
        assert_eq!(inserting["kind"], "hidden");
        host.present(Update::Feedback(Feedback::Paste {
            text: "words".into(),
            detail: String::new(),
        }));
        let frame = serde_json::to_value(host.app.session()).unwrap();
        assert_eq!(frame["appearance"]["accentColor"], "#e0457b");
        assert_eq!(frame["appearance"]["colorStyle"], "soft");
    }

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
        apply(&mut view, Update::CopyFailed("in use".into()));
        assert_eq!(view.phase, Phase::Answer);
        assert_eq!(view.detail, "in use");
        apply(&mut view, Update::Idle);
        assert!(view.text.is_empty() && view.detail.is_empty() && view.sources.is_empty());
    }
}
