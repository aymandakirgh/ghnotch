//! Battery snapshot, adapter trait and a fake (ARCHITECTURE 3.4, 1.2). The only OS access is
//! `StarshipSource`; everything else is pure.

use std::collections::HashSet;

/// Mac `BatteryView`: below or at this level, off AC, the battery turns red.
pub const LOW_BATTERY_PERCENT: u8 = 10;

/// Port of the Mac `BatterySnapshot`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct BatterySnapshot {
    pub percent: u8,
    pub is_charging: bool,
    pub is_plugged_in: bool,
    pub minutes_remaining: Option<u32>,
    /// `false` on desktops: hide the battery in every state.
    pub has_battery: bool,
}

impl BatterySnapshot {
    pub const NO_BATTERY: BatterySnapshot = BatterySnapshot {
        percent: 100,
        is_charging: false,
        is_plugged_in: true,
        minutes_remaining: None,
        has_battery: false,
    };

    /// Same text as the Mac: "1:25 left" or "0:40 to full".
    pub fn time_description(&self) -> Option<String> {
        let minutes = self.minutes_remaining?;
        if !self.has_battery || minutes == 0 {
            return None;
        }
        let clock = format!("{}:{:02}", minutes / 60, minutes % 60);
        Some(if self.is_charging { format!("{clock} to full") } else { format!("{clock} left") })
    }

    /// Red state: on battery, at or below the threshold.
    pub fn is_low(&self) -> bool {
        self.has_battery && !self.is_charging && !self.is_plugged_in && self.percent <= LOW_BATTERY_PERCENT
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RawState {
    Unknown,
    Charging,
    Discharging,
    Empty,
    Full,
    /// Linux "Not charging" at a charge threshold.
    Paused,
}

/// One cell as the adapter reads it, before combining.
#[derive(Debug, Clone, PartialEq)]
pub struct RawBattery {
    pub state: RawState,
    /// 0.0..=1.0
    pub charge: f64,
    pub energy_full_wh: f64,
    pub energy_rate_w: f64,
    pub minutes_to_empty: Option<u32>,
    pub minutes_to_full: Option<u32>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BatteryError(pub String);

/// The seam: the real adapter and the fake both implement it.
pub trait BatterySource {
    /// System batteries only. Peripherals must already be filtered out.
    fn read(&self) -> Result<Vec<RawBattery>, BatteryError>;
}

/// Combine system batteries energy-weighted into one snapshot. No batteries means a desktop.
pub fn combine(raw: &[RawBattery]) -> BatterySnapshot {
    if raw.is_empty() {
        return BatterySnapshot::NO_BATTERY;
    }
    let total_full: f64 = raw.iter().map(|b| b.energy_full_wh.max(0.0)).sum();
    let charge = if total_full > 0.0 {
        raw.iter().map(|b| b.charge * b.energy_full_wh.max(0.0)).sum::<f64>() / total_full
    } else {
        raw.iter().map(|b| b.charge).sum::<f64>() / raw.len() as f64
    };
    let percent = (charge * 100.0).round().clamp(0.0, 100.0) as u8;

    let is_charging = raw.iter().any(|b| b.state == RawState::Charging);
    // Plugged in = Charging or Full, Paused (charge threshold), or Unknown with no energy flow.
    let is_plugged_in = raw.iter().any(|b| match b.state {
        RawState::Charging | RawState::Full | RawState::Paused => true,
        RawState::Unknown => b.energy_rate_w == 0.0,
        RawState::Discharging | RawState::Empty => false,
    });

    let times = raw.iter().map(|b| if is_charging { b.minutes_to_full } else { b.minutes_to_empty });
    let minutes_remaining = times.flatten().filter(|m| *m > 0).max();

    BatterySnapshot { percent, is_charging, is_plugged_in, minutes_remaining, has_battery: true }
}

/// Read a source and combine. A read error counts as no battery, so the UI hides it instead of
/// showing a stale or invented value.
pub fn snapshot(source: &dyn BatterySource) -> BatterySnapshot {
    source.read().map(|raw| combine(&raw)).unwrap_or(BatterySnapshot::NO_BATTERY)
}

/// Test double.
pub struct FakeBattery(pub Result<Vec<RawBattery>, BatteryError>);

impl BatterySource for FakeBattery {
    fn read(&self) -> Result<Vec<RawBattery>, BatteryError> {
        self.0.clone()
    }
}

/// Model names of power-supply entries with `scope` = `Device` (mouse, headset), read from a
/// sysfs-like directory. Pure on the path so tests can point at a temp tree.
pub fn device_scope_models(power_supply_root: &std::path::Path) -> HashSet<String> {
    let mut out = HashSet::new();
    let Ok(entries) = std::fs::read_dir(power_supply_root) else { return out };
    for entry in entries.flatten() {
        let dir = entry.path();
        let scope = std::fs::read_to_string(dir.join("scope")).unwrap_or_default();
        if scope.trim().eq_ignore_ascii_case("device") {
            if let Ok(model) = std::fs::read_to_string(dir.join("model_name")) {
                out.insert(model.trim().to_string());
            }
        }
    }
    out
}

/// The real adapter, `starship-battery`. Peripherals are dropped by `scope=Device` on Linux
/// (matched by model name, since the crate does not expose the sysfs path).
pub struct StarshipSource {
    device_models: HashSet<String>,
}

impl StarshipSource {
    pub fn new() -> Self {
        let device_models = if cfg!(target_os = "linux") {
            device_scope_models(std::path::Path::new("/sys/class/power_supply"))
        } else {
            HashSet::new()
        };
        StarshipSource { device_models }
    }
}

impl Default for StarshipSource {
    fn default() -> Self {
        Self::new()
    }
}

impl BatterySource for StarshipSource {
    fn read(&self) -> Result<Vec<RawBattery>, BatteryError> {
        use starship_battery::units::{energy::watt_hour, power::watt, ratio::ratio, time::minute};
        use starship_battery::State;
        let err = |e: starship_battery::Error| BatteryError(e.to_string());
        let manager = starship_battery::Manager::new().map_err(err)?;
        let mut out = Vec::new();
        for b in manager.batteries().map_err(err)? {
            let b = b.map_err(err)?;
            if b.model().is_some_and(|m| self.device_models.contains(m.trim())) {
                continue;
            }
            out.push(RawBattery {
                state: match b.state() {
                    State::Charging => RawState::Charging,
                    State::Discharging => RawState::Discharging,
                    State::Empty => RawState::Empty,
                    State::Full => RawState::Full,
                    State::Paused => RawState::Paused,
                    _ => RawState::Unknown,
                },
                charge: f64::from(b.state_of_charge().get::<ratio>()),
                energy_full_wh: f64::from(b.energy_full().get::<watt_hour>()),
                energy_rate_w: f64::from(b.energy_rate().get::<watt>()),
                minutes_to_empty: b.time_to_empty().map(|t| f64::from(t.get::<minute>()).round() as u32),
                minutes_to_full: b.time_to_full().map(|t| f64::from(t.get::<minute>()).round() as u32),
            });
        }
        Ok(out)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn cell(state: RawState, charge: f64, full: f64) -> RawBattery {
        RawBattery {
            state,
            charge,
            energy_full_wh: full,
            energy_rate_w: 10.0,
            minutes_to_empty: Some(130),
            minutes_to_full: Some(40),
        }
    }

    #[test]
    fn no_batteries_is_a_desktop() {
        let s = snapshot(&FakeBattery(Ok(vec![])));
        assert_eq!(s, BatterySnapshot::NO_BATTERY);
        assert!(!s.has_battery);
        assert_eq!(s.time_description(), None);
        assert!(!s.is_low());
    }

    #[test]
    fn read_error_hides_the_battery() {
        let s = snapshot(&FakeBattery(Err(BatteryError("boom".into()))));
        assert!(!s.has_battery);
    }

    #[test]
    fn discharging_laptop() {
        let s = combine(&[cell(RawState::Discharging, 0.72, 50.0)]);
        assert_eq!((s.percent, s.is_charging, s.is_plugged_in), (72, false, false));
        assert_eq!(s.minutes_remaining, Some(130));
        assert_eq!(s.time_description().as_deref(), Some("2:10 left"));
    }

    #[test]
    fn charging_uses_time_to_full() {
        let s = combine(&[cell(RawState::Charging, 0.5, 50.0)]);
        assert!(s.is_charging && s.is_plugged_in);
        assert_eq!(s.time_description().as_deref(), Some("0:40 to full"));
    }

    #[test]
    fn full_is_plugged_but_not_charging() {
        let s = combine(&[cell(RawState::Full, 1.0, 50.0)]);
        assert!(!s.is_charging && s.is_plugged_in);
    }

    #[test]
    fn paused_at_charge_threshold_counts_as_plugged() {
        let s = combine(&[cell(RawState::Paused, 0.8, 50.0)]);
        assert!(!s.is_charging && s.is_plugged_in);
    }

    #[test]
    fn unknown_with_zero_rate_is_plugged_unknown_with_flow_is_not() {
        let mut c = cell(RawState::Unknown, 0.8, 50.0);
        c.energy_rate_w = 0.0;
        assert!(combine(&[c.clone()]).is_plugged_in);
        c.energy_rate_w = 7.0;
        assert!(!combine(&[c]).is_plugged_in);
    }

    #[test]
    fn two_batteries_are_energy_weighted() {
        // 100 % of 20 Wh and 0 % of 60 Wh is 25 %, not the 50 % plain average.
        let s = combine(&[cell(RawState::Discharging, 1.0, 20.0), cell(RawState::Discharging, 0.0, 60.0)]);
        assert_eq!(s.percent, 25);
    }

    #[test]
    fn zero_capacity_falls_back_to_plain_average() {
        let s = combine(&[cell(RawState::Discharging, 0.4, 0.0), cell(RawState::Discharging, 0.6, 0.0)]);
        assert_eq!(s.percent, 50);
    }

    #[test]
    fn percent_is_clamped() {
        assert_eq!(combine(&[cell(RawState::Full, 1.3, 10.0)]).percent, 100);
        assert_eq!(combine(&[cell(RawState::Empty, -0.2, 10.0)]).percent, 0);
    }

    #[test]
    fn low_battery_matches_the_mac_threshold() {
        let low = |p: f64, st| combine(&[cell(st, p, 50.0)]).is_low();
        assert!(low(0.10, RawState::Discharging));
        assert!(!low(0.11, RawState::Discharging));
        assert!(!low(0.05, RawState::Charging));
        assert!(!low(0.05, RawState::Full));
        assert_eq!(LOW_BATTERY_PERCENT, 10);
    }

    #[test]
    fn time_description_hides_zero_and_missing_minutes() {
        let mut s = combine(&[cell(RawState::Discharging, 0.5, 50.0)]);
        s.minutes_remaining = Some(0);
        assert_eq!(s.time_description(), None);
        s.minutes_remaining = None;
        assert_eq!(s.time_description(), None);
        s.minutes_remaining = Some(85);
        assert_eq!(s.time_description().as_deref(), Some("1:25 left"));
    }

    #[test]
    fn device_scope_entries_are_listed_by_model() {
        let root = std::env::temp_dir().join(format!("ghn-ps-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&root);
        for (dir, scope, model) in [("BAT0", "System", "LAPTOP"), ("hidpp_battery_0", "Device", "MX Master")] {
            let p = root.join(dir);
            std::fs::create_dir_all(&p).unwrap();
            std::fs::write(p.join("scope"), format!("{scope}\n")).unwrap();
            std::fs::write(p.join("model_name"), format!("{model}\n")).unwrap();
        }
        let got = device_scope_models(&root);
        assert_eq!(got, HashSet::from(["MX Master".to_string()]));
        std::fs::remove_dir_all(&root).unwrap();
        assert!(device_scope_models(&root).is_empty());
    }
}
