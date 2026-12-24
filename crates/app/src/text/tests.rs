use super::*;
use serde_json::json;

#[test]
fn explicit_numbers_and_colloquial_quantities() {
    let p = Preferences::default();
    for (spoken, written) in [
        ("增长百分之三点五，完成百分之百", "增长3.5%，完成100%"),
        ("千分之五和五分之二", "5/1000和2/5"),
        ("GPT五点四升级到零点一点零", "GPT 5.4升级到0.1.0"),
        ("两百五、一万五、三千二、三千零二", "250、15000、3200、3002"),
        ("端口三千三百零六，二十三台", "端口3306，23台"),
        (
            "一点点、万一、千万、第一二三点、十分感谢",
            "一点点、万一、千万、第一二三点、十分感谢",
        ),
        (
            "九点开会，调宽一点，下午一点钟",
            "九点开会，调宽一点，下午1点钟",
        ),
        (
            "十点、九点三十、两点半、十九点三十二分",
            "10点、9点30、2点半、19点32分",
        ),
    ] {
        assert_eq!(finish(spoken, &p, true), written, "{spoken}");
    }
}

#[test]
fn formatting_only_applies_to_raw_recognition() {
    let mut p = Preferences::default();
    p.extra.insert(
        "textPostProcess".into(),
        json!({"stripTrailingPunctuation":true}),
    );
    p.extra.insert(
        "textReplacements".into(),
        json!([{"from":"Cloud Code", "to":"Claude Code", "enabled":true}]),
    );
    let input = "  注意:三点一四!  \n\nCloud Code, 3,000, v1.2.\n";
    assert_eq!(
        finish(input, &p, true),
        "  注意：3.14\n\nClaude Code, 3,000, v1.2\n"
    );
    assert_eq!(
        finish(input, &p, false),
        "  注意:三点一四!  \n\nClaude Code, 3,000, v1.2.\n"
    );
    p.extra.insert("textReplacements".into(), json!([]));
    assert_eq!(finish(input, &p, false), input);
}

#[test]
fn literal_replacements_run_between_numbers_and_punctuation() {
    let mut p = Preferences::default();
    p.extra
        .insert("textPostProcess".into(), json!({"punctuationToSpace":true}));
    p.extra.insert(
        "textReplacements".into(),
        json!([
            {"from":"15%", "to":"$1", "enabled":true},
            {"from":"$1", "to":"十五，折扣", "enabled":true},
            {"from":"折扣", "to":"优惠", "enabled":false},
            {"from":"嗯", "to":"", "enabled":true}
        ]),
    );
    assert_eq!(
        finish("嗯百分之十五。\n嗯五分之二，三点一四！", &p, true),
        "十五 折扣\n2/5 3.14"
    );
}

#[test]
fn reject_excessive_growth_without_dropping_surrounding_text() {
    let mut input = String::from("前缀 aa 后缀");
    literal(&mut input, "a", &"b".repeat(MAX_REPLACED_BYTES / 2));
    assert_eq!(input, "前缀 aa 后缀");
}

#[test]
fn addresses_survive_punctuation_removal_and_number_formatting() {
    let mut p = Preferences::default();
    p.extra.insert(
        "textReplacements".into(),
        json!([{"from":"我的邮箱", "to":"test@example.com", "enabled":true}]),
    );
    p.extra
        .insert("textPostProcess".into(), json!({"punctuationToSpace":true}));
    assert_eq!(
        finish(
            "访问：https://example.org/二十?a=1&b=2，邮件：pump.last+dev@example.org！\n我的邮箱",
            &p,
            true
        ),
        "访问 https://example.org/二十?a=1&b=2 邮件 pump.last+dev@example.org\ntest@example.com"
    );
}

#[test]
fn topic_and_filler_thresholds_are_per_paragraph() {
    let p = Preferences::default();
    let intro = "内容".repeat(12);
    let short = format!("{intro}?另外我想说。");
    assert_eq!(finish(&short, &p, true), short.replace('?', "？"));
    let long = "叙述".repeat(30);
    let text = format!("{intro}?另外我想说。嗯，所以{long}。呃，然后再看。");
    assert_eq!(
        finish(&text, &p, true),
        format!("{intro}？\n\n另外我想说。嗯，所以{long}。\n\n呃，然后再看。")
    );
    let fallback = "好".repeat(249);
    assert_eq!(
        finish(&format!("{fallback}。继续"), &p, true),
        format!("{fallback}。\n\n继续")
    );
}

#[test]
fn restore_longest_technical_word_without_merging_ordinary_speech() {
    let words = ["SayIt", "SayItPro", "GPT5", "你好", "123"].map(String::from);
    let input = "I say it. Say Item，Say it Pro，sayit，GPT 5，1 2 3，sayit@example.com";
    assert_eq!(
        restore_hotwords(input, &words),
        "I say it. Say Item，SayItPro，SayIt，GPT5，1 2 3，sayit@example.com"
    );
}
