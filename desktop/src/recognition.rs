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
use std::sync::{mpsc::Sender, Arc};
use tokio::sync::{mpsc, oneshot};

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn no_live_upload_when_captions_are_off() {
        let dir = tempfile::tempdir().unwrap();
        let core = Core {
            store: crate::store::Store::open(dir.path()).unwrap(),
            models: crate::models::Models::new(dir.path().join("weights")).unwrap(),
            engine: sayit_speech::Engine::new(),
        };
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
                disable_ai: !plan.managed,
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
            captions: p.flag("streamingDisplayEnabled", false),
        })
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
                (
                    Some(end),
                    runtime().spawn(async move {
                        managed::transcribe(request, rx, stop, caption)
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
    pub async fn remote(&mut self, pcm: &[i16], veto: bool, hold_ms: Option<u64>) -> Response {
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
