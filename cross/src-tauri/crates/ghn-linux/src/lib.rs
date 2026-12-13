//! Linux-only code with no GTK dependency (MPRIS, layer-shell over libloading, session
//! detection, portal settings). Gated so the crate compiles to nothing on other hosts.
#![cfg(target_os = "linux")]
