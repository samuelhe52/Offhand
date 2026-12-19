use serde_json::Value;
use url::Url;

const MAX_SOURCES: usize = 8;

/// Per-answer URLs only. Never persist the search results or their snippets.
#[derive(Default)]
pub(super) struct Sources(Vec<String>);

impl Sources {
    pub(super) fn add(&mut self, link: &str) -> bool {
        let link = link.trim();
        if self.0.len() >= MAX_SOURCES
            || link.len() > 2048
            || self.0.iter().any(|url| url == link)
            || link.chars().any(char::is_control)
            || !Url::parse(link).is_ok_and(|url| {
                matches!(url.scheme(), "https" | "http")
                    && url.has_host()
                    && url.username().is_empty()
                    && url.password().is_none()
            })
        {
            return false;
        }
        self.0.push(link.to_owned());
        true
    }

    fn annotations(&mut self, message: &Value) {
        for item in items(&message["annotations"]) {
            let citation = item.get("url_citation").unwrap_or(item);
            if let Some(url) = citation["url"].as_str() {
                self.add(url);
            }
        }
    }

    pub(super) fn include_provider(&mut self, data: &Value) {
        let message = &data["choices"][0]["message"];
        self.annotations(message);
        for part in items(&message["content"]) {
            self.annotations(part);
        }
        let deepseek = items(&message["server_tool_calls"])
            .iter()
            .flat_map(|step| items(&step["calls"]))
            .flat_map(|call| items(&call["sources"]));
        let dashscope = items(&data["search_info"]["search_results"]);
        for source in deepseek.chain(dashscope) {
            if let Some(url) = source["url"].as_str() {
                self.add(url);
            }
        }
    }

    pub(super) fn finish(mut self, text: &str) -> Vec<String> {
        if self.0.is_empty() {
            for token in text
                .split_whitespace()
                .filter(|s| s.starts_with("https://"))
            {
                self.add(token.trim_end_matches(['.', ',', ')', ']']));
                if self.0.len() == 6 {
                    break;
                }
            }
        }
        self.0
    }
}

fn items(value: &Value) -> &[Value] {
    value.as_array().map_or(&[], Vec::as_slice)
}
