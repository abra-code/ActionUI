package com.abracode.actionui.Common

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Unit tests for [distributeMainAxis] - the pure core of the custom stack layout
 * that reproduces SwiftUI's HStack/VStack distribution. Each case encodes a
 * SwiftUI expectation; the layout probe (2026-06-24) confirmed Apple is the
 * reference and Compose's `Row` diverged on sibling reservation, which these
 * pin so the custom layout cannot regress it.
 *
 * Sizing shorthands for readability:
 */
class StackDistributionTest {

    private fun rigid(size: Int) = StackChildSizing.of(size, size, size)               // fixed width:N / content
    private fun content(min: Int, ideal: Int) = StackChildSizing.of(min, ideal, ideal)  // a Text: shrinks to min, no growth past content
    private fun greedy(min: Int = 0) = StackChildSizing.of(min, min, UNBOUNDED)          // TextField / maxWidth:infinity / Spacer
    private fun capped(min: Int, max: Int) = StackChildSizing.of(min, min, max)          // maxWidth:N

    // --- THE bug fix: a greedy child must NOT starve an inflexible sibling ---

    @Test
    fun `greedy field reserves space for a compact picker sibling`() {
        // [TextField(greedy), Picker(content 50)] in 300: the picker (flex 0) is
        // sized first to 50, the field takes the remaining 250 - NOT 300/0 (the
        // Compose Row starvation the probe caught on Android).
        val out = distributeMainAxis(listOf(greedy(), rigid(50)), available = 300, totalSpacing = 0)
        assertEquals(250, out[0])
        assertEquals(50, out[1])
    }

    @Test
    fun `order does not matter - picker first or field first reserves the same`() {
        val fieldFirst = distributeMainAxis(listOf(greedy(), rigid(50)), 300, 0)
        val pickerFirst = distributeMainAxis(listOf(rigid(50), greedy()), 300, 0)
        assertEquals(250, fieldFirst[0]); assertEquals(50, fieldFirst[1])
        assertEquals(50, pickerFirst[0]); assertEquals(250, pickerFirst[1])
    }

    // --- The probe cases B/C/D (which already matched) stay correct ---

    @Test
    fun `two maxWidth-infinity children split equally (probe C)`() {
        val out = distributeMainAxis(listOf(greedy(), greedy()), available = 300, totalSpacing = 0)
        assertEquals(150, out[0])
        assertEquals(150, out[1])
    }

    @Test
    fun `fixed width plus a flexible child - fixed takes its size, flex takes the rest (probe D)`() {
        val out = distributeMainAxis(listOf(rigid(90), greedy()), available = 300, totalSpacing = 0)
        assertEquals(90, out[0])
        assertEquals(210, out[1])
    }

    @Test
    fun `a finite maxWidth grows to its cap but no further (probe B grow-to-cap)`() {
        // capped(100, 260) next to a greedy sibling in plenty of space: it grows
        // to its 260 cap; the greedy child takes the rest.
        val out = distributeMainAxis(listOf(capped(100, 260), greedy()), available = 600, totalSpacing = 0)
        assertEquals(260, out[0])
        assertEquals(340, out[1])
    }

    @Test
    fun `three greedy children split into thirds with the rounding remainder on the last`() {
        val out = distributeMainAxis(listOf(greedy(), greedy(), greedy()), available = 301, totalSpacing = 0)
        // 301/3 = 100 (trunc) to the first two; the last gets the remaining 101.
        assertEquals(100, out[0])
        assertEquals(100, out[1])
        assertEquals(101, out[2])
        assertEquals(301, out.sum())
    }

    // --- Reservation with several inflexible children ---

    @Test
    fun `multiple rigid children are all reserved before the flexible one`() {
        // [width 90, content(50..120), TextField] in 400.
        val out = distributeMainAxis(listOf(rigid(90), content(50, 120), greedy()), available = 400, totalSpacing = 0)
        assertEquals(90, out[0])
        // content child: proposal (400-90)/2 = 155 >= its 120 ideal, so it takes 120.
        assertEquals(120, out[1])
        assertEquals(190, out[2])
        assertEquals(400, out.sum())
    }

    @Test
    fun `a content child squeezed below its ideal wraps to the proposal, not its content`() {
        // [content(50..200), TextField] in 300: content proposed 150 (< its 200
        // ideal) wraps to 150; the field takes 150. Matches SwiftUI proposing
        // remaining/count even to a less-flexible child.
        val out = distributeMainAxis(listOf(content(50, 200), greedy()), available = 300, totalSpacing = 0)
        assertEquals(150, out[0])
        assertEquals(150, out[1])
    }

    // --- Spacing, overflow, and degenerate inputs ---

    @Test
    fun `spacing is removed from the pool before distribution`() {
        // [greedy, greedy] in 300 with 20 total spacing -> 280 split 140/140.
        val out = distributeMainAxis(listOf(greedy(), greedy()), available = 300, totalSpacing = 20)
        assertEquals(140, out[0])
        assertEquals(140, out[1])
    }

    @Test
    fun `children overflow - each takes at least its minimum`() {
        // Two rigid 200s in 300: they can't shrink, so both take 200 (overflow),
        // as a tight Compose Row would also clamp.
        val out = distributeMainAxis(listOf(rigid(200), rigid(200)), available = 300, totalSpacing = 0)
        assertEquals(200, out[0])
        assertEquals(200, out[1])
    }

    @Test
    fun `a single greedy child takes everything`() {
        assertEquals(300, distributeMainAxis(listOf(greedy()), 300, 0)[0])
    }

    @Test
    fun `empty children returns empty`() {
        assertEquals(0, distributeMainAxis(emptyList(), 300, 0).size)
    }

    @Test
    fun `all rigid children keep their sizes regardless of extra space`() {
        val out = distributeMainAxis(listOf(rigid(40), rigid(60)), available = 500, totalSpacing = 0)
        assertEquals(40, out[0])
        assertEquals(60, out[1])
    }

    @Test
    fun `sizing coerces a stray inverted intrinsic instead of throwing`() {
        // ideal < min and max < ideal must not crash a layout pass.
        val s = StackChildSizing.of(min = 100, ideal = 40, max = 10)
        assertEquals(100, s.min)
        assertEquals(100, s.ideal)
        assertEquals(100, s.max)
        assertTrue(s.flexibility == 0L)
    }

    // stackGaps: a stack given no spacing puts none next to a Spacer (measured on macOS 27: red 40,
    // Spacer, blue 40 at its smallest is 80 wide, a Spacer at either end adds no spacing); a stack
    // given spacing keeps it everywhere, also 0.
    @Test
    fun defaultSpacingIsNoneNextToASpacer() {
        val gaps = stackGaps(booleanArrayOf(false, false, true, false), spacing = 8, isDefaultSpacing = true)
        assertTrue(gaps.contentEquals(intArrayOf(8, 0, 0)))
    }

    @Test
    fun spacersAtTheEndsAndSideBySideTakeNoSpacing() {
        val gaps = stackGaps(booleanArrayOf(true, false, true, true, false), spacing = 8, isDefaultSpacing = true)
        assertTrue(gaps.contentEquals(intArrayOf(0, 0, 0, 0)))
    }

    @Test
    fun givenSpacingIsKeptNextToASpacer() {
        val gaps = stackGaps(booleanArrayOf(false, true, false), spacing = 12, isDefaultSpacing = false)
        assertTrue(gaps.contentEquals(intArrayOf(12, 12)))
    }

    @Test
    fun oneChildHasNoGaps() {
        assertEquals(0, stackGaps(booleanArrayOf(true), spacing = 8, isDefaultSpacing = true).size)
        assertEquals(0, stackGaps(booleanArrayOf(), spacing = 8, isDefaultSpacing = true).size)
    }

    // By edges: a nested stack whose first view is a Spacer takes no spacing before it, the default after it.
    @Test
    fun noSpacingOnlyOnASpacersEdge() {
        val gaps = stackGaps(
            noneBefore = booleanArrayOf(false, true, false), noneAfter = booleanArrayOf(false, false, false),
            spacing = 8, isDefaultSpacing = true,
        )
        assertTrue(gaps.contentEquals(intArrayOf(0, 8)))
        val given = stackGaps(booleanArrayOf(false, true, false), booleanArrayOf(false, false, false), spacing = 8, isDefaultSpacing = false)
        assertTrue(given.contentEquals(intArrayOf(8, 8)))
    }

    // Spacers come last (SwiftUI's lowest layout priority; fixture hstack-spacer-yields on iOS):
    // beside a filling child a Spacer gets only its minimum.
    @Test
    fun aSpacerBesideAFillingChildGetsItsMinimum() {
        val sizes = distributeMainAxis(
            listOf(
                StackChildSizing.of(50, 50, 50),
                StackChildSizing.of(8, 8, UNBOUNDED),
                StackChildSizing.of(0, 0, UNBOUNDED),
            ),
            available = 300, totalSpacing = 0, spacers = booleanArrayOf(false, true, false),
        )
        assertTrue(sizes.contentEquals(intArrayOf(50, 8, 242)))
    }

    @Test
    fun spacersShareWhatTheOthersLeave() {
        val sizes = distributeMainAxis(
            listOf(StackChildSizing.of(8, 8, UNBOUNDED), StackChildSizing.of(40, 40, 40), StackChildSizing.of(8, 8, UNBOUNDED)),
            available = 200, totalSpacing = 0, spacers = booleanArrayOf(true, false, true),
        )
        assertTrue(sizes.contentEquals(intArrayOf(80, 40, 80)))
    }

    // A lazy grid is offered its share before the other flexible children (fixture
    // lazyvgrid-in-hstack-between-capped on iOS: between two Colors capped at 50 it takes a third).
    @Test
    fun aSharedFirstChildTakesItsShareBeforeCappedSiblings() {
        val sizes = distributeMainAxis(
            listOf(
                StackChildSizing.of(0, 0, 50),
                StackChildSizing.of(0, 0, UNBOUNDED, sharedFirst = true),
                StackChildSizing.of(0, 0, 50),
            ),
            available = 400, totalSpacing = 16,
        )
        assertTrue(sizes.contentEquals(intArrayOf(50, 128, 50)))
    }

    // A child that takes less than its share (a nested stack whose children leave room) leaves the
    // rest to the children offered room after it.
    @Test
    fun whatAChildLeavesGoesToTheChildrenAfterIt() {
        val offered = mutableListOf<Pair<Int, Int>>()
        val sizes = distributeMainAxis(
            listOf(StackChildSizing.of(0, 0, UNBOUNDED, sharedFirst = true), StackChildSizing.of(0, 0, UNBOUNDED)),
            available = 400, totalSpacing = 0,
        ) { index, share ->
            offered.add(index to share)
            if (index == 0) 100 else share
        }
        assertTrue(offered == listOf(0 to 200, 1 to 300))
        assertTrue(sizes.contentEquals(intArrayOf(100, 300)))
    }

    // A shared-first child ties with rigid ones, in input order (fixtures lazyvgrid-in-hstack-before-fixed
    // and -after-fixed on iOS): before a Color fixed at 300 it takes half and the row overflows; after
    // it, what the Color leaves.
    @Test
    fun aSharedFirstChildTiesWithRigidOnesInOrder() {
        val before = distributeMainAxis(
            listOf(StackChildSizing.of(0, 0, UNBOUNDED, sharedFirst = true), StackChildSizing.of(300, 300, 300)),
            available = 400, totalSpacing = 8,
        )
        assertTrue(before.contentEquals(intArrayOf(196, 300)))
        val after = distributeMainAxis(
            listOf(StackChildSizing.of(300, 300, 300), StackChildSizing.of(0, 0, UNBOUNDED, sharedFirst = true)),
            available = 400, totalSpacing = 8,
        )
        assertTrue(after.contentEquals(intArrayOf(300, 92)))
    }
}
