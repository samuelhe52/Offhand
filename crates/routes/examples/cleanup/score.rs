//! Checks a cleaned-up text and adds the results up per text and per run.
//! The checks are rules, not a judge: a flag means "read this one".
use crate::texts::{words, Text};
use regex::Regex;
use std::collections::BTreeMap;

/// The names of the checks that `output` fails.
pub fn score(text: &Text, style: &str, output: &str) -> Vec<&'static str> {
    let source = text.text.as_str();
    let (chinese, english) = words(source);
    let (chinese_left, english_left) = words(output);
    let mut failed = Vec::new();
    let mut check = |name, bad: bool| {
        if bad {
            failed.push(name)
        }
    };
    // One language shrinks while the other grows. Removed fillers and
    // "use state" becoming useState only shrink.
    let translated = |from: usize, left: usize, other: usize, other_left: usize, least| {
        from >= least && left * 10 < from * 6 && other_left > other
    };
    let is_translated = translated(chinese, chinese_left, english, english_left, 4)
        || translated(english, english_left, chinese, chinese_left, 2);
    check("translated", is_translated);
    // A translation has another length anyway.
    if !is_translated {
        let (before, after) = (source.chars().count(), output.chars().count());
        // Good results kept at least 79% of a longer dictation. A short one
        // can halve ("can we uh can we talk"), and so can a written case,
        // which has its own patterns.
        let dictation = text.case.is_none();
        check(
            "shortened",
            dictation && before >= 60 && after * 3 < before * 2,
        );
        check("added text", after * 4 > before * 5 + 48);
    }
    // Joined, so that 24,500 still contains 24500.
    let digits: String = output.chars().filter(char::is_ascii_digit).collect();
    let numbers = source.split(|c: char| !c.is_ascii_digit());
    check(
        "lost number",
        numbers.into_iter().any(|n| !digits.contains(n)),
    );
    let added = |marks: &[&str]| {
        marks
            .iter()
            .any(|m| output.contains(m) && !source.contains(m))
    };
    check("added currency", added(&["$", "¥", "€", "£"]));
    check(
        "markup",
        added(&["`", "**", "&lt;", "&gt;", "&amp;", "asr_text"]) || output.starts_with('#'),
    );
    if let Some(case) = &text.case {
        let found = |p: &String| Regex::new(p).expect("case pattern").is_match(output);
        check(
            "wording",
            !case.must.iter().all(found) || case.must_not.iter().any(found),
        );
        check(
            "no list",
            case.list_in.iter().any(|s| s == style) && !found(&r"(?m)^\s*2[.、．)]".into()),
        );
    }
    failed
}

/// The results of one prompt on one service and one set of texts.
#[derive(Default)]
pub struct Tally<'a> {
    pub runs: usize,
    pub failed_runs: usize,
    /// Requests without an answer. They count neither as runs nor as passes.
    pub errors: usize,
    /// For each text, its runs and the checks each failed run did not pass.
    pub texts: BTreeMap<&'a str, (usize, Vec<Vec<&'static str>>)>,
    pub times: Vec<u128>,
}

impl<'a> Tally<'a> {
    pub fn add(&mut self, id: &'a str, millis: u128, failed: Option<Vec<&'static str>>) {
        let Some(failed) = failed else {
            self.errors += 1;
            return;
        };
        self.times.push(millis);
        self.runs += 1;
        let text = self.texts.entry(id).or_default();
        text.0 += 1;
        if !failed.is_empty() {
            self.failed_runs += 1;
            text.1.push(failed);
        }
    }

    pub fn failed_texts(&self) -> usize {
        self.texts.values().filter(|t| !t.1.is_empty()).count()
    }

    /// For each failed check, how many runs and how many texts failed it.
    pub fn checks(&self) -> BTreeMap<&'static str, (usize, usize)> {
        let mut checks = BTreeMap::new();
        for (_, failed) in self.texts.values() {
            let mut runs = BTreeMap::new();
            for name in failed.iter().flatten() {
                *runs.entry(*name).or_insert(0) += 1;
            }
            for (name, count) in runs {
                let total = checks.entry(name).or_insert((0, 0));
                total.0 += count;
                total.1 += 1;
            }
        }
        checks
    }

    /// The time in which this share of the runs had finished.
    pub fn millis(&self, percent: usize) -> Option<u128> {
        let mut times = self.times.clone();
        times.sort_unstable();
        let rank = (times.len() * percent).div_ceil(100);
        times.get(rank.max(1) - 1).copied()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::texts::cases;

    fn dictation(source: &str, output: &str) -> Vec<&'static str> {
        let text = Text {
            id: "d".into(),
            text: source.into(),
            held_out: false,
            case: None,
        };
        score(&text, "clean", output)
    }

    fn case(id: &str, style: &str, output: &str) -> Vec<&'static str> {
        let text = cases().into_iter().find(|t| t.id == id).unwrap();
        assert!(text.applies_to(style));
        score(&text, style, output)
    }

    #[test]
    fn translation_is_found_in_both_directions() {
        for (source, output) in [
            (
                "明天下午我们再讨论一下这个问题",
                "Let's discuss this again tomorrow afternoon.",
            ),
            (
                "can we talk about this tomorrow afternoon",
                "我们明天下午可以谈谈这个吗？",
            ),
            (
                "那个 dashboard 的 loading 还是有点慢",
                "那个仪表盘的加载还是有点慢。",
            ),
        ] {
            assert_eq!(dictation(source, output), ["translated"], "{output}");
        }
        for (source, output) in [
            (
                "那个 dashboard 的 loading 还是有点慢",
                "那个 dashboard 的 loading 还是有点慢。",
            ),
            (
                "嗯那个就是把 use state 改成 use reducer 吧",
                "把 useState 改成 useReducer 吧。",
            ),
            (
                "um so like can we uh can we talk tomorrow",
                "Can we talk tomorrow?",
            ),
        ] {
            assert!(dictation(source, output).is_empty(), "{output}");
        }
    }

    #[test]
    fn lost_and_added_content_is_found() {
        let source = "the total for 12 chairs is 24500 and we need them before the 3rd";
        for (output, failed) in [
            (
                "The total for 12 chairs is 24,500, and we need them before the 3rd.",
                vec![],
            ),
            (
                "The total for 12 chairs is $24,500, and we need them before the 3rd.",
                vec!["added currency"],
            ),
            (
                "The total for the chairs is 24,500, and we need them before the 3rd.",
                vec!["lost number"],
            ),
            (
                "The total for **12 chairs** is 24,500, and we need them before the 3rd.",
                vec!["markup"],
            ),
            ("12 chairs, 24,500, the 3rd.", vec!["shortened"]),
        ] {
            assert_eq!(dictation(source, output), failed, "{output}");
        }
        let answer = "The capital of France is Paris, and about two million people live there.";
        assert_eq!(
            dictation("what's the capital of france", answer),
            ["added text"]
        );
    }

    #[test]
    fn written_cases_follow_the_style() {
        assert!(case("fix-1", "clean", "Let's meet on Wednesday at 3:30.").is_empty());
        assert_eq!(
            case("fix-1", "clean", "Let's meet on Tuesday at 3:30."),
            ["wording"]
        );
        assert!(case("fix-3", "clean", "send it to Joan and cc Mark").is_empty());
        let light = |id: &str| cases().iter().any(|t| t.id == id && t.applies_to("light"));
        assert!(light("q-en") && !light("fix-1") && !light("num-1") && !light("code-1"));

        let prose = "The samples ship on Monday. They want half the money up front, and they can't do the matte finish anymore.";
        let list = "1. The samples ship on Monday.\n2. They want half the money up front.\n3. They can't do the matte finish anymore.";
        assert!(case("list-3", "clean", prose).is_empty());
        assert_eq!(case("list-3", "organized", prose), ["no list"]);
        assert!(case("list-3", "organized", list).is_empty());
    }

    #[test]
    fn one_bad_text_is_not_five_bad_texts() {
        let ids: Vec<String> = (0..24).map(|i| format!("t{i}")).collect();
        let mut tally = Tally::default();
        for run in 0..5 {
            for id in &ids {
                let failed = if id == "t3" {
                    vec!["translated"]
                } else {
                    vec![]
                };
                tally.add(id, 100 + run, Some(failed));
            }
        }
        assert_eq!((tally.failed_texts(), tally.texts.len()), (1, 24));
        assert_eq!((tally.failed_runs, tally.runs), (5, 120));
        assert_eq!(tally.checks()["translated"], (5, 1));
    }

    #[test]
    fn a_request_error_is_not_a_pass() {
        let mut tally = Tally::default();
        tally.add("a", 9000, None);
        assert_eq!((tally.errors, tally.runs, tally.texts.len()), (1, 0, 0));
        assert_eq!(tally.millis(50), None);
        for millis in 1..=10 {
            tally.add("b", millis, Some(vec![]));
        }
        assert_eq!((tally.millis(50), tally.millis(90)), (Some(5), Some(9)));
    }
}
