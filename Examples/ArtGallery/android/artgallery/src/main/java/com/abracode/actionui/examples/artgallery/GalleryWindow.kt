// The gallery's window: what its actions do and what its elements show, by the ids in ../../shared. It is
// ../swift/GalleryWindow.swift, which the apps written in Swift share, in Kotlin.
//
// Each screen has a wide and a narrow arrangement and picks one by its own size, so nothing here knows about sizes.

package com.abracode.actionui.examples.artgallery

import android.util.Log
import com.abracode.actionui.Common.ActionUIModel
import java.io.IOException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONException

/** The ids in ../../shared. */
private object ID {
    const val STACK = 1
    const val PAINTING = 3
    const val SPINNER = 5
    const val CLOSED = 6
    const val SUBTITLE = 10
    const val PICTURES = 11
    const val PICTURE = 20
    const val ARTIST = 21
    const val TITLE = 22
    const val FACTS = 23
    const val STORY = 24
    const val STRIP = 25
    const val SLIDESHOW = 32
    const val SHARE = 33
}

private const val SLIDESHOW_INTERVAL = 8_000L

/** `scope` ends with the activity, and the request and the slideshow with it. */
class GalleryWindow(private val scope: CoroutineScope) {
    /** The name ActionUI knows the window by. */
    val uuid = "ArtGallery"

    private var paintings = emptyList<Painting>()
    private var current = 0
    private var isLoading = false
    private var paintingLoaded = false
    private var slideshow: Job? = null

    init {
        // An action from a template row has the row's index in viewPartID.
        on("gallery.load") { load() }
        on("wall.loaded") { fillWall() }
        on("painting.loaded") {
            paintingLoaded = true
            fillPainting()
        }
        on("painting.open") { row -> open(row) }
        on("strip.open") { row -> show(stripStart + row) }
        on("painting.previous") { show(current - 1) }
        on("painting.next") { show(current + 1) }
        on("painting.slideshow") { toggleSlideshow() }
    }

    private fun on(action: String, handler: (row: Int) -> Unit) {
        ActionUIModel.registerActionHandler(action) { _, _, _, viewPartID, _ -> handler(viewPartID) }
    }

    fun load() {
        if (paintings.isNotEmpty() || isLoading) return
        isLoading = true
        setHidden(ID.CLOSED, true)
        setHidden(ID.SPINNER, false)
        scope.launch {
            try {
                paintings = Gallery.load()
            } catch (e: IOException) {
                Log.w("ArtGallery", "no paintings", e)
            } catch (e: JSONException) {
                Log.w("ArtGallery", "no paintings", e)
            }
            isLoading = false
            setHidden(ID.SPINNER, true)
            setHidden(ID.CLOSED, paintings.isNotEmpty())
            fillWall()
        }
    }

    private fun open(index: Int) {
        if (index !in paintings.indices) return
        current = index
        // The first time, the page is not loaded yet: it is filled when it reports painting.loaded.
        if (paintingLoaded) fillPainting()
        ActionUIModel.setElementState(uuid, ID.STACK, "navigationPath", listOf(ID.PAINTING))
    }

    /** Shows another painting, going around at both ends. By hand, it ends the slideshow. */
    private fun show(index: Int, bySlideshow: Boolean = false) {
        if (paintings.isEmpty()) return
        if (!bySlideshow) stopSlideshow()
        current = index.mod(paintings.size)
        fillPainting()
    }

    // The slideshow

    private fun toggleSlideshow() {
        if (slideshow != null) {
            stopSlideshow()
            return
        }
        setProperty(ID.SLIDESHOW, "systemImage", "pause.fill")
        slideshow = scope.launch {
            while (true) {
                delay(SLIDESHOW_INTERVAL)
                // Going back to the wall ends it.
                val path = ActionUIModel.getElementState(uuid, ID.STACK, "navigationPath") as? List<*>
                if (path.isNullOrEmpty()) {
                    stopSlideshow()
                    return@launch
                }
                show(current + 1, bySlideshow = true)
            }
        }
    }

    /** Also when the app leaves the screen: it would go on loading pictures nobody sees. */
    fun stopSlideshow() {
        val running = slideshow ?: return
        slideshow = null
        setProperty(ID.SLIDESHOW, "systemImage", "play.fill")
        running.cancel()
    }

    // Filling the screens

    private fun fillWall() {
        if (paintings.isEmpty()) return
        set(ID.SUBTITLE, "${paintings.size} paintings from the Art Institute of Chicago")
        ActionUIModel.setElementRows(uuid, ID.PICTURES, paintings.map { listOf(it.pictureURL, it.artist, it.title, it.date) })
    }

    private fun fillPainting() {
        val painting = paintings.getOrNull(current) ?: return
        set(ID.PICTURE, painting.pictureURL)
        set(ID.ARTIST, painting.artist.uppercase())
        set(ID.TITLE, painting.title)
        set(ID.FACTS, listOf(painting.date, painting.medium).filter { it.isNotEmpty() }.joinToString("  -  "))
        set(ID.STORY, painting.story)
        setProperty(ID.SHARE, "item", painting.pageURL)
        // Only the wide arrangement shows the strip, but it can be filled at any time.
        ActionUIModel.setElementRows(uuid, ID.STRIP, (stripStart until stripStart + stripCount).map {
            listOf(paintings[it].thumbnailURL, (it == current).toString())
        })
    }

    /** The strip shows the current painting and its neighbors. */
    private val stripCount get() = minOf(9, paintings.size)
    private val stripStart get() = (current - stripCount / 2).coerceIn(0, paintings.size - stripCount)

    private fun set(id: Int, value: String) = ActionUIModel.setElementValue(uuid, id, value = value)

    private fun setHidden(id: Int, hidden: Boolean) = setProperty(id, "hidden", hidden)

    private fun setProperty(id: Int, name: String, value: Any) = ActionUIModel.setElementProperty(uuid, id, name, value)
}
