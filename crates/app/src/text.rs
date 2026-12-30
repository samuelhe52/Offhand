mod english;
mod numbers;

use crate::preferences::Preferences;
use regex::Regex;
use serde_json::Value;
use std::collections::HashMap;
use std::sync::LazyLock;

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

fn word_char(ch: char) -> bool {
    if ch.is_ascii() {
        return ch.is_ascii_alphanumeric() || ch == '_';
    }
    // Latin words can touch prose in another script. Keep decomposed accents
    // with their base letter rather than treating them as word boundaries.
    static WORD: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r"[\p{Latin}\p{M}\p{Nd}\p{Pc}]").expect("Latin word character")
    });
    WORD.is_match(ch.encode_utf8(&mut [0; 4]))
}

fn is_han(ch: char) -> bool {
    matches!(ch, '\u{3400}'..='\u{4dbf}' | '\u{4e00}'..='\u{9fff}' | '\u{f900}'..='\u{faff}')
}

fn horizontal(ch: char) -> bool {
    ch.is_whitespace()
        && !matches!(
            ch,
            '\n' | '\r' | '\x0b' | '\x0c' | '\u{85}' | '\u{2028}' | '\u{2029}'
        )
}

fn continues_word(mut chars: impl Iterator<Item = char>) -> bool {
    match chars.next() {
        // Contractions are not isolated initials. A possessive can follow an acronym.
        Some('\'' | '’') => chars
            .next()
            .is_some_and(|ch| ch.is_ascii_alphabetic() && !ch.eq_ignore_ascii_case(&'s')),
        Some(ch) => word_char(ch),
        None => false,
    }
}

fn initial(mut chars: impl Iterator<Item = char>) -> bool {
    chars.next().is_some_and(|ch| ch.is_ascii_uppercase()) && !continues_word(chars)
}

fn list_neighbor(mut chars: impl Iterator<Item = char>) -> bool {
    matches!(
        chars.next(),
        Some('、' | '，' | ',' | '；' | ';' | '.' | '·' | '-')
    ) && initial(chars.skip_while(|&ch| horizontal(ch)))
}

// Take the whole run, even when only a prefix (or suffix) is a known term.
// Otherwise an ambiguous "A P I X" can turn into "API X". (docs-ai 038)
fn capitals(s: &str) -> &str {
    let mut rest = s;
    let mut end = 0;
    while initial(rest.chars()) {
        let tail = &rest[1..];
        end = s.len() - tail.len();
        rest = tail.trim_start_matches(horizontal);
        if rest.len() == tail.len() {
            break;
        }
    }
    &s[..end]
}

fn previous_word(before: &str) -> &str {
    before.split_whitespace().next_back().unwrap_or_default()
}

fn enumeration(before: &str, run: &str, after: &str) -> bool {
    // A label followed by the subject of the next clause: “option A I will …”.
    (run[1..].trim_start_matches(horizontal) == "I"
        && ["option", "plan"]
            .iter()
            .any(|cue| previous_word(before).eq_ignore_ascii_case(cue)))
        || ["分为", "分成", "分别是", "选项"]
            .iter()
            .any(|cue| before.ends_with(cue))
        || (after.starts_with(['中', '里'])
            && (before.ends_with(['选', '从']) || before.ends_with("选择")))
        || (before.ends_with('在') && after.starts_with("之间"))
        || after
            .strip_prefix(['两', '二', '三', '四', '五', '六', '2', '3', '4', '5', '6'])
            .is_some_and(|tail| {
                tail.trim_start_matches(horizontal)
                    .starts_with(['组', '类', '项', '种', '个', '档', '级'])
            })
}

const TECHNICAL: &[&str] = &[
    "AI", "API", "ASR", "CLI", "CPU", "CSS", "DNS", "GPU", "GPT", "GUI", "HTML", "HTTP", "HTTPS",
    "IDE", "IP", "JSON", "LLM", "MCP", "ML", "NLP", "OCR", "OS", "PDF", "RAM", "RPC", "SDK", "SQL",
    "SSH", "SSL", "TCP", "TLS", "TTS", "UI", "URI", "URL", "USB", "UX", "VPN", "XML",
];

fn article_context(before: &str) -> bool {
    let word = previous_word(before);
    ["need", "want", "use", "have", "get", "buy", "with", "for"]
        .iter()
        .any(|cue| word.eq_ignore_ascii_case(cue))
}

fn technical(run: &str) -> Option<(usize, &'static str)> {
    let letters = run.bytes().filter(u8::is_ascii_uppercase);
    TECHNICAL
        .iter()
        .copied()
        .find(|word| letters.clone().eq(word.bytes()))
        .map(|word| (run.len(), word))
}

#[derive(Default)]
struct Words<'a> {
    edges: HashMap<(usize, u8), usize>,
    spelling: HashMap<usize, &'a str>,
}

impl<'a> Words<'a> {
    fn longest(&self, text: &str, run: usize, lower: bool) -> Option<(usize, &'a str)> {
        let first = text.as_bytes()[0];
        let first = if lower {
            first.to_ascii_lowercase()
        } else {
            first
        };
        let mut node = 0;
        let mut found = None;
        let mut split = false;
        for (offset, ch) in text.char_indices() {
            if ch.is_whitespace() {
                // If another initial follows the complete horizontal run,
                // getting to it would cross a line break.
                if offset == run && initial(text[offset..].trim_start().chars()) {
                    break;
                }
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
                if end >= run
                    && !continues_word(text[end..].chars())
                    && (!split || end == run || word.as_bytes()[0] == first)
                {
                    found = Some((end, word));
                }
            }
        }
        found
    }

    fn recognized(
        &self,
        text: &str,
        run: &str,
        before: &str,
        lower: bool,
    ) -> Option<(std::ops::Range<usize>, &'a str)> {
        if let Some((end, word)) = self.longest(text, run.len(), lower) {
            return Some((0..end, word));
        }
        if run.len() < 2 {
            return None;
        }
        let whole = technical(run);
        // An article may precede a known term, even before Chinese prose.
        // Keep a known whole run unless a spelling extends beyond it (A I PHONE).
        if run.starts_with('A') && article_context(before) {
            let rest = run[1..].trim_start_matches(horizontal);
            let start = run.len() - rest.len();
            if let Some((len, word)) = self
                .longest(&text[start..], rest.len(), lower)
                .or_else(|| technical(rest))
            {
                if whole.is_none() || len > rest.len() {
                    return Some((start..start + len, word));
                }
            }
        }
        whole.map(|(end, word)| (0..end, word))
    }
}

/// Except for spelled-out capitals, a split word needs the same initial case
/// so the ordinary phrase “say it” isn't turned into a product name.
pub fn restore_hotwords(text: &str, words: &[String], lower: bool) -> String {
    if !text
        .bytes()
        .any(|b| b.is_ascii_uppercase() || (!words.is_empty() && b.is_ascii_lowercase()))
    {
        return if lower {
            text.to_lowercase()
        } else {
            text.to_owned()
        };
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
    // Only lowercase unmatched prose. Addresses and restored spellings are literal.
    let plain = |s: &str, out: &mut String| {
        if !lower {
            out.push_str(s);
        } else if s.is_ascii() {
            out.extend(s.bytes().map(|b| b.to_ascii_lowercase() as char));
        } else {
            out.push_str(&s.to_lowercase());
        }
    };
    let mut out = String::with_capacity(text.len());
    let mut at = 0;
    spans(text, |s, protected| {
        at += s.len();
        if protected {
            out.push_str(s);
            return;
        }
        // An address like X@example.org can supply the last initial of
        // this run. Do not restore a shorter term just before the address.
        let address_initial = initial(text[at..].chars());
        let mut copied = 0;
        for (i, ch) in s.char_indices() {
            let prefix = &s[..i];
            if i < copied
                || !ch.is_ascii_alphanumeric()
                || prefix
                    .strip_suffix(['\'', '’'])
                    .unwrap_or(prefix)
                    .ends_with(word_char)
            {
                continue;
            }
            let tail = &s[i..];
            let run = capitals(tail);
            if run.is_empty() && root.spelling.is_empty() {
                continue;
            }
            let before = prefix.trim_end_matches(horizontal);
            let after = tail[run.len()..].trim_start_matches(horizontal);
            let literal = if run.len() > 1
                && (enumeration(before, run, after) || (after.is_empty() && address_initial))
            {
                Some((0..run.len(), run))
            } else {
                root.recognized(tail, run, before, lower)
            };
            if let Some((range, word)) = literal {
                plain(&s[copied..i + range.start], &mut out);
                out.push_str(word);
                copied = i + range.end;
                continue;
            }
            if run.is_empty() {
                continue;
            }
            let chinese = before.ends_with(is_han) || after.starts_with(is_han);
            if run.len() == 1
                && !(chinese || list_neighbor(before.chars().rev()) || list_neighbor(after.chars()))
            {
                continue;
            }
            plain(&s[copied..i], &mut out);
            if run.len() == 1 {
                out.push_str(run);
            } else if chinese {
                let start = out.len();
                out.extend(run.chars().filter(char::is_ascii_uppercase).take(7));
                if !(3..=6).contains(&(out.len() - start)) {
                    out.truncate(start);
                    out.push_str(run);
                }
            } else {
                plain(run, &mut out);
            }
            copied = i + run.len();
        }
        plain(&s[copied..], &mut out);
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

/// Applies `convert` to everything except addresses.
fn prose(text: &str, mut convert: impl FnMut(&str, &mut String)) -> String {
    let mut out = String::with_capacity(text.len());
    spans(text, |s, protected| {
        if protected {
            out.push_str(s)
        } else {
            convert(s, &mut out)
        }
    });
    out
}

fn normalize(text: &str, segment: bool, numbers: bool) -> String {
    let mut out = if text.is_ascii() {
        text.to_owned()
    } else {
        chinese(text, segment, numbers)
    };
    if numbers {
        out = prose(&out, |s, out| out.push_str(&english::convert(s)));
    }
    out
}

fn chinese(text: &str, segment: bool, numbers: bool) -> String {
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
            han = is_han(ch);
        }
    });
    if segment {
        out = paragraphs(out);
    }
    if numbers && out.contains(['点', '十', '百', '千', '万', '亿', '分']) {
        prose(&out, numbers::convert)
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
    let options = prefs.parts("textPostProcess");
    let enabled = |key: &str| fast && options[key] == true;
    let mut output = if fast {
        normalize(text, enabled("autoSegment"), enabled("normalizeNumbers"))
    } else {
        text.to_owned()
    };
    // Not `value`: our own replacements are matched with more care until the
    // person saves the list.
    replace(&mut output, prefs.extra.get("textReplacements"));
    if enabled("stripTrailingPunctuation") {
        output = strip(&output);
    }
    if enabled("punctuationToSpace") {
        return spaces(&output);
    }
    output
}

#[cfg(test)]
mod tests;
