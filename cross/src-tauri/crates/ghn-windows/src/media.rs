//! Windows now playing through GSMTC (slice B6).
//!
//! The top half is plain Rust with no OS types: sanitising, extrapolation, session fallback
//! and the event payload the frontend receives. It is unit-tested on the Mac against the
//! shared `nowplaying.json` fixture. The WinRT calls live in `winrt`, compiled for Windows
//! only, and feed this code raw numbers.
//!
//! Every duration and position is cleaned before it reaches the payload. The Mac app crashed
//! converting a 1e19 duration to an integer; here a non-finite or absurd value means
//! "unknown" (0) and nothing downstream ever sees it.

use serde::Serialize;

/// Tauri event the watcher's updates are emitted on.
pub const EVENT_NAME: &str = "ghn-media-changed";

/// Longest position or duration accepted, 30 days. Anything above is a broken player (or a
/// live stream reporting `i64::MAX`) and is treated as unknown.
pub const MAX_TRACK_SECS: f64 = 30.0 * 86_400.0;

/// Thumbnails above this are dropped instead of copied into memory.
pub const MAX_ART_BYTES: u64 = 8 * 1024 * 1024;

const TICKS_PER_SEC: f64 = 10_000_000.0;
/// 100 ns ticks between 1601-01-01 (WinRT `DateTime`) and 1970-01-01.
const UNIX_EPOCH_TICKS: i64 = 116_444_736_000_000_000;
/// A `LastUpdatedTime` before 2000 is "never set" (0 means 1601): do not extrapolate from it.
const MIN_PLAUSIBLE_UNIX_SECS: f64 = 946_684_800.0;

// ---------------------------------------------------------------------------------------------
// Numbers
// ---------------------------------------------------------------------------------------------

/// WinRT `TimeSpan` ticks to seconds. Always finite; the caller still range-checks.
pub fn ticks_to_secs(ticks: i64) -> f64 {
    ticks as f64 / TICKS_PER_SEC
}

/// A position in seconds: non-finite or negative becomes 0, above `MAX_TRACK_SECS` is clamped.
pub fn sanitize_position(secs: f64) -> f64 {
    if !secs.is_finite() || secs <= 0.0 {
        0.0
    } else {
        secs.min(MAX_TRACK_SECS)
    }
}

/// A duration in seconds: non-finite, non-positive or above `MAX_TRACK_SECS` is "unknown" (0).
pub fn sanitize_duration(secs: f64) -> f64 {
    if secs.is_finite() && secs > 0.0 && secs <= MAX_TRACK_SECS {
        secs
    } else {
        0.0
    }
}

/// Track length from the timeline's start and end ticks; 0 when unknown.
pub fn duration_from_ticks(start: i64, end: i64) -> f64 {
    sanitize_duration(ticks_to_secs(end.saturating_sub(start)))
}

/// Seconds to `TimeSpan` ticks for a seek. `None` when the request is non-finite; otherwise
/// clamped to `[0, duration]` (or `[0, MAX_TRACK_SECS]` when the duration is unknown).
pub fn seek_ticks(seconds: f64, duration: f64) -> Option<i64> {
    if !seconds.is_finite() {
        return None;
    }
    let limit = if sanitize_duration(duration) > 0.0 {
        sanitize_duration(duration)
    } else {
        MAX_TRACK_SECS
    };
    Some((seconds.clamp(0.0, limit) * TICKS_PER_SEC) as i64)
}

/// WinRT `DateTime` ticks (since 1601) to Unix seconds.
pub fn filetime_ticks_to_unix_secs(ticks: i64) -> f64 {
    ticks.saturating_sub(UNIX_EPOCH_TICKS) as f64 / TICKS_PER_SEC
}

/// Port of `NowPlayingLogic.interpolatedElapsed`: `elapsed` moved forward by `since_capture`
/// while playing, clamped to `[0, duration]` (or `[0, inf)` when the duration is unknown).
/// A negative or NaN `since_capture` never moves the position. Non-finite results are 0.
pub fn interpolated_elapsed(
    elapsed: f64,
    duration: f64,
    playing: bool,
    since_capture: f64,
) -> f64 {
    // The Swift state clamps `elapsed` to >= 0 on construction, before any extrapolation.
    let elapsed = if elapsed > 0.0 { elapsed } else { 0.0 };
    let step = if since_capture > 0.0 { since_capture } else { 0.0 };
    let advanced = if playing { elapsed + step } else { elapsed };
    let floored = if advanced > 0.0 { advanced } else { 0.0 };
    let out = if duration > 0.0 { floored.min(duration) } else { floored };
    if out.is_finite() {
        out
    } else {
        0.0
    }
}

/// Port of `NowPlayingLogic.progress`: fraction `0..=1`, 0 when the duration is unknown.
pub fn progress(elapsed: f64, duration: f64, playing: bool, since_capture: f64) -> f64 {
    if duration > 0.0 {
        interpolated_elapsed(elapsed, duration, playing, since_capture) / duration
    } else {
        0.0
    }
}

/// Position at `now`, from the timeline's position and the moment the player reported it.
/// An unset or future `last_updated` adds nothing.
pub fn elapsed_at(
    position: f64,
    duration: f64,
    playing: bool,
    last_updated_unix: f64,
    now_unix: f64,
) -> f64 {
    let position = sanitize_position(position);
    let duration = sanitize_duration(duration);
    let since = if last_updated_unix.is_finite()
        && last_updated_unix >= MIN_PLAUSIBLE_UNIX_SECS
        && now_unix.is_finite()
    {
        (now_unix - last_updated_unix).clamp(0.0, MAX_TRACK_SECS)
    } else {
        0.0
    };
    interpolated_elapsed(position, duration, playing, since)
}

// ---------------------------------------------------------------------------------------------
// Session choice
// ---------------------------------------------------------------------------------------------

/// `GlobalSystemMediaTransportControlsSessionPlaybackStatus`, same numbering.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum PlaybackStatus {
    Closed,
    Opened,
    Changing,
    Stopped,
    Playing,
    Paused,
}

impl PlaybackStatus {
    /// Unknown values read as `Closed`, the one that never wins a session pick.
    pub fn from_raw(raw: i32) -> Self {
        match raw {
            1 => Self::Opened,
            2 => Self::Changing,
            3 => Self::Stopped,
            4 => Self::Playing,
            5 => Self::Paused,
            _ => Self::Closed,
        }
    }

    pub fn is_playing(self) -> bool {
        self == Self::Playing
    }
}

/// Fallback when Windows names no current session but some exist: the first one playing,
/// else the first that is not closed. Windows' own current session always wins over this, as
/// the architecture says; the Mac has a single source so has no equivalent rule.
pub fn pick_fallback(statuses: &[PlaybackStatus]) -> Option<usize> {
    statuses
        .iter()
        .position(|s| s.is_playing())
        .or_else(|| statuses.iter().position(|s| *s != PlaybackStatus::Closed))
}

// ---------------------------------------------------------------------------------------------
// Event payload
// ---------------------------------------------------------------------------------------------

/// Which GSMTC event caused an update. Ordered by how much it implies re-reading: when several
/// land inside the coalescing window the highest one is reported.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum ChangeReason {
    TimelineProperties,
    PlaybackInfo,
    MediaProperties,
    CurrentSession,
    Initial,
}

/// What the session lets the island do right now (`PlaybackInfo.Controls`).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Controls {
    pub play_pause: bool,
    pub next: bool,
    pub previous: bool,
    pub seek: bool,
}

/// Everything read from one session, as plain values.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct RawSession {
    pub app_id: String,
    pub title: String,
    pub artist: String,
    pub album: String,
    pub status_raw: i32,
    pub controls: Controls,
    pub position_ticks: i64,
    pub start_ticks: i64,
    pub end_ticks: i64,
    /// WinRT `DateTime` ticks since 1601.
    pub last_updated_ticks: i64,
    pub art_key: Option<String>,
}

/// One session as the frontend gets it. `elapsed` is already moved forward to
/// `captured_at_ms`; the frontend keeps extrapolating from there with its own
/// `interpolatedElapsed`. Every number is finite.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MediaSnapshot {
    pub app_id: Option<String>,
    pub title: Option<String>,
    pub artist: Option<String>,
    pub album: Option<String>,
    pub status: PlaybackStatus,
    pub playing: bool,
    pub has_track: bool,
    pub elapsed: f64,
    /// 0 when unknown (live streams, absurd values).
    pub duration: f64,
    pub captured_at_ms: f64,
    pub controls: Controls,
    /// Key of the cover art, served as `ghn-art://<key>`; `None` when the player gave none.
    pub art_key: Option<String>,
}

/// The payload of `EVENT_NAME`. `state` is `None` when no player is running.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MediaEvent {
    pub reason: ChangeReason,
    pub state: Option<MediaSnapshot>,
}

fn non_empty(s: &str) -> Option<String> {
    let t = s.trim();
    (!t.is_empty()).then(|| t.to_owned())
}

/// Map raw values to the payload. `now_unix` is seconds since 1970.
pub fn build_snapshot(raw: &RawSession, now_unix: f64) -> MediaSnapshot {
    let status = PlaybackStatus::from_raw(raw.status_raw);
    let duration = duration_from_ticks(raw.start_ticks, raw.end_ticks);
    let position = ticks_to_secs(raw.position_ticks.saturating_sub(raw.start_ticks));
    let elapsed = elapsed_at(
        position,
        duration,
        status.is_playing(),
        filetime_ticks_to_unix_secs(raw.last_updated_ticks),
        now_unix,
    );
    let title = non_empty(&raw.title);
    let artist = non_empty(&raw.artist);
    MediaSnapshot {
        app_id: non_empty(&raw.app_id),
        has_track: title.is_some() || artist.is_some(),
        title,
        artist,
        album: non_empty(&raw.album),
        status,
        playing: status.is_playing(),
        elapsed,
        duration,
        captured_at_ms: if now_unix.is_finite() { now_unix * 1000.0 } else { 0.0 },
        controls: raw.controls,
        art_key: raw.art_key.clone(),
    }
}

/// Cover art bytes as the player delivered them (PNG or JPEG), kept out of the event.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ArtBlob {
    pub content_type: String,
    pub bytes: Vec<u8>,
}

/// Stable short key for an image (FNV-1a 64), so the same cover keeps the same URL.
pub fn art_key(bytes: &[u8]) -> String {
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for b in bytes {
        h ^= u64::from(*b);
        h = h.wrapping_mul(0x0000_0100_0000_01b3);
    }
    format!("{h:016x}")
}

#[cfg(windows)]
pub use winrt::{MediaUpdate, MediaWatcher};

// ---------------------------------------------------------------------------------------------
// WinRT
// ---------------------------------------------------------------------------------------------

#[cfg(windows)]
mod winrt {
    use std::sync::mpsc::{channel, Receiver, RecvTimeoutError, Sender};
    use std::sync::Arc;
    use std::thread::JoinHandle;
    use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

    use windows::Foundation::TypedEventHandler;
    use windows::Media::Control::{
        CurrentSessionChangedEventArgs, GlobalSystemMediaTransportControlsSession as Session,
        GlobalSystemMediaTransportControlsSessionManager as Manager,
        GlobalSystemMediaTransportControlsSessionMediaProperties as MediaProps,
        MediaPropertiesChangedEventArgs, PlaybackInfoChangedEventArgs,
        TimelinePropertiesChangedEventArgs,
    };
    use windows::Storage::Streams::DataReader;

    use super::{
        art_key, build_snapshot, pick_fallback, seek_ticks, ArtBlob, ChangeReason, Controls,
        MediaEvent, MediaSnapshot, PlaybackStatus, RawSession, MAX_ART_BYTES,
    };

    /// Events from the WinRT callbacks to the worker. `Stop` ends it.
    enum Msg {
        Change(ChangeReason),
        Stop,
    }

    /// One update for the host: the event to emit and the art that goes with its `art_key`.
    pub struct MediaUpdate {
        pub event: MediaEvent,
        pub art: Option<Arc<ArtBlob>>,
    }

    type Sink = Arc<dyn Fn(MediaUpdate) + Send + Sync>;
    type CachedArt = Option<(String, Arc<ArtBlob>)>;

    fn now_unix() -> f64 {
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_secs_f64())
            .unwrap_or(0.0)
    }

    fn err(what: &str, e: windows::core::Error) -> String {
        format!("{what}: {e}")
    }

    /// Windows' current session, else the fallback pick among all of them.
    fn current_session(manager: &Manager) -> Option<Session> {
        if let Ok(s) = manager.GetCurrentSession() {
            return Some(s);
        }
        let sessions: Vec<Session> = manager.GetSessions().ok()?.into_iter().collect();
        let statuses: Vec<PlaybackStatus> = sessions
            .iter()
            .map(|s| {
                s.GetPlaybackInfo()
                    .and_then(|i| i.PlaybackStatus())
                    .map(|p| PlaybackStatus::from_raw(p.0))
                    .unwrap_or(PlaybackStatus::Closed)
            })
            .collect();
        pick_fallback(&statuses).and_then(|i| sessions.into_iter().nth(i))
    }

    /// Local thumbnail, always allowed. `None` when the player has none or it is too big.
    fn read_thumbnail(props: &MediaProps) -> Option<ArtBlob> {
        let stream = props.Thumbnail().ok()?.OpenReadAsync().ok()?.join().ok()?;
        let size = stream.Size().ok()?;
        if size == 0 || size > MAX_ART_BYTES {
            let _ = stream.Close();
            return None;
        }
        let content_type = stream.ContentType().map(|c| c.to_string()).unwrap_or_default();
        let reader = DataReader::CreateDataReader(&stream).ok()?;
        let loaded = reader.LoadAsync(size as u32).ok()?.join().ok()?;
        let mut bytes = vec![0u8; loaded as usize];
        reader.ReadBytes(&mut bytes).ok()?;
        let _ = reader.Close();
        let _ = stream.Close();
        Some(ArtBlob { content_type, bytes })
    }

    /// Read one session. `art` is refreshed when `refresh_art` is set, else reused.
    fn read_session(
        session: &Session,
        art: &mut CachedArt,
        refresh_art: bool,
    ) -> Result<MediaSnapshot, String> {
        let props = session
            .TryGetMediaPropertiesAsync()
            .and_then(|op| op.join())
            .map_err(|e| err("media properties", e))?;
        if refresh_art {
            *art = read_thumbnail(&props)
                .map(|blob| (art_key(&blob.bytes), Arc::new(blob)));
        }
        let info = session.GetPlaybackInfo().map_err(|e| err("playback info", e))?;
        let status = info.PlaybackStatus().map(|s| s.0).unwrap_or(0);
        let controls = info
            .Controls()
            .map(|c| Controls {
                play_pause: c.IsPlayPauseToggleEnabled().unwrap_or(false),
                next: c.IsNextEnabled().unwrap_or(false),
                previous: c.IsPreviousEnabled().unwrap_or(false),
                seek: c.IsPlaybackPositionEnabled().unwrap_or(false),
            })
            .unwrap_or_default();
        let timeline = session.GetTimelineProperties().map_err(|e| err("timeline", e))?;
        let ticks = |r: windows::core::Result<windows::Foundation::TimeSpan>| {
            r.map(|t| t.Duration).unwrap_or(0)
        };
        let raw = RawSession {
            app_id: session.SourceAppUserModelId().map(|s| s.to_string()).unwrap_or_default(),
            title: props.Title().map(|s| s.to_string()).unwrap_or_default(),
            artist: props.Artist().map(|s| s.to_string()).unwrap_or_default(),
            album: props.AlbumTitle().map(|s| s.to_string()).unwrap_or_default(),
            status_raw: status,
            controls,
            position_ticks: ticks(timeline.Position()),
            start_ticks: ticks(timeline.StartTime()),
            end_ticks: ticks(timeline.EndTime()),
            last_updated_ticks: timeline.LastUpdatedTime().map(|d| d.UniversalTime).unwrap_or(0),
            art_key: art.as_ref().map(|(k, _)| k.clone()),
        };
        Ok(build_snapshot(&raw, now_unix()))
    }

    /// The three handlers on one session; removed on drop so a switched-away player stops
    /// waking the worker.
    struct SessionSubs {
        session: Session,
        media: i64,
        playback: i64,
        timeline: i64,
    }

    impl SessionSubs {
        fn new(session: Session, tx: &Sender<Msg>) -> windows::core::Result<Self> {
            let t = tx.clone();
            let media = session.MediaPropertiesChanged(&TypedEventHandler::<
                Session,
                MediaPropertiesChangedEventArgs,
            >::new(move |_, _| {
                let _ = t.send(Msg::Change(ChangeReason::MediaProperties));
                Ok(())
            }))?;
            let t = tx.clone();
            let playback = session.PlaybackInfoChanged(&TypedEventHandler::<
                Session,
                PlaybackInfoChangedEventArgs,
            >::new(move |_, _| {
                let _ = t.send(Msg::Change(ChangeReason::PlaybackInfo));
                Ok(())
            }))?;
            let t = tx.clone();
            let timeline = session.TimelinePropertiesChanged(&TypedEventHandler::<
                Session,
                TimelinePropertiesChangedEventArgs,
            >::new(move |_, _| {
                let _ = t.send(Msg::Change(ChangeReason::TimelineProperties));
                Ok(())
            }))?;
            Ok(Self { session, media, playback, timeline })
        }
    }

    impl Drop for SessionSubs {
        fn drop(&mut self) {
            let _ = self.session.RemoveMediaPropertiesChanged(self.media);
            let _ = self.session.RemovePlaybackInfoChanged(self.playback);
            let _ = self.session.RemoveTimelinePropertiesChanged(self.timeline);
        }
    }

    /// Everything arriving within this window becomes one update.
    const COALESCE: Duration = Duration::from_millis(60);

    fn run(rx: Receiver<Msg>, tx: Sender<Msg>, manager: Manager, sink: Sink) {
        let mut subs: Option<SessionSubs> = None;
        let mut art: CachedArt = None;
        while let Ok(first) = rx.recv() {
            let Msg::Change(mut reason) = first else { break };
            let deadline = Instant::now() + COALESCE;
            let mut stop = false;
            loop {
                let left = deadline.saturating_duration_since(Instant::now());
                match rx.recv_timeout(left) {
                    Ok(Msg::Change(r)) => reason = reason.max(r),
                    Ok(Msg::Stop) | Err(RecvTimeoutError::Disconnected) => {
                        stop = true;
                        break;
                    }
                    Err(RecvTimeoutError::Timeout) => break,
                }
            }
            if stop {
                break;
            }
            let session_moved = reason >= ChangeReason::CurrentSession;
            let session = current_session(&manager);
            if session_moved || subs.is_none() {
                subs = session.clone().and_then(|s| SessionSubs::new(s, &tx).ok());
            }
            let refresh_art = reason >= ChangeReason::MediaProperties;
            let state = session.and_then(|s| match read_session(&s, &mut art, refresh_art) {
                Ok(snapshot) => Some(snapshot),
                Err(_) => None,
            });
            if state.is_none() {
                art = None;
            }
            sink(MediaUpdate {
                art: state.as_ref().and(art.as_ref().map(|(_, a)| a.clone())),
                event: MediaEvent { reason, state },
            });
        }
        drop(subs);
    }

    /// Owns the session manager, the event subscriptions and the worker thread. Drop stops it.
    pub struct MediaWatcher {
        manager: Manager,
        tx: Sender<Msg>,
        token: i64,
        worker: Option<JoinHandle<()>>,
    }

    impl MediaWatcher {
        /// Connect to GSMTC and start emitting. The first update (`Initial`) is sent right away.
        pub fn start(sink: impl Fn(MediaUpdate) + Send + Sync + 'static) -> Result<Self, String> {
            let manager = Manager::RequestAsync()
                .and_then(|op| op.join())
                .map_err(|e| err("session manager", e))?;
            let (tx, rx) = channel();
            let t = tx.clone();
            let token = manager
                .CurrentSessionChanged(&TypedEventHandler::<Manager, CurrentSessionChangedEventArgs>::new(
                    move |_, _| {
                        let _ = t.send(Msg::Change(ChangeReason::CurrentSession));
                        Ok(())
                    },
                ))
                .map_err(|e| err("current session event", e))?;
            let (worker_tx, worker_manager) = (tx.clone(), manager.clone());
            let worker = std::thread::Builder::new()
                .name("ghn-media".into())
                .spawn(move || run(rx, worker_tx, worker_manager, Arc::new(sink)))
                .map_err(|e| e.to_string())?;
            let _ = tx.send(Msg::Change(ChangeReason::Initial));
            Ok(Self { manager, tx, token, worker: Some(worker) })
        }

        /// A fresh read of the current session, with its art. Blocking.
        pub fn snapshot(&self) -> Result<Option<(MediaSnapshot, Option<Arc<ArtBlob>>)>, String> {
            let Some(session) = current_session(&self.manager) else { return Ok(None) };
            let mut art = None;
            let snap = read_session(&session, &mut art, true)?;
            Ok(Some((snap, art.map(|(_, a)| a))))
        }

        fn session(&self) -> Result<Session, String> {
            current_session(&self.manager).ok_or_else(|| "no media session".to_owned())
        }

        fn controls(session: &Session) -> Controls {
            session
                .GetPlaybackInfo()
                .and_then(|i| i.Controls())
                .map(|c| Controls {
                    play_pause: c.IsPlayPauseToggleEnabled().unwrap_or(false),
                    next: c.IsNextEnabled().unwrap_or(false),
                    previous: c.IsPreviousEnabled().unwrap_or(false),
                    seek: c.IsPlaybackPositionEnabled().unwrap_or(false),
                })
                .unwrap_or_default()
        }

        /// Returns whether the player accepted the command. Blocking.
        pub fn toggle_play_pause(&self) -> Result<bool, String> {
            let s = self.session()?;
            if !Self::controls(&s).play_pause {
                return Ok(false);
            }
            s.TryTogglePlayPauseAsync().and_then(|op| op.join()).map_err(|e| err("play/pause", e))
        }

        pub fn next(&self) -> Result<bool, String> {
            let s = self.session()?;
            if !Self::controls(&s).next {
                return Ok(false);
            }
            s.TrySkipNextAsync().and_then(|op| op.join()).map_err(|e| err("next", e))
        }

        pub fn previous(&self) -> Result<bool, String> {
            let s = self.session()?;
            if !Self::controls(&s).previous {
                return Ok(false);
            }
            s.TrySkipPreviousAsync().and_then(|op| op.join()).map_err(|e| err("previous", e))
        }

        /// Absolute position in seconds, clamped to the track; a non-finite request is refused.
        pub fn seek(&self, seconds: f64) -> Result<bool, String> {
            let s = self.session()?;
            if !Self::controls(&s).seek {
                return Ok(false);
            }
            let timeline = s.GetTimelineProperties().map_err(|e| err("timeline", e))?;
            let span = timeline.EndTime().map(|t| t.Duration).unwrap_or(0)
                - timeline.StartTime().map(|t| t.Duration).unwrap_or(0);
            let duration = super::duration_from_ticks(0, span);
            let start = timeline.StartTime().map(|t| t.Duration).unwrap_or(0);
            let Some(ticks) = seek_ticks(seconds, duration) else {
                return Err("seek position is not a finite number".to_owned());
            };
            s.TryChangePlaybackPositionAsync(start.saturating_add(ticks))
                .and_then(|op| op.join())
                .map_err(|e| err("seek", e))
        }
    }

    impl Drop for MediaWatcher {
        fn drop(&mut self) {
            let _ = self.manager.RemoveCurrentSessionChanged(self.token);
            let _ = self.tx.send(Msg::Stop);
            if let Some(w) = self.worker.take() {
                let _ = w.join();
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn num(v: &serde_json::Value) -> f64 {
        match v {
            serde_json::Value::String(s) => match s.as_str() {
                "nan" => f64::NAN,
                "inf" => f64::INFINITY,
                "-inf" => f64::NEG_INFINITY,
                other => panic!("unexpected number string {other}"),
            },
            other => other.as_f64().expect("number"),
        }
    }

    /// The same interpolatedElapsed and progress cases the Swift app and the TS port run.
    #[test]
    fn matches_the_swift_fixture() {
        let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../../../fixtures/nowplaying.json");
        let doc: serde_json::Value =
            serde_json::from_str(&std::fs::read_to_string(path).expect("fixture")).unwrap();
        let mut checked = 0;
        for case in doc["cases"].as_array().unwrap() {
            let f = case["fn"].as_str().unwrap();
            if f != "interpolatedElapsed" && f != "progress" {
                continue;
            }
            let (e, d) = (num(&case["elapsed"]), num(&case["duration"]));
            let (p, s) = (case["playing"].as_bool().unwrap(), num(&case["sinceCapture"]));
            let got = if f == "progress" { progress(e, d, p, s) } else { interpolated_elapsed(e, d, p, s) };
            let want = num(&case["expected"]);
            assert!((got - want).abs() < 1e-9, "{case}: got {got}");
            checked += 1;
        }
        assert!(checked >= 20, "only {checked} fixture cases ran");
    }

    #[test]
    fn huge_and_non_finite_durations_are_unknown() {
        for bad in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY, -1.0, 0.0, 1e19, MAX_TRACK_SECS + 1.0] {
            assert_eq!(sanitize_duration(bad), 0.0, "{bad}");
        }
        assert_eq!(sanitize_duration(215.5), 215.5);
        // A live stream reporting the largest 64-bit tick count.
        assert_eq!(duration_from_ticks(0, i64::MAX), 0.0);
        assert_eq!(duration_from_ticks(i64::MIN, i64::MAX), 0.0);
        assert_eq!(duration_from_ticks(5 * 10_000_000, 65 * 10_000_000), 60.0);
        assert_eq!(duration_from_ticks(100, 50), 0.0);
    }

    #[test]
    fn positions_are_clamped() {
        assert_eq!(sanitize_position(f64::NAN), 0.0);
        assert_eq!(sanitize_position(-3.0), 0.0);
        assert_eq!(sanitize_position(1e19), MAX_TRACK_SECS);
        assert_eq!(sanitize_position(12.5), 12.5);
    }

    #[test]
    fn seek_is_clamped_and_refuses_non_finite() {
        assert_eq!(seek_ticks(f64::NAN, 100.0), None);
        assert_eq!(seek_ticks(f64::INFINITY, 100.0), None);
        assert_eq!(seek_ticks(-5.0, 100.0), Some(0));
        assert_eq!(seek_ticks(500.0, 100.0), Some(1_000_000_000));
        assert_eq!(seek_ticks(30.0, 0.0), Some(300_000_000));
        assert_eq!(seek_ticks(1e19, 1e19), Some((MAX_TRACK_SECS * 1e7) as i64));
    }

    #[test]
    fn extrapolation_moves_only_while_playing() {
        let last = 1_800_000_000.0;
        assert_eq!(elapsed_at(30.0, 200.0, true, last, last + 5.0), 35.0);
        assert_eq!(elapsed_at(30.0, 200.0, false, last, last + 5.0), 30.0);
        assert_eq!(elapsed_at(195.0, 200.0, true, last, last + 30.0), 200.0);
        // Clock skew (update in the future) never rewinds.
        assert_eq!(elapsed_at(30.0, 200.0, true, last + 9.0, last), 30.0);
        // Unset LastUpdatedTime (1601) adds nothing instead of a 400-year jump.
        assert_eq!(elapsed_at(30.0, 200.0, true, filetime_ticks_to_unix_secs(0), last), 30.0);
        assert_eq!(elapsed_at(f64::NAN, f64::NAN, true, f64::NAN, f64::NAN), 0.0);
    }

    #[test]
    fn filetime_conversion() {
        assert_eq!(filetime_ticks_to_unix_secs(UNIX_EPOCH_TICKS), 0.0);
        assert_eq!(filetime_ticks_to_unix_secs(UNIX_EPOCH_TICKS + 15_000_000), 1.5);
        assert!(filetime_ticks_to_unix_secs(i64::MIN).is_finite());
    }

    #[test]
    fn fallback_prefers_playing_then_any_open() {
        use PlaybackStatus::*;
        assert_eq!(pick_fallback(&[]), None);
        assert_eq!(pick_fallback(&[Closed, Closed]), None);
        assert_eq!(pick_fallback(&[Paused, Playing, Playing]), Some(1));
        assert_eq!(pick_fallback(&[Closed, Paused, Stopped]), Some(1));
        assert_eq!(PlaybackStatus::from_raw(99), Closed);
        assert_eq!(PlaybackStatus::from_raw(4), Playing);
    }

    #[test]
    fn reasons_merge_to_the_strongest() {
        use ChangeReason::*;
        assert_eq!([TimelineProperties, MediaProperties, PlaybackInfo].into_iter().max(), Some(MediaProperties));
        assert!(CurrentSession > MediaProperties && Initial > CurrentSession);
    }

    #[test]
    fn snapshot_maps_raw_values() {
        let now = 1_800_000_010.0;
        let raw = RawSession {
            app_id: "Spotify.exe".into(),
            title: " Song ".into(),
            artist: "".into(),
            album: "Album".into(),
            status_raw: 4,
            controls: Controls { play_pause: true, next: true, previous: false, seek: true },
            position_ticks: 30 * 10_000_000,
            start_ticks: 0,
            end_ticks: 200 * 10_000_000,
            last_updated_ticks: UNIX_EPOCH_TICKS + 1_800_000_000 * 10_000_000,
            art_key: Some("abc".into()),
        };
        let s = build_snapshot(&raw, now);
        assert_eq!(s.title.as_deref(), Some("Song"));
        assert_eq!(s.artist, None);
        assert!(s.has_track && s.playing);
        assert_eq!(s.duration, 200.0);
        assert_eq!(s.elapsed, 40.0);
        assert_eq!(s.captured_at_ms, now * 1000.0);
        assert_eq!(s.art_key.as_deref(), Some("abc"));
    }

    #[test]
    fn snapshot_survives_garbage_timeline() {
        let raw = RawSession {
            status_raw: 4,
            position_ticks: i64::MAX,
            start_ticks: i64::MIN,
            end_ticks: i64::MAX,
            last_updated_ticks: i64::MIN,
            ..Default::default()
        };
        let s = build_snapshot(&raw, f64::NAN);
        assert!(s.elapsed.is_finite() && s.duration.is_finite() && s.captured_at_ms.is_finite());
        assert_eq!(s.duration, 0.0);
        assert!(!s.has_track);
    }

    #[test]
    fn event_json_shape() {
        let ev = MediaEvent { reason: ChangeReason::MediaProperties, state: None };
        assert_eq!(serde_json::to_string(&ev).unwrap(), r#"{"reason":"mediaProperties","state":null}"#);
        let s = build_snapshot(&RawSession { status_raw: 5, ..Default::default() }, 1_800_000_000.0);
        let v = serde_json::to_value(MediaEvent { reason: ChangeReason::Initial, state: Some(s) }).unwrap();
        assert_eq!(v["state"]["status"], "paused");
        assert_eq!(v["state"]["capturedAtMs"], 1_800_000_000_000.0);
        assert_eq!(v["state"]["controls"]["playPause"], false);
    }

    #[test]
    fn art_key_is_stable_and_distinct() {
        assert_eq!(art_key(b"abc"), art_key(b"abc"));
        assert_ne!(art_key(b"abc"), art_key(b"abd"));
        assert_eq!(art_key(b"").len(), 16);
    }
}
