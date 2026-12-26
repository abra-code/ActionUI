package com.abracode.actionui.Common

import com.abracode.actionui.Helpers.gridCellFill
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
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

    @Test
    fun `a Text, Button, Label or Link can wrap in an HStack, not in a VStack or with a size along the row`() {
        for (type in listOf("Text", "Button", "Label", "Link")) {
            assertTrue(type, stackChildDataFor(element("""{"type":"$type"}"""), horizontal = true).compressible)
            assertFalse(type, stackChildDataFor(element("""{"type":"$type"}"""), horizontal = false).compressible)
        }
        // A minimum alone keeps it compressible (no narrower than the minimum).
        assertTrue(stackChildDataFor(element("""{"type":"Text","properties":{"frame":{"minWidth":80}}}"""), horizontal = true).compressible)
        for (frame in listOf("""{"width":80}""", """{"maxWidth":80}""", """{"maxWidth":"infinity"}""")) {
            assertFalse(frame, stackChildDataFor(element("""{"type":"Text","properties":{"frame":$frame}}"""), horizontal = true).compressible)
        }
        assertFalse(stackChildDataFor(element("""{"type":"Text","properties":{"weight":1}}"""), horizontal = true).compressible)
        assertFalse(stackChildDataFor(element("""{"type":"Image"}"""), horizontal = true).compressible)
    }

    // Flexible views (expandsAlong), against SwiftUI on iOS (LayoutParity/expected-ios).

    @Test
    fun `a Color fills a stack's main axis either way`() {
        assertTrue(stackChildDataFor(element("""{"type":"Color"}"""), horizontal = true).fill)
        assertTrue(stackChildDataFor(element("""{"type":"Color"}"""), horizontal = false).fill)
    }

    @Test
    fun `a lazy stack fills across its axis and not along it, whatever its children`() {
        val column = element("""{"type":"LazyVStack","children":[{"type":"Color"}]}""")
        assertFalse("a LazyVStack is as tall as its content", stackChildDataFor(column, horizontal = false).fill)
        assertTrue("a LazyVStack fills a row's width", stackChildDataFor(column, horizontal = true).fill)
        val row = element("""{"type":"LazyHStack","children":[{"type":"Color"}]}""")
        assertFalse("a LazyHStack is as wide as its content", stackChildDataFor(row, horizontal = true).fill)
        assertTrue("a LazyHStack fills a column's height", stackChildDataFor(row, horizontal = false).fill)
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
    fun `a stack holding a Color is flexible, one holding only capped children up to their caps`() {
        val open = element("""{"type":"VStack","children":[{"type":"Color"}]}""")
        assertTrue(stackChildDataFor(open, horizontal = true).fill)
        assertTrue(stackChildDataFor(open, horizontal = true).maxMainDp == null)
        // iOS: two such VStacks share a 300-wide HStack 150 and 150 (fixture hstack-capped-stacks-share).
        val capped = element("""{"type":"VStack","children":[{"type":"Color","properties":{"frame":{"maxWidth":200}}}]}""")
        val data = stackChildDataFor(capped, horizontal = true)
        assertTrue("flexible up to its child's cap", data.fill && data.maxMainDp == 200f)
    }

    @Test
    fun `a stack's cap along its axis adds its children's caps and gaps, across it takes the largest`() {
        val row = element("""{"type":"HStack","properties":{"spacing":10},"children":[
            {"type":"Color","properties":{"frame":{"maxWidth":50}}},{"type":"Color","properties":{"frame":{"maxWidth":70}}}]}""")
        assertTrue(stackCap(row, horizontal = true) == 130f)
        val unspaced = element("""{"type":"HStack","children":[
            {"type":"Color","properties":{"frame":{"maxWidth":50}}},{"type":"Color","properties":{"frame":{"width":20}}}]}""")
        assertTrue("SwiftUI's default spacing between them", stackCap(unspaced, horizontal = true) == 78f)
        val column = element("""{"type":"VStack","children":[
            {"type":"Color","properties":{"frame":{"maxWidth":50}}},{"type":"Color","properties":{"frame":{"maxWidth":70}}}]}""")
        assertTrue(stackCap(column, horizontal = true) == 70f)
        // A Table takes all the room it is offered, as a List: the stack has no cap.
        val withTable = element("""{"type":"HStack","properties":{"spacing":10},"children":[
            {"type":"Color","properties":{"frame":{"maxWidth":50}}},{"type":"Table"},{"type":"Color","properties":{"frame":{"maxWidth":70}}}]}""")
        assertTrue(stackCap(withTable, horizontal = true) == null)
    }

    @Test
    fun `a stack with a child the tree cannot size has no cap`() {
        val withText = element("""{"type":"HStack","children":[
            {"type":"Color","properties":{"frame":{"maxWidth":50}}},{"type":"Text","properties":{"text":"A"}}]}""")
        assertTrue(stackCap(withText, horizontal = true) == null)
        val ideal = element("""{"type":"HStack","children":[
            {"type":"Color","properties":{"frame":{"minWidth":38,"idealWidth":51,"maxWidth":51}}}]}""")
        assertTrue("ideal sizes are measured, not capped", stackCap(ideal, horizontal = true) == null)
        val templated = element("""{"type":"HStack","template":{"type":"Color","properties":{"frame":{"maxWidth":50}}},"children":[
            {"type":"Color","properties":{"frame":{"maxWidth":50}}}]}""")
        assertTrue("a template's rows replace the children", stackCap(templated, horizontal = true) == null)
    }

    @Test
    fun `a stack's own padding is part of its cap and of its minimum`() {
        // SwiftUI: LayoutParity's vstack-padded-capped-stack-leaves-room.
        val padded = element("""{"type":"VStack","properties":{"padding":10},"children":[
            {"type":"Color","properties":{"frame":{"minHeight":30,"maxHeight":500}}}]}""")
        val data = stackChildDataFor(padded, horizontal = false)
        assertTrue(data.fill && data.minMainDp == 50f && data.maxMainDp == 520f)
        val oneSide = element("""{"type":"HStack","properties":{"padding":{"leading":7}},"children":[
            {"type":"Color","properties":{"frame":{"maxWidth":50}}}]}""")
        assertTrue(stackCap(oneSide, horizontal = true) == 57f)
    }

    @Test
    fun `a stack given no spacing puts no gap next to a Spacer in its cap`() {
        // macOS: HStack { Color.frame(maxWidth: 50); Spacer().frame(maxWidth: 30) } is 80 wide at most.
        val row = element("""{"type":"HStack","children":[
            {"type":"Color","properties":{"frame":{"maxWidth":50}}},{"type":"Spacer","properties":{"frame":{"maxWidth":30}}}]}""")
        assertTrue(stackCap(row, horizontal = true) == 80f)
        val spaced = element("""{"type":"HStack","properties":{"spacing":4},"children":[
            {"type":"Color","properties":{"frame":{"maxWidth":50}}},{"type":"Spacer","properties":{"frame":{"width":20}}}]}""")
        assertTrue("a given spacing applies next to a Spacer too", stackCap(spaced, horizontal = true) == 74f)
    }

    @Test
    fun `a capped stack is no smaller than its children's minimums`() {
        // macOS: a VStack holding a Color framed 200 to 250 takes 200 of a 300-wide HStack beside a Color.
        val column = element("""{"type":"VStack","children":[{"type":"Color","properties":{"frame":{"minWidth":200,"maxWidth":250}}}]}""")
        val data = stackChildDataFor(column, horizontal = true)
        assertTrue(data.fill && data.minMainDp == 200f && data.maxMainDp == 250f)
        val row = element("""{"type":"HStack","properties":{"spacing":10},"children":[
            {"type":"Color","properties":{"frame":{"minWidth":30,"maxWidth":50}}},{"type":"Color","properties":{"frame":{"width":20}}}]}""")
        assertTrue(stackRange(row, horizontal = true) == (60f to 80f))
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

    // Measured on iOS and macOS: hstack-group-spacer-min-length, vstack-group-spacer-min-length.
    @Test
    fun `a Group's copy of a Spacer keeps the Spacer's minLength`() {
        fun groupCopy(spacer: String) = com.abracode.actionui.Views.stackSlots(
            listOf(element("""{"type":"Group","children":[$spacer]}"""))
        ).single()
        for (horizontal in listOf(true, false)) {
            val plain = stackChildDataFor(groupCopy("""{"type":"Spacer"}"""), horizontal)
            assertTrue("horizontal $horizontal", plain.isSpacer && plain.fill && plain.minMainDp == 8f)
        }
        assertTrue(stackChildDataFor(groupCopy("""{"type":"Spacer","properties":{"minLength":20}}"""), horizontal = true).minMainDp == 20f)
        assertTrue(stackChildDataFor(groupCopy("""{"type":"Spacer","properties":{"minLength":0}}"""), horizontal = true).minMainDp == 0f)
        // A fixed length along the stack keeps it that long, the Group's frame or the Spacer's own.
        val framedGroup = com.abracode.actionui.Views.stackSlots(
            listOf(element("""{"type":"Group","properties":{"frame":{"width":50}},"children":[{"type":"Spacer"}]}"""))
        ).single()
        val framedSpacer = element("""{"type":"Spacer","properties":{"frame":{"width":50}}}""")
        for (framed in listOf(framedGroup, framedSpacer)) {
            val data = stackChildDataFor(framed, horizontal = true)
            assertTrue(framed.type, !data.fill && data.fixedMainDp == 50f && data.isSpacer)
        }
        // A Group around a framed Spacer: the Spacer's frame sizes it when measured, so it does not fill either.
        val groupOfFramedSpacer = stackChildDataFor(groupCopy("""{"type":"Spacer","properties":{"frame":{"width":50}}}"""), horizontal = true)
        assertTrue(!groupOfFramedSpacer.fill && groupOfFramedSpacer.isSpacer)
    }

    // A GroupBox is a VStack inside its card's 16 inset (iOS: a Color capped at 100 in one, beside a
    // Color in a 300-wide HStack, is 100 wide at 16, the box 132; fixture groupbox-capped-hstack).
    @Test
    fun `a GroupBox's range is its content's plus its inset`() {
        val box = element("""{"type":"GroupBox","children":[{"type":"Color","properties":{"frame":{"maxWidth":100}}}]}""")
        val data = stackChildDataFor(box, horizontal = true)
        assertTrue(data.fill && data.maxMainDp == 132f && data.minMainDp == 32f)
        val titled = element("""{"type":"GroupBox","properties":{"title":"T"},"children":[{"type":"Color","properties":{"frame":{"maxHeight":40}}}]}""")
        assertTrue("its title's height is not in the tree", stackRange(titled, horizontal = false) == null)
    }

    // iOS: a GroupBox with a title takes the width it is offered, also past its content's cap (it shares
    // a 300-wide HStack with a Color 150 and 150; fixtures groupbox-titled-*-in-hstack); one without a
    // title hugs its content (groupbox-untitled-in-hstack). A null title is no title.
    @Test
    fun `a titled GroupBox fills its width, an untitled one hugs its content`() {
        val fixed = """[{"type":"Color","properties":{"frame":{"width":50,"height":20}}}]"""
        val titled = element("""{"type":"GroupBox","properties":{"title":"T"},"children":$fixed}""")
        assertTrue(expandsAlong(titled, horizontal = true, stackHorizontal = true))
        assertFalse(expandsAlong(titled, horizontal = false, stackHorizontal = false))
        val capped = element("""{"type":"GroupBox","properties":{"title":"T"},"children":[{"type":"Color","properties":{"frame":{"maxWidth":100}}}]}""")
        assertTrue("no cap across", stackRange(capped, horizontal = true) == null)
        val untitled = element("""{"type":"GroupBox","children":$fixed}""")
        assertFalse(expandsAlong(untitled, horizontal = true, stackHorizontal = true))
        val nullTitle = element("""{"type":"GroupBox","properties":{"title":null},"children":$fixed}""")
        assertFalse(expandsAlong(nullTitle, horizontal = true, stackHorizontal = true))
    }

    // A Section with no header in a stack is a Group there (Views/Group.kt, stackSlots): a Spacer in it is
    // the HStack's own, so the HStack takes the width and not a VStack's height. A null header is no header.
    @Test
    fun `an HStack holding a Section with no header is as flexible as one holding a Group`() {
        for (section in listOf("""{"type":"Section"""", """{"type":"Section","properties":{"header":null}""")) {
            val hstack = element("""{"type":"HStack","children":[$section,"children":[{"type":"Spacer"}]}]}""")
            assertTrue(expandsAlong(hstack, horizontal = true, stackHorizontal = false))
            assertFalse(expandsAlong(hstack, horizontal = false, stackHorizontal = false))
        }
        val headed = element("""{"type":"HStack","children":[{"type":"Section","properties":{"header":"H"},"children":[{"type":"Spacer"}]}]}""")
        assertFalse(expandsAlong(headed, horizontal = true, stackHorizontal = false))
    }

    // iOS: a titled GroupBox is never narrower than its content and inset (groupbox-titled-min-width: content
    // 150 wide gives 182 of a 200-wide row); its widest sized child counts, a fixed width, a minimum or a stack's.
    @Test
    fun `a titled GroupBox is at least its content and inset wide in an HStack`() {
        fun data(children: String, title: String? = "T") = stackChildDataFor(element(
            """{"type":"GroupBox","properties":{"title":${title?.let { "\"$it\"" } ?: "null"}},"children":$children}"""), horizontal = true)
        val fixed = """[{"type":"Color","properties":{"frame":{"width":150,"height":20}}},""" +
            """{"type":"Color","properties":{"frame":{"minWidth":60,"maxWidth":200}}}]"""
        assertEquals(182f, data(fixed).minMainDp!!, 0.01f)
        val stack = """[{"type":"HStack","properties":{"spacing":0},"children":[""" +
            """{"type":"Color","properties":{"frame":{"width":40}}},{"type":"Color","properties":{"frame":{"minWidth":30,"maxWidth":90}}}]}]"""
        assertEquals(102f, data(stack).minMainDp!!, 0.01f)
        assertNull("text gives no width", data("""[{"type":"Text","properties":{"text":"x"}}]""").minMainDp)
        assertNull("along a VStack", stackChildDataFor(element(
            """{"type":"GroupBox","properties":{"title":"T"},"children":$fixed}"""), horizontal = false).minMainDp?.takeIf { it > 0f })
    }

    // SwiftUI's frame answers for the box (measured on macOS: framed maxWidth 100 it is 100 at any offer, framed
    // minWidth 50 it is 50 offered nothing); its padding is inside its frame and adds to it; a nested titled box
    // is its own minimum; a template's rows replace the children.
    @Test
    fun `a titled GroupBox minimum follows its frame, padding, nesting and template`() {
        val content = """[{"type":"Color","properties":{"frame":{"width":150,"height":20}}}]"""
        fun data(props: String, children: String = content, extra: String = "") = stackChildDataFor(element(
            """{"type":"GroupBox","properties":{"title":"T"$props},"children":$children$extra}"""), horizontal = true)
        assertEquals(100f, data(""","frame":{"maxWidth":100}""").minMainDp!!, 0.01f)
        assertEquals(182f, data(""","frame":{"maxWidth":300}""").minMainDp!!, 0.01f)
        assertEquals(182f, data(""","frame":{"maxWidth":"infinity"}""").minMainDp!!, 0.01f)
        assertEquals(50f, data(""","frame":{"minWidth":50}""").minMainDp!!, 0.01f)
        assertEquals(202f, data(""","padding":10""").minMainDp!!, 0.01f)
        val nested = """[{"type":"GroupBox","properties":{"title":"Inner"},"children":$content}]"""
        assertEquals(214f, data("", nested).minMainDp!!, 0.01f)
        assertNull("template", data("", content, ""","template":{"type":"Text","properties":{"text":"x"}}""").minMainDp)
    }

    // With a safeAreaInset the element is its content (with its frame) plus the spacing and the inset
    // along the inset's edge (iOS: a Color capped at 100 with a 40 bar below takes 148 of a 400 VStack;
    // fixture safearea-capped-content), and the larger of the two across it.
    @Test
    fun `a safeAreaInset adds the spacing and the bar along its edge, the larger across`() {
        val capped = element("""{"type":"Color","properties":{"frame":{"maxHeight":100}},"safeAreaInset":{"type":"Color","properties":{"frame":{"height":40}}}}""")
        val down = stackChildDataFor(capped, horizontal = false)
        assertTrue(down.fill && down.maxMainDp == 148f && down.minMainDp == 48f)
        val fixed = element("""{"type":"Color","properties":{"frame":{"width":60,"height":50}},"safeAreaInset":{"type":"Color","properties":{"frame":{"width":80,"height":20},"safeAreaSpacing":0}}}""")
        assertTrue(stackChildDataFor(fixed, horizontal = false).let { !it.fill && it.fixedMainDp == 70f })
        assertTrue("across a bottom inset: the larger", stackChildDataFor(fixed, horizontal = true).let { !it.fill && it.fixedMainDp == 80f })
        val greedyBar = element("""{"type":"Color","properties":{"frame":{"width":60,"height":50}},"safeAreaInset":{"type":"Color"}}""")
        assertTrue("a filling bar makes the whole fill, with no cap", stackChildDataFor(greedyBar, horizontal = false).let { it.fill && it.maxMainDp == null })
    }

    // A lazy grid across its tracks is shared first, unless a frame maximum along the stack makes it
    // flexible (measured on macOS: framed maxWidth infinity or 300 between two capped Colors, it takes
    // the room they leave; framed minWidth 100, a third, as unframed).
    @Test
    fun `a lazy grid is shared first unless its frame has a maximum along the stack`() {
        val grid = """{"type":"LazyVGrid","properties":{"columns":[{"flexible":true}]%s}}"""
        assertTrue(stackChildDataFor(element(grid.format("")), horizontal = true).let { it.fill && it.sharedFirst })
        assertTrue(stackChildDataFor(element(grid.format(""","frame":{"minWidth":100}""")), horizontal = true).sharedFirst)
        assertFalse(stackChildDataFor(element(grid.format(""","frame":{"maxWidth":"infinity"}""")), horizontal = true).sharedFirst)
        assertFalse(stackChildDataFor(element(grid.format(""","frame":{"maxWidth":300}""")), horizontal = true).sharedFirst)
        assertFalse("a LazyVGrid does not fill a VStack", stackChildDataFor(element(grid.format("")), horizontal = false).sharedFirst)
        val hgrid = element("""{"type":"LazyHGrid","properties":{"rows":[{"flexible":true}],"frame":{"maxHeight":"infinity"}}}""")
        assertFalse(stackChildDataFor(hgrid, horizontal = false).sharedFirst)
    }

    // Outside a stack a Divider is a horizontal line, as SwiftUI's: it fills its width only, so a frame or a
    // grid row centers it. In a lazy grid it takes the grid's axis, as the grid tells it (LocalStackAxis).
    @Test
    fun `a Divider outside a stack fills its width only, in a lazy grid across the grid's axis`() {
        val divider = element("""{"type":"Divider"}""")
        assertTrue(expandsAlong(divider, horizontal = true, stackHorizontal = null))
        assertFalse(expandsAlong(divider, horizontal = false, stackHorizontal = null))
        gridCellFill(divider, vertical = true).let { assertTrue(it.across && !it.along) }
        gridCellFill(divider, vertical = false).let { assertTrue(it.across && !it.along) }
    }

    @Test
    fun `a stack takes no default spacing on an edge where a Spacer is, along its own axis`() {
        fun edges(text: String, horizontal: Boolean = true) =
            stackChildDataFor(element(text), horizontal).let { it.noSpacingBefore to it.noSpacingAfter }
        val spacerStack = """{"type":"HStack","children":[{"type":"Spacer"},{"type":"Group","children":[{"type":"Spacer"}]}]}"""
        assertEquals("an HStack of Spacers in an HStack", true to true, edges(spacerStack))
        assertFalse("an HStack of Spacers shares the room as any flexible view (measured on macOS)",
            stackChildDataFor(element(spacerStack), horizontal = true).isSpacer)
        assertEquals("an HStack of Spacers in a VStack", false to false, edges(spacerStack, horizontal = false))
        assertEquals("a VStack of a Spacer in an HStack (measured: it gets spacing)", false to false,
            edges("""{"type":"VStack","children":[{"type":"Spacer"}]}"""))
        assertEquals("a Spacer first (measured: none before, the default after)", true to false,
            edges("""{"type":"HStack","children":[{"type":"Spacer"},{"type":"Color"}]}"""))
        assertEquals("a Spacer last (measured: the default before, none after)", false to true,
            edges("""{"type":"HStack","children":[{"type":"Color"},{"type":"Spacer"}]}"""))
        assertEquals("a Spacer first in a nested HStack", true to false,
            edges("""{"type":"HStack","children":[{"type":"HStack","children":[{"type":"Spacer"},{"type":"Color"}]},{"type":"Color"}]}"""))
        assertEquals("an empty stack", false to false, edges("""{"type":"HStack","children":[]}"""))
        assertEquals("padding hides the edge (measured: hstack-padded-nested-spacer-edge)", false to false,
            edges("""{"type":"HStack","properties":{"padding":4},"children":[{"type":"Spacer"},{"type":"Color"}]}"""))
        assertEquals("a frame hides the edge (measured: hstack-framed-nested-spacer-edge)", false to false,
            edges("""{"type":"HStack","properties":{"frame":{"width":28}},"children":[{"type":"Spacer"},{"type":"Color"}]}"""))
        assertEquals("a background does not (measured: hstack-background-nested-spacer-edge)", true to false,
            edges("""{"type":"HStack","properties":{"background":"#FFFF00"},"children":[{"type":"Spacer"},{"type":"Color"}]}"""))
        assertEquals("a Spacer with a frame still counts (measured on macOS)", true to true,
            edges("""{"type":"Spacer","properties":{"frame":{"width":20}}}"""))
        val paddedGroupCopy = com.abracode.actionui.Views.stackSlots(listOf(element(
            """{"type":"Group","properties":{"padding":4},"children":[{"type":"HStack","children":[{"type":"Spacer"},{"type":"Color"}]}]}"""
        ))).single()
        assertEquals("a padded Group around the nested stack", false to false,
            stackChildDataFor(paddedGroupCopy, horizontal = true).let { it.noSpacingBefore to it.noSpacingAfter })
        val groupCopy = com.abracode.actionui.Views.stackSlots(listOf(element("""{"type":"Group","children":[{"type":"Spacer"}]}"""))).single()
        stackChildDataFor(groupCopy, horizontal = true).let {
            assertEquals("a Group's copy of a Spacer", true to true, it.noSpacingBefore to it.noSpacingAfter)
            assertTrue("a Group's copy of a Spacer is offered room last, as a Spacer (measured on macOS)", it.isSpacer)
        }
    }
}
