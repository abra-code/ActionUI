package com.abracode.actionui

import android.graphics.Bitmap
import android.graphics.Color
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.PixelMap
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.Density
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.LoggerLevel
import java.io.File
import java.util.Collections
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * An image that is not resizable shows at one dp per pixel, as SwiftUI shows a file on iOS at one point per
 * pixel. It took one screen pixel per pixel, a third of the size on a 3x screen. A resizable one still
 * takes its frame, and an image cell with no text shows and logs nothing.
 */
@RunWith(AndroidJUnit4::class)
class ImageOwnSizeTest {
    @get:Rule
    val rule = createComposeRule()

    private val window = "image-own-size-${System.nanoTime()}"
    private lateinit var picture: File

    @Before
    fun setUp() {
        picture = File(InstrumentationRegistry.getInstrumentation().targetContext.cacheDir, "$window.png")
        picture.outputStream().use {
            Bitmap.createBitmap(32, 16, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.RED) }
                .compress(Bitmap.CompressFormat.PNG, 100, it)
        }
    }

    @After
    fun tearDown() {
        picture.delete()
    }

    /** The width and height, in pixels of a screen of density 3, of what is red. */
    private fun redSize(json: String): Pair<Int, Int> {
        rule.setContent {
            CompositionLocalProvider(LocalDensity provides Density(3f)) {
                Box(Modifier.testTag("root")) { ActionUI.Render(json, windowUUID = window) }
            }
        }
        lateinit var size: Pair<Int, Int>
        rule.waitUntil(10_000) { // an AsyncImage loads its file in the background
            size = redSize(rule.onNodeWithTag("root").captureToImage().toPixelMap())
            size.first > 0
        }
        return size
    }

    private fun redSize(map: PixelMap): Pair<Int, Int> {
        val red = { x: Int, y: Int -> map[x, y].let { it.red > 0.9f && it.green < 0.1f && it.blue < 0.1f } }
        return (0 until map.width).count { x -> (0 until map.height).any { y -> red(x, y) } } to
            (0 until map.height).count { y -> (0 until map.width).any { x -> red(x, y) } }
    }

    @Test
    fun anImageFileIsOneDpPerPixel() {
        assertEquals(96 to 48, redSize("""{ "type": "Image", "id": 1, "properties": { "filePath": "${picture.path}" } }"""))
    }

    @Test
    fun aResizableImageStillTakesItsFrame() {
        assertEquals(60 to 60, redSize("""{ "type": "Image", "id": 1, "properties": { "filePath": "${picture.path}",
            "resizable": true, "frame": { "width": 20, "height": 20 } } }"""))
    }

    @Test
    fun anAsyncImageThatIsNotResizableIsOneDpPerPixel() {
        assertEquals(96 to 48, redSize("""{ "type": "AsyncImage", "id": 1, "properties": { "url": "file://${picture.path}",
            "resizable": false } }"""))
    }

    /** An AsyncImage of the file, 32 by 16 dp, in [frame] in [around] ("%s": the picture). */
    private fun framed(frame: String, around: String = "%s") = redSize(around.replace("%s",
        """{ "type": "AsyncImage", "id": 1, "properties": { "url": "file://${picture.path}", "contentMode": "fit", "frame": $frame } }"""))

    @Test
    fun anAsyncImageGrowsToItsFixedFrame() = assertEquals(240 to 120, framed("""{ "width": 80, "height": 80 }"""))

    @Test
    fun anAsyncImageGrowsToItsFixedFrameWithAnAlignment() =
        assertEquals(240 to 120, framed("""{ "width": 80, "height": 80, "alignment": "top" }"""))

    @Test
    fun anAsyncImageGrowsToAFrameThatFills() = assertEquals(180 to 90, framed(
        """{ "maxWidth": "infinity", "maxHeight": "infinity", "alignment": "top" }""",
        """{ "type": "VStack", "properties": { "frame": { "width": 60, "height": 60 } }, "children": [%s] }"""))

    @Test
    fun anAsyncImageInARowThatScrollsIsAsWideAsItsHeightMakesIt() = assertEquals(240 to 120, framed(
        """{ "maxHeight": 40 }""",
        """{ "type": "ScrollView", "properties": { "axis": "horizontal", "frame": { "width": 100, "height": 60 } },
             "content": { "type": "LazyHStack", "children": [%s] } }"""))

    /**
     * A picture far wider than tall, as tall as a row that scrolls: its width follows from its height, past what
     * Constraints can hold beside it (180 px tall, 720,000 px wide). Its box is cut to that length, the picture fitted
     * in it a little shorter than the row (about 66 px), and it threw before.
     */
    @Test
    fun aVeryWideAsyncImageInARowThatScrollsShows() {
        val wide = File(picture.parentFile, "$window-wide.png")
        wide.outputStream().use {
            Bitmap.createBitmap(4000, 1, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.RED) }
                .compress(Bitmap.CompressFormat.PNG, 100, it)
        }
        try {
            val (width, height) = redSize("""{ "type": "ScrollView", "properties": { "axis": "horizontal",
                "frame": { "width": 100, "height": 60 } }, "content": { "type": "LazyHStack", "children": [
                { "type": "AsyncImage", "id": 1, "properties": { "url": "file://${wide.path}", "frame": { "maxHeight": 60 } } } ] } }""")
            assertEquals(300, width)
            assertTrue("$height", height in 1..180)
        } finally {
            wide.delete()
        }
    }

    @Test
    fun anImageCellWithNoTextShowsAndLogsNothing() {
        val logged = Collections.synchronizedList(mutableListOf<String>())
        val logger = object : ActionUILogger {
            override fun log(message: String, level: LoggerLevel) {
                if (level == LoggerLevel.warning || level == LoggerLevel.error) logged.add(message)
            }
        }
        rule.setContent {
            Box(Modifier.testTag("root")) {
                ActionUI.Render("""{ "type": "Table", "id": 1, "properties": { "columns": ["Picture"],
                    "columnTypes": [{ "viewType": "Image", "dataInterpretation": "path" }],
                    "frame": { "width": 200, "height": 100 } } }""", windowUUID = window, logger = logger)
            }
        }
        rule.runOnIdle { ActionUIModel.setElementRows(window, 1, listOf(listOf(""), listOf(picture.path))) }
        rule.waitForIdle()
        assertEquals(32 to 16, redSize(rule.onNodeWithTag("root").captureToImage().toPixelMap()).let { (it.first / rule.density.density).toInt() to (it.second / rule.density.density).toInt() })
        assertEquals(emptyList<String>(), logged)
    }
}
