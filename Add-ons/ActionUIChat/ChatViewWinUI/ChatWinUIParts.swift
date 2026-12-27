// Add-ons/ActionUIChat/ChatViewWinUI/ChatWinUIParts.swift
/*
 What the parts of the chat are made of: the shim's objects (CWinUI), with Swift closures for their events, the texts
 and colors of the chat, and a turn of the main queue later.

 The colors of the roles ("accent", "red", ...) are the theme's where Windows has them, and else SwiftUI's hues. Those are
 plain colors, as the shim has room for one program's named ones only. They are drawn at 12 percent, where the light and
 the dark hue look the same.
*/

#if os(Windows)

import CWinUI
import Dispatch
import WinUISupport
@_spi(ChatViewHost) import ChatView

/// WinUI made no object.
struct ChatWinUIFailure: Error, CustomStringConvertible {
    let description: String
}

/// The object a shim function made, or an error that names `what`.
@MainActor
func made(_ pointer: OpaquePointer?, _ what: String) throws(ChatWinUIFailure) -> ShimObject {
    guard let object = ShimObject(adopting: pointer) else {
        throw ChatWinUIFailure(description: "making \(what) failed: \(lastShimError())")
    }
    return object
}

// MARK: - Events

@MainActor
private final class EventBox {
    let action: @MainActor () -> Void
    init(_ action: @escaping @MainActor () -> Void) { self.action = action }
}

private let fireEvent: ActionUIWinUICallback = { context in
    // Taken here: the box may cross into the main actor, the raw pointer may not.
    let box = context.map { Unmanaged<EventBox>.fromOpaque($0).takeUnretainedValue() }
    MainActor.assumeIsolated { box?.action() }
}

private let releaseEvent: ActionUIWinUICallback = { context in
    guard let context else { return }
    Unmanaged<EventBox>.fromOpaque(context).release()
}

extension ShimObject {
    /// A shim function that connects a handler to an event of an object.
    typealias Event = (OpaquePointer?, ActionUIWinUICallback?, UnsafeMutableRawPointer?, ActionUIWinUICallback?) -> Bool

    /// Runs `action` at each `event` until the object is gone. What `action` needs of the object's owner it holds weakly:
    /// the owner has the object, and the object has the action.
    @MainActor
    func on(_ event: Event, _ action: @escaping @MainActor () -> Void) {
        // On failure the shim has already called releaseEvent.
        _ = event(pointer, fireEvent, Unmanaged.passRetained(EventBox(action)).toOpaque(), releaseEvent)
    }
}

/// A key that goes down: Windows' virtual key, the modifiers held (ActionUIWinUIModifierShift and the others) and whether it repeats.
struct ChatWinUIKey {
    let virtualKey: Int32
    var modifiers: UInt32 = 0
    var isHeld = false
}

@MainActor
private final class KeyBox {
    let action: @MainActor (ChatWinUIKey) -> Bool
    init(_ action: @escaping @MainActor (ChatWinUIKey) -> Bool) { self.action = action }
}

extension ShimObject {
    /// Asks `action` about each key that goes down in the object, before what has the focus gets it. It says whether it took
    /// the key.
    @MainActor
    func onKeyPreview(_ action: @escaping @MainActor (ChatWinUIKey) -> Bool) {
        _ = actionUIWinUIElementOnKeyPreview(pointer, { context, event in
            guard let context, let event = event?.pointee else { return false }
            let box = Unmanaged<KeyBox>.fromOpaque(context).takeUnretainedValue()
            let key = ChatWinUIKey(virtualKey: event.virtualKey, modifiers: event.modifiers, isHeld: event.repeat)
            return MainActor.assumeIsolated { box.action(key) }
        }, Unmanaged.passRetained(KeyBox(action)).toOpaque(), { context in
            guard let context else { return }
            Unmanaged<KeyBox>.fromOpaque(context).release()
        })
    }
}

extension ShimObject {
    /// Runs `action` when the window that the object is in now becomes the active one or stops being it, and at changes of its
    /// size. Gives the token for actionUIWinUIXamlRootChangedRemove, 0 for none.
    @MainActor
    func watchWindow(_ action: @escaping @MainActor () -> Void) -> UInt64 {
        actionUIWinUIXamlRootChangedAdd(pointer, fireEvent, Unmanaged.passRetained(EventBox(action)).toOpaque(), releaseEvent)
    }
}

/// Runs `action` on the next turn of the main queue, which WinUI's thread runs.
@MainActor
func onNextTurn(_ action: @escaping @MainActor () -> Void) {
    DispatchQueue.main.async { MainActor.assumeIsolated { action() } }
}

// MARK: - Look

@MainActor
enum ChatWinUIStyle {
    /// Windows' caption and body sizes.
    static let captionSize = 12.0
    /// Windows' radius for a card.
    static let cornerRadius = 8.0
    static let padding = 12.0
    /// Between the rows, and around all of them.
    static let spacing = 12.0

    static let primary = "TextFillColorPrimaryBrush"
    static let secondary = "TextFillColorSecondaryBrush"
    static let error = "SystemFillColorCriticalBrush"

    /// A text of an agent in one line, with what cannot be seen made visible.
    static func line(_ text: String) -> String {
        String(String.UnicodeScalarView(ChatVisibleText.visible(text).unicodeScalars.map { Character($0).isNewline ? " " : $0 }))
    }

    /// A small text in one line, cut short where there is no room.
    static func oneLine(_ text: String, brush: String = secondary) throws(ChatWinUIFailure) -> ShimObject {
        let label = try caption(line(text), brush: brush)
        _ = actionUIWinUITextBlockSetWraps(label.pointer, false)
        _ = actionUIWinUITextBlockSetTrimmed(label.pointer, true)
        return label
    }

    /// A text that wraps, in the size of a caption.
    static func caption(_ text: String, brush: String = secondary, isCentered: Bool = false) throws(ChatWinUIFailure) -> ShimObject {
        let label = try made(actionUIWinUITextBlockCreate(), "a text")
        _ = actionUIWinUITextBlockSetWraps(label.pointer, true)
        _ = actionUIWinUITextBlockSetText(label.pointer, text)
        _ = actionUIWinUIElementSetFont(label.pointer, nil, captionSize, 0)
        _ = actionUIWinUIElementSetBrush(label.pointer, ActionUIWinUIBrushForeground, nil, brush)
        if isCentered {
            _ = actionUIWinUITextBlockSetAlignment(label.pointer, ActionUIWinUITextCenter)
        }
        return label
    }

    /// An icon in the color of the text around it. None when the symbols are not installed.
    static func symbol(_ name: String, size: Double, brush: String? = nil) -> ShimObject? {
        guard let symbol = ShimObject(adopting: actionUIWinUISymbolCreate(name)) else {
            return nil
        }
        _ = actionUIWinUISymbolSetSize(symbol.pointer, size)
        if let brush {
            _ = actionUIWinUIElementSetBrush(symbol.pointer, ActionUIWinUIBrushForeground, nil, brush)
        }
        return symbol
    }

    /// Paints a card in a role's tint (the SwiftUI view's ChatTint has the same tokens). An unknown one is "secondary".
    static func paint(_ card: ShimObject, tint token: String, opacity: Double = 0.12) {
        let name = token.lowercased()
        if let hue = hues[name] {
            var color = ActionUIWinUIColor(red: hue.0 / 255, green: hue.1 / 255, blue: hue.2 / 255, alpha: opacity)
            _ = actionUIWinUIElementSetBrush(card.pointer, ActionUIWinUIBrushBackground, &color, nil)
            return
        }
        let brush = switch name {
        case "accent": "AccentFillColorDefaultBrush"
        case "primary": primary
        default: secondary
        }
        _ = actionUIWinUIElementSetBrush(card.pointer, ActionUIWinUIBrushBackground, nil, "\(brush)@\(opacity)")
    }

    private static let hues: [String: (Double, Double, Double)] = [
        "red": (255, 56, 60), "orange": (255, 141, 40), "yellow": (255, 204, 0), "green": (52, 199, 89),
        "mint": (0, 200, 179), "teal": (0, 195, 208), "blue": (0, 136, 255), "indigo": (97, 85, 245),
        "purple": (203, 48, 224), "pink": (255, 45, 85), "gray": (142, 142, 147), "grey": (142, 142, 147),
    ]
}

#endif
