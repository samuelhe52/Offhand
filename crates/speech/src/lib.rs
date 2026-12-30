mod audio;
mod decoder;

use std::{
    path::PathBuf,
    sync::{Arc, Condvar, Mutex, MutexGuard},
    thread::{self, JoinHandle},
    time::{Duration, Instant, SystemTime},
};

use audio::Clip;
use decoder::{Decoder, Request};

pub use audio::{analyze, Analysis};
pub use decoder::devices;

#[derive(Clone, Debug)]
pub struct Config {
    pub path: PathBuf,
    pub model: String,
    pub language: String,
    pub accelerator: String,
    pub device: String,
}

impl Config {
    // A language change is a new run option, not a reason to reload weights.
    fn same_model(&self, other: &Self) -> bool {
        self.path == other.path
            && self.model == other.model
            && self.accelerator == other.accelerator
            && (self.accelerator == "cpu" || self.device == other.device)
    }
}

#[derive(Clone, Copy)]
struct Stamp {
    monotonic: Instant,
    wall: SystemTime,
}

impl Stamp {
    fn now() -> Self {
        Self {
            monotonic: Instant::now(),
            wall: SystemTime::now(),
        }
    }

    fn since(self, start: Self) -> Duration {
        // Instant can pause while asleep on macOS. Count that time too, but
        // don't let a backwards wall-clock correction extend the timer.
        self.monotonic
            .saturating_duration_since(start.monotonic)
            .max(self.wall.duration_since(start.wall).unwrap_or_default())
    }
}

/// Only short bookkeeping runs under this lock. A decoder moves out for the
/// entire native operation, leaving its identity visible to status queries.
struct State<T> {
    selected: Option<Config>,
    ready: Option<T>,
    epoch: u64,
    idle: Option<Duration>,
    ended: Stamp,
    leases: usize,
    retired_epoch: Option<u64>,
    closed: bool,
}

impl<T> State<T> {
    fn new() -> Self {
        Self {
            selected: None,
            ready: None,
            epoch: 0,
            idle: None,
            ended: Stamp::now(),
            leases: 0,
            retired_epoch: None,
            closed: false,
        }
    }

    fn remaining(&self, now: Stamp) -> Option<Duration> {
        if self.leases != 0 || self.ready.is_none() {
            return None;
        }
        if self.retired_epoch.is_some() {
            return Some(Duration::ZERO);
        }
        self.idle
            .map(|delay| delay.saturating_sub(now.since(self.ended)))
    }

    fn remove(&mut self) -> Option<T> {
        self.selected = None;
        self.retired_epoch = None;
        self.ready.take()
    }

    fn expire(&mut self, now: Stamp) -> Option<T> {
        if self.remaining(now) == Some(Duration::ZERO) {
            self.remove()
        } else {
            None
        }
    }

    fn unload(&mut self) -> Option<T> {
        // Never let an already queued preload or a late completion resurrect
        // a model after the user left local mode.
        let previous = self.epoch;
        self.epoch += 1;
        // After shutdown, even existing leases can no longer start a decode.
        if !self.closed && self.leases != 0 && self.ready.is_some() {
            self.retired_epoch.get_or_insert(previous);
            None
        } else {
            self.remove()
        }
    }

    fn checkout(&mut self, epoch: u64, config: &Config, now: Stamp) -> (Option<T>, Option<T>) {
        let matches = self
            .selected
            .as_ref()
            .is_some_and(|key| key.same_model(config));
        if epoch != self.epoch {
            // A stale turn may consume its own retired session, never the
            // current selection. finish() drops it instead of republishing it.
            return if matches && self.retired_epoch == Some(epoch) {
                (self.remove(), None)
            } else {
                (None, None)
            };
        }
        if matches && self.remaining(now) != Some(Duration::ZERO) {
            self.retired_epoch = None;
            (self.ready.take(), None)
        } else {
            (None, self.remove())
        }
    }

    fn finish(&mut self, epoch: u64, decoder: Option<T>, now: Stamp) -> Option<T> {
        if self.epoch != epoch {
            return decoder;
        }
        self.ended = now;
        self.ready = decoder;
        self.expire(now)
    }
}

struct Cache<T> {
    state: Mutex<State<T>>,
    changed: Condvar,
    compute: Mutex<()>,
}

impl<T> Cache<T> {
    fn new() -> Self {
        Self {
            state: Mutex::new(State::new()),
            changed: Condvar::new(),
            compute: Mutex::new(()),
        }
    }

    fn lock(&self) -> MutexGuard<'_, State<T>> {
        self.state.lock().unwrap()
    }

    // Release native resources only after giving back the state lock. Native
    // teardown can itself synchronize with a GPU and must not freeze the UI.
    fn update(&self, change: impl FnOnce(&mut State<T>) -> Option<T>) -> u64 {
        let mut state = self.lock();
        let retired = change(&mut state);
        let epoch = state.epoch;
        drop(state);
        self.changed.notify_one();
        drop(retired);
        epoch
    }

    fn watch(&self) {
        let mut state = self.lock();
        while !state.closed {
            match state.remaining(Stamp::now()) {
                None => state = self.changed.wait(state).unwrap(),
                Some(Duration::ZERO) => {
                    let retired = state.remove();
                    drop(state);
                    drop(retired);
                    state = self.lock();
                }
                Some(left) => {
                    // Condvar timeouts may stop during system sleep. Reconcile
                    // wall time within one second of wake, but always wait only
                    // the exact remainder near expiry. No wakeups in Never mode.
                    let wait = left.min(Duration::from_secs(1));
                    state = self.changed.wait_timeout(state, wait).unwrap().0;
                }
            }
        }
    }
}

/// A capture or History operation can span several uses of the same model.
#[must_use = "keep the lease until the turn finishes"]
pub struct Lease {
    cache: Arc<Cache<Decoder>>,
    epoch: u64,
}

impl Lease {
    /// Load this turn's model before its audio is complete, even if it will be
    /// released right after use. The ticket does not extend the lease.
    pub fn begin_preload(&self) -> Preload {
        Preload(self.epoch)
    }

    pub fn decode(
        &self,
        config: &Config,
        pcm: &[i16],
        analysis: Option<&Analysis>,
        vocabulary: Vec<String>,
        canceled: impl Fn() -> bool,
    ) -> Result<String, String> {
        match Clip::prepare(pcm, analysis)? {
            Some(clip) => {
                let request = Request::Decode(clip, vocabulary, &canceled);
                self.cache
                    .invoke(config, false, self.epoch, &canceled, |slot, loaded| {
                        Decoder::process(slot, config, request, loaded)
                    })
            }
            None => Ok(String::new()),
        }
    }
}

impl Drop for Lease {
    fn drop(&mut self) {
        self.cache.update(|state| {
            state.leases -= 1;
            state.expire(Stamp::now())
        });
    }
}

/// Selection generation captured before looking up or verifying weights.
pub struct Preload(u64);

/// One reusable native session. Only loads and inference queue behind one
/// another. Status, policy changes and explicit unloading never take that lock.
pub struct Engine {
    cache: Arc<Cache<Decoder>>,
    watcher: Mutex<Option<JoinHandle<()>>>,
}

impl Engine {
    pub fn new() -> Self {
        let cache = Arc::new(Cache::new());
        let timer = Arc::clone(&cache);
        let watcher = thread::spawn(move || timer.watch());
        Self {
            cache,
            watcher: Mutex::new(Some(watcher)),
        }
    }

    /// None keeps the model resident; zero releases after each use and
    /// disables speculative loading. Adjust the *original* idle interval.
    pub fn set_idle(&self, seconds: Option<u64>) {
        self.cache.update(|state| {
            state.idle = seconds.map(|n| Duration::from_secs(n.min(86_400)));
            state.expire(Stamp::now())
        });
    }

    pub fn hold(&self) -> Lease {
        let epoch = self.cache.update(|state| {
            let expired = state.expire(Stamp::now());
            state.leases += 1;
            expired
        });
        Lease {
            cache: Arc::clone(&self.cache),
            epoch,
        }
    }

    pub fn begin_preload(&self) -> Option<Preload> {
        let state = self.cache.lock();
        (!state.closed && state.idle != Some(Duration::ZERO)).then_some(Preload(state.epoch))
    }

    pub fn preload(&self, ticket: Preload, config: &Config) -> Result<(), String> {
        self.cache
            .invoke(
                config,
                true,
                ticket.0,
                || false,
                |slot, loaded| Decoder::process(slot, config, Request::Preload, loaded),
            )
            .map(|_| ())
    }

    pub fn transcribe(
        &self,
        config: &Config,
        pcm: &[i16],
        analysis: Option<&Analysis>,
    ) -> Result<String, String> {
        self.hold()
            .decode(config, pcm, analysis, Vec::new(), || false)
    }
}

impl<T> Cache<T> {
    // A decode that arrives during a preload waits here for that model.
    fn invoke(
        &self,
        config: &Config,
        preload: bool,
        epoch: u64,
        canceled: impl FnOnce() -> bool,
        process: impl FnOnce(&mut Option<T>, &mut dyn FnMut(bool)) -> Result<String, String>,
    ) -> Result<String, String> {
        let _serial = self.compute.lock().unwrap();
        if canceled() {
            return Err("Canceled".into());
        }
        let (mut current, retired) = {
            let mut state = self.lock();
            if state.closed {
                return if preload {
                    Ok(String::new())
                } else {
                    Err("Canceled".into())
                };
            }
            // In After each use mode only a live turn justifies loading early.
            let unused = state.idle == Some(Duration::ZERO) && state.leases == 0;
            if preload && (state.epoch != epoch || unused) {
                return Ok(String::new());
            }
            state.checkout(epoch, config, Stamp::now())
        };
        drop(retired);
        let result = process(&mut current, &mut |loaded| {
            let mut state = self.lock();
            if state.epoch == epoch {
                state.selected = loaded.then(|| config.clone());
            }
        });
        self.update(|state| state.finish(epoch, current, Stamp::now()));
        result
    }
}

impl Engine {
    /// AppKit may terminate without dropping application state. Finish GPU work
    /// and release residency sets before Metal's process-wide destructors run.
    pub fn shutdown(&self) {
        let _serial = self.cache.compute.lock().unwrap_or_else(|e| e.into_inner());
        self.cache.update(|state| {
            state.closed = true;
            state.unload()
        });
        if let Some(worker) = self.watcher.lock().unwrap().take() {
            let _ = worker.join();
        }
    }

    pub fn unload(&self) {
        self.cache.update(State::unload);
    }

    pub fn loaded(&self) -> Option<String> {
        let state = self.cache.lock();
        if state.remaining(Stamp::now()) == Some(Duration::ZERO) {
            self.cache.changed.notify_one();
            return None;
        }
        state.selected.as_ref().map(|c| c.model.clone())
    }
}

impl Default for Engine {
    fn default() -> Self {
        Self::new()
    }
}

impl Drop for Engine {
    fn drop(&mut self) {
        self.shutdown();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::mpsc;

    fn config(id: &str) -> Config {
        Config {
            path: format!("{id}.gguf").into(),
            model: id.into(),
            language: "auto".into(),
            accelerator: "auto".into(),
            device: String::new(),
        }
    }

    fn after(t: Stamp, seconds: u64) -> Stamp {
        let elapsed = Duration::from_secs(seconds);
        Stamp {
            monotonic: t.monotonic + elapsed,
            wall: t.wall + elapsed,
        }
    }

    fn resident(start: Stamp) -> State<u32> {
        let mut state = State::new();
        state.selected = Some(config("one"));
        state.finish(state.epoch, Some(1), start);
        state
    }

    #[test]
    fn recognition_waits_for_the_preload_of_its_turn_instead_of_loading_again() {
        // After each use must not discard the model before the turn needs it.
        for idle in [None, Some(60), Some(0)] {
            let cache = Cache::<u32>::new();
            let one = config("one");
            {
                let mut state = cache.lock();
                state.idle = idle.map(Duration::from_secs);
                state.leases = 1;
            }
            let (loading, started) = mpsc::channel();
            let (loaded, wait) = mpsc::channel::<()>();
            thread::scope(|s| {
                let (cache, one) = (&cache, &one);
                s.spawn(move || {
                    cache.invoke(
                        one,
                        true,
                        0,
                        || false,
                        |slot, mark_loaded| {
                            loading.send(()).unwrap();
                            wait.recv().unwrap();
                            *slot = Some(1);
                            mark_loaded(true);
                            Ok(String::new())
                        },
                    )
                });
                started.recv().unwrap();
                let decode = s.spawn(move || {
                    cache.invoke(
                        one,
                        false,
                        0,
                        || false,
                        |slot, _| Ok(format!("decoded with {slot:?}")),
                    )
                });
                thread::sleep(Duration::from_millis(20));
                assert!(!decode.is_finished());
                loaded.send(()).unwrap();
                assert_eq!(decode.join().unwrap().unwrap(), "decoded with Some(1)");
            });
        }
    }

    #[test]
    fn a_canceled_recording_leaves_its_preload_to_the_idle_policy() {
        let one = config("one");
        for (seconds, resident) in [(60, Some(1)), (0, None)] {
            let cache = Cache::<u32>::new();
            {
                let mut state = cache.lock();
                state.idle = Some(Duration::from_secs(seconds));
                state.leases = 1;
            }
            cache
                .invoke(
                    &one,
                    true,
                    0,
                    || false,
                    |slot, mark_loaded| {
                        *slot = Some(1);
                        mark_loaded(true);
                        cache.lock().leases -= 1;
                        Ok(String::new())
                    },
                )
                .unwrap();
            let mut state = cache.lock();
            assert_eq!(state.ready, resident);
            let ended = state.ended;
            assert_eq!(state.expire(after(ended, 60)), resident);
            assert!(state.selected.is_none());
        }
    }

    #[test]
    fn original_end_controls_never_custom_and_after_use() {
        let t = Stamp::now();
        let mut s = resident(t);
        assert_eq!(s.expire(after(t, 86_401)), None);
        for seconds in [1, 90, 86_400] {
            let mut s = resident(t);
            s.idle = Some(Duration::from_secs(seconds));
            assert_eq!(
                s.remaining(after(t, seconds - 1)),
                Some(Duration::from_secs(1))
            );
            assert_eq!(s.expire(after(t, seconds)), Some(1));
            assert!(s.selected.is_none());
        }
        s.idle = Some(Duration::ZERO);
        assert_eq!(s.expire(t), Some(1));
    }

    #[test]
    fn edits_and_suspend_use_elapsed_time_not_settings_time() {
        let t = Stamp::now();
        let mut s = resident(t);
        s.idle = Some(Duration::from_secs(90));
        let wake = Stamp {
            wall: after(t, 89).wall,
            ..t
        };
        assert_eq!(s.remaining(wake), Some(Duration::from_secs(1)));
        s.idle = Some(Duration::from_secs(180));
        assert_eq!(s.remaining(wake), Some(Duration::from_secs(91)));
        s.idle = Some(Duration::from_secs(30));
        assert_eq!(s.expire(wake), Some(1));
    }

    #[test]
    fn reuse_suspends_the_old_deadline_and_restarts_at_completion() {
        let t = Stamp::now();
        let mut s = resident(t);
        s.idle = Some(Duration::from_secs(90));
        let mut other_language = config("one");
        other_language.language = "zh".into();
        let (active, retired) = s.checkout(s.epoch, &other_language, after(t, 89));
        assert_eq!((active, retired), (Some(1), None));
        assert_eq!(s.expire(after(t, 95)), None);
        s.finish(s.epoch, active, after(t, 110));
        assert_eq!(s.expire(after(t, 199)), None);
        assert_eq!(s.expire(after(t, 200)), Some(1));
    }

    #[test]
    fn replacement_has_its_own_deadline_and_unload_invalidates_inflight_work() {
        let t = Stamp::now();
        let mut s = resident(t);
        s.idle = Some(Duration::from_secs(90));
        let new = config("two");
        assert_eq!(s.checkout(s.epoch, &new, after(t, 80)), (None, Some(1)));
        s.selected = Some(new.clone());
        s.finish(s.epoch, Some(2), after(t, 85));
        assert_eq!(s.expire(after(t, 90)), None);
        let ticket = s.epoch;
        let (active, _) = s.checkout(ticket, &new, after(t, 91));
        assert_eq!(active, Some(2));
        s.unload();
        assert_eq!(s.finish(ticket, active, after(t, 92)), Some(2));
        assert!(s.ready.is_none() && s.selected.is_none());
    }

    #[test]
    fn an_old_lease_can_consume_only_its_matching_retired_decoder() {
        let t = Stamp::now();
        let mut s = resident(t);
        let held = s.epoch;
        s.leases = 1;
        s.unload();
        s.unload();
        assert_eq!(s.checkout(held, &config("two"), t), (None, None));
        let (active, retired) = s.checkout(held, &config("one"), t);
        assert_eq!((active, retired), (Some(1), None));
        assert_eq!(s.finish(held, active, t), Some(1));
        assert!(s.ready.is_none() && s.selected.is_none());
    }

    #[test]
    fn an_old_lease_cannot_evict_a_reselected_or_newly_retired_model() {
        let t = Stamp::now();
        let mut s = resident(t);
        let old = s.epoch;
        s.leases = 2;
        s.unload();
        let current = s.epoch;
        let one = config("one");
        let (active, retired) = s.checkout(current, &one, t);
        assert_eq!((active, retired), (Some(1), None));
        s.finish(current, active, t);
        assert_eq!(s.checkout(old, &one, t), (None, None));
        assert_eq!(s.finish(old, Some(2), t), Some(2));
        s.unload();
        assert_eq!(s.checkout(old, &one, t), (None, None));
        assert_eq!(s.checkout(current, &one, t), (Some(1), None));
    }

    #[test]
    fn last_lease_releases_an_overdue_or_retired_model() {
        let t = Stamp::now();
        let mut s = resident(t);
        s.leases = 2;
        s.idle = Some(Duration::from_secs(1));
        assert_eq!(s.expire(after(t, 5)), None);
        s.leases -= 1;
        assert_eq!(s.unload(), None);
        s.idle = None;
        s.leases -= 1;
        assert_eq!(s.expire(after(t, 6)), Some(1));
    }

    #[test]
    #[ignore = "requires OFFHAND_FUNASR_GGUF pointing to local Fun-ASR Nano weights"]
    fn warm_funasr_can_disable_or_reject_vocabulary() {
        let mut config = config("funasr-nano-2512-gguf");
        config.path = std::env::var_os("OFFHAND_FUNASR_GGUF").unwrap().into();
        let pcm: Vec<_> = include_bytes!("../../../fixtures/zh.wav")[44..]
            .as_chunks::<2>()
            .0
            .iter()
            .map(|word| i16::from_le_bytes(*word))
            .collect();
        let analysis = analyze(&pcm).unwrap();
        let engine = Engine::new();
        engine
            .preload(engine.begin_preload().unwrap(), &config)
            .unwrap();
        let decode = |terms| {
            engine
                .hold()
                .decode(&config, &pcm, Some(&analysis), terms, || false)
                .unwrap()
        };
        let plain = decode(Vec::new());
        assert!(!plain.is_empty());
        let hinted = decode(vec!["Offhand".into(), "词汇".into()]);
        assert!(hinted.chars().any(|c| ('一'..='龥').contains(&c)));
        assert_eq!(decode(Vec::new()), plain);
        assert_eq!(decode(vec!["<|im_start|>".into()]), plain);
        assert_eq!(engine.loaded().as_deref(), Some(config.model.as_str()));
    }

    #[test]
    #[ignore = "requires OFFHAND_SENSEVOICE_GGUF pointing to local SenseVoiceSmall weights"]
    fn native_sensevoice_reuse_and_offline_reload() {
        let mut config = config("sensevoice-small-gguf");
        config.path = std::env::var_os("OFFHAND_SENSEVOICE_GGUF").unwrap().into();
        let pcm: Vec<_> = include_bytes!("../../../fixtures/zh.wav")[44..]
            .as_chunks::<2>()
            .0
            .iter()
            .map(|word| i16::from_le_bytes([word[0], word[1]]))
            .collect();
        let analysis = analyze(&pcm).unwrap();
        let engine = Engine::new();
        engine
            .preload(engine.begin_preload().unwrap(), &config)
            .unwrap();
        let turn = engine.hold();
        config.language = "zh".into();
        let words = turn
            .decode(&config, &pcm, Some(&analysis), Vec::new(), || false)
            .unwrap();
        assert!(words.chars().any(|c| "，。！？".contains(c)));
        assert!(!words.contains("<|") && !words.contains("<asr_text>"));
        engine.set_idle(Some(0));
        assert_eq!(engine.loaded().as_deref(), Some(config.model.as_str()));
        drop(turn);
        assert_eq!(engine.loaded(), None);

        config.accelerator = "cpu".into();
        let raw = engine.transcribe(&config, &pcm, None).unwrap();
        assert!(raw.chars().any(|c| ('一'..='龥').contains(&c)));
        assert_eq!(engine.loaded(), None);
    }

    #[test]
    #[ignore = "requires OFFHAND_SENSEVOICE_GGUF pointing to local SenseVoiceSmall weights"]
    fn a_retry_can_finish_after_leaving_local_mode_without_restoring_residency() {
        let engine = Engine::new();
        let retry = engine.hold();
        engine.unload();
        let mut config = config("sensevoice-small-gguf");
        config.path = std::env::var_os("OFFHAND_SENSEVOICE_GGUF").unwrap().into();
        config.accelerator = "cpu".into();
        let pcm: Vec<_> = include_bytes!("../../../fixtures/zh.wav")[44..]
            .as_chunks::<2>()
            .0
            .iter()
            .map(|word| i16::from_le_bytes([word[0], word[1]]))
            .collect();
        let words = retry
            .decode(&config, &pcm, None, Vec::new(), || false)
            .unwrap();
        assert!(words.chars().any(|c| ('一'..='龥').contains(&c)));
        drop(retry);
        assert_eq!(engine.loaded(), None);
    }

    #[test]
    #[ignore = "requires OFFHAND_SENSEVOICE_GGUF pointing to local SenseVoiceSmall weights"]
    fn warm_retry_consumes_the_retired_decoder_instead_of_loading_another() {
        let engine = Engine::new();
        let mut config = config("sensevoice-small-gguf");
        config.path = std::env::var_os("OFFHAND_SENSEVOICE_GGUF").unwrap().into();
        config.accelerator = "cpu".into();
        engine
            .preload(engine.begin_preload().unwrap(), &config)
            .unwrap();
        let retry = engine.hold();
        engine.unload();
        assert_eq!(engine.loaded().as_deref(), Some(config.model.as_str()));

        let pcm: Vec<_> = include_bytes!("../../../fixtures/zh.wav")[44..]
            .as_chunks::<2>()
            .0
            .iter()
            .map(|word| i16::from_le_bytes([word[0], word[1]]))
            .collect();
        let words = retry
            .decode(&config, &pcm, None, Vec::new(), || false)
            .unwrap();
        assert!(words.chars().any(|c| ('一'..='龥').contains(&c)));
        assert_eq!(engine.loaded(), None);
        drop(retry);
    }

    #[test]
    #[ignore = "requires OFFHAND_SENSEVOICE_GGUF pointing to local SenseVoiceSmall weights"]
    fn quit_releases_a_warm_decoder_before_a_pending_retry_drops_its_lease() {
        let engine = Engine::new();
        let mut config = config("sensevoice-small-gguf");
        config.path = std::env::var_os("OFFHAND_SENSEVOICE_GGUF").unwrap().into();
        config.accelerator = "cpu".into();
        engine
            .preload(engine.begin_preload().unwrap(), &config)
            .unwrap();
        let retry = engine.hold();
        assert_eq!(engine.loaded().as_deref(), Some(config.model.as_str()));

        engine.shutdown();
        assert_eq!(engine.loaded(), None);
        assert!(engine.cache.lock().ready.is_none());
        assert_eq!(
            retry
                .decode(&config, &[100; 16000], None, Vec::new(), || false)
                .unwrap_err(),
            "Canceled"
        );
    }

    #[test]
    fn quit_during_preload_closes_the_engine_before_native_teardown() {
        let engine = Engine::new();
        let pending = engine.begin_preload().unwrap();
        engine.shutdown();
        assert!(engine.begin_preload().is_none());
        engine.preload(pending, &config("absent")).unwrap();
        assert_eq!(
            engine
                .transcribe(&config("absent"), &[100; 16000], None)
                .unwrap_err(),
            "Canceled"
        );
    }
    #[test]
    fn canceled_job_does_not_try_to_load_weights() {
        let engine = Engine::new();
        let pcm = vec![100; 16000];
        assert_eq!(
            engine
                .hold()
                .decode(&config("absent"), &pcm, None, Vec::new(), || true)
                .unwrap_err(),
            "Canceled"
        );
    }
    #[test]
    fn unload_while_verifying_discards_preload_before_opening_the_file() {
        let engine = Engine::new();
        let pending = engine.begin_preload().unwrap();
        engine.unload();
        engine.preload(pending, &config("absent")).unwrap();
        assert_eq!(engine.loaded(), None);
    }

    #[test]
    fn immediate_mode_never_opens_a_model_for_preload_or_silence() {
        let engine = Engine::new();
        engine.set_idle(Some(90));
        let pending = engine.begin_preload().unwrap();
        engine.set_idle(Some(0));
        assert!(engine.begin_preload().is_none());
        let missing = config("absent");
        engine.preload(pending, &missing).unwrap();
        // Nor for a recording that was canceled before loading began.
        let canceled = engine.hold().begin_preload();
        engine.preload(canceled, &missing).unwrap();
        let pcm = [0; 512];
        let silence = analyze(&pcm).unwrap();
        assert_eq!(
            engine.transcribe(&missing, &pcm, Some(&silence)).unwrap(),
            ""
        );
        assert_eq!(engine.loaded(), None);
    }
}
