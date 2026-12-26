package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.Density
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUIModel
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The padding of a `Lazy*` container along the axis it scrolls scrolls with its items, as on Apple, where the
 * ScrollView around the container scrolls it with its padding. The items were cut off at the padding.
 *
 * Each container is 100 along its axis with a padding of 20 there, and holds red items 40 long with no space between.
 */
@RunWith(AndroidJUnit4::class)
class LazyPaddingScrollsTest {
    @get:Rule
    val rule = createComposeRule()

    private val window = "lazy-padding-${System.nanoTime()}"

    private fun show(type: String, items: Int, anchor: String = "top", inScrollView: Boolean = true) {
        val horizontal = type.startsWith("LazyH")
        val padding = if (horizontal) """{ "leading": 20, "trailing": 20 }""" else """{ "top": 20, "bottom": 20 }"""
        val tracks = when (type) {
            "LazyHGrid" -> """"rows": [{ "fixed": 40 }],"""
            "LazyVGrid" -> """"columns": [{ "fixed": 40 }],"""
            else -> ""
        }
        val children = (0 until items).joinToString(",") {
            """{ "type": "Color", "id": ${100 + it}, "properties": { "color": "${if (it % 2 == 0) "#FF0000" else "#0000FF"}",
                 "frame": { "width": 40, "height": 40 } } }"""
        }
        val container = """{ "type": "$type", "id": 2, "properties": { $tracks "spacing": 0, "padding": $padding }, "children": [ $children ] }"""
        val content = if (!inScrollView) container else
            """{ "type": "ScrollView", "id": 3, "properties": { "axis": "${if (horizontal) "horizontal" else "vertical"}",
                 "frame": { "width": 100, "height": 100 } }, "content": $container }"""
        val json = """{ "type": "ScrollViewReader", "id": 1, "properties": { "anchor": "$anchor" }, "content": $content }"""
        rule.setContent {
            CompositionLocalProvider(LocalDensity provides Density(1f)) {
                Box(Modifier.testTag("root")) { ActionUI.Render(json, windowUUID = window) }
            }
        }
        rule.waitForIdle()
    }

    /** What is drawn along the axis, through the middle across it: "-20 R40 B40", with - for no item. */
    private fun shown(horizontal: Boolean): String {
        val map = rule.onNodeWithTag("root").captureToImage().toPixelMap()
        val across = { along: Int ->
            (0 until if (horizontal) map.height else map.width).map { if (horizontal) map[along, it] else map[it, along] }
        }
        val runs = mutableListOf<Pair<Char, Int>>()
        for (along in 0 until if (horizontal) map.width else map.height) {
            val line = across(along)
            val kind = when {
                line.any { it.red > 0.9f && it.green < 0.1f && it.blue < 0.1f } -> 'R'
                line.any { it.blue > 0.9f && it.green < 0.1f && it.red < 0.1f } -> 'B'
                else -> '-'
            }
            val last = runs.lastOrNull()
            if (last?.first == kind) runs[runs.size - 1] = kind to last.second + 1 else runs += kind to 1
        }
        return runs.joinToString(" ") { "${it.first}${it.second}" }
    }

    private fun startsAfterThePaddingAndGoesOnToTheEdge(type: String) {
        show(type, items = 6)
        // 20 of padding, then the items up to the viewport's edge; it ended at 80 before.
        assertEquals("-20 R40 B40", shown(type.startsWith("LazyH")))
    }

    @Test
    fun aLazyHStack() = startsAfterThePaddingAndGoesOnToTheEdge("LazyHStack")

    @Test
    fun aLazyVStack() = startsAfterThePaddingAndGoesOnToTheEdge("LazyVStack")

    @Test
    fun aLazyHGrid() = startsAfterThePaddingAndGoesOnToTheEdge("LazyHGrid")

    @Test
    fun aLazyVGrid() = startsAfterThePaddingAndGoesOnToTheEdge("LazyVGrid")

    @Test
    fun theLastItemStopsAtTheTrailingPadding() {
        show("LazyHStack", items = 6)
        repeat(4) {
            rule.onNodeWithTag("root").performTouchInput {
                down(Offset(95f, 50f)); moveTo(Offset(50f, 50f)); moveTo(Offset(2f, 50f)); up()
            }
            rule.waitForIdle()
        }
        assertEquals("R40 B40 -20", shown(horizontal = true))
    }

    private fun scrollTo104(anchor: String): String {
        show("LazyVStack", items = 8, anchor = anchor)
        rule.runOnIdle {
            ActionUIModel.setElementProperty(windowUUID = window, viewID = 1, propertyName = "scrollTo", value = 104)
        }
        rule.waitForIdle()
        return shown(horizontal = false)
    }

    @Test
    fun scrollToTheTopPutsAnItemAtTheEdge() = assertEquals("R40 B40 R20", scrollTo104("top"))

    @Test
    fun scrollToTheCenterCentersInTheWholeViewport() = assertEquals("B30 R40 B30", scrollTo104("center"))

    @Test
    fun scrollToTheBottomPutsAnItemAtTheEdge() = assertEquals("R20 B40 R40", scrollTo104("bottom"))

    /** With no ScrollView and no limit on its length it keeps the size it had: its items and the padding around them. */
    @Test
    fun aShortStackIsItsItemsAndThePadding() {
        show("LazyHStack", items = 2, inScrollView = false)
        assertEquals("-20 R40 B40 -20", shown(horizontal = true))
    }
}
