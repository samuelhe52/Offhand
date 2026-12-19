use chrono::{NaiveDateTime, Utc};
use reqwest::Url;
use std::borrow::Cow;
use uuid::Uuid;

pub(super) const FOLDER: &str = "SayIt-Local";
const PREFIX: &str = "sayit-local-";
const STAMP: &str = "%Y%m%dT%H%M%S%3fZ";
const BAD_URL: &str = "invalidUrl";

pub(super) fn new_name() -> String {
    format!(
        "{PREFIX}{}-{}.zip",
        Utc::now().format(STAMP),
        Uuid::new_v4().simple()
    )
}

// A loose prefix check would turn unrelated user files into retention candidates.
fn local_name(name: &str) -> bool {
    let Some((stamp, id)) = name
        .strip_prefix(PREFIX)
        .and_then(|s| s.strip_suffix(".zip"))
        .and_then(|s| s.split_once('-'))
    else {
        return false;
    };
    stamp.len() == 19
        && stamp.is_ascii()
        && NaiveDateTime::parse_from_str(stamp, STAMP).is_ok()
        && id.len() == 32
        && id
            .bytes()
            .all(|b| b.is_ascii_hexdigit() && !b.is_ascii_uppercase())
        && id.as_bytes()[12] == b'4'
        && matches!(id.as_bytes()[16], b'8' | b'9' | b'a' | b'b')
}

pub(super) fn archive(name: &str, local: bool) -> bool {
    if local {
        return local_name(name);
    }
    name.strip_prefix("sayit-backup-")
        .and_then(|s| s.strip_suffix(".zip"))
        .is_some_and(|stem| {
            !stem.is_empty()
                && stem.len() < 200
                && !stem.contains("..")
                && stem
                    .bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b"-_. ".contains(&b))
        })
}

fn segment(input: &str) -> Option<Cow<'_, str>> {
    let value = if input.contains('%') {
        let mut decoded = Vec::with_capacity(input.len());
        let mut bytes = input.bytes();
        while let Some(b) = bytes.next() {
            decoded.push(if b == b'%' {
                let hi = (bytes.next()? as char).to_digit(16)?;
                let lo = (bytes.next()? as char).to_digit(16)?;
                (hi * 16 + lo) as u8
            } else {
                b
            });
        }
        Cow::Owned(String::from_utf8(decoded).ok()?)
    } else {
        Cow::Borrowed(input)
    };
    // Also reject double encoding and separators that a proxy might interpret after decoding.
    if matches!(value.as_ref(), "" | "." | "..")
        || value.contains(['/', '\\', '%', '?', '#', ';'])
        || value.chars().any(char::is_control)
    {
        return None;
    }
    Some(value)
}

// Validate *before* the URL parser removes dot segments, backslashes or tabs.
fn absolute(raw: &str) -> Result<Url, &'static str> {
    if raw.is_empty() {
        return Err("urlEmpty");
    }
    if raw
        .get(..7)
        .is_some_and(|s| s.eq_ignore_ascii_case("http://"))
    {
        return Err("urlInsecure");
    }
    if !raw
        .get(..8)
        .is_some_and(|s| s.eq_ignore_ascii_case("https://"))
    {
        return Err("urlScheme");
    }
    let (authority, path) = raw[8..].split_once('/').unwrap_or((&raw[8..], ""));
    if authority.is_empty()
        || authority.contains(['%', '@'])
        || raw.contains(['?', '#', '\\'])
        || raw.chars().any(char::is_control)
        || raw.len() > 4096
    {
        return Err(BAD_URL);
    }
    if !path.is_empty()
        && path
            .strip_suffix('/')
            .unwrap_or(path)
            .split('/')
            .any(|s| segment(s).is_none())
    {
        return Err(BAD_URL);
    }
    Url::parse(raw).map_err(|_| BAD_URL)
}

pub(super) fn directory(raw: &str) -> Result<Url, String> {
    let mut url = absolute(raw.trim())?;
    if !url.path().ends_with('/') {
        url.path_segments_mut().map_err(|_| BAD_URL)?.push("");
    }
    Ok(url)
}

pub(super) fn child(base: &Url, name: &str) -> Url {
    let mut url = base.clone();
    url.path_segments_mut()
        .expect("HTTPS")
        .pop_if_empty()
        .push(name);
    url
}

pub(super) fn destination(parent: &Url) -> Url {
    let mut url = child(parent, FOLDER);
    url.path_segments_mut().expect("HTTPS").push("");
    url
}

// Never issue a request to an href. Return only a validated direct child's name;
// every network operation builds its own URL under the configured directory.
pub(super) fn member(base: &Url, href: &str, local: bool) -> Option<String> {
    let full;
    let leaf = if !href.contains('/') {
        href
    } else {
        let path = if href.starts_with('/') {
            href
        } else {
            full = absolute(href).ok()?;
            if full.origin() != base.origin() {
                return None;
            }
            full.path()
        };
        let mut parts = path.strip_prefix('/')?.split('/');
        let parent = base
            .path()
            .strip_prefix('/')?
            .strip_suffix('/')
            .unwrap_or("");
        if !parent.is_empty() {
            for expected in parent.split('/') {
                if segment(parts.next()?)? != segment(expected)? {
                    return None;
                }
            }
        }
        let last = parts.next()?;
        if parts.next().is_some() {
            return None;
        }
        last
    };
    let name = segment(leaf)?;
    archive(&name, local).then(|| name.into_owned())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn encoded_paths_are_compared_per_segment_before_normalization() {
        let base = directory("https://dav.example/我的 文件").unwrap();
        let name = "sayit-backup-2026-08-26_10-00-00-000.zip";
        for dir in [
            "https://DAV.example:443/%e6%88%91%E7%9A%84%20文件/",
            "/我的 文件/",
            "",
        ] {
            let href = format!("{dir}{}", name.replace('-', "%2D"));
            assert_eq!(member(&base, &href, false).as_deref(), Some(name));
        }
        for dir in [
            "//dav.example/我的 文件/",
            "https://elsewhere.example/我的 文件/",
            "https://dav.example:8443/我的 文件/",
            "http://dav.example/我的 文件/",
            "https://dav.example/x/%2e%2e/我的 文件/",
            "/我的 文件夹/",
            "/我的 文件/nested/",
            "/我的 文件%2F",
            "/我的 文件/%5c",
            "/我的 文件/%252F",
            "/我的 文件/%00",
        ] {
            assert!(
                member(&base, &format!("{dir}{name}"), false).is_none(),
                "{dir}"
            );
        }
        for raw in [
            "http://a",
            "https://user:pass@a",
            "https://a/b?query",
            "https://a/#f",
            "https://a/a/../b",
            "https://a/b/%2E",
            "https://a/%252e%252e",
            "https://a/a//b",
            "https://a/\\b",
            "https://a/%FF",
            "https://a/%2",
        ] {
            assert!(directory(raw).is_err(), "{raw}");
        }
    }
}
