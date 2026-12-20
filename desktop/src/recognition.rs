use crate::{
    policy::{self, Plan},
    preferences::Preferences,
    recorder::{runtime, Message},
    store::message,
    Core,
};
use sayit_routes::{
    files, live, managed, Captions, Cloud, ManagedResult, ServerRequest, Stop, Transcript,
};
use std::{
    sync::{mpsc::Sender, Arc},
    time::Duration,
};
use tokio::sync::{mpsc, oneshot};

#[cfg(test)]
mod tests {
    use super::*;
    fn core() -> (tempfile::TempDir, Core) {
        let dir = tempfile::tempdir().unwrap();
        let core = Core {
            store: crate::store::Store::open(dir.path()).unwrap(),
            models: crate::models::Models::new(dir.path().join("weights")).unwrap(),
            engine: sayit_speech::Engine::new(),
        };
        (dir, core)
    }

    #[test]
    fn cleanup_changes_only_this_dictation_and_respects_the_speech_threshold() {
        let (_dir, core) = core();
        for default in [false, true] {
            let saved = Arc::new(Preferences {
                ai_enabled: default,
                ai_min_duration_sec: 1.,
                ..Default::default()
            });
            let mut turn = saved.clone();
            let mut session =
                Session::new(&core, &turn, Plan::new(&turn, "dictate", None), None).unwrap();
            for expected in [!default, default, !default] {
                session.toggle_cleanup(&mut turn);
                assert_eq!(session.cleanup(&turn), Some(expected));
                assert_eq!(
                    session.plan.skip(&turn, Some(16000), false),
                    (!expected).then_some("ai_off")
                );
                assert_eq!(
                    session.plan.skip(&turn, Some(8000), false),
                    Some(if expected {
                        "speech_below_min"
                    } else {
                        "ai_off"
                    })
                );
                assert_eq!(saved.ai_enabled, default);
            }
            for action in ["ask", "translate", "selection"] {
                let mut other =
                    Session::new(&core, &saved, Plan::new(&saved, action, None), None).unwrap();
                let mut next = saved.clone();
                other.toggle_cleanup(&mut next);
                assert_eq!(other.cleanup(&next), None);
                assert_eq!(next.ai_enabled, default);
            }
        }
    }

    #[tokio::test]
    async fn only_late_opt_in_on_a_legacy_stream_needs_replay_time() {
        let (_dir, core) = core();
        for supported in [true, false] {
            let mut p = Preferences {
                work_mode: "server".into(),
                shortcut_toggle_ai: "F5".into(),
                context_aware_writing_enabled: true,
                ..Default::default()
            };
            p.extra
                .insert("server.url".into(), "http://localhost".into());
            let mut p = Arc::new(p);
            let mut session = Session::new(
                &core,
                &p,
                Plan::new(&p, "dictate", None),
                Some((std::sync::mpsc::channel().0, 1)),
            )
            .unwrap();
            assert!(session.server.as_ref().unwrap().disable_ai);
            session.toggle_cleanup(&mut p);
            assert!(!session.server.as_ref().unwrap().disable_ai);
            assert!(session.server.as_ref().unwrap().context.is_none());
            session.toggle_cleanup(&mut p);
            let (ack, ready) = oneshot::channel();
            session.deferred = Some(ready);
            session.live = Some(Live {
                tx: None,
                stop: None,
                task: tokio::spawn(std::future::pending()),
            });
            if supported {
                ack.send(()).unwrap();
            }
            session.toggle_cleanup(&mut p);
            assert!(p.ai_enabled);
            assert_eq!(
                session.finish_capture(16000, p.ai_enabled),
                if supported {
                    Duration::ZERO
                } else {
                    Duration::from_secs(1)
                }
            );
            assert_eq!(session.server.is_none(), supported);
        }
    }

    #[test]
    fn no_live_upload_when_captions_are_off() {
        let (_dir, core) = core();
        let mut p = Preferences {
            work_mode: "cloud_api".into(),
            ..Default::default()
        };
        p.extra
            .insert("streamingDisplayEnabled".into(), false.into());
        p.extra
            .insert("cloudAsr.activeProfileId".into(), "file".into());
        p.extra.insert(
            "cloudAsr.profiles".into(),
            serde_json::json!([{"id":"file","provider":"openai","model":"gpt-live-transcribe","apiKey":"fixture-only"}]),
        );
        let mut session = Session::new(&core, &p, Plan::new(&p, "dictate", None), None).unwrap();
        assert!(session.cloud.as_ref().unwrap().model.live);
        session.push(&[100; 8000], 0);
        assert!(
            session.live.is_none(),
            "Audio would be sent to the realtime endpoint before stop"
        );
    }
}

pub enum Recognized {
    Asr(Transcript),
    Managed(ManagedResult),
}
type Response = Result<Recognized, String>;
struct Live {
    tx: Option<mpsc::UnboundedSender<Vec<i16>>>,
    stop: Option<oneshot::Sender<Stop>>,
    task: tokio::task::JoinHandle<Response>,
}
impl Drop for Live {
    fn drop(&mut self) {
        self.task.abort()
    }
}
pub struct Session {
    pub plan: Plan,
    cloud: Option<Cloud>,
    server: Option<ServerRequest>,
    live: Option<Live>,
    deferred: Option<oneshot::Receiver<()>>,
    switchable: bool,
    events: Option<(Sender<Message>, u64)>,
    captions: bool,
}
impl Session {
    pub fn new(
        core: &Core,
        p: &Preferences,
        plan: Plan,
        events: Option<(Sender<Message>, u64)>,
    ) -> Result<Self, String> {
        let cloud = if p.work_mode == "cloud_api" {
            Some(policy::cloud(p, plan.words.clone())?)
        } else {
            None
        };
        let server = if p.work_mode == "server" {
            let url = managed::http_base(p.text("server.url", ""))?;
            Some(ServerRequest {
                url,
                device_id: core.device_id()?,
                app_version: env!("CARGO_PKG_VERSION").into(),
                source: if events.is_some() {
                    "live"
                } else {
                    "history_reprocess"
                }
                .into(),
                language: p.text("server.language", "auto").into(),
                hotwords: plan.words.clone(),
                prompt: plan.prompt.clone(),
                context: plan.context.clone(),
                disable_ai: !plan.managed || !p.ai_enabled,
                app: plan.app.clone(),
                process: plan.process.clone(),
                title: String::new(),
            })
        } else {
            None
        };
        Ok(Self {
            plan,
            cloud,
            server,
            events,
            live: None,
            deferred: None,
            switchable: !p.shortcut_toggle_ai.is_empty(),
            captions: p.flag("streamingDisplayEnabled", false),
        })
    }
    // Selection edits, Ask, translation and integrated speech models have
    // their own writing semantics. Only ordinary dictation has optional cleanup.
    pub fn cleanup(&self, p: &Preferences) -> Option<bool> {
        (self.plan.action == "dictate" && !self.integrated()).then_some(p.ai_enabled)
    }

    pub fn toggle_cleanup(&mut self, prefs: &mut Arc<Preferences>) {
        let Some(enabled) = self.cleanup(prefs) else {
            return;
        };
        Arc::make_mut(prefs).ai_enabled = !enabled;
        if self.live.is_none() && self.plan.managed {
            if let Some(request) = &mut self.server {
                request.disable_ai = enabled;
            }
        }
    }

    pub fn integrated(&self) -> bool {
        self.cloud.as_ref().is_some_and(|c| c.model.integrated)
    }
    pub fn writing(&self) {
        if let Some((tx, id)) = &self.events {
            let _ = tx.send(Message::Writing(*id));
        }
    }
    // Start only once enough PCM exists to constitute a turn. File fallback always
    // receives the complete original buffer, not just the unsent tail.
    pub fn push(&mut self, pcm: &[i16], previous: usize) {
        if pcm.len() < 8_000 {
            return;
        }
        let offset = if let Some(live) = &self.live {
            if live.tx.as_ref().is_none_or(|t| t.is_closed()) {
                return;
            }
            previous
        } else {
            if self.server.is_none()
                && !(self.captions && self.cloud.as_ref().is_some_and(policy::live_eligible))
            {
                return;
            }
            let (tx, rx) = mpsc::unbounded_channel();
            let events = self.events.clone().filter(|_| self.captions);
            let caption: Captions = Arc::new(move |s| {
                if let Some((events, id)) = &events {
                    let _ = events.send(Message::Caption(*id, s));
                }
            });
            let (stop, task) = if let Some(request) = self.server.take() {
                let (end, stop) = oneshot::channel();
                let deferred =
                    (self.switchable && self.plan.managed && request.disable_ai).then(|| {
                        self.server = Some(request.clone()); // legacy fallback until acknowledged
                        let (ack, ready) = oneshot::channel();
                        self.deferred = Some(ready);
                        ack
                    });
                (
                    Some(end),
                    runtime().spawn(async move {
                        managed::transcribe_live(request, rx, stop, caption, deferred)
                            .await
                            .map(Recognized::Managed)
                    }),
                )
            } else {
                let client = self.cloud.clone().unwrap();
                (
                    None,
                    runtime().spawn(async move {
                        live::transcribe(&client, rx, caption)
                            .await
                            .map(Recognized::Asr)
                    }),
                )
            };
            self.live = Some(Live {
                tx: Some(tx),
                stop,
                task,
            });
            0
        };
        if let Some(tx) = self.live.as_ref().and_then(|l| l.tx.as_ref()) {
            let _ = tx.send(pcm[offset..].to_vec());
        }
    }
    // Live uploads are paced at recording speed, including a possible replay
    // for a server that could not negotiate a deferred prompt before release.
    pub fn finish_capture(&mut self, samples: usize, enabled: bool) -> Duration {
        if let Some(mut deferred) = self.deferred.take() {
            if deferred.try_recv().is_ok() {
                self.server = None;
            }
        }
        if enabled && self.live.is_some() && self.server.is_some() {
            Duration::from_millis(samples.div_ceil(16) as u64)
        } else {
            Duration::ZERO
        }
    }

    pub async fn remote(&mut self, pcm: &[i16], veto: bool, hold_ms: Option<u64>) -> Response {
        // Never commit the original stream if an older server requires a new start.
        if !veto && self.live.is_some() {
            if let Some(request) = &mut self.server {
                self.live = None;
                request.disable_ai = false;
            }
        }
        let stop = Stop {
            disable_ai: veto,
            hold_ms,
        };
        if let Some(mut live) = self.live.take() {
            drop(live.tx.take());
            if let Some(tx) = live.stop.take() {
                let _ = tx.send(stop);
            }
            let response = (&mut live.task).await.map_err(message)?;
            if response.is_ok() || self.cloud.is_none() {
                return response;
            }
        } else if let Some(request) = self.server.take() {
            let (audio, rx) = mpsc::unbounded_channel();
            let (done, end) = oneshot::channel();
            let _ = audio.send(pcm.to_vec());
            drop(audio);
            let _ = done.send(stop);
            return managed::transcribe(request, rx, end, Arc::new(|_| {}))
                .await
                .map(Recognized::Managed);
        }
        files::transcribe(
            self.cloud.as_ref().ok_or("No speech service configured")?,
            pcm,
        )
        .await
        .map(Recognized::Asr)
    }
}
