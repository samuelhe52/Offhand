//! English number words as digits. Where the words could mean several numbers,
//! as in "two fifty", they stay as they are.
use std::ops::Range;

const SMALL: &[&str] = &[
    "zero",
    "one",
    "two",
    "three",
    "four",
    "five",
    "six",
    "seven",
    "eight",
    "nine",
    "ten",
    "eleven",
    "twelve",
    "thirteen",
    "fourteen",
    "fifteen",
    "sixteen",
    "seventeen",
    "eighteen",
    "nineteen",
];
const TENS: &[&str] = &[
    "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety",
];
/// Without "second", which is also a unit of time.
const ORDINALS: &[&str] = &[
    "first", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth",
];
const MONTHS: &[&str] = &[
    "january",
    "february",
    "march",
    "april",
    "may",
    "june",
    "july",
    "august",
    "september",
    "october",
    "november",
    "december",
];
/// What a small number is written in digits for. Everyday counts and things
/// with a second meaning, such as feet, are left out.
const UNITS: &[&str] = &[
    "millisecond",
    "minute",
    "hour",
    "byte",
    "kilobyte",
    "megabyte",
    "gigabyte",
    "terabyte",
    "pixel",
    "millimeter",
    "centimeter",
    "meter",
    "kilometer",
    "mile",
    "gram",
    "kilogram",
    "degree",
    "dollar",
    "euro",
];
const SHORT_UNITS: &[&str] = &[
    "seconds", "ms", "kb", "mb", "gb", "tb", "px", "mm", "cm", "km", "kg", "yuan",
];
/// Words that a small number after them belongs to.
const LABELS: &[&str] = &[
    "question",
    "step",
    "phase",
    "option",
    "version",
    "experiment",
    "chapter",
    "section",
    "page",
    "item",
    "number",
    "figure",
    "level",
    "stage",
];
/// Only before several numbers. "At this point two people" is no label.
const PLURAL_LABELS: &[&str] = &["point", "part", "task", "issue", "line", "row"];
/// Words that no other language writes the same way. In Polish and Czech,
/// "ten" is a very common word.
const ENGLISH: &[&str] = &[
    "the", "and", "this", "that", "you", "for", "with", "are", "it", "my", "can", "we", "have",
];

fn is(word: &str, list: &[&str]) -> bool {
    list.iter().any(|w| w.eq_ignore_ascii_case(word))
}

fn position(word: &str, list: &[&str]) -> Option<u64> {
    let at = list.iter().position(|w| w.eq_ignore_ascii_case(word))?;
    Some(at as u64)
}

fn small(word: &str) -> Option<u64> {
    position(word, SMALL)
}

fn tens(word: &str) -> Option<u64> {
    position(word, TENS).map(|n| (n + 2) * 10)
}

fn scale(word: &str) -> Option<u64> {
    match position(word, &["hundred", "thousand", "million", "billion"])? {
        0 => Some(100),
        1 => Some(1000),
        2 => Some(1_000_000),
        _ => Some(1_000_000_000),
    }
}

fn is_number(word: &str) -> bool {
    small(word).or(tens(word)).or(scale(word)).is_some()
}

/// The words of a text. One with a digit, an underscore or a slash beside it
/// is part of a name, and never a number.
struct Words<'a> {
    text: &'a str,
    at: Vec<Range<usize>>,
}

impl<'a> Words<'a> {
    fn new(text: &'a str) -> Self {
        let part = |b: u8| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'/' | b'\\' | b'\'');
        let bytes = text.as_bytes();
        let mut at = Vec::new();
        let mut i = 0;
        while i < bytes.len() {
            let start = i;
            while i < bytes.len() && part(bytes[i]) {
                i += 1;
            }
            if i > start {
                at.push(start..i);
            } else {
                i += 1;
            }
        }
        Self { text, at }
    }

    fn get(&self, i: usize) -> &'a str {
        self.at.get(i).map_or("", |at| &self.text[at.clone()])
    }

    /// What stands between word `i` and the one before it.
    fn gap(&self, i: usize) -> &'a str {
        match (
            i.checked_sub(1).and_then(|p| self.at.get(p)),
            self.at.get(i),
        ) {
            (Some(before), Some(word)) => &self.text[before.end..word.start],
            _ => "",
        }
    }

    /// Word `i`, if only a space or a hyphen parts it from the one before.
    fn next(&self, i: usize) -> &'a str {
        if matches!(self.gap(i), " " | "-") {
            self.get(i)
        } else {
            ""
        }
    }

    /// The text after word `i - 1`.
    fn rest(&self, i: usize) -> &'a str {
        &self.text[self.at[i - 1].end..]
    }

    /// A number below 100.
    fn pair(&self, i: usize, word: &str) -> Option<(u64, usize)> {
        if let Some(n) = small(word) {
            return Some((n, i + 1));
        }
        let n = tens(word)?;
        Some(match small(self.next(i + 1)) {
            Some(one @ 1..=9) => (n + one, i + 2),
            _ => (n, i + 1),
        })
    }

    /// The whole number at word `i`, and the word after it.
    fn whole(&self, i: usize) -> Option<(u64, usize)> {
        let (mut total, mut above) = (0, u64::MAX);
        let mut at = i;
        loop {
            let first = at == i;
            // "A hundred and fifty" is one number, but "a ten" is none.
            let article =
                first && self.get(i).eq_ignore_ascii_case("a") && scale(self.next(i + 1)).is_some();
            let word = if first { self.get(at) } else { self.next(at) };
            let read = if article {
                Some((1, at + 1))
            } else {
                self.pair(at, word)
            };
            let Some((mut group, mut end)) = read else {
                break;
            };
            if group > 0 && scale(self.next(end)) == Some(100) {
                group *= 100;
                end += 1;
                let and = usize::from(self.next(end).eq_ignore_ascii_case("and"));
                if let Some((n @ 1.., after)) = self.pair(end + and, self.next(end + and)) {
                    group += n;
                    end = after;
                }
            }
            match scale(self.next(end)) {
                Some(unit) if unit > 100 && unit < above && group > 0 => {
                    total += group * unit;
                    above = unit;
                    at = end + 1;
                    let and = self.next(at).eq_ignore_ascii_case("and");
                    if and && self.pair(at + 1, self.next(at + 1)).is_some() {
                        at += 1;
                    }
                }
                _ if first || group < above => {
                    return Some((total + group, end));
                }
                _ => break,
            }
        }
        (at > i).then_some((total, at))
    }

    /// The digits after "point", with a point of their own in a version.
    fn decimals(&self, mut i: usize) -> Option<(String, usize)> {
        let mut out = String::new();
        let start = i;
        while self.next(i).eq_ignore_ascii_case("point") {
            let digits = i + 1;
            let mut end = digits;
            let mut part = String::new();
            loop {
                let word = self.next(end);
                match small(word) {
                    Some(n @ 0..=9) => part.push((b'0' + n as u8) as char),
                    _ if is(word, &["oh", "o"]) => part.push('0'),
                    _ => break,
                }
                end += 1;
            }
            if part.is_empty() {
                let Some((n, after)) = self.pair(digits, self.next(digits)) else {
                    break;
                };
                part = n.to_string();
                end = after;
            }
            out.push('.');
            out.push_str(&part);
            i = end;
        }
        (i > start).then_some((out, i))
    }

    fn half_day(&self, i: usize) -> bool {
        let rest = self.rest(i).trim_start_matches([' ', '-']);
        let word = rest
            .split(|c: char| !c.is_ascii_alphabetic() && c != '.')
            .next()
            .unwrap_or_default()
            .trim_end_matches('.');
        is(word, &["am", "pm", "a.m", "p.m"])
    }

    fn unit(&self, i: usize) -> bool {
        let word = self.next(i);
        is(word, UNITS) || is(word, SHORT_UNITS) || is(word.trim_end_matches(['s', 'S']), UNITS)
    }

    /// Reads the number at word `i`, and always moves past all its words.
    fn read(&self, i: usize) -> Option<Number> {
        let number = |text: Option<String>, end, small| {
            Some(Number {
                words: i..end,
                text,
                small,
            })
        };
        // "Several hundred" and "two fifty".
        let unclear = |mut end: usize| {
            while is_number(self.next(end))
                || self.next(end).eq_ignore_ascii_case("and") && is_number(self.next(end + 1))
            {
                end += 1;
            }
            number(None, end, false)
        };
        if scale(self.get(i)).is_some() {
            return unclear(i + 1);
        }
        let article = self.get(i).eq_ignore_ascii_case("a");
        let (value, end) = self.whole(i)?;

        if (1..=12).contains(&value) && end == i + 1 {
            let oh = usize::from(self.next(end).eq_ignore_ascii_case("oh"));
            if let Some((minute, after)) = self.pair(end + oh, self.next(end + oh)) {
                if minute < 60 && (oh == 1) == (minute < 10) && self.half_day(after) {
                    return number(Some(format!("{value}:{minute:02}")), after, false);
                }
            }
        }
        // Not "thirty", which can also be a guess: "twenty, thirty people".
        if let (19 | 20, Some((n @ 10..=99, after))) = (value, self.pair(end, self.next(end))) {
            if end == i + 1
                && (value == 19 || n == 20 || n % 10 != 0)
                && !is_number(self.next(after))
            {
                return number(Some(format!("{value}{n}")), after, false);
            }
        }
        if is_number(self.next(end)) {
            return unclear(end);
        }

        let before = i.checked_sub(1).map_or("", |b| self.get(b));
        let at_one_point = value == 1 && is(before, &["at"]);
        let decimals = if article || at_one_point {
            None
        } else {
            self.decimals(end)
        };
        let (mut text, mut after) = match &decimals {
            Some((digits, after)) => (format!("{value}{digits}"), *after),
            None => (written(value), end),
        };
        if decimals.is_some() && small(self.next(after)).or(tens(self.next(after))).is_some() {
            return unclear(after);
        }
        let percent = if self.next(after).eq_ignore_ascii_case("percent") {
            1
        } else if is(self.next(after), &["per"]) && is(self.next(after + 1), &["cent"]) {
            2
        } else {
            0
        };
        if percent > 0 {
            text.push('%');
            after += percent;
            return number(Some(text), after, false);
        }
        if decimals.is_some() {
            return number(Some(text), after, false);
        }

        // "Twenty first" and "one hundred and first".
        let and = usize::from(value >= 100 && is(self.next(end), &["and"]));
        let ordinal = self.next(end + and);
        let second = is(ordinal, &["second"])
            && value >= 20
            && (and == 1 || is(before, MONTHS) || is(self.next(end + and + 1), &["of"]));
        if value >= 20 && (is(ordinal, ORDINALS) || second) {
            return number(None, end + and + 1, false);
        }
        // "A hundred" is a manner of speaking.
        if article && end == i + 2 {
            return number(None, end, false);
        }
        let foreign = value == 10
            && !self.unit(end)
            && !self.half_day(end)
            && !(0..self.at.len()).any(|w| is(self.get(w), ENGLISH));
        if foreign {
            return number(None, end, false);
        }
        let measured = value != 1 && self.unit(end);
        let exact = measured || value > 0 && self.half_day(end) || self.labelled(i, value);
        number(Some(text), after, value < 10 && !exact)
    }

    fn labelled(&self, i: usize, value: u64) -> bool {
        if i == 0 || self.gap(i) != " " || !is(self.get(i - 1), LABELS) {
            return false;
        }
        let next = self.next(i + 1);
        // "The question one has to ask" and "option one of them".
        value != 1 || next.is_empty() || is(next, &["and", "or", "to", "through", "is", "in"])
    }
}

/// Without separators up to 9999, because that may be a year or a port.
fn written(value: u64) -> String {
    for (unit, name) in [(1_000_000_000, "billion"), (1_000_000, "million")] {
        if value >= unit && value.is_multiple_of(unit) {
            return format!("{} {name}", value / unit);
        }
    }
    let digits = value.to_string();
    if value < 10_000 {
        return digits;
    }
    let mut out = String::new();
    for (i, digit) in digits.chars().enumerate() {
        if i > 0 && (digits.len() - i).is_multiple_of(3) {
            out.push(',');
        }
        out.push(digit);
    }
    out
}

struct Number {
    words: Range<usize>,
    /// Nothing if the words have to stay.
    text: Option<String>,
    /// Stays in words, unless another number beside it does not.
    small: bool,
}

pub(super) fn convert(text: &str) -> String {
    let words = Words::new(text);
    let mut numbers: Vec<Number> = Vec::new();
    let mut i = 0;
    while i < words.at.len() {
        match words.read(i) {
            Some(number) => {
                i = number.words.end;
                numbers.push(number);
            }
            None => i += 1,
        }
    }

    // "Points three and four", and "five to ten".
    let mut list = false;
    for k in 0..numbers.len().saturating_sub(1) {
        let (a, b) = (numbers[k].words.clone(), numbers[k + 1].words.clone());
        let between = &text[words.at[a.end - 1].end..words.at[b.start].start];
        let label = a.start.checked_sub(1).map_or("", |b| words.get(b));
        let labels = label.strip_suffix(['s', 'S']).unwrap_or_default();
        list = matches!(
            between,
            " and " | " or " | " to " | " through " | ", " | ", and " | ", or "
        ) && (list || is(labels, LABELS) || is(labels, PLURAL_LABELS));
        let range = matches!(between, " to " | " or " | "-to-")
            || between == " and " && label.eq_ignore_ascii_case("between");
        // Recognition often drops the plural: "point three and four".
        let after_label =
            between == " and " && (words.labelled(a.start, 0) || is(label, PLURAL_LABELS));
        let exact = |n: &Number| n.text.is_some() && !n.small;
        if list || after_label || range && (exact(&numbers[k]) || exact(&numbers[k + 1])) {
            numbers[k].small = false;
            numbers[k + 1].small = false;
        }
    }

    let mut out = String::with_capacity(text.len());
    let mut copied = 0;
    for number in numbers {
        if let (Some(digits), false) = (number.text, number.small) {
            out.push_str(&text[copied..words.at[number.words.start].start]);
            out.push_str(&digits);
            copied = words.at[number.words.end - 1].end;
        }
    }
    out.push_str(&text[copied..]);
    out
}
