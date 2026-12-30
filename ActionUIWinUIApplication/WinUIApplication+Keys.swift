// ActionUIWinUIApplication/WinUIApplication+Keys.swift
/*
 A host's look at the keys pressed in one of its windows, before anything in the window gets them: its
 controls, its keyboard accelerators and its close key. A key the host takes goes no further.
*/

import ActionUI
import CWinUI

extension WinUIApplication {
    public struct WindowKeys: Sendable {
        /// A key pressed, not a modifier key alone.
        public struct Press: Sendable {
            /// The Windows virtual-key code (VK_*).
            public let virtualKey: Int32
            /// The key is held down and repeats.
            public let isRepeat: Bool
        }

        /// The window became the active one: it has the keyboard focus.
        public var activated: @MainActor @Sendable () -> Void
        /// The user pressed a pointer in the window.
        public var clicked: @MainActor @Sendable () -> Void
        /// Whether the host takes the key.
        public var takes: @MainActor @Sendable (Press) -> Bool

        public init(activated: @escaping @MainActor @Sendable () -> Void, clicked: @escaping @MainActor @Sendable () -> Void,
                    takes: @escaping @MainActor @Sendable (Press) -> Bool) {
            self.activated = activated
            self.clicked = clicked
            self.takes = takes
        }

        /// Until `window` closes.
        @MainActor
        func watch(_ window: WinUIObject, windowUUID: String) {
            WinUIEvents.connect(window, actionUIWinUIWindowOnActivated, "a window's activation") { [activated] in activated() }
            WinUIEvents.connect(window, actionUIWinUIWindowOnPointerPressed, "a press in a window") { [clicked] in clicked() }
            // On failure the shim has already called releaseKeys.
            let context = Unmanaged.passRetained(KeysBox(takes)).toOpaque()
            if !actionUIWinUIWindowOnKeyPreview(window.pointer, takeKey, context, releaseKeys) {
                ActionUIModel.shared.logger.log("WinUIApplication: \(WinUIError.last("watching the keys of \(windowUUID)"))", .error)
            }
        }
    }
}

/// The host's closure, held by the shim (actionUIWinUIWindowOnKeyPreview).
@MainActor private final class KeysBox {
    let takes: @MainActor @Sendable (WinUIApplication.WindowKeys.Press) -> Bool

    init(_ takes: @escaping @MainActor @Sendable (WinUIApplication.WindowKeys.Press) -> Bool) {
        self.takes = takes
    }
}

/// VK_SHIFT, VK_CONTROL, VK_MENU, VK_CAPITAL, VK_LWIN, VK_RWIN, VK_NUMLOCK, VK_SCROLL, and the left and right
/// Shift, Control and Alt.
private let modifierKeys: Set<Int32> = [0x10, 0x11, 0x12, 0x14, 0x5B, 0x5C, 0x90, 0x91, 0xA0, 0xA1, 0xA2, 0xA3, 0xA4, 0xA5]

private let takeKey: ActionUIWinUIKeyEventCallback = { context, event in
    guard let context, let event = event?.pointee, !modifierKeys.contains(event.virtualKey) else { return false }
    let box = Unmanaged<KeysBox>.fromOpaque(context).takeUnretainedValue()
    let press = WinUIApplication.WindowKeys.Press(virtualKey: event.virtualKey, isRepeat: event.`repeat`)
    return MainActor.assumeIsolated { box.takes(press) }
}

// Gives back the reference passRetained took, once the shim lets go of the handler.
private let releaseKeys: ActionUIWinUICallback = { context in
    guard let context else { return }
    Unmanaged<KeysBox>.fromOpaque(context).release()
}
