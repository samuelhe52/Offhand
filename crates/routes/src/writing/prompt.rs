use super::{sources::Sources, transport::post, Context, Question};
use serde_json::{json, Value};
use std::fmt::Write;

const SELECTED_LIMIT: usize = 6000;
const RESULTS: usize = 6;

fn head(text: &str, limit: usize) -> &str {
    match text.char_indices().nth(limit) {
        Some((end, _)) => &text[..end],
        None => text,
    }
}

fn escape(output: &mut String, text: &str) {
    for ch in text.chars() {
        match ch {
            '&' => output.push_str("&amp;"),
            '<' => output.push_str("&lt;"),
            '>' => output.push_str("&gt;"),
            '"' => output.push_str("&quot;"),
            '\'' => output.push_str("&apos;"),
            _ => output.push(ch),
        }
    }
}

pub(super) fn writing(text: &str, context: Option<&Context>) -> Result<String, String> {
    let mut user = String::with_capacity(text.len() + 32);
    if let Some(ctx) =
        context.filter(|c| !c.before.is_empty() || !c.selection.is_empty() || !c.after.is_empty())
    {
        // A selection edit replaces the whole selection, never edit just a prefix.
        if ctx.selection.char_indices().nth(SELECTED_LIMIT).is_some() {
            return Err("Selection too long to edit safely".into());
        }
        let before = match ctx.before.char_indices().rev().nth(499) {
            Some((start, _)) => &ctx.before[start..],
            None => &ctx.before,
        };
        user.push_str("<text_context>\n<text_before>");
        escape(&mut user, before);
        user.push_str("</text_before>\n<selected_text>");
        escape(&mut user, &ctx.selection);
        user.push_str("</selected_text>\n<text_after>");
        escape(&mut user, head(&ctx.after, 300));
        user.push_str("</text_after>\n</text_context>\n");
    }
    user.push_str("<asr_text>\n");
    escape(&mut user, text);
    user.push_str("\n</asr_text>");
    Ok(user)
}

impl Question<'_> {
    pub(super) async fn message(&mut self) -> String {
        let mut user = format!(
            "<today>{}</today>\n",
            chrono::Local::now().format("%Y-%m-%d")
        );
        let selected = self.selected.trim();
        if !selected.is_empty() {
            user.push_str("<selected_text>\n");
            escape(&mut user, head(selected, SELECTED_LIMIT));
            user.push_str("\n</selected_text>\n");
        }
        // The standalone search API gets only a bounded question, never the
        // selection, the full prompt or a previous model response. Search is optional.
        if !self.builtin && !self.search_key.is_empty() {
            let query = head(self.text, 128);
            let body = json!({"query": query, "ori_question": query, "count": RESULTS});
            if let Ok((status, data)) = post(
                "DeepSeek search",
                self.search_url,
                self.search_key,
                &body,
                15,
            )
            .await
            {
                if status.is_success() && data["error"].is_null() {
                    append_results(&mut user, &data["results"], &mut self.sources);
                }
            }
        }
        user.push_str("<question>\n");
        escape(&mut user, self.text);
        user.push_str("\n</question>");
        user
    }
}

fn append_results(user: &mut String, results: &Value, sources: &mut Sources) {
    let Some(hits) = results.as_array() else {
        return;
    };
    let mut count = 0;
    for hit in hits {
        let field = |key: &str| hit[key].as_str().unwrap_or_default().trim();
        let link = field("url");
        // Number the same ordered, unique links that the answer card displays.
        if !sources.add(link) {
            continue;
        }
        if count == 0 {
            user.push_str("<search_results>\n");
        }
        count += 1;
        write!(user, "[{count}] ").unwrap();
        escape(user, head(field("title"), 300));
        user.push_str("\nurl: ");
        escape(user, link);
        if !field("date").is_empty() {
            user.push_str("\ndate: ");
            escape(user, head(field("date"), 32));
        }
        user.push('\n');
        let summary = match field("summary") {
            "" => field("snippet"),
            s => s,
        };
        escape(user, head(summary, 900));
        user.push('\n');
        if count == RESULTS {
            break;
        }
    }
    if count > 0 {
        user.push_str("</search_results>\n");
    }
}
