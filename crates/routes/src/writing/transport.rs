use super::{Question, Target};
use reqwest::{Client, StatusCode};
use serde_json::{json, Value};
use std::{sync::LazyLock, time::Duration};

static HTTP: LazyLock<Result<Client, reqwest::Error>> = LazyLock::new(|| {
    let builder = Client::builder()
        .user_agent(concat!("Offhand/", env!("CARGO_PKG_VERSION")))
        .redirect(reqwest::redirect::Policy::none())
        .retry(reqwest::retry::never())
        .connect_timeout(Duration::from_secs(10));
    #[cfg(test)]
    let builder = builder.no_proxy();
    builder.build()
});

pub(super) fn request(
    url: &str,
    key: &str,
    body: &Value,
    seconds: u64,
) -> Result<reqwest::RequestBuilder, String> {
    let client = HTTP
        .as_ref()
        .map_err(|_| "Cannot initialize AI HTTP client")?;
    let url = reqwest::Url::parse(url).map_err(|_| "Invalid AI URL")?;
    let opencode = url.path().ends_with("/chat/completions")
        && url
            .host_str()
            .is_some_and(|host| host == "opencode.ai" || host.ends_with(".opencode.ai"));
    let mut request = client
        .post(url)
        .json(body)
        .timeout(Duration::from_secs(seconds));
    if !key.is_empty() {
        request = request.bearer_auth(key);
    }
    if opencode {
        // OpenCode Go requires a stable routing ID, not a new one per turn.
        static SESSION: LazyLock<String> =
            LazyLock::new(|| format!("offhand-{}", uuid::Uuid::new_v4()));
        request = request.header("x-opencode-session", SESSION.as_str());
    }
    Ok(request)
}

pub(super) async fn post(
    name: &str,
    url: &str,
    key: &str,
    body: &Value,
    seconds: u64,
) -> Result<(StatusCode, Value), String> {
    let request = request(url, key, body, seconds)?;
    // Neither reqwest errors (which can contain the URL) nor service error
    // messages (which can echo input and credentials) are safe for the UI.
    let failure = |e: reqwest::Error| {
        let reason = if e.is_timeout() {
            "request timed out"
        } else if e.is_connect() {
            "could not connect; check the address and network"
        } else if e.is_builder() {
            "invalid request configuration"
        } else {
            "request failed or connection interrupted"
        };
        format!("{name}: {reason}")
    };
    let mut response = request.send().await.map_err(failure)?;
    let status = response.status();
    if !status.is_success() && !matches!(status.as_u16(), 400 | 404 | 422) {
        return Err(status_error(name, status));
    }
    const MAX_BODY: usize = 2 * 1024 * 1024;
    let mut bytes = Vec::new();
    while let Some(chunk) = response.chunk().await.map_err(failure)? {
        if chunk.len() > MAX_BODY - bytes.len() {
            return Err(format!("{name}: response too large"));
        }
        bytes.extend_from_slice(&chunk);
    }
    let data = match serde_json::from_slice(&bytes) {
        Ok(data) => data,
        Err(_) if !status.is_success() => return Err(status_error(name, status)),
        Err(_) => return Err(format!("{name}: invalid JSON response")),
    };
    Ok((status, data))
}

fn status_error(name: &str, status: StatusCode) -> String {
    let reason = match status.as_u16() {
        300..=399 => "redirect refused; use the final API URL",
        401 => "authentication failed; check the API key",
        402 => "insufficient credit",
        403 => "access denied; check model permissions",
        404 if name == "Ollama" => "model or endpoint not found; check the installed models",
        404 => "model or endpoint not found",
        413 => "input too large",
        429 => "rate limit or quota exceeded",
        500..=599 => "service unavailable",
        _ => "request rejected; check model and parameters",
    };
    format!("{name}: HTTP {}: {reason}", status.as_u16())
}

impl Target<'_> {
    fn chat_body(&self, system: &str, user: String, question: Option<&Question<'_>>) -> Value {
        let mut body = json!({
            "model": self.model,
            "messages": [{"role":"system", "content":system}, {"role":"user"}],
            "stream": false,
        });
        body["messages"][1]["content"] = Value::String(user);
        let host = self.url.host_str().unwrap_or_default();
        let openai = host == "api.openai.com"
            || host.ends_with(".openai.azure.com")
            || host.ends_with(".cognitiveservices.azure.com");
        let reasoning_model = ["gpt-5", "o1", "o3", "o4"]
            .iter()
            .any(|&name| self.model.starts_with(name));
        let limit = if openai || reasoning_model {
            "max_completion_tokens"
        } else {
            "max_tokens"
        };
        body[limit] = json!(if question.is_some() { 2048 } else { 1024 });
        if !reasoning_model {
            body["temperature"] = json!(if question.is_some() { 0.3 } else { 0.2 });
        }
        match self.provider {
            "qwen" => body["enable_thinking"] = json!(false),
            "zhipu" | "openai_compat"
                if !openai
                    && self
                        .model
                        .get(..7)
                        .is_some_and(|s| s.eq_ignore_ascii_case("glm-5.3")) =>
            {
                body["thinking"] = json!({"type":"enabled"});
                body["reasoning_effort"] = json!("low");
            }
            "deepseek" | "doubao" | "zhipu" | "mimo" => {
                body["thinking"] = json!({"type":"disabled"})
            }
            "openrouter" => body["reasoning"] = json!({"effort":"none"}),
            "groq" if self.model.contains("gpt-oss") => body["reasoning_effort"] = json!("low"),
            _ => (),
        }
        if question.is_some_and(|q| q.builtin) {
            match self.provider {
                "deepseek" => body["tools"] = json!([{"type":"deepseek_web_search"}]),
                "qwen" => {
                    body["enable_search"] = json!(true);
                    body["search_options"] = json!({"enable_source":true});
                }
                "openrouter" => body["plugins"] = json!([{"id":"web"}]),
                _ => unreachable!("no integrated search for this provider"),
            }
        }
        body
    }

    pub(super) async fn complete(
        &self,
        system: &str,
        user: String,
        mut question: Option<&mut Question<'_>>,
    ) -> Result<String, String> {
        let ollama = self.provider == "ollama";
        let mut body = if ollama {
            json!({"model":self.model, "prompt":format!("{system}\n\n{user}"), "think":false, "stream":false})
        } else {
            self.chat_body(system, user, question.as_deref())
        };
        let mut swapped_limit = false;
        loop {
            let (status, mut data) = post(
                self.name,
                self.url.as_str(),
                self.key,
                &body,
                if ollama { 90 } else { 60 },
            )
            .await?;
            if status.is_success() {
                if let Some(q) = question.as_deref_mut() {
                    q.sources.include_provider(&data);
                }
                return output(&mut data, ollama, question.is_some())
                    .map_err(|why| format!("{}: {why}", self.name));
            }
            // Only negotiate explicit validation failures, never replay a turn
            // after a timeout, server error, partial answer or ambiguous failure.
            if ollama {
                return Err(status_error(self.name, status));
            }
            let rejection = data["error"]["message"]
                .as_str()
                .or_else(|| data["message"].as_str())
                .or_else(|| data["error"].as_str())
                .unwrap_or_default()
                .to_ascii_lowercase();
            let param = data["error"]["param"].as_str().unwrap_or_default();
            let unsupported = [
                "unsupported",
                "not supported",
                "does not support",
                "not allowed",
                "unrecognized",
                "unknown parameter",
                "extra inputs",
                "deprecated",
                "不支持",
            ]
            .iter()
            .any(|&s| rejection.contains(s));
            let rejects =
                |field: &str| unsupported && (param == field || rejection.contains(field));
            if let Some(q) = question.as_mut().filter(|q| q.builtin) {
                let search = ["tools", "enable_search", "search_options", "plugins"];
                let fields = body.as_object_mut().unwrap();
                if search.iter().any(|&s| fields.contains_key(s) && rejects(s))
                    || rejects("web_search")
                {
                    for field in search {
                        fields.remove(field);
                    }
                    q.builtin = false;
                    if !q.search_key.is_empty() {
                        body["messages"][1]["content"] = Value::String(q.message().await);
                    }
                    continue;
                }
            }
            if status == StatusCode::NOT_FOUND {
                return Err(status_error(self.name, status));
            }
            if body["thinking"]["type"] == "disabled"
                && (data["error"]["code"] == "1210"
                    || data["error"]["code"] == 1210
                    || rejection.contains("始终思考")
                    || rejection.contains("不支持关闭思考")
                    || rejection.contains("cannot be disabled")
                    || rejection.contains("does not support disabling thinking"))
            {
                body["thinking"] = json!({"type":"enabled"});
                body["reasoning_effort"] = json!("low");
                continue;
            }
            let mut changed = false;
            let fields = body.as_object_mut().unwrap();
            for field in [
                "temperature",
                "enable_thinking",
                "thinking",
                "reasoning",
                "reasoning_effort",
            ] {
                if rejects(field) && fields.remove(field).is_some() {
                    changed = true;
                }
            }
            if !swapped_limit {
                let (old, new) = if fields.contains_key("max_tokens") {
                    ("max_tokens", "max_completion_tokens")
                } else {
                    ("max_completion_tokens", "max_tokens")
                };
                if rejects(old) {
                    let limit = fields.remove(old).unwrap();
                    fields.insert(new.into(), limit);
                    swapped_limit = true;
                    changed = true;
                }
            }
            if !changed {
                return Err(status_error(self.name, status));
            }
        }
    }
}

fn output(data: &mut Value, ollama: bool, ask: bool) -> Result<String, &'static str> {
    if !data["error"].is_null() {
        return Err("service reported a model error");
    }
    let choice = &data["choices"][0];
    if !choice["error"].is_null() || choice["finish_reason"] == "error" {
        return Err("generation failed");
    }
    if choice["finish_reason"] == "length"
        || data["done_reason"] == "length"
        || data["done"] == false
    {
        return Err("incomplete response; try a shorter request");
    }
    if choice["finish_reason"] == "content_filter"
        || choice["message"]["refusal"]
            .as_str()
            .is_some_and(|s| !s.is_empty())
    {
        return Err("model declined the request");
    }
    let pointer = if ollama {
        "/response"
    } else {
        "/choices/0/message/content"
    };
    let mut text = match data.pointer_mut(pointer).map(Value::take) {
        Some(Value::String(text)) => text,
        Some(Value::Array(parts)) => parts
            .iter()
            .filter(|p| p["type"] == "text" || p["type"] == "output_text")
            .filter_map(|p| p["text"].as_str())
            .collect(),
        _ => return Err("missing response text"),
    };
    // Some compatible endpoints put private reasoning inline instead of
    // returning a separate reasoning_content field. Never emit a partial block.
    if text.contains('<') {
        let mut visible = String::new();
        let mut from = 0;
        let mut depth = 0usize;
        for (at, _) in text.match_indices('<') {
            let tag = &text[at..];
            if tag
                .get(..7)
                .is_some_and(|s| s.eq_ignore_ascii_case("<think>"))
            {
                if depth == 0 {
                    visible.push_str(&text[from..at]);
                }
                depth += 1;
            } else if depth > 0
                && tag
                    .get(..8)
                    .is_some_and(|s| s.eq_ignore_ascii_case("</think>"))
            {
                depth -= 1;
                from = at + 8;
            }
        }
        if depth != 0 {
            return Err("incomplete reasoning response");
        }
        if from > 0 {
            visible.push_str(&text[from..]);
            text = visible;
        }
    }
    if ask && (text.contains('#') || text.contains("**") || text.contains("__")) {
        let mut plain = String::new();
        for line in text.lines() {
            let content = line.trim_start_matches(' ');
            if line.len() - content.len() >= 4 || content.starts_with('\t') {
                plain.push_str(line);
            } else {
                let suffix = content.trim_start_matches('#');
                let heading = if (1..=6).contains(&(content.len() - suffix.len())) {
                    suffix.strip_prefix([' ', '\t']).unwrap_or(line)
                } else {
                    line
                };
                plain.push_str(&heading.replace("**", "").replace("__", ""));
            }
            plain.push('\n');
        }
        text = plain;
    }
    text.truncate(text.trim_end().len());
    text.drain(..text.len() - text.trim_start().len());
    if text.is_empty() {
        return Err("empty response text");
    }
    Ok(text)
}
