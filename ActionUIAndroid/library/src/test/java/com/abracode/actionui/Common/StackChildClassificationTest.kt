package com.abracode.actionui.Common

import kotlinx.serialization.json.Json
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Unit tests for [stackChildDataFor] - how a stack classifies a child's flex on the
 * MAIN axis (fill) and the CROSS axis (crossFill). The load-bearing case: a TextField
 * is greedy on the WIDTH axis only (like SwiftUI), so it fills an HStack's main axis
 * but must NOT fill a VStack's vertical main axis (it filled it before, ballooning the
 * field) - in a VStack it fills the cross axis (width) instead and hugs its height.
 */
class StackChildClassificationTest {

    private val json: Json = ActionUIJson

    private fun element(text: String): ActionUIElement =
        json.decodeFromString(ActionUIElement.serializer(), text)

    @Test
    fun `TextField in a VStack does not fill the vertical main axis, fills width`() {
        val v = stackChildDataFor(element("""{"type":"TextField"}"""), horizontal = false)
        assertFalse("a TextField must not fill a VStack's vertical main axis", v.fill)
        assertTrue("a TextField fills the VStack width (cross axis)", v.crossFill)
    }

    @Test
    fun `TextField in an HStack fills the main axis (width), not the cross axis`() {
        val h = stackChildDataFor(element("""{"type":"TextField"}"""), horizontal = true)
        assertTrue("a TextField fills an HStack's main (width) axis", h.fill)
        assertFalse(h.crossFill)
    }

    @Test
    fun `SecureField behaves like TextField (width-greedy only)`() {
        val v = stackChildDataFor(element("""{"type":"SecureField"}"""), horizontal = false)
        assertFalse(v.fill)
        assertTrue(v.crossFill)
    }

    @Test
    fun `TextEditor is greedy on the main axis in both orientations`() {
        assertTrue(stackChildDataFor(element("""{"type":"TextEditor"}"""), horizontal = true).fill)
        assertTrue(
            "a multi-line TextEditor fills a VStack's height too",
            stackChildDataFor(element("""{"type":"TextEditor"}"""), horizontal = false).fill,
        )
    }

    @Test
    fun `an explicit width frame governs the cross axis, suppressing crossFill`() {
        val v = stackChildDataFor(
            element("""{"type":"TextField","properties":{"frame":{"width":120}}}"""),
            horizontal = false,
        )
        assertFalse(v.fill)
        assertFalse("an explicit width frame governs the cross axis, so no crossFill", v.crossFill)
    }

    @Test
    fun `a plain Text is content-sized on both axes`() {
        val t = """{"type":"Text","properties":{"text":"hi"}}"""
        assertFalse(stackChildDataFor(element(t), horizontal = false).fill)
        assertFalse(stackChildDataFor(element(t), horizontal = false).crossFill)
        assertFalse(stackChildDataFor(element(t), horizontal = true).fill)
    }

    // Flexible views (expandsAlong), against SwiftUI on iOS (LayoutParity/expected-ios).

    @Test
    fun `a Color fills a stack's main axis either way`() {
        assertTrue(stackChildDataFor(element("""{"type":"Color"}"""), horizontal = true).fill)
        assertTrue(stackChildDataFor(element("""{"type":"Color"}"""), horizontal = false).fill)
    }

    @Test
    fun `a fixed frame along the axis is not flexible, a finite maximum caps it`() {
        val fixed = stackChildDataFor(element("""{"type":"Color","properties":{"frame":{"width":40}}}"""), horizontal = true)
        assertFalse(fixed.fill)
        val capped = stackChildDataFor(element("""{"type":"Color","properties":{"frame":{"maxWidth":300}}}"""), horizontal = true)
        assertTrue(capped.fill)
        assertTrue(capped.maxMainDp == 300f)
    }

    @Test
    fun `a stack holding a Color is flexible, one holding only capped children is not`() {
        val open = element("""{"type":"VStack","children":[{"type":"Color"}]}""")
        assertTrue(stackChildDataFor(open, horizontal = true).fill)
        val capped = element("""{"type":"VStack","children":[{"type":"Color","properties":{"frame":{"maxWidth":200}}}]}""")
        assertFalse("its capped child stops it at the cap", stackChildDataFor(capped, horizontal = true).fill)
    }

    @Test
    fun `a Spacer expands along its own stack, a Divider across it`() {
        val spacerInVStack = element("""{"type":"VStack","children":[{"type":"Spacer"}]}""")
        assertFalse("a VStack's Spacer is vertical", stackChildDataFor(spacerInVStack, horizontal = true).fill)
        val dividerInVStack = element("""{"type":"VStack","children":[{"type":"Divider"}]}""")
        assertTrue("a VStack's Divider is as wide as it is offered", stackChildDataFor(dividerInVStack, horizontal = true).fill)
        assertFalse("an HStack's Divider is a vertical line", stackChildDataFor(element("""{"type":"Divider"}"""), horizontal = true).fill)
    }

    @Test
    fun `a text, a spinner and an image that is not resizable keep their size`() {
        assertFalse(stackChildDataFor(element("""{"type":"Text","properties":{"text":"A"}}"""), horizontal = true).fill)
        assertFalse(stackChildDataFor(element("""{"type":"ProgressView"}"""), horizontal = true).fill)
        assertTrue(stackChildDataFor(element("""{"type":"ProgressView","properties":{"value":0.5}}"""), horizontal = true).fill)
        assertFalse(stackChildDataFor(element("""{"type":"Image","properties":{"systemName":"star"}}"""), horizontal = true).fill)
        assertTrue(stackChildDataFor(element("""{"type":"Image","properties":{"systemName":"star","resizable":true}}"""), horizontal = true).fill)
    }

    @Test
    fun `a bar gauge fills an HStack, a circular one keeps its size`() {
        assertTrue(stackChildDataFor(element("""{"type":"Gauge","properties":{"value":0.5}}"""), horizontal = true).fill)
        assertFalse(stackChildDataFor(element("""{"type":"Gauge","properties":{"value":0.5,"style":"accessoryCircular"}}"""), horizontal = true).fill)
        assertFalse(stackChildDataFor(element("""{"type":"Gauge","properties":{"value":0.5,"style":"accessoryCircularCapacity"}}"""), horizontal = true).fill)
    }

    @Test
    fun `a Spacer is at least its minLength long, 8 when not given`() {
        val plain = stackChildDataFor(element("""{"type":"Spacer"}"""), horizontal = true)
        assertTrue(plain.isSpacer && plain.fill && plain.minMainDp == 8f)
        val given = stackChildDataFor(element("""{"type":"Spacer","properties":{"minLength":0}}"""), horizontal = true)
        assertTrue(given.minMainDp == 0f)
        // Not finite (1e300 is infinite as a Float), negative or a string: ignored, as on Apple.
        for (value in listOf("1e300", "\"Infinity\"", "\"NaN\"", "-4", "\"20\"")) {
            val ignored = stackChildDataFor(element("""{"type":"Spacer","properties":{"minLength":$value}}"""), horizontal = true)
            assertTrue(value, ignored.minMainDp == 8f)
        }
    }
}
