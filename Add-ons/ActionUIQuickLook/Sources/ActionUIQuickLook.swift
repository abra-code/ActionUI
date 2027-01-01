// Add-ons/ActionUIQuickLook/Sources/ActionUIQuickLook.swift
//
// Public entry point for the ActionUIQuickLook add-on.
//
// This library is a separately-linkable ActionUI add-on. It compiles against ActionUI's
// public API but does not link the ActionUI static library; the host app links ActionUI
// (and this add-on) and calls ActionUIQuickLook.register() once at launch, before any
// window that references the "QuickLook" element is built.
//
// Apple has no guaranteed pre-main hook for a statically linked Swift type (unlike the
// ActionUIAndroid map providers, which self-register via a manifest ContentProvider), so
// registration is this one explicit call.

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import ActionUI

public enum ActionUIQuickLook {

    /// Registers the `QuickLook` element type with the shared ActionUI registry.
    /// Call once at app launch, before building any window that uses "QuickLook".
    /// Idempotent: a second call simply re-binds the same token.
    @MainActor
    public static func register() {
        ActionUIRegistry.shared.register(QuickLook.self)   // JSON token: "QuickLook"
    }

    /// Whether the element offers to open its file in the user's app for it: its "Open" button, on macOS, Linux and Windows.
    /// A host that shows files which others name (an agent, a server) can turn it off, before its first window: opening a
    /// file can do more than showing it. The previews stay, in the system's previewer too.
    /// Whatever this says, on macOS and Linux content that may not open the file's address as a link (the trust policy's openLink, which by
    /// default refuses a local file to less-trusted content) gets no "Open" button.
    @MainActor
    public static var offersOpen = true

    /// Whether "showsChrome" in the JSON shows the header (the navigation bar on iOS), on every platform but Windows for
    /// now. A host that wants a bare preview whatever the JSON says turns it off, before its first window: the header's
    /// controls (share, open) hand the file to other apps.
    @MainActor
    public static var offersHeader = true
}

/// Plain C entry point so any host adapter - C, C++, Objective-C, or Objective-C++ (e.g. OMC's
/// Abracode.framework) - can register the element without the Swift or Objective-C runtime. This is
/// more universal than an `@objc` class method: a free C symbol is callable from every adapter.
///
/// `@_cdecl` symbols are not emitted into the generated `-Swift.h`, so the caller forward-declares it:
///
///     extern void ActionUIQuickLook_register(void);   // C / Objective-C
///     extern "C" void ActionUIQuickLook_register(void); // C++ / Objective-C++
///
/// Must be called on the main thread, at launch, before any window that uses the `QuickLook` element
/// is built. `MainActor.assumeIsolated` enforces the main-thread contract (it traps otherwise) and
/// lets this nonisolated C function reach the main-actor-isolated registry.
@_cdecl("ActionUIQuickLook_register")
public func ActionUIQuickLook_register() {
    MainActor.assumeIsolated {
        ActionUIQuickLook.register()
    }
}
