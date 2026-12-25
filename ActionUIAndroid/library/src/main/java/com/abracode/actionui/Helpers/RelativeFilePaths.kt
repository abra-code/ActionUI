package com.abracode.actionui.Helpers

import java.io.File
import java.io.IOException
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull

// Relative file paths in ActionUI JSON start from the folder of the JSON file: "filePath": "photo.png" is the photo.png
// beside the JSON. They are made absolute once, when the JSON is decoded, so the elements and add-ons only see absolute
// ones, and the trust policy judges the file that is read. JSON in the app's assets has no file system path: there the
// path becomes the name of an asset. JSON that is neither (a string the host passes, a server's) keeps its paths as
// written, and so do the values and properties the host sets later. The port of the Swift RelativeFilePaths.

/** Where the relative paths of a description start from. */
internal sealed interface JSONLocation {
    /** The folder of a JSON file. */
    data class Folder(val path: String) : JSONLocation

    /** A folder in the app's assets; "" is the top one. */
    data class Assets(val path: String) : JSONLocation

    companion object {
        /** The folder of the JSON file at [path], symbolic links followed, as in its origin. */
        fun ofFile(path: String): JSONLocation? {
            val file = try { File(path).canonicalFile } catch (e: IOException) { File(path).absoluteFile }
            return file.parent?.let { Folder(it) }
        }

        /** The folder of the JSON asset at [path]. */
        fun ofAsset(path: String): JSONLocation = Assets(path.substringBeforeLast('/', ""))
    }
}

/** What an asset's address starts with, in a LoadableView's source: Android's own form for WebViews. */
internal const val ASSET_ADDRESS = "file:///android_asset/"

/** The properties that hold a file path, in any element. */
private val pathProperties = listOf("filePath", "oldFile", "newFile")

/** The properties whose items (Canvas operations, WebView scripts) have such properties themselves. */
private val itemProperties = listOf("operations", "userScripts")

/** [json] (parsed ActionUI JSON, or a part of it) with the relative paths of its elements starting from [location]. */
internal fun resolvingRelativePaths(json: JsonElement, location: JSONLocation): JsonElement = when (json) {
    is JsonArray -> JsonArray(json.map { resolvingRelativePaths(it, location) })
    is JsonObject -> {
        val result = json.mapValues { resolvingRelativePaths(it.value, location) }.toMutableMap()
        val type = json.string("type")
        val properties = result["properties"]
        if (type != null && properties is JsonObject) result["properties"] = resolvedProperties(properties, type, location)
        JsonObject(result)
    }
    else -> json
}

private fun resolvedProperties(properties: JsonObject, type: String, location: JSONLocation): JsonObject {
    if (type == "LoadableView") {
        // Its url and name are paths when they have a "/" (classifyLoadableSource); a name without one is an asset's.
        return properties.replacing(listOf("filePath") + listOf("url", "name").filter { properties.string(it)?.contains('/') == true }) { key, path ->
            key to when (location) {
                is JSONLocation.Folder -> absolutePath(path, location.path)
                is JSONLocation.Assets -> assetPath(path, location.path)?.let { ASSET_ADDRESS + it }
            }
        }
    }
    val result = properties.withItems(location)
    if (type == "RichText" && location is JSONLocation.Folder) {
        return result.replacing(listOf("baseURL")) { key, path -> key to absolutePath(path, location.path) }
    }
    return result
}

/** The path properties of the object and of its items, which may have items too (a Canvas layer's operations). */
private fun JsonObject.withItems(location: JSONLocation): JsonObject {
    val result = withPaths(location).toMutableMap()
    for (key in itemProperties) {
        val items = result[key] as? JsonArray ?: continue
        result[key] = JsonArray(items.map { if (it is JsonObject) it.withItems(location) else it })
    }
    return JsonObject(result)
}

/** In the assets only a filePath can be given another way, as the resourceName of the same image or script. */
private fun JsonObject.withPaths(location: JSONLocation): JsonObject = when (location) {
    is JSONLocation.Folder -> replacing(pathProperties) { key, path -> key to absolutePath(path, location.path) }
    is JSONLocation.Assets -> replacing(listOf("filePath")) { _, path -> "resourceName" to assetPath(path, location.path) }
}

/** With each string of [keys] replaced by the key and value [change] gives for it; kept where the value is null. */
private fun JsonObject.replacing(keys: List<String>, change: (String, String) -> Pair<String, String?>): JsonObject {
    var result: MutableMap<String, JsonElement>? = null
    for (key in keys) {
        val (newKey, newValue) = change(key, string(key) ?: continue)
        if (newValue == null) continue
        val changed = result ?: toMutableMap().also { result = it }
        changed.remove(key)
        changed[newKey] = JsonPrimitive(newValue)
    }
    return result?.let { JsonObject(it) } ?: this
}

private fun JsonObject.string(key: String): String? = (this[key] as? JsonPrimitive)?.takeIf { it.isString }?.contentOrNull

/**
 * Whether [path] is relative: not an absolute path, an address (a ":" before any "/"), "~", or a template's "$1", which
 * the row fills in later. A backslash first is a Windows path, as in the Swift version.
 */
private fun isRelativePath(path: String): Boolean =
    path.isNotEmpty() && path[0] !in "/\\~$" && ':' !in path.takeWhile { it != '/' && it != '\\' }

/** [path] in [folder], or null when it is not relative. */
private fun absolutePath(path: String, folder: String): String? =
    if (isRelativePath(path)) folder.trimEnd('/') + "/" + path else null

/** The name of the asset [path] in the asset folder [folder], or null when it is not relative or leaves the assets. */
private fun assetPath(path: String, folder: String): String? {
    if (!isRelativePath(path)) return null
    // The assets know no "." and "..".
    val parts = mutableListOf<String>()
    for (part in (folder.split('/') + path.split('/'))) {
        when (part) {
            "", "." -> Unit
            ".." -> if (parts.removeLastOrNull() == null) return null
            else -> parts += part
        }
    }
    return parts.joinToString("/").ifEmpty { null }
}
