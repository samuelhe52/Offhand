mod numbers;

use crate::preferences::Preferences;
use regex::Regex;
use serde_json::{json, Value};
use std::collections::HashMap;
use std::sync::LazyLock;

const DEFAULTS: [(&str, &str); 4] = [
    ("安卓说话", "按住说话"),
    ("我的邮箱", "test@example.com"),
    ("pump", "Prompt"),
    ("Cloud Code", "Claude Code"),
];

pub(crate) fn default_replacements() -> Value {
    Value::Array(DEFAULTS.iter().enumerate().map(|(i, (from, to))| {
        json!({"id":format!("builtin_{}", i+1), "from":from, "to":to, "enabled":true})
    }).collect())
}

// Keep the address, not the surrounding prose (including sentence punctuation).
static ADDRESS: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(concat!(
        r"(?i-u:(?:https?|ftp)://|www\.)[^\s，。；！？”’》、【】<>]+|",
        r"(?i-u:(?:[a-z0-9._%+\-]+@)?(?:[a-z0-9\-]+\.)+[a-z]{2,})(?:/[^\s，。；！？”’》、【】<>]*)?"
    ))
    .expect("address pattern")
});

fn spans(text: &str, mut visit: impl FnMut(&str, bool)) {
    let mut at = 0;
    if text.contains(['.', ':', '@']) {
        for address in ADDRESS.find_iter(text) {
            let start = address.start();
            if start > at {
                visit(&text[at..start], false);
            }
            let literal = address
                .as_str()
                .trim_end_matches(['.', ',', '!', '?', ';', ':', '\'', '"', ')', ']']);
            visit(literal, true);
            at = start + literal.len();
        }
    }
    if at < text.len() {
        visit(&text[at..], false);
    }
}

fn word_byte(b: u8) -> bool {
    b.is_ascii_alphanumeric() || b == b'_'
}

#[derive(Default)]
struct Words<'a> {
    edges: HashMap<(usize, u8), usize>,
    spelling: HashMap<usize, &'a str>,
}

impl<'a> Words<'a> {
    fn longest(&self, text: &str) -> Option<(usize, &'a str)> {
        let mut node = 0;
        let mut found = None;
        let mut split = false;
        for (offset, ch) in text.char_indices() {
            if ch.is_whitespace() {
                split = true;
                continue;
            }
            if !ch.is_ascii_alphanumeric() {
                break;
            }
            let Some(&child) = self.edges.get(&(node, (ch as u8).to_ascii_lowercase())) else {
                break;
            };
            node = child;
            if let Some(&word) = self.spelling.get(&node) {
                let end = offset + 1;
                if !text.as_bytes().get(end).is_some_and(|&b| word_byte(b))
                    && (!split || word.as_bytes()[0] == text.as_bytes()[0])
                {
                    found = Some((end, word));
                }
            }
        }
        found
    }
}

/// Applied to recognition, before optional cleanup. A split word needs the same
/// initial case, so the ordinary phrase “say it” isn't turned into a product name.
pub fn restore_hotwords(text: &str, words: &[String]) -> String {
    if words.is_empty() || !text.bytes().any(|b| b.is_ascii_alphabetic()) {
        return text.to_owned();
    }
    let mut root = Words::default();
    for word in words.iter().map(|w| w.trim()) {
        if word.len() < 2
            || word.len() > text.len()
            || !word.bytes().all(|b| b.is_ascii_alphanumeric())
            || !word.bytes().any(|b| b.is_ascii_alphabetic())
        {
            continue;
        }
        let mut node = 0;
        for b in word.bytes() {
            let next = root.edges.len() + 1;
            node = *root
                .edges
                .entry((node, b.to_ascii_lowercase()))
                .or_insert(next);
        }
        root.spelling.insert(node, word);
    }
    let mut out = String::with_capacity(text.len());
    spans(text, |s, protected| {
        let mut copied = 0;
        if !protected {
            for (i, ch) in s.char_indices() {
                if i < copied
                    || !ch.is_ascii_alphanumeric()
                    || (i > 0 && word_byte(s.as_bytes()[i - 1]))
                {
                    continue;
                }
                if let Some((len, word)) = root.longest(&s[i..]) {
                    out.push_str(&s[copied..i]);
                    out.push_str(word);
                    copied = i + len;
                }
            }
        }
        out.push_str(&s[copied..]);
    });
    out
}

const TOPICS: &[&str] = &[
    "第一个",
    "第二个",
    "第三个",
    "第四个",
    "第五个",
    "第一点",
    "第二点",
    "第三点",
    "第一，",
    "第二，",
    "第三，",
    "首先",
    "其次",
    "另外呢",
    "另外，",
    "另外就是",
    "另外我",
    "还有就是",
    "还有一个",
    "还有呢",
    "再就是",
    "再一个",
    "此外",
    "接下来",
    "最后呢",
    "最后，",
    "最后就是",
    "总之",
    "总的来说",
];
const FILLERS: &[&str] = &[
    "嗯，所以",
    "嗯，我觉得",
    "嗯，我发现",
    "嗯，现在",
    "嗯，目前",
    "嗯，如果",
    "嗯，这样",
    "嗯，还有",
    "嗯，另外",
    "呃，所以",
    "呃，我觉得",
    "呃，然后",
];

fn paragraphs(text: String) -> String {
    if text.encode_utf16().take(40).count() < 40 {
        return text;
    }
    let mut result = String::new();
    let (mut start, mut length) = (0, 0);
    for (i, ch) in text.char_indices() {
        if ch == '\n' {
            length = 0;
            continue;
        }
        length += ch.len_utf16();
        if length < 20 || !matches!(ch, '！' | '？' | '。') {
            continue;
        }
        let end = i + ch.len_utf8();
        let rest = &text[end..];
        if !rest.is_empty()
            && !rest.starts_with(['\n', '\r'])
            && (length >= 250
                || TOPICS.iter().any(|word| rest.starts_with(word))
                || (length >= 60 && FILLERS.iter().any(|word| rest.starts_with(word))))
        {
            result.push_str(&text[start..end]);
            result.push_str("\n\n");
            start = end;
            length = 0;
        }
    }
    if start == 0 {
        return text;
    }
    result.push_str(&text[start..]);
    result
}

fn normalize(text: &str, segment: bool, numbers: bool) -> String {
    if text.is_ascii() {
        return text.to_owned();
    }
    let mut out = String::with_capacity(text.len());
    spans(text, |s, protected| {
        if protected {
            out.push_str(s);
            return;
        }
        let mut han = false;
        for ch in s.chars() {
            out.push(match ch {
                ',' if han => '，',
                '?' if han => '？',
                '!' if han => '！',
                ';' if han => '；',
                ':' if han => '：',
                _ => ch,
            });
            han = matches!(ch, '\u{3400}'..='\u{4dbf}' | '\u{4e00}'..='\u{9fff}' | '\u{f900}'..='\u{faff}');
        }
    });
    if segment {
        out = paragraphs(out);
    }
    if numbers && out.contains(['点', '十', '百', '千', '万', '亿', '分']) {
        let mut result = String::with_capacity(out.len());
        spans(&out, |s, protected| {
            if protected {
                result.push_str(s)
            } else {
                numbers::convert(s, &mut result)
            }
        });
        result
    } else {
        out
    }
}

// Refuse a whole expansion, never truncate a transcript or split a UTF-8 character.
const MAX_REPLACED_BYTES: usize = 1 << 20;

fn literal(text: &mut String, from: &str, to: &str) {
    if from.is_empty() || from == to {
        return;
    }
    let count = text.matches(from).count();
    if count == 0 {
        return;
    }
    let kept = text.len() - count * from.len();
    if to.len() > from.len() && to.len() > MAX_REPLACED_BYTES.saturating_sub(kept) / count {
        return;
    }
    *text = text.replace(from, to);
}

fn builtin(text: &mut String, from: &str, to: &str) {
    if !text.contains(from) {
        return;
    }
    if !text.contains(['.', ':', '@']) {
        literal(text, from, to);
        return;
    }
    // Implicit spelling corrections should not rewrite a URL path or mailbox.
    // A user-authored rule can still explicitly replace an address.
    let mut corrected = String::with_capacity(text.len());
    spans(text, |s, protected| {
        if protected {
            corrected.push_str(s);
        } else {
            let mut offset = 0;
            for (at, _) in s.match_indices(from) {
                corrected.push_str(&s[offset..at]);
                corrected.push_str(to);
                offset = at + from.len();
            }
            corrected.push_str(&s[offset..]);
        }
    });
    if corrected.len() <= MAX_REPLACED_BYTES || corrected.len() <= text.len() {
        *text = corrected;
    }
}

fn replace(text: &mut String, configured: Option<&Value>) {
    if let Some(rules) = configured.and_then(Value::as_array) {
        for rule in rules {
            if rule.get("enabled").and_then(Value::as_bool) == Some(false) {
                continue;
            }
            if let Some(from) = rule.get("from").and_then(Value::as_str) {
                literal(
                    text,
                    from,
                    rule.get("to").and_then(Value::as_str).unwrap_or_default(),
                );
            }
        }
    } else {
        for (from, to) in DEFAULTS {
            builtin(text, from, to);
        }
    }
}

fn strip(text: &str) -> String {
    let mut result = String::with_capacity(text.len());
    for line in text.split_inclusive('\n') {
        result.push_str(line.trim_end_matches(|c: char| {
            c.is_whitespace() || "。．.，,、；;：:！!？?…⋯～~—－".contains(c)
        }));
        if line.ends_with('\n') {
            result.push('\n');
        }
    }
    result
}

fn spaces(text: &str) -> String {
    const PUNCT: &str =
        "，。、；：！？…⋯‘’“”（）《》〈〉「」『』【】—－~～·!?,;:\"'`()[]{}<>_=+|\\@#^&*-";
    let mut out = String::with_capacity(text.len());
    let mut space = false;
    spans(text, |s, protected| {
        if protected {
            if space {
                out.push(' ');
            }
            out.push_str(s);
            space = false;
            return;
        }
        let bytes = s.as_bytes();
        for (i, ch) in s.char_indices() {
            if ch == '\n' {
                if !out.is_empty() {
                    out.push(ch);
                }
                space = false;
            } else if ch.is_whitespace()
                || PUNCT.contains(ch)
                || (ch == '.'
                    && !(i > 0 && bytes[i - 1].is_ascii_digit())
                    && !bytes.get(i + 1).is_some_and(u8::is_ascii_digit))
            {
                space = !out.is_empty() && !out.ends_with('\n');
            } else {
                if space {
                    out.push(' ');
                }
                out.push(ch);
                space = false;
            }
        }
    });
    out.truncate(out.trim_end().len());
    out
}

pub fn finish(text: &str, prefs: &Preferences, fast: bool) -> String {
    let options = prefs.extra.get("textPostProcess");
    let enabled = |key: &str, default| {
        fast && options
            .and_then(|o| o.get(key))
            .and_then(Value::as_bool)
            .unwrap_or(default)
    };
    let mut output = if fast {
        normalize(
            text,
            enabled("autoSegment", true),
            enabled("normalizeNumbers", true),
        )
    } else {
        text.to_owned()
    };
    replace(&mut output, prefs.extra.get("textReplacements"));
    if enabled("stripTrailingPunctuation", false) {
        output = strip(&output);
    }
    if enabled("punctuationToSpace", false) {
        return spaces(&output);
    }
    output
}

#[cfg(test)]
mod tests;
