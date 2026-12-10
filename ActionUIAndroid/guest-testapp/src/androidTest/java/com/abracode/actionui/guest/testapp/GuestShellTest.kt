// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

package com.abracode.actionui.guest.testapp

import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.guest.ActionUIGuestActivity
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The guest shell with a C guest (src/main/cpp/guest_c_demo.c): every check is a C call reaching the Kotlin
 * library through libactionui.so, or a Kotlin event reaching the C handler. The guest starts once per process,
 * so its counts carry over between tests; one test covers the whole path.
 */
@RunWith(AndroidJUnit4::class)
class GuestShellTest {
    @get:Rule
    val compose = createAndroidComposeRule<ActionUIGuestActivity>()

    private fun waitFor(text: String, substring: Boolean = false) {
        compose.waitUntil(timeoutMillis = 5_000) {
            compose.onAllNodes(hasText(text, substring = substring)).fetchSemanticsNodes().isNotEmpty()
        }
    }

    @Test
    fun theCGuestRunsTheWindow() {
        // The window the guest presented, with the value it set right after presenting it.
        waitFor("Saved:", substring = true)
        // A resource file read by name from the assets (the window's own JSON); a missing one is NULL.
        val size = compose.activity.assets.open("GuestDemo.json").use { it.readBytes().size }
        waitFor("Resource: $size bytes, missing refused")
        // The lifecycle: the activity resumed, so the guest's did-become-active handler wrote its text.
        waitFor("Active ", substring = true)

        // An action reaches the C handler, which sets a text ending in an emoji (U+1F34E, outside the BMP).
        compose.onNodeWithText("Tap").performClick()
        val apple = String(Character.toChars(0x1F34E))
        waitFor(" (C) $apple", substring = true)

        // Rows from JSON, appended by C.
        compose.onNodeWithText("Add row").performClick()
        waitFor("Row ", substring = true)

        // A sheet from C.
        compose.onNodeWithText("Show sheet").performClick()
        waitFor("A sheet from C")
    }
}
