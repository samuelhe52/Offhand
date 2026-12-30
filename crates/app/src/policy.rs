use crate::{models, preferences::Preferences, store::SAMPLE_RATE, styles, system::content};
use offhand_platform::TextRead;
use offhand_routes::{catalog, AiProfile, Cloud, Context, Profile};
use regex::Regex;
use serde::Deserialize;
use serde_json::Value;
use std::{collections::HashSet, sync::LazyLock};

fn strings(v: &Value) -> impl Iterator<Item = &str> {
    v.as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
}

fn visit_words<'a>(p: &'a Preferences, mut add: impl FnMut(&'a str, bool)) {
    let map = |k: &str| p.value(k);
    for group in content()["groups"].as_array().unwrap() {
        let id = group["id"].as_str().unwrap();
        if map("builtinSetActive")[id] != true {
            continue;
        }
        let defaults = &group["words"];
        let selected = &map("builtinSetWords")[id];
        let known: HashSet<_> = strings(defaults).collect();
        for w in strings(if selected.is_array() {
            selected
        } else {
            defaults
        })
        .filter(|w| known.contains(w))
        {
            add(w, false)
        }
        for w in strings(&map("builtinSetExtraWords")[id]).filter(|w| !known.contains(w)) {
            add(w, true)
        }
    }
    for group in p.list("customHotwordThemes") {
        if map("customThemeActive")[group["id"].as_str().unwrap_or_default()] == true {
            for w in strings(&group["words"]) {
                add(w, true)
            }
        }
    }
}

pub(crate) const LOCAL_HINT_LIMIT: usize = 50;
// Native prompts keep a prefix. One pasted line could crowd out every later name.
const MAX_HINT_BYTES: usize = 128;

pub(crate) struct LocalHints {
    pub words: Vec<String>,
    pub ascii_only: bool,
}

// Spelling, cleanup and cloud keep their original order and limit. Collect
// hints independently: Parakeet's first eligible name might come after 1,000
// non-ASCII terms. Only the first 50 distinct candidates per source can win
// a place, even when user additions duplicate defaults (docs-ai 037).
fn vocabulary(p: &Preferences, mut spellings: Option<&mut Vec<String>>) -> Option<LocalHints> {
    let mode = if p.work_mode == "local" {
        models::weight(&p.model).ok().and_then(|w| w.vocabulary)
    } else {
        None
    };
    if mode.is_none() && spellings.is_none() {
        return None;
    }
    let mut seen = HashSet::new();
    let mut additions = Vec::new();
    let mut defaults = Vec::new();
    visit_words(p, |word, user| {
        if let Some(words) = &mut spellings {
            if words.len() < 1000 && seen.insert(word) {
                words.push(word.to_owned());
            }
        }
        let candidates = if user { &mut additions } else { &mut defaults };
        if candidates.len() < LOCAL_HINT_LIMIT
            && word.len() <= MAX_HINT_BYTES
            && mode.is_some_and(|v| v.accepts(word))
            && !candidates.contains(&word)
        {
            candidates.push(word);
        }
    });
    let ascii_only = matches!(mode?, models::Vocabulary::Parakeet);
    let words = additions
        .iter()
        .copied()
        .chain(defaults.into_iter().filter(|w| !additions.contains(w)))
        .take(LOCAL_HINT_LIMIT)
        .map(str::to_owned)
        .collect();
    Some(LocalHints { words, ascii_only })
}

pub(crate) fn local_hints(p: &Preferences) -> Option<LocalHints> {
    vocabulary(p, None)
}

fn saved_ai<'a>(p: &'a Preferences, id: &str) -> Option<&'a Value> {
    if id.is_empty() {
        return None;
    }
    p.list("cloudAi.profiles").iter().find(|r| r["id"] == id)
}

pub fn configured(row: &Value) -> Option<AiProfile> {
    let profile = AiProfile::deserialize(row).ok()?;
    (!profile.model.trim().is_empty()
        && (profile.provider != "openai_compat" || !profile.api_url.trim().is_empty())
        && offhand_routes::writing::configured(&profile))
    .then_some(profile)
}

pub fn speech_profile(row: &Value) -> Result<Profile, &'static str> {
    let profile = Profile::deserialize(row).map_err(|_| "asr.err.unknownProvider")?;
    let model = catalog::resolve(&profile).map_err(|_| "asr.err.unknownProvider")?;
    let address = profile.api_url.trim();
    if (model.provider == "openai_compat" || !address.is_empty())
        && (!model.custom_url || !offhand_routes::files::valid_base_url(address))
    {
        return Err("asrProvider.missingUrl");
    }
    if model.provider == "doubao" && profile.console == "legacy" {
        if profile.app_id.trim().is_empty() {
            return Err("asrProvider.missingAppId");
        }
        if profile.api_key.trim().is_empty() {
            return Err("asrProvider.missingAccessToken");
        }
    }
    if model.provider != "openai_compat" && profile.api_key.trim().is_empty() {
        return Err("asrProvider.missingKey");
    }
    Ok(profile)
}

pub fn service<'a>(p: &'a Preferences, collection: &str, id: &str) -> Result<&'a Value, String> {
    p.list(collection)
        .iter()
        .find(|r| !id.is_empty() && r["id"] == id)
        .ok_or_else(|| "no_service".into())
}

pub fn ai(p: &Preferences, override_id: &str) -> Option<AiProfile> {
    // A deleted override follows the default. An incomplete but still selected
    // profile must not silently send the user's text to another service.
    saved_ai(p, override_id)
        .or_else(|| saved_ai(p, p.text("cloudAi.activeProfileId")))
        .and_then(configured)
}

pub struct SearchSupport {
    pub builtin: bool,
    pub reuse_key: bool,
}

pub fn search_support(profile: &AiProfile) -> SearchSupport {
    let provider = profile.provider.as_str();
    let raw = profile.api_url.trim();
    let url = reqwest::Url::parse(raw).ok();
    let host = url.as_ref().and_then(reqwest::Url::host_str);
    let builtin = matches!(provider, "deepseek" | "qwen" | "openrouter")
        || (provider == "openai_compat"
            && matches!(
                host,
                Some(
                    "api.deepseek.com"
                        | "dashscope.aliyuncs.com"
                        | "dashscope-intl.aliyuncs.com"
                        | "openrouter.ai"
                )
            ));
    // The search endpoint is fixed. A proxy's chat credential is never valid
    // for reuse there, even when the provider card says DeepSeek.
    let reuse_key = (provider == "deepseek" && raw.is_empty())
        || (matches!(provider, "deepseek" | "openai_compat")
            && host == Some("api.deepseek.com")
            && url.is_some_and(|u| {
                u.scheme() == "https"
                    && u.port().is_none()
                    && u.username().is_empty()
                    && u.password().is_none()
                    && u.fragment().is_none()
            }));
    SearchSupport { builtin, reuse_key }
}

pub fn ask_profile(p: &Preferences, override_id: &str) -> Option<AiProfile> {
    if let Some(row) = saved_ai(p, override_id) {
        return configured(row);
    }
    let active = saved_ai(p, p.text("cloudAi.activeProfileId"));
    let searchable = |row: &Value| {
        if row["model"].as_str()?.trim() != "deepseek-flash" {
            return None;
        }
        let profile = configured(row)?;
        (!profile.api_url.trim().is_empty()
            && profile.api_key.trim().bytes().all(|b| b.is_ascii_graphic())
            && search_support(&profile).reuse_key)
            .then_some(profile)
    };
    active
        .and_then(searchable)
        .or_else(|| p.list("cloudAi.profiles").iter().find_map(searchable))
        .or_else(|| active.and_then(configured))
}

pub fn text_read(p: &Preferences, action: &str) -> TextRead {
    match action {
        "ask" if p.flag("ask.useSelection") => TextRead::Selection,
        "dictate" if p.ai_enabled && p.context_aware_writing_enabled => TextRead::Context,
        _ => TextRead::None,
    }
}

pub fn cloud(p: &Preferences, words: Vec<String>) -> Result<Cloud, String> {
    let id = p.text("cloudAsr.activeProfileId");
    let row = service(p, "cloudAsr.profiles", id)?;
    let profile = speech_profile(row).map_err(|_| "speech_service_incomplete")?;
    cloud_profile(p, profile, words)
}

pub fn cloud_profile(
    p: &Preferences,
    profile: Profile,
    words: Vec<String>,
) -> Result<Cloud, String> {
    let model = catalog::resolve(&profile)?;
    Ok(Cloud {
        model,
        profile,
        words,
        language: p.text("cloudAsr.language").into(),
    })
}

// The shared endpoint accepts a finished clip. Only realtime captions need
// a regional workspace; do not change the underlying transport's identity.
pub fn live_eligible(cloud: &Cloud) -> bool {
    cloud.model.live
        && (cloud.model.route != "qwen_realtime" || !cloud.profile.workspace_id.trim().is_empty())
}

#[derive(Default)]
struct AppMatch<'a> {
    process: &'a str,
    bundle_id: &'a str,
    title: &'a str,
    window_class: &'a str,
    automation_id: &'a str,
}

fn matches_app(rule: &Value, app: &AppMatch<'_>) -> bool {
    if rule["enabled"] != true {
        return false;
    }
    let m = &rule["matcher"];
    if !app.process.is_empty() || !app.bundle_id.is_empty() {
        let mut names = strings(&m["processNames"]).peekable();
        if names.peek().is_some() {
            return names.any(|s| {
                s.eq_ignore_ascii_case(app.process) || s.eq_ignore_ascii_case(app.bundle_id)
            });
        }
    }
    let includes = |key: &str, text: &str| {
        let mut patterns = strings(&m[key]).peekable();
        if text.is_empty() || patterns.peek().is_none() {
            return false;
        }
        let text = text.to_lowercase();
        patterns.any(|s| text.contains(&s.to_lowercase()))
    };
    includes("windowTitleIncludes", app.title)
        || includes("windowClasses", app.window_class)
        || includes("automationIds", app.automation_id)
}

pub struct Plan {
    pub action: &'static str,
    pub words: Vec<String>,
    pub hints: Vec<String>,
    pub prompt: String,
    pub preset: String,
    pub context: Option<Context>,
    pub profile: Option<AiProfile>,
    pub app: String,
}
impl Plan {
    pub fn new(
        p: &Preferences,
        action: &'static str,
        target: Option<&offhand_platform::Target>,
    ) -> Self {
        let mut words = Vec::new();
        let hints = vocabulary(p, Some(&mut words))
            .map(|h| h.words)
            .unwrap_or_default();
        let safe = target.filter(|t| !t.secure);
        let app = safe.map_or_else(String::new, |t| t.app.clone());
        let context = match text_read(p, action) {
            TextRead::Selection => safe.map(|t| Context {
                selection: t.selection.clone(),
                ..Default::default()
            }),
            TextRead::Context => safe.map(|t| Context {
                selection: t.selection.clone(),
                before: t.before.clone(),
                after: t.after.clone(),
            }),
            TextRead::None => None,
        };
        let action =
            if action == "dictate" && context.as_ref().is_some_and(|c| !c.selection.is_empty()) {
                "selection"
            } else {
                action
            };
        let lang = if p.text("ai.builtinPromptLanguage") == "en" {
            "en"
        } else {
            "zh-CN"
        };
        let lib = content();
        let mut preset = String::new();
        let (prompt, override_id) = match action {
            "translate" | "ask" | "selection" => {
                let (prompt_key, profile_key) = match action {
                    "translate" => ("translate.prompt", "translate.aiProfileId"),
                    "ask" => ("ask.prompt", "ask.aiProfileId"),
                    _ => ("contextSelectionEditPrompt", "contextSelectionAiProfileId"),
                };
                let custom = p.text(prompt_key).trim();
                let instruction = if custom.is_empty() {
                    lib[action][lang].as_str().unwrap()
                } else {
                    custom
                };
                let prompt = if action == "translate" {
                    let tag = p.text("translate.targetLanguage");
                    let name = lib["languages"][tag].as_str().unwrap_or("English");
                    if instruction.contains("{{language}}") {
                        instruction.replace("{{language}}", name)
                    } else {
                        format!("{instruction}\nTarget language: {name}")
                    }
                } else {
                    instruction.into()
                };
                (prompt, p.text(profile_key))
            }
            _ => {
                let rule = safe.and_then(|t| {
                    let app = AppMatch {
                        process: &t.process,
                        bundle_id: &t.bundle_id,
                        title: &t.title,
                        window_class: &t.window_class,
                        automation_id: &t.automation_id,
                    };
                    p.list("appPromptRules")
                        .iter()
                        .find(|r| matches_app(r, &app))
                });
                let active = p.text("activePresetId");
                let chosen = rule.and_then(|r| r["presetId"].as_str()).unwrap_or(active);
                let builtins = lib["presets"][lang].as_array().unwrap();
                let prompt = [chosen, active, styles::DEFAULT]
                    .into_iter()
                    .find_map(|id| {
                        let builtin = builtins.iter().find(|r| r["id"] == id);
                        p.list("promptPresets")
                            .iter()
                            .find(|r| {
                                r["id"] == id
                                    && (builtin.is_none()
                                        || r["builtinPromptLanguage"].as_str().unwrap_or("zh-CN")
                                            == lang)
                                    && r["systemPrompt"]
                                        .as_str()
                                        .is_some_and(|s| !s.trim().is_empty())
                            })
                            .or(builtin)
                    })
                    .unwrap();
                preset = prompt["name"].as_str().unwrap_or_default().into();
                let mut instruction = prompt["systemPrompt"].as_str().unwrap().trim().to_owned();
                for part in [
                    rule.and_then(|r| r["promptAppend"].as_str())
                        .unwrap_or_default(),
                    p.text("aiPromptAppend"),
                ] {
                    if !part.trim().is_empty() {
                        instruction.push_str("\n\n");
                        instruction.push_str(part.trim())
                    }
                }
                if !words.is_empty() && p.flag("injectHotwordsToPrompt") {
                    instruction
                        .push_str("\n\nPreserve these terms and correct obvious misrecognitions: ");
                    instruction.push_str(&words.join(", "));
                }
                (instruction, "")
            }
        };
        let profile = if action == "ask" {
            ask_profile(p, override_id)
        } else {
            ai(p, override_id)
        };
        Self {
            action,
            words,
            hints,
            context,
            prompt,
            preset,
            profile,
            app,
        }
    }
    pub fn skip(
        &self,
        p: &Preferences,
        samples: Option<usize>,
        integrated: bool,
        text: &str,
    ) -> Option<&'static str> {
        // The formatter treats ⋯, ~ and ～ as punctuation despite their Unicode math category.
        static CONTENT: LazyLock<Regex> = LazyLock::new(|| {
            Regex::new(r"[^\s\p{P}\p{Default_Ignorable_Code_Point}⋯~～]")
                .expect("transcript content pattern")
        });

        if self.action != "dictate" {
            return None;
        }
        if !p.ai_enabled {
            return Some("ai_off");
        }
        if integrated {
            return Some("integrated_asr");
        }
        match samples {
            None => Some("detector_unavailable"),
            Some(0) => Some("silence"),
            Some(n) if (n as f64) < p.ai_min_duration_sec * f64::from(SAMPLE_RATE) => {
                Some("speech_below_min")
            }
            _ if !CONTENT.is_match(text) => Some("punctuation_only"),
            _ => None,
        }
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn voice_actions_default_to_the_same_prompt_language_as_cleanup() {
        let mut p = Preferences::default();
        for lang in ["zh-CN", "en"] {
            if lang == "en" {
                p.extra
                    .insert("ai.builtinPromptLanguage".into(), "en".into());
            }
            let lib = content();
            assert_eq!(Plan::new(&p, "ask", None).prompt, lib["ask"][lang]);
            let translate = lib["translate"][lang]
                .as_str()
                .unwrap()
                .replace("{{language}}", "English");
            assert_eq!(Plan::new(&p, "translate", None).prompt, translate);
        }
    }

    #[test]
    fn instructions_for_every_style_follow_each_of_them() {
        let mut p = Preferences::default();
        p.extra
            .insert("aiPromptAppend".into(), " Use British spelling. ".into());
        for style in ["light", "coding"] {
            p.extra.insert("activePresetId".into(), style.into());
            let prompt = Plan::new(&p, "dictate", None).prompt;
            assert!(prompt.contains("<asr_text>"));
            assert!(prompt.ends_with("\n\nUse British spelling."), "{style}");
        }
        for action in ["translate", "ask"] {
            let prompt = Plan::new(&p, action, None).prompt;
            assert!(!prompt.contains("British"), "{action}");
        }
    }

    #[test]
    fn ask_only_reads_an_explicitly_shared_selection() {
        let mut p = Preferences {
            ai_enabled: true,
            context_aware_writing_enabled: true,
            ..Default::default()
        };
        assert_eq!(text_read(&p, "ask"), TextRead::None);
        p.extra.insert("ask.useSelection".into(), false.into());
        assert_eq!(text_read(&p, "ask"), TextRead::None);
        p.extra.insert("ask.useSelection".into(), true.into());
        assert_eq!(text_read(&p, "ask"), TextRead::Selection);
        assert_eq!(text_read(&p, "translate"), TextRead::None);
        assert_eq!(text_read(&p, "dictate"), TextRead::Context);
        p.ai_enabled = false;
        assert_eq!(text_read(&p, "dictate"), TextRead::None);
        assert_eq!(text_read(&p, "ask"), TextRead::Selection);
    }

    fn services() -> Preferences {
        let mut p = Preferences::default();
        p.extra
            .insert("cloudAi.activeProfileId".into(), "local".into());
        p.extra.insert(
            "cloudAi.profiles".into(),
            json!([
                {"id":"local","provider":"ollama","model":"local-model"},
                {"id":"proxy","provider":"deepseek","model":"deepseek-flash","apiUrl":"https://api.deepseek.com.example.org","apiKey":"proxy-key"},
                {"id":"other","provider":"deepseek","model":"other","apiUrl":"https://api.deepseek.com","apiKey":"key"},
                {"id":"incomplete","provider":"deepseek","model":"deepseek-flash","apiUrl":"https://api.deepseek.com","apiKey":" "},
                {"id":"no-url","provider":"deepseek","model":"deepseek-flash","apiUrl":"","apiKey":"key"},
                {"id":"compatible","provider":"openai_compat","model":"deepseek-flash","apiUrl":"https://api.deepseek.com/v1","apiKey":"key"},
                {"id":"native","provider":"deepseek","model":"deepseek-flash","apiUrl":"https://api.deepseek.com","apiKey":"key"}
            ]),
        );
        p
    }

    #[test]
    fn editor_and_recognition_agree_on_incomplete_and_keyless_destinations() {
        let mut p = Preferences::default();
        p.extra
            .insert("cloudAsr.activeProfileId".into(), json!("a"));
        for (fields, problem) in [
            (
                json!({"provider":"openai_compat","apiUrl":"http://127.0.0.1:9000/v1"}),
                None,
            ),
            (
                json!({"provider":"openai_compat","apiUrl":"file:///tmp"}),
                Some("asrProvider.missingUrl"),
            ),
            (
                json!({"provider":"doubao","console":"legacy","appId":"12"}),
                Some("asrProvider.missingAccessToken"),
            ),
            (
                json!({"provider":"qwen","model":"qwen3-asr-flash-realtime","apiKey":"local"}),
                None,
            ),
        ] {
            let mut row = fields;
            row["id"] = "a".into();
            p.extra.insert("cloudAsr.profiles".into(), json!([row]));
            assert_eq!(cloud(&p, vec![]).is_ok(), problem.is_none());
            assert_eq!(
                p.clone().visible().extra["cloudAsr.profiles"][0]["problem"],
                json!(problem)
            );
        }
        assert!(configured(
            &json!({"provider":"openai_compat","model":"m","apiKey":"local","apiUrl":"invalid"})
        )
        .is_none());
        let mut realtime = Profile {
            provider: "qwen".into(),
            model: "qwen3-asr-flash-realtime".into(),
            ..Default::default()
        };
        let buffered = cloud_profile(&p, realtime.clone(), vec![]).unwrap();
        assert!(
            buffered.model.live,
            "keep the route capability for buffered reporting"
        );
        assert!(!live_eligible(&buffered));
        realtime.workspace_id = "team".into();
        assert!(live_eligible(&cloud_profile(&p, realtime, vec![]).unwrap()));
        assert!(configured(&json!({"provider":"ollama","model":"m"})).is_some());
    }

    #[test]
    fn ask_prefers_a_searchable_service_without_changing_cleanup_or_translation() {
        let mut p = services();
        let id = |p: &Preferences, action| Plan::new(p, action, None).profile.unwrap().id;
        assert_eq!(id(&p, "ask"), "compatible");
        assert_eq!(id(&p, "dictate"), "local");
        assert_eq!(id(&p, "translate"), "local");
        p.extra
            .insert("cloudAi.activeProfileId".into(), "native".into());
        assert_eq!(id(&p, "ask"), "native");
        p.extra.insert("ask.aiProfileId".into(), "local".into());
        assert_eq!(id(&p, "ask"), "local");
        p.extra.insert("ask.aiProfileId".into(), "deleted".into());
        assert_eq!(id(&p, "ask"), "native");
        p.extra
            .insert("cloudAi.activeProfileId".into(), "local".into());
        p.extra
            .get_mut("cloudAi.profiles")
            .unwrap()
            .as_array_mut()
            .unwrap()
            .retain(|row| row["id"] != "native" && row["id"] != "compatible");
        assert_eq!(id(&p, "ask"), "local");
    }

    #[test]
    fn deleted_overrides_follow_action_defaults() {
        let mut p = services();
        p.ai_enabled = true;
        for key in [
            "translate.aiProfileId",
            "ask.aiProfileId",
            "contextSelectionAiProfileId",
        ] {
            p.extra.insert(key.into(), "deleted".into());
        }
        for (action, id) in [
            ("translate", "local"),
            ("ask", "compatible"),
            ("selection", "local"),
        ] {
            assert_eq!(Plan::new(&p, action, None).profile.unwrap().id, id);
        }
        p.extra
            .insert("contextSelectionAiProfileId".into(), "native".into());
        assert_eq!(
            Plan::new(&p, "selection", None).profile.unwrap().id,
            "native"
        );
        p.extra
            .insert("ask.aiProfileId".into(), "incomplete".into());
        assert!(Plan::new(&p, "ask", None).profile.is_none());
    }

    #[test]
    fn search_keys_never_cross_an_untrusted_origin() {
        let p = services();
        let mut profile = ask_profile(&p, "").unwrap();
        assert!(search_support(&profile).reuse_key);
        assert!(search_support(&profile).builtin);
        profile.provider = "deepseek".into();
        for origin in [
            "https://api.deepseek.com.example.org",
            "http://api.deepseek.com",
            "https://api.deepseek.com:8443",
            "https://api.deepseek.com@proxy.example",
        ] {
            profile.api_url = origin.into();
            assert!(!search_support(&profile).reuse_key);
        }
    }

    #[test]
    fn windows_metadata_matches_substrings_unless_known_process_takes_precedence() {
        let mut app = AppMatch {
            process: "browser.exe",
            window_class: "Chrome_WidgetWin_1",
            automation_id: "ComposeMessage",
            ..Default::default()
        };
        let by_class = json!({"enabled":true,"matcher":{"windowClasses":[" WidgetWin "]}});
        let by_control = json!({"enabled":true,"matcher":{"automationIds":["COMPOSE"]}});
        assert!(matches_app(&by_class, &app));
        assert!(matches_app(&by_control, &app));
        let named = json!({"enabled":true,"matcher":{
            "processNames":["mail.exe"], "windowClasses":["WidgetWin"], "automationIds":["Compose"]
        }});
        assert!(!matches_app(&named, &app));
        app.process = "";
        assert!(matches_app(&named, &app));
        app.bundle_id = "org.example.browser";
        assert!(!matches_app(&named, &app));
        app.automation_id = "";
        assert!(!matches_app(&by_control, &app));
        assert!(matches_app(&by_class, &app));
    }

    #[test]
    fn bundle_ids_disambiguate_electron_apps_and_preserve_executable_matching() {
        let rule = json!({"enabled":true,"matcher":{"processNames":["Code.exe","com.microsoft.VSCode"],"windowTitleIncludes":["code"]}});
        let matches = |process, bundle_id, title| {
            matches_app(
                &rule,
                &AppMatch {
                    process,
                    bundle_id,
                    title,
                    ..Default::default()
                },
            )
        };
        assert!(matches("Electron", "com.microsoft.vscode", ""));
        assert!(matches("", "com.microsoft.VSCode", ""));
        assert!(matches("CODE.EXE", "", ""));
        assert!(!matches("Electron", "com.example.Editor", "code"));
        assert!(!matches("", "com.example.Editor", "code"));
        assert!(matches("", "", "code"));
    }

    #[test]
    fn cleanup_uses_only_positive_voice_time() {
        let cases: Vec<Value> =
            serde_json::from_str(include_str!("../../../fixtures/cleanup.json")).unwrap();
        let mut p = Preferences {
            ai_enabled: true,
            ..Default::default()
        };
        let plan = Plan::new(&p, "dictate", None);
        for row in cases {
            p.ai_min_duration_sec = row["minSec"].as_f64().unwrap();
            let n = row["voicedMs"].as_u64().map(|ms| ms as usize * 16);
            assert_eq!(
                plan.skip(&p, n, false, "Hello").is_none(),
                row["cleanup"],
                "{}",
                row["case"]
            );
        }
    }

    #[test]
    fn cleanup_skips_punctuation_only_in_ordinary_dictation() {
        let p = Preferences {
            ai_enabled: true,
            ai_min_duration_sec: 0.,
            ..Default::default()
        };
        let plan = Plan::new(&p, "dictate", None);
        let skip = |text| plan.skip(&p, Some(16000), false, text);
        for text in [
            " \t\n",
            "...",
            "……",
            "⋯⋯",
            "～～",
            "〜〜",
            "~~",
            "。？！、　「，」\n—",
            "…\u{200b}",
            "\u{feff}？\u{200d}",
        ] {
            assert_eq!(skip(text), Some("punctuation_only"), "{text:?}");
        }
        for text in ["7", "＋", "$", "✓", "谁？", "Why?", "\u{200b}∞"] {
            assert_eq!(skip(text), None, "{text:?}");
        }
        for action in ["ask", "translate", "selection"] {
            let explicit = Plan::new(&p, action, None);
            assert_eq!(explicit.skip(&p, None, true, "？"), None);
        }
        assert_eq!(
            plan.skip(&p, Some(16000), true, "…"),
            Some("integrated_asr")
        );
    }
    #[test]
    fn local_hints_follow_the_model_and_filter_before_the_limit() {
        let mut p = Preferences::default();
        let mut terms = vec![
            "A".repeat(129),
            "名".repeat(43),
            "坏\0词".into(),
            "a\0b".into(),
            "<|im_start|>".into(),
            "中文".into(),
            "B".repeat(128),
        ];
        terms.extend((0..51).map(|i| format!("Term{i}")));
        p.extra.insert(
            "customHotwordThemes".into(),
            json!([{"id":"g","words":terms}]),
        );
        p.extra
            .insert("customThemeActive".into(), json!({"g":true}));
        for id in [
            "qwen3-asr-0.6b-gguf",
            "qwen3-asr-1.7b-q4-gguf",
            "qwen3-asr-1.7b-gguf",
            "funasr-nano-2512-gguf",
        ] {
            p.model = id.into();
            let hints = local_hints(&p).unwrap();
            assert!(!hints.ascii_only);
            assert_eq!(hints.words, terms[5..55]);
        }
        p.model = "parakeet-unified-en-0.6b-gguf".into();
        let hints = local_hints(&p).unwrap();
        assert!(hints.ascii_only);
        assert_eq!(hints.words, terms[6..56]);
        let plan = Plan::new(&p, "dictate", None);
        assert_eq!(plan.words, terms);
        for id in [
            "sensevoice-small-gguf",
            "nemotron-asr-streaming-0.6b-gguf",
            "unknown",
        ] {
            p.model = id.into();
            assert!(local_hints(&p).is_none());
        }
    }

    #[test]
    fn local_hints_skip_only_the_tokens_each_model_rejects() {
        let mut p = Preferences::default();
        let mut terms = vec![
            "<blank1>".into(),
            "X<blank27>Y".into(),
            "<tts_pad>".into(),
            "<tts_text_bos>".into(),
            "<tts_text_eod>".into(),
            "<tts_text_bos_single>".into(),
            "<blank28>".into(),
            "<blank01>".into(),
            "C#".into(),
            "@alice".into(),
            "C++".into(),
            "O'Neil Jr.".into(),
        ];
        terms.extend((0..50).map(|i| format!("Name{i}")));
        p.extra.insert(
            "customHotwordThemes".into(),
            json!([{"id":"g","words":terms}]),
        );
        p.extra
            .insert("customThemeActive".into(), json!({"g":true}));
        for (id, first) in [
            ("funasr-nano-2512-gguf", 0),
            ("qwen3-asr-0.6b-gguf", 6),
            ("qwen3-asr-1.7b-q4-gguf", 6),
            ("qwen3-asr-1.7b-gguf", 6),
            ("parakeet-unified-en-0.6b-gguf", 10),
        ] {
            p.model = id.into();
            let hints = local_hints(&p).unwrap();
            assert_eq!(hints.words, terms[first..first + 50], "{id}");
        }
    }

    #[test]
    fn local_hints_reach_eligible_names_beyond_the_spelling_limit() {
        let mut p = Preferences {
            model: "parakeet-unified-en-0.6b-gguf".into(),
            ..Preferences::default()
        };
        p.extra
            .insert("builtinSetActive".into(), json!({"ai":true}));
        p.extra
            .insert("builtinSetWords".into(), json!({"ai":["OpenAI"]}));
        let mut terms: Vec<_> = (0..1000).map(|i| format!("名称{i}")).collect();
        terms.extend((0..51).map(|i| format!("Name{i}")));
        p.extra.insert(
            "customHotwordThemes".into(),
            json!([{"id":"g","words":terms}]),
        );
        p.extra
            .insert("customThemeActive".into(), json!({"g":true}));
        let plan = Plan::new(&p, "dictate", None);
        assert_eq!(plan.hints, terms[1000..1050]);
        assert_eq!(local_hints(&p).unwrap().words, plan.hints);
        assert_eq!(plan.words[0], "OpenAI");
        assert_eq!(plan.words[1..], terms[..999]);
    }

    #[test]
    fn local_hints_prioritize_additions_without_changing_spelling_or_cloud_order() {
        let mut p = Preferences {
            model: "funasr-nano-2512-gguf".into(),
            ..Preferences::default()
        };
        p.extra
            .insert("builtinSetActive".into(), json!({"ai":true}));
        p.extra
            .insert("builtinSetWords".into(), json!({"ai":["OpenAI","ChatGPT"]}));
        p.extra.insert(
            "builtinSetExtraWords".into(),
            json!({"ai":["Extra","Extra"]}),
        );
        p.extra.insert(
            "customHotwordThemes".into(),
            json!([{"id":"off","words":["Hidden"]},{"id":"g","words":["oPenAi"," TerraX "]}]),
        );
        p.extra
            .insert("customThemeActive".into(), json!({"g":true}));
        let plan = Plan::new(&p, "dictate", None);
        assert_eq!(
            plan.hints,
            ["Extra", "oPenAi", "TerraX", "OpenAI", "ChatGPT"]
        );
        assert_eq!(
            plan.words,
            ["OpenAI", "ChatGPT", "Extra", "oPenAi", "TerraX"]
        );
        p.work_mode = "cloud_api".into();
        let cloud = Plan::new(&p, "dictate", None);
        assert!(cloud.hints.is_empty());
        assert_eq!(plan.words, cloud.words);
    }

    #[test]
    fn hotwords_are_deduplicated_and_injection_opt_in() {
        let mut p = Preferences::default();
        p.extra.insert(
            "customHotwordThemes".into(),
            json!([{"id":"g","words":["TerraX"," TerraX "]}]),
        );
        p.extra
            .insert("customThemeActive".into(), json!({"g":true}));
        let a = Plan::new(&p, "dictate", None);
        assert_eq!(a.words, ["TerraX"]);
        assert!(!a.prompt.contains("TerraX"));
        p.extra.insert("injectHotwordsToPrompt".into(), true.into());
        assert!(Plan::new(&p, "dictate", None).prompt.contains("TerraX"));
        let r = json!({"enabled":true,"matcher":{"processNames":["teams.exe"],"windowTitleIncludes":["teams"]}});
        let mut app = AppMatch {
            process: "Outlook.exe",
            title: "Teams",
            ..Default::default()
        };
        assert!(!matches_app(&r, &app));
        app.process = "TEAMS.exe";
        app.title = "";
        assert!(matches_app(&r, &app));
    }
}
