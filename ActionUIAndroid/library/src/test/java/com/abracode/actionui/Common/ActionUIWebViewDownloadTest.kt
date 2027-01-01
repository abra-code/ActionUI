package com.abracode.actionui.Common

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The rules of a WebView download report: the file name and the address it carries, and who is
 * told. The same names come out as on the other platforms (the Swift
 * `ActionUIWebViewDownloads.safeFilename`); the address differs, because here the host fetches.
 * The `android.webkit.WebView` listener itself is tested on a device (`WebViewDownloadTest`).
 */
class ActionUIWebViewDownloadTest {

    private class CapturingLogger : ActionUILogger {
        val warnings = mutableListOf<String>()
        override fun log(message: String, level: LoggerLevel) {
            if (level == LoggerLevel.warning) warnings.add(message)
        }
    }

    private fun download(address: String = "https://example.com/a.zip", origin: JSONContentOrigin? = JSONContentOrigin.HOST) =
        ActionUIWebViewDownload(
            address = address, suggestedFilename = "a.zip", mimeType = "application/zip", expectedLength = 10,
            userAgent = "Agent/1.0", windowUUID = "", viewID = 7, origin = origin,
        )

    private fun utf8(text: String) = text.toByteArray(Charsets.UTF_8).size

    @After
    fun removeHandler() {
        ActionUIModel.webViewDownloadHandler = null
    }

    @Test
    fun aSuggestedNameBecomesOneSafeFileName() {
        val safe = ActionUIWebViewDownloads::safeFilename
        assertEquals("report.pdf", safe("report.pdf"))
        assertEquals("authorized_keys", safe("../../.ssh/authorized_keys"))
        assertEquals("boot.ini", safe("..\\..\\boot.ini"))
        assertEquals("etc", safe("/etc/"))
        assertEquals("bashrc", safe(".bashrc"))
        assertEquals("download", safe("..."))
        assertEquals("download", safe(""))
        assertEquals("download", safe("//"))
        assertEquals("name.txt", safe("  name.txt . "))
        assertEquals("a_b_c_.txt", safe("a:b*c?.txt"))
        assertEquals("line_break_.txt", safe("line\nbreak\u0000.txt"))
        assertEquals("photo_gpj.exe", safe("photo\u202Egpj.exe"))
        assertEquals("_CON", safe("CON"))
        assertEquals("_nul.txt", safe("nul.txt"))
        assertEquals("console.txt", safe("console.txt"))
        assertEquals("_con .txt", safe("con .txt"))
        assertEquals("_COM\u00B9.txt", safe("COM\u00B9.txt"))
        assertEquals("a_b_c.txt", safe("a\u0085b\u061Cc.txt"))
    }

    @Test
    fun aCombiningMarkHidesNoDotOrReservedName() {
        assertEquals("\u0301bashrc", ActionUIWebViewDownloads.safeFilename(".\u0301bashrc"))
        assertTrue(ActionUIWebViewDownloads.safeFilename("con.\u0301txt").startsWith("_"))
        assertFalse(ActionUIWebViewDownloads.safeFilename("a/\u0301b").contains("/"))
    }

    @Test
    fun halfOfASurrogatePairIsNotKept() {
        assertEquals("a_b.txt", ActionUIWebViewDownloads.safeFilename("a\uD83Db.txt"))
        assertEquals("a\uD83D\uDE00b.txt", ActionUIWebViewDownloads.safeFilename("a\uD83D\uDE00b.txt"))
    }

    @Test
    fun aCutLeavesNoReservedName() {
        assertEquals("_con.txt", ActionUIWebViewDownloads.safeFilename("con" + " ".repeat(300) + "x.txt"))
        val long = ActionUIWebViewDownloads.safeFilename("con." + "a".repeat(300))
        assertEquals(ActionUIWebViewDownloads.maximumFilenameBytes, utf8(long))
        assertTrue(long.startsWith("_con."))
    }

    @Test
    fun aLongNameIsCutAndKeepsItsExtension() {
        val cut = ActionUIWebViewDownloads.safeFilename("a".repeat(400) + ".pdf")
        assertEquals(ActionUIWebViewDownloads.maximumFilenameBytes, utf8(cut))
        assertTrue(cut.endsWith(".pdf"))
        val face = "\uD83D\uDE00"
        val cutWide = ActionUIWebViewDownloads.safeFilename(face.repeat(100) + ".txt")
        assertTrue(utf8(cutWide) <= ActionUIWebViewDownloads.maximumFilenameBytes)
        assertTrue("cut at a character, not inside one", cutWide.endsWith(".txt"))
        assertEquals(face.repeat(62) + ".txt", cutWide)
    }

    @Test
    fun anAddressIsReportedWholeAndADataAddressWithoutItsData() {
        val report = ActionUIWebViewDownloads::reportedAddress
        assertEquals("https://example.com/a.zip", report("https://example.com/a.zip"))
        val long = "https://example.com/?" + "q".repeat(5000)
        assertEquals("the host fetches it, so nothing is cut", long, report(long))
        assertEquals("data:text/plain;base64", report("data:text/plain;base64,aGVsbG8="))
        assertEquals("DATA:text/plain", report("DATA:text/plain,hello"))
        assertEquals(ActionUIWebViewDownloads.maximumDataAddressLength, report("data:" + "x".repeat(5000) + ",y").length)
        assertEquals(ActionUIWebViewDownloads.maximumDataAddressLength, report("data:" + "x".repeat(5000)).length)
        assertEquals("blob:https://example.com/1234", report("blob:https://example.com/1234"))
        assertEquals("", report(null))
    }

    @Test
    fun withNoHandlerNothingHappensButAWarning() {
        val logger = CapturingLogger()
        assertNull(ActionUIModel.webViewDownloadHandler)
        ActionUIWebViewDownloads.report(download(), logger)
        assertEquals(
            listOf("WebView not downloading https://example.com/a.zip: the host has set no download handler"),
            logger.warnings,
        )
        ActionUIWebViewDownloads.report(download(address = "https://example.com/?" + "q".repeat(100_000)), logger)
        assertTrue("a long address does not fill the log", logger.warnings.last().length < 3000)
    }

    @Test
    fun theHandlerIsToldOnceOfEachDownload() {
        val logger = CapturingLogger()
        val told = mutableListOf<ActionUIWebViewDownload>()
        ActionUIModel.webViewDownloadHandler = ActionUIWebViewDownloadHandler { told.add(it) }
        val first = download()
        ActionUIWebViewDownloads.report(first, logger)
        assertEquals(1, told.size)
        assertSame(first, told[0])
        assertTrue(logger.warnings.isEmpty())
    }

    @Test
    fun contentWithNoRecordedOriginIsNotTrusted() {
        assertTrue(download().isTrusted)
        assertFalse(download(origin = null).isTrusted)
        val loaded = JSONContentOrigin.HOST.copy(trust = JSONContentOrigin.Trust.LESS_TRUSTED)
        assertFalse(download(origin = loaded).isTrusted)
    }
}
