use super::{
    doubao, exchange,
    reply::{Change, Event, State},
    setup,
    upload::Encoder,
    Input, Protocol,
};
use crate::{catalog, Captions, Cloud, Profile};
use base64::{engine::general_purpose::STANDARD, Engine};
use futures_util::{SinkExt, StreamExt};
use serde_json::{json, Value};
use std::{sync::Arc, time::Duration};
use tokio::{
    io::{duplex, DuplexStream},
    sync::mpsc::unbounded_channel,
    time::timeout,
};
use tokio_tungstenite::{
    tungstenite::{protocol::Role, Message},
    WebSocketStream,
};
use uuid::Uuid;

fn cloud(route: &str) -> Cloud {
    let model = *catalog::models().iter().find(|m| m.route == route).unwrap();
    let profile = Profile {
        api_url: "https://stale.invalid".into(),
        api_key: "key&extra=1".into(),
        ..Default::default()
    };
    Cloud {
        model,
        profile,
        language: "ur".into(),
        words: vec![" hello ".into(), "hello".into(), "a&b".into()],
    }
}

fn event(data: Value) -> Event {
    Event { data, last: false }
}

#[test]
fn query_parameters_cannot_change_destination_or_authentication() {
    let gemini = cloud("gemini_live_transcribe");
    let request = setup::request(&gemini, Protocol::Gemini).unwrap();
    assert_eq!(
        request.uri().host(),
        Some("generativelanguage.googleapis.com")
    );
    assert_eq!(request.uri().query(), Some("key=key%26extra%3D1"));
    assert!(!request.headers().contains_key("authorization"));
    let xai = setup::request(&cloud("xai_stt"), Protocol::Xai).unwrap();
    let query = xai.uri().query().unwrap();
    assert!(query.ends_with("language=ur&keyterm=hello&keyterm=a%26b"));
    let mut qwen = cloud("qwen_realtime");
    qwen.profile.workspace_id = "untrusted.invalid/path?".into();
    assert!(setup::request(&qwen, Protocol::Qwen { vad: true }).is_err());
}

#[test]
fn doubao_ignores_credentials_of_inactive_console() {
    let mut profile = cloud("doubao_v2").profile;
    profile.app_id = "old-account".into();
    profile.console = "new".into();
    let new = doubao::request(&profile, "bigmodel", "resource").unwrap();
    assert!(!new.headers().contains_key("x-api-app-key"));
    assert!(!new.headers().contains_key("x-api-access-key"));
    assert_eq!(new.headers()["x-api-key"], profile.api_key.as_str());
    profile.console = "legacy".into();
    let legacy = doubao::request(&profile, "bigmodel", "resource").unwrap();
    assert!(!legacy.headers().contains_key("x-api-key"));
    assert_eq!(legacy.headers()["x-api-app-key"], "old-account");
    assert_eq!(
        legacy.headers()["x-api-access-key"],
        profile.api_key.as_str()
    );
}

#[test]
fn doubao_negative_sequence_and_truncated_payload() {
    let payload = br#"{"result":{"text":"final"}}"#;
    let mut data = doubao::audio(payload, true).unwrap().into_data();
    assert_eq!(data[1], 0x22);
    data[1] = 0x93;
    data[2] = 0x11;
    data.splice(4..4, (-3i32).to_be_bytes());
    let (value, last) = doubao::decode(&data).unwrap();
    assert!(last);
    assert_eq!(value["result"]["text"], "final");
    data.pop();
    assert!(doubao::decode(&data).is_err());
}

#[test]
fn openai_interpolation_and_keywords_survive_packet_boundaries() {
    let mut encoder = Encoder::default();
    let mut samples = Vec::new();
    for block in [&[0i16, 300][..], &[-300, 600, 0][..]] {
        let frame = encoder.audio(Protocol::OpenAi, block).unwrap();
        let body: Value = serde_json::from_str(frame.to_text().unwrap()).unwrap();
        let bytes = STANDARD.decode(body["audio"].as_str().unwrap()).unwrap();
        samples.extend(
            bytes
                .as_chunks::<2>()
                .0
                .iter()
                .map(|b| i16::from_le_bytes([b[0], b[1]])),
        );
    }
    assert_eq!(samples, [0, 200, 100, -300, 300, 400, 0]);
    let mut openai = cloud("openai_live_transcribe");
    openai
        .words
        .extend(["HELLO".into(), "<invalid>".into(), "two\nlines".into()]);
    let config = setup::configuration(&openai, Protocol::OpenAi).unwrap();
    let transcribe = &config["session"]["audio"]["input"]["transcription"];
    assert_eq!(transcribe["keywords"], json!(["hello", "a&b"]));
    assert_eq!(transcribe["language"], "ur");
}

#[test]
fn gemini_delayed_first_segment_boundary_cannot_commit_the_recording() {
    let mut state = State::default();
    // The second segment is already on the wire, but none of its interim
    // text has arrived when the first generation's completion crosses EOF.
    let first = event(json!({"serverContent":{"inputTranscription":{"text":"First."}}}));
    let late = event(json!({"serverContent":{"generationComplete":true}}));
    let result = state
        .apply(Protocol::Gemini, first, false)
        .and_then(|_| state.apply(Protocol::Gemini, late, true));
    assert!(
        result.is_err(),
        "Ambiguous turn must use full-clip fallback: {result:?}"
    );
}

#[tokio::test]
async fn gemini_recording_is_one_client_delimited_activity() {
    let config = setup::configuration(&cloud("gemini_live_transcribe"), Protocol::Gemini).unwrap();
    let manual =
        config["setup"]["realtimeInputConfig"]["automaticActivityDetection"]["disabled"] == true;
    let (client, mut server) = sockets().await;
    let (tx, rx) = unbounded_channel();
    tx.send(vec![123; 1600]).unwrap();
    tx.send(vec![0; 16000]).unwrap();
    tx.send(vec![456; 71]).unwrap();
    drop(tx);
    let service = async move {
        let mut active = false;
        let mut samples = 0;
        loop {
            let frame = server.next().await.unwrap().unwrap();
            let body: Value = serde_json::from_str(frame.to_text().unwrap()).unwrap();
            let input = &body["realtimeInput"];
            if input["activityStart"].is_object() {
                assert!(!active && samples == 0);
                active = true;
            } else if let Some(audio) = input["audio"]["data"].as_str() {
                samples += STANDARD.decode(audio).unwrap().len() / 2;
            } else {
                // Automatic VAD has a pending completion for the speech
                // before the pause. Only a single explicit activity avoids it.
                let complete =
                    manual && active && input["activityEnd"].is_object() && samples == 17671;
                let text = if complete { "First. Second." } else { "First." };
                let final_text = json!({"serverContent":{"inputTranscription":{"text":text}}});
                server
                    .send(Message::text(final_text.to_string()))
                    .await
                    .unwrap();
                server
                    .send(Message::text(
                        r#"{"serverContent":{"generationComplete":true}}"#,
                    ))
                    .await
                    .unwrap();
                break;
            }
        }
    };
    let receive = exchange(client, Protocol::Gemini, Input::Live(rx), None, true);
    let ((), result) = timeout(Duration::from_secs(2), async {
        tokio::join!(service, receive)
    })
    .await
    .unwrap();
    assert_eq!(result.unwrap(), "First. Second.");
}

#[test]
fn gemini_interims_are_replaced_until_the_manual_turn_is_confirmed() {
    let mut state = State::default();
    let mut apply = |content: Value, finishing| {
        state.apply(
            Protocol::Gemini,
            event(json!({"serverContent":content})),
            finishing,
        )
    };
    assert_eq!(
        apply(
            json!({"interimInputTranscription":{"text":"First. "}}),
            false
        )
        .unwrap(),
        Change::Caption
    );
    apply(
        json!({"interimInputTranscription":{"text":"First. Sec"}}),
        false,
    )
    .unwrap();
    apply(
        json!({"interimInputTranscription":{"text":"First. Second"}}),
        true,
    )
    .unwrap();
    assert_eq!(
        apply(
            json!({"input_transcription":{"text":"First. Second!"}, "turn_complete":true}),
            true
        )
        .unwrap(),
        Change::Done
    );
    assert_eq!(state.finish(), "First. Second!");
}

#[test]
fn qwen_sentence_revisions_and_manual_commit_are_distinct() {
    let mut state = State::default();
    let vad = Protocol::Qwen { vad: true };
    let done = |text: &str| {
        event(
            json!({"type":"conversation.item.input_audio_transcription.completed", "transcript":text}),
        )
    };
    assert_eq!(
        state.apply(vad, done("你好"), false).unwrap(),
        Change::Caption
    );
    state.apply(vad, event(json!({"type":"conversation.item.input_audio_transcription.text","text":"世","stash":"间"})), false).unwrap();
    assert_eq!(state.text, "你好世间");
    assert_eq!(
        state.apply(vad, done("世界"), true).unwrap(),
        Change::Caption
    );
    assert_eq!(
        state
            .apply(vad, event(json!({"type":"session.finished"})), true)
            .unwrap(),
        Change::Done
    );
    assert_eq!(state.finish(), "你好，世界");
    assert_eq!(
        State::default()
            .apply(Protocol::Qwen { vad: false }, done("你好"), true)
            .unwrap(),
        Change::Done
    );
}

#[test]
fn duplex_captions_replace_current_sentence_without_repeating_previous_ones() {
    let mut state = State::default();
    let protocol = Protocol::Duplex(Uuid::new_v4());
    for (text, end) in [("A.", true), ("b", false), ("B.", true)] {
        let value = json!({"header":{"event":"result-generated"}, "payload":{"output":{"sentence":{"text":text, "sentence_end":end}}}});
        state.apply(protocol, event(value), false).unwrap();
    }
    assert_eq!(state.text, "A.B.");
}

#[test]
fn omni_keeps_saved_instruction_and_requires_completed_response() {
    let mut omni = cloud("qwen_omni");
    omni.profile.omni_prompt = "  Keep this exactly.\n".into();
    let config = setup::configuration(&omni, Protocol::Omni).unwrap();
    assert!(config["session"]["instructions"]
        .as_str()
        .unwrap()
        .starts_with(&omni.profile.omni_prompt));
    let mut state = State::default();
    let done = event(json!({"type":"response.text.done","text":"unfinished"}));
    assert_eq!(
        state.apply(Protocol::Omni, done, true).unwrap(),
        Change::Ignore
    );
    let failed = event(json!({"type":"response.done","response":{"status":"failed"}}));
    assert!(state.apply(Protocol::Omni, failed, true).is_err());
}

async fn sockets() -> (WebSocketStream<DuplexStream>, WebSocketStream<DuplexStream>) {
    let (client, server) = duplex(8192);
    tokio::join!(
        WebSocketStream::from_raw_socket(client, Role::Client, None),
        WebSocketStream::from_raw_socket(server, Role::Server, None)
    )
}

#[tokio::test]
async fn caption_arrives_before_audio_closes_and_only_done_is_final() {
    let (client, mut server) = sockets().await;
    let (tx, rx) = unbounded_channel();
    let (captions, mut display) = unbounded_channel();
    let emit: Captions = Arc::new(move |text| captions.send(text).unwrap());
    let send = async move {
        tx.send(vec![1; 1600]).unwrap();
        let audio = server.next().await.unwrap().unwrap();
        assert!(audio.is_binary());
        assert_eq!(audio.len(), 3200);
        for (reply, expected) in [
            (
                json!({"type":"transcript.partial", "text":"Hello", "is_final":true}),
                "Hello",
            ),
            (
                json!({"type":"transcript.partial", "text":"world"}),
                "Hello world",
            ),
            (
                json!({"type":"transcript.partial", "text":"Hello there.", "speech_final":true}),
                "Hello there.",
            ),
        ] {
            server.send(Message::text(reply.to_string())).await.unwrap();
            assert_eq!(display.recv().await.unwrap(), expected);
        }
        drop(tx);
        let end = server.next().await.unwrap().unwrap();
        assert_eq!(end.to_text().unwrap(), r#"{"type":"audio.done"}"#);
        server
            .send(Message::text(
                r#"{"type":"transcript.done","text":"Hello, there!"}"#,
            ))
            .await
            .unwrap();
    };
    let receive = exchange(client, Protocol::Xai, Input::Live(rx), Some(&emit), true);
    let ((), result) = timeout(Duration::from_secs(2), async {
        tokio::join!(send, receive)
    })
    .await
    .unwrap();
    assert_eq!(result.unwrap(), "Hello, there!");
}

#[tokio::test]
async fn socket_loss_interrupts_open_input_and_never_returns_partial_text() {
    let (client, mut server) = sockets().await;
    let (tx, rx) = unbounded_channel();
    server
        .send(Message::text(
            r#"{"type":"conversation.item.input_audio_transcription.delta","delta":"private"}"#,
        ))
        .await
        .unwrap();
    drop(server);
    let op = exchange(client, Protocol::OpenAi, Input::Live(rx), None, true);
    let error = timeout(Duration::from_secs(2), op)
        .await
        .unwrap()
        .unwrap_err();
    assert!(!error.contains("private"));
    drop(tx);
}
