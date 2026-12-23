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
    store.delete(&other.id).unwrap();
    let stats = totals(&db, None).unwrap();
    assert_eq!((stats.count, stats.characters, stats.longest), (2, 2, 1.0));
    assert_eq!(stats.seconds, 1.0);
    assert_eq!((stats.transcripts, stats.active_days), (1, 1));
    assert_eq!(stats.hours.iter().sum::<u64>(), 2);
    assert_eq!(
        (
            stats.apps["Notes"],
            stats.modes["cloud_api"],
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
    store
        .begin(&Preferences::default(), &mut failed, &[1; 8000])
        .unwrap();
    let db = reader(&store).unwrap();
    let all = totals(&db, None).unwrap();
    assert_eq!(
        (all.count, all.characters, all.seconds, all.longest),
        (2, 5, 1.0, 1.0)
    );
    assert_eq!((all.first, all.last), (first.timestamp, failed.timestamp));
    assert_eq!((all.transcripts, all.active_days), (1, 2));
    let recent = totals(&db, Some(failed.timestamp)).unwrap();
    assert_eq!(
        (
            recent.count,
            recent.characters,
            recent.seconds,
            recent.longest
        ),
        (1, 0, 0.0, 0.0)
    );
    assert_eq!(recent.hours.iter().sum::<u64>(), 1);
    assert_eq!((recent.transcripts, recent.active_days), (0, 1));
    assert_eq!(
        (
            recent.apps["Mail"],
            recent.modes["local"],
            recent.presets["Memo"]
        ),
        (1, 1, 1)
    );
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
