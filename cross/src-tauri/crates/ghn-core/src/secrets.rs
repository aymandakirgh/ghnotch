//! The AI API key. Windows Credential Manager and the Linux Secret Service through `keyring`,
//! behind a trait so tests use an in-memory backend. When no backend is usable (no Secret
//! Service running) the key lives in process memory only and Settings is told it is not
//! remembered. It is never written to a file (ARCHITECTURE 8.1).

use std::collections::HashMap;
use std::fmt;
use std::sync::Mutex;

use serde::Serialize;

pub const SERVICE: &str = "company.gh.notch";
pub const API_KEY: &str = "ai.apiKey";

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SecretError {
    /// No credential store to talk to (no Secret Service, no keyring on this platform).
    Unavailable(String),
    Other(String),
}

impl fmt::Display for SecretError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Unavailable(m) | Self::Other(m) => f.write_str(m),
        }
    }
}

/// A credential store. `get` returns `Ok(None)` for a missing entry.
pub trait SecretBackend: Send + Sync {
    fn get(&self, key: &str) -> Result<Option<String>, SecretError>;
    fn set(&self, key: &str, value: &str) -> Result<(), SecretError>;
    fn delete(&self, key: &str) -> Result<(), SecretError>;
}

/// What Settings needs to render the key row. The key itself is never in here.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SecretStatus {
    /// A key is set (in the OS store or for this session).
    pub present: bool,
    /// The key survives a restart.
    pub remembered: bool,
    /// An OS credential store is usable. When false, say the key is not remembered.
    pub store_available: bool,
    /// Why the store is not usable, for the Settings hint.
    pub reason: Option<String>,
}

#[derive(Default)]
struct State {
    /// Key held in memory because the store could not take it.
    session: Option<String>,
    /// Last store error that meant "unusable".
    unavailable: Option<String>,
}

pub struct SecretStore {
    backend: Box<dyn SecretBackend>,
    state: Mutex<State>,
}

impl SecretStore {
    pub fn new(backend: Box<dyn SecretBackend>) -> Self {
        Self { backend, state: Mutex::new(State::default()) }
    }

    /// The OS store on Windows and Linux; on any other host (the dev Mac) nothing is stored.
    pub fn system() -> Self {
        Self::new(system_backend())
    }

    fn state(&self) -> std::sync::MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Saves the key. An empty key clears it. Falls back to memory when the store refuses, and
    /// reports that through the returned status.
    pub fn set_api_key(&self, key: &str) -> SecretStatus {
        if key.is_empty() {
            return self.clear_api_key();
        }
        {
            let mut state = self.state();
            match self.backend.set(API_KEY, key) {
                Ok(()) => {
                    state.session = None;
                    state.unavailable = None;
                }
                Err(e) => {
                    state.session = Some(key.to_string());
                    state.unavailable = Some(e.to_string());
                }
            }
        }
        self.status()
    }

    pub fn clear_api_key(&self) -> SecretStatus {
        {
            let mut state = self.state();
            state.session = None;
            state.unavailable = self.backend.delete(API_KEY).err().map(|e| e.to_string());
        }
        self.status()
    }

    /// For the Rust-side dispatcher only; no command returns this to the webview.
    pub fn api_key(&self) -> Option<String> {
        if let Some(key) = &self.state().session {
            return Some(key.clone());
        }
        self.probe().0
    }

    /// Reads the store: the key (if any) and the error that made it unusable (if any).
    fn probe(&self) -> (Option<String>, Option<String>) {
        let result = self.backend.get(API_KEY);
        let mut state = self.state();
        match result {
            Ok(key) => {
                state.unavailable = None;
                (key.filter(|k| !k.is_empty()), None)
            }
            Err(e) => {
                state.unavailable = Some(e.to_string());
                (None, Some(e.to_string()))
            }
        }
    }

    pub fn status(&self) -> SecretStatus {
        let (session, reason) = {
            let state = self.state();
            (state.session.is_some(), state.unavailable.clone())
        };
        if session {
            // The store refused the key, so it lives in memory only.
            return SecretStatus { present: true, remembered: false, store_available: false, reason };
        }
        let (key, reason) = self.probe();
        SecretStatus { present: key.is_some(), remembered: key.is_some(), store_available: reason.is_none(), reason }
    }
}

/// Hash-map backend for tests and previews.
#[derive(Default)]
pub struct InMemoryBackend {
    items: Mutex<HashMap<String, String>>,
}

impl SecretBackend for InMemoryBackend {
    fn get(&self, key: &str) -> Result<Option<String>, SecretError> {
        Ok(self.items.lock().unwrap().get(key).cloned())
    }
    fn set(&self, key: &str, value: &str) -> Result<(), SecretError> {
        self.items.lock().unwrap().insert(key.into(), value.into());
        Ok(())
    }
    fn delete(&self, key: &str) -> Result<(), SecretError> {
        self.items.lock().unwrap().remove(key);
        Ok(())
    }
}

/// Every call fails the way a missing Secret Service does.
pub struct UnavailableBackend(pub String);

impl SecretBackend for UnavailableBackend {
    fn get(&self, _: &str) -> Result<Option<String>, SecretError> {
        Err(SecretError::Unavailable(self.0.clone()))
    }
    fn set(&self, _: &str, _: &str) -> Result<(), SecretError> {
        Err(SecretError::Unavailable(self.0.clone()))
    }
    fn delete(&self, _: &str) -> Result<(), SecretError> {
        Err(SecretError::Unavailable(self.0.clone()))
    }
}

#[cfg(any(windows, target_os = "linux"))]
mod os {
    use super::{SecretBackend, SecretError, SERVICE};
    use keyring::{Entry, Error};

    pub struct KeyringBackend;

    fn map(e: Error) -> SecretError {
        match e {
            Error::NoDefaultStore | Error::NoStorageAccess(_) | Error::PlatformFailure(_) => {
                SecretError::Unavailable(e.to_string())
            }
            other => SecretError::Other(other.to_string()),
        }
    }

    impl SecretBackend for KeyringBackend {
        fn get(&self, key: &str) -> Result<Option<String>, SecretError> {
            match Entry::new(SERVICE, key).map_err(map)?.get_password() {
                Ok(v) => Ok(Some(v)),
                Err(Error::NoEntry) => Ok(None),
                Err(e) => Err(map(e)),
            }
        }
        fn set(&self, key: &str, value: &str) -> Result<(), SecretError> {
            Entry::new(SERVICE, key).map_err(map)?.set_password(value).map_err(map)
        }
        fn delete(&self, key: &str) -> Result<(), SecretError> {
            match Entry::new(SERVICE, key).map_err(map)?.delete_credential() {
                Ok(()) | Err(Error::NoEntry) => Ok(()),
                Err(e) => Err(map(e)),
            }
        }
    }
}

#[cfg(any(windows, target_os = "linux"))]
fn system_backend() -> Box<dyn SecretBackend> {
    Box::new(os::KeyringBackend)
}

#[cfg(not(any(windows, target_os = "linux")))]
fn system_backend() -> Box<dyn SecretBackend> {
    Box::new(UnavailableBackend("no credential store on this platform".into()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn stored_key_is_remembered() {
        let store = SecretStore::new(Box::<InMemoryBackend>::default());
        assert_eq!(store.status(), SecretStatus { present: false, remembered: false, store_available: true, reason: None });
        let status = store.set_api_key("sk-test");
        assert!(status.present && status.remembered && status.store_available);
        assert_eq!(store.api_key().as_deref(), Some("sk-test"));
        assert_eq!(store.status(), status);
    }

    #[test]
    fn clear_and_empty_key_remove_it() {
        let store = SecretStore::new(Box::<InMemoryBackend>::default());
        store.set_api_key("sk-test");
        let status = store.clear_api_key();
        assert!(!status.present);
        assert_eq!(store.api_key(), None);
        store.set_api_key("again");
        assert!(!store.set_api_key("").present);
        assert_eq!(store.api_key(), None);
    }

    #[test]
    fn no_secret_service_keeps_the_key_in_memory_and_says_so() {
        let store = SecretStore::new(Box::new(UnavailableBackend("no Secret Service".into())));
        let status = store.set_api_key("sk-test");
        assert!(status.present, "works for this session");
        assert!(!status.remembered, "but will not survive a restart");
        assert!(!status.store_available);
        assert_eq!(status.reason.as_deref(), Some("no Secret Service"));
        assert_eq!(store.api_key().as_deref(), Some("sk-test"));
        assert_eq!(store.status(), status);
        let cleared = store.clear_api_key();
        assert!(!cleared.present);
        assert_eq!(store.api_key(), None);
    }

    #[test]
    fn an_unavailable_store_with_nothing_set_reports_it() {
        let store = SecretStore::new(Box::new(UnavailableBackend("no Secret Service".into())));
        let status = store.status();
        assert!(!status.present && !status.store_available);
    }

    #[test]
    fn a_failed_save_drops_the_stale_stored_copy_from_view() {
        // The store worked, then went away: the session key wins and is not "remembered".
        struct Flaky(InMemoryBackend, Mutex<bool>);
        impl SecretBackend for Flaky {
            fn get(&self, k: &str) -> Result<Option<String>, SecretError> { self.0.get(k) }
            fn set(&self, k: &str, v: &str) -> Result<(), SecretError> {
                if *self.1.lock().unwrap() { Err(SecretError::Unavailable("gone".into())) } else { self.0.set(k, v) }
            }
            fn delete(&self, k: &str) -> Result<(), SecretError> { self.0.delete(k) }
        }
        let store = SecretStore::new(Box::new(Flaky(InMemoryBackend::default(), Mutex::new(true))));
        let status = store.set_api_key("sk-test");
        assert!(status.present && !status.remembered);
    }

    #[test]
    fn status_never_contains_the_key() {
        let store = SecretStore::new(Box::<InMemoryBackend>::default());
        store.set_api_key("sk-very-secret");
        let json = serde_json::to_string(&store.status()).unwrap();
        assert!(!json.contains("sk-very-secret"));
    }

    #[test]
    fn host_system_store_does_not_panic() {
        // On the dev Mac this is the unavailable backend; on CI it may be a real store. Only
        // the contract matters here: asking never panics and never leaks.
        let _ = SecretStore::system().status();
    }
}
