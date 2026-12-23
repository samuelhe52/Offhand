//! Profile-bound text generation. Only Ask can contact a search service.
use crate::{AiProfile, AiService, Context};
use url::Url;

mod prompt;
mod sources;
#[cfg(test)]
mod tests;
mod transport;

pub fn services() -> &'static [AiService] {
    &[
        AiService {
            id: "deepseek",
            name: "DeepSeek",
            url: "https://api.deepseek.com",
            models: &["deepseek-flash"],
            keyless: false,
        },
        AiService {
            id: "qwen",
            name: "Qwen",
            url: "https://dashscope.aliyuncs.com/compatible-mode",
            models: &["qwen3.6-flash", "qwen-plus"],
            keyless: false,
        },
        AiService {
            id: "doubao",
            name: "Doubao (Volcengine Ark)",
            url: "https://ark.cn-beijing.volces.com/api/v3",
            models: &["doubao-seed-2-0-lite-260215"],
            keyless: false,
        },
        AiService {
            id: "mimo",
            name: "Xiaomi MiMo",
            url: "https://api.xiaomimimo.com/v1",
            models: &["mimo-v2.5", "mimo-v2.5-pro"],
            keyless: false,
        },
        AiService {
            id: "zhipu",
            name: "Zhipu GLM",
            url: "https://open.bigmodel.cn/api/paas/v4",
            models: &["glm-4.7-flash", "glm-4.7"],
            keyless: false,
        },
        AiService {
            id: "groq",
            name: "Groq",
            url: "https://api.groq.com/openai/v1",
            models: &[
                "openai/gpt-oss-20b",
                "openai/gpt-oss-120b",
                "llama-3.3-70b-versatile",
            ],
            keyless: false,
        },
        AiService {
            id: "openrouter",
            name: "OpenRouter",
            url: "https://openrouter.ai/api/v1",
            models: &["deepseek/deepseek-v4.1-flash"],
            keyless: false,
        },
        AiService {
            id: "openai_compat",
            name: "OpenAI compatible",
            url: "https://api.openai.com",
            models: &["gpt-4o-mini"],
            keyless: false,
        },
        AiService {
            id: "ollama",
            name: "Ollama",
            url: "http://127.0.0.1:11434",
            models: &["qwen2.5:7b"],
            keyless: true,
        },
    ]
}

struct Target<'a> {
    name: &'static str,
    provider: &'static str,
    url: Url,
    model: &'a str,
    key: &'a str,
}

fn endpoint(service: &AiService, raw: &str) -> Result<(&'static str, Url), String> {
    let raw = raw.trim();
    let mut url = Url::parse(if raw.is_empty() { service.url } else { raw })
        .ok()
        .filter(|url| {
            matches!(url.scheme(), "https" | "http")
                && url.has_host()
                && url.username().is_empty()
                && url.password().is_none()
                && url.fragment().is_none()
        })
        .ok_or_else(|| format!("{}: invalid API URL", service.name))?;
    // Custom chat profiles can point directly at a native provider. Recognize
    // the protocol by host, never by a substring in the path or query.
    let provider = if service.id == "openai_compat" {
        match url.host_str() {
            Some("api.deepseek.com") => "deepseek",
            Some("dashscope.aliyuncs.com" | "dashscope-intl.aliyuncs.com") => "qwen",
            Some("open.bigmodel.cn") => "zhipu",
            Some("openrouter.ai") => "openrouter",
            Some("api.groq.com") => "groq",
            Some("api.xiaomimimo.com") => "mimo",
            Some("ark.cn-beijing.volces.com") => "doubao",
            _ => service.id,
        }
    } else {
        service.id
    };
    let path = url.path().trim_end_matches('/');
    let suffix = match provider {
        "ollama" if path.ends_with("/api/generate") => "",
        "ollama" if path.ends_with("/api") => "/generate",
        "ollama" => "/api/generate",
        _ if path.ends_with("/chat/completions") => "",
        _ if path
            .rsplit('/')
            .next()
            .and_then(|v| v.strip_prefix('v'))
            .is_some_and(|v| !v.is_empty() && v.bytes().all(|b| b.is_ascii_digit())) =>
        {
            "/chat/completions"
        }
        "doubao" if path.ends_with("/api") => "/v3/chat/completions",
        "zhipu" if path.ends_with("/api/paas") => "/v4/chat/completions",
        _ => "/v1/chat/completions",
    };
    if !suffix.is_empty() || path.len() != url.path().len() {
        url.set_path(&format!("{path}{suffix}"));
    }
    Ok((provider, url))
}

/// The editor may supply a base URL or a complete chat URL. Only reuse a
/// saved credential when both resolve to the same final request destination.
pub fn same_endpoint(provider: &str, before: &str, after: &str) -> bool {
    if before.trim() == after.trim() {
        return true;
    }
    if provider == "openai_compat" && (before.trim().is_empty() || after.trim().is_empty()) {
        return false;
    }
    let Some(service) = services().iter().find(|s| s.id == provider) else {
        return false;
    };
    matches!((endpoint(service, before), endpoint(service, after)), (Ok(a), Ok(b)) if a == b)
}

impl<'a> Target<'a> {
    fn new(profile: &'a AiProfile) -> Result<Self, String> {
        let service = services()
            .iter()
            .find(|s| s.id == profile.provider)
            .ok_or("Unknown AI provider")?;
        let key = if service.keyless {
            ""
        } else {
            profile.api_key.trim()
        };
        if !service.keyless && (key.is_empty() || !key.bytes().all(|b| b.is_ascii_graphic())) {
            return Err(format!("{}: missing or invalid API key", service.name));
        }
        let (provider, url) = endpoint(service, &profile.api_url)?;
        let model = match profile.model.trim() {
            "" if provider == "ollama" => service.models[0],
            "" => return Err(format!("{}: missing model", service.name)),
            "deepseek-chat"
            | "deepseek-reasoner"
            | "deepseek-v4-flash"
            | "deepseek-v4-flash-vision-exp"
                if provider == "deepseek" && url.host_str() == Some("api.deepseek.com") =>
            {
                "deepseek-flash"
            }
            model => model,
        };
        Ok(Self {
            name: service.name,
            provider,
            url,
            model,
            key,
        })
    }
}

/// Use the actual request parser for the saved-profile readiness indicator.
pub fn configured(profile: &AiProfile) -> bool {
    Target::new(profile).is_ok()
}

pub async fn generate(
    profile: &AiProfile,
    system: &str,
    text: &str,
    context: Option<&Context>,
) -> Result<String, String> {
    if text.trim().is_empty() {
        return Err("Empty writing input".into());
    }
    Target::new(profile)?
        .complete(system, prompt::writing(text, context)?, None)
        .await
}

pub const SEARCH_URL: &str = "https://api.deepseek.com/v1/tools/search";

#[derive(Debug)]
pub struct Answer {
    pub text: String,
    pub sources: Vec<String>,
}

pub async fn ask(
    profile: &AiProfile,
    system: &str,
    text: &str,
    selected: &str,
    search_mode: &str,
    search_key: &str,
) -> Result<Answer, String> {
    let target = Target::new(profile)?;
    target
        .ask(system, text, selected, search_mode, search_key, SEARCH_URL)
        .await
}

struct Question<'a> {
    text: &'a str,
    selected: &'a str,
    search_url: &'a str,
    search_key: &'a str,
    builtin: bool,
    sources: sources::Sources,
}

impl Target<'_> {
    async fn ask(
        &self,
        system: &str,
        text: &str,
        selected: &str,
        mode: &str,
        key: &str,
        search_url: &str,
    ) -> Result<Answer, String> {
        let text = text.trim();
        if text.is_empty() {
            return Err("Empty question".into());
        }
        let auto = matches!(mode, "auto" | "");
        let builtin = auto && matches!(self.provider, "deepseek" | "qwen" | "openrouter");
        // A proxy can implement DeepSeek's chat API without accepting the same
        // credentials. Only reuse a chat key on the very same official origin.
        let search_key = if !auto && mode != "external" {
            ""
        } else if !key.trim().is_empty() {
            key.trim()
        } else if self.provider == "deepseek"
            && self.url.scheme() == "https"
            && self.url.host_str() == Some("api.deepseek.com")
            && self.url.port().is_none()
        {
            self.key
        } else {
            ""
        };
        let mut question = Question {
            text,
            selected,
            search_url,
            search_key,
            builtin,
            sources: sources::Sources::default(),
        };
        let user = question.message().await;
        let text = self.complete(system, user, Some(&mut question)).await?;
        let sources = question.sources.finish(&text);
        Ok(Answer { text, sources })
    }
}
