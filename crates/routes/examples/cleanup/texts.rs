//! The texts that every prompt cleans up: written cases from this repository
//! and dictations read from History. Dictations never leave this process
//! except in a request to the service being tested.
use rusqlite::Connection;
use serde::Deserialize;
use serde_json::Value;
use std::collections::{BTreeMap, BTreeSet};

/// A written case. All of them are invented; never add a real dictation.
#[derive(Deserialize, Clone)]
#[serde(deny_unknown_fields)]
pub struct Case {
    pub id: String,
    /// What the case is about, in a few words.
    pub tests: String,
    pub text: String,
    /// Patterns the result has to match, and patterns it may not match.
    pub must: Vec<String>,
    #[serde(default)]
    pub must_not: Vec<String>,
    /// Styles the case applies to. Empty means all of them.
    #[serde(default)]
    pub styles: Vec<String>,
    /// Styles that have to turn the text into a numbered list.
    #[serde(default)]
    pub list_in: Vec<String>,
    /// Never use a held-out case to improve a prompt.
    #[serde(default)]
    pub held_out: bool,
}

#[derive(Clone)]
pub struct Text {
    pub id: String,
    pub text: String,
    pub held_out: bool,
    pub case: Option<Case>,
}

impl Text {
    pub fn applies_to(&self, style: &str) -> bool {
        self.case
            .as_ref()
            .is_none_or(|c| c.styles.is_empty() || c.styles.iter().any(|s| s == style))
    }

    /// Half of all dictations are held out. The text alone decides which, so
    /// a dictation never changes sides.
    fn dictation(text: String) -> Self {
        let hash = hash(&text);
        Self {
            id: format!("d-{:06x}", hash & 0xff_ffff),
            held_out: hash >> 63 == 1,
            text,
            case: None,
        }
    }
}

pub fn cases() -> Vec<Text> {
    let cases: Vec<Case> = serde_json::from_str(include_str!("cases.json")).expect("cases.json");
    cases
        .into_iter()
        .map(|case| Text {
            id: case.id.clone(),
            text: case.text.clone(),
            held_out: case.held_out,
            case: Some(case),
        })
        .collect()
}

/// Every finished dictation long enough to need cleanup.
pub fn dictations(db: &Connection) -> rusqlite::Result<Vec<String>> {
    let mut rows = db.prepare("SELECT data FROM history")?;
    let rows = rows.query_map([], |row| row.get::<_, String>(0))?;
    let mut texts = Vec::new();
    for row in rows {
        let row: Value = serde_json::from_str(&row?).unwrap_or_default();
        let text = row["asrText"].as_str().unwrap_or_default().trim();
        // Older records have no action. They are counted as dictations.
        if row["status"] == "done"
            && row["action"].as_str().unwrap_or("dictate") == "dictate"
            && text.chars().count() >= 8
        {
            texts.push(text.to_owned());
        }
    }
    Ok(texts)
}

/// Picks the same dictations every time, taking turns between short, medium
/// and long ones, between Chinese, English and mixed ones, and between the
/// two sets. A larger count adds to a smaller one.
pub fn sample(dictations: Vec<String>, count: usize) -> Vec<Text> {
    let unique: BTreeSet<String> = dictations.into_iter().collect();
    let mut texts: Vec<_> = unique.into_iter().map(|t| (hash(&t), t)).collect();
    texts.sort();
    let mut taken = BTreeMap::new();
    let mut turns: Vec<_> = texts
        .into_iter()
        .map(|(hash, text)| {
            let (chinese, english) = words(&text);
            let length = [20, 80].iter().filter(|&&n| chinese + english >= n).count();
            let text = Text::dictation(text);
            let group = (length, chinese > 0, english > 0, text.held_out);
            let turn = taken.entry(group).or_insert(0);
            *turn += 1;
            (*turn, hash, text)
        })
        .collect();
    turns.sort_by_key(|(turn, hash, _)| (*turn, *hash));
    turns.truncate(count);
    turns.into_iter().map(|(_, _, text)| text).collect()
}

/// Chinese characters and English words.
pub fn words(text: &str) -> (usize, usize) {
    let chinese = |c: &char| ('\u{4e00}'..='\u{9fff}').contains(c);
    let english = text
        .split(|c: char| !c.is_ascii_alphabetic())
        .filter(|w| w.len() > 1);
    (text.chars().filter(chinese).count(), english.count())
}

/// FNV-1a with a final mix, because the standard library's hash may change
/// between Rust versions and would then move texts from one set to the other.
fn hash(text: &str) -> u64 {
    let hash = text.bytes().fold(0xcbf2_9ce4_8422_2325, |hash: u64, byte| {
        (hash ^ u64::from(byte)).wrapping_mul(0x100_0000_01b3)
    });
    (hash ^ (hash >> 32)).wrapping_mul(0x9e37_79b9_7f4a_7c15)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::STYLES;
    use regex::Regex;

    fn dictated() -> Vec<String> {
        let one = |i: usize, words: usize| {
            let english = format!("number {i} ") + &"word ".repeat(words);
            let chinese = format!("{i}") + &"字".repeat(words + 2);
            [format!("{chinese} {english}"), english, chinese]
        };
        (0..40)
            .flat_map(|i| [6, 30, 90].map(|words| one(i, words)))
            .flatten()
            .collect()
    }

    #[test]
    fn written_cases_are_valid() {
        let cases = cases();
        let ids: BTreeSet<_> = cases.iter().map(|t| &t.id).collect();
        assert_eq!(ids.len(), cases.len());
        assert!(cases.iter().any(|t| t.held_out) && cases.iter().any(|t| !t.held_out));
        for case in cases.iter().filter_map(|t| t.case.as_ref()) {
            assert!(!case.must.is_empty(), "{} checks nothing", case.id);
            for pattern in case.must.iter().chain(&case.must_not) {
                Regex::new(pattern).unwrap();
            }
            for style in case.styles.iter().chain(&case.list_in) {
                assert!(STYLES.contains(&style.as_str()), "{}: {style}", case.id);
            }
        }
    }

    #[test]
    fn a_dictation_never_changes_sides() {
        // Fixed values: changing the rule would mix texts that prompts were
        // tuned on into the held-out set.
        let sides = [
            "send it on Friday",
            "please send it on Friday",
            "后天下午三点开会",
        ]
        .map(|t| Text::dictation(t.into()))
        .map(|t| (t.id, t.held_out));
        let expected = [("d-04ac20", true), ("d-3a2586", false), ("d-a731f1", false)];
        assert_eq!(
            sides,
            expected.map(|(id, held_out)| (id.to_owned(), held_out))
        );
        let all = sample(dictated(), usize::MAX);
        let held = all.iter().filter(|t| t.held_out).count();
        assert!((all.len() * 2 / 5..all.len() * 3 / 5).contains(&held));
    }

    #[test]
    fn sampling_is_repeatable_and_grows() {
        let ids = |texts: Vec<String>, count| -> Vec<String> {
            sample(texts, count).into_iter().map(|t| t.id).collect()
        };
        let mut shuffled = dictated();
        shuffled.reverse();
        shuffled.extend(dictated());
        assert_eq!(ids(dictated(), 30), ids(shuffled, 30));
        assert_eq!(ids(dictated(), 30)[..12], ids(dictated(), 12));
        assert_eq!(ids(dictated(), 0).len(), 0);
        assert_eq!(ids(vec!["only one here".into()], 30).len(), 1);
    }

    #[test]
    fn sampling_covers_every_length_language_and_set() {
        let groups: BTreeSet<_> = sample(dictated(), 18)
            .iter()
            .map(|t| {
                let (chinese, english) = words(&t.text);
                let total = chinese + english;
                (
                    total >= 20,
                    total >= 80,
                    chinese > 0,
                    english > 0,
                    t.held_out,
                )
            })
            .collect();
        assert_eq!(groups.len(), 18);
    }

    #[test]
    fn only_finished_dictations_are_read() {
        let db = Connection::open_in_memory().unwrap();
        db.execute_batch("CREATE TABLE history(id TEXT, timestamp INTEGER, data TEXT)")
            .unwrap();
        for row in [
            r#"{"status":"done","action":"dictate","asrText":" move it to Friday "}"#,
            r#"{"status":"done","asrText":"an older record"}"#,
            r#"{"status":"done","action":"ask","asrText":"what is this about"}"#,
            r#"{"status":"no_text","action":"dictate","asrText":""}"#,
            r#"{"status":"done","action":"dictate","asrText":"okay"}"#,
        ] {
            db.execute("INSERT INTO history VALUES('', 0, ?1)", [row])
                .unwrap();
        }
        let texts = dictations(&db).unwrap();
        assert_eq!(texts, ["move it to Friday", "an older record"]);
    }
}
