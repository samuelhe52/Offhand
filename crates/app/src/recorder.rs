mod host;

use crate::{
    delivery::{timeout, Permit, GRACE},
    pipeline::{Job, ResultText},
    policy::Plan,
    preferences::Preferences,
    recognition::Session,
    store::{Record, MAX_SECONDS, SAMPLE_RATE},
    App, Core,
};
use host::Host;
use offhand_input::{Event as InputEvent, Stream};
use offhand_keys::{Edge, Event as Key};
use offhand_platform::{self as platform, Insertion, OutputMute, Target};
use std::{
    collections::BTreeMap,
    mem,
    sync::{
        atomic::{AtomicBool, Ordering},
        mpsc::{self, Receiver, Sender},
        Arc, OnceLock,
    },
    thread,
    time::{Duration, Instant, SystemTime},
};
use tokio::sync::RwLock;

const LIMIT: usize = (MAX_SECONDS * SAMPLE_RATE) as usize;
const MINIMUM: usize = 8_000;
const READING: Duration = Duration::from_secs(5);

type Turn = u64;

pub enum Message {
    Key(Key),
    Opened(Turn, Result<Box<Capture>, String>),
    Final(Turn, Result<ResultText, String>),
    Caption(Turn, String),
    Writing(Turn),
    Inserted(Turn, Insertion),
    ReadLate(Turn),
    Control(Turn, Key),
    Copied(Turn),
    Hovered(Turn, bool),
    Exit(Sender<()>),
}

enum Feedback {
    Interrupted,
    Muted,
    Timeout,
    Empty,
    FormattedEmpty,
    Error(String),
    Paste {
        text: String,
        detail: String,
    },
    TranslationError {
        text: String,
        detail: String,
    },
    Answer {
        text: String,
        question: String,
        sources: Vec<String>,
    },
}

enum Update<'a> {
    Turn {
        id: Turn,
        action: &'static str,
        prefs: &'a Preferences,
    },
    Idle,
    Preparing,
    Recording {
        elapsed_ms: u64,
        level: f32,
        cleanup: Option<bool>,
    },
    Caption(String),
    CancelHint(bool),
    Processing,
    Writing,
    Grace(u64),
    Inserting,
    Feedback(Feedback),
    CopyFailed(String),
}

enum History {
    Changed,
    RecordingFailed,
    ResultFailed,
}

struct Request {
    prefs: Arc<Preferences>,
    action: &'static str,
    hold: bool,
    lease: Option<offhand_speech::Lease>,
    _guard: tokio::sync::OwnedRwLockReadGuard<()>,
}

pub struct Capture {
    request: Request,
    #[cfg(windows)]
    target: Option<Target>,
    input: Option<Stream>,
    session: Session,
    output: Option<OutputMute>,
    mute_at: Option<Instant>,
    rx: Receiver<InputEvent>,
    started: Instant,
    last_audio: Instant,
    samples: Vec<i16>,
    level: f32,
    zeros: usize,
}

fn mute_delay(mute: bool, cue: bool) -> Option<Duration> {
    mute.then_some(if cue {
        Duration::from_millis(300)
    } else {
        Duration::ZERO
    })
}

impl Capture {
    fn target_read(p: &Preferences, action: &str) -> platform::TextRead {
        // Only Windows compares the original selection before delivery.
        if cfg!(windows) && action == "translate" {
            platform::TextRead::Selection
        } else {
            crate::policy::text_read(p, action)
        }
    }
    fn target(request: &Request) -> Option<Target> {
        platform::target(Self::target_read(&request.prefs, request.action)).ok()
    }
    fn open(
        request: Request,
        #[cfg(windows)] target: Option<Target>,
        cancel: Arc<AtomicBool>,
        session: Session,
    ) -> Result<Box<Self>, String> {
        let p = &request.prefs;
        let (tx, rx) = mpsc::channel();
        let input =
            offhand_input::open_while(&p.selected_mic, p.mic_noise_suppression, tx, || {
                !cancel.load(Ordering::Acquire)
            })?;
        let now = Instant::now();
        Ok(Box::new(Self {
            request,
            #[cfg(windows)]
            target,
            input: Some(input),
            session,
            output: None,
            mute_at: None,
            rx,
            started: now,
            last_audio: now,
            samples: Vec::with_capacity(32_000),
            level: 0.,
            zeros: 0,
        }))
    }
    fn drain(&mut self, recognize: bool) -> Result<(), String> {
        loop {
            let data = match self.rx.try_recv() {
                Ok(InputEvent::Fault(e)) => return Err(e),
                Ok(InputEvent::Samples(data)) => data,
                Err(mpsc::TryRecvError::Disconnected) if self.input.is_some() => {
                    return Err("microphone_lost".into())
                }
                Err(_) => break,
            };
            if data.is_empty() {
                continue;
            }
            if self.samples.is_empty() && self.input.is_some() {
                let p = &self.request.prefs;
                if p.ready_sound_enabled {
                    platform::ready()
                }
                self.mute_at =
                    mute_delay(p.mute_system_audio_while_recording, p.ready_sound_enabled)
                        .map(|d| Instant::now() + d);
            }
            self.last_audio = Instant::now();
            let len = data.len().min(LIMIT - self.samples.len());
            let chunk = &data[..len];
            let peak = chunk
                .iter()
                .map(|s| s.unsigned_abs())
                .max()
                .unwrap_or_default();
            self.level = (self.level * 0.84).max((peak as f32 / 32768.).sqrt());
            self.zeros = if peak == 0 { self.zeros + len } else { 0 };
            self.samples.extend_from_slice(chunk);
            if recognize {
                self.session.push(&self.samples, self.samples.len() - len);
            }
            if self.samples.len() == LIMIT {
                break;
            }
        }
        Ok(())
    }
    fn close(&mut self, recognize: bool) -> Result<(), String> {
        drop(self.input.take());
        drop(self.output.take());
        self.drain(recognize)
    }
}

pub(crate) const ANSWER_LIMIT: Duration = Duration::from_secs(100);

// Worker timestamps keep a delayed accessibility probe or a suspended main
// loop from changing which results count as on time.
type Stamp = (Instant, SystemTime);
pub(crate) struct TurnClock {
    speech: Stamp,
    answer: OnceLock<Stamp>,
    arrival: OnceLock<Stamp>,
}
impl TurnClock {
    pub(crate) fn new(budget: Duration) -> Self {
        Self {
            speech: (Instant::now() + budget, SystemTime::now() + budget),
            answer: OnceLock::new(),
            arrival: OnceLock::new(),
        }
    }
    pub(crate) fn deadline(&self) -> Stamp {
        self.answer.get().copied().unwrap_or(self.speech)
    }
    pub(crate) fn begin_answer(&self) -> Result<(), String> {
        let (now, wall) = (Instant::now(), SystemTime::now());
        if now >= self.speech.0 + GRACE || wall >= self.speech.1 + GRACE {
            return Err("processing_timeout".into());
        }
        self.answer
            .set((now + ANSWER_LIMIT, wall + ANSWER_LIMIT))
            .expect("one answer per turn");
        Ok(())
    }
}

struct Pending {
    request: Request,
    #[cfg(windows)]
    target: Option<Target>,
    original: Record,
    archived: bool,
    cancel: tokio_util::sync::CancellationToken,
    clock: Arc<TurnClock>,
}

#[derive(PartialEq, Debug)]
enum Disposition {
    Deliver,
    ArchiveOnly,
    Timeout,
}

impl Pending {
    fn disposition(&self, active: bool, now: Instant) -> Disposition {
        let (now, wall) = self
            .clock
            .arrival
            .get()
            .copied()
            .unwrap_or_else(|| (now, SystemTime::now()));
        let (grace_at, wall_grace) = self.clock.deadline();
        if now >= grace_at + GRACE || wall >= wall_grace + GRACE {
            Disposition::Timeout
        } else if active {
            Disposition::Deliver
        } else {
            Disposition::ArchiveOnly
        }
    }
}

struct Delivery {
    permit: Arc<Permit>,
    text: String,
    action_error: Option<&'static str>,
}

impl Delivery {
    fn finish(&self, result: Insertion) -> bool {
        self.permit
            .finish(matches!(result, Insertion::Confirmed | Insertion::Quiet))
    }
}

enum Phase {
    Idle,
    Opening(bool),
    Recording(Box<Capture>),
    Processing,
    Grace(u64),
    Inserting(Delivery),
    Feedback {
        paste: bool,
        until: Option<Instant>,
        /// The pointer over the card stops the countdown.
        waits: bool,
    },
}

#[derive(PartialEq, Debug)]
enum Gesture {
    Start,
    Stop,
    Cancel,
    Ignore,
}

fn gesture(phase: &Phase, key: &Key) -> Gesture {
    use Gesture::*;
    let name = key.action.as_str();
    if matches!(name, "cancel" | "dismiss") {
        return Cancel;
    }
    let release = name == "hold" && key.edge == Edge::Up;
    let toggle = matches!(name, "toggle" | "ask" | "translate") && key.edge == Edge::Down;
    match phase {
        Phase::Recording(c)
            if name == "stop" || (if c.request.hold { release } else { toggle }) =>
        {
            Stop
        }
        Phase::Opening(held) if name == "stop" || (if *held { release } else { toggle }) => Cancel,
        Phase::Idle | Phase::Grace(_) | Phase::Feedback { .. } | Phase::Inserting(_)
            if toggle || (name == "hold" && key.edge == Edge::Down) =>
        {
            Start
        }
        _ => Ignore,
    }
}

struct Driver {
    host: Host,
    core: Arc<Core>,
    maintenance: Arc<RwLock<()>>,
    tx: Sender<Message>,
    turn: Turn,
    phase: Phase,
    pending: BTreeMap<Turn, Pending>,
    last_display: Instant,
    last_tick: SystemTime,
    opening: Arc<AtomicBool>,
}

pub(crate) fn start(app: App, rx: Receiver<Message>, tx: Sender<Message>) {
    let mut driver = Driver::new(app, tx);
    thread::spawn(move || loop {
        let delay = match driver.phase {
            Phase::Recording(_) => Duration::from_millis(16),
            Phase::Idle | Phase::Feedback { until: None, .. } if driver.pending.is_empty() => {
                Duration::from_secs(3600)
            }
            _ => Duration::from_millis(50),
        };
        let message = rx.recv_timeout(delay);
        driver.tick();
        match message {
            Ok(Message::Exit(done)) => {
                if let Phase::Inserting(d) = &driver.phase {
                    d.permit.revoke();
                }
                driver.opening.store(true, Ordering::Release);
                drop(driver);
                let _ = done.send(());
                break;
            }
            Err(mpsc::RecvTimeoutError::Disconnected) => break,
            Ok(Message::Control(turn, key)) => {
                if turn == driver.turn {
                    driver.key(key)
                }
            }
            Ok(Message::Copied(turn)) => {
                if turn == driver.turn {
                    if let Phase::Feedback { until, waits, .. } = &mut driver.phase {
                        *until = Some(Instant::now() + Duration::from_millis(1500));
                        *waits = false;
                    }
                }
            }
            Ok(Message::Hovered(turn, over)) => {
                if turn == driver.turn {
                    driver.hovered(over)
                }
            }
            Err(mpsc::RecvTimeoutError::Timeout) => (),
            Ok(Message::Key(key)) => driver.key(key),
            Ok(Message::Caption(id, s)) => {
                if id == driver.turn
                    && matches!(driver.phase, Phase::Recording(_) | Phase::Processing)
                {
                    driver.host.present(Update::Caption(s));
                }
            }
            Ok(Message::Writing(id)) => {
                if id == driver.turn {
                    let action = driver.pending.get(&id).map(|p| p.request.action);
                    match (&driver.phase, action) {
                        (Phase::Grace(_), Some("ask")) => {
                            driver.phase = Phase::Processing;
                            driver.host.present(Update::Processing);
                        }
                        (Phase::Processing, Some("dictate")) => {
                            driver.host.present(Update::Writing);
                        }
                        _ => (),
                    }
                }
            }
            Ok(Message::Opened(id, result))
                if id == driver.turn && matches!(driver.phase, Phase::Opening(_)) =>
            {
                match result {
                    Ok(c) => {
                        driver.phase = Phase::Recording(c);
                        driver.last_tick = SystemTime::now();
                    }
                    Err(e) => driver.fault(e),
                }
            }
            Ok(Message::Opened(..)) => (),
            Ok(Message::Final(id, result)) => driver.complete(id, result),
            Ok(Message::Inserted(id, result)) if id == driver.turn => driver.inserted(result),
            Ok(Message::ReadLate(id))
                if id == driver.turn
                    && matches!(driver.phase, Phase::Feedback { paste: true, .. }) =>
            {
                driver.idle()
            }
            Ok(Message::Inserted(..) | Message::ReadLate(_)) => (),
        }
    });
}

impl Driver {
    fn new(app: App, tx: Sender<Message>) -> Self {
        Driver {
            core: app.core.clone(),
            maintenance: app.maintenance.clone(),
            host: Host::new(app),
            tx,
            turn: 0,
            phase: Phase::Idle,
            pending: BTreeMap::new(),
            last_display: Instant::now(),
            last_tick: SystemTime::now(),
            opening: Arc::default(),
        }
    }
    fn idle(&mut self) {
        self.phase = Phase::Idle;
        self.host.present(Update::Idle);
    }
    fn notice(&mut self, feedback: Feedback) {
        // The clipboard has the text of a failed paste. When copying failed too,
        // the card may be the only place that has it, so that one stays.
        let waits = matches!(&feedback, Feedback::Paste { detail, .. }
            if !matches!(detail.as_str(), "copy_failed" | "selection_error"));
        let until = match feedback {
            Feedback::Empty | Feedback::FormattedEmpty => {
                Some(Instant::now() + Duration::from_millis(1500))
            }
            Feedback::Paste { .. } if waits => Some(Instant::now() + READING),
            Feedback::Paste { .. }
            | Feedback::TranslationError { .. }
            | Feedback::Answer { .. } => None,
            _ => Some(Instant::now() + READING),
        };
        self.phase = Phase::Feedback {
            paste: matches!(feedback, Feedback::Paste { .. }),
            until,
            waits,
        };
        self.host.present(Update::Feedback(feedback));
    }
    fn hovered(&mut self, over: bool) {
        if let Phase::Feedback {
            until, waits: true, ..
        } = &mut self.phase
        {
            *until = (!over).then(|| Instant::now() + READING);
        }
    }
    fn fault(&mut self, detail: String) {
        self.host.log(
            "error",
            if matches!(self.phase, Phase::Processing | Phase::Grace(_)) {
                "recognition_error"
            } else {
                "capture_error"
            },
        );
        self.notice(Feedback::Error(detail))
    }
    fn cancel(&mut self) {
        self.opening.store(true, Ordering::Release);
        if let Phase::Inserting(d) = &self.phase {
            d.permit.revoke();
        }
        if let Phase::Recording(capture) = &mut self.phase {
            // Drain queued samples without sending them on to a streaming
            // recognizer. Even a microphone fault can leave usable audio.
            let _ = capture.close(false);
            let prefs = &capture.request.prefs;
            if capture.samples.len() >= MINIMUM
                && prefs.history_enabled
                && prefs.audio_retention_enabled
            {
                let mut record = Record::new(prefs, capture.samples.len(), capture.request.action);
                record.status = "canceled".into();
                match self.core.store.begin(prefs, &mut record, &capture.samples) {
                    Err(_) => self.host.history(History::RecordingFailed),
                    Ok(()) if record.has_audio => self.host.history(History::Changed),
                    Ok(()) => (),
                }
            }
        } else if matches!(self.phase, Phase::Processing | Phase::Grace(_)) {
            // Unlike starting another turn during grace, explicit cancellation
            // settles this one. Even a final already in the queue is ignored.
            if let Some(p) = self.pending.remove(&self.turn) {
                p.cancel.cancel();
                if p.archived {
                    if self.core.store.cancel_processing(&p.original.id).is_err() {
                        self.host.history(History::RecordingFailed);
                    }
                    self.host.history(History::Changed);
                }
            }
        }
        self.idle();
    }
    fn key(&mut self, key: Key) {
        if let Some(turn) = key.turn {
            if turn != self.turn || matches!(self.phase, Phase::Idle) {
                return;
            }
            // A final may have arrived between the two threads. Never hide
            // fresh feedback for an Escape intended for the recording.
            if matches!(self.phase, Phase::Feedback { .. }) != (key.action == "dismiss") {
                return;
            }
            if key.action == "cancel-hint" {
                self.host
                    .present(Update::CancelHint(key.edge == Edge::Down));
                return;
            }
        }
        if key.action == "copy" {
            if key.edge == Edge::Down && matches!(self.phase, Phase::Feedback { .. }) {
                if let Err(err) = self.host.app.copy_result(self.turn) {
                    self.host.present(Update::CopyFailed(err));
                }
            }
            return;
        }
        if let Some(id) = key.action.strip_prefix("preset:") {
            if key.edge == Edge::Down {
                if let Err(err) = self.host.app.choose_preset(id) {
                    if matches!(self.phase, Phase::Idle) {
                        self.fault(err);
                    }
                }
            }
            return;
        }
        if key.action == "toggle-ai" {
            if let Phase::Recording(c) = &mut self.phase {
                if key.edge == Edge::Down {
                    c.session.toggle_cleanup(&mut c.request.prefs);
                }
            }
            return;
        }
        if key.action == "toggle-default-ai" && key.edge == Edge::Down {
            if let Err(err) = self.host.app.toggle_ai() {
                if matches!(self.phase, Phase::Idle) {
                    self.fault(err)
                }
            }
            return;
        }
        match gesture(&self.phase, &key) {
            Gesture::Ignore => (),
            Gesture::Cancel => self.cancel(),
            Gesture::Stop => self.stop(),
            Gesture::Start => {
                let Ok(guard) = self.maintenance.clone().try_read_owned() else {
                    return self.fault("Please finish the current operation first".into());
                };
                if let Phase::Inserting(d) = &self.phase {
                    d.permit.revoke();
                }
                let (prefs, lease) = match self.host.app.recognition_settings() {
                    Ok((p, lease)) => (Arc::new(p), lease),
                    Err(e) => return self.fault(e),
                };
                let action = match key.action.as_str() {
                    "ask" => "ask",
                    "translate" => "translate",
                    _ => "dictate",
                };
                self.turn += 1;
                let id = self.turn;
                self.host.present(Update::Turn {
                    id,
                    action,
                    prefs: &prefs,
                });
                let hold = key.action == "hold";
                let request = Request {
                    prefs,
                    action,
                    hold,
                    lease,
                    _guard: guard,
                };
                if let Err(e) = self.core.models.ready_for_capture(&request.prefs) {
                    return self.fault(e);
                }
                if let Some(lease) = &request.lease {
                    drop(crate::models::preload_turn(
                        &self.core,
                        lease,
                        &request.prefs,
                    ));
                }
                self.opening = Arc::default();
                self.phase = Phase::Opening(hold);
                self.host.present(Update::Preparing);
                self.last_display = Instant::now();
                let target = Capture::target(&request);
                let plan = Plan::new(&request.prefs, action, target.as_ref());
                let session = match Session::new(&request.prefs, plan, Some((self.tx.clone(), id)))
                {
                    Ok(session) => session,
                    Err(e) => return self.fault(e),
                };
                let cancel = self.opening.clone();
                let tx = self.tx.clone();
                thread::spawn(move || {
                    let _ = tx.send(Message::Opened(
                        id,
                        Capture::open(
                            request,
                            #[cfg(windows)]
                            target,
                            cancel,
                            session,
                        ),
                    ));
                });
            }
        }
    }
    fn tick(&mut self) {
        let now = Instant::now();
        let last = mem::replace(&mut self.last_tick, SystemTime::now());
        if let Phase::Recording(c) = &mut self.phase {
            if last.elapsed().is_ok_and(|d| d > Duration::from_secs(6)) {
                self.notice(Feedback::Interrupted);
                return;
            }
            if let Err(err) = c.drain(true) {
                return self.fault(err);
            }
            if c.mute_at.is_some_and(|at| now >= at) {
                c.mute_at = None;
                c.output = platform::mute_output().ok();
            }
            if c.last_audio.elapsed() >= Duration::from_secs(5) {
                return self
                    .fault("No microphone data. Check the input device and permissions.".into());
            }
            if c.zeros >= 48_000 {
                if c.input
                    .as_ref()
                    .and_then(|s| s.device_id.as_deref())
                    .is_some_and(platform::input_muted)
                {
                    return self.notice(Feedback::Muted);
                }
                c.zeros = 32_000;
            }
            if c.started.elapsed() >= Duration::from_secs(MAX_SECONDS.into())
                || c.samples.len() >= LIMIT
            {
                return self.stop();
            }
            if !c.samples.is_empty() && self.last_display.elapsed() >= Duration::from_millis(45) {
                self.host.present(Update::Recording {
                    elapsed_ms: c.started.elapsed().as_millis() as u64,
                    level: c.level,
                    cleanup: c.session.cleanup(&c.request.prefs),
                });
                self.last_display = Instant::now();
            }
        }
        match &self.phase {
            Phase::Processing
                if self.pending.get(&self.turn).is_some_and(|p| {
                    let (grace_at, wall_grace) = p.clock.deadline();
                    now >= grace_at || SystemTime::now() >= wall_grace
                }) =>
            {
                self.phase = Phase::Grace(GRACE.as_secs());
                self.host.present(Update::Grace(GRACE.as_secs()));
            }
            Phase::Grace(previous) => {
                if let Some(p) = self.pending.get(&self.turn) {
                    let (grace_at, wall_grace) = p.clock.deadline();
                    let remaining = (grace_at + GRACE)
                        .saturating_duration_since(now)
                        .min(
                            (wall_grace + GRACE)
                                .duration_since(SystemTime::now())
                                .unwrap_or_default(),
                        )
                        .as_millis()
                        .div_ceil(1000) as u64;
                    if remaining != *previous {
                        self.phase = Phase::Grace(remaining);
                        self.host.present(Update::Grace(remaining));
                    }
                }
            }
            Phase::Inserting(d) if d.permit.expired(now) => {
                self.inserted(if d.permit.awaiting_copy() {
                    Insertion::CopyFailed
                } else {
                    Insertion::Unconfirmed
                })
            }
            Phase::Feedback {
                until: Some(until), ..
            } if now >= *until => self.idle(),
            _ => (),
        }
        while let Some((&id, _)) = self
            .pending
            .iter()
            .find(|(_, item)| item.disposition(false, now) == Disposition::Timeout)
        {
            self.complete(id, Err("processing_timeout".into()));
        }
    }
    fn stop(&mut self) {
        let Phase::Recording(mut capture) = mem::replace(&mut self.phase, Phase::Idle) else {
            return;
        };
        if let Err(err) = capture.close(true) {
            return self.fault(err);
        }
        let count = capture.samples.len();
        if count < MINIMUM {
            return self.idle();
        }
        self.phase = Phase::Processing;
        self.host.present(Update::Processing);
        let core = self.core.clone();
        let prefs = capture.request.prefs.clone();
        let mut record = Record::new(&prefs, count, capture.request.action);
        let stored = core.store.begin(&prefs, &mut record, &capture.samples);
        let archived = prefs.history_enabled && stored.is_ok();
        if stored.is_err() {
            self.host.history(History::RecordingFailed);
        }
        if archived {
            self.host.history(History::Changed);
        }
        let id = self.turn;
        let cancel = tokio_util::sync::CancellationToken::new();
        let clock = Arc::new(TurnClock::new(timeout(count, &prefs.work_mode)));
        let job = Job {
            prefs,
            samples: capture.samples,
            session: capture.session,
            record: record.clone(),
            cancel: cancel.clone(),
            lease: capture.request.lease.take(),
        };
        self.pending.insert(
            id,
            Pending {
                request: capture.request,
                #[cfg(windows)]
                target: capture.target,
                original: record,
                archived,
                cancel,
                clock: clock.clone(),
            },
        );
        let tx = self.tx.clone();
        thread::spawn(move || {
            let result = job.run_until(&core, Some(&clock));
            let _ = clock.arrival.set((Instant::now(), SystemTime::now()));
            let _ = tx.send(Message::Final(id, result));
        });
    }
    fn complete(&mut self, id: Turn, result: Result<ResultText, String>) {
        // Removing the pending entry settles it exactly once, including timeouts and duplicates.
        let Some(mut p) = self.pending.remove(&id) else {
            return;
        };
        let active = self.turn == id && matches!(self.phase, Phase::Processing | Phase::Grace(_));
        let decision = p.disposition(active, Instant::now());
        let result = if decision == Disposition::Timeout {
            p.cancel.cancel();
            Err("processing_timeout".into())
        } else {
            result
        };
        if let Ok(r) = &result {
            if r.record.meta.get("aiStatus").is_some_and(|v| v == "failed") {
                self.host.log("warn", "ai_error");
            }
        }
        if let Err(e) = &result {
            p.original.status = if decision == Disposition::Timeout {
                "processing_timeout"
            } else {
                "failed"
            }
            .into();
            p.original.meta.insert("error".into(), e.clone().into());
        }
        if p.archived {
            let record = result.as_ref().map(|r| &r.record).unwrap_or(&p.original);
            if self.core.store.finish(record).is_err() {
                self.host.history(History::ResultFailed);
            }
            self.host.history(History::Changed);
        }
        if !active {
            return;
        }
        let mut action_error = None;
        let final_text = match result {
            Err(_) if decision == Disposition::Timeout => {
                self.host.log("warn", "timeout");
                return self.notice(Feedback::Timeout);
            }
            Err(err) => return self.fault(err),
            Ok(r) if r.formatted_empty() => return self.notice(Feedback::FormattedEmpty),
            Ok(r) if r.text.is_empty() => return self.notice(Feedback::Empty),
            Ok(r) if r.record.status == "translation_error" => {
                let msg = if r
                    .record
                    .meta
                    .get("aiReason")
                    .is_some_and(|s| s == "not_configured")
                {
                    "translate_no_ai"
                } else {
                    "translate_failed"
                };
                action_error = Some(msg);
                r.text
            }
            Ok(r) if r.record.status == "ask_error" => {
                return self.fault(
                    if r.record
                        .meta
                        .get("aiReason")
                        .is_some_and(|s| s == "not_configured")
                    {
                        "ask_no_ai"
                    } else {
                        "Could not get an answer"
                    }
                    .into(),
                )
            }
            Ok(r) if r.record.status == "selection_error" => {
                action_error = Some("selection_error");
                r.text
            }
            Ok(r) if p.request.action == "ask" => {
                return self.notice(Feedback::Answer {
                    text: r.text,
                    question: r.record.asr_text,
                    sources: r.sources,
                });
            }
            Ok(r) => r.text,
        };
        let prefs = p.request.prefs;
        let permit = Arc::new(Permit::for_text(&prefs.paste_method, final_text.len()));
        self.phase = Phase::Inserting(Delivery {
            permit: permit.clone(),
            text: final_text.clone(),
            action_error,
        });
        self.host.present(Update::Inserting);
        let tx = self.tx.clone();
        thread::spawn(move || {
            use platform::Destination::*;
            // Never replace a selection with an unsuccessful edit instruction.
            let destination = if action_error.is_some() {
                CopyOnly
            } else {
                #[cfg(target_os = "macos")]
                {
                    Cursor(&prefs.paste_method)
                }
                #[cfg(windows)]
                {
                    p.target.as_ref().map_or(CopyOnly, Editor)
                }
            };
            let delivery =
                platform::insert(destination, &final_text, prefs.protect_clipboard, &*permit);
            if tx.send(Message::Inserted(id, delivery.outcome)).is_ok() && delivery.read_late() {
                let _ = tx.send(Message::ReadLate(id));
            }
        });
    }
    fn inserted(&mut self, result: Insertion) {
        if !matches!(self.phase, Phase::Inserting(_)) {
            return;
        }
        let Phase::Inserting(d) = mem::replace(&mut self.phase, Phase::Idle) else {
            unreachable!()
        };
        if result == Insertion::CopyFailed {
            self.host.log("warn", "copy_failed");
        } else if matches!(result, Insertion::Blocked | Insertion::Unconfirmed)
            && d.action_error.is_none()
        {
            self.host.log("warn", "paste_failed");
        }
        if !d.finish(result) {
            return self.idle();
        }
        self.notice(match d.action_error {
            Some("selection_error") => Feedback::Paste {
                text: d.text,
                detail: "selection_error".into(),
            },
            Some(msg) => Feedback::TranslationError {
                text: d.text,
                detail: msg.into(),
            },
            None => Feedback::Paste {
                text: d.text,
                detail: match result {
                    Insertion::CopyFailed => "copy_failed",
                    Insertion::Blocked => "blocked",
                    _ => "",
                }
                .into(),
            },
        });
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn key(name: &str, edge: Edge) -> Key {
        Key {
            action: name.into(),
            edge,
            turn: None,
        }
    }
    #[test]
    fn queued_escape_cannot_cancel_the_next_turn_or_dismiss_a_new_result() {
        let folder = tempfile::tempdir().unwrap();
        let (app, _) = crate::app::tests::copying(folder.path());
        let mut driver = Driver::new(app, mpsc::channel().0);
        let escape = |turn, name| Key {
            turn: Some(turn),
            ..key(name, Edge::Down)
        };
        driver.turn = 2;
        driver.phase = Phase::Processing;
        driver.host.present(Update::Processing);
        driver.key(escape(1, "cancel-hint"));
        driver.key(escape(1, "cancel"));
        assert!(!driver.host.app.session().cancel_hint);
        assert!(matches!(driver.phase, Phase::Processing));
        driver.key(escape(2, "cancel-hint"));
        assert!(driver.host.app.session().cancel_hint);
        driver.notice(Feedback::Empty);
        driver.key(escape(2, "cancel"));
        assert!(!driver.host.app.session().cancel_hint);
        assert!(matches!(driver.phase, Phase::Feedback { .. }));
        driver.key(escape(2, "dismiss"));
        assert!(matches!(driver.phase, Phase::Idle));
    }

    /// The listener only sends it when it may, such as for selected text.
    #[test]
    fn the_copy_key_works_for_every_result() {
        let folder = tempfile::tempdir().unwrap();
        let (app, copied) = crate::app::tests::copying(folder.path());
        let mut driver = Driver::new(app, mpsc::channel().0);
        driver.key(key("copy", Edge::Down));
        assert!(copied.lock().unwrap().is_empty(), "nothing to copy");
        driver.notice(Feedback::Answer {
            text: "answer".into(),
            question: String::new(),
            sources: Vec::new(),
        });
        driver.key(key("copy", Edge::Down));
        assert_eq!(*copied.lock().unwrap(), ["answer"]);
    }

    #[test]
    fn translation_only_reads_the_selection_for_windows_delivery() {
        let p = Preferences {
            ai_enabled: true,
            context_aware_writing_enabled: true,
            ..Preferences::default()
        };
        assert_eq!(
            Capture::target_read(&p, "translate"),
            if cfg!(windows) {
                platform::TextRead::Selection
            } else {
                platform::TextRead::None
            }
        );
        assert_eq!(
            crate::policy::text_read(&p, "translate"),
            platform::TextRead::None
        );
    }

    #[test]
    fn paste_feedback_never_depends_on_history_or_repeats() {
        for (result, card) in [
            (Insertion::Confirmed, false),
            (Insertion::Quiet, false),
            (Insertion::Blocked, true),
            (Insertion::Unconfirmed, true),
            (Insertion::CopyFailed, true),
        ] {
            let d = Delivery {
                permit: Arc::new(Permit::new(Instant::now())),
                text: "dictation".into(),
                action_error: None,
            };
            assert_eq!(d.finish(result), card);
            assert!(!d.finish(result));
        }
    }

    #[test]
    fn a_failed_paste_leaves_by_itself_unless_the_pointer_is_on_it() {
        let folder = tempfile::tempdir().unwrap();
        let (app, _) = crate::app::tests::copying(folder.path());
        let mut driver = Driver::new(app, mpsc::channel().0);
        let left = |driver: &Driver| match driver.phase {
            Phase::Feedback { until, .. } => until.map(|t| t - Instant::now()),
            _ => panic!("no card"),
        };
        let paste = |detail: &str| Feedback::Paste {
            text: "dictation".into(),
            detail: detail.into(),
        };
        for detail in ["", "blocked"] {
            driver.notice(paste(detail));
            assert!(left(&driver).unwrap() <= READING);
            driver.hovered(true);
            assert_eq!(left(&driver), None);
            driver.hovered(false);
            assert!(left(&driver).unwrap() > READING / 2, "it starts over");
        }
        if let Phase::Feedback { until, .. } = &mut driver.phase {
            *until = Some(Instant::now());
        }
        driver.tick();
        assert!(matches!(driver.phase, Phase::Idle));

        for detail in ["copy_failed", "selection_error"] {
            driver.notice(paste(detail));
            driver.hovered(false);
            assert_eq!(left(&driver), None, "{detail} stays");
        }
        driver.notice(Feedback::Empty);
        driver.hovered(true);
        assert!(left(&driver).is_some(), "only a failed paste waits");
    }

    fn request(app: &App) -> Request {
        Request {
            prefs: Arc::default(),
            action: "dictate",
            hold: false,
            lease: None,
            _guard: app.maintenance.clone().try_read_owned().unwrap(),
        }
    }

    #[test]
    fn canceled_capture_keeps_the_tail_without_starting_recognition() {
        for count in [MINIMUM - 1, MINIMUM] {
            let folder = tempfile::tempdir().unwrap();
            let (app, _) = crate::app::tests::copying(folder.path());
            let mut driver = Driver::new(app.clone(), mpsc::channel().0);
            let (tx, rx) = mpsc::channel();
            tx.send(InputEvent::Samples(vec![2, 3])).unwrap();
            let request = request(&app);
            let prefs = &request.prefs;
            let session = Session::new(prefs, Plan::new(prefs, "dictate", None), None).unwrap();
            driver.phase = Phase::Recording(Box::new(Capture {
                request,
                #[cfg(windows)]
                target: None,
                input: None,
                session,
                output: None,
                mute_at: None,
                rx,
                started: Instant::now(),
                last_audio: Instant::now(),
                samples: vec![1; count - 2],
                level: 0.,
                zeros: 0,
            }));
            driver.cancel();
            assert!(matches!(driver.phase, Phase::Idle));
            assert!(driver.pending.is_empty());
            let mut entries = app.core.store.list(1, 0).unwrap();
            if count < MINIMUM {
                assert!(entries.is_empty());
                continue;
            }
            let saved = entries.pop().unwrap();
            assert_eq!(saved.status, "canceled");
            let pcm = crate::store::read_pcm(&app.recording(&saved.id).unwrap()).unwrap();
            assert_eq!(&pcm[MINIMUM - 2..], &[2, 3]);
        }
    }

    #[test]
    fn empty_notice_distinguishes_formatting_from_silence() {
        let folder = tempfile::tempdir().unwrap();
        let (app, _) = crate::app::tests::copying(folder.path());
        let mut driver = Driver::new(app.clone(), mpsc::channel().0);
        for (raw, detail) in [("……", "formatted"), ("", "")] {
            driver.phase = Phase::Processing;
            driver.pending.insert(
                driver.turn,
                Pending {
                    clock: Arc::new(TurnClock::new(Duration::from_secs(10))),
                    cancel: tokio_util::sync::CancellationToken::new(),
                    archived: false,
                    original: Record::default(),
                    #[cfg(windows)]
                    target: None,
                    request: request(&app),
                },
            );
            driver.complete(
                driver.turn,
                Ok(ResultText {
                    text: String::new(),
                    record: Record {
                        asr_text: raw.into(),
                        ..Default::default()
                    },
                    sources: Vec::new(),
                }),
            );
            let view = app.session();
            assert_eq!(view.phase, crate::Phase::Empty);
            assert_eq!(view.detail, detail);
        }
    }

    #[test]
    fn canceled_recognition_ignores_even_a_queued_final() {
        for phase in [Phase::Processing, Phase::Grace(1)] {
            let folder = tempfile::tempdir().unwrap();
            let (app, copied) = crate::app::tests::copying(folder.path());
            let mut driver = Driver::new(app.clone(), mpsc::channel().0);
            let request = request(&app);
            let mut record = Record::new(&request.prefs, MINIMUM, request.action);
            app.core
                .store
                .begin(&request.prefs, &mut record, &[1; MINIMUM])
                .unwrap();
            let cancel = tokio_util::sync::CancellationToken::new();
            driver.phase = phase;
            driver.pending.insert(
                driver.turn,
                Pending {
                    clock: Arc::new(TurnClock::new(Duration::from_secs(10))),
                    cancel: cancel.clone(),
                    archived: true,
                    original: record.clone(),
                    #[cfg(windows)]
                    target: None,
                    request,
                },
            );
            driver.cancel();
            assert!(cancel.is_cancelled());
            record.status = "done".into();
            record.asr_text = "late words".into();
            driver.complete(
                driver.turn,
                Ok(ResultText {
                    text: record.asr_text.clone(),
                    record,
                    sources: Vec::new(),
                }),
            );
            assert!(matches!(driver.phase, Phase::Idle));
            assert!(copied.lock().unwrap().is_empty());
            let saved = app.core.store.list(1, 0).unwrap().pop().unwrap();
            assert_eq!(saved.status, "canceled");
            assert!(saved.asr_text.is_empty());
            assert!(app.recording(&saved.id).is_ok());
        }
    }

    #[test]
    fn ready_cue_gets_time_to_play_before_muting_output() {
        assert_eq!(mute_delay(true, true), Some(Duration::from_millis(300)));
        assert_eq!(mute_delay(true, false), Some(Duration::ZERO));
        assert_eq!(mute_delay(false, true), None);
    }
    #[test]
    fn hold_and_toggle_do_not_steal_the_other_recording() {
        assert_eq!(
            gesture(&Phase::Idle, &key("hold", Edge::Up)),
            Gesture::Ignore
        );
        for hold in [false, true] {
            let phase = Phase::Opening(hold);
            assert_eq!(
                gesture(&phase, &key("hold", Edge::Up)),
                if hold {
                    Gesture::Cancel
                } else {
                    Gesture::Ignore
                }
            );
            assert_eq!(
                gesture(&phase, &key("toggle", Edge::Down)),
                if hold {
                    Gesture::Ignore
                } else {
                    Gesture::Cancel
                }
            );
            assert_eq!(gesture(&phase, &key("cancel", Edge::Down)), Gesture::Cancel);
        }
        assert_eq!(
            gesture(&Phase::Processing, &key("toggle", Edge::Down)),
            Gesture::Ignore
        );
        assert_eq!(
            gesture(&Phase::Grace(GRACE.as_secs()), &key("toggle", Edge::Down)),
            Gesture::Start
        );
    }
    #[test]
    fn a_late_result_can_be_kept_without_permission_to_paste() {
        let clock = Arc::new(TurnClock::new(Duration::ZERO));
        let grace_at = clock.speech.0;
        let pending = Pending {
            clock,
            cancel: tokio_util::sync::CancellationToken::new(),
            archived: true,
            original: Record::default(),
            #[cfg(windows)]
            target: None,
            request: Request {
                prefs: Arc::default(),
                action: "dictate",
                hold: false,
                lease: None,
                _guard: Arc::new(tokio::sync::RwLock::new(()))
                    .try_read_owned()
                    .unwrap(),
            },
        };
        let mut book = BTreeMap::from([(1, pending)]);
        let mut turn = book.remove(&1).unwrap();
        assert_eq!(
            turn.disposition(true, grace_at + Duration::from_secs(14)),
            Disposition::Deliver
        );
        assert_eq!(turn.disposition(false, grace_at), Disposition::ArchiveOnly);
        assert_eq!(
            turn.disposition(true, grace_at + GRACE),
            Disposition::Timeout
        );
        Arc::get_mut(&mut turn.clock).unwrap().speech.1 = SystemTime::now() - GRACE;
        assert!(turn.clock.begin_answer().is_err());
        assert_eq!(turn.disposition(true, grace_at), Disposition::Timeout);
        // The worker reported its result before the cutoff. Another turn's
        // accessibility provider blocked this queue until after it expired.
        turn.clock.arrival.set(turn.clock.speech).unwrap();
        assert_eq!(
            turn.disposition(false, grace_at + GRACE),
            Disposition::ArchiveOnly
        );
        assert!(book.remove(&1).is_none());

        turn.request.action = "ask";
        turn.clock = Arc::new(TurnClock::new(Duration::ZERO));
        turn.clock.begin_answer().unwrap();
        assert_eq!(
            turn.disposition(true, grace_at + Duration::from_secs(50)),
            Disposition::Deliver
        );
        assert_eq!(
            turn.disposition(true, turn.clock.deadline().0 + GRACE),
            Disposition::Timeout
        );
    }
}
