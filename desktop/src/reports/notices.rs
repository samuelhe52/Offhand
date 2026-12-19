use chrono::{DateTime, Utc};
use serde::Deserialize;
use serde_json::{json, Value};
use std::cmp::Ordering;

#[derive(Default, Deserialize)]
#[serde(rename_all = "camelCase")]
struct Copy {
    title: Option<String>,
    body: Option<String>,
    link_label: Option<String>,
}

#[derive(Default, Deserialize)]
#[serde(deny_unknown_fields)]
struct Languages {
    #[serde(default)]
    en: Copy,
    #[serde(rename = "zh-CN", default)]
    zh: Copy,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Notice {
    id: String,
    level: String,
    title: String,
    body: Option<String>,
    link_label: Option<String>,
    link_url: Option<String>,
    #[serde(default)]
    translations: Languages,
    min_version: Option<String>,
    max_version: Option<String>,
    start_at: Option<String>,
    end_at: Option<String>,
    dismissible: Option<bool>,
}

fn compare(current: &str, bound: &str) -> Ordering {
    let mut left = current.split('.');
    let mut right = bound.split('.');
    loop {
        let (a, b) = (left.next(), right.next());
        if a.is_none() && b.is_none() {
            return Ordering::Equal;
        }
        let number = |s: Option<&str>| s.and_then(|v| v.parse::<u64>().ok()).unwrap_or(0);
        let ord = number(a).cmp(&number(b));
        if !ord.is_eq() {
            return ord;
        }
    }
}

pub(super) fn display(
    raw: Value,
    locale: &str,
    version: &str,
    now: DateTime<Utc>,
) -> Option<Value> {
    let n: Notice = serde_json::from_value(raw).ok()?;
    let timestamp = |raw: Option<&str>| raw.and_then(|s| s.parse::<DateTime<Utc>>().ok());
    let end = timestamp(n.end_at.as_deref());
    if n.id.trim().is_empty()
        || n.id.len() > 256
        || n.title.trim().is_empty()
        || !matches!(n.level.as_str(), "info" | "warning" | "critical")
        || n.min_version
            .as_deref()
            .is_some_and(|v| !v.is_empty() && compare(version, v).is_lt())
        || n.max_version
            .as_deref()
            .is_some_and(|v| !v.is_empty() && compare(version, v).is_gt())
        || timestamp(n.start_at.as_deref()).is_some_and(|t| now < t)
        || end.is_some_and(|t| now > t)
    {
        return None;
    }
    let link = n
        .link_url
        .as_deref()
        .and_then(|raw| reqwest::Url::parse(raw).ok())
        .filter(|url| {
            url.scheme() == "https"
                && url.has_host()
                && url.username().is_empty()
                && url.password().is_none()
        });
    let translation = if locale == "zh-CN" {
        n.translations.zh
    } else {
        n.translations.en
    };
    Some(json!({
        "id": n.id, "level": n.level, "dismissible": n.dismissible.unwrap_or(true),
        "title": translation.title.filter(|s| !s.is_empty()).unwrap_or(n.title),
        "body": translation.body.or(n.body), "linkLabel": translation.link_label.or(n.link_label),
        "linkUrl": link.as_ref().map(|url| url.as_str()), "expires": end.map(|t| t.timestamp_millis())
    }))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn respects_version_window_translation_fallback_and_link_policy() {
        let now = DateTime::from_timestamp(1_700_000_000, 0).unwrap();
        let mut item = json!({"id":"release", "title":"维护", "body":"shared", "level":"warning",
            "minVersion":"0.9", "maxVersion":"0.10.0", "translations":{"en":{"title":"Maintenance"}},
            "linkUrl":"javascript:alert(1)", "endAt":"2023-11-14T22:13:20Z"});
        let m = display(item.clone(), "en", "0.10", now).unwrap();
        assert_eq!(m["title"], "Maintenance");
        assert_eq!(m["body"], "shared");
        assert!(m["linkUrl"].is_null());
        assert!(display(item.clone(), "en", "0.10.1", now).is_none());
        assert!(display(
            item.clone(),
            "en",
            "0.9",
            now + chrono::TimeDelta::seconds(1)
        )
        .is_none());
        item["linkUrl"] = json!("https://docs.example.invalid/help");
        let m = display(item, "zh-CN", "0.9", now).unwrap();
        assert_eq!(m["title"], "维护");
        assert_eq!(m["linkUrl"], "https://docs.example.invalid/help");
    }
}
