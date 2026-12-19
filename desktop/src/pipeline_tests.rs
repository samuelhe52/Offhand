use super::*;
use crate::{
    models::Models,
    store::{read_pcm, Store},
};
use std::{
    io::{BufRead, BufReader, Read, Write},
    net::TcpListener,
    sync::mpsc,
    thread,
    time::Duration,
};

fn endpoint(listener: TcpListener, stop: mpsc::Receiver<()>) -> Vec<Value> {
    listener.set_nonblocking(true).unwrap();
    let mut requests = vec![];
    while requests.len() < 3 {
        let (mut socket, _) = match listener.accept() {
            Ok(connection) => connection,
            Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                // The test owns the listener lifetime, including time spent in CPU inference.
                if stop.recv_timeout(Duration::from_millis(5))
                    == Err(mpsc::RecvTimeoutError::Timeout)
                {
                    continue;
                }
                break;
            }
            Err(e) => panic!("accept: {e}"),
        };
        // Darwin inherits the listener's nonblocking flag. Only accept should
        // poll; the client may not have written its headers yet.
        socket.set_nonblocking(false).unwrap();
        socket
            .set_read_timeout(Some(Duration::from_secs(3)))
            .unwrap();
        let mut read = BufReader::new(&socket);
        let mut header = String::new();
        let mut len = 0;
        loop {
            header.clear();
            assert!(read.read_line(&mut header).unwrap() > 0);
            if header == "\r\n" {
                break;
            }
            if header.starts_with("POST ") {
                assert_eq!(header, "POST /v1/chat/completions HTTP/1.1\r\n")
            }
            if let Some(s) = header.to_lowercase().strip_prefix("content-length:") {
                len = s.trim().parse().unwrap()
            }
        }
        let mut body = vec![0; len];
        read.read_exact(&mut body).unwrap();
        requests.push(serde_json::from_slice(&body).unwrap());
        let response = if requests.len() == 1 {
            r#"{"choices":[{"message":{"content":"Tuesday"}}]}"#
        } else if requests.len() == 2 {
            r#"{"choices":[{"message":{"content":"Private answer"}}]}"#
        } else {
            r#"{"choices":[]}"#
        };
        write!(socket,"HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Type: application/json\r\nContent-Length: {}\r\n\r\n{}",response.len(),response).unwrap();
    }
    requests
}

#[test]
#[ignore = "real offline SenseVoice weights and loopback HTTP"]
fn cleaned_text_falls_back_to_raw_and_only_speech_can_authorize_a_request() {
    let dir = tempfile::tempdir().unwrap();
    let core = Core {
        store: Store::open(dir.path()).unwrap(),
        models: Models::new(std::env::var_os("SAYIT_TEST_MODELS").unwrap().into()).unwrap(),
        engine: sayit_speech::Engine::new(),
    };
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let addr = listener.local_addr().unwrap();
    let (stop, stopped) = mpsc::channel();
    let worker = thread::spawn(move || endpoint(listener, stopped));
    let mut prefs = Preferences {
        ai_enabled: true,
        accelerator: "cpu".into(),
        ..Default::default()
    };
    prefs.extra.insert("cloudAi.profiles".into(),json!([{"id":"one","provider":"openai_compat","apiUrl":format!("http://{addr}/v1"),"apiKey":"fixture-only","model":"cleanup"}]));
    prefs
        .extra
        .insert("cloudAi.activeProfileId".into(), json!("one"));
    let samples = read_pcm(include_bytes!("../../fixtures/zh.wav")).unwrap();
    let run = |p: &Preferences, pcm: Vec<i16>| {
        let session = Session::new(&core, p, Plan::new(p, "dictate", None), None).unwrap();
        let record = Record::new(p, pcm.len(), "dictate");
        Job {
            prefs: Arc::new(p.clone()),
            samples: pcm,
            record,
            cancel: CancellationToken::new(),
            lease: Some(core.engine.hold()),
            session,
            hold_ms: None,
        }
        .run_until(&core, None)
        .unwrap()
    };
    prefs.ai_min_duration_sec = 3.;
    let mut padded = vec![0; 160000];
    padded.extend_from_slice(&samples);
    padded.resize(320000, 0);
    let short = run(&prefs, padded);
    assert!(!short.text.is_empty());
    assert_eq!(short.record.meta["aiReason"], "speech_below_min");
    assert_eq!(short.record.duration_sec, 20.);
    prefs.ai_min_duration_sec = 1.;
    let success = run(&prefs, samples.clone());
    assert_eq!(success.text, "Tuesday");
    assert_eq!(success.record.llm_text, "Tuesday");
    assert_ne!(success.record.asr_text, success.text);
    assert_eq!(
        success.record.meta["speechMs"],
        short.record.meta["speechMs"]
    );
    // A turn which has used up its writing budget must still deliver the decoded text.
    let timed = Job {
        prefs: Arc::new(prefs.clone()),
        samples: samples.clone(),
        record: success.record.clone(),
        cancel: CancellationToken::new(),
        lease: Some(core.engine.hold()),
        session: Session::new(&core, &prefs, Plan::new(&prefs, "dictate", None), None).unwrap(),
        hold_ms: Some(3000),
    }
    .run_until(&core, Some(&TurnClock::new(Duration::ZERO)))
    .unwrap();
    assert_eq!(timed.record.meta["aiStatus"], "failed");
    assert_eq!(timed.text, short.text);
    let answer = Job {
        prefs: Arc::new(prefs.clone()),
        samples: samples.clone(),
        record: Record::new(&prefs, samples.len(), "ask"),
        cancel: CancellationToken::new(),
        lease: Some(core.engine.hold()),
        session: Session::new(&core, &prefs, Plan::new(&prefs, "ask", None), None).unwrap(),
        hold_ms: Some(3000),
    }
    .run_until(&core, None)
    .unwrap();
    assert_eq!(answer.text, "Private answer");
    assert_eq!(answer.record.asr_text, success.record.asr_text);
    assert_eq!(answer.record.llm_text, "");
    assert_eq!(
        answer.record.char_count,
        answer.record.asr_text.chars().count()
    );
    let failed = retry(
        &core,
        prefs,
        Some(core.engine.hold()),
        success.record.clone(),
        samples,
    )
    .unwrap();
    assert_eq!(failed.meta["aiStatus"], "failed");
    assert_eq!(failed.asr_text, success.record.asr_text);
    assert_ne!(failed.llm_text, "Tuesday");
    drop(stop);
    let requests = worker.join().unwrap();
    assert_eq!(requests.len(), 3);
    for body in requests {
        assert_eq!(body["model"], "cleanup");
        let user = body["messages"][1]["content"].as_str().unwrap();
        assert!(user.contains(&failed.asr_text));
        assert!(!user.contains("text_context"));
        assert!(!body.to_string().contains("audio"));
        assert!(body.to_string().len() < 12000)
    }
}
