use crate::{
    policy::Plan,
    preferences::Preferences,
    recognition::{Recognized, Session},
    recorder::{runtime, TurnClock, ANSWER_LIMIT},
    store::Record,
    text, Core,
};
use sayit_routes::writing;
use sayit_speech::Lease;
use serde_json::{json, Value};
use std::{sync::Arc, time::Instant};
use tokio_util::sync::CancellationToken;

pub struct Job {
    pub prefs: Arc<Preferences>,
    pub samples: Vec<i16>,
    pub record: Record,
    pub cancel: CancellationToken,
    pub lease: Option<Lease>,
    pub session: Session,
    pub hold_ms: Option<u64>,
}

pub struct ResultText {
    pub record: Record,
    pub text: String,
    pub sources: Vec<String>,
}

fn finish(action: &str, p: &Preferences, applied: bool, result: String) -> String {
    if action == "dictate" || (applied && matches!(action, "translate" | "selection")) {
        text::finish(&result, p, !applied)
    } else {
        result
    }
}

impl Job {
    pub fn run_until(
        mut self,
        core: &Core,
        clock: Option<&TurnClock>,
    ) -> Result<ResultText, String> {
        let start = Instant::now();
        let analysis = sayit_speech::analyze(&self.samples).ok();
        let voiced = analysis.as_ref().map(|a| a.voiced_samples);
        let p = &self.prefs;
        let skip = self.session.plan.skip(p, voiced, self.session.integrated());
        let record = &mut self.record;
        let meta = &mut record.meta;
        meta.insert("speechMs".into(), json!(voiced.map(|n| n as f64 / 16.)));
        meta.insert("aiMinDurationSec".into(), p.ai_min_duration_sec.into());
        meta.insert("aiEnabled".into(), p.ai_enabled.into());
        for key in [
            "error",
            "aiError",
            "aiModel",
            "aiProvider",
            "aiReason",
            "contextApplied",
            "serverAiAvailable",
            "aiStatus",
            "llmMs",
            "manualEditedAt",
            "autoAppliedHotwords",
        ] {
            meta.remove(key);
        }
        if self.cancel.is_cancelled() {
            return Err("Canceled".into());
        }
        let mut managed = None;
        let (raw, model, provider) = if let Some(lease) = self.lease.take() {
            let config = core.models.config(p)?;
            let raw = lease.decode(&config, &self.samples, analysis.as_ref(), || {
                self.cancel.is_cancelled()
            })?;
            (raw, config.model, "local".to_owned())
        } else {
            let response = runtime().block_on(async {
                tokio::select! { biased;
                    _=self.cancel.cancelled()=>Err("Canceled".to_owned()),
                    result=self.session.remote(&self.samples,skip.is_some(),self.hold_ms)=>result,
                }
            })?;
            match response {
                Recognized::Asr(r) => (r.text, r.model, r.route),
                Recognized::Managed(mut r) => {
                    meta.insert("serverAiAvailable".into(), r.ai_available.into());
                    let result = (
                        std::mem::take(&mut r.raw),
                        std::mem::take(&mut r.model),
                        std::mem::take(&mut r.engine),
                    );
                    managed = Some(r);
                    result
                }
            }
        };
        if self.cancel.is_cancelled() {
            return Err("Canceled".into());
        }
        let plan = &self.session.plan;
        meta.insert("action".into(), json!(plan.action));
        if !plan.app.is_empty() {
            meta.insert("appName".into(), json!(plan.app));
        }
        meta.insert(
            "asrMs".into(),
            json!(managed
                .as_ref()
                .map(|r| r.asr_ms)
                .filter(|ms| *ms != 0)
                .unwrap_or(start.elapsed().as_millis() as u64)),
        );
        meta.insert("asrModel".into(), model.into());
        meta.insert("asrProvider".into(), provider.into());
        meta.insert("presetName".into(), json!(plan.preset));
        if !plan.words.is_empty() {
            meta.insert("autoAppliedHotwords".into(), json!(plan.words));
        }
        let text = text::restore_hotwords(raw.trim(), &plan.words);
        record.asr_text = raw.trim().into();
        record.llm_text.clear();
        record.status = "done".into();
        let mut output = None;
        let mut sources = Vec::new();
        if text.is_empty() {
            record.status = "no_text".into();
            meta.insert("aiReason".into(), "empty".into());
        } else if let Some(reason) = skip {
            meta.insert("aiReason".into(), reason.into());
        } else if let Some(response) = managed.filter(|r| plan.managed && r.ai_available) {
            meta.insert("llmMs".into(), response.llm_ms.into());
            meta.insert("contextApplied".into(), response.context_applied.into());
            meta.insert("aiProvider".into(), response.ai_provider.into());
            if response.ai_status == "applied" {
                output = Some(response.cleaned)
            } else {
                meta.insert("aiReason".into(), response.ai_status.into());
            }
        } else if let Some(profile) = &plan.profile {
            if let ("ask", Some(clock)) = (plan.action, clock) {
                clock.begin_answer()?;
            }
            self.session.writing();
            let started = Instant::now();
            let request = async {
                if plan.action == "ask" {
                    let selection = plan.context.as_ref().map_or("", |c| c.selection.as_str());
                    writing::ask(
                        profile,
                        &plan.prompt,
                        &text,
                        selection,
                        p.text("ask.searchMode", "auto"),
                        p.text("ask.searchApiKey", ""),
                    )
                    .await
                    .map(|answer| {
                        sources = answer.sources;
                        answer.text
                    })
                } else {
                    writing::generate(profile, &plan.prompt, &text, plan.context.as_ref()).await
                }
            };
            let result = runtime()
                .block_on(async {
                    // The editor still needs its transcript when optional writing stalls.
                    // Explicit actions may wait through grace, but may never insert the raw selection.
                    let limit = match plan.action {
                        "dictate" => clock.map(|c| c.deadline().0),
                        "ask" => {
                            Some(clock.map_or_else(|| started + ANSWER_LIMIT, |c| c.deadline().0))
                        }
                        _ => None,
                    };
                    let expired = async {
                        if let Some(t) = limit {
                            if t > Instant::now() {
                                tokio::time::sleep_until(t.into()).await
                            }
                        } else {
                            std::future::pending::<()>().await
                        }
                    };
                    tokio::select! {biased;
                        _=self.cancel.cancelled()=>None,
                        _=expired=>Some(Err("Cleanup timed out".into())),
                        r=request=>Some(r),
                    }
                })
                .ok_or("Canceled")?;
            meta.insert("llmMs".into(), json!(started.elapsed().as_millis()));
            meta.insert("aiProvider".into(), json!(profile.provider));
            meta.insert("aiModel".into(), json!(profile.model));
            match result {
                Ok(s) if !s.trim().is_empty() => {
                    output = Some(s);
                    meta.insert("contextApplied".into(), plan.context.is_some().into());
                }
                _ => {
                    meta.insert("aiReason".into(), "failed".into());
                }
            }
        } else {
            meta.insert("aiReason".into(), "not_configured".into());
        }
        let applied = output.is_some();
        if !applied && !text.is_empty() && plan.action != "dictate" {
            record.status = match plan.action {
                "ask" => "ask_error",
                "translate" => "translation_error",
                _ => "selection_error",
            }
            .into();
        }
        let status = if applied {
            "applied"
        } else if matches!(
            meta.get("aiReason").and_then(Value::as_str),
            Some("failed" | "not_configured" | "unavailable")
        ) {
            "failed"
        } else {
            "skipped"
        };
        meta.insert("aiStatus".into(), status.into());
        let result = output.unwrap_or(text);
        let result = finish(plan.action, p, applied, result);
        if plan.action == "ask" {
            // The answer may quote private selections or search results. Only
            // the spoken question belongs in History and Usage.
            record.char_count = record.asr_text.chars().count();
        } else {
            if result != record.asr_text || applied {
                record.llm_text = result.clone();
            }
            record.char_count = result.chars().count();
        }
        Ok(ResultText {
            record: self.record,
            text: result,
            sources,
        })
    }
}

pub fn retry(
    core: &Core,
    prefs: Preferences,
    lease: Option<Lease>,
    mut record: Record,
    pcm: Vec<i16>,
) -> Result<Record, String> {
    let plan = Plan::new(&prefs, "dictate", None);
    let session = Session::new(core, &prefs, plan, None)?;
    record.work_mode = prefs.work_mode.clone();
    record.duration_sec = pcm.len() as f64 / 16000.;
    let result = Job {
        session,
        prefs: Arc::new(prefs),
        record,
        samples: pcm,
        hold_ms: None,
        cancel: CancellationToken::new(),
        lease,
    }
    .run_until(core, None)?;
    if result.text.is_empty() {
        return Err("No speech recognized. Original entry preserved.".into());
    }
    Ok(result.record)
}

#[cfg(test)]
#[path = "pipeline_tests.rs"]
mod integration;

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{
        models::Models,
        store::{read_pcm, Store},
    };
    #[test]
    fn replacements_follow_successful_edits_but_not_answers_or_errors() {
        let mut p = Preferences::default();
        p.extra.insert(
            "textReplacements".into(),
            json!([{"from":"one","to":"two"},{"from":"two","to":"three"}]),
        );
        for action in ["translate", "selection"] {
            assert_eq!(finish(action, &p, true, "one".into()), "three");
            assert_eq!(finish(action, &p, false, "one".into()), "one");
        }
        assert_eq!(finish("ask", &p, true, "one".into()), "one");
    }
    #[test]
    #[ignore = "requires the verified SenseVoice Small GGUF directory in SAYIT_TEST_MODELS"]
    fn decode_offline_in_two_languages_and_reload() {
        let dir = tempfile::tempdir().unwrap();
        let core = Core {
            store: Store::open(dir.path()).unwrap(),
            models: Models::new(std::env::var_os("SAYIT_TEST_MODELS").unwrap().into()).unwrap(),
            engine: sayit_speech::Engine::new(),
        };
        let prefs = Arc::new(Preferences {
            accelerator: "cpu".into(),
            ..Preferences::default()
        });
        for lang in ["zh", "en", "zh"] {
            let samples =
                read_pcm(&std::fs::read(format!("../fixtures/{lang}.wav")).unwrap()).unwrap();
            let item = Record::new(&prefs, samples.len(), "dictate");
            let job = Job {
                session: Session::new(&core, &prefs, Plan::new(&prefs, "dictate", None), None)
                    .unwrap(),
                hold_ms: None,
                prefs: prefs.clone(),
                samples,
                record: item,
                cancel: CancellationToken::new(),
                lease: Some(core.engine.hold()),
            };
            let result = job.run_until(&core, None).unwrap();
            let ms = result.record.meta["speechMs"].as_f64().unwrap();
            println!(
                "{}: {} ms of speech, {} ms decode, {} characters",
                lang, ms, result.record.meta["asrMs"], result.record.char_count
            );
            assert!(ms > 250. && ms <= result.record.duration_sec * 1000.0);
            if lang == "zh" {
                assert!(
                    result
                        .text
                        .chars()
                        .filter(|&c| ('\u{4e00}'..='\u{9fff}').contains(&c))
                        .count()
                        >= 3
                )
            } else {
                assert!(result.text.split_whitespace().count() > 5);
                core.engine.unload();
                assert!(core.engine.loaded().is_none())
            }
        }
    }
}
