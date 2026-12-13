//! Windows island behaviour (slice B3).
//!
//! The decisions (taskbar edge maths, hit testing, the cursor poll's state machine, the
//! full-screen verdict, reduce-motion and DWM choices) are plain Rust with no OS types, so
//! they are unit-tested on the Mac. The Win32 and WinRT calls live in `win`, compiled only
//! for Windows; they feed the pure code and apply its answers.

pub mod a11y;
pub mod dwm;
pub mod fullscreen;
pub mod geom;
pub mod media;
pub mod poll;
pub mod taskbar;

#[cfg(windows)]
pub mod win;

/// Raw window handle as an integer, so the cfg-free code never names a `windows` type.
pub type Hwnd = isize;
