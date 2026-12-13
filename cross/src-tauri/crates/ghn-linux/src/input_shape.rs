//! Per-state input region through GDK, loaded at runtime (libgtk-3, libgdk-3, libcairo are
//! already in the process; this only resolves their symbols). Works on X11 (XShape), Wayland
//! and XWayland, unlike tao's all-or-nothing `set_ignore_cursor_events`.

use crate::geometry::Rect;
use libloading::Library;
use std::ffi::{c_int, c_void};

#[repr(C)]
#[derive(Clone, Copy)]
struct CairoRect {
    x: c_int,
    y: c_int,
    width: c_int,
    height: c_int,
}

type GetWindow = unsafe extern "C" fn(*mut c_void) -> *mut c_void;
type Combine = unsafe extern "C" fn(*mut c_void, *mut c_void, c_int, c_int);
type CreateRect = unsafe extern "C" fn(*const CairoRect) -> *mut c_void;
type UnionRect = unsafe extern "C" fn(*mut c_void, *const CairoRect) -> c_int;
type Destroy = unsafe extern "C" fn(*mut c_void);

pub struct InputShape {
    _gtk: Library,
    _gdk: Library,
    _cairo: Library,
    get_window: GetWindow,
    combine: Combine,
    create_rect: CreateRect,
    union_rect: UnionRect,
    destroy: Destroy,
}

unsafe impl Send for InputShape {}
unsafe impl Sync for InputShape {}

fn open(names: &[&str]) -> Option<Library> {
    names.iter().find_map(|n| unsafe { Library::new(*n) }.ok())
}

impl InputShape {
    pub fn load() -> Option<InputShape> {
        let gtk = open(&["libgtk-3.so.0"])?;
        let gdk = open(&["libgdk-3.so.0"])?;
        let cairo = open(&["libcairo.so.2"])?;
        unsafe {
            Some(InputShape {
                get_window: *gtk.get::<GetWindow>(b"gtk_widget_get_window\0").ok()?,
                combine: *gdk.get::<Combine>(b"gdk_window_input_shape_combine_region\0").ok()?,
                create_rect: *cairo.get::<CreateRect>(b"cairo_region_create_rectangle\0").ok()?,
                union_rect: *cairo.get::<UnionRect>(b"cairo_region_union_rectangle\0").ok()?,
                destroy: *cairo.get::<Destroy>(b"cairo_region_destroy\0").ok()?,
                _gtk: gtk,
                _gdk: gdk,
                _cairo: cairo,
            })
        }
    }

    /// Only `rects` (GDK logical coordinates, window-relative) take pointer input; `None` or an
    /// empty slice restores input over the whole window. Returns false when the window has no
    /// GDK window yet (not realized), so the caller can retry after show.
    ///
    /// # Safety
    /// `widget` must be a valid `GtkWidget*`, used on the GTK main thread.
    pub unsafe fn set(&self, widget: *mut c_void, rects: Option<&[Rect]>) -> bool {
        let gdk_window = (self.get_window)(widget);
        if gdk_window.is_null() {
            return false;
        }
        let rects: Vec<&Rect> = rects.unwrap_or(&[]).iter().filter(|r| r.w > 0 && r.h > 0).collect();
        let Some((first, rest)) = rects.split_first() else {
            (self.combine)(gdk_window, std::ptr::null_mut(), 0, 0);
            return true;
        };
        let cr = |r: &Rect| CairoRect { x: r.x, y: r.y, width: r.w, height: r.h };
        let region = (self.create_rect)(&cr(first));
        if region.is_null() {
            return false;
        }
        for r in rest {
            (self.union_rect)(region, &cr(r));
        }
        (self.combine)(gdk_window, region, 0, 0);
        (self.destroy)(region);
        true
    }
}
