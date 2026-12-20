use super::*;
use crate::Context;
use std::{
    future::Future,
    sync::{Arc, Mutex},
};
use tokio::{net::TcpListener, sync::mpsc};
use tokio_tungstenite::{
    accept_hdr_async,
    tungstenite::handshake::server::{Request, Response},
};

type Peer = WebSocketStream<TcpStream>;

async fn fixture() -> (TcpListener, ServerRequest) {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let request = ServerRequest {
        url: format!("http://{}/private/", listener.local_addr().unwrap()),
        device_id: "sayit-6778c27a-bb81-445a-8789-bcc2265d0e98".into(),
        app_version: "0.3.0".into(),
        source: "live".into(),
        language: "auto".into(),
        hotwords: vec!["SayIt".into()],
        prompt: "private instruction".into(),
        context: Some(Context {
            before: "private before".into(),
            selection: "private selection".into(),
            after: "private after".into(),
        }),
        app: "private app".into(),
        process: "private process".into(),
        title: "private title".into(),
        ..Default::default()
    };
    (listener, request)
}

async fn accept(listener: TcpListener) -> Peer {
    let (tcp, _) = listener.accept().await.unwrap();
    accept_hdr_async(tcp, |request: &Request, response: Response| {
        assert_eq!(request.uri(), "/private/ws/transcribe");
        assert!(!request.headers().contains_key("authorization"));
        Ok(response)
    })
    .await
    .unwrap()
}

async fn send_json(ws: &mut Peer, msg: Value) {
    ws.send(Message::Text(msg.to_string())).await.unwrap();
}

async fn next(ws: &mut Peer) -> Message {
    ws.next().await.unwrap().unwrap()
}

async fn read_json(ws: &mut Peer) -> Value {
    serde_json::from_str(next(ws).await.to_text().unwrap()).unwrap()
}

async fn ready(listener: TcpListener, llm: bool, context: bool) -> Peer {
    let mut ws = accept(listener).await;
    send_json(&mut ws, json!({"type":"ready", "client":"desktop", "asr":true,"llm":llm,"capabilities":{"text_context":context}})).await;
    ws
}

async fn run<T>(client: impl Future<Output = T>, server: impl Future<Output = ()>) -> T {
    timeout(Duration::from_secs(3), async {
        tokio::join!(client, server).0
    })
    .await
    .expect("loopback stalled")
}

#[test]
fn address_preserves_proxy_and_rejects_credentials_and_demo() {
    assert_eq!(
        http_base(" wss://[::1]:9443/voice/v1/ws/transcribe/ ").unwrap(),
        "https://[::1]:9443/voice/v1"
    );
    assert_eq!(
        http_base("ws://example.org/proxy%20name///").unwrap(),
        "http://example.org/proxy%20name"
    );
    for bad in [
        "",
        "http:/bad",
        "file:///bad",
        "https://user:secret@example.org",
        "https://example.org?client=web_demo",
        "wss://example.org#secret",
        "https:///oops",
        "http://example.org\\private",
    ] {
        let error = http_base(bad).unwrap_err();
        assert!(!error.contains("secret"));
    }
}

#[tokio::test]
async fn probe_reports_only_safe_desktop_readiness() {
    let (listener, request) = fixture().await;
    let report = run(probe(&request.url), async {
        let mut peer = accept(listener).await;
        send_json(
            &mut peer,
            json!({"type":"ready", "asr":false, "llm":true,"revision":4,
            "capabilities":{"text_context":true,"secret":"not public"},"debug":"not public"}),
        )
        .await;
    })
    .await
    .unwrap();
    assert_eq!(
        report,
        json!({"asr":false, "llm":true,"revision":4,"capabilities":{"text_context":true}})
    );
}

#[tokio::test]
async fn live_delivers_pcm_before_release_then_tail_and_one_way_veto() {
    let (listener, request) = fixture().await;
    let (tx, rx) = mpsc::unbounded_channel();
    let (release, stop) = oneshot::channel();
    let captions = Arc::new(Mutex::new(Vec::new()));
    let sink = captions.clone();
    let client = transcribe(
        request,
        rx,
        stop,
        Arc::new(move |s| sink.lock().unwrap().push(s)),
    );
    let result = run(client, async {
        let mut peer = ready(listener, true, true).await;
        let start = read_json(&mut peer).await;
        assert_eq!(start["cmd"], "start");
        assert_eq!(start["source"], "live");
        assert_eq!(start["client_meta"], json!({"device_id":"sayit-6778c27a-bb81-445a-8789-bcc2265d0e98", "client_version":"0.3.0"}));
        assert_eq!(start["hotwords"], json!(["SayIt"]));
        assert!(start.get("language").is_none());
        assert_eq!(start["system_prompt"], "private instruction");
        assert_eq!(start["text_context"]["selected_text"], "private selection");
        assert!(!start.to_string().contains("private title"));
        assert_eq!(start["disable_ai"], false);
        tx.send(vec![-2; BATCH-1]).unwrap();
        tx.send(vec![-2, 0x1234, -32768]).unwrap();
        assert_eq!(next(&mut peer).await, Message::Binary([254, 255].repeat(BATCH)));
        drop(tx);
        release.send(Stop { disable_ai:true, hold_ms:Some(1357) }).ok().unwrap();
        assert_eq!(next(&mut peer).await, Message::Binary(vec![0x34, 0x12, 0, 0x80]));
        assert_eq!(read_json(&mut peer).await, json!({"cmd":"stop","disable_ai":true,"usage_meta":{"ptt_hold_ms":1357}}));
        for _ in 0..2 { send_json(&mut peer, json!({"type":"asr", "text":"heard"})).await; }
        send_json(&mut peer, json!({"type":"final", "asr_text":"heard", "llm_text":"ignore", "ai_status":"applied", "context_applied":true, "asr_engine":"firered", "asr_model":"FireRedASR2-AED-TensorRT", "asr_ms":42})).await;
        send_json(&mut peer, json!({"type":"final", "asr_text":"duplicate"})).await;
        send_json(&mut peer, json!({"type":"done"})).await;
    }).await.unwrap();
    assert_eq!(result.raw, "heard");
    assert_eq!(result.cleaned, "heard");
    assert_eq!(result.ai_status, "skipped");
    assert!(!result.context_applied);
    assert_eq!(result.engine, "firered");
    assert_eq!(result.model, "FireRedASR2-AED-TensorRT");
    assert_eq!(result.asr_ms, 42);
    assert_eq!(captions.lock().unwrap().as_slice(), ["heard"]);
}

#[tokio::test]
async fn history_asr_only_withholds_editor_and_never_reenables_cleanup() {
    for (custom, llm, capability) in [
        (true, true, true),
        (false, false, true),
        (false, true, false),
    ] {
        let (listener, mut request) = fixture().await;
        request.source = "history_reprocess".into();
        request.disable_ai = custom;
        request.language = "zh".into();
        let (tx, rx) = mpsc::unbounded_channel();
        let (release, stop) = oneshot::channel();
        tx.send(vec![1; 6401]).unwrap();
        drop(tx);
        release
            .send(Stop {
                disable_ai: false,
                hold_ms: None,
            })
            .ok()
            .unwrap();
        let result = run(transcribe(request, rx, stop, Arc::new(|_| {})), async {
            let mut peer = ready(listener, llm, capability).await;
            let start = read_json(&mut peer).await;
            assert_eq!(start["language"],"zh");
            assert_eq!(start["source"], "history_reprocess");
            assert_eq!(start["disable_ai"], true);
            assert!(!start.to_string().contains("private"));
            for count in [3200,3200,1] { assert_eq!(next(&mut peer).await, Message::Binary([1,0].repeat(count))); }
            assert_eq!(read_json(&mut peer).await, json!({"cmd":"stop","disable_ai":true}));
            send_json(&mut peer, json!({"type":"final","asr_text":"original","llm_text":"wrong","llm_debug":{"provider":"server"}})).await;
        }).await.unwrap();
        assert_eq!(result.cleaned, "original");
        assert_eq!(result.ai_available, llm);
        assert_eq!(
            result.ai_status,
            if custom { "skipped" } else { "unavailable" }
        );
    }
}

#[tokio::test]
async fn live_without_hold_or_release_never_commits_audio() {
    for cancel in [false, true] {
        let (listener, request) = fixture().await;
        let (tx, rx) = mpsc::unbounded_channel();
        let (release, stop) = oneshot::channel();
        let result = run(transcribe(request, rx, stop, Arc::new(|_| {})), async {
            let mut peer = ready(listener, true, true).await;
            assert_eq!(read_json(&mut peer).await["cmd"], "start");
            if cancel {
                drop(release); // The microphone is still open.
            } else {
                tx.send(vec![1; 16]).unwrap();
                drop(tx);
                release
                    .send(Stop {
                        disable_ai: false,
                        hold_ms: None,
                    })
                    .ok()
                    .unwrap();
                assert_eq!(next(&mut peer).await, Message::Binary([1, 0].repeat(16)));
            }
            assert!(!matches!(peer.next().await, Some(Ok(Message::Text(_)))));
        })
        .await
        .err()
        .unwrap();
        assert!(result.contains(if cancel { "canceled" } else { "hold" }));
    }
}

#[tokio::test]
async fn server_rejection_and_disconnect_interrupt_an_open_microphone() {
    for quota in [false, true] {
        let (listener, request) = fixture().await;
        let (_tx, rx) = mpsc::unbounded_channel();
        let (_release, stop) = oneshot::channel();
        let error = run(transcribe(request, rx, stop, Arc::new(|_| {})), async {
            let mut peer = ready(listener, true, true).await;
            assert_eq!(read_json(&mut peer).await["cmd"], "start");
            if quota {
                send_json(
                    &mut peer,
                    json!({"type":"error","code":"quota","message":"private"}),
                )
                .await;
            }
        })
        .await
        .err()
        .unwrap();
        assert!(!error.contains("private"));
        assert!(error.contains(if quota { "quota" } else { "disconnected" }));
    }
}

#[tokio::test]
async fn selected_edit_requires_verified_context_and_cleanup_evidence() {
    for (debug, applied, expected) in [
        (json!({"provider":"openai"}), true, "applied"),
        (json!({"provider":"openai"}), false, "failed"),
        (json!({"error":"private error"}), true, "failed"),
        (json!({}), true, "unavailable"),
    ] {
        let (listener, mut request) = fixture().await;
        request.source = "history_reprocess".into();
        let (tx, rx) = mpsc::unbounded_channel();
        let (release, stop) = oneshot::channel();
        tx.send(vec![2; 6400]).unwrap();
        drop(tx);
        release
            .send(Stop {
                disable_ai: false,
                hold_ms: None,
            })
            .ok()
            .unwrap();
        let result = run(transcribe(request, rx, stop, Arc::new(|_| {})), async {
            let mut peer = ready(listener,true,true).await;
            assert_eq!(read_json(&mut peer).await["disable_ai"], false);
            for _ in 0..2 { assert!(next(&mut peer).await.is_binary()); }
            assert_eq!(read_json(&mut peer).await["disable_ai"], false);
            send_json(&mut peer,json!({"type":"final", "asr_text":"command", "llm_text":"replacement", "context_applied":applied, "llm_ms":0,"llm_debug":debug})).await;
        }).await.unwrap();
        assert_eq!(result.ai_status, expected);
        assert_eq!(result.context_applied, expected == "applied");
        assert_eq!(
            result.cleaned,
            if expected == "applied" {
                "replacement"
            } else {
                "command"
            }
        );
        assert!(!result.ai_provider.contains("private"));
    }
}

#[tokio::test]
async fn deferred_cleanup_keeps_the_prompt_private_until_an_enabled_stop() {
    for (supported, enabled) in [(true, true), (true, false), (false, false)] {
        let (listener, mut request) = fixture().await;
        request.disable_ai = true;
        request.context = None;
        let (tx, rx) = mpsc::unbounded_channel();
        let (release, stop) = oneshot::channel();
        let (ack, mut ready) = oneshot::channel();
        let client = transcribe_live(request, rx, stop, Arc::new(|_| {}), Some(ack));
        let result = run(client, async {
            let mut peer = accept(listener).await;
            send_json(&mut peer, json!({"type":"ready","asr":true,"llm":true,"capabilities":{"deferred_cleanup":supported}})).await;
            let start = read_json(&mut peer).await;
            assert!(!start.to_string().contains("private"));
            assert_eq!(start["disable_ai"], !supported);
            assert_eq!(start["defer_cleanup"] == true, supported);
            assert_eq!(ready.try_recv().is_ok(), supported);
            tx.send(vec![1; 8000]).unwrap();
            drop(tx);
            release.send(Stop {disable_ai: !enabled, hold_ms: Some(500)}).ok().unwrap();
            for _ in 0..3 {
                assert!(next(&mut peer).await.is_binary());
            }
            let stop = read_json(&mut peer).await;
            assert_eq!(stop["disable_ai"], !enabled);
            assert_eq!(stop["system_prompt"].as_str(), enabled.then_some("private instruction"));
            send_json(&mut peer, json!({"type":"final","asr_text":"raw","llm_text":"clean","ai_status":"applied"})).await;
        }).await.unwrap();
        assert_eq!(result.cleaned, if enabled { "clean" } else { "raw" });
    }
}
