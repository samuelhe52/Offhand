use super::*;
use crate::preferences::Preferences;
use correction::{Action, Prepared, Preview, Request};
use export::Format;
use std::fs;
use tempfile::{tempdir, TempDir};

fn profile() -> (TempDir, Store) {
    let dir = tempdir().unwrap();
    let store = Store::open(dir.path()).unwrap();
    (dir, store)
}

fn add(store: &Store, text: &str) -> Record {
    let prefs = Preferences {
        work_mode: "server".into(),
        ..Preferences::default()
    };
    let mut record = Record::new(&prefs, 16000, "dictate");
    record.timestamp = 1_720_000_000_000;
    record.asr_text = text.into();
    record.status = "done".into();
    record.char_count = text.chars().count();
    record.meta.insert("appName".into(), json!("Notes"));
    record.meta.insert("presetId".into(), json!("intent"));
    store.begin(&prefs, &mut record, &[7; 16000]).unwrap();
    record
}

#[test]
fn literal_search_paginates_matches_and_editing_updates_statistics() {
    let (_dir, store) = profile();
    let first = add(&store, "Café %_ 一");
    let second = add(&store, "Café %_ 二");
    let other = add(&store, "Café wildcards");
    for item in [&first, &second] {
        edit(
            &store,
            &item.id,
            Patch {
                favorite: Some(true),
                ..Patch::default()
            },
        )
        .unwrap();
    }
    let db = reader(&store).unwrap();
    let query = Filter::new(Some("É %_".into()), Some(true));
    let mut ids = Vec::new();
    for offset in 0..2 {
        query
            .visit(&db, Some(1), offset, |r| {
                ids.push(r.id);
                Ok(())
            })
            .unwrap();
    }
    assert_eq!(ids, [second.id.clone(), first.id.clone()]);
    edit(
        &store,
        &first.id,
        Patch {
            llm_text: Some("你好".into()),
            ..Patch::default()
        },
    )
    .unwrap();
    let (_, saved) = load(&db, &first.id).unwrap();
    assert!(saved.favorite && saved.meta["manualEditedAt"].as_i64().unwrap() > 0);
    assert_eq!(saved.asr_text, first.asr_text);
    assert_eq!(saved.char_count, 2);
    edit(
        &store,
        &second.id,
        Patch {
            llm_text: Some(String::new()),
            ..Patch::default()
        },
    )
    .unwrap();
    remove(&store, &other.id).unwrap();
    let stats = totals(&db, None).unwrap();
    assert_eq!((stats.count, stats.characters, stats.longest), (2, 2, 1.0));
    assert_eq!(stats.seconds, 1.0);
    assert_eq!((stats.transcripts, stats.active_days), (1, 1));
    assert_eq!(stats.hours.iter().sum::<u64>(), 2);
    assert_eq!(
        (
            stats.apps["Notes"],
            stats.modes["server"],
            stats.presets["intent"]
        ),
        (2, 2, 2)
    );
    assert_eq!(totals(&db, Some(first.timestamp + 1)).unwrap().count, 0);
    assert!(store.recording(&other.id).is_err());
}

#[test]
fn usage_counts_failed_attempts_but_not_their_duration_as_dictation() {
    let (_dir, store) = profile();
    let first = add(&store, "hello");
    let mut failed = Record {
        id: "failure".into(),
        timestamp: first.timestamp + 2 * 86_400_000,
        status: "failed".into(),
        work_mode: "local".into(),
        duration_sec: 50.0,
        ..Record::default()
    };
    failed.meta.insert("appName".into(), json!("Mail"));
    failed.meta.insert("presetName".into(), json!("Memo"));
    store.begin(&Preferences::default(), &mut failed, &[1; 8000]).unwrap();
    let db = reader(&store).unwrap();
    let all = totals(&db, None).unwrap();
    assert_eq!((all.count, all.characters, all.seconds, all.longest), (2, 5, 1.0, 1.0));
    assert_eq!((all.first, all.last), (first.timestamp, failed.timestamp));
    assert_eq!((all.transcripts, all.active_days), (1, 2));
    let recent = totals(&db, Some(failed.timestamp)).unwrap();
    assert_eq!((recent.count, recent.characters, recent.seconds, recent.longest), (1, 0, 0.0, 0.0));
    assert_eq!(recent.hours.iter().sum::<u64>(), 1);
    assert_eq!((recent.transcripts, recent.active_days), (0, 1));
    assert_eq!((recent.apps["Mail"], recent.modes["local"], recent.presets["Memo"]), (1, 1, 1));
    assert!(!recent.apps.contains_key("Notes"));
}

#[test]
fn retry_cannot_overwrite_an_edit_or_recreate_a_deleted_entry() {
    let (_dir, store) = profile();
    let item = add(&store, "first");
    assert!(retry(&store, &item.id, |mut r, pcm| {
        assert_eq!(pcm, [7; 16000]);
        edit(
            &store,
            &item.id,
            Patch {
                llm_text: Some("mine".into()),
                ..Patch::default()
            },
        )?;
        r.llm_text = "late".into();
        Ok(r)
    })
    .is_err());
    assert!(retry(&store, &item.id, |mut r, _| {
        r.id = "wrong".into();
        Ok(r)
    })
    .is_err());
    assert!(retry(&store, &item.id, |_, _| Err("disconnected".into())).is_err());
    assert_eq!(load(&store.lock(), &item.id).unwrap().1.llm_text, "mine");
    retry(&store, &item.id, |mut r, _| {
        r.llm_text = "recognized".into();
        Ok(r)
    })
    .unwrap();
    let (_, saved) = load(&store.lock(), &item.id).unwrap();
    assert_eq!(saved.llm_text, "recognized");
    assert!(!saved.meta.contains_key("manualEditedAt"));
    assert!(retry(&store, &item.id, |r, _| {
        remove(&store, &r.id)?;
        Ok(r)
    })
    .is_err());
    assert!(store.list(1, 0).unwrap().is_empty());
}

#[test]
fn exports_use_the_visible_filter_escape_csv_and_preserve_a_previous_save() {
    let (dir, store) = profile();
    let item = add(&store, "=中文,\"test\"\nline");
    add(&store, "中文 but not starred");
    edit(
        &store,
        &item.id,
        Patch {
            favorite: Some(true),
            ..Patch::default()
        },
    )
    .unwrap();
    let write = |name: &str, format, id: Option<&str>| {
        export::save(
            &store,
            &dir.path().join(name),
            format,
            id,
            Filter::new(Some("中文".into()), Some(true)),
        )
    };
    write("out.json", Format::Json, None).unwrap();
    let payload: Value =
        serde_json::from_slice(&fs::read(dir.path().join("out.json")).unwrap()).unwrap();
    assert_eq!(payload["total"], 1);
    assert_eq!(payload["records"][0]["asrText"], item.asr_text);
    assert_eq!(payload["filters"]["favoriteOnly"], true);
    write("out.csv", Format::Csv, None).unwrap();
    let mut file = csv::Reader::from_path(dir.path().join("out.csv")).unwrap();
    let row = file.records().next().unwrap().unwrap();
    assert_eq!(&row[6], format!("'{}", item.asr_text));
    write("out.txt", Format::Txt, None).unwrap();
    assert_eq!(
        fs::read_to_string(dir.path().join("out.txt")).unwrap(),
        format!("{}\n", item.asr_text)
    );
    write("clip.wav", Format::Wav, Some(&item.id)).unwrap();
    assert!(write("clip.wav", Format::Wav, Some("missing")).is_err());
    assert_eq!(
        fs::read(dir.path().join("clip.wav")).unwrap(),
        store.recording(&item.id).unwrap()
    );
    assert!(write("out.json", Format::Txt, None).is_err());
}

fn settings(store: &Store, server: &str) {
    store
        .set(
            "settings",
            &json!({"server.url": server, "ui.language": "en", "asrCorrectionConsentVersion":"1"}),
        )
        .unwrap();
}

fn request(record: &Record, action: Action, preview: Option<&Preview>) -> Request {
    Request {
        id: record.id.clone(),
        action,
        text: Some("corrected".into()),
        consent: false,
        server: preview.map(|info| info.server.clone()),
        terms: preview.map(|info| info.terms.clone()),
    }
}

fn preview(store: &Store, record: &Record) -> Preview {
    let req = request(record, Action::Preview, None);
    let Prepared::Preview(info) = req
        .prepare(store, || panic!("preview accessed device identity"))
        .unwrap()
    else {
        panic!()
    };
    info
}

#[test]
fn no_upload_or_device_access_on_decline_changed_terms_or_imported_withdrawal() {
    let (_dir, store) = profile();
    let mut record = add(&store, "original");
    settings(&store, "wss://one.invalid/root/ws/transcribe");
    let info = preview(&store, &record);
    assert_eq!(info.server, "https://one.invalid/root");
    assert!(info.needs_consent);
    let must_not_send = |req: Request| {
        assert!(req
            .prepare(&store, || panic!("accessed device identity"))
            .is_err())
    };
    must_not_send(request(&record, Action::Submit, Some(&info)));
    let mut changed = request(&record, Action::Submit, Some(&info));
    changed.consent = true;
    changed.terms = Some("previous terms".into());
    must_not_send(changed);
    settings(&store, "https://two.invalid");
    let mut wrong = request(&record, Action::Submit, Some(&info));
    wrong.consent = true;
    must_not_send(wrong);
    record
        .meta
        .insert("asrCorrectionId".into(), json!("c-imported"));
    store.finish(&record).unwrap();
    let imported = preview(&store, &record);
    assert!(imported.imported);
    must_not_send(request(&record, Action::Withdraw, Some(&imported)));
    assert_eq!(
        load(&store.lock(), &record.id).unwrap().1.meta["asrCorrectionId"],
        "c-imported"
    );
}

#[tokio::test]
async fn correction_sends_only_the_confirmed_sample_and_can_be_withdrawn_after_expiry() {
    use tokio::{
        io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader},
        net::TcpListener,
    };
    use crate::backup::{tests::restore_history, write_zip};
    let (dir, mut store) = profile();
    store.set("device", &"sayit-test").unwrap();
    let zip = dir.path().join("submitted.zip");
    let mut item = add(&store, "original");
    item.llm_text = "private editor text".into();
    item.meta
        .insert("windowTitle".into(), json!("private window title"));
    item.meta
        .insert("autoAppliedHotwords".into(), json!(["keyword"]));
    store.finish(&item).unwrap();
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    settings(
        &store,
        &format!("http://{}/private", listener.local_addr().unwrap()),
    );
    let older = dir.path().join("before-submission.zip");
    write_zip(&store, &older, true, true).unwrap();
    let mut submitted = String::new();
    let mut original_date = None;
    for action in [Action::Submit, Action::Submit, Action::Withdraw] {
        let info = preview(&store, &item);
        let mut req = request(&item, action, Some(&info));
        req.consent = action == Action::Submit;
        let guard = req.reserve().unwrap();
        assert!(remove(&store, &item.id).is_err());
        let Prepared::Send(exchange) = req.prepare(&store, || Ok("sayit-test".into())).unwrap()
        else {
            panic!()
        };
        let serve = async {
            let mut socket = BufReader::new(listener.accept().await.unwrap().0);
            let mut first = String::new();
            socket.read_line(&mut first).await.unwrap();
            let mut size = 0;
            loop {
                let mut header = String::new();
                assert_ne!(socket.read_line(&mut header).await.unwrap(), 0);
                if header == "\r\n" {
                    break;
                }
                if let Some(n) = header.to_lowercase().strip_prefix("content-length:") {
                    size = n.trim().parse().unwrap();
                }
            }
            let mut bytes = vec![0; size];
            socket.read_exact(&mut bytes).await.unwrap();
            let body = String::from_utf8_lossy(&bytes);
            let status = if action == Action::Submit {
                assert!(first.starts_with("POST /private/api/asr-corrections "));
                for value in ["RIFF", "original", "corrected", "sayit-test", "keyword"] {
                    assert!(body.contains(value));
                }
                assert!(!body.contains("private editor") && !body.contains("private window"));
                let id = body
                    .split_once("name=\"correction_id\"\r\n\r\n")
                    .unwrap()
                    .1
                    .lines()
                    .next()
                    .unwrap();
                if submitted.is_empty() {
                    submitted = id.to_owned();
                    "received"
                } else {
                    assert_eq!(id, submitted);
                    "duplicate"
                }
            } else {
                assert!(first.starts_with(&format!(
                    "POST /private/api/asr-corrections/{submitted}/withdraw "
                )));
                assert_eq!(
                    serde_json::from_slice::<Value>(&bytes).unwrap(),
                    json!({"machine_id":"sayit-test"})
                );
                "withdrawn"
            };
            let data = json!({"correction_id":submitted,"status":status}).to_string();
            let response = format!(
                "HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{data}",
                data.len()
            );
            socket
                .get_mut()
                .write_all(response.as_bytes())
                .await
                .unwrap();
        };
        let (result, ()) = tokio::time::timeout(std::time::Duration::from_secs(3), async {
            tokio::join!(exchange.send(), serve)
        })
        .await
        .unwrap();
        if action == Action::Submit {
            store.lock().execute("UPDATE audio SET saved_at=? WHERE id=?",params![item.timestamp,item.id]).unwrap();
            store.expire(1).unwrap();
        }
        result.unwrap().save(&store).unwrap();
        drop(guard);
        let (_, saved) = load(&store.lock(), &item.id).unwrap();
        assert!(!saved.has_audio);
        assert_eq!(saved.llm_text, "private editor text");
        if action == Action::Submit {
            assert_eq!(saved.meta["asrCorrectionId"], submitted);
            if let Some(date) = &original_date {
                assert_eq!(&saved.meta["asrCorrectionSubmittedAt"], date);
            } else {
                original_date = Some(saved.meta["asrCorrectionSubmittedAt"].clone());
                restore_history(&store, &older);
                continue;
            }
            assert!(request(&item, action, Some(&info))
                .prepare(&store, || panic!())
                .is_err());
            let next = add(&store, "another");
            assert!(!preview(&store, &next).needs_consent);
            settings(&store, "https://other.invalid");
            assert!(preview(&store, &next).needs_consent);
            settings(&store, &info.server);
            remove(&store, &next.id).unwrap();
            write_zip(&store, &zip, true, false).unwrap();
            let (_other_dir, other) = profile();
            other.set("device", &"sayit-other").unwrap();
            settings(&other, &info.server);
            assert_eq!(restore_history(&other, &zip)["corrections"], 1);
            assert_eq!(other.get::<String>("device").unwrap(), "sayit-other");
            assert!(preview(&other, &item).imported);
            let empty = dir.path().join("empty.zip");
            let (_empty_dir, blank) = profile();
            write_zip(&blank, &empty, true, false).unwrap();
            restore_history(&store, &empty);
            drop(store);
            store = Store::open(dir.path()).unwrap();
            assert_eq!(restore_history(&store, &zip)["corrections"], 0);
            let (_, restored) = load(&store.lock(), &item.id).unwrap();
            assert_eq!(restored.meta["correctionServer"], info.server);
            assert!(!preview(&store, &item).imported);
            settings(&store, "https://other.invalid");
            let wrong = preview(&store, &item);
            assert!(request(&item, Action::Withdraw, Some(&wrong))
                .prepare(&store, || panic!("wrong server received device ID"))
                .is_err());
            settings(&store, &info.server);
        } else {
            assert!(!saved.meta.contains_key("asrCorrectionId"));
            // Restore clears portable consent but retains a verified local
            // withdrawal right only until the server confirms withdrawal.
            assert!(preview(&store, &item).needs_consent);
            assert_eq!(restore_history(&store, &zip)["corrections"], 1);
            let stale = preview(&store, &item);
            assert!(stale.imported);
            assert!(request(&item, Action::Withdraw, Some(&stale))
                .prepare(&store, || panic!("withdrawn receipt reused"))
                .is_err());
        }
    }
}
