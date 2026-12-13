//! Which media session the island shows when several exist. Pure, shared by the Windows and
//! Linux sources (the Mac has a single source, so it has no equivalent).
//!
//! Rule: a session the user just touched stays shown (sticky), otherwise playing beats paused
//! beats stopped, and among equals the most recently changed wins. Closed or unknown sessions
//! never win.

/// How a session stands, ordered by how much it deserves the island.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Status {
    /// Closed, unknown or without a track: never picked.
    Inactive,
    Stopped,
    Paused,
    Playing,
}

/// One session as the pick sees it. `id` is stable across updates (bus name, app id).
#[derive(Clone, Debug, PartialEq)]
pub struct Candidate {
    pub id: String,
    pub status: Status,
    /// When the session last changed track or state, milliseconds, any monotonic-ish clock the
    /// caller uses consistently. Non-finite values count as "oldest".
    pub changed_at_ms: f64,
}

/// The session the user last acted on (pressed a control, seeked) and when.
#[derive(Clone, Debug, PartialEq)]
pub struct Interaction {
    pub id: String,
    pub at_ms: f64,
}

/// How long an interaction pins the choice. Pausing a player must not hand the island to a
/// background one the same second.
pub const STICKY_MS: f64 = 15_000.0;

fn age(ms: f64) -> f64 {
    if ms.is_finite() {
        ms
    } else {
        f64::NEG_INFINITY
    }
}

/// Index of the session to show, or `None` when nothing is pickable.
pub fn pick(candidates: &[Candidate], interaction: Option<&Interaction>, now_ms: f64) -> Option<usize> {
    if let Some(i) = interaction {
        let fresh = now_ms.is_finite() && i.at_ms.is_finite() && (0.0..=STICKY_MS).contains(&(now_ms - i.at_ms));
        if fresh {
            if let Some(pos) = candidates.iter().position(|c| c.id == i.id && c.status > Status::Inactive) {
                return Some(pos);
            }
        }
    }
    let mut best: Option<usize> = None;
    for (idx, c) in candidates.iter().enumerate() {
        if c.status == Status::Inactive {
            continue;
        }
        best = match best {
            None => Some(idx),
            Some(b) => {
                let cur = &candidates[b];
                let better = c.status > cur.status
                    || (c.status == cur.status && age(c.changed_at_ms) > age(cur.changed_at_ms));
                Some(if better { idx } else { b })
            }
        };
    }
    best
}

#[cfg(test)]
mod tests {
    use super::*;

    fn c(id: &str, status: Status, at: f64) -> Candidate {
        Candidate { id: id.into(), status, changed_at_ms: at }
    }

    #[test]
    fn playing_beats_paused_even_when_older() {
        let l = [c("a", Status::Paused, 900.0), c("b", Status::Playing, 100.0)];
        assert_eq!(pick(&l, None, 1000.0), Some(1));
    }

    #[test]
    fn most_recent_wins_a_tie() {
        let l = [c("a", Status::Playing, 100.0), c("b", Status::Playing, 300.0), c("c", Status::Playing, 200.0)];
        assert_eq!(pick(&l, None, 1000.0), Some(1));
        let l = [c("a", Status::Paused, 500.0), c("b", Status::Paused, 400.0)];
        assert_eq!(pick(&l, None, 1000.0), Some(0));
    }

    #[test]
    fn full_tie_keeps_the_first() {
        let l = [c("a", Status::Playing, 5.0), c("b", Status::Playing, 5.0)];
        assert_eq!(pick(&l, None, 10.0), Some(0));
    }

    #[test]
    fn inactive_never_wins_and_empty_is_none() {
        assert_eq!(pick(&[], None, 0.0), None);
        let l = [c("a", Status::Inactive, 9.0)];
        assert_eq!(pick(&l, None, 10.0), None);
        let l = [c("a", Status::Inactive, 9.0), c("b", Status::Stopped, 1.0)];
        assert_eq!(pick(&l, None, 10.0), Some(1));
    }

    #[test]
    fn interaction_pins_the_session_for_a_while() {
        let l = [c("a", Status::Paused, 900.0), c("b", Status::Playing, 950.0)];
        let touch = Interaction { id: "a".into(), at_ms: 800.0 };
        assert_eq!(pick(&l, Some(&touch), 1000.0), Some(0));
        // Expired: back to the normal rule.
        assert_eq!(pick(&l, Some(&touch), 800.0 + STICKY_MS + 1.0), Some(1));
        // Exactly at the window edge still sticks.
        assert_eq!(pick(&l, Some(&touch), 800.0 + STICKY_MS), Some(0));
    }

    #[test]
    fn interaction_with_a_gone_or_inactive_session_is_ignored() {
        let l = [c("a", Status::Inactive, 1.0), c("b", Status::Paused, 2.0)];
        let touch = Interaction { id: "a".into(), at_ms: 10.0 };
        assert_eq!(pick(&l, Some(&touch), 20.0), Some(1));
        let touch = Interaction { id: "zzz".into(), at_ms: 10.0 };
        assert_eq!(pick(&l, Some(&touch), 20.0), Some(1));
    }

    #[test]
    fn clock_going_backwards_or_non_finite_does_not_pin() {
        let l = [c("a", Status::Paused, 1.0), c("b", Status::Playing, 2.0)];
        let future = Interaction { id: "a".into(), at_ms: 500.0 };
        assert_eq!(pick(&l, Some(&future), 100.0), Some(1));
        let nan = Interaction { id: "a".into(), at_ms: f64::NAN };
        assert_eq!(pick(&l, Some(&nan), 100.0), Some(1));
        assert_eq!(pick(&l, Some(&Interaction { id: "a".into(), at_ms: 90.0 }), f64::NAN), Some(1));
    }

    #[test]
    fn non_finite_change_time_counts_as_oldest() {
        let l = [c("a", Status::Playing, f64::NAN), c("b", Status::Playing, 1.0)];
        assert_eq!(pick(&l, None, 10.0), Some(1));
    }
}
