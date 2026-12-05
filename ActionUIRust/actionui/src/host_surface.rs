// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

//! The `HostSurface` element: a part of the window that the program draws with its own
//! renderer (Metal, wgpu, ...), while ActionUI does the rest of the window. Needs the
//! `host-surface` feature (macOS, iOS, Linux, Windows and Android); on macOS and iOS `App::new` registers the element.
//!
//! ActionUI JSON places the element and names it:
//!
//! ```json
//! { "type": "HostSurface", "id": 5, "properties": { "surfaceName": "canvas" } }
//! ```
//!
//! The program binds a [`SurfaceDelegate`] to that name with [`set_delegate`] (or `App::set_surface_delegate`),
//! before or after the JSON loads, and gets the native surface of every element with that
//! name, in every window:
//!
//! - [`SurfaceDelegate::created`]: build the renderer on [`SurfaceInfo::handle`] (on macOS a
//!   `CAMetalLayer`; on Linux and Windows, and for an element with "kind": "sink", a frame sink, see
//!   [`SurfaceId::present_pixels`]), sized in pixels.
//!   With the `wgpu` feature, [`wgpu_surface`] does it for wgpu.
//! - [`SurfaceDelegate::changed`]: resize to the new pixel size before the next frame.
//! - [`SurfaceDelegate::suspended`] / [`SurfaceDelegate::resumed`]: the surface left the screen
//!   (hidden, an occluded window, a collapsed layout) or came back. Ask for no drawable meanwhile.
//! - [`SurfaceDelegate::destroyed`]: stop all use of the handle before returning (join a render
//!   thread, drop the swapchain). It comes before the "created" of a successor.
//! - [`SurfaceDelegate::frame`]: a display refresh, while the element's `continuous` is true or
//!   after [`SurfaceId::request_frame`].
//! - [`SurfaceDelegate::input`]: pointer, touch, scroll, gestures, keys, focus.
//!
//! # Threads
//!
//! Every delegate method runs on the main thread. [`SurfaceId::request_frame`],
//! [`SurfaceId::set_continuous`] and [`SurfaceId::present_pixels`] (and, on Linux,
//! `SurfaceId::present_dmabuf` and `SurfaceId::dmabuf_formats`) may be called from any thread
//! and never wait. A render thread must not call [`crate::Window`] getters (they wait for the
//! main thread) while [`SurfaceDelegate::destroyed`] may be joining it; pace it by the frame
//! callback instead.
//!
//! # Panics
//!
//! A panic in a delegate method is caught and logged, like one in an action handler.

use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::ffi::{CStr, c_char, c_void};
use std::mem::ManuallyDrop;
use std::ptr::NonNull;

use actionui_sys::host_surface as sys;

#[cfg(not(target_os = "android"))]
use crate::App;
use crate::{Result, ffi};

/// One announced surface, unique for the life of the process: every "created" brings a new one.
/// Key the renderer's state by it.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub struct SurfaceId(u64);

impl SurfaceId {
    /// The number the C interface uses.
    pub fn get(self) -> u64 {
        self.0
    }

    /// Asks for one [`SurfaceDelegate::frame`] at the next display refresh. Any thread; never
    /// waits. Does nothing once the surface is destroyed.
    pub fn request_frame(self) {
        unsafe { sys::actionUIHostSurfaceRequestFrame(self.0) };
    }

    /// Turns a frame callback at every display refresh on or off, until the element's
    /// `continuous` property changes. Any thread; never waits.
    pub fn set_continuous(self, continuous: bool) {
        unsafe { sys::actionUIHostSurfaceSetContinuous(self.0, continuous) };
    }

    /// Sets the cursor over the surface. Main thread only. Returns false when the surface is
    /// no longer alive.
    pub fn set_cursor(self, cursor: Cursor) -> Result<bool> {
        ffi::require_main_thread()?;
        Ok(unsafe { sys::actionUIHostSurfaceSetCursor(self.0, cursor as i32) })
    }

    /// Shows one finished frame on a frame-sink surface ([`SurfaceHandle::FrameSink`]): `height`
    /// rows of `width` pixels, 4 bytes each in `format`, `stride` bytes apart. The pixels are copied
    /// before it returns; the newest frame wins when several come between two display refreshes.
    /// Render at the pixel size of the last `created` or `changed`. Any thread; never waits.
    /// Returns false when the surface is not a live frame sink (a Metal layer, say), when `width` or
    /// `height` is 0, when `stride` is less than `width * 4`, or when `pixels` is too short for the
    /// frame.
    pub fn present_pixels(self, width: u32, height: u32, stride: u32, format: PixelFormat, pixels: &[u8]) -> bool {
        if width == 0 || height == 0 || (stride as u64) < width as u64 * 4 {
            return false;
        }
        let needed = stride as u64 * (height as u64 - 1) + width as u64 * 4;
        if (pixels.len() as u64) < needed {
            return false;
        }
        unsafe { sys::actionUIHostSurfacePresentPixels(self.0, width, height, stride, format as i32, pixels.as_ptr().cast()) }
    }

    /// Linux only: shows a dmabuf frame (a GPU buffer shared by file descriptor) on a frame-sink
    /// surface, as [`present_pixels`](Self::present_pixels) shows pixels, but without a copy: GTK
    /// imports the buffer into its renderer. `release` runs once, on the main thread, when GTK no
    /// longer reads the buffer (a newer frame replaced it, or the surface was destroyed); after that
    /// the buffer may be drawn into again. Any thread; never waits.
    ///
    /// Returns false, and drops `release` without calling it, when the surface is not a live frame
    /// sink, when the size is 0, when there are no planes or more than 4, or when the display cannot
    /// import the `fourcc` with the `modifier` (see [`dmabuf_formats`](Self::dmabuf_formats)).
    ///
    /// # Safety
    /// Every plane's file descriptor must stay open, and the buffer must not be drawn into, until
    /// `release` runs. The GPU must have finished drawing into the buffer (most drivers attach that wait
    /// to the dmabuf themselves).
    #[cfg(target_os = "linux")]
    pub unsafe fn present_dmabuf(self, buffer: &Dmabuf, release: impl FnOnce() + Send + 'static) -> bool {
        if buffer.planes.is_empty() || buffer.planes.len() > 4 {
            return false;
        }
        let mut planes = [sys::AUIHostDmabufPlane::default(); 4];
        for (slot, plane) in planes.iter_mut().zip(&buffer.planes) {
            *slot = sys::AUIHostDmabufPlane { fd: plane.fd, offset: plane.offset, stride: plane.stride };
        }
        type Release = Box<dyn FnOnce() + Send>;
        unsafe extern "C" fn call_release(data: *mut c_void) {
            let release = unsafe { Box::from_raw(data.cast::<Release>()) };
            ffi::guard("dmabuf release", (), move || release());
        }
        let data = Box::into_raw(Box::new(Box::new(release) as Release));
        let description = sys::AUIHostDmabuf {
            structSize: std::mem::size_of::<sys::AUIHostDmabuf>() as u32,
            width: buffer.width,
            height: buffer.height,
            fourcc: buffer.fourcc,
            modifier: buffer.modifier,
            premultiplied: buffer.premultiplied,
            planeCount: buffer.planes.len() as u32,
            planes,
            release: Some(call_release),
            releaseData: data.cast(),
        };
        let shown = unsafe { sys::actionUIHostSurfacePresentDmabuf(self.0, &description) };
        if !shown {
            // Never called for a refused frame: drop it here.
            drop(unsafe { Box::from_raw(data) });
        }
        shown
    }

    /// Linux only: the formats (fourcc and modifier) the display can import as dmabuf frames, so the
    /// program can allocate buffers it takes. Empty when the surface is not a live frame sink. Any thread.
    #[cfg(target_os = "linux")]
    pub fn dmabuf_formats(self) -> Vec<DmabufFormat> {
        let count = unsafe { sys::actionUIHostSurfaceCopyDmabufFormats(self.0, std::ptr::null_mut(), 0) };
        let mut formats = vec![sys::AUIHostDmabufFormat::default(); count as usize];
        let all = unsafe { sys::actionUIHostSurfaceCopyDmabufFormats(self.0, formats.as_mut_ptr(), count) };
        formats.truncate(all.min(count) as usize);
        formats.into_iter().map(|format| DmabufFormat { fourcc: format.fourcc, modifier: format.modifier }).collect()
    }
}

/// A dmabuf frame for [`SurfaceId::present_dmabuf`] (Linux): the buffer's size, its pixel format
/// (a `DRM_FORMAT_` fourcc from drm_fourcc.h) and memory layout (a `DRM_FORMAT_MOD_` modifier; 0 is
/// the plain linear layout), and 1 to 4 planes.
#[cfg(target_os = "linux")]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Dmabuf {
    pub width: u32,
    pub height: u32,
    pub fourcc: u32,
    pub modifier: u64,
    /// Colors premultiplied by alpha.
    pub premultiplied: bool,
    pub planes: Vec<DmabufPlane>,
}

/// One plane of a [`Dmabuf`]: its file descriptor (still owned by the program), and where its pixels
/// start and how far apart its rows are, in bytes.
#[cfg(target_os = "linux")]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct DmabufPlane {
    pub fd: std::os::fd::RawFd,
    pub offset: u32,
    pub stride: u32,
}

/// A pixel format and memory layout the display can import, from [`SurfaceId::dmabuf_formats`].
#[cfg(target_os = "linux")]
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct DmabufFormat {
    pub fourcc: u32,
    pub modifier: u64,
}

/// The layout of the pixels given to [`SurfaceId::present_pixels`]: 4 bytes per pixel, in this order.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(i32)]
pub enum PixelFormat {
    /// Blue, green, red, alpha; colors premultiplied by alpha.
    Bgra8Premultiplied = sys::AUI_HOST_PIXEL_BGRA8_PREMULTIPLIED,
    /// Red, green, blue, alpha; colors premultiplied by alpha.
    Rgba8Premultiplied = sys::AUI_HOST_PIXEL_RGBA8_PREMULTIPLIED,
    /// Blue, green, red, unused: opaque.
    Bgrx8 = sys::AUI_HOST_PIXEL_BGRX8,
    /// Red, green, blue, unused: opaque.
    Rgbx8 = sys::AUI_HOST_PIXEL_RGBX8,
}

/// The native surface the program draws into.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[non_exhaustive]
pub enum SurfaceHandle {
    /// A `CAMetalLayer *` (macOS). For wgpu: `SurfaceTargetUnsafe::CoreAnimationLayer`.
    MetalLayer(NonNull<c_void>),
    /// An `ANativeWindow *` (Android). For wgpu: an `AndroidNdk` raw window handle.
    NativeWindow(NonNull<c_void>),
    /// A GtkGLArea (Linux, the element's "kind" "gl"): no handle; draw in [`SurfaceDelegate::render`].
    GlArea,
    /// A frame sink (the element's "kind": "sink", and the native kind on Linux and Windows): no handle; render anywhere at the
    /// surface's pixel size and present the pixels with [`SurfaceId::present_pixels`]. For wgpu:
    /// `wgpu_surface::FrameSink` (the `wgpu` feature).
    FrameSink,
    /// A kind this version of the crate does not know, with its C value.
    Other(i32),
}

/// A surface as a [`SurfaceDelegate`] sees it. The handle is valid until
/// [`SurfaceDelegate::destroyed`] for this `id` returns.
#[derive(Clone, Debug)]
pub struct SurfaceInfo {
    pub id: SurfaceId,
    /// The window and element ID of the HostSurface element, as in the ActionUI JSON.
    pub window_uuid: String,
    pub view_id: i64,
    pub handle: SurfaceHandle,
    pub width_points: f64,
    pub height_points: f64,
    /// Pixels per point.
    pub scale: f64,
    /// Nonzero in created and changed.
    pub width_pixels: u32,
    pub height_pixels: u32,
}

/// A client of HostSurface elements. Every method runs on the main thread.
pub trait SurfaceDelegate: 'static {
    fn created(&mut self, surface: &SurfaceInfo);
    fn changed(&mut self, _surface: &SurfaceInfo) {}
    fn suspended(&mut self, _surface: &SurfaceInfo) {}
    fn resumed(&mut self, _surface: &SurfaceInfo) {}
    /// Stop all use of the handle before returning. When the delegate's own call caused it (closing the
    /// window inside `created`, say), it arrives right after that call returns.
    fn destroyed(&mut self, surface: &SurfaceInfo);
    /// `timestamp`: the target presentation time in seconds on the display clock; use
    /// differences only.
    fn frame(&mut self, _surface: SurfaceId, _timestamp: f64) {}
    fn input(&mut self, _surface: SurfaceId, _event: &InputEvent) {}
    /// A GL area only ([`SurfaceHandle::GlArea`], Linux): draw now, with GTK's GL context current and
    /// its framebuffer bound. Each frame callback asks for one; GTK also renders when it redraws the area.
    /// The surface events come with the context current too, so GL objects are made in `created` and
    /// freed in `destroyed`. The program brings its own GL loader.
    fn render(&mut self, _surface: SurfaceId) {}
}

/// The cursor over a surface.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(i32)]
pub enum Cursor {
    Arrow = sys::AUI_HOST_CURSOR_ARROW,
    IBeam = sys::AUI_HOST_CURSOR_I_BEAM,
    Crosshair = sys::AUI_HOST_CURSOR_CROSSHAIR,
    PointingHand = sys::AUI_HOST_CURSOR_POINTING_HAND,
    OpenHand = sys::AUI_HOST_CURSOR_OPEN_HAND,
    ClosedHand = sys::AUI_HOST_CURSOR_CLOSED_HAND,
    ResizeLeftRight = sys::AUI_HOST_CURSOR_RESIZE_LEFT_RIGHT,
    ResizeUpDown = sys::AUI_HOST_CURSOR_RESIZE_UP_DOWN,
    NotAllowed = sys::AUI_HOST_CURSOR_NOT_ALLOWED,
    Hidden = sys::AUI_HOST_CURSOR_HIDDEN,
}

/// What an [`InputEvent`] is.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[non_exhaustive]
pub enum InputKind {
    PointerDown,
    PointerUp,
    /// Moved with no button down.
    PointerMove,
    /// Moved with a button or a touch down.
    PointerDrag,
    PointerEnter,
    PointerExit,
    /// The system took the pointer (a touch became a gesture).
    PointerCancel,
    Scroll,
    /// `delta_x` is added to the scale: 0.1 takes 1.0 to 1.1.
    Magnify,
    /// `delta_x` in degrees, counterclockwise positive.
    Rotate,
    KeyDown,
    KeyUp,
    FocusIn,
    FocusOut,
    /// A kind this version of the crate does not know, with its C value.
    Other(i32),
}

impl InputKind {
    fn from_c(kind: i32) -> InputKind {
        match kind {
            sys::AUI_HOST_INPUT_POINTER_DOWN => InputKind::PointerDown,
            sys::AUI_HOST_INPUT_POINTER_UP => InputKind::PointerUp,
            sys::AUI_HOST_INPUT_POINTER_MOVE => InputKind::PointerMove,
            sys::AUI_HOST_INPUT_POINTER_DRAG => InputKind::PointerDrag,
            sys::AUI_HOST_INPUT_POINTER_ENTER => InputKind::PointerEnter,
            sys::AUI_HOST_INPUT_POINTER_EXIT => InputKind::PointerExit,
            sys::AUI_HOST_INPUT_POINTER_CANCEL => InputKind::PointerCancel,
            sys::AUI_HOST_INPUT_SCROLL => InputKind::Scroll,
            sys::AUI_HOST_INPUT_MAGNIFY => InputKind::Magnify,
            sys::AUI_HOST_INPUT_ROTATE => InputKind::Rotate,
            sys::AUI_HOST_INPUT_KEY_DOWN => InputKind::KeyDown,
            sys::AUI_HOST_INPUT_KEY_UP => InputKind::KeyUp,
            sys::AUI_HOST_INPUT_FOCUS_IN => InputKind::FocusIn,
            sys::AUI_HOST_INPUT_FOCUS_OUT => InputKind::FocusOut,
            other => InputKind::Other(other),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PointerType {
    Mouse,
    Touch,
    Pen,
}

/// The unit of scroll deltas.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ScrollUnit {
    /// Precise deltas (a trackpad).
    Points,
    /// Wheel steps (a notched mouse wheel).
    Steps,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ScrollPhase {
    /// A wheel step, no gesture.
    None,
    Began,
    Changed,
    Ended,
    /// Inertia after the fingers lifted.
    Momentum,
    MomentumEnded,
}

/// The modifier keys held during an [`InputEvent`].
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Modifiers(u32);

impl Modifiers {
    pub fn bits(self) -> u32 {
        self.0
    }
    pub fn shift(self) -> bool {
        self.0 & sys::AUI_HOST_MODIFIER_SHIFT != 0
    }
    pub fn control(self) -> bool {
        self.0 & sys::AUI_HOST_MODIFIER_CONTROL != 0
    }
    /// Option on a Mac.
    pub fn alt(self) -> bool {
        self.0 & sys::AUI_HOST_MODIFIER_ALT != 0
    }
    /// Command on a Mac.
    pub fn meta(self) -> bool {
        self.0 & sys::AUI_HOST_MODIFIER_META != 0
    }
    pub fn caps_lock(self) -> bool {
        self.0 & sys::AUI_HOST_MODIFIER_CAPS_LOCK != 0
    }
}

/// One input event. Positions are in points from the top-left corner of the surface.
#[derive(Clone, Debug)]
pub struct InputEvent {
    pub kind: InputKind,
    pub pointer_type: PointerType,
    /// 0 primary, 1 secondary, 2 middle.
    pub button: i32,
    /// Stable per touch while it lasts; 0 for the mouse.
    pub pointer_id: i64,
    pub modifiers: Modifiers,
    pub click_count: i32,
    pub x: f64,
    pub y: f64,
    /// Scroll: how far the content should move, positive to the right and down, in
    /// `scroll_unit`. Magnify and rotate: `delta_x`, see [`InputKind`].
    pub delta_x: f64,
    pub delta_y: f64,
    pub scroll_unit: ScrollUnit,
    pub scroll_phase: ScrollPhase,
    /// 0...1; 1 when down and the device has no pressure.
    pub pressure: f64,
    pub tilt_x: f64,
    pub tilt_y: f64,
    /// The platform key code (a macOS virtual key code).
    pub key_code: u32,
    /// The W3C UI Events code of the key ("KeyA", "ArrowLeft"); empty when unknown.
    pub code: String,
    /// The text a key down produced; `None` for keys that produce no insertable text.
    pub text: Option<String>,
    /// The platform event time in seconds, on its monotonic clock.
    pub timestamp: f64,
}

impl InputEvent {
    /// # Safety
    /// `event` must point to a valid event whose strings are valid.
    unsafe fn from_c(event: &sys::AUIHostInputEvent) -> InputEvent {
        let string = |pointer: *const c_char| -> Option<String> {
            (!pointer.is_null()).then(|| unsafe { CStr::from_ptr(pointer) }.to_string_lossy().into_owned())
        };
        InputEvent {
            kind: InputKind::from_c(event.kind),
            pointer_type: match event.pointerType {
                sys::AUI_HOST_POINTER_TOUCH => PointerType::Touch,
                sys::AUI_HOST_POINTER_PEN => PointerType::Pen,
                _ => PointerType::Mouse,
            },
            button: event.button,
            pointer_id: event.pointerID,
            modifiers: Modifiers(event.modifiers),
            click_count: event.clickCount,
            x: event.x,
            y: event.y,
            delta_x: event.deltaX,
            delta_y: event.deltaY,
            scroll_unit: if event.scrollUnit == sys::AUI_HOST_SCROLL_STEPS { ScrollUnit::Steps } else { ScrollUnit::Points },
            scroll_phase: match event.scrollPhase {
                sys::AUI_HOST_SCROLL_PHASE_BEGAN => ScrollPhase::Began,
                sys::AUI_HOST_SCROLL_PHASE_CHANGED => ScrollPhase::Changed,
                sys::AUI_HOST_SCROLL_PHASE_ENDED => ScrollPhase::Ended,
                sys::AUI_HOST_SCROLL_PHASE_MOMENTUM => ScrollPhase::Momentum,
                sys::AUI_HOST_SCROLL_PHASE_MOMENTUM_ENDED => ScrollPhase::MomentumEnded,
                _ => ScrollPhase::None,
            },
            pressure: event.pressure,
            tilt_x: event.tiltX,
            tilt_y: event.tiltY,
            key_code: event.keyCode,
            code: string(event.code).unwrap_or_default(),
            text: string(event.text),
            timestamp: event.timestampSeconds,
        }
    }
}

// MARK: - Binding

/// One bound delegate. Its address is the C side's userData, so it stays put (boxed) and alive
/// until the C side can no longer call it.
struct Slot {
    delegate: RefCell<Box<dyn SurfaceDelegate>>,
    /// Surface events that arrived while the delegate was busy with another call (a window closed
    /// inside `created`, say), delivered when that call returns. Frames and input are dropped instead.
    deferred: RefCell<Vec<(i32, SurfaceInfo)>>,
}

// The tables are ManuallyDrop: the process exits from App::run with delegates still bound, and the main
// thread's thread-locals are destroyed then in no set order. Dropping a delegate there runs its own
// destructors, which may use thread-locals already gone (wgpu's queue does, and the process aborted);
// what is still bound at exit is left to the end of the process instead.
thread_local! {
    /// The bound delegates by surface name. Main thread only.
    static SLOTS: RefCell<ManuallyDrop<HashMap<String, Box<Slot>>>> = RefCell::new(ManuallyDrop::new(HashMap::new()));
    /// Unbound delegates the C side may still call: a change made inside a callback takes
    /// effect when the outermost callback returns, after this crate's code has run.
    static RETIRED: RefCell<ManuallyDrop<Vec<Box<Slot>>>> = const { RefCell::new(ManuallyDrop::new(Vec::new())) };
    /// How deep the main thread is in delegate callbacks.
    static DEPTH: Cell<u32> = const { Cell::new(0) };
}

/// Binds `delegate` to every HostSurface element whose `surfaceName` is `surface_name`, in every
/// window, now and later. Live surfaces are announced to it at once. A delegate it replaces gets
/// [`SurfaceDelegate::destroyed`] for its surfaces first. Called inside a delegate method, the
/// change takes effect when the outermost callback returns. Main thread only. On Android, where a
/// Rust program has no `App`, this is how it binds (from a JNI call on the main thread).
pub fn set_delegate(surface_name: &str, delegate: impl SurfaceDelegate) -> Result<()> {
    bind(surface_name, Some(Box::new(delegate)))
}

/// Unbinds the delegate of `surface_name`; it gets [`SurfaceDelegate::destroyed`] for its surfaces
/// first. Main thread only.
pub fn remove_delegate(surface_name: &str) -> Result<()> {
    bind(surface_name, None)
}

#[cfg(not(target_os = "android"))]
impl App {
    /// [`set_delegate`], for a program with an `App`.
    pub fn set_surface_delegate(&self, surface_name: &str, delegate: impl SurfaceDelegate) -> Result<()> {
        set_delegate(surface_name, delegate)
    }

    /// [`remove_delegate`], for a program with an `App`.
    pub fn remove_surface_delegate(&self, surface_name: &str) -> Result<()> {
        remove_delegate(surface_name)
    }
}

fn bind(surface_name: &str, delegate: Option<Box<dyn SurfaceDelegate>>) -> Result<()> {
    ffi::require_main_thread()?;
    // Retired delegates are freed on a later main-loop turn: on Android that needs the Looper.
    #[cfg(target_os = "android")]
    if !crate::main_thread::looper::attach() {
        return Err(crate::Error::ActionUI("could not attach to the main Looper".into()));
    }
    let name = ffi::cstring("surface name", surface_name)?;
    let slot = delegate.map(|delegate| Box::new(Slot { delegate: RefCell::new(delegate), deferred: RefCell::new(Vec::new()) }));
    let callbacks = sys::AUIHostSurfaceDelegate {
        structSize: size_of::<sys::AUIHostSurfaceDelegate>() as u32,
        surface: Some(on_surface),
        frame: Some(on_frame),
        input: Some(on_input),
        render: Some(on_render),
    };
    let user_data = slot.as_ref().map_or(std::ptr::null_mut(), |slot| (&**slot as *const Slot).cast_mut().cast::<c_void>());
    // Recorded before the C call: a callback it runs (the old delegate's "destroyed") may bind
    // the name again, and the C side applies that change after this one, so it must win here too.
    let old = replace_slot(surface_name, slot);
    let bound = if user_data.is_null() {
        unsafe { sys::actionUIHostSurfaceSetDelegate(name.as_ptr(), std::ptr::null(), std::ptr::null_mut()) }
    } else {
        unsafe { sys::actionUIHostSurfaceSetDelegate(name.as_ptr(), &callbacks, user_data) }
    };
    if !bound {
        // The C side did nothing and called nothing: put the old binding back.
        drop(replace_slot(surface_name, old));
        return Err(ffi::failure("HostSurface refused the delegate (an empty surface name?)"));
    }
    if let Some(old) = old {
        retire(old);
    }
    Ok(())
}

/// Puts `slot` in the table under `surface_name` (or removes it) and returns the one it replaced,
/// to be dropped after the table is released: its delegate's Drop may bind again.
fn replace_slot(surface_name: &str, slot: Option<Box<Slot>>) -> Option<Box<Slot>> {
    SLOTS.with(|slots| {
        let mut slots = slots.borrow_mut();
        match slot {
            Some(slot) => slots.insert(surface_name.to_string(), slot),
            None => slots.remove(surface_name),
        }
    })
}

/// Frees an unbound delegate once the C side cannot call it any more: at once outside a
/// callback (the C side has sent it "destroyed" already), else after the outermost callback
/// returns (see [`with_delegate`]).
fn retire(slot: Box<Slot>) {
    if DEPTH.with(Cell::get) == 0 {
        drop(slot);
        return;
    }
    RETIRED.with(|retired| retired.borrow_mut().push(slot));
}

/// Frees the retired delegates on a main-loop turn after the outermost callback returned, when
/// the C side has applied the changes it deferred. A turn inside a callback (a modal panel run
/// from a delegate method) frees nothing: that callback schedules another when it returns.
fn free_retired() {
    if DEPTH.with(Cell::get) > 0 {
        return;
    }
    let retired: Vec<Box<Slot>> = RETIRED.with(|retired| std::mem::take(&mut **retired.borrow_mut()));
    drop(retired);
}

// MARK: - Callbacks

/// Runs `body` with the delegate of `user_data`, counting the depth, catching panics.
///
/// # Safety
/// `user_data` must be the address of a live [`Slot`], as the C side passes it back.
unsafe fn with_delegate(what: &str, user_data: *mut c_void, body: impl FnOnce(&mut dyn SurfaceDelegate)) {
    let slot = unsafe { &*user_data.cast::<Slot>() };
    DEPTH.with(|depth| depth.set(depth.get() + 1));
    ffi::guard(what, (), || match slot.delegate.try_borrow_mut() {
        Ok(mut delegate) => {
            body(&mut **delegate);
            // Surface events that arrived during the call, in order (one may bring more).
            loop {
                let next = {
                    let mut deferred = slot.deferred.borrow_mut();
                    if deferred.is_empty() { None } else { Some(deferred.remove(0)) }
                };
                let Some((event, surface)) = next else {
                    break;
                };
                surface_event(&mut **delegate, event, &surface);
            }
        }
        Err(_) => {
            ffi::log_warning(&format!("A {what} call arrived while the delegate was still busy with another; skipped"));
        }
    });
    let depth = DEPTH.with(|depth| {
        depth.set(depth.get() - 1);
        depth.get()
    });
    if depth == 0 && RETIRED.with(|retired| !retired.borrow().is_empty()) {
        crate::main_thread::dispatch(free_retired);
    }
}

unsafe extern "C" fn on_surface(
    surface_id: u64,
    window_uuid: *const c_char,
    view_id: i64,
    event: i32,
    info: *const sys::AUIHostSurfaceInfo,
    user_data: *mut c_void,
) {
    if info.is_null() || user_data.is_null() {
        return;
    }
    let info = unsafe { &*info };
    let handle = match (info.kind, NonNull::new(info.handle)) {
        (sys::AUI_HOST_SURFACE_METAL_LAYER, Some(layer)) => SurfaceHandle::MetalLayer(layer),
        (sys::AUI_HOST_SURFACE_FRAME_SINK, _) => SurfaceHandle::FrameSink,
        (sys::AUI_HOST_SURFACE_GL_AREA, _) => SurfaceHandle::GlArea,
        (sys::AUI_HOST_SURFACE_A_NATIVE_WINDOW, Some(window)) => SurfaceHandle::NativeWindow(window),
        (kind, _) => SurfaceHandle::Other(kind),
    };
    let surface = SurfaceInfo {
        id: SurfaceId(surface_id),
        window_uuid: unsafe { ffi::copy_string(window_uuid) }.unwrap_or_default(),
        view_id,
        handle,
        width_points: info.widthPoints,
        height_points: info.heightPoints,
        scale: info.scale,
        width_pixels: info.widthPixels,
        height_pixels: info.heightPixels,
    };
    let slot = unsafe { &*user_data.cast::<Slot>() };
    if slot.delegate.try_borrow_mut().is_err() {
        // The delegate is inside another of its methods, which caused this event: deliver it when that
        // method returns, so a "destroyed" is never lost.
        slot.deferred.borrow_mut().push((event, surface));
        return;
    }
    unsafe {
        with_delegate("HostSurface delegate", user_data, |delegate| surface_event(delegate, event, &surface));
    }
}

fn surface_event(delegate: &mut dyn SurfaceDelegate, event: i32, surface: &SurfaceInfo) {
    match event {
        sys::AUI_HOST_SURFACE_CREATED => delegate.created(surface),
        sys::AUI_HOST_SURFACE_CHANGED => delegate.changed(surface),
        sys::AUI_HOST_SURFACE_SUSPENDED => delegate.suspended(surface),
        sys::AUI_HOST_SURFACE_RESUMED => delegate.resumed(surface),
        sys::AUI_HOST_SURFACE_DESTROYED => delegate.destroyed(surface),
        _ => {}
    }
}

unsafe extern "C" fn on_frame(surface_id: u64, _window_uuid: *const c_char, _view_id: i64, timestamp: f64, user_data: *mut c_void) {
    if user_data.is_null() {
        return;
    }
    unsafe { with_delegate("HostSurface frame", user_data, |delegate| delegate.frame(SurfaceId(surface_id), timestamp)) };
}

unsafe extern "C" fn on_render(surface_id: u64, _window_uuid: *const c_char, _view_id: i64, user_data: *mut c_void) {
    if user_data.is_null() {
        return;
    }
    unsafe { with_delegate("HostSurface render", user_data, |delegate| delegate.render(SurfaceId(surface_id))) };
}

unsafe extern "C" fn on_input(
    surface_id: u64,
    _window_uuid: *const c_char,
    _view_id: i64,
    event: *const sys::AUIHostInputEvent,
    user_data: *mut c_void,
) {
    if event.is_null() || user_data.is_null() {
        return;
    }
    let event = unsafe { InputEvent::from_c(&*event) };
    unsafe { with_delegate("HostSurface input", user_data, |delegate| delegate.input(SurfaceId(surface_id), &event)) };
}

/// Registers the element; called by [`App::new`]. On Linux libActionUI.so registers it itself, on Windows
/// ActionUI.dll.
#[cfg(any(target_os = "macos", target_os = "ios"))]
pub(crate) fn register_element() {
    unsafe { sys::ActionUIHostSurface_register() };
}

// MARK: - wgpu

/// wgpu on a HostSurface: the surface on its native handle, a device that works everywhere the
/// element does, and what to do with each `get_current_texture` result. Needs the `wgpu` feature.
#[cfg(feature = "wgpu")]
pub mod wgpu_surface {
    use super::{PixelFormat, SurfaceHandle, SurfaceId, SurfaceInfo};
    use crate::{Error, Result};

    /// Creates a wgpu surface on the element's native surface.
    ///
    /// # Safety
    /// `info` must be one a delegate method received (its fields are public, so any handle can be
    /// put in one), for a surface whose [`super::SurfaceDelegate::destroyed`] has not returned. The
    /// returned surface must be dropped before that `destroyed` returns.
    pub unsafe fn create(instance: &wgpu::Instance, info: &SurfaceInfo) -> Result<wgpu::Surface<'static>> {
        #[cfg(target_os = "android")]
        if let SurfaceHandle::NativeWindow(window) = info.handle {
            let target = wgpu::SurfaceTargetUnsafe::RawHandle {
                raw_display_handle: Some(wgpu::rwh::RawDisplayHandle::Android(wgpu::rwh::AndroidDisplayHandle::new())),
                raw_window_handle: wgpu::rwh::RawWindowHandle::AndroidNdk(wgpu::rwh::AndroidNdkWindowHandle::new(window)),
            };
            return unsafe { instance.create_surface_unsafe(target) }
                .map_err(|error| Error::ActionUI(format!("wgpu could not create a surface: {error}")));
        }
        let SurfaceHandle::MetalLayer(layer) = info.handle else {
            return Err(Error::ActionUI(format!("no wgpu surface for the handle {:?}", info.handle)));
        };
        #[cfg(target_vendor = "apple")]
        return unsafe { instance.create_surface_unsafe(wgpu::SurfaceTargetUnsafe::CoreAnimationLayer(layer.as_ptr())) }
            .map_err(|error| Error::ActionUI(format!("wgpu could not create a surface: {error}")));
        #[cfg(not(target_vendor = "apple"))]
        {
            let _ = (instance, layer);
            Err(Error::ActionUI("a Metal layer outside Apple platforms".into()))
        }
    }

    /// A device descriptor with the adapter's own limits. wgpu's defaults ask for more than some
    /// devices have (the iOS simulator's Metal device among them).
    pub fn device_descriptor(adapter: &wgpu::Adapter) -> wgpu::DeviceDescriptor<'static> {
        wgpu::DeviceDescriptor { required_limits: adapter.limits(), ..Default::default() }
    }

    /// What to do with the result of `Surface::get_current_texture`.
    pub enum NextFrame {
        /// Draw into it and present it.
        Draw(wgpu::SurfaceTexture),
        /// Skip this frame (an occluded window, a timeout, a validation error).
        Skip,
        /// Configure the surface again at the current pixel size, then try again.
        Reconfigure,
        /// The surface was lost: create it again with [`create`], configure it, then try again.
        Recreate,
    }

    /// wgpu on a frame-sink surface ([`SurfaceHandle::FrameSink`]): an offscreen texture at
    /// the surface's pixel size to draw into, and [`FrameSink::present`] to copy it back and show it.
    /// A program that supports both kinds checks `info.handle` in `created`: [`create`] for a native
    /// surface, [`FrameSink::new`] for a sink.
    ///
    /// The copy back is pipelined: `present` submits the frame and its copy into one of
    /// [`FrameSink::READBACK_BUFFERS`] buffers and returns, and a worker thread waits for that frame's
    /// GPU work, reads the pixels and presents them. The render thread goes on with the next frame
    /// meanwhile, so CPU and GPU work overlap; it waits only when every buffer is still on its way
    /// (the GPU that many frames behind). On wgpu's OpenGL ES backend the worker's wait holds the GL
    /// context, so submits wait for it and there is no overlap (Vulkan and Metal overlap). Dropping
    /// the sink waits for the frames on their way.
    pub struct FrameSink {
        id: SurfaceId,
        target: Option<SinkTarget>,
        readback: Option<Readback>,
        /// Counts configurations, so buffers of an earlier size coming back are not reused.
        generation: u64,
    }

    struct SinkTarget {
        texture: wgpu::Texture,
        buffers: Vec<wgpu::Buffer>,
        /// Indexes of the buffers no frame is using.
        free: Vec<usize>,
        width: u32,
        height: u32,
        /// Bytes per row in the buffers: the row padded to wgpu's copy alignment.
        padded_row: u32,
    }

    /// The worker thread and its two channels: frames to read back, and buffers it is done with.
    struct Readback {
        jobs: Option<std::sync::mpsc::Sender<ReadbackJob>>,
        done: std::sync::mpsc::Receiver<(u64, usize)>,
        thread: Option<std::thread::JoinHandle<()>>,
    }

    struct ReadbackJob {
        id: SurfaceId,
        generation: u64,
        index: usize,
        buffer: wgpu::Buffer,
        submission: wgpu::SubmissionIndex,
        width: u32,
        height: u32,
        padded_row: u32,
    }

    impl Readback {
        fn start(device: &wgpu::Device) -> Option<Readback> {
            let (jobs, job_queue) = std::sync::mpsc::channel::<ReadbackJob>();
            let (finished, done) = std::sync::mpsc::channel();
            let device = device.clone();
            let thread = std::thread::Builder::new()
                .name("HostSurface frame sink readback".into())
                .spawn(move || {
                    for job in job_queue {
                        let slice = job.buffer.slice(..);
                        let (mapped, mapping) = std::sync::mpsc::channel();
                        slice.map_async(wgpu::MapMode::Read, move |result| {
                            let _ = mapped.send(result.is_ok());
                        });
                        // This frame's work only: the render thread may have submitted more since.
                        let waited = device.poll(wgpu::PollType::Wait { submission_index: Some(job.submission), timeout: None });
                        let mut ready = mapping.try_recv();
                        if waited.is_ok() && ready.is_err() {
                            // The map is handed out on a later poll on some backends.
                            let _ = device.poll(wgpu::PollType::wait_indefinitely());
                            ready = mapping.try_recv();
                        }
                        if ready == Ok(true) {
                            #[cfg(test)]
                            READ_BACK.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
                            if let Ok(pixels) = slice.get_mapped_range() {
                                job.id.present_pixels(job.width, job.height, job.padded_row, PixelFormat::Rgba8Premultiplied, &pixels);
                            }
                            job.buffer.unmap();
                        } else if ready.is_err() {
                            // The map is still pending (the wait failed, for example after a submission
                            // that failed validation): cancel it, or it completes later and the buffer
                            // comes back mapped, failing every frame copied into it from then on.
                            job.buffer.unmap();
                        }
                        if finished.send((job.generation, job.index)).is_err() {
                            break;
                        }
                    }
                })
                .ok()?;
            Some(Readback { jobs: Some(jobs), done, thread: Some(thread) })
        }
    }

    /// Frames the worker read back (tests only).
    #[cfg(test)]
    pub(super) static READ_BACK: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);

    impl Drop for FrameSink {
        /// Waits for the frames on their way, so none is presented after the sink is gone.
        fn drop(&mut self) {
            if let Some(readback) = &mut self.readback {
                readback.jobs.take();
                if let Some(thread) = readback.thread.take() {
                    let _ = thread.join();
                }
            }
        }
    }

    impl FrameSink {
        /// The texture format to render in. Its values are shown as written (no sRGB conversion), and
        /// presented as premultiplied RGBA.
        pub const FORMAT: wgpu::TextureFormat = wgpu::TextureFormat::Rgba8Unorm;

        /// How many frames can be on their way back from the GPU at once.
        pub const READBACK_BUFFERS: usize = 3;

        /// A sink for the surface; an error when it is not a frame sink.
        pub fn new(info: &SurfaceInfo) -> Result<Self> {
            if info.handle != SurfaceHandle::FrameSink {
                return Err(Error::ActionUI(format!("not a frame sink: {:?}", info.handle)));
            }
            Ok(FrameSink { id: info.id, target: None, readback: None, generation: 0 })
        }

        /// Makes the texture and the readback buffers for a pixel size (from `created` or `changed`).
        pub fn configure(&mut self, device: &wgpu::Device, width: u32, height: u32) {
            let width = width.max(1);
            let height = height.max(1);
            if let Some(target) = &self.target {
                if target.width == width && target.height == height {
                    return;
                }
            }
            if self.readback.is_none() {
                self.readback = Readback::start(device);
            }
            let size = wgpu::Extent3d { width, height, depth_or_array_layers: 1 };
            let texture = device.create_texture(&wgpu::TextureDescriptor {
                label: Some("HostSurface frame sink"),
                size,
                mip_level_count: 1,
                sample_count: 1,
                dimension: wgpu::TextureDimension::D2,
                format: Self::FORMAT,
                usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::COPY_SRC,
                view_formats: &[],
            });
            let alignment = wgpu::COPY_BYTES_PER_ROW_ALIGNMENT;
            let padded_row = (width * 4).div_ceil(alignment) * alignment;
            let buffers: Vec<wgpu::Buffer> = (0..Self::READBACK_BUFFERS)
                .map(|_| {
                    device.create_buffer(&wgpu::BufferDescriptor {
                        label: Some("HostSurface frame sink readback"),
                        size: padded_row as u64 * height as u64,
                        usage: wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::MAP_READ,
                        mapped_at_creation: false,
                    })
                })
                .collect();
            self.generation += 1;
            let free = (0..buffers.len()).collect();
            self.target = Some(SinkTarget { texture, buffers, free, width, height, padded_row });
        }

        /// A view of the texture to draw into; None before [`FrameSink::configure`].
        pub fn view(&self) -> Option<wgpu::TextureView> {
            self.target.as_ref().map(|target| target.texture.create_view(&Default::default()))
        }

        /// Submits `encoder` (whose passes drew into [`FrameSink::view`]) with a copy of the texture
        /// into a free readback buffer, and hands the frame to the worker, which presents it once the
        /// GPU is done. Returns without waiting for the GPU unless every readback buffer is still on its
        /// way. False when nothing was submitted: not configured, or the worker is gone. A frame
        /// submitted after the surface's `destroyed` is not shown.
        pub fn present(&mut self, _device: &wgpu::Device, queue: &wgpu::Queue, mut encoder: wgpu::CommandEncoder) -> bool {
            let (Some(target), Some(readback)) = (&mut self.target, &mut self.readback) else {
                return false;
            };
            // The buffers the worker is done with; those of an earlier size are dropped with their target.
            while let Ok((generation, index)) = readback.done.try_recv() {
                if generation == self.generation {
                    target.free.push(index);
                }
            }
            let index = match target.free.pop() {
                Some(index) => index,
                None => loop {
                    // Every buffer is on its way: wait for the oldest.
                    match readback.done.recv() {
                        Ok((generation, index)) if generation == self.generation => break index,
                        Ok(_) => continue,
                        Err(_) => return false,
                    }
                },
            };
            let buffer = target.buffers[index].clone();
            encoder.copy_texture_to_buffer(
                wgpu::TexelCopyTextureInfo {
                    texture: &target.texture,
                    mip_level: 0,
                    origin: wgpu::Origin3d::ZERO,
                    aspect: wgpu::TextureAspect::All,
                },
                wgpu::TexelCopyBufferInfo {
                    buffer: &buffer,
                    layout: wgpu::TexelCopyBufferLayout {
                        offset: 0,
                        bytes_per_row: Some(target.padded_row),
                        rows_per_image: Some(target.height),
                    },
                },
                wgpu::Extent3d { width: target.width, height: target.height, depth_or_array_layers: 1 },
            );
            let submission = queue.submit([encoder.finish()]);
            let job = ReadbackJob {
                id: self.id,
                generation: self.generation,
                index,
                buffer,
                submission,
                width: target.width,
                height: target.height,
                padded_row: target.padded_row,
            };
            let sent = readback.jobs.as_ref().is_some_and(|jobs| jobs.send(job).is_ok());
            if !sent {
                target.free.push(index);
            }
            sent
        }
    }

    /// Gets the next texture and says what to do with it.
    pub fn next_frame(surface: &wgpu::Surface<'static>) -> NextFrame {
        match surface.get_current_texture() {
            wgpu::CurrentSurfaceTexture::Success(texture) => NextFrame::Draw(texture),
            wgpu::CurrentSurfaceTexture::Suboptimal(texture) => NextFrame::Draw(texture),
            wgpu::CurrentSurfaceTexture::Outdated => NextFrame::Reconfigure,
            wgpu::CurrentSurfaceTexture::Lost => NextFrame::Recreate,
            wgpu::CurrentSurfaceTexture::Timeout
            | wgpu::CurrentSurfaceTexture::Occluded
            | wgpu::CurrentSurfaceTexture::Validation => NextFrame::Skip,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn input_kinds_map_from_c() {
        assert_eq!(InputKind::from_c(sys::AUI_HOST_INPUT_POINTER_DOWN), InputKind::PointerDown);
        assert_eq!(InputKind::from_c(sys::AUI_HOST_INPUT_FOCUS_OUT), InputKind::FocusOut);
        assert_eq!(InputKind::from_c(99), InputKind::Other(99));
    }

    #[test]
    fn modifiers_read_their_bits() {
        let modifiers = Modifiers(sys::AUI_HOST_MODIFIER_SHIFT | sys::AUI_HOST_MODIFIER_META);
        assert!(modifiers.shift() && modifiers.meta());
        assert!(!modifiers.alt() && !modifiers.control() && !modifiers.caps_lock());
    }

    #[test]
    fn binding_needs_the_main_thread() {
        struct Nothing;
        impl SurfaceDelegate for Nothing {
            fn created(&mut self, _surface: &SurfaceInfo) {}
            fn destroyed(&mut self, _surface: &SurfaceInfo) {}
        }
        assert!(matches!(bind("canvas", Some(Box::new(Nothing))), Err(crate::Error::NotMainThread)));
    }

    /// The pipelined readback with a real GPU device (skipped without one): every frame of a burst
    /// longer than the buffer count is submitted and read back, and dropping the sink waits for them.
    /// The surface ID is no live surface, so present_pixels is refused; the readback still runs.
    /// The frame-sink GPU tests run one at a time: READ_BACK counts every sink's frames.
    #[cfg(feature = "wgpu")]
    static FRAME_SINK_TESTS: std::sync::Mutex<()> = std::sync::Mutex::new(());

    #[cfg(feature = "wgpu")]
    #[test]
    fn the_frame_sink_reads_back_every_frame_of_a_burst() {
        use wgpu_surface::FrameSink;
        let _serial = FRAME_SINK_TESTS.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        let instance = wgpu::Instance::default();
        let Ok(adapter) = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions::default())) else {
            eprintln!("no GPU adapter; skipped");
            return;
        };
        let (device, queue) = pollster::block_on(adapter.request_device(&wgpu_surface::device_descriptor(&adapter)))
            .expect("a device");
        let info = SurfaceInfo {
            id: SurfaceId(u64::MAX),
            window_uuid: String::new(),
            view_id: 1,
            handle: SurfaceHandle::FrameSink,
            width_points: 64.0,
            height_points: 32.0,
            scale: 1.0,
            width_pixels: 64,
            height_pixels: 32,
        };
        let before = wgpu_surface::READ_BACK.load(std::sync::atomic::Ordering::SeqCst);
        let mut sink = FrameSink::new(&info).expect("a frame sink");
        let mut encoder = device.create_command_encoder(&Default::default());
        assert!(!sink.present(&device, &queue, encoder), "nothing before configure");
        sink.configure(&device, 64, 32);
        let frames = FrameSink::READBACK_BUFFERS * 3 + 1;
        for frame in 0..frames {
            if frame == frames / 2 {
                // A new size halfway: buffers of the old one coming back are not reused.
                sink.configure(&device, 48, 24);
            }
            let view = sink.view().expect("a view");
            encoder = device.create_command_encoder(&Default::default());
            {
                let _pass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
                    label: None,
                    color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                        view: &view,
                        depth_slice: None,
                        resolve_target: None,
                        ops: wgpu::Operations { load: wgpu::LoadOp::Clear(wgpu::Color::BLUE), store: wgpu::StoreOp::Store },
                    })],
                    depth_stencil_attachment: None,
                    timestamp_writes: None,
                    occlusion_query_set: None,
                    multiview_mask: None,
                });
            }
            assert!(sink.present(&device, &queue, encoder), "frame {frame} submitted");
        }
        drop(sink);
        let read = wgpu_surface::READ_BACK.load(std::sync::atomic::Ordering::SeqCst) - before;
        assert_eq!(read, frames, "every frame read back before the drop returned");
    }

    /// A frame whose submission fails validation (a program with its own error handler goes on)
    /// spoils only that frame: its readback buffer comes back unmapped, so the frames copied into it
    /// later raise no errors. The worker waits for the bad frame before the next is submitted.
    #[cfg(feature = "wgpu")]
    #[test]
    fn a_failed_submission_spoils_only_its_own_frame() {
        use std::sync::atomic::{AtomicUsize, Ordering};
        use wgpu_surface::FrameSink;
        let _serial = FRAME_SINK_TESTS.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        let instance = wgpu::Instance::default();
        let Ok(adapter) = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions::default())) else {
            eprintln!("no GPU adapter; skipped");
            return;
        };
        let (device, queue) = pollster::block_on(adapter.request_device(&wgpu_surface::device_descriptor(&adapter)))
            .expect("a device");
        let errors = std::sync::Arc::new(AtomicUsize::new(0));
        let counter = errors.clone();
        device.on_uncaptured_error(std::sync::Arc::new(move |_: wgpu::Error| {
            counter.fetch_add(1, Ordering::SeqCst);
        }));
        let info = SurfaceInfo {
            id: SurfaceId(u64::MAX - 1),
            window_uuid: String::new(),
            view_id: 1,
            handle: SurfaceHandle::FrameSink,
            width_points: 64.0,
            height_points: 32.0,
            scale: 1.0,
            width_pixels: 64,
            height_pixels: 32,
        };
        // Not a render attachment: a pass drawing into it fails validation.
        let not_attachment = device.create_texture(&wgpu::TextureDescriptor {
            label: None,
            size: wgpu::Extent3d { width: 4, height: 4, depth_or_array_layers: 1 },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: wgpu::TextureFormat::Rgba8Unorm,
            usage: wgpu::TextureUsages::COPY_SRC,
            view_formats: &[],
        });
        let mut sink = FrameSink::new(&info).expect("a frame sink");
        sink.configure(&device, 64, 32);
        let mut after_bad_frame = 0;
        for frame in 0..FrameSink::READBACK_BUFFERS * 4 {
            let view = if frame == 1 { not_attachment.create_view(&Default::default()) } else { sink.view().expect("a view") };
            let mut encoder = device.create_command_encoder(&Default::default());
            {
                let _pass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
                    label: None,
                    color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                        view: &view,
                        depth_slice: None,
                        resolve_target: None,
                        ops: wgpu::Operations { load: wgpu::LoadOp::Clear(wgpu::Color::BLUE), store: wgpu::StoreOp::Store },
                    })],
                    depth_stencil_attachment: None,
                    timestamp_writes: None,
                    occlusion_query_set: None,
                    multiview_mask: None,
                });
            }
            sink.present(&device, &queue, encoder);
            if frame == 1 {
                std::thread::sleep(std::time::Duration::from_millis(200));
                after_bad_frame = errors.load(Ordering::SeqCst);
            }
        }
        drop(sink);
        assert!(after_bad_frame > 0, "the bad frame raised an error");
        assert_eq!(errors.load(Ordering::SeqCst), after_bad_frame, "no errors after the bad frame");
    }

    #[cfg(target_os = "linux")]
    #[test]
    fn a_refused_dmabuf_drops_its_release_uncalled() {
        use std::sync::Arc;
        use std::sync::atomic::{AtomicBool, Ordering};
        struct Dropped(Arc<AtomicBool>);
        impl Drop for Dropped {
            fn drop(&mut self) {
                self.0.store(true, Ordering::SeqCst);
            }
        }
        let called = Arc::new(AtomicBool::new(false));
        let dropped = Arc::new(AtomicBool::new(false));
        let guard = Dropped(dropped.clone());
        let called_in_release = called.clone();
        let buffer = Dmabuf { width: 4, height: 4, fourcc: 0x3432_5241, modifier: 0, premultiplied: true,
                              planes: vec![DmabufPlane { fd: 0, offset: 0, stride: 16 }] };
        // No live surface has this ID.
        let shown = unsafe {
            SurfaceId(u64::MAX).present_dmabuf(&buffer, move || {
                let _keep = &guard;
                called_in_release.store(true, Ordering::SeqCst);
            })
        };
        assert!(!shown);
        assert!(dropped.load(Ordering::SeqCst), "the release closure is dropped");
        assert!(!called.load(Ordering::SeqCst), "and never called");
        assert!(SurfaceId(u64::MAX).dmabuf_formats().is_empty());
        let no_planes = Dmabuf { planes: Vec::new(), ..buffer };
        assert!(!unsafe { SurfaceId(u64::MAX).present_dmabuf(&no_planes, || {}) });
    }
}
