//! Windows-only code (GSMTC, taskbar, full-screen detection, DWM, cursor poll).
//! Everything is gated so the crate compiles to nothing on other hosts.
#![cfg(windows)]
