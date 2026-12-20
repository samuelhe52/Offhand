use std::{
    sync::Mutex,
    time::{Duration, Instant, SystemTime},
};

pub const GRACE: Duration = Duration::from_secs(15);
const INSERTION: Duration = Duration::from_secs(15);

pub fn timeout(samples: usize, mode: &str) -> Duration {
    let half = samples.div_ceil(32) as u64;
    let base = 15_000 + half.min(30_000);
    Duration::from_millis(match mode {
        "local" => base
            .max(15_000 + samples.div_ceil(40) as u64)
            .clamp(30_000, 180_000),
        "cloud_api" => (30_000 + half).min(90_000),
        _ => base,
    })
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum State {
    Pending,
    Publishing,
    Dispatched,
    Closed,
}

pub struct Permit {
    state: Mutex<State>,
    until: Instant,
    wall: SystemTime,
}

#[derive(PartialEq, Debug)]
pub enum Outcome {
    Silent,
    Bell,
    Card,
}

impl Permit {
    pub fn new(now: Instant) -> Self {
        Self {
            state: Mutex::new(State::Pending),
            until: now + INSERTION,
            wall: SystemTime::now() + INSERTION,
        }
    }
    pub fn for_text(method: &str, bytes: usize) -> Self {
        let mut permit = Self::new(Instant::now());
        // The ordinary deadline is for a single command. A physical key or
        // Unicode chunk can add up to 10 ms per character, plus scheduling.
        if cfg!(target_os = "macos") && matches!(method, "directTyping" | "remoteTyping") {
            let pacing = Duration::from_millis(bytes as u64 * 15);
            permit.until += pacing;
            permit.wall += pacing;
        }
        permit
    }
    pub fn awaiting_copy(&self) -> bool {
        *self.state.lock().unwrap() == State::Pending
    }
    pub fn expired(&self, now: Instant) -> bool {
        now >= self.until || SystemTime::now() >= self.wall
    }
    // Never hold the state lock across OS work. A timeout or cancellation can
    // close the turn even if publication or the second editor probe stalls.
    fn advance(&self, from: State, to: State) -> bool {
        let Ok(mut state) = self.state.lock() else {
            return false;
        };
        if *state != from || self.expired(Instant::now()) {
            return false;
        }
        *state = to;
        true
    }
    pub fn revoke(&self) {
        *self.state.lock().unwrap() = State::Closed;
    }
    pub fn finish(&self, confirmed: bool, show_card: bool) -> Outcome {
        let mut state = self.state.lock().unwrap();
        if *state == State::Closed {
            return Outcome::Silent;
        }
        *state = State::Closed;
        if confirmed {
            Outcome::Silent
        } else if show_card {
            Outcome::Card
        } else {
            Outcome::Bell
        }
    }
}

impl sayit_platform::DeliveryPermit for Permit {
    fn begin(&self) -> bool {
        self.advance(State::Pending, State::Publishing)
    }
    fn claim(&self) -> bool {
        self.advance(State::Publishing, State::Dispatched)
    }
    fn active(&self) -> bool {
        *self.state.lock().unwrap() == State::Dispatched && !self.expired(Instant::now())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use sayit_platform::DeliveryPermit;

    #[test]
    fn escape_interrupts_the_remaining_keys_of_a_long_dictation() {
        let permit = Permit::for_text("remoteTyping", 4000);
        assert!(permit.awaiting_copy());
        assert!(permit.begin());
        assert!(!permit.awaiting_copy());
        assert!(permit.claim());
        assert!(permit.active());
        permit.revoke();
        assert!(!permit.active());
        assert_eq!(permit.finish(false, true), Outcome::Silent);
    }
    #[test]
    fn deadlines_bracket_dispatch_and_never_authorize_a_retry() {
        for show in [true, false] {
            let feedback = if show { Outcome::Card } else { Outcome::Bell };
            for dispatched in [true, false] {
                let t = Instant::now();
                let permit = Permit::new(t);
                if dispatched {
                    assert!(permit.begin());
                    assert!(permit.claim())
                }
                assert!(permit.expired(t + INSERTION));
                assert_eq!(permit.finish(false, show), feedback);
                assert!(!permit.claim());
                assert_eq!(permit.finish(true, show), Outcome::Silent);
                assert_eq!(permit.finish(false, show), Outcome::Silent);
            }
            let stale = Permit::new(Instant::now() - INSERTION);
            assert!(
                !stale.begin(),
                "late native worker cannot race past a delayed timer"
            );
            assert_eq!(stale.finish(false, show), feedback);
            let canceled = Permit::new(Instant::now());
            canceled.revoke();
            assert!(!canceled.begin());
            assert!(!canceled.claim());
            assert_eq!(canceled.finish(false, show), Outcome::Silent);
            let ok = Permit::new(Instant::now());
            assert!(!ok.claim());
            assert!(ok.begin());
            assert!(!ok.begin());
            assert!(ok.claim());
            assert!(!ok.claim());
            assert_eq!(ok.finish(true, show), Outcome::Silent);
        }
    }
    #[test]
    fn publication_does_not_reserve_dispatch_past_expiry_or_revocation() {
        let mut expired = Permit::new(Instant::now());
        assert!(expired.begin());
        expired.wall = SystemTime::now() - Duration::from_secs(1);
        assert!(!expired.claim());
        assert_eq!(expired.finish(false, false), Outcome::Bell);

        let canceled = Permit::new(Instant::now());
        assert!(canceled.begin());
        canceled.revoke();
        assert!(!canceled.claim());
        assert_eq!(canceled.finish(false, true), Outcome::Silent);

        let stalled = Permit::new(Instant::now());
        assert!(stalled.begin());
        assert_eq!(stalled.finish(false, true), Outcome::Card);
        assert!(!stalled.claim());
        assert_eq!(stalled.finish(false, true), Outcome::Silent);
    }

    #[test]
    fn a_sleeping_worker_cannot_submit_after_wake() {
        let mut permit = Permit::new(Instant::now());
        permit.wall = SystemTime::now() - Duration::from_secs(1);
        assert!(!permit.begin());
        assert!(!permit.claim());
        assert_eq!(permit.finish(false, false), Outcome::Bell);
        assert_eq!(permit.finish(false, false), Outcome::Silent);
    }
    #[test]
    fn longer_recordings_get_time_to_decode() {
        assert_eq!(timeout(8000, "local"), Duration::from_secs(30));
        assert_eq!(timeout(16_000 * 60, "local"), Duration::from_secs(45));
        assert_eq!(timeout(16_000 * 300, "local"), Duration::from_secs(135));
        assert_eq!(timeout(16_000 * 300, "cloud_api"), Duration::from_secs(90));
        assert_eq!(timeout(16_000 * 300, "server"), Duration::from_secs(45));
    }
}
