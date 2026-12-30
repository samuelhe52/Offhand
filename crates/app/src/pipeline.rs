use crate::{
    policy::Plan,
    preferences::Preferences,
    recognition::Session,
    recorder::{TurnClock, ANSWER_LIMIT},
    store::Record,
    tasks, text, Core,
};
use offhand_routes::writing;
use offhand_speech::Lease;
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
}

pub struct ResultText {
    pub record: Record,
    pub text: String,
    pub sources: Vec<String>,
}

impl ResultText {
    pub fn formatted_empty(&self) -> bool {
        self.text.is_empty() && !self.record.asr_text.is_empty()
    }
}

fn transcript(raw: &str, p: &Preferences, words: &[String]) -> String {
    let lower = p.flag("lowercaseAllCaps")
        && !raw.chars().any(char::is_lowercase)
        && raw.chars().any(char::is_uppercase);
    text::restore_hotwords(raw, words, lower)
}

fn finish(
    record: &mut Record,
    action: &str,
    p: &Preferences,
    applied: bool,
    mut result: String,
) -> String {
    record.llm_text.clear();
    if action == "ask" {
        // The answer may quote private selections or search results. Only
        // the spoken question belongs in History and Usage.
        record.char_count = record.asr_text.chars().count();
        return result;
    }
    if action == "dictate" || (applied && matches!(action, "translate" | "selection")) {
        result = text::finish(&result, p, !applied);
        // Formatting can leave only line breaks. Neither paste nor retry should use them.
        if result.trim().is_empty() {
            result.clear();
        }
    }
    if result != record.asr_text || applied {
        if result.is_empty() {
            // Otherwise History falls back to the raw transcript.
            record.meta.insert("isEmpty".into(), true.into());
        } else {
            record.llm_text.push_str(&result);
        }
    }
    record.char_count = result.chars().count();
    result
}

impl Job {
    pub fn run_until(
        mut self,
        core: &Core,
        clock: Option<&TurnClock>,
    ) -> Result<ResultText, String> {
        let start = Instant::now();
        let analysis = offhand_speech::analyze(&self.samples).ok();
        let voiced = analysis.as_ref().map(|a| a.voiced_samples);
        let p = &self.prefs;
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
        let (raw, model, provider) = if let Some(lease) = self.lease.take() {
            let config = core.models.config(p)?;
            let raw = lease.decode(
                &config,
                &self.samples,
                analysis.as_ref(),
                std::mem::take(&mut self.session.plan.hints),
                || self.cancel.is_cancelled(),
            )?;
            (raw, config.model, "local".to_owned())
        } else {
            let r = tasks::runtime().block_on(async {
                tokio::select! { biased;
                    _=self.cancel.cancelled()=>Err("Canceled".to_owned()),
                    result=self.session.remote(&self.samples)=>result,
                }
            })?;
            (r.text, r.model, r.route)
        };
        if self.cancel.is_cancelled() {
            return Err("Canceled".into());
        }
        let plan = &self.session.plan;
        meta.insert("action".into(), json!(plan.action));
        if !plan.app.is_empty() {
            meta.insert("appName".into(), json!(plan.app));
        }
        meta.insert("asrMs".into(), json!(start.elapsed().as_millis() as u64));
        meta.insert("asrModel".into(), model.into());
        meta.insert("asrProvider".into(), provider.into());
        meta.insert("presetName".into(), json!(plan.preset));
        if !plan.words.is_empty() {
            meta.insert("autoAppliedHotwords".into(), json!(plan.words));
        }
        record.asr_text = raw.trim().into();
        let text = transcript(&record.asr_text, p, &plan.words);
        record.status = "done".into();
        let mut output = None;
        let mut sources = Vec::new();
        if text.is_empty() {
            record.status = "no_text".into();
            meta.insert("aiReason".into(), "empty".into());
        } else if let Some(reason) = plan.skip(p, voiced, self.session.integrated(), &text) {
            meta.insert("aiReason".into(), reason.into());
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
                        p.text("ask.searchMode"),
                        p.text("ask.searchApiKey"),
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
            let result = tasks::runtime()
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
        let result = finish(record, plan.action, p, applied, output.unwrap_or(text));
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
    let session = Session::new(&prefs, plan, None)?;
    record.work_mode = prefs.work_mode.clone();
    record.duration_sec = pcm.len() as f64 / f64::from(crate::store::SAMPLE_RATE);
    let result = Job {
        session,
        prefs: Arc::new(prefs),
        record,
        samples: pcm,
        cancel: CancellationToken::new(),
        lease,
    }
    .run_until(core, None)?;
    if result.formatted_empty() {
        return Err("formatted_empty".into());
    }
    if result.text.is_empty() {
        return Err("nothing_heard_again".into());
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
    fn only_all_caps_speech_is_lowercased_before_restoring_spellings() {
        let mut p = Preferences::default();
        assert_eq!(transcript("CAFÉ AT 5!", &p, &[]), "café at 5!");
        assert_eq!(
            transcript("USE G P U FOR X Y Z", &p, &[]),
            "use GPU for x y z"
        );
        assert_eq!(transcript("Try NASA", &p, &[]), "Try NASA");
        assert_eq!(
            transcript("TRY OFFHAND", &p, &["Offhand".into()]),
            "try Offhand"
        );
        let words = ["OpenAI", "iPhone"].map(String::from);
        let input = "PLEASE OPEN AI SETTINGS ON MY I PHONE";
        assert_eq!(
            transcript(input, &p, &words),
            "please open ai settings on my iPhone"
        );
        assert_eq!(
            transcript("I HAVE A I PHONE", &p, &words),
            "i have a iPhone"
        );
        p.extra.insert("lowercaseAllCaps".into(), false.into());
        assert_eq!(transcript("CAFÉ AT 5!", &p, &[]), "CAFÉ AT 5!");
        assert_eq!(
            transcript(input, &p, &words),
            "PLEASE OpenAI SETTINGS ON MY I PHONE"
        );
    }

    #[test]
    fn ordinary_english_words_do_not_swallow_known_acronyms() {
        let p = Preferences::default();
        assert_eq!(
            transcript("I NEED A G P U TO RENDER THIS", &p, &[]),
            "i need a GPU to render this"
        );
        assert_eq!(
            transcript("I NEED A G P U 来加速, USE A Q R Z 来测试", &p, &[]),
            "i need a GPU 来加速, use AQRZ 来测试"
        );
        let words = ["AGpu", "Qrz", "Pi"].map(String::from);
        assert_eq!(
            transcript("WE NEED A G P U, USE A Q R Z AND USE A P I", &p, &words),
            "we need AGpu, use a Qrz and use API"
        );
    }

    #[test]
    fn punctuation_alone_does_not_make_a_list() {
        let p = Preferences::default();
        assert_eq!(
            transcript("YES, A NEW ONE. OPTIONS: A, B, C.", &p, &[]),
            "yes, a new one. options: A, B, C."
        );
    }

    #[test]
    fn split_acronyms_respect_non_ascii_word_boundaries() {
        let p = Preferences::default();
        assert_eq!(
            transcript("ENVÍALO A IÑAKI Y A MARÍA I", &p, &[]),
            "envíalo a iñaki y a maría i"
        );
        assert_eq!(
            transcript("OFFHANDを使う。앱OFFHAND로", &p, &["Offhand".into()]),
            "Offhandを使う。앱Offhand로"
        );
    }

    #[test]
    fn split_acronyms_keep_their_spelling_without_prompt_hints_or_cleanup() {
        let mut p = Preferences {
            ai_enabled: false,
            ..Preferences::default()
        };
        p.extra.insert(
            "customHotwordThemes".into(),
            json!([{"id":"work","words":["AcMe","Ai","Offhand"]}]),
        );
        p.extra
            .insert("customThemeActive".into(), json!({"work":true}));
        for (lower, verb) in [(true, "try"), (false, "TRY")] {
            p.extra.insert("lowercaseAllCaps".into(), lower.into());
            let plan = Plan::new(&p, "dictate", None);
            let raw = "TRY A C M E, A I, A P I, OFFHAND: HTTPS://EXAMPLE.ORG/GPU";
            assert_eq!(
                transcript(raw, &p, &plan.words),
                format!("{verb} AcMe, Ai, API, Offhand: HTTPS://EXAMPLE.ORG/GPU")
            );
            for input in [
                "Plan A B is fine",
                "选 A 还是 B",
                "选 A B 两组",
                "选 A B C 中的一个",
                "从 A B C 里选一个",
                "请在 A B C 之间任选一个",
                "分为 A B C 三类",
                "支持 A B C 3 类",
                "A、P、I",
                "A, B, C",
            ] {
                assert_eq!(transcript(input, &p, &["ABC".into()]), input);
            }
        }
    }

    #[test]
    fn replacements_follow_successful_edits_but_not_answers_or_errors() {
        let mut p = Preferences::default();
        p.extra.insert(
            "textReplacements".into(),
            json!([{"from":"one","to":"two"},{"from":"two","to":"three"}]),
        );
        let run =
            |action, applied| finish(&mut Record::default(), action, &p, applied, "one".into());
        for action in ["translate", "selection"] {
            assert_eq!(run(action, true), "three");
            assert_eq!(run(action, false), "one");
        }
        assert_eq!(run("ask", true), "one");
    }

    #[test]
    fn stripped_punctuation_stays_in_history_only_as_raw_recognition() {
        let mut p = Preferences::default();
        p.extra.insert(
            "textPostProcess".into(),
            json!({"stripTrailingPunctuation":true}),
        );
        for raw in ["……", "……\n……"] {
            let mut record = Record {
                asr_text: raw.into(),
                ..Default::default()
            };
            let result = finish(&mut record, "dictate", &p, false, raw.into());
            assert_eq!(result, "");
            assert_eq!(record.asr_text, raw);
            assert_eq!(record.meta.get("isEmpty"), Some(&Value::Bool(true)));
        }
    }

    #[test]
    #[ignore = "requires the verified SenseVoice Small GGUF directory in OFFHAND_TEST_MODELS"]
    fn decode_offline_in_two_languages_and_reload() {
        let dir = tempfile::tempdir().unwrap();
        let core = Core {
            store: Store::open(dir.path()).unwrap(),
            models: Models::new(std::env::var_os("OFFHAND_TEST_MODELS").unwrap().into()).unwrap(),
            engine: offhand_speech::Engine::new(),
        };
        let prefs = Arc::new(Preferences {
            accelerator: "cpu".into(),
            ..Preferences::default()
        });
        for lang in ["zh", "en", "zh"] {
            let samples =
                read_pcm(&std::fs::read(format!("../../fixtures/{lang}.wav")).unwrap()).unwrap();
            let item = Record::new(&prefs, samples.len(), "dictate");
            let job = Job {
                session: Session::new(&prefs, Plan::new(&prefs, "dictate", None), None).unwrap(),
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
