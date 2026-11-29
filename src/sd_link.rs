//! SystemDesk: how a connection reached this computer (through the relay or direct) and how fast it is, told to the host window.
use std::{
    collections::HashMap,
    net::SocketAddr,
    sync::Mutex,
    time::{Duration, Instant},
};

/// A relayed connection is opened right after it is marked; a mark older than this belongs to a connection that never came.
const MARK_LIFETIME: Duration = Duration::from_secs(120);
/// The host window hears about the speed at least this often, and sooner when it changed by [`MIN_CHANGE`] ms.
const REPORT_EVERY: Duration = Duration::from_secs(5);
const MIN_CHANGE: u32 = 10;

lazy_static::lazy_static! {
    static ref RELAYED: Mutex<HashMap<SocketAddr, Instant>> = Default::default();
}

/// The connection of `peer` is made through the relay (called when it is made).
pub fn mark_relay(peer: SocketAddr) {
    let mut marks = RELAYED.lock().unwrap_or_else(|e| e.into_inner());
    marks.retain(|_, at| at.elapsed() < MARK_LIFETIME);
    marks.insert(hbb_common::try_into_v4(peer), Instant::now());
}

/// Was the connection from `peer` made through the relay? Asked once, when the connection opens.
pub fn take_relay(peer: &SocketAddr) -> bool {
    let mut marks = RELAYED.lock().unwrap_or_else(|e| e.into_inner());
    marks.remove(&hbb_common::try_into_v4(*peer)).map_or(false, |at| at.elapsed() < MARK_LIFETIME)
}

/// What one connection has told the host window so far.
#[derive(Default)]
pub struct Link {
    pub relay: bool,
    last: Option<(Instant, u32)>,
}

impl Link {
    /// Is it time to tell the host window the speed `delay` (ms, 0 = not measured yet)? Always the first time, `force` or not, then when it changed a
    /// lot or a while has passed. When it says yes it counts as told.
    pub fn due(&mut self, delay: u32, force: bool) -> bool {
        self.due_at(Instant::now(), delay, force)
    }

    fn due_at(&mut self, now: Instant, delay: u32, force: bool) -> bool {
        let due = force
            || match self.last {
                None => true,
                Some((at, old)) => now.duration_since(at) >= REPORT_EVERY || delay.abs_diff(old) >= MIN_CHANGE,
            };
        if due {
            self.last = Some((now, delay));
        }
        due
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn addr(s: &str) -> SocketAddr {
        s.parse().unwrap()
    }

    #[test]
    fn a_relayed_connection_is_known_once_and_a_direct_one_never() {
        mark_relay(addr("203.0.113.7:50001"));
        assert!(take_relay(&addr("203.0.113.7:50001")));
        assert!(!take_relay(&addr("203.0.113.7:50001")), "asked once");
        assert!(!take_relay(&addr("203.0.113.8:50001")), "never marked: direct");
    }

    #[test]
    fn the_same_address_written_the_other_way_is_the_same_connection() {
        mark_relay(addr("[::ffff:203.0.113.9]:50002"));
        assert!(take_relay(&addr("203.0.113.9:50002")));
    }

    #[test]
    fn the_host_window_is_told_the_first_time_then_only_when_it_matters() {
        let mut l = Link::default();
        let t0 = Instant::now();
        assert!(l.due_at(t0, 0, false), "the first time, with nothing measured yet");
        assert!(!l.due_at(t0 + Duration::from_secs(1), 0, false));
        assert!(!l.due_at(t0 + Duration::from_secs(2), 5, false), "a small change: wait");
        assert!(l.due_at(t0 + Duration::from_secs(3), 12, false), "a change of 10 ms or more");
        assert!(!l.due_at(t0 + Duration::from_secs(4), 13, false));
        assert!(l.due_at(t0 + Duration::from_secs(9), 13, false), "and every five seconds at least");
        assert!(l.due_at(t0 + Duration::from_secs(10), 13, true), "forced (a new Login came): told again");
    }
}
