use crate::{
    policy::{self, Plan},
    preferences::Preferences,
    recorder::Message,
    store::message,
    tasks,
};
use offhand_routes::{files, live, Captions, Cloud, Transcript};
use std::sync::{mpsc::Sender, Arc};
use tokio::sync::mpsc;

type Response = Result<Transcript, String>;
struct Live {
    tx: Option<mpsc::UnboundedSender<Vec<i16>>>,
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
    live: Option<Live>,
    events: Option<(Sender<Message>, u64)>,
    captions: bool,
}
impl Session {
    pub fn new(
        p: &Preferences,
        plan: Plan,
        events: Option<(Sender<Message>, u64)>,
    ) -> Result<Self, String> {
        let cloud = if p.work_mode == "cloud_api" {
            Some(policy::cloud(p, plan.words.clone())?)
        } else {
            None
        };
        Ok(Self {
            plan,
            cloud,
            events,
            live: None,
            captions: p.flag("streamingDisplayEnabled"),
        })
    }
    // Selection edits, Ask, translation and integrated speech models have
    // their own writing semantics. Only ordinary dictation has optional cleanup.
    pub fn cleanup(&self, p: &Preferences) -> Option<bool> {
        (self.plan.action == "dictate" && !self.integrated()).then_some(p.ai_enabled)
    }

    pub fn toggle_cleanup(&self, prefs: &mut Arc<Preferences>) {
        let Some(enabled) = self.cleanup(prefs) else {
            return;
        };
        Arc::make_mut(prefs).ai_enabled = !enabled;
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
            let Some(client) = self
                .cloud
                .clone()
                .filter(|cloud| self.captions && policy::live_eligible(cloud))
            else {
                return;
            };
            let (tx, rx) = mpsc::unbounded_channel();
            let events = self.events.clone();
            let caption: Captions = Arc::new(move |s| {
                if let Some((events, id)) = &events {
                    let _ = events.send(Message::Caption(*id, s));
                }
            });
            self.live = Some(Live {
                tx: Some(tx),
                task: tasks::spawn(async move { live::transcribe(&client, rx, caption).await }),
            });
            0
        };
        if let Some(tx) = self.live.as_ref().and_then(|l| l.tx.as_ref()) {
            let _ = tx.send(pcm[offset..].to_vec());
        }
    }
    pub async fn remote(&mut self, pcm: &[i16]) -> Response {
        if let Some(mut live) = self.live.take() {
            drop(live.tx.take());
            if let Ok(result) = (&mut live.task).await.map_err(message)? {
                return Ok(result);
            }
        }
        files::transcribe(
            self.cloud.as_ref().ok_or("No speech service configured")?,
            pcm,
        )
        .await
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cleanup_changes_only_this_dictation_and_respects_the_speech_threshold() {
        for default in [false, true] {
            let saved = Arc::new(Preferences {
                ai_enabled: default,
                ai_min_duration_sec: 1.,
                ..Default::default()
            });
            let mut turn = saved.clone();
            let session = Session::new(&turn, Plan::new(&turn, "dictate", None), None).unwrap();
            for expected in [!default, default, !default] {
                session.toggle_cleanup(&mut turn);
                assert_eq!(session.cleanup(&turn), Some(expected));
                assert_eq!(
                    session.plan.skip(&turn, Some(16000), false, "Hi"),
                    (!expected).then_some("ai_off")
                );
                assert_eq!(
                    session.plan.skip(&turn, Some(8000), false, "Hi"),
                    Some(if expected {
                        "speech_below_min"
                    } else {
                        "ai_off"
                    })
                );
                assert_eq!(saved.ai_enabled, default);
            }
            for action in ["ask", "translate", "selection"] {
                let other = Session::new(&saved, Plan::new(&saved, action, None), None).unwrap();
                let mut next = saved.clone();
                other.toggle_cleanup(&mut next);
                assert_eq!(other.cleanup(&next), None);
                assert_eq!(next.ai_enabled, default);
            }
        }
    }

    #[test]
    fn no_live_upload_when_captions_are_off() {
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
        let mut session = Session::new(&p, Plan::new(&p, "dictate", None), None).unwrap();
        assert!(session.cloud.as_ref().unwrap().model.live);
        session.push(&[100; 8000], 0);
        assert!(
            session.live.is_none(),
            "Audio would be sent to the realtime endpoint before stop"
        );
    }
}
