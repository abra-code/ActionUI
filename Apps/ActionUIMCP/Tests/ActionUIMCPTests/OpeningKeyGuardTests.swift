// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

// OpeningKeyGuardTests.swift - which keys a window that has just opened ignores.

import Testing
@testable import ActionUIMCP

/// The guard by reference: #expect takes no call that changes a value.
private final class Keys {
    private var guarded = OpeningKeyGuard()

    func gotFocus(at time: Double) { guarded.gotFocus(at: time) }

    func ignoresKey(entersText: Bool, isRepeat: Bool, at time: Double) -> Bool {
        guarded.ignoresKey(entersText: entersText, isRepeat: isRepeat, at: time)
    }
}

@Suite struct OpeningKeyGuardTests {
    private func opened() -> Keys {
        let keys = Keys()
        keys.gotFocus(at: 100)
        return keys
    }

    @Test func ignoresAKeyInTheFirstSecond() {
        let keys = opened()
        #expect(keys.ignoresKey(entersText: false, isRepeat: false, at: 100.3))
        #expect(!keys.ignoresKey(entersText: false, isRepeat: false, at: 101.1))
    }

    @Test func ignoresTypingThatGoesOn() {
        let keys = opened()
        for step in 1...20 {
            #expect(keys.ignoresKey(entersText: false, isRepeat: false, at: 100 + Double(step) * 0.2))
        }
        // The typing stopped at 104.
        #expect(!keys.ignoresKey(entersText: false, isRepeat: false, at: 104.6))
        #expect(!keys.ignoresKey(entersText: false, isRepeat: false, at: 104.7))
    }

    @Test func takesAFastAnswerThatStartsLater() {
        let keys = opened()
        // Read for three seconds, then "y" and Return at once.
        #expect(!keys.ignoresKey(entersText: true, isRepeat: false, at: 103))
        #expect(!keys.ignoresKey(entersText: false, isRepeat: false, at: 103.05))
    }

    @Test func letsTextIntoATextField() {
        let keys = opened()
        #expect(!keys.ignoresKey(entersText: true, isRepeat: false, at: 100.2))
        // It counts as typing: the Return right after it is ignored.
        #expect(keys.ignoresKey(entersText: false, isRepeat: false, at: 100.4))
    }

    @Test func ignoresAKeyHeldFromBefore() {
        let keys = opened()
        // Repeats start late with a long delay set, and a held key never counts as a pause.
        #expect(keys.ignoresKey(entersText: false, isRepeat: true, at: 102))
        #expect(keys.ignoresKey(entersText: false, isRepeat: true, at: 102.1))
        #expect(!keys.ignoresKey(entersText: false, isRepeat: false, at: 103))
    }

    @Test func startsWithTheFirstFocusOnly() {
        let keys = opened()
        keys.gotFocus(at: 200)
        #expect(!keys.ignoresKey(entersText: false, isRepeat: false, at: 200.1))
        // A key that comes before the focus is reported starts it too.
        let early = Keys()
        #expect(early.ignoresKey(entersText: false, isRepeat: false, at: 300))
        #expect(early.ignoresKey(entersText: false, isRepeat: false, at: 300.6))
    }
}
