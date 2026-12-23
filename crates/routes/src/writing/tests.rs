use super::*;
use serde_json::{json, Value};
use std::time::Duration;
use tokio::{
    io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader},
    net::TcpListener,
    task::JoinHandle,
};

struct Request {
    path: String,
    auth: Option<String>,
    body: Value,
}

async fn server(
    provider: &str,
    replies: Vec<(u16, Value)>,
) -> (AiProfile, JoinHandle<Vec<Request>>) {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let profile = AiProfile {
        provider: provider.into(),
        api_url: format!("http://{}", listener.local_addr().unwrap()),
        api_key: "chat-key".into(),
        model: "custom".into(),
        ..Default::default()
    };
    let task = tokio::spawn(async move {
        tokio::time::timeout(Duration::from_secs(5), async {
            let mut requests = Vec::new();
            for (status, reply) in replies {
                let mut conn = BufReader::new(listener.accept().await.unwrap().0);
                let mut line = String::new();
                conn.read_line(&mut line).await.unwrap();
                assert!(line.starts_with("POST "));
                let path = line.split_whitespace().nth(1).unwrap().to_owned();
                let mut auth = None;
                let mut length = None;
                loop {
                    line.clear();
                    assert_ne!(conn.read_line(&mut line).await.unwrap(), 0);
                    if line == "\r\n" { break; }
                    let (key, value) = line.split_once(':').unwrap();
                    if key.eq_ignore_ascii_case("authorization") { auth = Some(value.trim().to_owned()); }
                    if key.eq_ignore_ascii_case("content-length") { length = Some(value.trim().parse::<usize>().unwrap()); }
                }
                let mut bytes = vec![0; length.unwrap()];
                conn.read_exact(&mut bytes).await.unwrap();
                requests.push(Request { path, auth, body: serde_json::from_slice(&bytes).unwrap() });
                let payload = reply.to_string();
                let response = format!("HTTP/1.1 {status} Reply\r\nContent-Type: application/json\r\nContent-Length: {}\r\nLocation: /unexpected\r\nConnection: close\r\n\r\n{payload}", payload.len());
                conn.write_all(response.as_bytes()).await.unwrap();
            }
            requests
        }).await.unwrap()
    });
    (profile, task)
}

fn answer() -> (u16, Value) {
    (200, json!({"choices":[{"message":{"content":"answer"}}]}))
}

#[test]
fn opencode_sessions_are_stable_and_scoped_to_opencode_hosts() {
    let session = |url| {
        let request = transport::request(url, "key", &json!({}), 60)
            .unwrap()
            .build()
            .unwrap();
        request.headers().get("x-opencode-session").cloned()
    };
    let id = session("https://opencode.ai/zen/go/v1/chat/completions").unwrap();
    assert!(id.to_str().unwrap().starts_with("offhand-"));
    assert_eq!(
        session("https://go.opencode.ai/v1/chat/completions").as_ref(),
        Some(&id)
    );
    for url in [
        "https://notopencode.ai/v1/chat/completions",
        "https://opencode.ai.example.org/v1/chat/completions",
        "https://example.org/opencode.ai/v1/chat/completions?host=opencode.ai",
        "https://api.deepseek.com/v1/tools/search",
    ] {
        assert!(session(url).is_none());
    }
}

#[tokio::test]
async fn numbered_citations_keep_annotation_and_tool_order_without_unsafe_links() {
    let reply = json!({
        "choices":[{"message":{
            "content":"Answer [1], [2], [3].",
            "annotations":[
                {"url_citation":{"title":"First","url":"https://example.org/one"}},
                {"url_citation":{"url":"javascript:alert(1)"}},
                {"url_citation":{"url":"https://user:pw@example.org/secret"}}
            ],
            "server_tool_calls":[{"calls":[{"sources":[
                {"url":"https://example.org/one"}, {"url":"https://example.org/two"}
            ]}]}]
        }}],
        "search_info":{"search_results":[{"url":"https://example.org/three"}]}
    });
    let bare = json!({"choices":[{"message":{"content":"See https://example.org/bare."}}]});
    let (profile, requests) = server("deepseek", vec![(200, reply), (200, bare)]).await;
    let answer = ask(&profile, "sys", "why?", "", "auto", "").await.unwrap();
    assert_eq!(answer.text, "Answer [1], [2], [3].");
    assert_eq!(
        answer.sources,
        [
            "https://example.org/one",
            "https://example.org/two",
            "https://example.org/three"
        ]
    );
    let next = ask(&profile, "sys", "where?", "", "off", "").await.unwrap();
    assert_eq!(next.sources, ["https://example.org/bare"]);
    requests.await.unwrap();
}

#[tokio::test]
async fn writing_bounds_escapes_and_does_not_reuse_context() {
    let parts = json!({"choices":[{"message":{"content":[
        {"type":"text","text":"<THINK>internal</think>清"},
        {"type":"reasoning","text":"ignore"}, {"type":"text","text":"理"}
    ]}}]});
    let (mut profile, requests) = server("qwen", vec![(200, parts), answer()]).await;
    profile
        .api_url
        .push_str("/compatible-mode/v1/chat/completions/?version=1");
    let ctx = Context {
        before: format!("excluded{}", "前".repeat(500)),
        selection: "</selected_text> & X".into(),
        after: format!("{}excluded", "后".repeat(300)),
    };
    assert_eq!(
        generate(&profile, "edit", "<text>", Some(&ctx))
            .await
            .unwrap(),
        "清理"
    );
    generate(&profile, "translate", "other", None)
        .await
        .unwrap();
    let requests = requests.await.unwrap();
    let first = &requests[0];
    assert_eq!(first.path, "/compatible-mode/v1/chat/completions?version=1");
    assert_eq!(first.auth.as_deref(), Some("Bearer chat-key"));
    assert_eq!(first.body["model"], "custom");
    assert_eq!(first.body["enable_thinking"], false);
    assert_eq!(
        first.body["messages"][0],
        json!({"role":"system", "content":"edit"})
    );
    let user = first.body["messages"][1]["content"].as_str().unwrap();
    assert!(user.contains("<selected_text>&lt;/selected_text&gt; &amp; X</selected_text>"));
    assert!(user.ends_with("<asr_text>\n&lt;text&gt;\n</asr_text>"));
    assert!(!user.contains("excluded"));
    assert_eq!(
        requests[1].body["messages"][1]["content"],
        "<asr_text>\nother\n</asr_text>"
    );
}

#[tokio::test]
async fn literal_closing_tags_are_not_hidden_reasoning() {
    let raw = "Write </think> to close the block.";
    let (profile, requests) =
        server("ollama", vec![(200, json!({"done":true,"response":raw}))]).await;
    assert_eq!(generate(&profile, "edit", "text", None).await.unwrap(), raw);
    requests.await.unwrap();
}

#[tokio::test]
async fn ask_preserves_code_directives_and_indentation() {
    let reply = "## Code\n#include <stdio.h>\n#define SIZE 16\n    # define LOCAL\n  return SIZE;";
    let (profile, requests) =
        server("ollama", vec![(200, json!({"done":true,"response":reply}))]).await;
    let answer = ask(&profile, "sys", "how?", "", "off", "").await.unwrap();
    assert_eq!(
        answer.text,
        "Code\n#include <stdio.h>\n#define SIZE 16\n    # define LOCAL\n  return SIZE;"
    );
    requests.await.unwrap();
}

#[tokio::test]
async fn ollama_uses_generate_without_bearer_and_rejects_partial_output() {
    let (mut profile, requests) = server(
        "ollama",
        vec![
            (200, json!({"done": true, "response": "# **Answer**"})),
            (200, json!({"done": false, "response": "partial"})),
        ],
    )
    .await;
    profile.api_url.push_str("/api/");
    assert_eq!(
        ask(&profile, "answer", "how?", "selected", "off", "")
            .await
            .unwrap()
            .text,
        "Answer"
    );
    let err = generate(&profile, "edit", "text", None).await.unwrap_err();
    assert!(err.contains("Ollama") && err.contains("incomplete"));
    for request in requests.await.unwrap() {
        assert_eq!(request.path, "/api/generate");
        assert_eq!(request.auth, None);
        assert_eq!(request.body["think"], false);
        assert_eq!(request.body["stream"], false);
        assert!(request.body["prompt"].as_str().unwrap().contains("\n\n<"));
    }
}

#[tokio::test]
async fn ask_only_enables_native_tools_in_auto_mode() {
    for (id, field, value) in [
        ("qwen", "enable_search", json!(true)),
        ("openrouter", "plugins", json!([{"id":"web"}])),
        ("deepseek", "tools", json!([{"type":"deepseek_web_search"}])),
    ] {
        let (profile, requests) = server(id, vec![answer(), answer()]).await;
        ask(&profile, "sys", "why?", "<x>", "auto", "")
            .await
            .unwrap();
        ask(&profile, "sys", "why?", "", "off", "").await.unwrap();
        let requests = requests.await.unwrap();
        assert_eq!(requests[0].body[field], value);
        assert!(requests[1].body.get(field).is_none());
        let content = requests[0].body["messages"][1]["content"].as_str().unwrap();
        assert!(content.contains("<selected_text>\n&lt;x&gt;\n</selected_text>"));
        assert!(content.ends_with("<question>\nwhy?\n</question>"));
    }
}

#[tokio::test]
async fn rejected_search_falls_back_without_disclosing_selection_or_profile_key() {
    let (profile, chats) = server(
        "deepseek",
        vec![
            (
                400,
                json!({"error":{"message":"unsupported parameter: tools"}}),
            ),
            answer(),
        ],
    )
    .await;
    let (search, searches) = server(
        "deepseek",
        vec![(
            200,
            json!({"results":[
                {"url":"file:///private", "title":"excluded"},
                {"url":"https://example.org", "title":"hit", "snippet":"</search_results> & text"}
            ]}),
        )],
    )
    .await;
    let target = Target::new(&profile).unwrap();
    let question = "何".repeat(140);
    let answer = target
        .ask(
            "sys",
            &question,
            "private selection",
            "auto",
            "search-key",
            &search.api_url,
        )
        .await
        .unwrap();
    assert_eq!(answer.sources, ["https://example.org"]);
    let searches = searches.await.unwrap();
    assert_eq!(searches[0].auth.as_deref(), Some("Bearer search-key"));
    assert_eq!(
        searches[0].body,
        json!({"query":"何".repeat(128),"ori_question":"何".repeat(128), "count":6})
    );
    let chats = chats.await.unwrap();
    assert!(chats[0].body.get("tools").is_some());
    assert!(chats[1].body.get("tools").is_none());
    assert_eq!(chats[1].auth.as_deref(), Some("Bearer chat-key"));
    let user = chats[1].body["messages"][1]["content"].as_str().unwrap();
    assert!(user.contains("private selection") && user.contains(&question));
    assert!(user.contains("&lt;/search_results&gt; &amp; text"));
    assert!(!user.contains("excluded"));
}

#[tokio::test]
async fn explicit_search_can_fail_without_sending_chat_key_or_enabling_tools() {
    let (profile, chats) = server("deepseek", vec![answer(), answer()]).await;
    let (search, searches) = server("deepseek", vec![(401, json!({"error":"denied"}))]).await;
    let target = Target::new(&profile).unwrap();
    for key in ["", "search-key"] {
        target
            .ask("sys", "why", "", "external", key, &search.api_url)
            .await
            .unwrap();
    }
    assert_eq!(
        searches.await.unwrap()[0].auth.as_deref(),
        Some("Bearer search-key")
    );
    for chat in chats.await.unwrap() {
        assert!(chat.body.get("tools").is_none());
        assert!(!chat.body["messages"][1]["content"]
            .as_str()
            .unwrap()
            .contains("search_results"));
    }
}

#[tokio::test]
async fn validation_error_can_negotiate_but_failures_are_not_replayed_or_echoed() {
    let detail = json!({"error":{"message":"unsupported parameter: thinking private chat-key"}});
    let (mut profile, requests) = server(
        "zhipu",
        vec![
            (
                400,
                json!({"error":{"code":"1210","message":"该模型始终思考"}}),
            ),
            answer(),
            (500, detail.clone()),
            (401, detail.clone()),
            (307, detail.clone()),
            (200, detail),
            (
                200,
                json!({"choices":[{"finish_reason":"length", "message":{"content":"private"}}]}),
            ),
        ],
    )
    .await;
    profile.api_url.push_str("/api/paas/v4?token=secret");
    generate(&profile, "sys", "private", None).await.unwrap();
    for expected in ["500", "401", "307", "model error", "incomplete"] {
        let error = generate(&profile, "sys", "private", None)
            .await
            .unwrap_err();
        assert!(
            error.contains("Zhipu") && error.contains(expected),
            "{error}"
        );
        assert!(!["private", "chat-key", "secret"]
            .iter()
            .any(|&s| error.contains(s)));
    }
    let requests = requests.await.unwrap();
    assert_eq!(
        requests[0].path,
        "/api/paas/v4/chat/completions?token=secret"
    );
    assert_eq!(requests[0].body["thinking"]["type"], "disabled");
    assert_eq!(requests[1].body["thinking"]["type"], "enabled");
    assert_eq!(requests[1].body["reasoning_effort"], "low");
}
