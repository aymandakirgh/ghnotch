//! What the frontend needs to know once at start: OS, accessibility flags, locale, and the CI
//! debug flags. Later changes arrive as events (`ghn://a11y`).

use serde::Serialize;
use tauri::State;

use crate::cli::Hold;
use crate::AppState;

/// 2026-12-13T09:41:00Z. `--fake-data` pins the clock here so a screenshot never changes.
pub const FAKE_NOW_EPOCH_MS: i64 = 1_797_154_860_000;

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct FakeTrack {
    pub title: &'static str,
    pub artist: &'static str,
    pub album: &'static str,
    pub duration_secs: f64,
    pub position_secs: f64,
    pub is_playing: bool,
}

/// Deterministic stand-ins for everything outside the app. The AI answer goes through the
/// frontend's mock stream; no request is made.
#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct FakeData {
    pub now_epoch_ms: i64,
    pub time_zone: &'static str,
    pub track: FakeTrack,
    pub ai_prompt: &'static str,
    pub ai_answer: &'static str,
}

pub const FAKE: FakeData = FakeData {
    now_epoch_ms: FAKE_NOW_EPOCH_MS,
    time_zone: "UTC",
    track: FakeTrack {
        title: "Night Drive",
        artist: "The Island Band",
        album: "Notch",
        duration_secs: 215.0,
        position_secs: 62.0,
        is_playing: true,
    },
    ai_prompt: "What is the capital of Italy?",
    ai_answer: "Rome is the capital of Italy.",
};

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct EnvInfo {
    pub os: &'static str,
    pub reduce_motion: bool,
    pub high_contrast: bool,
    /// BCP 47 tag from the session (`LC_ALL`, `LC_TIME`, `LANG`), `None` when the OS has no
    /// such variable (Windows): the frontend then uses `navigator.language`.
    pub locale: Option<String>,
    pub fake_data: bool,
    pub hold: Option<Hold>,
    pub fake: Option<FakeData>,
}

pub fn os_name() -> &'static str {
    if cfg!(windows) {
        "windows"
    } else if cfg!(target_os = "linux") {
        "linux"
    } else {
        "other"
    }
}

/// `de_DE.UTF-8@euro` -> `de-DE`; `C` and `POSIX` mean "no preference".
pub fn locale_from(get: impl Fn(&str) -> Option<String>) -> Option<String> {
    ["LC_ALL", "LC_TIME", "LANG"].iter().find_map(|key| {
        let raw = get(key)?;
        let base = raw.split(['.', '@']).next()?.trim();
        (!base.is_empty() && base != "C" && base != "POSIX").then(|| base.replace('_', "-"))
    })
}

#[tauri::command]
pub async fn env_info(state: State<'_, AppState>) -> Result<EnvInfo, String> {
    let fake_data = state.cli.fake_data;
    Ok(EnvInfo {
        os: os_name(),
        reduce_motion: state.platform.reduce_motion(),
        high_contrast: state.platform.high_contrast(),
        locale: locale_from(|k| std::env::var(k).ok()),
        fake_data,
        hold: state.cli.hold,
        fake: fake_data.then(|| FAKE.clone()),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn env<'a>(pairs: &'a [(&'a str, &'a str)]) -> impl Fn(&str) -> Option<String> + 'a {
        move |k| pairs.iter().find(|(key, _)| *key == k).map(|(_, v)| (*v).to_owned())
    }

    #[test]
    fn locale_strips_encoding_and_modifier() {
        assert_eq!(locale_from(env(&[("LANG", "de_DE.UTF-8@euro")])).as_deref(), Some("de-DE"));
    }

    #[test]
    fn lc_time_beats_lang_and_lc_all_beats_both() {
        let pairs = [("LANG", "en_US.UTF-8"), ("LC_TIME", "en_GB.UTF-8")];
        assert_eq!(locale_from(env(&pairs)).as_deref(), Some("en-GB"));
        let pairs = [("LANG", "en_US.UTF-8"), ("LC_ALL", "it_IT.UTF-8")];
        assert_eq!(locale_from(env(&pairs)).as_deref(), Some("it-IT"));
    }

    #[test]
    fn c_locale_and_empty_mean_unknown() {
        assert_eq!(locale_from(env(&[("LANG", "C")])), None);
        assert_eq!(locale_from(env(&[("LC_ALL", ""), ("LANG", "POSIX")])), None);
        assert_eq!(locale_from(env(&[])), None);
    }

    #[test]
    fn fake_clock_is_the_fixed_instant() {
        // 2026-12-13T09:41:00Z, checked against `date -u`.
        assert_eq!(FAKE.now_epoch_ms / 1000, 1_797_154_860);
    }
}
