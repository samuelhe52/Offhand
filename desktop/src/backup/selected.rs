use super::{Preferences, INVALID};
use serde_json::{json, Map, Value};
use std::collections::{HashMap, HashSet};
use uuid::Uuid;

pub(super) const BUILTIN: [&str; 4] = ["intent", "faithful", "zh2en", "casual"];

fn builtin_name(folded: &str) -> bool {
    // The bundled prompt definitions use English names in both languages.
    // The UI also displays localized names, even without any saved overrides.
    matches!(
        folded,
        "意图整理" | "忠实校对" | "中翻英忠实校对" | "口语化整理"
    ) || crate::system::content()["presets"]["en"]
        .as_array()
        .unwrap()
        .iter()
        .any(|row| {
            row["name"]
                .as_str()
                .is_some_and(|name| name.eq_ignore_ascii_case(folded))
        })
}

fn items<'a>(prefs: &'a Preferences, key: &str) -> &'a [Value] {
    prefs
        .extra
        .get(key)
        .and_then(Value::as_array)
        .map_or(&[], Vec::as_slice)
}

pub(super) fn active_count(prefs: &Preferences) -> usize {
    let Some(active) = prefs.extra.get("customThemeActive") else {
        return 0;
    };
    items(prefs, "customHotwordThemes")
        .iter()
        .filter(|g| g["id"].as_str().is_some_and(|id| active[id] == true))
        .flat_map(|g| g["words"].as_array().into_iter().flatten())
        .filter_map(Value::as_str)
        .collect::<HashSet<_>>()
        .len()
}

pub(super) fn export(
    prefs: &Preferences,
    groups: &[String],
    replacements: bool,
    presets: &[String],
) -> Result<Value, String> {
    let mut result = Map::new();
    if !groups.is_empty() {
        let active = prefs.extra.get("customThemeActive");
        let wanted: HashSet<_> = groups.iter().map(String::as_str).collect();
        let mut list = Vec::new();
        for group in items(prefs, "customHotwordThemes") {
            let id = group["id"].as_str().ok_or(INVALID)?;
            if wanted.contains(id) {
                list.push(json!({"name":group["name"],"words":group["words"],"enabled":active.is_some_and(|a|a[id]==true)}));
            }
        }
        if list.len() != groups.len() {
            return Err(super::CHANGED.into());
        }
        result.insert("hotwordGroups".into(), Value::Array(list));
    }
    if replacements {
        let mut rules = prefs
            .extra
            .get("textReplacements")
            .cloned()
            .unwrap_or_else(crate::text::default_replacements);
        for rule in rules.as_array_mut().ok_or(INVALID)? {
            rule.as_object_mut()
                .ok_or(INVALID)?
                .retain(|k, _| matches!(k.as_str(), "from" | "to" | "enabled"));
        }
        result.insert("textReplacements".into(), rules);
    }
    if !presets.is_empty() {
        let wanted: HashSet<_> = presets.iter().map(String::as_str).collect();
        let mut list = Vec::new();
        for preset in items(prefs, "promptPresets") {
            let id = preset["id"].as_str().ok_or(INVALID)?;
            if wanted.contains(id) && !BUILTIN.contains(&id) && preset["builtin"] != true {
                list.push(json!({"name":preset["name"], "systemPrompt":preset["systemPrompt"]}));
            }
        }
        if list.len() != presets.len() {
            return Err(super::CHANGED.into());
        }
        result.insert("promptPresets".into(), Value::Array(list));
    }
    if result.is_empty() {
        return Err(INVALID.into());
    }
    Ok(Value::Object(result))
}

pub(super) fn string<'a>(v: &'a Value, key: &str) -> Result<&'a str, String> {
    v[key]
        .as_str()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| INVALID.into())
}

pub(super) fn words(value: &Value) -> Result<Vec<&str>, String> {
    let mut seen = HashSet::new();
    let mut words = Vec::new();
    for item in value.as_array().ok_or(INVALID)? {
        let word = item.as_str().ok_or(INVALID)?.trim();
        if !word.is_empty() && seen.insert(word) {
            words.push(word);
        }
    }
    Ok(words)
}

fn group_merge(
    groups: &mut Vec<Value>,
    index: &mut HashMap<String, usize>,
    active: &mut Map<String, Value>,
    source: &Value,
    enabled: bool,
) -> Result<bool, String> {
    let name = string(source, "name")?;
    let key = name.to_lowercase();
    let additions = words(&source["words"])?;
    if let Some(&position) = index.get(&key) {
        let list = groups[position]["words"].as_array_mut().ok_or(INVALID)?;
        let current = list
            .iter()
            .filter_map(Value::as_str)
            .map(str::trim)
            .collect::<HashSet<_>>();
        let extra: Vec<_> = additions
            .into_iter()
            .filter(|word| !current.contains(*word))
            .map(Value::from)
            .collect();
        let changed = !extra.is_empty();
        list.extend(extra);
        Ok(changed)
    } else {
        let id = Uuid::new_v4().to_string();
        index.insert(key, groups.len());
        groups.push(json!({"id":id, "name":name, "words":additions}));
        active.insert(id, json!(enabled));
        Ok(true)
    }
}

pub(super) fn merge(
    old: &Preferences,
    input: &Value,
    sections: &mut Vec<Value>,
) -> Result<Preferences, String> {
    let mut next = old.clone();
    for (kind, key) in [
        ("hotwordGroups", "customHotwordThemes"),
        ("textReplacements", "textReplacements"),
        ("promptPresets", "promptPresets"),
    ] {
        let Some(selected) = input.get(kind) else {
            continue;
        };
        let selected = selected.as_array().ok_or(INVALID)?;
        let mut active = if kind == "hotwordGroups" {
            next.extra
                .remove("customThemeActive")
                .unwrap_or_else(|| json!({}))
        } else {
            Value::Null
        };
        let rows = next
            .extra
            .entry(key)
            .or_insert_with(|| {
                if key == "textReplacements" {
                    crate::text::default_replacements()
                } else {
                    json!([])
                }
            })
            .as_array_mut()
            .ok_or(INVALID)?;
        let mut index = HashMap::new();
        let mut prompts = HashSet::new();
        for (i, row) in rows.iter().enumerate() {
            let name = if key == "textReplacements" {
                string(row, "from")?.to_owned()
            } else {
                string(row, "name")?.to_lowercase()
            };
            if key == "promptPresets" {
                prompts.insert((name.clone(), string(row, "systemPrompt")?.to_owned()));
            }
            index.entry(name).or_insert(i);
        }
        let mut added = 0;
        let mut updated = 0;
        let mut skipped = 0;
        for item in selected {
            let enabled = match item.get("enabled") {
                Some(v) => v.as_bool().ok_or(INVALID)?,
                None => true,
            };
            let before = rows.len();
            let changed = match kind {
                "hotwordGroups" => group_merge(
                    rows,
                    &mut index,
                    active.as_object_mut().ok_or(INVALID)?,
                    item,
                    enabled,
                )?,
                "textReplacements" => {
                    let from = string(item, "from")?;
                    let to = item["to"].as_str().ok_or(INVALID)?;
                    if let Some(&i) = index.get(from) {
                        let changed = rows[i]["to"] != to;
                        if changed {
                            rows[i]["to"] = json!(to);
                        }
                        changed
                    } else {
                        index.insert(from.to_owned(), rows.len());
                        rows.push(json!({"id":Uuid::new_v4().to_string(), "from":from, "to":to, "enabled":enabled}));
                        true
                    }
                }
                _ => {
                    let base = string(item, "name")?;
                    let prompt = string(item, "systemPrompt")?;
                    let mut name = base.to_owned();
                    let mut suffix = 1;
                    let mut duplicate = false;
                    loop {
                        let folded = name.to_lowercase();
                        if !index.contains_key(&folded) && !builtin_name(&folded) {
                            index.insert(folded.clone(), rows.len());
                            prompts.insert((folded, prompt.to_owned()));
                            rows.push(json!({"id":Uuid::new_v4().to_string(), "name":name, "systemPrompt":prompt}));
                            break;
                        }
                        if prompts.contains(&(folded, prompt.to_owned())) {
                            duplicate = true;
                            break;
                        }
                        name = if suffix == 1 {
                            format!("{base} (Imported)")
                        } else {
                            format!("{base} (Imported {suffix})")
                        };
                        suffix += 1;
                    }
                    !duplicate
                }
            };
            if !changed {
                skipped += 1;
            } else if before == rows.len() {
                updated += 1;
            } else {
                added += 1;
            }
        }
        if kind == "hotwordGroups" {
            next.extra.insert("customThemeActive".into(), active);
        }
        sections.push(json!({"kind":kind, "total":selected.len(), "added":added, "updated":updated, "skipped":skipped}));
    }
    if sections.is_empty() {
        return Err(INVALID.into());
    }
    Ok(next)
}
