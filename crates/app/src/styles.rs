//! The built-in cleanup styles, and the move from the four that version 0.3.0 had.
use serde_json::{json, Map, Value};

pub const DEFAULT: &str = "clean";
pub const BUILTIN: [&str; 4] = ["light", "clean", "organized", "coding"];

fn successor(id: &str) -> Option<&'static str> {
    match id {
        "intent" | "casual" | "zh2en" => Some("clean"),
        "faithful" => Some("light"),
        _ => None,
    }
}

fn language(row: &Value) -> &str {
    row["builtinPromptLanguage"].as_str().unwrap_or("zh-CN")
}

/// UNTIL 0.6.0, with `successor` and `language`.
///
/// Point saved choices at the new styles. A built-in prompt the user had edited is
/// their own writing, so it stays in use as one of their own styles.
pub fn upgrade(settings: &mut Map<String, Value>) {
    let active_language = settings
        .get("ai.builtinPromptLanguage")
        .and_then(Value::as_str)
        .unwrap_or("zh-CN")
        .to_owned();
    let mut edited = Vec::new();
    if let Some(rows) = settings
        .get_mut("promptPresets")
        .and_then(Value::as_array_mut)
    {
        for row in rows {
            let Some(old) = row["id"].as_str().filter(|id| successor(id).is_some()) else {
                continue;
            };
            let old = old.to_owned();
            let english = language(row) == "en";
            let id = format!("{old}-{}", if english { "en" } else { "zh" });
            let name = match (old.as_str(), english) {
                ("intent", true) => "Intent cleanup (edited)",
                ("intent", false) => "意图整理（已修改）",
                ("faithful", true) => "Faithful cleanup (edited)",
                ("faithful", false) => "忠实校对（已修改）",
                ("zh2en", true) => "Chinese to English (edited)",
                ("zh2en", false) => "中翻英忠实校对（已修改）",
                (_, true) => "Conversational cleanup (edited)",
                (_, false) => "口语化整理（已修改）",
            };
            let used = language(row) == active_language;
            *row = json!({"id":id, "name":name, "systemPrompt":row["systemPrompt"]});
            if used {
                edited.push((old, id));
            }
        }
    }
    let current = |old: &str| {
        edited
            .iter()
            .find(|(id, _)| id == old)
            .map(|(_, id)| id.clone())
            .or_else(|| successor(old).map(str::to_owned))
    };
    // Version 0.3.0 used "intent" until a style was chosen, and saved nothing.
    let chosen = settings.get("activePresetId").and_then(Value::as_str);
    if let Some(id) = current(chosen.unwrap_or("intent")) {
        if chosen.is_some() || id != DEFAULT {
            settings.insert("activePresetId".into(), json!(id));
        }
    }
    if let Some(rules) = settings
        .get_mut("appPromptRules")
        .and_then(Value::as_array_mut)
    {
        for rule in rules {
            if let Some(id) = rule["presetId"].as_str().and_then(current) {
                rule["presetId"] = json!(id);
            }
        }
    }
    if let Some(keys) = settings
        .get_mut("presetShortcuts")
        .and_then(Value::as_object_mut)
    {
        // Several old styles lead to one new style. The first shortcut wins.
        for old in ["intent", "faithful", "casual", "zh2en"] {
            if let (Some(key), Some(id)) = (keys.remove(old), current(old)) {
                keys.entry(id).or_insert(key);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn upgraded(value: Value) -> Value {
        let mut map = value.as_object().unwrap().clone();
        upgrade(&mut map);
        let once = map.clone();
        upgrade(&mut map);
        assert_eq!(map, once, "upgrading twice changes nothing");
        Value::Object(map)
    }

    #[test]
    fn old_choices_lead_to_the_new_styles() {
        let result = upgraded(json!({
            "activePresetId":"intent",
            "appPromptRules":[{"id":"mail","presetId":"faithful"},{"id":"chat","presetId":"mine"},{"id":"none"}],
            "presetShortcuts":{"casual":"F8","intent":"F9","mine":"F10"}
        }));
        assert_eq!(result["activePresetId"], "clean");
        assert_eq!(result["appPromptRules"][0]["presetId"], "light");
        assert_eq!(result["appPromptRules"][1]["presetId"], "mine");
        assert!(result["appPromptRules"][2].get("presetId").is_none());
        assert_eq!(
            result["presetShortcuts"],
            json!({"clean":"F9","mine":"F10"})
        );
    }

    #[test]
    fn an_edited_built_in_prompt_stays_in_use() {
        let result = upgraded(json!({
            "ai.builtinPromptLanguage":"en",
            "activePresetId":"casual",
            "promptPresets":[
                {"id":"casual","name":"x","systemPrompt":"my words","builtin":true,"builtinPromptLanguage":"en"},
                {"id":"casual","name":"x","systemPrompt":"我的话","builtin":true},
                {"id":"mine","name":"Mine","systemPrompt":"other"}
            ],
            "presetShortcuts":{"casual":"F8"}
        }));
        assert_eq!(result["activePresetId"], "casual-en");
        assert_eq!(result["presetShortcuts"], json!({"casual-en":"F8"}));
        let rows = result["promptPresets"].as_array().unwrap();
        assert_eq!(
            rows[0],
            json!({"id":"casual-en","name":"Conversational cleanup (edited)","systemPrompt":"my words"})
        );
        assert_eq!(rows[1]["id"], "casual-zh");
        assert_eq!(rows[1]["systemPrompt"], "我的话");
        assert_eq!(rows[2]["id"], "mine");
    }

    #[test]
    fn the_old_default_stays_in_use_only_if_it_was_edited() {
        let edited = json!({"promptPresets":[{"id":"intent","name":"x","systemPrompt":"我的话","builtin":true}]});
        assert_eq!(upgraded(edited)["activePresetId"], "intent-zh");
        assert!(upgraded(json!({})).get("activePresetId").is_none());
        // An edit in the other language was not the prompt in use.
        let unused = json!({"promptPresets":[{"id":"intent","name":"x","systemPrompt":"my words","builtin":true,"builtinPromptLanguage":"en"}]});
        assert!(upgraded(unused).get("activePresetId").is_none());
    }

    #[test]
    fn every_built_in_style_has_both_languages() {
        for language in ["en", "zh-CN"] {
            let ids: Vec<_> = crate::system::content()["presets"][language]
                .as_array()
                .unwrap()
                .iter()
                .map(|row| {
                    assert!(row["systemPrompt"].as_str().unwrap().contains("<asr_text>"));
                    row["id"].as_str().unwrap().to_owned()
                })
                .collect();
            assert_eq!(ids, BUILTIN);
        }
        assert!(BUILTIN.contains(&DEFAULT));
    }
}
