package com.abracode.actionui

import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUIWebViewDownload
import com.abracode.actionui.Common.ActionUIWebViewDownloadHandler
import com.abracode.actionui.Common.ActionUIWebViewDownloads
import com.abracode.actionui.Common.LoggerLevel
import java.util.Collections
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A file a WebView's page asks to save is put to the host's download handler and not fetched: a
 * real `android.webkit.WebView` shown an address it cannot display, which it takes for a download.
 * The address is a `data:` one, so the test needs no network.
 */
@RunWith(AndroidJUnit4::class)
class WebViewDownloadTest {
    @get:Rule
    val rule = createComposeRule()

    private val window = "download-${System.nanoTime()}"

    private class Recording : ActionUILogger {
        val warnings: MutableList<String> = Collections.synchronizedList(mutableListOf())
        override fun log(message: String, level: LoggerLevel) {
            if (level <= LoggerLevel.warning) warnings += message
        }
    }

    private val logger = Recording()

    private val json = """{ "type": "WebView", "id": 5, "properties": {
        "url": "data:application/octet-stream;base64,AAECAwQFBgc=", "frame": { "height": 200 } } }"""

    @After
    fun removeHandler() {
        rule.runOnUiThread { ActionUIModel.webViewDownloadHandler = null }
    }

    @Test
    fun aFileThePageOffersIsPutToTheHandler() {
        val told: MutableList<ActionUIWebViewDownload> = Collections.synchronizedList(mutableListOf())
        val threads: MutableList<Thread> = Collections.synchronizedList(mutableListOf())
        rule.runOnUiThread {
            ActionUIModel.webViewDownloadHandler = ActionUIWebViewDownloadHandler {
                threads += Thread.currentThread()
                told += it
            }
        }
        var main: Thread? = null
        rule.runOnUiThread { main = Thread.currentThread() }
        rule.setContent { ActionUI.Render(json, logger = logger, windowUUID = window) }
        rule.waitUntil(15_000) { told.isNotEmpty() }

        val download = told[0]
        assertEquals("without the data", "data:application/octet-stream;base64", download.address)
        assertEquals(5, download.viewID)
        assertEquals(window, download.windowUUID)
        assertTrue("the host's own JSON", download.isTrusted)
        assertEquals("application/octet-stream", download.mimeType)
        assertTrue(download.suggestedFilename, download.suggestedFilename.isNotEmpty())
        assertEquals(download.suggestedFilename, ActionUIWebViewDownloads.safeFilename(download.suggestedFilename))
        assertEquals("on the main thread", main, threads[0])
        assertTrue(logger.warnings.toString(), logger.warnings.none { it.startsWith("WebView not downloading") })
    }

    @Test
    fun withNoHandlerThereIsOnlyAWarning() {
        rule.runOnUiThread { assertNull(ActionUIModel.webViewDownloadHandler) }
        rule.setContent { ActionUI.Render(json, logger = logger, windowUUID = window) }
        val warning = "WebView not downloading data:application/octet-stream;base64: the host has set no download handler"
        rule.waitUntil(15_000) { logger.warnings.any { it == warning } }
    }
}
