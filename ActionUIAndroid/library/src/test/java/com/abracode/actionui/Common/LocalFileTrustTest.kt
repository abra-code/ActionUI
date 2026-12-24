package com.abracode.actionui.Common

import java.io.File
import java.nio.file.Files
import org.junit.After
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Which local files content may read: trusted content any, less-trusted content only inside the resource folders and beside its own JSON file. */
class LocalFileTrustTest {

    private val remote = JSONContentOrigin(JSONContentOrigin.Source.Remote("https://example.com/v.json"), JSONContentOrigin.Trust.LESS_TRUSTED, 3)
    private val folder: File = Files.createTempDirectory("actionui-files").toFile()

    @After
    fun tearDown() {
        folder.deleteRecursively()
        ActionUIConfiguration.replaceForTesting()
        ActionUIModel.trustPolicy = DefaultTrustPolicy
    }

    @Test
    fun `trusted content reads any file without asking the policy`() {
        ActionUIModel.trustPolicy = object : ActionUITrustPolicy {
            override fun allows(capability: ActionUICapability, origin: JSONContentOrigin) = false
        }
        assertTrue(ActionUIModel.readsLocalFile("/sdcard/DCIM/photo.jpg", JSONContentOrigin.HOST))
        assertFalse(ActionUIModel.readsLocalFile("/sdcard/DCIM/photo.jpg", remote))
    }

    @Test
    fun `less-trusted content reads only inside the resource folders`() {
        val inside = File(folder, "pic.png").apply { writeText("x") }
        assertFalse(ActionUIModel.readsLocalFile(inside.path, remote))
        ActionUIConfiguration.replaceForTesting(ActionUIConfiguration(resourceFolder = folder.path))
        assertTrue(ActionUIModel.readsLocalFile(inside.path, remote))
        assertFalse(ActionUIModel.readsLocalFile("/sdcard/DCIM/photo.jpg", remote))
    }

    @Test
    fun `a local JSON file reads what lies beside it`() {
        val own = File(folder, "view").apply { File(this, "images").mkdirs() }
        for (name in listOf("view/a.png", "view/images/b.png", "secret.png", "viewer.png")) File(folder, name).writeText("x")
        Files.createSymbolicLink(File(own, "link.png").toPath(), File(folder, "secret.png").toPath())
        val file = JSONContentOrigin(JSONContentOrigin.Source.File(File(own, "view.json").canonicalPath), JSONContentOrigin.Trust.LESS_TRUSTED, 3)
        fun reads(name: String, origin: JSONContentOrigin = file) = ActionUIModel.readsLocalFile("${folder.path}/$name", origin)
        assertTrue(reads("view/a.png"))
        for (name in listOf("view/images/b.png", "secret.png", "viewer.png", "view/../secret.png", "view/link.png")) assertFalse(name, reads(name))
        assertFalse(ActionUIModel.allows(ActionUICapability.WebViewScriptFile("${own.path}/a.js"), file))
        assertFalse(reads("view/a.png", file.copy(source = JSONContentOrigin.Source.File("/view.json"))))
        assertFalse(reads("view/a.png", remote))
    }
}
