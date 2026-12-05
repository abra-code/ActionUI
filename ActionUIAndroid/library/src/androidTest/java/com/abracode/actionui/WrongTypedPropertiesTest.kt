package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A property of the wrong JSON type (an object or an array where a string, number or boolean belongs) reads as
 * absent, as Apple's decoding ignores it, instead of stopping the renderer with "is not a JsonPrimitive".
 */
@RunWith(AndroidJUnit4::class)
class WrongTypedPropertiesTest {
    @get:Rule
    val rule = createComposeRule()

    private fun renders(element: String) {
        rule.setContent {
            Box(Modifier.size(300.dp, 300.dp)) {
                ActionUI.Render("""{"type": "VStack", "id": 1, "children": [
                    {"type": "Text", "id": 2, "properties": {"text": "Beside"}}, $element]}""", windowUUID = "wrong-typed")
            }
        }
        rule.waitForIdle()
        rule.onNodeWithText("Beside").assertExists()
    }

    // A Color element where a color string belongs (found while measuring a Text in a short frame).
    @Test fun aBackgroundGivenAnObject() = renders(
        """{"type": "Text", "id": 3, "properties": {"text": "x", "background": {"type": "Color", "id": 4, "properties": {"color": "red"}}}}""")
    @Test fun aFrameSideGivenAnObject() = renders("""{"type": "Text", "id": 3, "properties": {"text": "x", "frame": {"width": {}, "height": [4]}}}""")
    @Test fun aFrameMaximumGivenAnArray() = renders(
        """{"type": "Text", "id": 3, "properties": {"text": "x", "frame": {"minWidth": 10, "maxWidth": ["infinity"]}}}""")
    @Test fun aStacksSpacingAndAlignmentGivenObjects() = renders("""{"type": "HStack", "id": 3, "properties": {"spacing": {}, "alignment": []}, "children": [
        {"type": "VStack", "id": 4, "properties": {"spacing": [], "alignment": {}}, "children": [{"type": "Text", "id": 5, "properties": {"text": "x"}}]},
        {"type": "ZStack", "id": 6, "properties": {"alignment": {}}, "children": [{"type": "Text", "id": 7, "properties": {"text": "y"}}]}]}""")
    @Test fun aLazyStacksSpacingGivenAnObject() = renders("""{"type": "LazyVStack", "id": 3, "properties": {"spacing": {}, "alignment": []}, "children": [
        {"type": "Text", "id": 4, "properties": {"text": "x"}}]}""")
    @Test fun aTextFieldsValueGivenAnObject() = renders("""{"type": "TextField", "id": 3, "properties": {"title": "Name", "value": {"text": "x"}}}""")
    @Test fun aPaddingAndOpacityGivenObjects() = renders("""{"type": "Text", "id": 3, "properties": {"text": "x", "padding": {}, "opacity": [1], "hidden": {}}}""")
}
