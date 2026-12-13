//! Battery for the collapsed pill and the expanded view (ARCHITECTURE 3.4): one read at start,
//! one every 60 s, and one whenever the frontend asks (on expand).

use std::time::Duration;

use ghn_core::battery::{self, BatterySnapshot, StarshipSource};
use serde::Serialize;
use tauri::{AppHandle, Emitter, Manager, State};

use crate::AppState;

pub const EVENT: &str = "ghn://battery";
const POLL: Duration = Duration::from_secs(60);

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct BatteryDto {
    /// False on a desktop: the frontend hides the battery instead of showing a plug.
    pub has_battery: bool,
    pub percent: u8,
    pub is_charging: bool,
    pub is_plugged_in: bool,
    pub minutes_remaining: Option<u32>,
    /// Same wording as the Mac ("2h 10m"), `None` when no estimate exists.
    pub time_description: Option<String>,
    pub is_low: bool,
}

impl From<BatterySnapshot> for BatteryDto {
    fn from(s: BatterySnapshot) -> Self {
        BatteryDto {
            has_battery: s.has_battery,
            percent: s.percent,
            is_charging: s.is_charging,
            is_plugged_in: s.is_plugged_in,
            minutes_remaining: s.minutes_remaining,
            time_description: s.time_description(),
            is_low: s.is_low(),
        }
    }
}

/// `--fake-data`: 72 % discharging with 2:10 left, whatever the machine has.
pub fn fake() -> BatterySnapshot {
    BatterySnapshot {
        percent: 72,
        is_charging: false,
        is_plugged_in: false,
        minutes_remaining: Some(130),
        has_battery: true,
    }
}

pub fn read(fake_data: bool) -> BatteryDto {
    if fake_data {
        fake().into()
    } else {
        battery::snapshot(&StarshipSource::new()).into()
    }
}

#[tauri::command]
pub async fn battery_snapshot(state: State<'_, AppState>) -> Result<BatteryDto, String> {
    let fake_data = state.cli.fake_data;
    tauri::async_runtime::spawn_blocking(move || read(fake_data))
        .await
        .map_err(|e| e.to_string())
}

/// Emits the first reading at once, then every minute. Stops with the process.
pub fn start_poll(app: AppHandle) {
    let fake_data = app.state::<AppState>().cli.fake_data;
    let spawned = std::thread::Builder::new().name("ghn-battery".into()).spawn(move || loop {
        let _ = app.emit(EVENT, read(fake_data));
        std::thread::sleep(POLL);
    });
    if spawned.is_err() {
        eprintln!("gh-notch: battery poll thread did not start");
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fake_battery_is_72_percent_with_two_hours_ten_left() {
        let dto = read(true);
        assert!(dto.has_battery && !dto.is_charging && !dto.is_low);
        assert_eq!(dto.percent, 72);
        assert_eq!(dto.minutes_remaining, Some(130));
        assert!(dto.time_description.is_some());
    }

    #[test]
    fn dto_uses_camel_case_keys() {
        let json = serde_json::to_value(read(true)).unwrap();
        assert!(json.get("hasBattery").is_some() && json.get("minutesRemaining").is_some());
    }
}
