use windows::Win32::UI::Shell::{
    SHAppBarMessage, ABM_GETSTATE, ABM_GETTASKBARPOS, ABS_AUTOHIDE, APPBARDATA,
};

use crate::geom::Rect;
use crate::taskbar::{edge_from_abe, edge_from_rects, TaskbarInfo};

/// Edge, rect and auto-hide of the primary taskbar. The rect is reported even while the bar
/// is hidden. `monitor` is only used when the edge field is unusable.
pub fn query(monitor: &Rect) -> Option<TaskbarInfo> {
    let mut abd = APPBARDATA {
        cbSize: size_of::<APPBARDATA>() as u32,
        ..Default::default()
    };
    // SAFETY: `abd` is a valid, correctly sized APPBARDATA for both calls.
    let ok = unsafe { SHAppBarMessage(ABM_GETTASKBARPOS, &mut abd) };
    if ok == 0 {
        return None;
    }
    let state = unsafe { SHAppBarMessage(ABM_GETSTATE, &mut abd) } as u32;
    let rect = Rect::new(abd.rc.left, abd.rc.top, abd.rc.right, abd.rc.bottom);
    Some(TaskbarInfo {
        edge: edge_from_abe(abd.uEdge).unwrap_or_else(|| edge_from_rects(&rect, monitor)),
        rect,
        auto_hide: state & ABS_AUTOHIDE != 0,
    })
}
