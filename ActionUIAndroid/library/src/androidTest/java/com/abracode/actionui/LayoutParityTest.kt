package com.abracode.actionui

import android.util.Log
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.contentOrNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * The Android side of the layout parity battery (LayoutParity at the repository root, packaged as
 * this test's assets). Android is a mobile platform, so it is checked against SwiftUI on iOS:
 * LayoutParity/expected-ios, recorded by ActionUITests' LayoutParityTests on the iOS simulator.
 *
 * Each fixture's root has a fixed frame and its leaves are Colors, each its own color. The test
 * renders the fixture in a box of that size (1 dp for 1 point), captures it, and reads each
 * Color's frame from its pixels, as the Apple and web tests do, so the renderer needs no hooks.
 *
 * captureToImage captures what is on the screen, so a fixture wider than the screen (in dp) is
 * skipped. Run it on an emulator set to 160 dpi (`adb shell wm density 160`, back with `adb shell
 * wm density reset`): a phone screen is then 1080 dp wide, every fixture fits, and a dp is a pixel.
 *
 * Every fixture is measured and each difference is logged (tag ActionUILayoutParity), so one run
 * shows where Android stands. Fixtures Android does not match yet are listed in [knownDifferences]
 * with the reason; any other difference fails the test, and so does a listed fixture that matches.
 */
@RunWith(AndroidJUnit4::class)
class LayoutParityTest {
    @get:Rule
    val rule = createComposeRule()

    /** Fixtures Android does not lay out as iOS does yet, with the reason. */
    private val knownDifferences: Map<String, String> = mapOf(
        "disclosure-form-children" to "a Form is a Material settings list on Android (owner, 2026-12-03): full-width rows 16 dp in, not iOS's inset grouped cards; the group's title and children are rows of their own, as on iOS (DisclosureGroupContentTest)",
        "disclosure-form-spacer" to "a Form is a Material settings list on Android (owner, 2026-12-03): full-width rows 16 dp in, not iOS's inset grouped cards; the Spacer is an empty row, as on iOS (FormSpacerTest)",
        "disclosure-list-children" to "a List's rows are Material list items on Android (56 dp, 16 dp in, as Form rows), not iOS's inset grouped rows; the group's title and children are rows of their own, the children indented, as on iOS (DisclosureGroupContentTest)",
        "form-empty-control-title" to "a Form is a Material settings list on Android (owner, 2026-12-03): full-width rows 16 dp in, not iOS's inset grouped cards",
        "form-empty-text-field-title" to "a Form is a Material settings list on Android (owner, 2026-12-03): full-width rows 16 dp in, not iOS's inset grouped cards",
        "form-filling-row" to "a Form is a Material settings list on Android (owner, 2026-12-03): full-width rows 16 dp in, not iOS's inset grouped cards",
        "form-hidden-labels-no-column" to "a Form is a Material settings list on Android (owner, 2026-12-03): full-width rows 16 dp in, not iOS's inset grouped cards",
        "form-long-title-column" to "a Form is a Material settings list on Android (owner, 2026-12-03): full-width rows 16 dp in, not iOS's inset grouped cards",
        "form-long-title-wider-content-row" to "a Form is a Material settings list on Android (owner, 2026-12-03): full-width rows 16 dp in, not iOS's inset grouped cards",
        "form-nested-title-in-hstack" to "a Form is a Material settings list on Android (owner, 2026-12-03): full-width rows 16 dp in, not iOS's inset grouped cards",
        "form-nested-titles-average" to "a Form is a Material settings list on Android (owner, 2026-12-03): full-width rows 16 dp in, not iOS's inset grouped cards",
        "form-rows-hug" to "a Form is a Material settings list on Android (owner, 2026-12-03): full-width rows 16 dp in, not iOS's inset grouped cards",
        "form-section-spacer" to "a Form is a Material settings list on Android (owner, 2026-12-03): full-width rows 16 dp in, not iOS's inset grouped cards; the Spacer is an empty row, as on iOS (FormSpacerTest)",
        "form-sections-add-no-space" to "a Form is a Material settings list on Android (owner, 2026-12-03): full-width rows 16 dp in, not iOS's inset grouped cards",
        "form-spacer-row" to "a Form is a Material settings list on Android (owner, 2026-12-03): full-width rows 16 dp in, not iOS's inset grouped cards; the Spacer is an empty row, as on iOS (FormSpacerTest)",
        "form-text-row-spacing" to "a Form is a Material settings list on Android (owner, 2026-12-03): full-width rows 16 dp in, not iOS's inset grouped cards",
        "form-title-on-content-bottom" to "a Form is a Material settings list on Android (owner, 2026-12-03): full-width rows 16 dp in, not iOS's inset grouped cards",
        "form-titled-rows-on-baselines" to "a Form is a Material settings list on Android (owner, 2026-12-03): full-width rows 16 dp in, not iOS's inset grouped cards",
        "groupbox-titled-min-width" to "the title is Material's titleSmall (a 20 dp line), a little shorter than iOS's headline, so the content sits 1.5 dp higher; the widths match iOS (the box is no narrower than its content and inset)",
        "hstack-table-between-colors" to "Android has no Table yet (Views/Table.kt draws nothing), where iOS draws SwiftUI's Table, which takes its share",
        "ignoressafearea-child-under-inset" to "a child of the content that ignores the safe area reaches under the inset view on iOS; here it stays within the content: not modeled",
        "ignoressafearea-fixed-at-edges" to "a fixed decoration that ignores the safe area and is aligned to a leading inset reaches into the inset on iOS (aligned to a bottom inset, or centered, it does not): not modeled",
        "labeledcontent-long-title-long-value" to "text metrics: Android's body font wraps the title and the value to other widths and line heights, so the value's content starts at 142 (iOS 156) and the row sits higher",
        "labeledcontent-long-title-shares-row" to "text metrics: Android's body font wraps the long title to fewer, shorter lines, so the rows sit higher, and 'Short' is narrower; the split of the long-title row matches iOS (content at 154, 146 wide; LabeledContentTitleTest)",
        "table-empty-in-vstack" to "Android has no Table yet (Views/Table.kt draws nothing), where iOS draws SwiftUI's Table, which takes its share",
        "table-empty-padded-in-vstack" to "Android has no Table yet (Views/Table.kt draws nothing), where iOS draws SwiftUI's Table, which takes its share",
    )

    /** Fixtures that stop the renderer (an exception in measure), not rendered, with the reason. */
    private val crashes: Map<String, String> = mapOf(
    )

    private val tolerance = 1.0

    private class Leaf(val id: Int, val red: Int, val green: Int, val blue: Int)

    @Test
    fun theComposeRendererMatchesSwiftUIOnIOS() {
        val assets = InstrumentationRegistry.getInstrumentation().context.assets
        val names = (assets.list("fixtures") ?: emptyArray()).filter { it.endsWith(".json") }.sorted()
        assertTrue("no fixtures in the test's assets", names.isNotEmpty())

        var current by mutableStateOf<Pair<String, String>?>(null)
        var size by mutableStateOf(0.0 to 0.0)
        rule.setContent {
            val fixture = current
            if (fixture != null) {
                // The fixture is a window's whole content, as SwiftUI's is in the Apple test: the
                // system bars' insets, which a window root keeps clear of, are consumed here (the
                // box sits at the top of a phone screen, not in a window of its own size).
                key(fixture.first) {
                    Box(Modifier.size(size.first.dp, size.second.dp).consumeWindowInsets(WindowInsets.safeDrawing).testTag("parity-root")) {
                        ActionUI.Render(fixture.second, windowUUID = "layout-parity-${fixture.first}")
                    }
                }
            }
        }

        val unexpected = mutableListOf<String>()
        val nowMatching = mutableListOf<String>()
        var compared = 0
        var matching = 0
        for (name in names) {
            val stem = name.removeSuffix(".json")
            if (stem in crashes) {
                Log.i(TAG, "$stem: skipped, crashes: ${crashes[stem]}")
                continue
            }
            val expectedText = try {
                assets.open("expected-ios/$name").bufferedReader().use { it.readText() }
            } catch (_: java.io.IOException) {
                Log.i(TAG, "$stem: no iOS recording, skipped")
                continue
            }
            val text = assets.open("fixtures/$name").bufferedReader().use { it.readText() }
            val root = Json.parseToJsonElement(text).jsonObject
            // Every fixture's root has a fixed frame (LayoutParity/README.md), as the Apple test checks.
            val frame = root["properties"]?.jsonObject?.get("frame")?.jsonObject
            val width = frame?.get("width")?.jsonPrimitive?.doubleOrNull
            val height = frame?.get("height")?.jsonPrimitive?.doubleOrNull
            if (width == null || height == null) {
                unexpected += "$stem: the root has no fixed frame"
                continue
            }
            // captureToImage captures what is on the screen: a fixture wider than the screen's
            // width in dp cannot be measured here.
            val screenWidth = InstrumentationRegistry.getInstrumentation().targetContext.resources.configuration.screenWidthDp
            if (width > screenWidth) {
                Log.i(TAG, "$stem: skipped, $width wide, the screen $screenWidth")
                continue
            }
            Log.i(TAG, "$stem: measuring")
            rule.runOnIdle {
                size = width to height
                current = stem to text
            }
            rule.waitForIdle()
            val measured = measure(leaves(root), width)
            val expected = Json.parseToJsonElement(expectedText).jsonObject["frames"]!!.jsonObject
            val differences = mutableListOf<String>()
            for ((id, value) in expected) {
                val want = value.jsonArray.map { it.jsonPrimitive.doubleOrNull ?: 0.0 }
                val got = measured[id]
                if (got == null) {
                    differences += "element $id not drawn, iOS $want"
                } else if (want.zip(got).any { (a, b) -> abs(a - b) > tolerance }) {
                    differences += "element $id is $got, iOS $want"
                }
            }
            // A Color iOS does not draw (hidden, clipped, or of no size) must not be drawn here either.
            for (id in measured.keys - expected.keys) {
                differences += "element $id is drawn at ${measured[id]}, iOS draws none"
            }
            compared += 1
            if (differences.isEmpty()) {
                matching += 1
                if (stem in knownDifferences) nowMatching += stem
            } else {
                Log.i(TAG, "$stem: ${differences.joinToString("; ")}")
                if (stem !in knownDifferences) unexpected += "$stem: ${differences.first()}"
            }
        }
        Log.i(TAG, "summary: $matching of $compared fixtures match iOS")
        assertTrue("fixtures that differ from iOS (all logged with tag $TAG):\n" + unexpected.joinToString("\n"), unexpected.isEmpty())
        assertTrue("listed as differing but matching now: $nowMatching", nowMatching.isEmpty())
    }

    /** The Colors of a fixture: element id and "#RRGGBB" color. */
    private fun leaves(json: JsonElement): List<Leaf> {
        val result = mutableListOf<Leaf>()
        fun walk(value: JsonElement) {
            when (value) {
                is JsonObject -> {
                    val hex = value["properties"]?.jsonObject?.get("color")?.jsonPrimitive?.contentOrNull
                    val id = value["id"]?.jsonPrimitive?.intOrNull
                    if (value["type"]?.jsonPrimitive?.contentOrNull == "Color" && id != null &&
                        hex != null && hex.length == 7 && hex.startsWith("#")) {
                        val rgb = hex.substring(1).toInt(16)
                        result += Leaf(id, (rgb shr 16) and 0xFF, (rgb shr 8) and 0xFF, rgb and 0xFF)
                    }
                    value.values.forEach(::walk)
                }
                is JsonArray -> value.forEach(::walk)
                else -> {}
            }
        }
        walk(json)
        return result
    }

    /** Each leaf's frame, [x, y, width, height] in dp from the root's top left, from its pixels. */
    private fun measure(leaves: List<Leaf>, width: Double): Map<String, List<Double>> {
        val pixels = rule.onNodeWithTag("parity-root").captureToImage().toPixelMap()
        val scale = pixels.width / width
        val bounds = HashMap<Int, IntArray>()
        for (y in 0 until pixels.height) {
            for (x in 0 until pixels.width) {
                val color = pixels[x, y]
                if (color.alpha < 0.9f) continue
                val red = (color.red * 255).roundToInt()
                val green = (color.green * 255).roundToInt()
                val blue = (color.blue * 255).roundToInt()
                // Blended edge pixels match no color closely and are left out.
                val leaf = leaves.firstOrNull { abs(it.red - red) < 16 && abs(it.green - green) < 16 && abs(it.blue - blue) < 16 } ?: continue
                val box = bounds.getOrPut(leaf.id) { intArrayOf(x, y, x, y) }
                box[0] = minOf(box[0], x); box[1] = minOf(box[1], y)
                box[2] = maxOf(box[2], x); box[3] = maxOf(box[3], y)
            }
        }
        val half = { value: Double -> (value * 2).roundToInt() / 2.0 }
        return bounds.mapKeys { it.key.toString() }.mapValues { (_, box) ->
            listOf(half(box[0] / scale), half(box[1] / scale), half((box[2] - box[0] + 1) / scale), half((box[3] - box[1] + 1) / scale))
        }
    }

    private companion object {
        const val TAG = "ActionUILayoutParity"
    }
}
