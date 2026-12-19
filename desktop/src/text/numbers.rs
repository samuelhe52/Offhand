use regex::Regex;
use std::fmt::Write;
use std::sync::LazyLock;

const DIGITS: &str = "零〇一二两三四五六七八九幺";
const UNITS: &str = "十百千万亿";
const PERIODS: &[&str] = &[
    "凌晨", "清晨", "早晨", "早上", "上午", "中午", "下午", "傍晚", "晚上", "夜里", "半夜", "今早",
    "今晚", "明早", "明晚", "昨晚",
];

// Keep each expression together. In particular, don't take a decimal prefix from a
// time like 九点三十 or translate the numerator of a percentage twice.
static EXPRESSION: LazyLock<Regex> = LazyLock::new(|| {
    let n = format!("[{DIGITS}{UNITS}]+");
    Regex::new(&format!(
        "百分之{n}(?:点{n})*|百分之点[{DIGITS}]+|{n}(?:分之{n}|点(?:半|{n}(?:点{n})*)?)?"
    ))
    .expect("numeric expressions")
});

fn digit(ch: char) -> Option<u64> {
    Some(match ch {
        '零' | '〇' => 0,
        '一' | '幺' => 1,
        '二' | '两' => 2,
        '三' => 3,
        '四' => 4,
        '五' => 5,
        '六' => 6,
        '七' => 7,
        '八' => 8,
        '九' => 9,
        _ => return None,
    })
}

fn integer(s: &str) -> Option<u64> {
    let (mut total, mut group, mut pending) = (0u64, 0u64, 0u64);
    let mut scale = 1;
    for ch in s.chars() {
        if let Some(d) = digit(ch) {
            // Within an explicit expression also accept digit-by-digit readings.
            pending = pending.checked_mul(10)?.checked_add(d)?;
            if d == 0 {
                scale = 1;
            }
            continue;
        }
        let unit = match ch {
            '十' => 10,
            '百' => 100,
            '千' => 1000,
            '万' => 10_000,
            '亿' => 100_000_000,
            _ => return None,
        };
        if unit < 10_000 {
            group = group.checked_add(pending.max(1).checked_mul(unit)?)?;
        } else {
            let count = group.checked_add(pending)?;
            total = total.checked_add(count.max(1).checked_mul(unit)?)?;
            group = 0;
        }
        pending = 0;
        // Spoken contractions: 三千二 = 3200, but 三千零二 = 3002.
        scale = unit / 10;
    }
    total
        .checked_add(group)?
        .checked_add(pending.checked_mul(scale)?)
}

fn clock_number(s: &str, limit: u64) -> Option<u64> {
    if s.contains(['〇', '幺', '百', '千', '万', '亿']) {
        return None;
    }
    integer(s).filter(|&v| v <= limit)
}

fn clock(before: &str, hour: &str, tail: &str, after: &str) -> Option<(u64, Option<u64>)> {
    let compound = hour.contains('十');
    if !compound && hour.chars().count() > 1 {
        return None;
    }
    let hour = clock_number(hour, 24)?;
    let minute = match tail {
        "半" => None,
        "" if !after.starts_with('点')
            && (compound
                || after.starts_with('钟')
                || PERIODS.iter().any(|p| before.ends_with(p))) =>
        {
            None
        }
        "" => return None,
        _ if tail.contains('十') || (after.starts_with('分') && !after.starts_with("分之")) => {
            Some(clock_number(tail, 59)?)
        }
        _ => return None,
    };
    Some((hour, minute))
}

fn emit(out: &mut String, before: &str, token: &str, after: &str) -> Option<()> {
    let english = before
        .as_bytes()
        .last()
        .is_some_and(u8::is_ascii_alphabetic);
    let prefix = if english { " " } else { "" };
    let percent = token.starts_with("百分之");
    let body = token.strip_prefix("百分之").unwrap_or(token);
    if let Some((denominator, numerator)) = body.split_once("分之") {
        let (a, b) = (integer(numerator)?, integer(denominator)?);
        return write!(out, "{a}/{b}").ok();
    }
    let (whole, tail) = body.split_once('点').unwrap_or((body, ""));
    if !percent && whole != body {
        if let Some((hour, minute)) = clock(before, whole, tail, after) {
            if tail.is_empty() {
                out.push_str(prefix);
            }
            write!(out, "{hour}点").ok()?;
            if let Some(m) = minute {
                write!(out, "{m}").ok()?;
            } else {
                out.push_str(tail);
            }
            return Some(());
        }
        if tail.is_empty() || after.starts_with(['分', '时', '点', '刻', '秒']) {
            return None;
        }
    } else if !percent
        && (whole.chars().count() < 2
            || !whole.chars().any(|ch| UNITS.contains(ch))
            || matches!(
                whole,
                "千万" | "万一" | "万万" | "千千万万" | "亿万" | "万千" | "十万八千"
            ))
    {
        return None;
    }
    if !tail.chars().all(|ch| ch == '点' || DIGITS.contains(ch)) || (percent && tail.contains('点'))
    {
        return None;
    }
    let value = integer(whole)?;
    write!(out, "{prefix}{value}").ok()?;
    if !tail.is_empty() {
        out.push('.');
        for ch in tail.chars() {
            out.push(match digit(ch) {
                Some(d) => (b'0' + d as u8) as char,
                None => '.',
            });
        }
    }
    if percent {
        out.push('%');
    }
    Some(())
}

pub(super) fn convert(text: &str, out: &mut String) {
    let mut cursor = 0;
    for expr in EXPRESSION.find_iter(text) {
        let before = &text[..expr.start()];
        out.push_str(&before[cursor..]);
        if emit(out, before, expr.as_str(), &text[expr.end()..]).is_none() {
            out.push_str(expr.as_str());
        }
        cursor = expr.end();
    }
    out.push_str(&text[cursor..]);
}
