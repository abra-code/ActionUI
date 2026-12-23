package com.abracode.actionui.addon.diff

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUIRegistry
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LocalJSONContentOrigin
import com.abracode.actionui.Common.LocalWindowModel
import com.abracode.diffview.DiffView

/**
 * The ActionUI `Diff` add-on element for Android: the line differences between two texts, drawn by the DiffView
 * library (`com.abracode.diffview`). It mirrors the Apple add-on `Add-ons/ActionUIDiff`.
 *
 * Linking this module is all a client does: [DiffProvider] registers the element when the app starts.
 *
 * Sample JSON:
 * ```
 * {
 *   "type": "Diff",
 *   "id": 80,                      // Optional: positive id, for setElementProperty
 *   "properties": {
 *     "oldText": "func f() {}",    // Optional: the old side's text; wins over oldFile
 *     "newText": "func f() { g() }",
 *     "oldFile": "/path/to/old",   // Optional: the old side as a UTF-8 file of at most 4 MB
 *     "newFile": "/path/to/new",
 *     "contextLines": 3,           // Optional: unchanged lines around each change (default 3, 0 or more)
 *     "maxRenderedLines": 300      // Optional: lines drawn before the rest is counted (default 300, 1 or more)
 *   }
 * }
 * ```
 *
 * A file is read as the app itself reads one, so the path is one inside the app's storage or one the app has access
 * to. "~" is not expanded: an Android app has no home folder. A file that cannot be read shows a note in place of
 * the diff. The element has no value; `setElementProperty` changes any of its properties at run time.
 */
object DiffElement : ActionUIViewConstruction {

    /** Registers this object as the `Diff` element. Called by [DiffProvider] when the app starts. */
    fun register() {
        ActionUIRegistry.register("Diff", this)
    }

    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        val logger = LocalActionUILogger.current
        val config = remember(element.properties, logger) { resolveDiffConfig(element.properties, logger) }
        val sides = sides(element, config)
        if (sides == null) {
            Notes(listOf(LOADING_NOTE), modifier)
            return
        }
        val old = sides.old
        val new = sides.new
        if (old is DiffSide.Text && new is DiffSide.Text) {
            DiffView(
                old.text, new.text, modifier,
                contextLines = config.contextLines, maxRenderedLines = config.maxRenderedLines,
            )
        } else {
            Notes(listOf(old, new).filterIsInstance<DiffSide.Unreadable>().map { "Cannot read ${it.path}" }, modifier)
        }
    }

    /**
     * Both sides, at once when neither is a file. Files are read in the background: until they are read this is what
     * was drawn before, or null at first. Every host change to the element reads its files again, so setting the same
     * path again shows what the file holds now. A change cancels the read before it.
     */
    @Composable
    private fun sides(element: ActionUIElement, config: DiffConfig): Sides? {
        val logger = LocalActionUILogger.current
        val origin = LocalJSONContentOrigin.current
        val viewModel = LocalWindowModel.current?.viewModels?.get(element.id)
        var drawn by remember(viewModel, origin) { mutableStateOf<Sides?>(null) }

        val old = config.old
        val new = config.new
        if (old is DiffSource.Text && new is DiffSource.Text) {
            val sides = Sides(DiffSide.Text(old.text), DiffSide.Text(new.text))
            SideEffect { drawn = sides }
            return sides
        }
        LaunchedEffect(old, new, viewModel, viewModel?.mutationToken, origin, logger) {
            val readsFile = { path: String -> ActionUIModel.readsLocalFile(path, origin, logger) }
            drawn = Sides(loadDiffSide(old, "old", logger, readsFile), loadDiffSide(new, "new", logger, readsFile))
        }
        return drawn
    }
}

private data class Sides(val old: DiffSide, val new: DiffSide)

/** Lines of text in place of the diff, on the diff's own background. */
@Composable
private fun Notes(notes: List<String>, modifier: Modifier) {
    val secondary = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.6f)
    val style = MaterialTheme.typography.labelMedium.copy(
        fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Normal, letterSpacing = 0.sp,
    )
    Column(
        modifier
            .fillMaxWidth()
            .background(secondary.copy(alpha = 0.6f * 0.05f), RoundedCornerShape(6.dp))
            .padding(6.dp),
        verticalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        for (note in notes) {
            Text(note, color = secondary, style = style)
        }
    }
}

private const val LOADING_NOTE = "Loading\u2026"
