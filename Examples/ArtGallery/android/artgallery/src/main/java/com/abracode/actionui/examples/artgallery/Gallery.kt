// The paintings: the data, and the one request that gets them. Nothing here knows about ActionUI.
//
// They come from the Art Institute of Chicago's public API (https://api.artic.edu/docs), which needs no key. The same as
// ../swift/Gallery.swift, which the apps written in Swift share.

package com.abracode.actionui.examples.artgallery

import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject

data class Painting(
    val id: Int,
    val title: String,
    val artist: String,
    val date: String,
    val medium: String,
    val story: String,
    val imageID: String,
) {
    // 843 and 200 pixels wide are sizes the museum's image server keeps ready.
    val pictureURL get() = "https://www.artic.edu/iiif/2/$imageID/full/843,/0/default.jpg"
    val thumbnailURL get() = "https://www.artic.edu/iiif/2/$imageID/full/200,/0/default.jpg"
    val pageURL get() = "https://www.artic.edu/artworks/$id"
}

object Gallery {
    // Paintings the museum marks as both highlights and in the public domain, and that have a short story. The short
    // story and the facts are CC0; the API's longer "description" is not, so it is not requested.
    private const val QUERY = """
        {
          "limit": 100,
          "fields": ["id", "title", "artist_title", "date_display", "medium_display", "short_description", "image_id",
                     "is_public_domain"],
          "query": { "bool": { "must": [
            { "term": { "is_public_domain": true } },
            { "term": { "is_boosted": true } },
            { "term": { "classification_titles.keyword": "painting" } },
            { "exists": { "field": "short_description" } },
            { "exists": { "field": "image_id" } }
          ] } }
        }
    """

    suspend fun load(): List<Painting> = withContext(Dispatchers.IO) {
        val connection = URL("https://api.artic.edu/api/v1/artworks/search").openConnection() as HttpURLConnection
        try {
            connection.requestMethod = "POST"
            connection.connectTimeout = 15_000
            connection.readTimeout = 30_000
            connection.doOutput = true
            connection.setRequestProperty("Content-Type", "application/json")
            connection.outputStream.use { it.write(QUERY.toByteArray()) }
            if (connection.responseCode != 200) throw IOException("the museum answered ${connection.responseCode}")
            paintings(connection.inputStream.bufferedReader().use { it.readText() })
        } finally {
            connection.disconnect()
        }
    }

    fun paintings(reply: String): List<Painting> {
        val artworks = JSONObject(reply).getJSONArray("data")
        return (0 until artworks.length()).map { artworks.getJSONObject(it) }.mapNotNull { artwork ->
            // The API sends null for what it does not know.
            fun text(name: String) = if (artwork.isNull(name)) null else artwork.getString(name)
            val imageID = text("image_id")
            val story = text("short_description")
            if (!artwork.optBoolean("is_public_domain") || imageID.isNullOrEmpty() || story.isNullOrEmpty()) return@mapNotNull null
            Painting(
                id = artwork.getInt("id"),
                title = text("title") ?: "Untitled",
                artist = text("artist_title") ?: "Unknown artist",
                date = text("date_display") ?: "",
                medium = text("medium_display") ?: "",
                // Some stories put titles in HTML emphasis, <em>The Bath</em>; the tags are left out.
                story = story.replace(Regex("</?[A-Za-z]+>"), ""),
                imageID = imageID,
            )
        }
    }
}
