//! Host-agnostic logic (SSE, chat decoding, history, settings, placement, display selection).
//! Empty in X0; later slices add modules here and unit-test them on the Mac.

pub mod battery;
pub mod chat_decoder;
pub mod dispatcher;
pub mod display;
pub mod history;
pub mod placement;
pub mod player_pick;
pub mod secrets;
pub mod settings;
pub mod sse;

/// Crate name, used by the smoke test below and by the About panel later.
pub const CRATE: &str = "ghn-core";

#[cfg(test)]
mod tests {
    #[test]
    fn crate_name_is_stable() {
        assert_eq!(super::CRATE, "ghn-core");
    }
}
