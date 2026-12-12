package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertContentDescriptionEquals
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUIRegistry
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Helpers.LocalSelectedRowHighlight
import com.abracode.actionui.Helpers.POPOVER_VISIBLE_STATE_KEY
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A List's children rows are selectable when the List has an actionID, as on Apple, Linux, Windows and the web:
 * a tap makes the child's id, as text, the value and fires the actionID with viewPartID 0 and the id as context.
 */
@RunWith(AndroidJUnit4::class)
class ListChildSelectionTest {
    @get:Rule
    val rule = createComposeRule()

    private val fired = mutableListOf<Pair<String, Pair<Int, Any?>>>()

    @Before
    fun register() {
        for (id in listOf("pick", "press")) {
            ActionUIModel.registerActionHandler(id) { actionID, windowUUID, _, viewPartID, context ->
                if (windowUUID.startsWith("list-child-")) fired.add(actionID to (viewPartID to context))
            }
        }
    }

    @After
    fun unregister() {
        ActionUIModel.unregisterActionHandler("pick")
        ActionUIModel.unregisterActionHandler("press")
    }

    private fun render(json: String, window: String) {
        rule.setContent {
            Box(Modifier.size(300.dp, 400.dp)) { ActionUI.Render(json, windowUUID = window) }
        }
        rule.waitForIdle()
    }

    private fun tap(text: String) {
        rule.onNodeWithText(text, useUnmergedTree = true).performClick()
        rule.waitForIdle()
    }

    private val children = """[
        {"type": "Text", "id": 10, "properties": {"text": "A"}},
        {"type": "Text", "id": 11, "properties": {"text": "B"}}
    ]"""

    @Test
    fun aChildRowSelectsWithAnActionID() {
        render("""{"type": "List", "id": 1, "properties": {"actionID": "pick"}, "children": $children}""", "list-child-pick")
        tap("B")
        assertEquals(listOf("11"), ActionUIModel.getElementValue("list-child-pick", viewID = 1))
        assertEquals(listOf("pick" to (0 to 11)), fired)
        tap("B")
        assertEquals("the same row again fires nothing", 1, fired.size)
    }

    @Test
    fun aChildRowDoesNotSelectWithoutAnActionID() {
        render("""{"type": "List", "id": 1, "children": $children}""", "list-child-none")
        tap("B")
        assertEquals(emptyList<String>(), ActionUIModel.getElementValue("list-child-none", viewID = 1))
    }

    @Test
    fun aSectionsRowsAreTheListsRows() {
        render("""{"type": "List", "id": 1, "properties": {"actionID": "pick"}, "children": [
            {"type": "Section", "id": 20, "properties": {"header": "Fruit"}, "children": [
                {"type": "Text", "id": 21, "properties": {"text": "Apple"}},
                {"type": "Text", "id": 22, "properties": {"text": "Pear"}}
            ]}
        ]}""", "list-child-section")
        tap("Pear")
        assertEquals(listOf("22"), ActionUIModel.getElementValue("list-child-section", viewID = 1))
        assertEquals(listOf("pick" to (0 to 22)), fired)
    }

    @Test
    fun aChildWithoutAnIdSelectsByItsGeneratedId() {
        // As in Swift and on the web, a child whose JSON gives no id has a unique negative one, and is selected by it.
        render("""{"type": "List", "id": 1, "properties": {"actionID": "pick"}, "children": [
            {"type": "Text", "properties": {"text": "P"}},
            {"type": "Text", "properties": {"text": "Q"}}
        ]}""", "list-child-no-id")
        tap("Q")
        @Suppress("UNCHECKED_CAST")
        val q = (ActionUIModel.getElementValue("list-child-no-id", viewID = 1) as List<String>).single().toInt()
        assertTrue("a generated id is negative: $q", q < -1)
        assertEquals(listOf("pick" to (0 to q)), fired)
        tap("P")
        @Suppress("UNCHECKED_CAST")
        val p = (ActionUIModel.getElementValue("list-child-no-id", viewID = 1) as List<String>).single().toInt()
        assertTrue("P has an id of its own: $p, Q's $q", p < -1 && p != q)
        assertEquals(listOf("pick" to (0 to q), "pick" to (0 to p)), fired)
    }

    @Test
    fun aGroupTemplatesRowsAreNotSelectable() {
        // Every row a Group template makes has the template's id: selected by it, they were all highlighted.
        render("""{"type": "List", "id": 1, "properties": {"actionID": "pick"}, "children": [
            {"type": "Group", "id": 50, "template": {"type": "Text", "properties": {"text": "T-$1"}}}
        ]}""", "list-child-template")
        rule.runOnIdle { ActionUIModel.setElementRows("list-child-template", viewID = 50, rows = listOf(listOf("one"), listOf("two"))) }
        rule.waitForIdle()
        tap("T-two")
        assertEquals(emptyList<String>(), ActionUIModel.getElementValue("list-child-template", viewID = 1))
        assertEquals(emptyList<Pair<String, Pair<Int, Any?>>>(), fired)
    }

    private val disclosure = """{"type": "List", "id": 1, "properties": {"actionID": "pick"}, "children": [
        {"type": "Text", "id": 10, "properties": {"text": "Alpha"}},
        {"type": "DisclosureGroup", "id": 20, "properties": {"title": "Group", "isExpanded": true}, "children": [
            {"type": "Text", "id": 21, "properties": {"text": "InnerA"}},
            {"type": "Text", "id": 22, "properties": {"text": "InnerB"}}
        ]}
    ]}"""

    @Test
    fun aDisclosureGroupsTitleAndRowsSelectByTheirOwnIds() {
        // As measured on iOS: the title row selects the group by its id and leaves it expanded; a child row its own.
        render(disclosure, "list-child-disclosure")
        tap("InnerA")
        assertEquals(listOf("21"), ActionUIModel.getElementValue("list-child-disclosure", viewID = 1))
        tap("Group")
        assertEquals(listOf("20"), ActionUIModel.getElementValue("list-child-disclosure", viewID = 1))
        rule.onNodeWithText("InnerB", useUnmergedTree = true).assertExists()
        assertEquals(listOf("pick" to (0 to 21), "pick" to (0 to 20)), fired)
    }

    @Test
    fun aDisclosureGroupsChevronAloneExpandsAndCollapsesIt() {
        // As measured on iOS: the chevron collapses and expands the group and selects nothing.
        render(disclosure, "list-child-chevron")
        tap("Alpha")
        // A button of its own for TalkBack, labeled by what it does.
        rule.onNode(SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Button)).assertContentDescriptionEquals("Collapse")
        rule.onNode(SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Button)).performClick()
        rule.waitForIdle()
        rule.onNodeWithText("InnerB", useUnmergedTree = true).assertDoesNotExist()
        rule.onNode(SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Button)).assertContentDescriptionEquals("Expand")
        rule.onNode(SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Button)).performClick()
        rule.waitForIdle()
        rule.onNodeWithText("InnerB", useUnmergedTree = true).assertExists()
        assertEquals(listOf("10"), ActionUIModel.getElementValue("list-child-chevron", viewID = 1))
        assertEquals(listOf("pick" to (0 to 10)), fired)
        // The chevron's touch area does not make the title row taller than the others.
        val tops = listOf("Alpha", "Group", "InnerA", "InnerB").map {
            rule.onNodeWithText(it, useUnmergedTree = true).fetchSemanticsNode().boundsInRoot.center.y
        }
        val steps = tops.zipWithNext { a, b -> b - a }
        assertTrue("rows are equally tall: $steps", steps.max() - steps.min() < 1f)
    }

    @Test
    fun aDisclosureGroupsTitleTogglesItWithoutAnActionID() {
        render(disclosure.replace(""""properties": {"actionID": "pick"}, """, ""), "list-child-disclosure-plain")
        tap("Group")
        rule.onNodeWithText("InnerB", useUnmergedTree = true).assertDoesNotExist()
        assertEquals(emptyList<String>(), ActionUIModel.getElementValue("list-child-disclosure-plain", viewID = 1))
    }

    @Test
    fun aGroupTemplatesDisclosureGroupsAreNotSelectable() {
        // Each row's group, and each of its children, has the template's ids: selected by them, all were highlighted.
        // Not selectable, the title toggles the group, as without an actionID.
        render("""{"type": "List", "id": 1, "properties": {"actionID": "pick"}, "children": [
            {"type": "Group", "id": 50, "template": {"type": "DisclosureGroup", "id": 51, "properties": {"title": "D-$1", "isExpanded": true},
                "children": [{"type": "Text", "id": 52, "properties": {"text": "In-$1"}}]}}
        ]}""", "list-child-template-disclosure")
        rule.runOnIdle {
            ActionUIModel.setElementRows("list-child-template-disclosure", viewID = 50, rows = listOf(listOf("one"), listOf("two")))
        }
        rule.waitForIdle()
        tap("In-two")
        tap("D-two")
        assertEquals(emptyList<String>(), ActionUIModel.getElementValue("list-child-template-disclosure", viewID = 1))
        assertEquals(emptyList<Pair<String, Pair<Int, Any?>>>(), fired)
    }

    @Test
    fun aSelectedRowWithSwipeActionsIsHighlighted() {
        // The swipe surface is opaque: the highlight drawn behind it did not show.
        render("""{"type": "List", "id": 1, "properties": {"actionID": "pick"}, "children": [
            {"type": "Text", "id": 10, "properties": {"text": "Plain"}},
            {"type": "Text", "id": 11, "properties": {"text": "Swiped"}, "swipeActions": [
                {"type": "Button", "id": 12, "properties": {"title": "Delete", "role": "destructive"}}
            ]}
        ]}""", "list-child-swipe")
        // A point in the row beside its text, in the row's leading padding.
        fun rowColor(text: String): Color {
            val bounds = rule.onNodeWithText(text, useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
            val pixels = rule.onRoot().captureToImage().toPixelMap()
            return pixels[(bounds.left - 8f).toInt(), bounds.center.y.toInt()]
        }
        val plain = rowColor("Plain")
        val swiped = rowColor("Swiped")
        tap("Plain")
        val highlight = rowColor("Plain")
        assertTrue("the plain row is highlighted: $highlight", highlight != plain)
        tap("Swiped")
        assertEquals(listOf("11"), ActionUIModel.getElementValue("list-child-swipe", viewID = 1))
        assertEquals("the row with swipe actions is highlighted as the plain one was", highlight, rowColor("Swiped"))
        assertEquals(plain, rowColor("Plain"))
        tap("Plain")
        assertEquals(swiped, rowColor("Swiped"))
    }

    /** Records the selected-row highlight a swipe row's surface would paint where it is built. */
    /** The highlight each probe, by its id, read where it was composed. */
    private val probed = mutableMapOf<Int, Color?>()

    private inner class HighlightProbe : ActionUIViewConstruction {
        @Composable
        override fun BuildView(element: ActionUIElement, modifier: Modifier) {
            probed[element.id] = LocalSelectedRowHighlight.current
            Box(modifier.size(20.dp))
        }
    }

    @Test
    fun aRowInAPopoverFromASelectedRowDoesNotTakeItsHighlight() {
        // A popover's content is composed inside its carrier, here in a selected row; a swipe row there painted the
        // row's highlight. Read through the local: a popup's pixels read transparent on the emulator.
        ActionUIRegistry.register("SelectedRowHighlightProbe", HighlightProbe())
        render("""{"type": "List", "id": 1, "properties": {"actionID": "pick"}, "children": [
            {"type": "HStack", "id": 10, "children": [
                {"type": "Text", "id": 11, "properties": {"text": "Row"}},
                {"type": "Text", "id": 12, "properties": {"text": "Carrier"}, "popover":
                    {"type": "List", "id": 20, "children": [{"type": "SelectedRowHighlightProbe", "id": 21}]}}
            ]}
        ]}""", "list-child-popover")
        tap("Row")
        assertEquals(listOf("10"), ActionUIModel.getElementValue("list-child-popover", viewID = 1))
        rule.runOnIdle { ActionUIModel.setElementState("list-child-popover", 12, POPOVER_VISIBLE_STATE_KEY, true) }
        rule.waitForIdle()
        assertTrue("the popover's row is composed", 21 in probed)
        assertNull("the popover's row takes no highlight", probed[21])
    }

    @Test
    fun aSelectedRowsHighlightReachesItsOwnContentButNotTheRowsOfAListOrFormInIt() {
        // A swipe element in the row's own content matches the highlight around it; a List or a Form inside the row
        // draws its own rows, which are not selected.
        ActionUIRegistry.register("SelectedRowHighlightProbe", HighlightProbe())
        render("""{"type": "List", "id": 1, "properties": {"actionID": "pick"}, "children": [
            {"type": "VStack", "id": 10, "children": [
                {"type": "Text", "id": 11, "properties": {"text": "Row"}},
                {"type": "SelectedRowHighlightProbe", "id": 12},
                {"type": "Form", "id": 13, "properties": {"frame": {"height": 80}}, "children": [{"type": "SelectedRowHighlightProbe", "id": 14}]},
                {"type": "List", "id": 15, "properties": {"frame": {"height": 80}}, "children": [{"type": "SelectedRowHighlightProbe", "id": 16}]}
            ]}
        ]}""", "list-child-nested-highlight")
        tap("Row")
        assertEquals(listOf("10"), ActionUIModel.getElementValue("list-child-nested-highlight", viewID = 1))
        rule.waitForIdle()
        assertTrue("all three probes are composed", probed.keys.containsAll(listOf(12, 14, 16)))
        assertNotNull("the row's own content takes its highlight", probed[12])
        assertNull("a Form's row in it does not", probed[14])
        assertNull("a List's row in it does not", probed[16])
    }

    @Test
    fun aFormInASectionsOverlayDoesNotSelectByTheList() {
        render("""{"type": "List", "id": 1, "properties": {"actionID": "pick"}, "children": [
            {"type": "Section", "id": 20, "properties": {"header": "Head"}, "children": [
                {"type": "Text", "id": 21, "properties": {"text": "Row"}}
            ], "overlay": {"type": "Form", "id": 40, "children": [
                {"type": "Section", "id": 41, "children": [{"type": "Text", "id": 42, "properties": {"text": "Inner"}}]}
            ]}}
        ]}""", "list-child-overlay")
        tap("Inner")
        assertEquals(emptyList<Pair<String, Pair<Int, Any?>>>(), fired.filter { it.second.second == 42 })
    }

    @Test
    fun aButtonInARowKeepsItsTap() {
        render("""{"type": "List", "id": 1, "properties": {"actionID": "pick"}, "children": [
            {"type": "Button", "id": 30, "properties": {"title": "Go", "actionID": "press"}}
        ]}""", "list-child-button")
        tap("Go")
        assertEquals(listOf("press"), fired.map { it.first })
        assertEquals(emptyList<String>(), ActionUIModel.getElementValue("list-child-button", viewID = 1))
    }
}
