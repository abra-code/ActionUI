package com.abracode.actionui.addon.diff

import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.LoggerLevel
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.nio.file.Files

/** The element's property rules and file reading, with the messages of the Swift element. */
class DiffInputTest {

    @get:Rule
    val folder = TemporaryFolder()

    private val warnings = mutableListOf<String>()
    private val logger = object : ActionUILogger {
        override fun log(message: String, level: LoggerLevel) {
            assertEquals(LoggerLevel.warning, level)
            warnings += message
        }
    }

    private fun config(json: String) = resolveDiffConfig(Json.parseToJsonElement(json).jsonObject, logger)

    private fun load(path: String, readsFile: (String) -> Boolean = { true }): DiffSide =
        runBlocking { loadDiffSide(DiffSource.FilePath(path), "old", logger, readsFile) }

    private fun file(name: String, bytes: ByteArray): File = folder.newFile(name).apply { writeBytes(bytes) }

    private fun cannotRead(path: String) =
        "Diff old: cannot read '$path' (missing, not a regular file, or over 4 MB); rendering a note"

    // MARK: properties

    @Test fun noPropertiesAreTwoEmptySidesWithTheDefaults() {
        val expected = DiffConfig(DiffSource.Text(""), DiffSource.Text(""), contextLines = 3, maxRenderedLines = 300)
        assertEquals(expected, resolveDiffConfig(null, logger))
        assertEquals(expected, resolveDiffConfig(JsonObject(emptyMap()), logger))
        assertEquals(expected, config("""{ "oldText": null, "newFile": null, "contextLines": null }"""))
        assertEquals(emptyList<String>(), warnings)
    }

    @Test fun textWinsOverFileWithAWarning() {
        val config = config("""{ "oldText": "", "oldFile": "/a", "newFile": "/b" }""")
        assertEquals(DiffSource.Text(""), config.old)
        assertEquals(DiffSource.FilePath("/b"), config.new)
        assertEquals(listOf("Diff old: both text and file set; using text"), warnings)
    }

    @Test fun aTextOfAnotherTypeIsIgnoredAndTheFileUsed() {
        val config = config("""{ "newText": 5, "newFile": "/b", "oldFile": ["/a"] }""")
        assertEquals(DiffSource.FilePath("/b"), config.new)
        assertEquals(DiffSource.Text(""), config.old)
        assertEquals(
            listOf(
                "Invalid type for Diff oldFile: expected String, ignoring",
                "Invalid type for Diff newText: expected String, ignoring",
            ),
            warnings,
        )
    }

    @Test fun integersAreTakenFromTheirMinimumUp() {
        val config = config("""{ "contextLines": 0, "maxRenderedLines": 1 }""")
        assertEquals(0, config.contextLines)
        assertEquals(1, config.maxRenderedLines)
        assertEquals(12, config("""{ "contextLines": 12.0 }""").contextLines)
        assertEquals(Int.MAX_VALUE, config("""{ "maxRenderedLines": 9000000000 }""").maxRenderedLines)
        assertEquals(emptyList<String>(), warnings)
    }

    @Test fun otherIntegersFallBackWithAWarning() {
        for (value in listOf("\"5\"", "2.5", "true", "[1]")) {
            assertEquals(3, config("""{ "contextLines": $value }""").contextLines)
            assertEquals("Diff contextLines must be an integer; using 3", warnings.last())
        }
        assertEquals(3, config("""{ "contextLines": -1 }""").contextLines)
        assertEquals("Diff contextLines must be >= 0; using 3", warnings.last())
        assertEquals(300, config("""{ "maxRenderedLines": 0 }""").maxRenderedLines)
        assertEquals("Diff maxRenderedLines must be >= 1; using 300", warnings.last())
        assertEquals(6, warnings.size)
    }

    // MARK: files

    @Test fun aTextSideAsksNothing() {
        val side = runBlocking { loadDiffSide(DiffSource.Text("a"), "old", logger) { error("asked about $it") } }
        assertEquals(DiffSide.Text("a"), side)
    }

    @Test fun textOverTheLimitIsNotShown() {
        fun loadText(text: String, side: String) = runBlocking { loadDiffSide(DiffSource.Text(text), side, logger) { error("asked about $it") } }
        val atLimit = "a".repeat(MAX_DIFF_FILE_BYTES)
        assertTrue(loadText(atLimit, "old") is DiffSide.Text)
        assertTrue(warnings.isEmpty())
        assertEquals(DiffSide.Unreadable("oldText (over 4 MB)"), loadText(atLimit + "a", "old"))
        assertTrue(warnings.any { it.contains("old") && it.contains("over 4 MB") })
        // Bytes of UTF-8, as a file's size, not characters.
        assertEquals(DiffSide.Unreadable("newText (over 4 MB)"), loadText("\u00e9".repeat(MAX_DIFF_FILE_BYTES / 2 + 1), "new"))
        assertTrue(loadText("\u00e9".repeat(MAX_DIFF_FILE_BYTES / 2), "new") is DiffSide.Text)
    }

    @Test fun theLengthInUTF8IsCountedWithoutEncoding() {
        val pair = String(Character.toChars(0x1F600))
        // A surrogate without its pair counts as U+FFFD (3 bytes), as in the Swift element.
        val cases = listOf("" to 0, "abc" to 3, "\u00e9" to 2, "\u20ac" to 3, pair to 4, "a\u00e9\u20ac${pair}z" to 11,
                           "\ud83d" to 3, "\ude00a" to 4, "\ud83d\ud83d\ude00" to 7)
        for ((text, bytes) in cases) {
            // Past the two short cuts: the units are counted one by one when the limit is under three times the length.
            assertTrue(text, text.fitsInUTF8(bytes))
            if (bytes > 0) assertFalse(text, text.fitsInUTF8(bytes - 1))
        }
        val mixed = "a\u00e9\u20ac".repeat(1000) + pair
        val size = mixed.toByteArray(Charsets.UTF_8).size
        assertEquals(6004, size)
        assertTrue(mixed.fitsInUTF8(size))
        assertFalse(mixed.fitsInUTF8(size - 1))
        assertTrue(mixed.fitsInUTF8(mixed.length * 3))
        assertFalse(mixed.fitsInUTF8(mixed.length - 1))
    }

    @Test fun aFileIsReadAsUTF8WithoutItsByteOrderMark() {
        val text = "z\u00fcrich\r\n\ttwo\n"
        assertEquals(DiffSide.Text(text), load(file("a", text.toByteArray()).path))
        assertEquals(DiffSide.Text("x"), load(file("bom", byteArrayOf(-17, -69, -65, 'x'.code.toByte())).path))
        assertEquals(DiffSide.Text(""), load(file("empty", ByteArray(0)).path))
        assertEquals(emptyList<String>(), warnings)
    }

    @Test fun aFileThatIsNotUTF8IsUnreadable() {
        for ((name, bytes) in mapOf(
            "latin" to byteArrayOf('a'.code.toByte(), -4), "cut" to byteArrayOf(-61),
            "surrogate" to byteArrayOf(-19, -96, -128),
        )) {
            val path = file(name, bytes).path
            assertEquals(DiffSide.Unreadable(path), load(path))
            assertEquals("Diff old: '$path' is not readable UTF-8; rendering a note", warnings.last())
        }
    }

    @Test fun aMissingFileAFolderAndADeviceAreUnreadable() {
        for (path in listOf(File(folder.root, "none").path, folder.root.path, "/dev/zero", "bad\u0000name")) {
            assertEquals(DiffSide.Unreadable(path), load(path))
            assertEquals(cannotRead(path), warnings.last())
        }
    }

    // /dev/zero above ends at the size limit even when read; opening a pipe with no writer never returns.
    @Test(timeout = 10_000) fun aNamedPipeIsUnreadableWithoutWaitingForAWriter() {
        val path = File(folder.root, "pipe").path
        val made = ProcessBuilder("/usr/bin/mkfifo", path).start().waitFor()
        assertEquals("mkfifo exit status", 0, made)
        assertEquals(DiffSide.Unreadable(path), load(path))
        assertEquals(listOf(cannotRead(path)), warnings)
    }

    @Test fun theSizeLimitIsFourMegabytes() {
        val largest = file("largest", ByteArray(MAX_DIFF_FILE_BYTES) { 'a'.code.toByte() })
        assertEquals(MAX_DIFF_FILE_BYTES, (load(largest.path) as DiffSide.Text).text.length)
        largest.appendText("a")
        assertEquals(DiffSide.Unreadable(largest.path), load(largest.path))
        assertEquals(listOf(cannotRead(largest.path)), warnings)
    }

    @Test fun aBlankPathNamesNoFile() {
        for (path in listOf("", "  ", "\n")) {
            assertEquals(DiffSide.Unreadable(path), load(path) { error("asked about '$it'") })
            assertEquals(cannotRead(path), warnings.last())
        }
    }

    // MARK: the trust policy

    @Test fun thePolicyIsAskedAboutThePathTheFileReallyHas() {
        val root = folder.root.canonicalFile
        val outside = File(root, "outside.txt").apply { writeText("secret") }
        val allowed = File(root, "allowed").apply { mkdir() }
        val link = File(allowed, "link.txt").toPath()
        Files.createSymbolicLink(link, outside.toPath())

        val asked = mutableListOf<String>()
        val insideAllowed = { path: String -> asked += path; path.startsWith("${allowed.path}/") }
        for (path in listOf(link.toString(), "${allowed.path}/../outside.txt")) {
            assertEquals("the note names the path as written", DiffSide.Unreadable(path), load(path, insideAllowed))
        }
        assertEquals(listOf(outside.path, outside.path), asked)
        assertEquals("the policy logs its refusals itself", emptyList<String>(), warnings)
    }

    @Test fun thePolicyIsAskedOnTheCallingThread() = runBlocking {
        val caller = Thread.currentThread()
        val path = file("a", "text".toByteArray()).path
        val side = loadDiffSide(DiffSource.FilePath(path), "old", logger) {
            assertSame(caller, Thread.currentThread())
            true
        }
        assertEquals(DiffSide.Text("text"), side)
    }

    @Test fun aCanceledLoadLogsNothing() = runBlocking {
        val asked = CompletableDeferred<Unit>()
        val load = launch {
            loadDiffSide(DiffSource.FilePath(folder.root.path), "old", logger) {
                asked.complete(Unit)
                coroutineContext[Job]!!.cancel()
                true
            }
        }
        asked.await()
        load.cancelAndJoin()
        assertTrue(load.isCancelled)
        assertEquals(emptyList<String>(), warnings)
    }
}
