// Examples/ShoppingList/android/shoppinglist/src/androidTest/.../ShoppingListTest.kt
//
// Drives the app on a device or emulator: every tap and keystroke here reaches the Rust handlers
// (../../rust/src/guest.rs) through ActionUI's guest shell. Each run uses a new item name and deletes it at the
// end, so the list the app keeps between runs is left as it was.

package com.abracode.actionui.examples.shoppinglist

import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextReplacement
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.guest.ActionUIGuestActivity
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import kotlin.random.Random

@RunWith(AndroidJUnit4::class)
class ShoppingListTest {
    @get:Rule
    val compose = createAndroidComposeRule<ActionUIGuestActivity>()

    private fun count(text: String, substring: Boolean = false): Int =
        compose.onAllNodes(hasText(text, substring = substring)).fetchSemanticsNodes().size

    private fun waitFor(text: String, substring: Boolean = false) {
        compose.waitUntil(timeoutMillis = 5_000) { count(text, substring) > 0 }
    }

    @Test
    fun addRenameAndDelete() {
        val name = "Apples ${Random.nextInt(1000, 10000)}"
        val renamed = "Pears ${Random.nextInt(1000, 10000)}"

        // Lifecycle: the Rust handlers write the status line.
        waitFor("Became active", substring = true)

        // Add: the Add button runs the Rust handler for item.add, which empties the field.
        compose.onAllNodes(hasSetTextAction())[0].performTextInput(name)
        compose.onNodeWithText("Add").performClick()
        waitFor(name)

        // Rename in the sheet the Rust code opens for the tapped row; it fills the sheet's field.
        compose.onNodeWithText(name).performClick()
        waitFor("Delete")
        compose.onNode(hasSetTextAction() and hasText(name)).performTextReplacement(renamed)
        compose.onNodeWithText("Save").performClick()
        waitFor(renamed)
        compose.waitUntil(timeoutMillis = 5_000) { count(name) == 0 }

        // Delete.
        compose.onNodeWithText(renamed).performClick()
        waitFor("Delete")
        compose.onNodeWithText("Delete").performClick()
        compose.waitUntil(timeoutMillis = 5_000) { count(renamed) == 0 }
    }
}
