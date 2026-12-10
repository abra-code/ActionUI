package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUITrustPolicy
import com.abracode.actionui.Common.DefaultTrustPolicy
import com.abracode.actionui.Common.JSONContentOrigin
import java.io.File
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A Button in a LoadableView's trusted content opens the sheet, full-screen cover or popover it carries, as a
 * Button in the window's own JSON does (on Apple each element presents its own modals, wherever it was loaded from).
 */
@RunWith(AndroidJUnit4::class)
class LoadableViewModalTest {
    @get:Rule
    val rule = createComposeRule()

    private val window = "loadable-modal-${System.nanoTime()}"
    private lateinit var folder: File

    /** Trusts JSON from a file, as a host does for its own files outside the resources. */
    private object TrustsFiles : ActionUITrustPolicy {
        override fun trust(source: JSONContentOrigin.Source, parent: JSONContentOrigin?, byDefault: JSONContentOrigin.Trust) =
            JSONContentOrigin.Trust.TRUSTED
    }

    @Before
    fun setUp() {
        val cache = InstrumentationRegistry.getInstrumentation().targetContext.cacheDir
        folder = File(cache, window).apply { mkdirs() }
        ActionUIModel.trustPolicy = TrustsFiles
    }

    @After
    fun tearDown() {
        ActionUIModel.trustPolicy = DefaultTrustPolicy
        folder.deleteRecursively()
    }

    private fun open(modal: String) {
        val file = File(folder, "content.json").apply {
            writeText("""{ "type": "VStack", "id": 10, "children": [
                { "type": "Button", "id": 11, "properties": { "title": "Open", "actionID": "open" },
                  "$modal": { "type": "Text", "id": 12, "properties": { "text": "Modal content" } } } ] }""")
        }
        rule.setContent {
            Box(Modifier.size(400.dp, 600.dp)) {
                ActionUI.Render("""{ "type": "LoadableView", "id": 1, "properties": { "filePath": "${file.path}" } }""", windowUUID = window)
            }
        }
        rule.waitForIdle()
        rule.onNodeWithText("Open").performClick()
        rule.waitForIdle()
    }

    @Test
    fun aNavigationLinkInALoadedSheetDoesNotPushTheStackBehindIt() {
        // The sheet is a new presentation: like the window-level host (and iOS), its NavigationLink has no stack to push.
        val file = File(folder, "nav.json").apply {
            writeText("""{ "type": "Button", "id": 11, "properties": { "title": "Open", "actionID": "open" },
                "sheet": { "type": "NavigationLink", "id": 12, "properties": { "title": "Go", "destinationViewId": 30 } } }""")
        }
        rule.setContent {
            Box(Modifier.size(400.dp, 600.dp)) {
                ActionUI.Render("""{ "type": "NavigationStack", "id": 1,
                    "content": { "type": "LoadableView", "id": 2, "properties": { "filePath": "${file.path}" } },
                    "destinations": [ { "type": "Text", "id": 30, "properties": { "text": "Destination" } } ] }""", windowUUID = window)
            }
        }
        rule.waitForIdle()
        rule.onNodeWithText("Open").performClick()
        rule.waitForIdle()
        rule.onNodeWithText("Go").performClick()
        rule.waitForIdle()
        assertEquals(0, rule.onAllNodesWithText("Destination").fetchSemanticsNodes().size)
    }

    @Test
    fun aLoadedButtonInATemplateRowKeepsItsSheetInTheWindowModelTheHostSets() {
        // Loaded content in a row has view models in the window: it is not a template element, so its sheet's flag
        // stays where the host reads and sets it (RowModalCarrier.kt), and the host can close what the user opened.
        val file = File(folder, "row.json").apply {
            writeText("""{ "type": "Button", "id": 11, "properties": { "title": "Open", "actionID": "open" },
                "sheet": { "type": "Text", "id": 12, "properties": { "text": "Modal content" } } }""")
        }
        rule.setContent {
            Box(Modifier.size(400.dp, 600.dp)) {
                ActionUI.Render("""{ "type": "VStack", "id": 2,
                    "template": { "type": "LoadableView", "properties": { "filePath": "${file.path}" } } }""", windowUUID = window)
            }
        }
        rule.waitForIdle()
        rule.runOnIdle { ActionUIModel.setElementRows(window, 2, listOf(listOf("x"))) }
        rule.waitForIdle()
        rule.onNodeWithText("Open").performClick()
        rule.waitForIdle()
        assertEquals(1, rule.onAllNodesWithText("Modal content").fetchSemanticsNodes().size)
        rule.runOnIdle { ActionUIModel.setElementState(window, 11, "sheetVisible", false) }
        rule.waitForIdle()
        assertEquals(0, rule.onAllNodesWithText("Modal content").fetchSemanticsNodes().size)
    }

    @Test
    fun lessTrustedLoadedContentStillPresentsNoSheet() {
        ActionUIModel.trustPolicy = DefaultTrustPolicy
        open("sheet")
        assertEquals(0, rule.onAllNodesWithText("Modal content").fetchSemanticsNodes().size)
    }

    @Test
    fun aLoadedButtonOpensItsSheet() {
        open("sheet")
        rule.onNodeWithText("Modal content").assertExists()
    }

    @Test
    fun aLoadedButtonOpensItsFullScreenCover() {
        open("fullScreenCover")
        rule.onNodeWithText("Modal content").assertExists()
    }

    /** Two LoadableViews showing one JSON share its elements' models: a tap opens one sheet, not one per view. */
    @Test
    fun twoViewsShowingOneJSONOpenOneSheet() {
        val file = File(folder, "content.json").apply {
            writeText("""{ "type": "Button", "id": 11, "properties": { "title": "Open", "actionID": "open" },
                "sheet": { "type": "Text", "id": 12, "properties": { "text": "Modal content" } } }""")
        }
        rule.setContent {
            Box(Modifier.size(400.dp, 600.dp)) {
                ActionUI.Render("""{ "type": "VStack", "id": 1, "children": [
                    { "type": "LoadableView", "id": 2, "properties": { "filePath": "${file.path}" } },
                    { "type": "LoadableView", "id": 3, "properties": { "filePath": "${file.path}" } } ] }""", windowUUID = window)
            }
        }
        rule.waitForIdle()
        assertEquals(2, rule.onAllNodesWithText("Open").fetchSemanticsNodes().size)
        rule.onAllNodesWithText("Open")[1].performClick()
        rule.waitForIdle()
        assertEquals(1, rule.onAllNodesWithText("Modal content").fetchSemanticsNodes().size)
    }

    @Test
    fun aLoadedButtonOpensItsPopover() {
        open("popover")
        rule.onNodeWithText("Modal content").assertExists()
    }
}
