use super::*;
use crate::preferences::Preferences;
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
        work_mode: "cloud_api".into(),
        ..Preferences::default()
    };
    let mut record = Record::new(&prefs, 16000, "dictate");
    record.timestamp = 1_720_000_000_000;
    record.asr_text = text.into();
    record.status = "done".into();
    record.char_count = text.chars().count();
    record.meta.insert("appName".into(), json!("Notes"));
    record.meta.insert("presetId".into(), json!("clean"));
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
    store.delete(&other.id).unwrap();
    let local = DateTime::from_timestamp_millis(first.timestamp)
        .unwrap()
        .with_timezone(&Local);
    let stats = totals_on(&db, local.date_naive()).unwrap();
    let [day] = stats.days.values().collect::<Vec<_>>()[..] else {
        panic!("Both are from one day");
    };
    // The one that was edited to nothing counts, but not how long it was.
    assert_eq!((day.count, day.words, day.talking), (2, 2, 1.0));
    assert_eq!(stats.hours[local.hour() as usize], 2);
    let tomorrow = local.date_naive().succ_opt().unwrap();
    assert_eq!(totals_on(&db, tomorrow).unwrap().hours, [0; 24]);
    assert_eq!(stats.apps["today"], [("Notes".to_owned(), 2)]);
    assert_eq!(stats.presets["today"], [("clean".to_owned(), 2)]);
    let early = totals_on(&db, local.date_naive().pred_opt().unwrap()).unwrap();
    assert!(early.days.is_empty());
    assert_eq!(early.hours, [0; 24]);
    let future = early.future.unwrap();
    assert_eq!((future.count, future.words, future.talking), (2, 2, 1.0));
    assert_eq!(early.apps["all"], stats.apps["all"]);
    assert!(early.apps["30d"].is_empty());
    assert!(store.recording(&other.id).is_err());
}

#[test]
fn usage_counts_failed_attempts_but_not_their_duration_as_dictation() {
    let (_dir, store) = profile();
    let mut first = add(&store, "hello");
    first.meta.insert("asrMs".into(), json!(400));
    first.meta.insert("llmMs".into(), json!(1100));
    store.finish(&first).unwrap();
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
    store
        .begin(&Preferences::default(), &mut failed, &[1; 8000])
        .unwrap();
    let db = reader(&store).unwrap();
    // A clock correction puts Mail in the future. It still belongs to
    // lifetime usage, not to the calendar or any recent period.
    let today = DateTime::from_timestamp_millis(first.timestamp)
        .unwrap()
        .with_timezone(&Local)
        .date_naive();
    let before = totals_on(&db, today).unwrap();
    assert_eq!(before.days.len(), 1);
    assert_eq!(before.apps["all"].len(), 2);
    assert_eq!(before.presets["all"].len(), 2);
    for range in ["today", "7d", "30d"] {
        assert_eq!(before.apps[range], [("Notes".to_owned(), 1)]);
        assert_eq!(before.presets[range], [("clean".to_owned(), 1)]);
    }
    let later = DateTime::from_timestamp_millis(failed.timestamp)
        .unwrap()
        .with_timezone(&Local)
        .date_naive();
    let recent = totals_on(&db, later).unwrap();
    let shown: Vec<_> = recent
        .days
        .values()
        .map(|day| (day.count, day.words, day.talking, day.waiting))
        .collect();
    assert_eq!(shown, [(1, 1, 1.0, 1.5), (1, 0, 0.0, 0.0)]);
    assert_eq!(recent.apps["today"], [("Mail".to_owned(), 1)]);
    assert_eq!(recent.presets["today"], [("Memo".to_owned(), 1)]);
    assert_eq!(recent.apps["7d"].len(), 2);
    // The seventh and thirtieth days include today.
    let week = totals_on(&db, today + chrono::Days::new(7)).unwrap();
    assert_eq!(week.apps["7d"], [("Mail".to_owned(), 1)]);
    assert_eq!(week.apps["30d"].len(), 2);
    let month = totals_on(&db, today + chrono::Days::new(30)).unwrap();
    assert_eq!(month.apps["30d"], [("Mail".to_owned(), 1)]);
    assert_eq!(month.apps["all"].len(), 2);
}

#[test]
fn an_edit_of_selected_text_counts_only_what_was_said() {
    let (_dir, store) = profile();
    let mut edit = add(&store, "make this shorter");
    edit.llm_text = "A long passage that the person had written before".into();
    edit.meta.insert("action".into(), json!("selection"));
    store.finish(&edit).unwrap();
    let days = totals(&reader(&store).unwrap()).unwrap().days;
    assert_eq!(days.values().map(|day| day.words).collect::<Vec<_>>(), [3]);
}

#[test]
fn waiting_for_an_answer_is_not_dictating() {
    let (_dir, store) = profile();
    let mut question = add(&store, "why is the sky blue");
    for (name, value) in [
        ("asrMs", json!(500)),
        ("llmMs", json!(60_000)),
        ("action", json!("ask")),
    ] {
        question.meta.insert(name.into(), value);
    }
    store.finish(&question).unwrap();
    let days = totals(&reader(&store).unwrap()).unwrap().days;
    assert_eq!(
        days.values().map(|day| day.waiting).collect::<Vec<_>>(),
        [0.5]
    );
}

#[test]
fn words_are_counted_as_a_word_processor_does() {
    for (text, words, typed) in [
        ("", 0, 0.),
        ("Don't move it to 3.14, please.", 6, 6.),
        ("把会议改到三点。", 7, 7. * CHARACTER),
        ("用 Flutter 写的app", 5, 2. + 3. * CHARACTER),
        ("… — 。", 0, 0.),
        ("cafe\u{301}s ouverts", 2, 2.),
    ] {
        let (counted, effort) = count_words(text);
        assert_eq!(counted, words, "{text}");
        assert!((effort - typed).abs() < 1e-9, "{text}");
    }
}

#[test]
fn canceled_audio_becomes_a_dictation_only_after_successful_recovery() {
    let (_dir, store) = profile();
    let prefs = Preferences::default();
    let mut record = Record::new(&prefs, 16000, "dictate");
    record.status = "canceled".into();
    store.begin(&prefs, &mut record, &[7; 16000]).unwrap();
    let db = reader(&store).unwrap();
    let dictations = || {
        Filter::new(None, None)
            .visit(&db, None, 0, |_| Ok(()))
            .unwrap()
    };
    assert_eq!(dictations(), 0);
    assert!(totals(&db).unwrap().days.is_empty());
    assert!(retry(&store, &record.id, |_, _| Err("offline".into())).is_err());
    assert_eq!(canceled(&db, 1, 0).unwrap()[0].id, record.id);
    retry(&store, &record.id, |mut result, pcm| {
        assert_eq!(pcm, [7; 16000]);
        result.status = "done".into();
        result.asr_text = "Recovered words".into();
        Ok(result)
    })
    .unwrap();
    assert!(canceled(&db, 1, 0).unwrap().is_empty());
    assert_eq!(dictations(), 1);
    assert_eq!(totals(&db).unwrap().days.values().next().unwrap().words, 2);
    let recovered = load(&db, &record.id).unwrap().1;
    assert_eq!(recovered.timestamp, record.timestamp);
    assert_eq!(recovered.asr_text, "Recovered words");
    assert!(store.recording(&record.id).is_ok());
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
        store.delete(&r.id)?;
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
