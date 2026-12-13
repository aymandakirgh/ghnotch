//! Settings stored as `settings.json` in the app config dir. The API key is never part of this
//! file (see `secrets.rs`). A missing or unreadable file means defaults.

use std::fs;
use std::io;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

use serde::{Deserialize, Serialize};

use crate::dispatcher::AiEndpoint;
use crate::display::ShowOnDisplays;

/// Settings > Displays, in the JSON shape the webview and the file use.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum DisplayChoice {
    #[default]
    PrimaryOnly,
    All,
}

impl From<DisplayChoice> for ShowOnDisplays {
    fn from(choice: DisplayChoice) -> Self {
        match choice {
            DisplayChoice::PrimaryOnly => ShowOnDisplays::PrimaryOnly,
            DisplayChoice::All => ShowOnDisplays::All,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct Settings {
    pub endpoint: AiEndpoint,
    /// Remember typed commands across launches (default on, as on the Mac).
    pub history_enabled: bool,
    pub display: DisplayChoice,
    /// Off by default: the app registers nothing with the OS until the user asks.
    pub autostart: bool,
    /// Off by default: the only network calls are to the AI endpoint unless the user opts in.
    pub remote_cover_art: bool,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            endpoint: AiEndpoint::default(),
            history_enabled: true,
            display: DisplayChoice::default(),
            autostart: false,
            remote_cover_art: false,
        }
    }
}

/// A named endpoint the Settings window offers.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Preset {
    pub id: &'static str,
    pub name: &'static str,
    pub endpoint: AiEndpoint,
}

pub fn presets() -> Vec<Preset> {
    vec![
        Preset { id: "openai", name: "OpenAI", endpoint: AiEndpoint::open_ai() },
        Preset { id: "ollama", name: "Ollama (local)", endpoint: AiEndpoint::ollama() },
    ]
}

impl Settings {
    pub fn load(path: &Path) -> Self {
        fs::read(path).ok().and_then(|bytes| serde_json::from_slice(&bytes).ok()).unwrap_or_default()
    }

    pub fn save(&self, path: &Path) -> io::Result<()> {
        let bytes = serde_json::to_vec_pretty(self).map_err(io::Error::other)?;
        atomic_write(path, &bytes)
    }
}

static TMP_COUNTER: AtomicU64 = AtomicU64::new(0);

/// Temp file in the same directory, then rename, so a crash never leaves half a file.
pub(crate) fn atomic_write(path: &Path, bytes: &[u8]) -> io::Result<()> {
    if let Some(dir) = path.parent() {
        create_private_dir(dir)?;
    }
    let name = path.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
    let tmp: PathBuf = path.with_file_name(format!(
        ".{name}.{}.{}.tmp",
        std::process::id(),
        TMP_COUNTER.fetch_add(1, Ordering::Relaxed)
    ));
    write_private(&tmp, bytes)?;
    fs::rename(&tmp, path).inspect_err(|_| {
        let _ = fs::remove_file(&tmp);
    })
}

/// History holds whatever the user typed, so on Unix the file is owner-only (0600) from
/// the moment it exists, never world-readable for even a moment before a chmod.
fn write_private(path: &Path, bytes: &[u8]) -> io::Result<()> {
    use std::io::Write;
    let mut options = fs::OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    let mut file = options.open(path)?;
    file.write_all(bytes)?;
    file.sync_all()
}

fn create_private_dir(dir: &Path) -> io::Result<()> {
    let mut builder = fs::DirBuilder::new();
    builder.recursive(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::DirBuilderExt;
        builder.mode(0o700);
    }
    builder.create(dir)
}

#[cfg(test)]
mod tests {
    #[cfg(unix)]
    #[test]
    fn atomic_write_creates_owner_only_files_and_dirs() {
        use std::os::unix::fs::PermissionsExt;
        let root = std::env::temp_dir().join(format!("ghn-perm-{}", std::process::id()));
        let path = root.join("nested").join("history.json");
        super::atomic_write(&path, b"[]").unwrap();
        let file_mode = std::fs::metadata(&path).unwrap().permissions().mode() & 0o777;
        let dir_mode = std::fs::metadata(path.parent().unwrap()).unwrap().permissions().mode() & 0o777;
        let _ = std::fs::remove_dir_all(&root);
        assert_eq!(file_mode, 0o600, "history must not be readable by other users");
        assert_eq!(dir_mode, 0o700);
    }

    use super::*;

    fn temp_file(tag: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("ghn-settings-{}-{tag}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        dir.join("nested").join("settings.json")
    }

    #[test]
    fn defaults() {
        let s = Settings::default();
        assert_eq!(s.endpoint, AiEndpoint::default());
        assert!(!s.endpoint.is_configured());
        assert!(s.history_enabled);
        assert_eq!(s.display, DisplayChoice::PrimaryOnly);
        assert!(!s.autostart);
        assert!(!s.remote_cover_art);
        assert_eq!(ShowOnDisplays::from(s.display), ShowOnDisplays::PrimaryOnly);
    }

    #[test]
    fn round_trip_creates_the_directory_and_leaves_no_temp_file() {
        let path = temp_file("roundtrip");
        let s = Settings {
            endpoint: AiEndpoint::ollama(),
            history_enabled: false,
            display: DisplayChoice::All,
            autostart: true,
            remote_cover_art: true,
        };
        s.save(&path).unwrap();
        assert_eq!(Settings::load(&path), s);
        let leftovers: Vec<_> = fs::read_dir(path.parent().unwrap()).unwrap().collect();
        assert_eq!(leftovers.len(), 1);
        let _ = fs::remove_dir_all(path.parent().unwrap().parent().unwrap());
    }

    #[test]
    fn missing_corrupt_and_partial_files_fall_back_to_defaults() {
        let path = temp_file("partial");
        assert_eq!(Settings::load(&path), Settings::default());
        atomic_write(&path, b"not json").unwrap();
        assert_eq!(Settings::load(&path), Settings::default());
        atomic_write(&path, br#"{"autostart": true}"#).unwrap();
        let loaded = Settings::load(&path);
        assert!(loaded.autostart);
        assert!(loaded.history_enabled, "absent keys keep their defaults");
        let _ = fs::remove_dir_all(path.parent().unwrap().parent().unwrap());
    }

    #[test]
    fn the_file_shape_has_no_key_field() {
        let json = serde_json::to_value(Settings::default()).unwrap();
        let keys: Vec<&str> = json.as_object().unwrap().keys().map(String::as_str).collect();
        assert!(keys.iter().all(|k| !k.to_lowercase().contains("key")), "{keys:?}");
        assert_eq!(json["endpoint"]["baseURL"], "");
        assert_eq!(json["historyEnabled"], true);
        assert_eq!(json["display"], "primaryOnly");
    }

    #[test]
    fn presets_are_configured_endpoints() {
        let p = presets();
        assert_eq!(p.len(), 2);
        assert!(p.iter().all(|p| p.endpoint.is_configured()));
    }
}
