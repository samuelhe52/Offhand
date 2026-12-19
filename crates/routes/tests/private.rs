//! Run against an isolated private server with admission enabled. No live services.
use sayit_routes::{managed, ServerRequest, Stop};
use std::sync::Arc;
use tokio::sync::{mpsc, oneshot};

#[tokio::test]
#[ignore = "requires a local SayIt service with a working recognizer"]
async fn admission_and_transcription_across_releases() {
    let port: u16 = std::env::var("SAYIT_TRIAL_TEST_PORT")
        .unwrap()
        .parse()
        .unwrap();
    let url = format!("http://127.0.0.1:{port}");
    let status = managed::probe(&url).await.unwrap();
    assert_eq!(status["asr"], true);
    let raw = include_bytes!("../../../fixtures/zh.wav");
    let offset = raw.windows(4).position(|v| v == b"data").unwrap() + 8;
    let pcm = &raw[offset..];
    for (source, hold_ms) in [("live", Some(3050)), ("history_reprocess", None)] {
        let request = ServerRequest {
            source: source.into(),
            language: "zh".into(),
            url: url.clone(),
            device_id: "sayit-0f1e2d3c-4b5a-4968-8778-a1b2c3d4e5f6".into(),
            app_version: "0.3.0".into(),
            ..Default::default()
        };
        let (audio, rx) = mpsc::unbounded_channel();
        let (tx, stop) = oneshot::channel();
        audio
            .send(
                pcm.chunks_exact(2)
                    .map(|p| i16::from_le_bytes([p[0], p[1]]))
                    .collect(),
            )
            .unwrap();
        drop(audio);
        tx.send(Stop {
            disable_ai: true,
            hold_ms,
        })
        .ok()
        .unwrap();
        let result = managed::transcribe(request, rx, stop, Arc::new(|_| {}))
            .await
            .unwrap();
        assert!(
            result.raw.contains("识别") || result.raw.contains("语音"),
            "{}",
            result.raw
        );
        assert_ne!(result.ai_status, "applied");
    }
}
