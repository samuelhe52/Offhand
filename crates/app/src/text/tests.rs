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
fn english_numbers_become_digits() {
    let p = Preferences::default();
    for (spoken, written) in [
        (
            "the archive holds forty-two thousand photos",
            "the archive holds 42,000 photos",
        ),
        (
            "set the opacity to zero point six",
            "set the opacity to 0.6",
        ),
        (
            "see chapter three point two question five for details",
            "see chapter 3.2 question 5 for details",
        ),
        ("at six p.m. or six thirty PM", "at 6 p.m. or 6:30 PM"),
        (
            "five oh five am, not five oh five",
            "5:05 am, not five oh five",
        ),
        (
            "a hundred and fifty of three thousand two hundred and six",
            "150 of 3206",
        ),
        (
            "one point five million, two million, two million and one",
            "1.5 million, 2 million, 2,000,001",
        ),
        ("fifty percent, one hundred per cent", "50%, 100%"),
        ("version one point two point oh", "version 1.2.0"),
        ("firmware seven point one point o.", "firmware 7.1.0."),
        (
            "in twenty twenty-six and nineteen ninety",
            "in 2026 and 1990",
        ),
        ("points three and four, step two", "points 3 and 4, step 2"),
        (
            "she skipped point six and seven",
            "she skipped point 6 and 7",
        ),
        (
            "questions one, two, and three are done",
            "questions 1, 2, and 3 are done",
        ),
        (
            "five to ten minutes, between five and twelve",
            "5 to 10 minutes, between 5 and 12",
        ),
        (
            "within five seconds, a two hour call",
            "within 5 seconds, a 2 hour call",
        ),
        (
            "a thirty second timeout for the job",
            "a 30 second timeout for the job",
        ),
        ("TWELVE people，还有 twenty 个", "12 people，还有 20 个"),
        ("Chapter one. Page two", "Chapter 1. Page 2"),
    ] {
        assert_eq!(finish(spoken, &p, true), written, "{spoken}");
    }
}

#[test]
fn unclear_english_numbers_and_small_counts_stay() {
    let mut p = Preferences::default();
    for text in [
        "the two buttons, one of them, no one, all three",
        "count one, two, and three",
        "one or two of us, one second, one minute",
        "two fifty, twenty four seven, fifty-fifty, nine eleven",
        "twenty thirty people",
        "a hundred times, several hundred thousand, hundreds, a thousand and one",
        "the twenty first, may twenty second, the twenty-second of June",
        "one hundred and first",
        "at one point five people left, at this point two people came, point one or two things out",
        "the question one has to ask, option one of them",
        "on my own two feet, two second opinions",
        "to jest ten dom",
        "src/ten.rs, part_twelve, twelve_x, https://example.org/twenty",
        "someone often wrote twentieth",
    ] {
        let expected = text.replace("a thousand and one", "1001");
        assert_eq!(finish(text, &p, true), expected, "{text}");
    }
    p.extra
        .insert("textPostProcess".into(), json!({"normalizeNumbers":false}));
    assert_eq!(finish("twelve people", &p, true), "twelve people");
    let p = Preferences::default();
    assert_eq!(finish("twelve people", &p, false), "twelve people");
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
        restore_hotwords(input, &words, false),
        "I say it. Say Item，SayItPro，SayIt，GPT5，1 2 3，sayit@example.com"
    );
}

#[test]
fn contractions_are_not_initials_but_acronyms_can_be_possessive() {
    assert_eq!(
        restore_hotwords("IT'S G P U ACCELERATED. I’M USING 'A P I'.", &[], true),
        "it's GPU accelerated. i’m using 'API'."
    );
    let words = ["AI".to_owned()];
    for vocabulary in [&[][..], words.as_slice()] {
        assert_eq!(
            restore_hotwords(
                "For option A I'm in. For plan A I’ll check the G P U's clock.",
                vocabulary,
                false
            ),
            "For option A I'm in. For plan A I’ll check the GPU's clock."
        );
    }
}

#[test]
fn option_labels_do_not_merge_with_the_next_clause() {
    for input in [
        "If you choose option A I will send the details",
        "If you pick plan A I will send the details",
    ] {
        assert_eq!(restore_hotwords(input, &["AI".into()], false), input);
    }
}

#[test]
fn join_complete_initialisms_only_in_their_own_context() {
    assert_eq!(
        restore_hotwords(
            "A P I, G P U, U I, M C P, C P U, L L M, U R L, S D K, A I",
            &[],
            false
        ),
        "API, GPU, UI, MCP, CPU, LLM, URL, SDK, AI"
    );
    assert_eq!(
        restore_hotwords("使用Q\tR  Z和 A B C D E F 模块，X Y Z接口", &[], false),
        "使用QRZ和 ABCDEF 模块，XYZ接口"
    );
    assert_eq!(restore_hotwords("选 G P U", &[], false), "选 GPU");
    assert_eq!(
        restore_hotwords("需要 A G P U 加速", &[], false),
        "需要 AGPU 加速"
    );
    assert_eq!(
        restore_hotwords("从 X Y Z 中选", &[], false),
        "从 X Y Z 中选"
    );
    for input in [
        "Meet J R R tomorrow. 中文",
        "A G P U",
        "Spell A G P U",
        "We need X G P U",
        "不是 A B C D E F G 缩写",
        "用 a p i 和 A p I 接口",
        "fooA P I, A P I2, _A P I",
        "Mari\u{301}A I and A I\u{301}ndice",
        "https://example.org/A P I or A P I@example.org",
        "Send the logs to A I X@example.org",
    ] {
        assert_eq!(restore_hotwords(input, &[], false), input);
    }
    for input in ["A P I X and X A P I", "A P\nI", "Email A P I X@example.org"] {
        assert_eq!(restore_hotwords(input, &["API".into()], false), input);
    }
}
