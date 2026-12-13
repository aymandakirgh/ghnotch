//! Linux window behaviour with no GTK crate: session detection, settings parsing, geometry
//! helpers (all host-agnostic and unit-tested on the Mac) plus the pieces that need a Linux
//! host (libloading FFI for layer-shell and the input shape, x11rb full-screen check).

pub mod fullscreen;
pub mod geometry;
pub mod mpris;
pub mod session;
pub mod settings;
pub mod system;

#[cfg(target_os = "linux")]
pub mod input_shape;
#[cfg(target_os = "linux")]
pub mod layer_shell;
#[cfg(target_os = "linux")]
pub mod x11;
#[cfg(target_os = "linux")]
pub mod startup;
