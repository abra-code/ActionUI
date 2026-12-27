// ActionUIWinUI/WinUISupport/WinUISupport.swift
/*
 What a view written over the shim's C functions (CWinUI) needs in Swift: an object it owns, the shim's last error, and
 a panel with a layout of its own. It knows nothing of ActionUI, so that a view can be written without it and used by
 another package, as the add-ons' DiffViewWinUI and RichTextWinUI are.
*/

import CWinUI

/// One reference to a WinUI object of the shim's, given back when this goes.
public final class ShimObject {
    public let pointer: OpaquePointer

    public init?(adopting pointer: OpaquePointer?) {
        guard let pointer else { return nil }
        self.pointer = pointer
    }

    deinit {
        actionUIWinUIRelease(pointer)
    }
}

/// The shim's last error on this thread, for the log.
public func lastShimError() -> String {
    var buffer = [CChar](repeating: 0, count: 1024)
    let copied = buffer.withUnsafeMutableBufferPointer { actionUIWinUICopyLastError($0.baseAddress, $0.count) }
    let message = copied ? String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self) : ""
    return message.isEmpty ? "(no message)" : message
}

/// How bad a view's problem is.
public enum WinUIProblemLevel: Sendable {
    /// The view works, without a part of what it does.
    case warning
    /// The view, or a part of what it shows, could not be made.
    case error
}

/// Where a view tells its problems. The program that uses the view says where they go.
public typealias WinUIProblemLog = @MainActor (String, WinUIProblemLevel) -> Void

/// How a panel made by makePanel lays out its children.
@MainActor
public protocol WinUIPanelLayout: AnyObject {
    /// The size the panel wants for `available` (a dimension may be infinite); measures every child.
    func measure(_ available: ActionUIWinUISize) -> ActionUIWinUISize
    /// Places every child in `size`.
    func arrange(_ size: ActionUIWinUISize)
}

/// The callbacks' context: the layout, kept by the panel until the panel is gone. Main-actor isolated, so it may
/// cross into the main actor; the raw pointer may not.
@MainActor
private final class LayoutBox {
    let layout: any WinUIPanelLayout

    init(_ layout: any WinUIPanelLayout) {
        self.layout = layout
    }
}

private func layoutBox(_ context: UnsafeMutableRawPointer?) -> LayoutBox? {
    context.map { Unmanaged<LayoutBox>.fromOpaque($0).takeUnretainedValue() }
}

private let measureLayout: ActionUIWinUIMeasureCallback = { context, _, available in
    let box = layoutBox(context)
    return MainActor.assumeIsolated {
        guard let size = box?.layout.measure(available) else { return ActionUIWinUISize(width: 0, height: 0) }
        // WinUI gets no more than it offered.
        return ActionUIWinUISize(width: min(size.width, available.width), height: min(size.height, available.height))
    }
}

private let arrangeLayout: ActionUIWinUIArrangeCallback = { context, _, finalSize in
    let box = layoutBox(context)
    MainActor.assumeIsolated {
        box?.layout.arrange(finalSize)
    }
}

private let releaseLayout: ActionUIWinUICallback = { context in
    guard let context else { return }
    Unmanaged<LayoutBox>.fromOpaque(context).release()
}

/// A new panel laid out by `layout`, which the panel keeps until it is gone. Nil when WinUI makes none (lastShimError).
@MainActor
public func makePanel(_ layout: any WinUIPanelLayout) -> ShimObject? {
    let context = Unmanaged.passRetained(LayoutBox(layout)).toOpaque()
    // On failure the shim has already called releaseLayout.
    return ShimObject(adopting: actionUIWinUIPanelCreate(measureLayout, arrangeLayout, context, releaseLayout))
}
