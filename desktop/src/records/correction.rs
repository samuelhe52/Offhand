use super::{field, load, message, now, read_pcm, receipts, replace, Record, Store, Writing, BUSY, CHANGED};
use crate::{preferences::Preferences, store::wav};
use reqwest::{
    multipart::{Form, Part},
    Client, StatusCode,
};
use sayit_routes::managed::http_base;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::time::Duration;

const VERSION: &str = "1";
const MAX_AUDIO: usize = 10 * 1024 * 1024;
const MAX_REPLY: usize = 16 * 1024;
const CONSENT: &str = "correction-consent";

#[derive(Clone, Copy)]
struct Language(bool);
impl Language {
    fn new(prefs: &Preferences) -> Self {
        Self(
            prefs.locale == "zh-CN"
                || (prefs.locale == "system"
                    && sys_locale::get_locale().is_some_and(|v| v.starts_with("zh"))),
        )
    }
    fn t(self, en: &'static str, zh: &'static str) -> &'static str {
        if self.0 {
            zh
        } else {
            en
        }
    }
    fn terms(self, server: &str) -> String {
        let mut text = self.t(
            "The server operator receives the sample for experimental fine-tuning of speech recognition, for technical testing only and not for commercial use. Your app version, recognition model, installation ID and record ID are also sent. You can request withdrawal within 30 days to delete the recording and texts. Confirm this policy with the operator of this server. Keep this History entry and installation to withdraw.",
            "服务器运营者会收到这份样本，用于实验性地微调语音识别模型，仅作技术验证，不用于商业用途。应用版本、识别模型、安装标识和记录编号也会一并发送。30 天内可申请撤回，删除服务器上的录音和文本。请向这台服务器的运营者确认此政策。撤回时需使用本机原安装的应用及这条历史记录。",
        ).to_owned();
        if server.starts_with("http://") {
            text.push_str(self.t(" This connection is not encrypted.", " 当前连接未加密。"));
        }
        text
    }
    fn network(self) -> &'static str {
        self.t(
            "Can't reach the server, check your connection and try again",
            "连不上服务器，请检查网络后重试",
        )
    }
    fn invalid(self) -> &'static str {
        self.t(
            "The server did not confirm this correction.",
            "服务器未确认这条纠正。",
        )
    }
    fn missing(self) -> &'static str {
        self.t(
            "The recording file can't be read, so this can't be submitted",
            "读不到这条的录音文件，无法提交",
        )
    }
    fn duplicate(self) -> &'static str {
        self.t("This one was already submitted", "这条已经提交过了")
    }
}

#[derive(Deserialize, Clone, Copy, PartialEq)]
#[serde(rename_all = "lowercase")]
pub enum Action {
    Preview,
    Submit,
    Withdraw,
}

pub(super) struct Request {
    pub id: String,
    pub action: Action,
    pub text: Option<String>,
    pub server: Option<String>,
    pub terms: Option<String>,
    pub consent: bool,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Preview {
    pub server: String,
    pub terms: String,
    pub needs_consent: bool,
    pub imported: bool,
}

pub(super) enum Prepared {
    Preview(Preview),
    Send(Box<Exchange>),
}

fn normalized(text: &str) -> String {
    let text = text.trim();
    if text.contains('\r') {
        text.replace("\r\n", "\n").replace('\r', "\n")
    } else {
        text.to_owned()
    }
}

fn validate_text(lang: Language, raw: &str, text: &str) -> Result<(), String> {
    if raw.is_empty() || text.is_empty() || text == raw {
        return Err(lang
            .t(
                "The text is identical to the raw transcription, there is nothing to submit",
                "内容和识别原文一样，没有需要提交的改动",
            )
            .into());
    }
    let (a, b) = (raw.chars().count(), text.chars().count());
    if a.max(b) > 5000
        || a.max(b) > 30.max(a.min(b) * 3)
        || raw
            .chars()
            .chain(text.chars())
            .any(|c| c.is_ascii_control() && !matches!(c, '\n' | '\t'))
    {
        return Err(lang
            .t(
                "Check the length and contents of the correction.",
                "请检查纠正文本的长度和内容。",
            )
            .into());
    }
    Ok(())
}

fn hotwords(record: &Record) -> Result<String, String> {
    let mut words = Vec::new();
    let mut remaining = 4000;
    if let Some(list) = record
        .meta
        .get("autoAppliedHotwords")
        .and_then(Value::as_array)
    {
        for word in list
            .iter()
            .filter_map(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .take(200)
        {
            let end = word.char_indices().nth(64).map_or(word.len(), |(n, _)| n);
            let short = &word[..end];
            let len = short.chars().count();
            if len > remaining {
                break;
            }
            remaining -= len;
            words.push(short);
        }
    }
    serde_json::to_string(&words).map_err(message)
}

fn valid_id(id: &str) -> bool {
    (8..=64).contains(&id.len())
        && id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_'))
}

// Only the same installation retrying the same payload should get an
// idempotent receipt. The old service retains withdrawn IDs indefinitely.
fn submission_id(machine: &str, record: &Record, server: &str, text: &str, audio: &[u8]) -> String {
    let mut hash = Sha256::new();
    for part in [machine, &record.id, server, &record.asr_text, text] {
        hash.update((part.len() as u64).to_le_bytes());
        hash.update(part.as_bytes());
    }
    hash.update(
        record
            .meta
            .get("asrCorrectionWithdrawnAt")
            .and_then(Value::as_i64)
            .unwrap_or(0)
            .to_le_bytes(),
    );
    hash.update(audio);
    format!("{:x}", hash.finalize())
}

impl Request {
    pub(super) fn reserve(&self) -> Result<Option<Writing>, String> {
        (self.action != Action::Preview)
            .then(|| Writing::begin(&self.id))
            .transpose()
    }

    pub(super) fn prepare(
        self,
        store: &Store,
        device: impl FnOnce() -> Result<String, String>,
    ) -> Result<Prepared, String> {
        let (_, record) = load(&store.lock(), &self.id)?;
        let prefs = store.prefs()?;
        let lang = Language::new(&prefs);
        let existing = field(&record, &["asrCorrectionId"]);
        let submitted = !existing.is_empty();
        let imported = record.meta.get("correctionImported") == Some(&Value::Bool(true))
            || (submitted && receipts::server(&store.lock(), &record)?.as_deref()
                != Some(field(&record, &["correctionServer"])));
        let raw_url = prefs.text("server.url", "").trim();
        let server = if imported || (submitted && raw_url.is_empty()) {
            String::new()
        } else {
            http_base(raw_url).map_err(|_| {
                lang.t(
                    "Configure a speech server before submitting a correction.",
                    "请先配置语音识别服务器再提交纠正。",
                )
            })?
        };
        let terms = lang.terms(&server);
        // Grants are local profile data, not portable settings. Even a valid
        // legacy asrCorrectionConsentVersion cannot authorize this installation.
        let grant: Option<(String, String, String)> = store.get(CONSENT)?;
        let needs_consent =
            !submitted && !grant.is_some_and(|(v, s, t)| v == VERSION && s == server && t == terms);
        let info = Preview {
            server,
            terms,
            needs_consent,
            imported,
        };
        if self.action == Action::Preview {
            return Ok(Prepared::Preview(info));
        }
        if record.status == "processing" {
            return Err(BUSY.into());
        }
        if imported
            || info.server.is_empty()
            || self.server.as_deref() != Some(info.server.as_str())
            || self.terms.as_deref() != Some(info.terms.as_str())
        {
            return Err(lang
                .t(
                    "The destination or terms changed. Review them before continuing.",
                    "接收服务器或条款已变更。请重新确认后再继续。",
                )
                .into());
        }
        let (correction_id, corrected, body) = if self.action == Action::Withdraw {
            if !valid_id(existing) || field(&record, &["correctionServer"]) != info.server {
                return Err(lang
                    .t(
                        "Withdraw on the original installation and server.",
                        "请在原安装的应用中连接原服务器撤回。",
                    )
                    .into());
            }
            (existing.to_owned(), None, Body::Withdraw(device()?))
        } else {
            if submitted {
                return Err(lang.duplicate().into());
            }
            if info.needs_consent && !self.consent {
                return Err(lang
                    .t(
                        "Review the terms and agree before submitting.",
                        "请先阅读并同意纠正条款。",
                    )
                    .into());
            }
            if record.work_mode != "server"
                || record.meta.get("isEmpty") == Some(&Value::Bool(true))
            {
                return Err(lang
                    .t(
                        "Only server transcriptions can be submitted.",
                        "只能提交服务器模式的识别结果。",
                    )
                    .into());
            }
            let raw = normalized(&record.asr_text);
            let text = normalized(self.text.as_deref().unwrap_or_default());
            validate_text(lang, &raw, &text)?;
            if !record.has_audio {
                return Err(lang.missing().into());
            }
            let bytes = store.recording(&record.id).map_err(|_| lang.missing())?;
            if bytes.len() > MAX_AUDIO {
                return Err(lang
                    .t(
                        "The recording is too large to submit",
                        "录音文件过大，无法提交",
                    )
                    .into());
            }
            // Re-encode PCM only; imported WAVs can carry unrelated metadata.
            let audio = wav(&read_pcm(&bytes).map_err(|_| lang.missing())?)?;
            drop(bytes);
            let machine = device()?;
            let id = submission_id(&machine, &record, &info.server, &text, &audio);
            let form = Form::new()
                .part(
                    "audio",
                    Part::bytes(audio)
                        .file_name("recording.wav")
                        .mime_str("audio/wav")
                        .map_err(message)?,
                )
                .text("correction_id", id.clone())
                .text("machine_id", machine.clone())
                .text("original_asr_text", raw)
                .text("corrected_text", text.clone())
                .text("work_mode", "server")
                .text("app_version", env!("CARGO_PKG_VERSION"))
                .text(
                    "client_record_id",
                    record.id.chars().take(64).collect::<String>(),
                )
                .text(
                    "asr_provider",
                    field(&record, &["asrProvider", "asrModel"])
                        .chars()
                        .take(128)
                        .collect::<String>(),
                )
                .text("hotwords", hotwords(&record)?)
                .text("consent_version", VERSION);
            (id, Some(Submission { text, machine }), Body::Submit(form))
        };
        let receipt = Receipt {
            info,
            correction_id,
            corrected,
            id: record.id,
            timestamp: record.timestamp,
            original: record.asr_text,
        };
        Ok(Prepared::Send(Box::new(Exchange {
            lang,
            body,
            receipt,
        })))
    }
}

enum Body {
    Submit(Form),
    Withdraw(String),
}

pub(super) struct Exchange {
    lang: Language,
    body: Body,
    receipt: Receipt,
}

impl Exchange {
    pub(super) async fn send(self: Box<Self>) -> Result<Receipt, String> {
        let Self {
            lang,
            body,
            receipt,
        } = *self;
        let client = Client::builder()
            .redirect(reqwest::redirect::Policy::none())
            .user_agent(concat!("SayIt-Local/", env!("CARGO_PKG_VERSION")))
            .connect_timeout(Duration::from_secs(10))
            .timeout(Duration::from_secs(60))
            .build()
            .map_err(|_| lang.network())?;
        let url = format!("{}/api/asr-corrections", receipt.info.server);
        let request = match body {
            Body::Submit(form) => client.post(url).multipart(form),
            Body::Withdraw(machine) => client
                .post(format!("{url}/{}/withdraw", receipt.correction_id))
                .json(&json!({"machine_id":machine})),
        };
        let mut response = request.send().await.map_err(|_| lang.network())?;
        let status = response.status();
        let mut bytes = Vec::new();
        while let Some(chunk) = response.chunk().await.map_err(|_| lang.network())? {
            if bytes.len() + chunk.len() > MAX_REPLY {
                return Err(lang.invalid().into());
            }
            bytes.extend_from_slice(&chunk);
        }
        let reply: Value = serde_json::from_slice(&bytes).unwrap_or(Value::Null);
        if !status.is_success() {
            let error = match status {
                StatusCode::TOO_MANY_REQUESTS => lang.t("Too many submissions, please try again later", "提交太频繁了，请过一会儿再试"),
                StatusCode::CONFLICT if reply["error"] == "already_submitted" => lang.duplicate(),
                StatusCode::INSUFFICIENT_STORAGE => lang.t("The server can't accept more samples right now, please try again later", "服务器暂时无法接收更多样本，请稍后再试"),
                StatusCode::NOT_FOUND | StatusCode::METHOD_NOT_ALLOWED if receipt.corrected.is_some() =>
                    lang.t("This server doesn't support transcription corrections yet (its backend is older)", "这台服务器还不支持提交识别纠错（后端版本较旧）"),
                _ => lang.invalid(),
            };
            return Err(format!("{error} ({})", status.as_u16()));
        }
        let confirmed = match reply["status"].as_str() {
            Some("received" | "duplicate") => receipt.corrected.is_some(),
            Some("withdrawn") => receipt.corrected.is_none(),
            _ => false,
        };
        if !confirmed || reply["correction_id"].as_str() != Some(receipt.correction_id.as_str()) {
            return Err(lang.invalid().into());
        }
        Ok(receipt)
    }
}

struct Submission {
    text: String,
    machine: String,
}

pub(super) struct Receipt {
    info: Preview,
    id: String,
    timestamp: i64,
    original: String,
    correction_id: String,
    corrected: Option<Submission>,
}

impl Receipt {
    pub(super) fn save(mut self, store: &Store) -> Result<Preview, String> {
        let mut db = store.lock();
        let tx = db.transaction().map_err(message)?;
        // Expiry may have run while the request was in flight. Merge into the
        // current entry, never restoring its audio flag or overwriting text.
        let (before, mut record) = load(&tx, &self.id)?;
        if record.timestamp != self.timestamp || record.asr_text != self.original {
            return Err(CHANGED.into());
        }
        let existing = field(&record, &["asrCorrectionId"]);
        if let Some(Submission { text, machine }) = self.corrected {
            if !existing.is_empty() {
                return Err(CHANGED.into());
            }
            record
                .meta
                .insert("asrCorrectionId".into(), self.correction_id.into());
            record.meta.insert("asrCorrectedText".into(), text.into());
            record
                .meta
                .insert("correctionServer".into(), self.info.server.clone().into());
            record
                .meta
                .insert("correctionImported".into(), Value::Bool(false));
            let submitted = receipts::register(&tx, &record, &machine)?;
            record
                .meta
                .insert("asrCorrectionSubmittedAt".into(), json!(submitted));
            if self.info.needs_consent {
                let grant = serde_json::to_string(&(VERSION, &self.info.server, &self.info.terms))
                    .map_err(message)?;
                tx.execute(
                    "INSERT OR REPLACE INTO kv(name,data) VALUES(?,?)",
                    (CONSENT, grant),
                )
                .map_err(message)?;
                self.info.needs_consent = false;
            }
        } else {
            if existing != self.correction_id
                || field(&record, &["correctionServer"]) != self.info.server
            {
                return Err(CHANGED.into());
            }
            receipts::withdraw(&tx, &record, &self.info.server)?;
            for key in [
                "asrCorrectionId",
                "asrCorrectionSubmittedAt",
                "asrCorrectedText",
                "correctionServer",
                "correctionImported",
            ] {
                record.meta.remove(key);
            }
            record
                .meta
                .insert("asrCorrectionWithdrawnAt".into(), json!(now()));
        }
        replace(&tx, &before, &record)?;
        tx.commit().map_err(message)?;
        Ok(self.info)
    }
}

#[test]
fn restored_withdrawal_uses_a_fresh_id_for_same_install_resubmission() {
    use crate::backup::{tests::restore_history, write_zip};
    let dir = tempfile::tempdir().unwrap();
    let store = Store::open(dir.path()).unwrap();
    let server = "https://speech.invalid";
    let machine = "sayit-original";
    let mut prefs = Preferences {
        locale: "en".into(),
        work_mode: "server".into(),
        ..Preferences::default()
    };
    prefs.extra.insert("server.url".into(), json!(server));
    store.set("settings", &prefs).unwrap();
    store.set("device", &machine).unwrap();
    let mut item = Record::new(&prefs, 8000, "dictate");
    item.asr_text = "original".into();
    item.status = "done".into();
    store.begin(&prefs, &mut item, &[1; 8000]).unwrap();
    let audio = store.recording(&item.id).unwrap();
    let withdrawn = submission_id(machine, &item, server, "corrected", &audio);
    item.meta.insert("asrCorrectionWithdrawnAt".into(), json!(now()));
    store.finish(&item).unwrap();
    let expected = submission_id(machine, &item, server, "corrected", &audio);
    let zip = dir.path().join("withdrawn.zip");
    write_zip(&store, &zip, true, true).unwrap();
    restore_history(&store, &zip);

    let request = Request {
        id: item.id,
        action: Action::Submit,
        text: Some("corrected".into()),
        consent: true,
        server: Some(server.into()),
        terms: Some(Language::new(&prefs).terms(server)),
    };
    let Prepared::Send(exchange) = request.prepare(&store, || store.get("device")).unwrap() else {
        panic!("resubmission unavailable");
    };
    assert_ne!(exchange.receipt.correction_id, withdrawn);
    assert_eq!(exchange.receipt.correction_id, expected);
}
