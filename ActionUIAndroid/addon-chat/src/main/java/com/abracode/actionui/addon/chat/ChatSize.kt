package com.abracode.actionui.addon.chat

import androidx.compose.ui.layout.IntrinsicMeasurable
import androidx.compose.ui.layout.IntrinsicMeasureScope
import androidx.compose.ui.layout.LayoutModifier
import androidx.compose.ui.layout.Measurable
import androidx.compose.ui.layout.MeasureResult
import androidx.compose.ui.layout.MeasureScope
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp

/**
 * The chat takes all the room it is offered and scrolls inside. Where there is no limit, as in a ScrollView, it is as
 * large as a small window: a list cannot be laid out without a limit, and it cannot tell its size without being laid out.
 *
 * With [isShown] false, for a hidden chat, it keeps its room and is not placed, so that a touch reaches what is behind
 * it. The conversation goes on.
 */
internal data class ChatSize(val isShown: Boolean) : LayoutModifier {
    override fun MeasureScope.measure(measurable: Measurable, constraints: Constraints): MeasureResult {
        val width = if (constraints.hasBoundedWidth) constraints.maxWidth else maxOf(constraints.minWidth, freeWidth)
        val height = if (constraints.hasBoundedHeight) constraints.maxHeight else maxOf(constraints.minHeight, freeHeight)
        val placeable = measurable.measure(Constraints.fixed(width, height))
        return layout(width, height) { if (isShown) placeable.place(0, 0) }
    }

    override fun IntrinsicMeasureScope.minIntrinsicWidth(measurable: IntrinsicMeasurable, height: Int) = freeWidth

    override fun IntrinsicMeasureScope.maxIntrinsicWidth(measurable: IntrinsicMeasurable, height: Int) = freeWidth

    override fun IntrinsicMeasureScope.minIntrinsicHeight(measurable: IntrinsicMeasurable, width: Int) = freeHeight

    override fun IntrinsicMeasureScope.maxIntrinsicHeight(measurable: IntrinsicMeasurable, width: Int) = freeHeight

    private val Density.freeWidth get() = 320.dp.roundToPx()
    private val Density.freeHeight get() = 400.dp.roundToPx()
}
