package com.abracode.actionui

import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.test.espresso.Espresso.onView
import androidx.test.espresso.assertion.ViewAssertions.doesNotExist
import androidx.test.espresso.assertion.ViewAssertions.matches
import androidx.test.espresso.matcher.RootMatchers.isPlatformPopup
import androidx.test.espresso.matcher.ViewMatchers.isDisplayed
import androidx.test.espresso.matcher.ViewMatchers.withText
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUIModel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The help of a disabled view says why it is disabled: a long press shows it (Helpers/DisabledHelp.kt), and a
 * screen reader says it after the view's name and hint. And accessibilityHidden hides what the view holds.
 */
@RunWith(AndroidJUnit4::class)
class DisabledHelpTest {
    @get:Rule
    val rule = createComposeRule()

    private val window = "disabled-help"

    private fun render(json: String) {
        rule.setContent { ActionUI.Render(json, windowUUID = window) }
        rule.waitForIdle()
    }

    private fun longPress(text: String) {
        rule.onNode(hasText(text), useUnmergedTree = true).performTouchInput { longClick() }
        rule.waitForIdle()
    }

    private fun assertShown(help: String) {
        onView(withText(help)).inRoot(isPlatformPopup()).check(matches(isDisplayed()))
    }

    private fun countActions(actionID: String, block: (() -> Int) -> Unit) {
        var count = 0
        ActionUIModel.registerActionHandler(actionID) { _, windowUUID, _, _, _ -> if (windowUUID == window) count += 1 }
        try { block { count } } finally { ActionUIModel.unregisterActionHandler(actionID) }
    }

    @Test
    fun aLongPressShowsTheHelpOfADisabledButton() {
        render("""{"type": "Button", "id": 1, "properties": {"title": "Send", "help": "Fill in a name first", "disabled": true}}""")
        longPress("Send")
        assertShown("Fill in a name first")
    }

    @Test
    fun theInnermostHelpInADisabledViewIsShown() {
        render("""{"type": "VStack", "id": 1, "properties": {"help": "The form is locked", "disabled": true}, "children": [
            {"type": "Button", "id": 2, "properties": {"title": "Send", "help": "Fill in a name first"}},
            {"type": "Button", "id": 3, "properties": {"title": "Cancel"}}]}""")
        longPress("Send")
        assertShown("Fill in a name first")
    }

    @Test
    fun aControlWithNoHelpShowsThatOfTheDisabledViewAroundIt() {
        render("""{"type": "VStack", "id": 1, "properties": {"help": "The form is locked", "disabled": true}, "children": [
            {"type": "Button", "id": 3, "properties": {"title": "Cancel"}}]}""")
        longPress("Cancel")
        assertShown("The form is locked")
    }

    @Test
    fun aLongPressOnADisabledButtonInAMenuRowShowsItsHelpAndNotTheMenu() {
        render("""{"type": "HStack", "id": 1, "properties": {"padding": 20}, "children": [
            {"type": "Button", "id": 2, "properties": {"title": "Send", "help": "Fill in a name first", "disabled": true}}],
            "contextMenu": [{"type": "Button", "properties": {"title": "Rename"}}]}""")
        longPress("Send")
        assertShown("Fill in a name first")
        rule.onNode(hasText("Rename")).assertDoesNotExist()
    }

    @Test
    fun anEnabledButtonFiresAndShowsNothing() = countActions("send") { presses ->
        render("""{"type": "Button", "id": 1, "properties": {"title": "Send", "help": "Sends it", "actionID": "send"}}""")
        longPress("Send")
        assertEquals(1, presses())
        onView(withText("Sends it")).check(doesNotExist())
    }

    // A tap on the disabled view is still the row's, a long press is not.
    @Test
    fun aRowAroundTheViewStillTakesItsTap() = countActions("row") { taps ->
        render("""{"type": "HStack", "id": 1, "properties": {"actionID": "row", "padding": 20}, "children": [
            {"type": "Text", "id": 2, "properties": {"text": "Locked", "help": "Not yours", "disabled": true}}]}""")
        rule.onNode(hasText("Locked"), useUnmergedTree = true).performClick()
        rule.waitForIdle()
        assertEquals(1, taps())
        longPress("Locked")
        assertShown("Not yours")
        assertEquals(1, taps())
    }

    // A popover is a window that can hold no other: showing the tooltip in it crashed.
    @Test
    fun aLongPressInAPopoverShowsTheHelp() {
        render("""{"type": "Button", "id": 1, "properties": {"title": "Open"}, "popover": {"type": "VStack", "properties": {"padding": 20},
            "children": [{"type": "Button", "id": 2, "properties": {"title": "Send", "help": "Fill in a name first", "disabled": true}}]}}""")
        rule.onNode(hasText("Open")).performClick()
        rule.waitForIdle()
        longPress("Send")
        assertShown("Fill in a name first")
    }

    @Test
    fun aViewWithASafeAreaInsetShowsItsHelp() {
        render("""{"type": "VStack", "id": 1, "properties": {"help": "The form is locked", "disabled": true},
            "children": [{"type": "Text", "id": 2, "properties": {"text": "Body"}}],
            "safeAreaInset": {"type": "Text", "properties": {"text": "Bar"}}}""")
        longPress("Body")
        assertShown("The form is locked")
    }

    @Test
    fun theTooltipGoesWhenTheViewIsEnabled() {
        render("""{"type": "Button", "id": 1, "properties": {"title": "Send", "help": "Fill in a name first", "disabled": true}}""")
        longPress("Send")
        assertShown("Fill in a name first")
        rule.runOnIdle { ActionUIModel.setElementProperty(window, 1, "disabled", false) }
        rule.waitForIdle()
        onView(withText("Fill in a name first")).check(doesNotExist())
    }

    // Views that name themselves, or whose text is not in their properties.
    @Test
    fun theHelpIsReadWithTheTextTheViewShows() {
        render("""{"type": "VStack", "id": 1, "children": [
            {"type": "ProgressView", "id": 2, "properties": {"title": "Loading", "value": 0.5, "accessibilityHint": "Of the list", "help": "Paused", "disabled": true}},
            {"type": "Text", "id": 3, "properties": {"markdown": "**Bold**", "help": "Why"}},
            {"type": "Text", "id": 4, "properties": {"help": "Why"}},
            {"type": "Label", "id": 5, "properties": {"title": "Old", "help": "Why"}}]}""")
        rule.runOnIdle {
            ActionUIModel.setElementValue(window, 4, value = "Set by the host")
            ActionUIModel.setElementValue(window, 5, value = "New")
        }
        rule.waitForIdle()
        rule.onNode(hasContentDescription("Loading. Of the list. Paused")).assertExists()
        assertEquals("Why", rule.onNode(hasText("Bold")).fetchSemanticsNode().config.getOrNull(SemanticsProperties.StateDescription))
        rule.onNode(hasContentDescription("Set by the host. Why")).assertExists()
        rule.onNode(hasContentDescription("New. Why")).assertExists()
    }

    @Test
    fun aHintWithNoLabelKeepsTheViewsOwnText() {
        render("""{"type": "VStack", "id": 1, "children": [
            {"type": "Button", "id": 2, "properties": {"title": "Send", "accessibilityHint": "Sends the form", "help": "Fill in a name first", "disabled": true}},
            {"type": "Text", "id": 3, "properties": {"text": "Total", "accessibilityHint": "Of all rows"}}]}""")
        rule.onNode(hasContentDescription("Send. Sends the form. Fill in a name first")).assertExists()
        val text = rule.onNode(hasText("Total")).fetchSemanticsNode().config
        assertEquals("Of all rows", text.getOrNull(SemanticsProperties.StateDescription))
        assertTrue("$text", text.getOrNull(SemanticsProperties.ContentDescription).isNullOrEmpty())
    }

    @Test
    fun accessibilityHiddenHidesWhatTheViewHolds() {
        render("""{"type": "VStack", "id": 1, "properties": {"accessibilityHidden": true, "accessibilityIdentifier": "box"}, "children": [
            {"type": "Text", "id": 2, "properties": {"text": "Decoration"}}]}""")
        // In the merged tree, as in the one Android gives a screen reader; the unmerged one still lists it.
        rule.onNode(hasText("Decoration")).assertDoesNotExist()
        assertTrue(rule.onNode(hasTestTag("box")).fetchSemanticsNode().config.contains(SemanticsProperties.HideFromAccessibility))
        rule.runOnIdle { ActionUIModel.setElementProperty(window, 1, "accessibilityHidden", false) }
        rule.waitForIdle()
        rule.onNode(hasText("Decoration")).assertExists()
    }
}
