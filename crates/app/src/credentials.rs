//! The settings editor receives references, never stored passwords. A reference
//! is a revision marker, not authorization: only a matching destination can reuse it.
use crate::{policy, preferences::Preferences, store::message};
use offhand_routes::{AiProfile, Profile};
use serde_json::{json, Map, Value};
use std::{
    collections::{HashMap, HashSet},
    hash::{BuildHasher, RandomState},
    sync::LazyLock,
};

const AI: &str = "cloudAi.profiles";
const ASR: &str = "cloudAsr.profiles";
const FIELDS: [(&str, &str); 2] = [("apiKey", "apiKeyRef"), ("otherKey", "otherKeyRef")];
const STALE: &str = "Service changed. Reopen the editor or enter a new key. / 服务已更改，请重新打开编辑器或输入新密钥。";

fn text<'a>(row: &'a Value, name: &str) -> &'a str {
    row[name].as_str().unwrap_or("")
}

fn revision(group: &str, row: &Value, field: &str) -> String {
    static HASH: LazyLock<RandomState> = LazyLock::new(RandomState::new);
    let n = HASH.hash_one((group, text(row, "id"), field, text(row, field)));
    format!("{n:016x}")
}

fn legacy_token(row: &Value, field: &str) -> bool {
    (row["console"] == "legacy") != (field == "otherKey")
}

fn workspace_host(row: &Value) -> &str {
    if !text(row, "workspaceId").trim().is_empty() {
        let profile = Profile {
            provider: text(row, "provider").into(),
            model: text(row, "model").into(),
            ..Default::default()
        };
        if offhand_routes::catalog::resolve(&profile).is_ok_and(|m| m.workspace) {
            return text(row, "workspaceId").trim();
        }
    }
    ""
}

fn same_destination(group: &str, source: &Value, field: &str, dest: &Value, slot: &str) -> bool {
    let provider = text(source, "provider");
    if provider != text(dest, "provider") || legacy_token(source, field) != legacy_token(dest, slot)
    {
        return false;
    }
    let before = text(source, "apiUrl");
    let after = text(dest, "apiUrl");
    if group == AI {
        offhand_routes::writing::same_endpoint(provider, before, after)
    } else {
        before.trim() == after.trim() && workspace_host(source) == workspace_host(dest)
    }
}

pub fn redact(p: &mut Preferences) {
    for (key, flag) in [
        ("ask.searchApiKey", "ask.hasSearchApiKey"),
        ("webdav.password", "webdav.hasPassword"),
    ] {
        let set = p
            .extra
            .remove(key)
            .is_some_and(|v| v.as_str().is_some_and(|s| !s.is_empty()));
        p.extra.insert(flag.into(), set.into());
    }
    for legacy in ["cloudAi.apiKey", "cloudAsr.apiKey", "cloudAsr.otherKey"] {
        p.extra.remove(legacy);
    }
    for group in [AI, ASR] {
        let Some(rows) = p.extra.get_mut(group).and_then(Value::as_array_mut) else {
            continue;
        };
        for row in rows {
            if !row.is_object() {
                continue;
            }
            let problem = if group == AI {
                policy::configured(row)
                    .is_none()
                    .then_some("ai.status.incompleteHint")
            } else {
                policy::speech_profile(row).err()
            };
            row["problem"] = json!(problem);
            for (field, reference) in FIELDS {
                if !text(row, field).is_empty() {
                    row[reference] = revision(group, row, field).into();
                    row[field] = Value::String(String::new());
                }
            }
        }
    }
}

/// Resolve against one locked snapshot, before applying *any* part of the patch.
/// Duplicating a profile for a second model is allowed; changing hosts is not.
pub fn resolve(p: &Preferences, patch: &mut Map<String, Value>) -> Result<(), String> {
    for group in [AI, ASR] {
        let Some(value) = patch.get_mut(group) else {
            continue;
        };
        let mut saved = HashMap::new();
        for row in p
            .extra
            .get(group)
            .and_then(Value::as_array)
            .into_iter()
            .flatten()
        {
            for (field, _) in FIELDS {
                if !text(row, field).is_empty() {
                    saved.insert(revision(group, row, field), (row, field));
                }
            }
        }
        let mut ids = HashSet::new();
        for row in value.as_array_mut().ok_or("Invalid service list")? {
            let id = text(row, "id");
            if id.is_empty() || !ids.insert(id.to_owned()) {
                return Err("Invalid service ID".into());
            }
            for (slot, reference) in FIELDS {
                if let Some(key) = row[reference].as_str() {
                    let &(source, field) = saved.get(key).ok_or(STALE)?;
                    if !same_destination(group, source, field, row, slot)
                        || !text(row, slot).is_empty()
                    {
                        return Err(STALE.into());
                    }
                    row[slot] = source[field].clone();
                }
            }
            // Only portable profile fields belong on disk, never UI status or references.
            *row = if group == ASR {
                serde_json::to_value(
                    serde_json::from_value::<Profile>(row.take()).map_err(message)?,
                )
            } else {
                serde_json::to_value(
                    serde_json::from_value::<AiProfile>(row.take()).map_err(message)?,
                )
            }
            .map_err(message)?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn settings() -> Preferences {
        serde_json::from_value(json!({
            "cloudAi.profiles":[{"id":"a","provider":"deepseek","model":"one","apiUrl":"https://one.test/v1","apiKey":"secret-chat"}],
            "cloudAsr.profiles":[{"id":"b","provider":"doubao","console":"new","apiKey":"secret-new","otherKey":"secret-old"}],
            "webdav.password":"secret-dav", "ask.searchApiKey":"secret-search", "cloudAsr.apiKey":"secret-compat"
        })).unwrap()
    }
    fn edit(p: &Preferences, group: &str) -> Map<String, Value> {
        let mut view = p.clone().visible();
        assert!(!serde_json::to_string(&view).unwrap().contains("secret-"));
        assert_eq!(view.extra["webdav.hasPassword"], true);
        assert_eq!(view.extra["ask.hasSearchApiKey"], true);
        Map::from_iter([(group.into(), view.extra.remove(group).unwrap())])
    }
    #[test]
    fn explicit_and_implicit_default_addresses_refer_to_the_same_service() {
        let mut p = settings();
        p.extra.insert(
            AI.into(),
            json!([{"id":"one","provider":"openrouter","apiUrl":"","apiKey":"secret-ai"}]),
        );
        let mut patch = edit(&p, AI);
        patch.get_mut(AI).unwrap()[0]["apiUrl"] = "https://openrouter.ai/api/v1".into();
        resolve(&p, &mut patch).unwrap();
        assert_eq!(patch[AI][0]["apiKey"], "secret-ai");
    }

    #[test]
    fn compare_the_request_target_not_the_form_spelling() {
        let p = settings();
        for (url, retained) in [
            ("https://one.test/v1/", true),
            ("https://ONE.test:443/v1/chat/completions", true),
            ("https://one.test/v2", false),
            ("https://one.test/v1?tenant=other", false),
        ] {
            let mut patch = edit(&p, AI);
            patch.get_mut(AI).unwrap()[0]["apiUrl"] = url.into();
            assert_eq!(resolve(&p, &mut patch).is_ok(), retained, "{url}");
            if retained {
                assert_eq!(patch[AI][0]["apiKey"], "secret-chat");
            }
        }
    }

    #[test]
    fn a_legacy_route_cannot_reuse_a_saved_token_in_another_workspace() {
        let mut p = settings();
        p.extra.insert(ASR.into(), json!([{"id":"x","provider":"qwen_realtime","workspaceId":"one","apiKey":"secret-workspace"}]));
        let mut patch = edit(&p, ASR);
        patch.get_mut(ASR).unwrap()[0]["workspaceId"] = "two".into();
        assert!(resolve(&p, &mut patch).is_err());
    }

    #[test]
    fn a_workspace_key_must_not_follow_a_switch_to_the_shared_host() {
        let mut p = settings();
        p.extra.insert(ASR.into(), json!([{"id":"x","provider":"qwen","model":"qwen3-asr-flash-realtime","workspaceId":"my-space","apiKey":"secret-workspace"}]));
        let mut patch = edit(&p, ASR);
        patch.get_mut(ASR).unwrap()[0]["model"] = "qwen3-asr-flash".into();
        assert!(resolve(&p, &mut patch).is_err());
    }

    #[test]
    fn editing_a_restored_service_trims_the_address_without_losing_its_key() {
        let mut p = settings();
        p.extra.get_mut(AI).unwrap()[0]["apiUrl"] = " https://one.test/v1 ".into();
        let mut patch = edit(&p, AI);
        let row = &mut patch.get_mut(AI).unwrap()[0];
        row["apiUrl"] = "https://one.test/v1".into();
        row["model"] = "two".into();
        resolve(&p, &mut patch).unwrap();
        assert_eq!(patch[AI][0]["apiKey"], "secret-chat");
    }

    #[test]
    fn reuse_only_for_the_same_destination_and_current_revision() {
        let p = settings();
        let mut patch = edit(&p, AI);
        let mut duplicate = patch[AI][0].clone();
        duplicate["id"] = "a2".into();
        duplicate["model"] = "two".into();
        patch
            .get_mut(AI)
            .unwrap()
            .as_array_mut()
            .unwrap()
            .push(duplicate);
        for (field, value) in [
            ("apiUrl", "https://one.test/other"),
            ("provider", "openai_compat"),
            ("apiKeyRef", "stale"),
        ] {
            let mut redirected = patch.clone();
            redirected.get_mut(AI).unwrap()[1][field] = value.into();
            assert!(resolve(&p, &mut redirected).is_err());
        }
        assert!(resolve(&Preferences::default(), &mut patch.clone()).is_err());
        let mut changed = p.clone();
        changed.extra.get_mut(AI).unwrap()[0]["apiKey"] = "different".into();
        assert!(resolve(&changed, &mut patch.clone()).is_err());
        resolve(&p, &mut patch).unwrap();
        assert_eq!(patch[AI][1]["apiKey"], "secret-chat");
        assert!(patch[AI][1].get("apiKeyRef").is_none());
        assert!(patch[AI][0].get("problem").is_none());
    }
    #[test]
    fn console_switch_preserves_both_keys_and_clear_or_replace_is_explicit() {
        let p = settings();
        let mut patch = edit(&p, ASR);
        let row = &mut patch.get_mut(ASR).unwrap()[0];
        row["console"] = "legacy".into();
        let new = row["apiKeyRef"].take();
        row["apiKeyRef"] = row["otherKeyRef"].take();
        row["otherKeyRef"] = new;
        resolve(&p, &mut patch).unwrap();
        assert_eq!(patch[ASR][0]["apiKey"], "secret-old");
        assert_eq!(patch[ASR][0]["otherKey"], "secret-new");
        for key in ["", "replacement"] {
            let mut patch = edit(&p, AI);
            let row = &mut patch.get_mut(AI).unwrap()[0];
            row.as_object_mut().unwrap().remove("apiKeyRef");
            row["apiKey"] = key.into();
            resolve(&p, &mut patch).unwrap();
            assert_eq!(patch[AI][0]["apiKey"], key);
        }
    }
}
