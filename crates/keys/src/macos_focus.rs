//! Capture focus on the recorder thread. Never issue AX queries from the tap:
//! a stalled editor must not delay other applications' keyboard input.

use super::{CFRelease, CFRunLoopAddSource, Ref};
use std::{ffi::CStr, ptr};

#[link(name = "ApplicationServices", kind = "framework")]
extern "C" {
    fn AXUIElementCreateSystemWide() -> Ref;
    fn AXUIElementGetTypeID() -> usize;
    fn AXUIElementGetPid(element: Ref, pid: *mut i32) -> i32;
    fn AXUIElementSetMessagingTimeout(element: Ref, timeout: f32) -> i32;
    fn AXUIElementCopyAttributeValue(element: Ref, name: Ref, value: *mut Ref) -> i32;
    fn AXObserverCreate(
        pid: i32,
        callback: unsafe extern "C" fn(Ref, Ref, Ref, Ref),
        observer: *mut Ref,
    ) -> i32;
    fn AXObserverAddNotification(observer: Ref, element: Ref, name: Ref, context: Ref) -> i32;
    fn AXObserverGetRunLoopSource(observer: Ref) -> Ref;
}

#[link(name = "CoreFoundation", kind = "framework")]
extern "C" {
    static kCFRunLoopCommonModes: Ref;
    fn CFRunLoopGetMain() -> Ref;
    fn CFRunLoopSourceInvalidate(source: Ref);
    fn CFRunLoopSourceIsValid(source: Ref) -> u8;
    fn CFRetain(value: Ref) -> Ref;
    fn CFGetTypeID(value: Ref) -> usize;
    fn CFEqual(a: Ref, b: Ref) -> u8;
    fn CFStringCreateWithCString(allocator: Ref, text: *const i8, encoding: u32) -> Ref;
}

struct Owned(Ref);

impl Drop for Owned {
    fn drop(&mut self) {
        unsafe { CFRelease(self.0) }
    }
}

impl Owned {
    unsafe fn name(text: &CStr) -> Option<Self> {
        let name = CFStringCreateWithCString(ptr::null_mut(), text.as_ptr(), 0x0800_0100);
        (!name.is_null()).then(|| Self(name))
    }

    unsafe fn element(&self, attribute: &CStr) -> Option<Self> {
        let mut value = ptr::null_mut();
        let name = Self::name(attribute)?;
        if AXUIElementCopyAttributeValue(self.0, name.0, &mut value) != 0 || value.is_null() {
            return None;
        }
        let value = Self(value);
        (CFGetTypeID(value.0) == AXUIElementGetTypeID()).then_some(value)
    }
}

pub(crate) struct CopyTarget {
    pub(crate) pid: usize,
    _observer: Owned,
    source: Owned,
}

// The listener mutex transfers ownership. The main-loop callback borrows no
// Rust state, and only the thread-safe CF source's validity is read by the tap.
unsafe impl Send for CopyTarget {}

impl CopyTarget {
    pub(super) fn valid(&self) -> bool {
        unsafe { CFRunLoopSourceIsValid(self.source.0) != 0 }
    }
}

unsafe extern "C" fn window_changed(observer: Ref, _: Ref, _: Ref, _: Ref) {
    // Even if the app reuses the window later, require a fresh card to arm it.
    CFRunLoopSourceInvalidate(AXObserverGetRunLoopSource(observer));
}

pub(crate) fn copy_target() -> Option<CopyTarget> {
    unsafe {
        let system = AXUIElementCreateSystemWide();
        if system.is_null() {
            return None;
        }
        let system = Owned(system);
        let app = system.element(c"AXFocusedApplication")?;
        let mut pid = 0;
        if AXUIElementGetPid(app.0, &mut pid) != 0
            || pid <= 0
            || AXUIElementSetMessagingTimeout(app.0, 0.1) != 0
        {
            return None;
        }
        let window = app.element(c"AXFocusedWindow")?;
        let mut observer = ptr::null_mut();
        if AXObserverCreate(pid, window_changed, &mut observer) != 0 || observer.is_null() {
            return None;
        }
        let observer = Owned(observer);
        for (element, event) in [
            (&app, c"AXFocusedWindowChanged"),
            (&window, c"AXUIElementDestroyed"),
        ] {
            let name = Owned::name(event)?;
            if AXObserverAddNotification(observer.0, element.0, name.0, ptr::null_mut()) != 0 {
                return None;
            }
        }
        let source = AXObserverGetRunLoopSource(observer.0);
        if source.is_null() {
            return None;
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, kCFRunLoopCommonModes);
        // Close the gap between the initial snapshot and observer registration.
        if CFEqual(window.0, app.element(c"AXFocusedWindow")?.0) == 0
            || CFEqual(app.0, system.element(c"AXFocusedApplication")?.0) == 0
        {
            return None;
        }
        Some(CopyTarget {
            pid: pid as usize,
            source: Owned(CFRetain(source)),
            _observer: observer,
        })
    }
}
