package com.abracode.actionui.addon.diff

import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.abracode.actionui.ActionUI
import com.abracode.actionui.Common.ActionUIModel
import org.junit.After
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * The element in real ActionUI JSON on a device: texts, files, and values the host sets at run time. Nothing here
 * registers the element: [DiffProvider] did when the test app started.
 */
@RunWith(AndroidJUnit4::class)
class DiffJSONTest {
    @get:Rule
    val rule = createComposeRule()

    private val window = "diff-${System.nanoTime()}"
    private val file = File(InstrumentationRegistry.getInstrumentation().targetContext.cacheDir, "$window.txt")

    @After
    fun tearDown() {
        file.delete()
    }

    private fun show(properties: String) {
        rule.setContent {
            ActionUI.Render("""{ "type": "Diff", "id": 5, "properties": { $properties } }""", windowUUID = window)
        }
    }

    private fun set(property: String, value: Any) =
        rule.runOnIdle { ActionUIModel.setElementProperty(window, 5, property, value) }

    private fun waitForText(text: String) =
        rule.waitUntil(5_000) { rule.onAllNodesWithText(text).fetchSemanticsNodes().size == 1 }

    @Test
    fun aHostSetTextIsDrawn() {
        show(""" "oldText": "first", "newText": "second" """)
        waitForText("second")
        set("newText", "third")
        waitForText("third")
        rule.onNodeWithText("second").assertDoesNotExist()
        rule.onNodeWithText("first").assertExists()
    }

    @Test
    fun hostSetContextLinesAreDrawn() {
        show(""" "oldText": "far\nnear\nold", "newText": "far\nnear\nnew" """)
        waitForText("far")
        set("contextLines", 1)
        rule.waitUntil(5_000) { rule.onAllNodesWithText("far").fetchSemanticsNodes().isEmpty() }
        rule.onNodeWithText("near").assertExists()
    }

    @Test
    fun settingTheSameFileAgainReadsItAgain() {
        file.writeText("before")
        show(""" "oldText": "x", "newFile": "${file.path}" """)
        waitForText("before")
        file.writeText("after")
        set("newFile", file.path)
        waitForText("after")
        rule.onNodeWithText("before").assertDoesNotExist()
    }

    @Test
    fun anUnreadableFileIsANoteUntilTheHostNamesAnother() {
        show(""" "oldText": "x", "newFile": "/no/such/file" """)
        waitForText("Cannot read /no/such/file")
        file.writeText("found")
        set("newFile", file.path)
        waitForText("found")
        rule.onNodeWithText("Cannot read /no/such/file").assertDoesNotExist()
    }
}
