//! Linux now playing over MPRIS on the session D-Bus (slice A8).
//!
//! The top half is plain Rust with no D-Bus types, so it is unit-tested on the Mac: metadata
//! variants, microsecond units, track-id paths, art URLs, seek planning, extrapolation and the
//! event payload (same JSON shape as `ghn_windows::media`, which the frontend already reads).
//! The `bus` module (Linux only) talks to zbus and feeds this code plain values.
//!
//! Choosing between several players is not done here: this crate must not depend on ghn-core
//! (its TLS stack needs a C cross compiler on a Mac), so the watcher reports every session and
//! `commands/media.rs` applies `ghn_core::player_pick`.
//!
//! Every duration and position is cleaned before it reaches the payload. The Mac app crashed
//! converting a 1e19 duration to an integer; here a non-finite or absurd value means "unknown"
//! (0) and nothing downstream ever sees it.

use std::collections::HashMap;
use std::io::Read;
use std::path::{Path, PathBuf};
use std::sync::Arc;

use serde::Serialize;

/// Tauri event the updates are emitted on, the same name as the Windows source.
pub const EVENT_NAME: &str = "ghn-media-changed";

/// Well-known bus names of players start with this.
pub const BUS_PREFIX: &str = "org.mpris.MediaPlayer2.";

/// `mpris:trackid` of "no track": not usable for `SetPosition`.
pub const NO_TRACK: &str = "/org/mpris/MediaPlayer2/TrackList/NoTrack";

/// Longest position or duration accepted, 30 days. Above it a player is broken or streaming
/// (some report `i64::MAX` microseconds) and the value is treated as unknown.
pub const MAX_TRACK_SECS: f64 = 30.0 * 86_400.0;

/// Cover art above this is dropped, local or remote (ARCHITECTURE 3.3).
pub const MAX_ART_BYTES: u64 = 4 * 1024 * 1024;

const MICROS: f64 = 1_000_000.0;

// ---------------------------------------------------------------------------------------------
// Numbers
// ---------------------------------------------------------------------------------------------

/// MPRIS microseconds to seconds; always finite.
pub fn micros_to_secs(us: f64) -> f64 {
    let s = us / MICROS;
    if s.is_finite() {
        s
    } else {
        0.0
    }
}

/// A position in seconds: non-finite or negative becomes 0, above `MAX_TRACK_SECS` is clamped.
pub fn sanitize_position(secs: f64) -> f64 {
    if !secs.is_finite() || secs <= 0.0 {
        0.0
    } else {
        secs.min(MAX_TRACK_SECS)
    }
}

/// A duration in seconds: non-finite, non-positive or above `MAX_TRACK_SECS` is unknown (0).
pub fn sanitize_duration(secs: f64) -> f64 {
    if secs.is_finite() && secs > 0.0 && secs <= MAX_TRACK_SECS {
        secs
    } else {
        0.0
    }
}

/// Seconds to whole microseconds for a call to the player; `None` when not finite.
pub fn secs_to_micros(secs: f64) -> Option<i64> {
    if !secs.is_finite() {
        return None;
    }
    // Clamped first so the cast can never saturate or wrap.
    Some((secs.clamp(-MAX_TRACK_SECS, MAX_TRACK_SECS) * MICROS) as i64)
}

/// Port of `NowPlayingLogic.interpolatedElapsed` (see `ghn_windows::media`): `elapsed` moved
/// forward by `since_capture` while playing, clamped to `[0, duration]` (no upper bound when the
/// duration is unknown). A negative or NaN `since_capture` never moves the position.
pub fn interpolated_elapsed(elapsed: f64, duration: f64, playing: bool, since_capture: f64) -> f64 {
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

// ---------------------------------------------------------------------------------------------
// Metadata
// ---------------------------------------------------------------------------------------------

/// A D-Bus variant reduced to what MPRIS metadata uses. Object paths arrive as `Str`.
#[derive(Clone, Debug, PartialEq)]
pub enum MetaValue {
    Str(String),
    StrList(Vec<String>),
    Int(i64),
    UInt(u64),
    Float(f64),
    Other,
}

pub type MetaMap = HashMap<String, MetaValue>;

/// What the island needs from `Metadata`.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct TrackMeta {
    pub title: String,
    pub artist: String,
    pub album: String,
    /// Seconds, 0 when unknown.
    pub duration: f64,
    pub art_url: Option<String>,
    pub track_id: Option<String>,
}

fn text(v: Option<&MetaValue>) -> String {
    match v {
        Some(MetaValue::Str(s)) => s.trim().to_owned(),
        Some(MetaValue::StrList(l)) => {
            l.iter().map(|s| s.trim()).filter(|s| !s.is_empty()).collect::<Vec<_>>().join(", ")
        }
        _ => String::new(),
    }
}

/// Microseconds from any numeric variant. Some players send the length as a string.
fn micros(v: Option<&MetaValue>) -> Option<f64> {
    match v? {
        MetaValue::Int(i) => Some(*i as f64),
        MetaValue::UInt(u) => Some(*u as f64),
        MetaValue::Float(f) => Some(*f),
        MetaValue::Str(s) => s.trim().parse::<f64>().ok(),
        _ => None,
    }
}

/// An absolute, well-formed D-Bus object path that is not the "no track" marker.
pub fn valid_track_id(id: &str) -> bool {
    id != NO_TRACK
        && id.len() > 1
        && id.len() <= 512
        && id.starts_with('/')
        && !id.ends_with('/')
        && !id.contains("//")
        && id.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'/')
}

/// Read `Metadata`. Missing or odd fields become empty, never an error.
pub fn parse_metadata(map: &MetaMap) -> TrackMeta {
    let art = text(map.get("mpris:artUrl"));
    let id = text(map.get("mpris:trackid"));
    TrackMeta {
        title: text(map.get("xesam:title")),
        artist: text(map.get("xesam:artist")),
        album: text(map.get("xesam:album")),
        duration: micros(map.get("mpris:length")).map(|us| sanitize_duration(micros_to_secs(us))).unwrap_or(0.0),
        art_url: (!art.is_empty()).then_some(art),
        track_id: valid_track_id(&id).then_some(id),
    }
}

/// `PlaybackStatus`, serialised like the Windows enum so the frontend needs one decoder.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum PlaybackStatus {
    Stopped,
    Playing,
    Paused,
}

impl PlaybackStatus {
    /// Anything unknown reads as stopped, the state that never wins a session pick over a live one.
    pub fn parse(s: &str) -> Self {
        match s {
            "Playing" => Self::Playing,
            "Paused" => Self::Paused,
            _ => Self::Stopped,
        }
    }
    pub fn is_playing(self) -> bool {
        self == Self::Playing
    }
}

// ---------------------------------------------------------------------------------------------
// Seeking
// ---------------------------------------------------------------------------------------------

/// How to move the playhead.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum SeekPlan {
    /// `SetPosition(track_id, µs)`: absolute.
    SetPosition { track_id: String, micros: i64 },
    /// `Seek(offset µs)`: for players that give no usable track id.
    Relative { offset_micros: i64 },
    /// Not allowed or not a number.
    Refuse,
}

/// `seconds` is clamped to the track (or `MAX_TRACK_SECS` when the length is unknown).
pub fn plan_seek(seconds: f64, duration: f64, track_id: Option<&str>, current_elapsed: f64, can_seek: bool) -> SeekPlan {
    if !can_seek || !seconds.is_finite() {
        return SeekPlan::Refuse;
    }
    let limit = match sanitize_duration(duration) {
        d if d > 0.0 => d,
        _ => MAX_TRACK_SECS,
    };
    let target = seconds.clamp(0.0, limit);
    match track_id.filter(|id| valid_track_id(id)) {
        Some(id) => SeekPlan::SetPosition {
            track_id: id.to_owned(),
            micros: secs_to_micros(target).unwrap_or(0),
        },
        None => SeekPlan::Relative {
            offset_micros: secs_to_micros(target - sanitize_position(current_elapsed)).unwrap_or(0),
        },
    }
}

// ---------------------------------------------------------------------------------------------
// Cover art
// ---------------------------------------------------------------------------------------------

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ArtSource {
    File(PathBuf),
    Remote(String),
    None,
}

fn percent_decode(s: &str) -> Option<String> {
    let b = s.as_bytes();
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        if b[i] == b'%' {
            let hex = std::str::from_utf8(b.get(i + 1..i + 3)?).ok()?;
            out.push(u8::from_str_radix(hex, 16).ok()?);
            i += 3;
        } else {
            out.push(b[i]);
            i += 1;
        }
    }
    String::from_utf8(out).ok()
}

/// Decide where the cover comes from. `file://` (empty host or `localhost`) and plain absolute
/// paths are local; `http(s)` is remote and only fetched when the user allowed it.
pub fn classify_art_url(url: &str) -> ArtSource {
    let url = url.trim();
    let lower = url.to_ascii_lowercase();
    if lower.starts_with("http://") || lower.starts_with("https://") {
        let after = &url[lower.find("://").map_or(0, |i| i + 3)..];
        return if after.split('/').next().is_some_and(|h| !h.is_empty()) {
            ArtSource::Remote(url.to_owned())
        } else {
            ArtSource::None
        };
    }
    let path = if lower.starts_with("file://") {
        let rest = &url[7..];
        let Some(slash) = rest.find('/') else { return ArtSource::None };
        let host = &rest[..slash];
        if !host.is_empty() && !host.eq_ignore_ascii_case("localhost") {
            return ArtSource::None;
        }
        rest[slash..].to_owned()
    } else if url.starts_with('/') {
        url.to_owned()
    } else {
        return ArtSource::None;
    };
    // Strip a query or fragment a player may append, then decode.
    let path = path.split(['?', '#']).next().unwrap_or("");
    match percent_decode(path) {
        Some(p) if p.starts_with('/') && !p.contains('\0') => ArtSource::File(PathBuf::from(p)),
        _ => ArtSource::None,
    }
}

/// Cover art bytes as the player delivered them (PNG, JPEG, GIF or WebP), kept out of the event.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ArtBlob {
    pub content_type: String,
    pub bytes: Vec<u8>,
}

/// Content type from the magic bytes; anything that is not an image is refused, whatever the
/// URL or extension claimed.
pub fn sniff_image(b: &[u8]) -> Option<&'static str> {
    if b.starts_with(&[0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A]) {
        Some("image/png")
    } else if b.starts_with(&[0xFF, 0xD8, 0xFF]) {
        Some("image/jpeg")
    } else if b.starts_with(b"GIF87a") || b.starts_with(b"GIF89a") {
        Some("image/gif")
    } else if b.len() >= 12 && &b[0..4] == b"RIFF" && &b[8..12] == b"WEBP" {
        Some("image/webp")
    } else {
        None
    }
}

/// Wrap bytes as art when they are an image within the size cap.
pub fn art_from_bytes(bytes: Vec<u8>) -> Option<ArtBlob> {
    if bytes.is_empty() || bytes.len() as u64 > MAX_ART_BYTES {
        return None;
    }
    let content_type = sniff_image(&bytes)?.to_owned();
    Some(ArtBlob { content_type, bytes })
}

/// Read a local cover. Always allowed (ARCHITECTURE 8.1). Regular files only, so a player
/// pointing at a FIFO or device cannot hang the reader; reads at most `MAX_ART_BYTES + 1`.
pub fn read_local_art(path: &Path) -> Option<ArtBlob> {
    let file = std::fs::File::open(path).ok()?;
    let meta = file.metadata().ok()?;
    if !meta.is_file() || meta.len() > MAX_ART_BYTES {
        return None;
    }
    let mut bytes = Vec::with_capacity(meta.len() as usize);
    file.take(MAX_ART_BYTES + 1).read_to_end(&mut bytes).ok()?;
    art_from_bytes(bytes)
}

/// Stable short key for an image (FNV-1a 64), so the same cover keeps the same URL. Same
/// function as the Windows source.
pub fn art_key(bytes: &[u8]) -> String {
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for b in bytes {
        h ^= u64::from(*b);
        h = h.wrapping_mul(0x0000_0100_0000_01b3);
    }
    format!("{h:016x}")
}

// ---------------------------------------------------------------------------------------------
// Player state and event payload
// ---------------------------------------------------------------------------------------------

/// What the session lets the island do right now.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Controls {
    pub play_pause: bool,
    pub next: bool,
    pub previous: bool,
    pub seek: bool,
}

/// Which signal caused an update; the highest one wins when several land in one coalescing
/// window. Same names as the Windows source.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum ChangeReason {
    TimelineProperties,
    PlaybackInfo,
    MediaProperties,
    CurrentSession,
    Initial,
}

/// One player as the frontend gets it. `elapsed` is already moved forward to `captured_at_ms`;
/// the frontend keeps extrapolating with its own `interpolatedElapsed`. Every number is finite.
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
    /// Key of the cover art, served as `ghn-art://<key>`; `None` when there is none.
    pub art_key: Option<String>,
}

/// The payload of `EVENT_NAME`. `state` is `None` when no player is running.
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MediaEvent {
    pub reason: ChangeReason,
    pub state: Option<MediaSnapshot>,
}

/// Capability flags read from the player.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Caps {
    pub can_control: bool,
    pub can_play: bool,
    pub can_pause: bool,
    pub can_go_next: bool,
    pub can_go_previous: bool,
    pub can_seek: bool,
}

impl Caps {
    /// `CanControl` false means the player ignores everything, whatever the other flags say.
    pub fn controls(&self) -> Controls {
        let c = self.can_control;
        Controls {
            play_pause: c && (self.can_play || self.can_pause),
            next: c && self.can_go_next,
            previous: c && self.can_go_previous,
            seek: c && self.can_seek,
        }
    }
}

fn non_empty(s: &str) -> Option<String> {
    let t = s.trim();
    (!t.is_empty()).then(|| t.to_owned())
}

/// Everything known about one player, as plain values.
#[derive(Clone, Debug, PartialEq)]
pub struct PlayerState {
    /// Well-known name, `org.mpris.MediaPlayer2.<app>[.instance]`.
    pub bus_name: String,
    pub track: TrackMeta,
    pub status: PlaybackStatus,
    pub caps: Caps,
    /// Last `Position` read, seconds, and the Unix time it was read at.
    pub position_secs: f64,
    pub position_at_unix: f64,
    /// When the track or play state last changed, Unix milliseconds. Feeds `player_pick`.
    pub changed_at_ms: f64,
}

impl PlayerState {
    pub fn new(bus_name: String, now_unix: f64) -> Self {
        Self {
            bus_name,
            track: TrackMeta::default(),
            status: PlaybackStatus::Stopped,
            caps: Caps::default(),
            position_secs: 0.0,
            position_at_unix: now_unix,
            changed_at_ms: now_unix * 1000.0,
        }
    }

    /// Short app name from the bus name: `org.mpris.MediaPlayer2.spotify` is `spotify`,
    /// `...vlc.instance1234` is `vlc`.
    pub fn app_id(&self) -> Option<String> {
        let rest = self.bus_name.strip_prefix(BUS_PREFIX)?;
        let first = rest.split('.').next().unwrap_or("");
        non_empty(first)
    }

    /// Position at `now_unix`: the last read moved forward while playing.
    pub fn elapsed_at(&self, now_unix: f64) -> f64 {
        let since = if now_unix.is_finite() && self.position_at_unix.is_finite() {
            (now_unix - self.position_at_unix).clamp(0.0, MAX_TRACK_SECS)
        } else {
            0.0
        };
        interpolated_elapsed(
            sanitize_position(self.position_secs),
            sanitize_duration(self.track.duration),
            self.status.is_playing(),
            since,
        )
    }

    /// Record a fresh `Position` read.
    pub fn set_position(&mut self, micros: i64, now_unix: f64) {
        self.position_secs = sanitize_position(micros_to_secs(micros as f64));
        self.position_at_unix = now_unix;
    }

    pub fn snapshot(&self, now_unix: f64, art_key: Option<String>) -> MediaSnapshot {
        let title = non_empty(&self.track.title);
        let artist = non_empty(&self.track.artist);
        MediaSnapshot {
            app_id: self.app_id(),
            has_track: title.is_some() || artist.is_some(),
            title,
            artist,
            album: non_empty(&self.track.album),
            status: self.status,
            playing: self.status.is_playing(),
            elapsed: self.elapsed_at(now_unix),
            duration: sanitize_duration(self.track.duration),
            captured_at_ms: if now_unix.is_finite() { now_unix * 1000.0 } else { 0.0 },
            controls: self.caps.controls(),
            art_key,
        }
    }
}

/// One session in an update: the payload plus what the host needs to pick and to serve art.
#[derive(Clone, Debug)]
pub struct SessionView {
    pub bus_name: String,
    pub snapshot: MediaSnapshot,
    pub changed_at_ms: f64,
    pub art: Option<Arc<ArtBlob>>,
}

/// Every player currently on the bus, sorted by bus name, plus why this update happened.
#[derive(Clone, Debug)]
pub struct MprisUpdate {
    pub reason: ChangeReason,
    pub sessions: Vec<SessionView>,
}

#[cfg(target_os = "linux")]
pub use bus::{ControlKind, MprisHandle};

// ---------------------------------------------------------------------------------------------
// D-Bus
// ---------------------------------------------------------------------------------------------

#[cfg(target_os = "linux")]
mod bus {
    use std::collections::HashMap;
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::Arc;
    use std::thread::JoinHandle;
    use std::time::{Duration, SystemTime, UNIX_EPOCH};

    use futures_util::StreamExt;
    use tokio::sync::{mpsc, oneshot};
    use zbus::fdo::DBusProxy;
    use zbus::proxy::CacheProperties;
    use zbus::{ObjectPath, OwnedVariant as OwnedValue, Variant as Value};
    use zbus::{Connection, MatchRule, MessageStream};

    use super::{
        art_from_bytes, art_key, classify_art_url, parse_metadata, plan_seek, read_local_art, ArtBlob, ArtSource,
        Caps, ChangeReason, MetaMap, MetaValue, MprisUpdate, PlaybackStatus, PlayerState, SeekPlan, SessionView,
        BUS_PREFIX, MAX_ART_BYTES,
    };

    /// Everything landing inside this window becomes one update.
    const COALESCE: Duration = Duration::from_millis(60);

    #[zbus::proxy(
        interface = "org.mpris.MediaPlayer2.Player",
        default_path = "/org/mpris/MediaPlayer2"
    )]
    trait Player {
        fn play_pause(&self) -> zbus::Result<()>;
        fn next(&self) -> zbus::Result<()>;
        fn previous(&self) -> zbus::Result<()>;
        fn seek(&self, offset: i64) -> zbus::Result<()>;
        fn set_position(&self, track_id: &ObjectPath<'_>, position: i64) -> zbus::Result<()>;

        #[zbus(property)]
        fn playback_status(&self) -> zbus::Result<String>;
        #[zbus(property)]
        fn metadata(&self) -> zbus::Result<HashMap<String, OwnedValue>>;
        #[zbus(property)]
        fn position(&self) -> zbus::Result<i64>;
        #[zbus(property)]
        fn can_control(&self) -> zbus::Result<bool>;
        #[zbus(property)]
        fn can_play(&self) -> zbus::Result<bool>;
        #[zbus(property)]
        fn can_pause(&self) -> zbus::Result<bool>;
        #[zbus(property)]
        fn can_go_next(&self) -> zbus::Result<bool>;
        #[zbus(property)]
        fn can_go_previous(&self) -> zbus::Result<bool>;
        #[zbus(property)]
        fn can_seek(&self) -> zbus::Result<bool>;
    }

    #[derive(Clone, Copy, Debug, PartialEq, Eq)]
    pub enum ControlKind {
        PlayPause,
        Next,
        Previous,
    }

    enum Cmd {
        Control { bus_name: String, kind: ControlKind, reply: oneshot::Sender<Result<bool, String>> },
        Seek { bus_name: String, seconds: f64, reply: oneshot::Sender<Result<bool, String>> },
        Snapshot { reply: oneshot::Sender<Vec<SessionView>> },
        Stop,
    }

    /// A finished cover load, sent back to the worker.
    struct ArtDone {
        bus_name: String,
        url: String,
        blob: Option<ArtBlob>,
    }

    /// Owns the D-Bus worker thread. Drop stops it.
    pub struct MprisHandle {
        cmd: mpsc::UnboundedSender<Cmd>,
        remote_art: Arc<AtomicBool>,
        worker: Option<JoinHandle<()>>,
    }

    fn now_unix() -> f64 {
        SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs_f64()).unwrap_or(0.0)
    }

    fn zerr(what: &str, e: impl std::fmt::Display) -> String {
        format!("{what}: {e}")
    }

    impl MprisHandle {
        /// Connect to the session bus and start emitting; the first update (`Initial`) is sent
        /// right away. `remote_art` is the Settings toggle (default off).
        pub fn start(remote_art: bool, sink: impl Fn(MprisUpdate) + Send + Sync + 'static) -> Result<Self, String> {
            let (cmd, rx) = mpsc::unbounded_channel();
            let flag = Arc::new(AtomicBool::new(remote_art));
            let (ready_tx, ready_rx) = std::sync::mpsc::channel::<Result<(), String>>();
            let (flag2, sink) = (flag.clone(), Arc::new(sink) as Arc<dyn Fn(MprisUpdate) + Send + Sync>);
            let worker = std::thread::Builder::new()
                .name("ghn-mpris".into())
                .spawn(move || {
                    let rt = match tokio::runtime::Builder::new_current_thread().enable_all().build() {
                        Ok(rt) => rt,
                        Err(e) => {
                            let _ = ready_tx.send(Err(zerr("runtime", e)));
                            return;
                        }
                    };
                    rt.block_on(async move {
                        match Worker::connect(flag2, sink).await {
                            Ok(w) => {
                                let _ = ready_tx.send(Ok(()));
                                w.run(rx).await;
                            }
                            Err(e) => {
                                let _ = ready_tx.send(Err(e));
                            }
                        }
                    });
                })
                .map_err(|e| e.to_string())?;
            match ready_rx.recv() {
                Ok(Ok(())) => Ok(Self { cmd, remote_art: flag, worker: Some(worker) }),
                Ok(Err(e)) => {
                    let _ = worker.join();
                    Err(e)
                }
                Err(_) => Err("mpris worker ended before it was ready".to_owned()),
            }
        }

        /// The Settings toggle changed. Covers already shown are kept until the next track.
        pub fn set_remote_art(&self, on: bool) {
            self.remote_art.store(on, Ordering::Relaxed);
        }

        async fn ask<T>(&self, make: impl FnOnce(oneshot::Sender<T>) -> Cmd) -> Result<T, String> {
            let (tx, rx) = oneshot::channel();
            self.cmd.send(make(tx)).map_err(|_| "mpris worker is not running".to_owned())?;
            rx.await.map_err(|_| "mpris worker stopped".to_owned())
        }

        /// A fresh view of every player.
        pub async fn snapshot(&self) -> Result<Vec<SessionView>, String> {
            self.ask(|reply| Cmd::Snapshot { reply }).await
        }

        /// `Ok(false)` when the player does not allow it right now.
        pub async fn control(&self, bus_name: &str, kind: ControlKind) -> Result<bool, String> {
            self.ask(|reply| Cmd::Control { bus_name: bus_name.to_owned(), kind, reply }).await?
        }

        /// Absolute position in seconds, clamped to the track; a non-finite value is refused.
        pub async fn seek(&self, bus_name: &str, seconds: f64) -> Result<bool, String> {
            self.ask(|reply| Cmd::Seek { bus_name: bus_name.to_owned(), seconds, reply }).await?
        }
    }

    impl Drop for MprisHandle {
        fn drop(&mut self) {
            let _ = self.cmd.send(Cmd::Stop);
            if let Some(w) = self.worker.take() {
                let _ = w.join();
            }
        }
    }

    struct Tracked {
        state: PlayerState,
        owner: String,
        art_url: Option<String>,
        art: Option<Arc<ArtBlob>>,
    }

    struct Worker {
        conn: Connection,
        dbus: DBusProxy<'static>,
        remote_art: Arc<AtomicBool>,
        sink: Arc<dyn Fn(MprisUpdate) + Send + Sync>,
        players: HashMap<String, Tracked>,
        art_tx: mpsc::UnboundedSender<ArtDone>,
        art_rx: Option<mpsc::UnboundedReceiver<ArtDone>>,
        pending: Option<ChangeReason>,
    }

    // -- variant conversion ------------------------------------------------------------------

    fn to_meta(v: &Value<'_>) -> MetaValue {
        match v {
            Value::Str(s) => MetaValue::Str(s.to_string()),
            Value::ObjectPath(p) => MetaValue::Str(p.to_string()),
            Value::I64(x) => MetaValue::Int(*x),
            Value::I32(x) => MetaValue::Int(i64::from(*x)),
            Value::I16(x) => MetaValue::Int(i64::from(*x)),
            Value::U64(x) => MetaValue::UInt(*x),
            Value::U32(x) => MetaValue::UInt(u64::from(*x)),
            Value::U16(x) => MetaValue::UInt(u64::from(*x)),
            Value::U8(x) => MetaValue::UInt(u64::from(*x)),
            Value::F64(x) => MetaValue::Float(*x),
            Value::Variant(inner) => to_meta(inner),
            Value::Array(a) => {
                let items: Vec<String> = a
                    .iter()
                    .filter_map(|i| match to_meta(i) {
                        MetaValue::Str(s) => Some(s),
                        _ => None,
                    })
                    .collect();
                MetaValue::StrList(items)
            }
            _ => MetaValue::Other,
        }
    }

    fn meta_map(raw: HashMap<String, OwnedValue>) -> MetaMap {
        raw.iter().map(|(k, v)| (k.clone(), to_meta(v))).collect()
    }

    // -- art ---------------------------------------------------------------------------------

    /// Remote cover, size-capped, only called when the user turned remote art on. Without a
    /// rustls crypto provider (the app installs one) building a client would panic, so skip.
    async fn fetch_remote(url: &str) -> Option<ArtBlob> {
        rustls::crypto::CryptoProvider::get_default()?;
        let client = reqwest::Client::builder()
            .redirect(reqwest::redirect::Policy::limited(3))
            .timeout(Duration::from_secs(10))
            .build()
            .ok()?;
        let mut resp = client.get(url).send().await.ok()?;
        if !resp.status().is_success() || resp.content_length().is_some_and(|l| l > MAX_ART_BYTES) {
            return None;
        }
        let mut bytes: Vec<u8> = Vec::new();
        while let Some(chunk) = resp.chunk().await.ok()? {
            if bytes.len() as u64 + chunk.len() as u64 > MAX_ART_BYTES {
                return None;
            }
            bytes.extend_from_slice(&chunk);
        }
        art_from_bytes(bytes)
    }

    // -- worker ------------------------------------------------------------------------------

    impl Worker {
        async fn connect(
            remote_art: Arc<AtomicBool>,
            sink: Arc<dyn Fn(MprisUpdate) + Send + Sync>,
        ) -> Result<Self, String> {
            let conn = Connection::session().await.map_err(|e| zerr("session bus", e))?;
            let dbus = DBusProxy::new(&conn).await.map_err(|e| zerr("dbus", e))?;
            let (art_tx, art_rx) = mpsc::unbounded_channel();
            Ok(Self {
                conn,
                dbus,
                remote_art,
                sink,
                players: HashMap::new(),
                art_tx,
                art_rx: Some(art_rx),
                pending: None,
            })
        }

        async fn proxy(&self, bus_name: &str) -> Result<PlayerProxy<'static>, String> {
            PlayerProxy::builder(&self.conn)
                .destination(bus_name.to_owned())
                .cache_properties(CacheProperties::No)
                .build()
                .await
                .map_err(|e| zerr("proxy", e))
        }

        fn mark(&mut self, r: ChangeReason) {
            self.pending = Some(self.pending.map_or(r, |p| p.max(r)));
        }

        /// Read metadata, status and capabilities, and start loading the cover when it changed.
        async fn refresh(&mut self, bus_name: &str, position: bool) {
            let Ok(proxy) = self.proxy(bus_name).await else { return };
            let now = now_unix();
            let meta = proxy.metadata().await.ok().map(meta_map);
            let status = proxy.playback_status().await.ok();
            let caps = Caps {
                can_control: proxy.can_control().await.unwrap_or(false),
                can_play: proxy.can_play().await.unwrap_or(false),
                can_pause: proxy.can_pause().await.unwrap_or(false),
                can_go_next: proxy.can_go_next().await.unwrap_or(false),
                can_go_previous: proxy.can_go_previous().await.unwrap_or(false),
                can_seek: proxy.can_seek().await.unwrap_or(false),
            };
            let pos = if position { proxy.position().await.ok() } else { None };
            let Some(p) = self.players.get_mut(bus_name) else { return };
            let before = (p.state.track.clone(), p.state.status);
            if let Some(m) = meta {
                p.state.track = parse_metadata(&m);
            }
            if let Some(s) = status {
                p.state.status = PlaybackStatus::parse(&s);
            }
            p.state.caps = caps;
            match pos {
                Some(us) => p.state.set_position(us, now),
                None if position => p.state.set_position(0, now),
                None => {}
            }
            if before.0 != p.state.track || before.1 != p.state.status {
                p.state.changed_at_ms = now * 1000.0;
            }
            let new_url = p.state.track.art_url.clone();
            if new_url != p.art_url {
                p.art_url = new_url.clone();
                p.art = None;
            }
            if let Some(url) = new_url {
                if p.art.is_none() {
                    self.load_art(bus_name.to_owned(), url);
                }
            }
        }

        fn load_art(&self, bus_name: String, url: String) {
            let tx = self.art_tx.clone();
            match classify_art_url(&url) {
                ArtSource::File(path) => {
                    tokio::task::spawn_blocking(move || {
                        let blob = read_local_art(&path);
                        let _ = tx.send(ArtDone { bus_name, url, blob });
                    });
                }
                ArtSource::Remote(u) if self.remote_art.load(Ordering::Relaxed) => {
                    tokio::spawn(async move {
                        let blob = fetch_remote(&u).await;
                        let _ = tx.send(ArtDone { bus_name, url, blob });
                    });
                }
                _ => {}
            }
        }

        async fn add_player(&mut self, bus_name: &str) {
            if !bus_name.starts_with(BUS_PREFIX) {
                return;
            }
            let Ok(name) = zbus::names::BusName::try_from(bus_name.to_owned()) else { return };
            let Ok(owner) = self.dbus.get_name_owner(name).await else { return };
            self.players.insert(
                bus_name.to_owned(),
                Tracked {
                    state: PlayerState::new(bus_name.to_owned(), now_unix()),
                    owner: owner.to_string(),
                    art_url: None,
                    art: None,
                },
            );
            self.refresh(bus_name, true).await;
            self.mark(ChangeReason::CurrentSession);
        }

        fn views(&self) -> Vec<SessionView> {
            let now = now_unix();
            let mut v: Vec<SessionView> = self
                .players
                .values()
                .map(|p| SessionView {
                    bus_name: p.state.bus_name.clone(),
                    snapshot: p.state.snapshot(now, p.art.as_ref().map(|a| art_key(&a.bytes))),
                    changed_at_ms: p.state.changed_at_ms,
                    art: p.art.clone(),
                })
                .collect();
            v.sort_by(|a, b| a.bus_name.cmp(&b.bus_name));
            v
        }

        fn flush(&mut self) {
            if let Some(reason) = self.pending.take() {
                (self.sink)(MprisUpdate { reason, sessions: self.views() });
            }
        }

        fn bus_name_of(&self, owner: &str) -> Option<String> {
            self.players.values().find(|p| p.owner == owner).map(|p| p.state.bus_name.clone())
        }

        async fn on_properties_changed(&mut self, msg: &zbus::Message) {
            let Some(sender) = msg.header().sender().map(|s| s.to_string()) else { return };
            let Some(bus_name) = self.bus_name_of(&sender) else { return };
            let body = msg.body();
            let Ok((iface, changed, invalidated)) =
                body.deserialize::<(String, HashMap<String, OwnedValue>, Vec<String>)>()
            else {
                return;
            };
            if iface != "org.mpris.MediaPlayer2.Player" {
                return;
            }
            let has = |k: &str| changed.contains_key(k) || invalidated.iter().any(|i| i == k);
            let meta = has("Metadata");
            let status = has("PlaybackStatus");
            let caps = ["CanControl", "CanPlay", "CanPause", "CanGoNext", "CanGoPrevious", "CanSeek"]
                .iter()
                .any(|k| has(k));
            if !(meta || status || caps) {
                return;
            }
            // A new track or a play/pause flip moves the playhead, and Position has no change
            // signal of its own, so read it again.
            self.refresh(&bus_name, meta || status).await;
            self.mark(if meta { ChangeReason::MediaProperties } else { ChangeReason::PlaybackInfo });
        }

        async fn on_seeked(&mut self, msg: &zbus::Message) {
            let Some(sender) = msg.header().sender().map(|s| s.to_string()) else { return };
            let Some(bus_name) = self.bus_name_of(&sender) else { return };
            let Ok(us) = msg.body().deserialize::<i64>() else { return };
            if let Some(p) = self.players.get_mut(&bus_name) {
                p.state.set_position(us, now_unix());
                self.mark(ChangeReason::TimelineProperties);
            }
        }

        async fn on_name_owner_changed(&mut self, name: &str, new_owner: &str) {
            if !name.starts_with(BUS_PREFIX) {
                return;
            }
            if new_owner.is_empty() {
                if self.players.remove(name).is_some() {
                    self.mark(ChangeReason::CurrentSession);
                }
            } else {
                self.add_player(name).await;
            }
        }

        async fn control(&mut self, bus_name: &str, kind: ControlKind) -> Result<bool, String> {
            let p = self.players.get(bus_name).ok_or_else(|| "no such player".to_owned())?;
            let allowed = p.state.caps.controls();
            let ok = match kind {
                ControlKind::PlayPause => allowed.play_pause,
                ControlKind::Next => allowed.next,
                ControlKind::Previous => allowed.previous,
            };
            if !ok {
                return Ok(false);
            }
            let proxy = self.proxy(bus_name).await?;
            match kind {
                ControlKind::PlayPause => proxy.play_pause().await,
                ControlKind::Next => proxy.next().await,
                ControlKind::Previous => proxy.previous().await,
            }
            .map_err(|e| zerr("control", e))?;
            Ok(true)
        }

        async fn seek(&mut self, bus_name: &str, seconds: f64) -> Result<bool, String> {
            let now = now_unix();
            let p = self.players.get(bus_name).ok_or_else(|| "no such player".to_owned())?;
            let plan = plan_seek(
                seconds,
                p.state.track.duration,
                p.state.track.track_id.as_deref(),
                p.state.elapsed_at(now),
                p.state.caps.controls().seek,
            );
            let proxy = self.proxy(bus_name).await?;
            let target = match plan {
                SeekPlan::Refuse if !seconds.is_finite() => {
                    return Err("seek position is not a finite number".to_owned());
                }
                SeekPlan::Refuse => return Ok(false),
                SeekPlan::SetPosition { track_id, micros } => {
                    match ObjectPath::try_from(track_id.as_str()) {
                        Ok(path) => proxy.set_position(&path, micros).await.map_err(|e| zerr("seek", e))?,
                        Err(_) => return Ok(false),
                    }
                    micros
                }
                SeekPlan::Relative { offset_micros } => {
                    proxy.seek(offset_micros).await.map_err(|e| zerr("seek", e))?;
                    super::secs_to_micros(p.state.elapsed_at(now)).unwrap_or(0).saturating_add(offset_micros)
                }
            };
            // Some players never send Seeked; move the playhead now and let a signal correct it.
            if let Some(p) = self.players.get_mut(bus_name) {
                p.state.set_position(target, now);
            }
            self.mark(ChangeReason::TimelineProperties);
            Ok(true)
        }

        async fn run(mut self, mut cmds: mpsc::UnboundedReceiver<Cmd>) {
            let mut art_rx = self.art_rx.take().expect("art receiver is taken once");
            let streams = async {
                let props = MatchRule::builder()
                    .msg_type(zbus::message::Type::Signal)
                    .interface("org.freedesktop.DBus.Properties")
                    .member("PropertiesChanged")
                    .path("/org/mpris/MediaPlayer2")
                    .build()?;
                let seeked = MatchRule::builder()
                    .msg_type(zbus::message::Type::Signal)
                    .interface("org.mpris.MediaPlayer2.Player")
                    .member("Seeked")
                    .path("/org/mpris/MediaPlayer2")
                    .build()?;
                Ok::<_, zbus::Error>((
                    MessageStream::for_match_rule(props, &self.conn, None).await?,
                    MessageStream::for_match_rule(seeked, &self.conn, None).await?,
                    self.dbus.receive_name_owner_changed().await?,
                ))
            }
            .await;
            let Ok((mut props, mut seeked, mut owners)) = streams else {
                return;
            };

            // Subscriptions first, then the list, so a player starting in between is not missed.
            if let Ok(names) = self.dbus.list_names().await {
                for n in names {
                    self.add_player(n.as_str()).await;
                }
            }
            self.pending = Some(ChangeReason::Initial);
            self.flush();

            loop {
                let deadline = self.pending.map(|_| tokio::time::Instant::now() + COALESCE);
                let flush_at = async {
                    match deadline {
                        Some(d) => tokio::time::sleep_until(d).await,
                        None => std::future::pending().await,
                    }
                };
                tokio::select! {
                    Some(Ok(msg)) = props.next() => self.on_properties_changed(&msg).await,
                    Some(Ok(msg)) = seeked.next() => self.on_seeked(&msg).await,
                    Some(sig) = owners.next() => {
                        if let Ok(args) = sig.args() {
                            let new_owner = args.new_owner().as_ref().map(|o| o.to_string()).unwrap_or_default();
                            self.on_name_owner_changed(args.name().as_str(), &new_owner).await;
                        }
                    }
                    Some(done) = art_rx.recv() => {
                        if let Some(p) = self.players.get_mut(&done.bus_name) {
                            if p.art_url.as_deref() == Some(done.url.as_str()) {
                                p.art = done.blob.map(Arc::new);
                                self.mark(ChangeReason::MediaProperties);
                            }
                        }
                    }
                    cmd = cmds.recv() => match cmd {
                        None | Some(Cmd::Stop) => break,
                        Some(Cmd::Snapshot { reply }) => { let _ = reply.send(self.views()); }
                        Some(Cmd::Control { bus_name, kind, reply }) => {
                            let _ = reply.send(self.control(&bus_name, kind).await);
                        }
                        Some(Cmd::Seek { bus_name, seconds, reply }) => {
                            let _ = reply.send(self.seek(&bus_name, seconds).await);
                        }
                    },
                    _ = flush_at => self.flush(),
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn s(v: &str) -> MetaValue {
        MetaValue::Str(v.into())
    }

    fn meta(pairs: &[(&str, MetaValue)]) -> MetaMap {
        pairs.iter().map(|(k, v)| ((*k).to_owned(), v.clone())).collect()
    }

    #[test]
    fn metadata_basic_and_artist_list() {
        let m = parse_metadata(&meta(&[
            ("xesam:title", s("  Blue in Green ")),
            ("xesam:artist", MetaValue::StrList(vec!["Miles Davis".into(), "".into(), "Bill Evans".into()])),
            ("xesam:album", s("Kind of Blue")),
            ("mpris:length", MetaValue::Int(337_000_000)),
            ("mpris:artUrl", s("file:///tmp/c.jpg")),
            ("mpris:trackid", s("/org/mpris/MediaPlayer2/Track/7")),
        ]));
        assert_eq!(m.title, "Blue in Green");
        assert_eq!(m.artist, "Miles Davis, Bill Evans");
        assert_eq!(m.album, "Kind of Blue");
        assert_eq!(m.duration, 337.0);
        assert_eq!(m.art_url.as_deref(), Some("file:///tmp/c.jpg"));
        assert_eq!(m.track_id.as_deref(), Some("/org/mpris/MediaPlayer2/Track/7"));
    }

    #[test]
    fn artist_as_plain_string_and_missing_fields() {
        let m = parse_metadata(&meta(&[("xesam:artist", s("Solo"))]));
        assert_eq!(m.artist, "Solo");
        assert_eq!(m.title, "");
        assert_eq!(m.duration, 0.0);
        assert_eq!(m.art_url, None);
        assert_eq!(parse_metadata(&MetaMap::new()), TrackMeta::default());
    }

    #[test]
    fn length_accepts_every_integer_width_float_and_string() {
        for v in [MetaValue::Int(2_000_000), MetaValue::UInt(2_000_000), MetaValue::Float(2e6), s("2000000")] {
            assert_eq!(parse_metadata(&meta(&[("mpris:length", v)])).duration, 2.0);
        }
        assert_eq!(parse_metadata(&meta(&[("mpris:length", MetaValue::Other)])).duration, 0.0);
        assert_eq!(parse_metadata(&meta(&[("mpris:length", s("soon"))])).duration, 0.0);
    }

    #[test]
    fn absurd_lengths_are_unknown() {
        // 1e19 crashed the Mac app; u64::MAX and i64::MAX are what live streams report.
        for v in [
            MetaValue::Float(1e19),
            MetaValue::UInt(u64::MAX),
            MetaValue::Int(i64::MAX),
            MetaValue::Int(-5),
            MetaValue::Float(f64::NAN),
            MetaValue::Float(f64::INFINITY),
            MetaValue::Float(f64::NEG_INFINITY),
            MetaValue::Int(0),
        ] {
            assert_eq!(parse_metadata(&meta(&[("mpris:length", v.clone())])).duration, 0.0, "{v:?}");
        }
        assert_eq!(sanitize_position(1e19), MAX_TRACK_SECS);
        assert_eq!(sanitize_position(f64::NAN), 0.0);
        assert_eq!(sanitize_position(-1.0), 0.0);
        assert_eq!(micros_to_secs(f64::INFINITY), 0.0);
    }

    #[test]
    fn track_ids() {
        assert!(valid_track_id("/org/mpris/MediaPlayer2/Track/1"));
        assert!(valid_track_id("/com/spotify/track/4uLU6hMCjMI75M1A2tKUQC"));
        assert!(!valid_track_id(NO_TRACK));
        for bad in ["", "/", "relative/path", "/a//b", "/trailing/", "/has space", "/has-dash", "spotify:track:1"] {
            assert!(!valid_track_id(bad), "{bad}");
        }
        let m = parse_metadata(&meta(&[("mpris:trackid", s(NO_TRACK))]));
        assert_eq!(m.track_id, None);
    }

    #[test]
    fn status_parsing() {
        assert_eq!(PlaybackStatus::parse("Playing"), PlaybackStatus::Playing);
        assert_eq!(PlaybackStatus::parse("Paused"), PlaybackStatus::Paused);
        assert_eq!(PlaybackStatus::parse("Stopped"), PlaybackStatus::Stopped);
        assert_eq!(PlaybackStatus::parse("whatever"), PlaybackStatus::Stopped);
    }

    #[test]
    fn seek_plans() {
        let id = Some("/org/mpris/MediaPlayer2/Track/1");
        assert_eq!(
            plan_seek(30.5, 200.0, id, 10.0, true),
            SeekPlan::SetPosition { track_id: id.unwrap().into(), micros: 30_500_000 }
        );
        // Clamped to the track, and to zero.
        assert_eq!(
            plan_seek(999.0, 200.0, id, 0.0, true),
            SeekPlan::SetPosition { track_id: id.unwrap().into(), micros: 200_000_000 }
        );
        assert_eq!(
            plan_seek(-4.0, 200.0, id, 0.0, true),
            SeekPlan::SetPosition { track_id: id.unwrap().into(), micros: 0 }
        );
        // No usable track id: relative to where the playhead is now.
        assert_eq!(plan_seek(50.0, 200.0, Some(NO_TRACK), 20.0, true), SeekPlan::Relative { offset_micros: 30_000_000 });
        assert_eq!(plan_seek(5.0, 200.0, None, 20.0, true), SeekPlan::Relative { offset_micros: -15_000_000 });
        // Refusals.
        assert_eq!(plan_seek(5.0, 200.0, id, 0.0, false), SeekPlan::Refuse);
        assert_eq!(plan_seek(f64::NAN, 200.0, id, 0.0, true), SeekPlan::Refuse);
        assert_eq!(plan_seek(f64::INFINITY, 200.0, id, 0.0, true), SeekPlan::Refuse);
        // Unknown duration: bounded by the 30 day cap, never overflows.
        assert_eq!(
            plan_seek(1e19, 0.0, id, 0.0, true),
            SeekPlan::SetPosition { track_id: id.unwrap().into(), micros: (MAX_TRACK_SECS * 1e6) as i64 }
        );
        assert_eq!(secs_to_micros(f64::NAN), None);
        assert_eq!(secs_to_micros(1e300), Some((MAX_TRACK_SECS * 1e6) as i64));
    }

    #[test]
    fn art_urls() {
        let f = |p: &str| ArtSource::File(PathBuf::from(p));
        assert_eq!(classify_art_url("file:///home/a/My%20Music/c%C3%B6ver.png"), f("/home/a/My Music/cöver.png"));
        assert_eq!(classify_art_url("file://localhost/tmp/x.jpg"), f("/tmp/x.jpg"));
        assert_eq!(classify_art_url("FILE:///tmp/x.jpg?v=2"), f("/tmp/x.jpg"));
        assert_eq!(classify_art_url("/tmp/plain.png"), f("/tmp/plain.png"));
        assert_eq!(classify_art_url("file://otherhost/tmp/x.jpg"), ArtSource::None);
        assert_eq!(classify_art_url("file:///tmp/bad%zz"), ArtSource::None);
        assert_eq!(classify_art_url("file:///tmp/nul%00x"), ArtSource::None);
        assert_eq!(classify_art_url("file:///tmp/bad%FF"), ArtSource::None);
        assert_eq!(classify_art_url("data:image/png;base64,AAAA"), ArtSource::None);
        assert_eq!(classify_art_url(""), ArtSource::None);
        assert_eq!(classify_art_url("https://i.scdn.co/image/abc"), ArtSource::Remote("https://i.scdn.co/image/abc".into()));
        assert_eq!(classify_art_url("http://example.org/a.jpg"), ArtSource::Remote("http://example.org/a.jpg".into()));
        assert_eq!(classify_art_url("https:///nohost"), ArtSource::None);
    }

    const PNG: [u8; 12] = [0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0];

    #[test]
    fn art_bytes_are_sniffed_and_capped() {
        assert_eq!(art_from_bytes(PNG.to_vec()).unwrap().content_type, "image/png");
        assert_eq!(art_from_bytes(vec![0xFF, 0xD8, 0xFF, 0xE0]).unwrap().content_type, "image/jpeg");
        assert_eq!(art_from_bytes(b"RIFF\0\0\0\0WEBPVP8 ".to_vec()).unwrap().content_type, "image/webp");
        assert_eq!(art_from_bytes(b"GIF89a....".to_vec()).unwrap().content_type, "image/gif");
        assert_eq!(art_from_bytes(b"<html>not an image</html>".to_vec()), None);
        assert_eq!(art_from_bytes(vec![]), None);
        let mut big = PNG.to_vec();
        big.resize(MAX_ART_BYTES as usize + 1, 0);
        assert_eq!(art_from_bytes(big), None);
        let mut edge = PNG.to_vec();
        edge.resize(MAX_ART_BYTES as usize, 0);
        assert!(art_from_bytes(edge).is_some());
    }

    #[test]
    fn local_art_reads_files_only_within_the_cap() {
        let dir = std::env::temp_dir().join(format!("ghn-mpris-art-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let ok = dir.join("cover.png");
        std::fs::write(&ok, PNG).unwrap();
        assert_eq!(read_local_art(&ok).unwrap().content_type, "image/png");
        let text = dir.join("notes.png");
        std::fs::write(&text, b"just text").unwrap();
        assert_eq!(read_local_art(&text), None, "extension does not make it an image");
        let big = dir.join("big.png");
        let mut bytes = PNG.to_vec();
        bytes.resize(MAX_ART_BYTES as usize + 10, 0);
        std::fs::write(&big, bytes).unwrap();
        assert_eq!(read_local_art(&big), None);
        assert_eq!(read_local_art(&dir), None, "a directory is not a cover");
        assert_eq!(read_local_art(&dir.join("missing.png")), None);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn art_key_is_stable_and_distinguishes() {
        assert_eq!(art_key(b"abc"), art_key(b"abc"));
        assert_ne!(art_key(b"abc"), art_key(b"abd"));
        assert_eq!(art_key(b"").len(), 16);
    }

    fn state(status: PlaybackStatus, pos_us: i64, dur: f64) -> PlayerState {
        let mut p = PlayerState::new("org.mpris.MediaPlayer2.spotify".into(), 1000.0);
        p.status = status;
        p.track.duration = dur;
        p.track.title = "T".into();
        p.set_position(pos_us, 1000.0);
        p
    }

    #[test]
    fn extrapolation_follows_the_swift_rules() {
        let p = state(PlaybackStatus::Playing, 30_000_000, 200.0);
        assert_eq!(p.elapsed_at(1005.0), 35.0);
        assert_eq!(p.elapsed_at(990.0), 30.0, "a clock that went back adds nothing");
        assert_eq!(p.elapsed_at(1000.0 + 500.0), 200.0, "clamped to the duration");
        assert_eq!(p.elapsed_at(f64::NAN), 30.0);
        let paused = state(PlaybackStatus::Paused, 30_000_000, 200.0);
        assert_eq!(paused.elapsed_at(1100.0), 30.0);
        let live = state(PlaybackStatus::Playing, 100_000_000, 0.0);
        assert_eq!(live.elapsed_at(1050.0), 150.0, "unknown duration has no upper clamp");
        let broken = state(PlaybackStatus::Playing, i64::MAX, 0.0);
        assert!(broken.elapsed_at(1010.0).is_finite());
        let negative = state(PlaybackStatus::Playing, -9_000_000, 200.0);
        assert_eq!(negative.elapsed_at(1000.0), 0.0);
    }

    #[test]
    fn snapshot_matches_the_windows_payload_shape() {
        let mut p = state(PlaybackStatus::Playing, 30_000_000, 200.0);
        p.track.artist = "A".into();
        p.caps = Caps { can_control: true, can_play: true, can_pause: true, can_go_next: true, can_go_previous: false, can_seek: true };
        let snap = p.snapshot(1005.0, Some("abc".into()));
        let event = MediaEvent { reason: ChangeReason::Initial, state: Some(snap) };
        let json = serde_json::to_value(&event).unwrap();
        assert_eq!(json["reason"], "initial");
        let st = &json["state"];
        assert_eq!(st["appId"], "spotify");
        assert_eq!(st["status"], "playing");
        assert_eq!(st["playing"], true);
        assert_eq!(st["hasTrack"], true);
        assert_eq!(st["elapsed"], 35.0);
        assert_eq!(st["duration"], 200.0);
        assert_eq!(st["capturedAtMs"], 1_005_000.0);
        assert_eq!(st["artKey"], "abc");
        assert_eq!(st["controls"], serde_json::json!({"playPause": true, "next": true, "previous": false, "seek": true}));
        assert_eq!(st["album"], serde_json::Value::Null);
        // No player at all.
        let none = serde_json::to_value(MediaEvent { reason: ChangeReason::CurrentSession, state: None }).unwrap();
        assert_eq!(none, serde_json::json!({"reason": "currentSession", "state": null}));
    }

    #[test]
    fn controls_follow_can_control() {
        let all = Caps { can_control: true, can_play: true, can_pause: false, can_go_next: true, can_go_previous: true, can_seek: true };
        assert_eq!(all.controls(), Controls { play_pause: true, next: true, previous: true, seek: true });
        let locked = Caps { can_control: false, ..all };
        assert_eq!(locked.controls(), Controls::default());
        assert_eq!(Caps::default().controls(), Controls::default());
    }

    #[test]
    fn app_id_from_bus_name() {
        let mk = |n: &str| PlayerState::new(n.into(), 0.0).app_id();
        assert_eq!(mk("org.mpris.MediaPlayer2.spotify").as_deref(), Some("spotify"));
        assert_eq!(mk("org.mpris.MediaPlayer2.vlc.instance4242").as_deref(), Some("vlc"));
        assert_eq!(mk("org.other.name"), None);
    }

    #[test]
    fn reasons_order_like_the_windows_source() {
        assert!(ChangeReason::Initial > ChangeReason::CurrentSession);
        assert!(ChangeReason::MediaProperties > ChangeReason::PlaybackInfo);
        assert!(ChangeReason::PlaybackInfo > ChangeReason::TimelineProperties);
    }
}
