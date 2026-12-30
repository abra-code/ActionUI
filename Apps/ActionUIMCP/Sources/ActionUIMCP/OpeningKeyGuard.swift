// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

// OpeningKeyGuard.swift - keeps the keys the user was typing somewhere else from answering a window that
// has just taken the keyboard focus.

import Dispatch

/// A dialog opens while the user types in a terminal, takes the focus, and the Return meant for the terminal
/// presses its default button: the agent gets an answer to a question nobody read. So a window that takes the
/// focus as it opens ignores the keyboard for its first second, and for as long after it as the typing goes on
/// without a pause. Text too: the words would land in the dialog's first text field, which has the focus. The
/// mouse works at once, and a click in the window ends it: the user is there. Only the first time the window has
/// the focus: later the user has seen it.
struct OpeningKeyGuard {
    /// Seconds from the window's first focus in which every key is ignored.
    static let openingTime = 1.0
    /// Seconds without a key that end the typing that was under way.
    static let pause = 0.5

    private var focusedAt: Double?
    private var lastKeyAt = -Double.infinity
    private(set) var isOver = false

    /// The window got the keyboard focus.
    mutating func gotFocus(at time: Double = now()) {
        if focusedAt == nil { focusedAt = time }
    }

    /// The user clicked in the window.
    mutating func userClicked() {
        isOver = true
    }

    /// Whether to ignore a key pressed now. `isRepeat`: the key is held down, so it was pressed before this
    /// moment. Not for a modifier key alone.
    mutating func ignoresKey(isRepeat: Bool, at time: Double = now()) -> Bool {
        guard !isOver else { return false }
        gotFocus(at: time)
        if !isRepeat, time - (focusedAt ?? time) >= Self.openingTime, time - lastKeyAt >= Self.pause {
            isOver = true
            return false
        }
        lastKeyAt = time
        return true
    }

    /// Seconds on a clock that never goes back.
    static func now() -> Double {
        Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
    }
}
