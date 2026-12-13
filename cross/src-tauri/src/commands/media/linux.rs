//! Linux half of the Now Playing commands: turns the MPRIS watcher's per-player updates into
//! the one-session event the frontend reads (same payload as Windows), applying
//! `ghn_core::player_pick`. No Tauri types in here so it can be unit-tested outside the app
//! (the app crate itself needs GTK headers to build).

use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{SystemTime, UNIX_EPOCH};

use ghn_core::player_pick::{self, Candidate, Interaction, Status};
use ghn_linux::mpris::{ArtBlob, ChangeReason, MediaEvent, MprisUpdate, PlaybackStatus, SessionView};

/// What the sink and the commands share: the last sessions, the user's last interaction and
/// the covers that go with them.
#[derive(Default)]
pub struct Shared {
    last: Mutex<Vec<SessionView>>,
    picked: Mutex<Option<String>>,
    interaction: Mutex<Option<Interaction>>,
    art: Mutex<Vec<(String, Arc<ArtBlob>)>>,
}

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    // A poisoned lock only means a panic elsewhere; the data is plain values.
    m.lock().unwrap_or_else(|e| e.into_inner())
}

fn now_ms() -> f64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs_f64() * 1000.0).unwrap_or(0.0)
}

fn candidate(v: &SessionView) -> Candidate {
    let status = match v.snapshot.status {
        PlaybackStatus::Playing => Status::Playing,
        PlaybackStatus::Paused => Status::Paused,
        // A stopped player with nothing loaded has nothing to show.
        PlaybackStatus::Stopped if v.snapshot.has_track => Status::Stopped,
        PlaybackStatus::Stopped => Status::Inactive,
    };
    Candidate { id: v.bus_name.clone(), status, changed_at_ms: v.changed_at_ms }
}

/// Index of the session to show.
pub fn pick_index(sessions: &[SessionView], interaction: Option<&Interaction>, now_ms: f64) -> Option<usize> {
    let c: Vec<Candidate> = sessions.iter().map(candidate).collect();
    player_pick::pick(&c, interaction, now_ms)
}

impl Shared {
    fn event(&self, sessions: &[SessionView], reason: ChangeReason) -> MediaEvent {
        let interaction = lock(&self.interaction).clone();
        let idx = pick_index(sessions, interaction.as_ref(), now_ms());
        let now_picked = idx.map(|i| sessions[i].bus_name.clone());
        let mut picked = lock(&self.picked);
        let reason = if *picked != now_picked { reason.max(ChangeReason::CurrentSession) } else { reason };
        *picked = now_picked;
        MediaEvent { reason, state: idx.map(|i| sessions[i].snapshot.clone()) }
    }

    /// Store an update and return the event to emit.
    pub fn apply(&self, update: MprisUpdate) -> MediaEvent {
        *lock(&self.art) = update
            .sessions
            .iter()
            .filter_map(|s| Some((s.snapshot.art_key.clone()?, s.art.clone()?)))
            .collect();
        let event = self.event(&update.sessions, update.reason);
        *lock(&self.last) = update.sessions;
        event
    }

    /// The event for a fresh read of every player (the `media_snapshot` command).
    pub fn snapshot_event(&self, sessions: Vec<SessionView>) -> MediaEvent {
        let event = self.event(&sessions, ChangeReason::Initial);
        *lock(&self.last) = sessions;
        event
    }

    /// Bus name of the session the island shows right now.
    pub fn target(&self) -> Option<String> {
        let last = lock(&self.last);
        let interaction = lock(&self.interaction).clone();
        pick_index(&last, interaction.as_ref(), now_ms()).map(|i| last[i].bus_name.clone())
    }

    /// The user pressed a control on this session: keep showing it for a while.
    pub fn touch(&self, bus_name: &str) {
        *lock(&self.interaction) = Some(Interaction { id: bus_name.to_owned(), at_ms: now_ms() });
    }

    /// Bytes and content type for an `art_key` from a recent event.
    pub fn art(&self, key: &str) -> Option<(String, Vec<u8>)> {
        let art = lock(&self.art);
        let (_, blob) = art.iter().find(|(k, _)| k == key)?;
        Some((blob.content_type.clone(), blob.bytes.clone()))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use ghn_linux::mpris::{Caps, PlayerState};

    fn session(name: &str, status: PlaybackStatus, title: &str, changed: f64) -> SessionView {
        let mut p = PlayerState::new(format!("org.mpris.MediaPlayer2.{name}"), 0.0);
        p.status = status;
        p.track.title = title.into();
        p.caps = Caps { can_control: true, can_play: true, ..Caps::default() };
        SessionView { bus_name: p.bus_name.clone(), snapshot: p.snapshot(0.0, None), changed_at_ms: changed, art: None }
    }

    fn update(reason: ChangeReason, sessions: Vec<SessionView>) -> MprisUpdate {
        MprisUpdate { reason, sessions }
    }

    #[test]
    fn playing_session_wins_and_a_switch_reports_current_session() {
        let shared = Shared::default();
        let a = session("a", PlaybackStatus::Paused, "A", 10.0);
        let b = session("b", PlaybackStatus::Paused, "B", 20.0);
        let e = shared.apply(update(ChangeReason::Initial, vec![a.clone(), b.clone()]));
        assert_eq!(e.state.unwrap().title.as_deref(), Some("B"));
        let a_playing = session("a", PlaybackStatus::Playing, "A", 30.0);
        let e = shared.apply(update(ChangeReason::PlaybackInfo, vec![a_playing, b]));
        assert_eq!(e.state.unwrap().title.as_deref(), Some("A"));
        assert_eq!(e.reason, ChangeReason::CurrentSession);
    }

    #[test]
    fn same_session_keeps_the_reason() {
        let shared = Shared::default();
        let a = session("a", PlaybackStatus::Playing, "A", 10.0);
        shared.apply(update(ChangeReason::Initial, vec![a.clone()]));
        let e = shared.apply(update(ChangeReason::TimelineProperties, vec![a]));
        assert_eq!(e.reason, ChangeReason::TimelineProperties);
    }

    #[test]
    fn no_player_or_only_empty_stopped_ones_gives_no_state() {
        let shared = Shared::default();
        assert!(shared.apply(update(ChangeReason::Initial, vec![])).state.is_none());
        let idle = session("idle", PlaybackStatus::Stopped, "", 5.0);
        assert!(shared.apply(update(ChangeReason::CurrentSession, vec![idle])).state.is_none());
        let stopped = session("s", PlaybackStatus::Stopped, "Loaded", 5.0);
        assert!(shared.apply(update(ChangeReason::CurrentSession, vec![stopped])).state.is_some());
    }

    #[test]
    fn touching_a_paused_session_keeps_it_over_a_playing_one() {
        let shared = Shared::default();
        let a = session("a", PlaybackStatus::Paused, "A", 10.0);
        let b = session("b", PlaybackStatus::Playing, "B", 5.0);
        shared.apply(update(ChangeReason::Initial, vec![a, b]));
        assert_eq!(shared.target().as_deref(), Some("org.mpris.MediaPlayer2.b"));
        shared.touch("org.mpris.MediaPlayer2.a");
        assert_eq!(shared.target().as_deref(), Some("org.mpris.MediaPlayer2.a"));
    }

    #[test]
    fn art_is_served_by_key_for_every_session_of_the_last_update() {
        let shared = Shared::default();
        let mut a = session("a", PlaybackStatus::Playing, "A", 1.0);
        a.snapshot.art_key = Some("k1".into());
        a.art = Some(Arc::new(ArtBlob { content_type: "image/png".into(), bytes: vec![1, 2, 3] }));
        shared.apply(update(ChangeReason::Initial, vec![a]));
        assert_eq!(shared.art("k1"), Some(("image/png".into(), vec![1, 2, 3])));
        assert_eq!(shared.art("nope"), None);
        shared.apply(update(ChangeReason::CurrentSession, vec![]));
        assert_eq!(shared.art("k1"), None);
    }
}
