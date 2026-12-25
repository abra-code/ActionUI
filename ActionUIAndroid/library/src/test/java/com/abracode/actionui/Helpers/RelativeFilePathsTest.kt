package com.abracode.actionui.Helpers

import java.io.File
import java.nio.file.Files
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Relative file paths start from the folder of the JSON file, or name an asset beside a JSON asset. */
class RelativeFilePathsTest {

    private fun properties(type: String, properties: String, location: JSONLocation): JsonObject =
        resolvingRelativePaths(Json.parseToJsonElement("""{"type": "$type", "properties": $properties}"""), location)
            .jsonObject.getValue("properties").jsonObject

    private fun value(type: String, key: String, path: String, location: JSONLocation): Map<String, String> =
        properties(type, JsonObject(mapOf(key to JsonPrimitive(path))).toString(), location).mapValues { (it.value as JsonPrimitive).content }

    @Test
    fun `a relative path starts from the folder of the JSON file`() {
        val folder = Files.createTempDirectory("actionui-relative").toFile()
        try {
            val location = JSONLocation.ofFile(File(folder, "view.json").path)!!
            val base = folder.canonicalPath
            assertEquals(mapOf("filePath" to "$base/photo.png"), value("Image", "filePath", "photo.png", location))
            assertEquals(mapOf("oldFile" to "$base/a/old.txt"), value("Diff", "oldFile", "a/old.txt", location))
            assertEquals(mapOf("baseURL" to "$base/README.md"), value("RichText", "baseURL", "README.md", location))
            assertEquals(mapOf("url" to "$base/views/b.json"), value("LoadableView", "url", "views/b.json", location))
            assertEquals(mapOf("name" to "b"), value("LoadableView", "name", "b", location))
            assertEquals(mapOf("baseURL" to "docs/"), value("WebView", "baseURL", "docs/", location))
            for (path in listOf("/a.png", "\\\\server\\a.png", "C:\\a.png", "file:///a.png", "https://example.com/a.png", "~/a.png", "\$1", "")) {
                assertEquals(mapOf("filePath" to path), value("Image", "filePath", path, location))
            }
        } finally {
            folder.deleteRecursively()
        }
    }

    @Test
    fun `nested elements, canvas operations and scripts are reached`() {
        val location = JSONLocation.Folder("/views")
        val json = """{"type": "List", "template": {"type": "Canvas", "properties": {"operations": [{"type": "layer", "operations": [{"type": "image", "filePath": "logo.png"}]}]}}}"""
        val operations = resolvingRelativePaths(Json.parseToJsonElement(json), location).jsonObject.getValue("template").jsonObject
            .getValue("properties").jsonObject.getValue("operations").jsonArray
        assertEquals(JsonPrimitive("/views/logo.png"), operations[0].jsonObject.getValue("operations").jsonArray[0].jsonObject["filePath"])
        val scripts = properties("WebView", """{"userScripts": [{"filePath": "a.js"}]}""", location).getValue("userScripts").jsonArray
        assertEquals(JsonPrimitive("/views/a.js"), scripts[0].jsonObject["filePath"])
    }

    @Test
    fun `beside a JSON asset a relative path names an asset`() {
        val location = JSONLocation.ofAsset("views/main.json")
        assertEquals(mapOf("resourceName" to "views/img/a.png"), value("Image", "filePath", "img/a.png", location))
        assertEquals(mapOf("resourceName" to "a.png"), value("Image", "filePath", "../a.png", location))
        assertEquals(mapOf("filePath" to "../../a.png"), value("Image", "filePath", "../../a.png", location))
        assertEquals(mapOf("resourceName" to "a.png"), value("Image", "filePath", "a.png", JSONLocation.ofAsset("main.json")))
        val source = value("LoadableView", "filePath", "b.json", location).getValue("filePath")
        assertEquals(LoadableSource.BundleName("views/b.json", LoadableFormat.JSON), classifyLoadableSource(source))
        assertNull(value("LoadableView", "name", "b", location)["filePath"])
    }

    @Test
    fun `decodeDescription resolves only what came from a file`() {
        val json = Json { ignoreUnknownKeys = true }
        val text = """{"type": "Image", "id": 1, "properties": {"filePath": "photo.png"}}"""
        fun path(location: JSONLocation?): String? {
            val loaded = decodeDescription(text, json, com.abracode.actionui.Common.ConsoleLogger(), location) as DescriptionLoad.Loaded
            return (loaded.element.properties?.get("filePath") as? JsonPrimitive)?.content
        }
        assertEquals("/views/photo.png", path(JSONLocation.Folder("/views")))
        assertEquals("photo.png", path(null))
    }
}
