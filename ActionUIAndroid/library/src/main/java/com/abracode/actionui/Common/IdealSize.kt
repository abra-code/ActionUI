package com.abracode.actionui.Common

import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.layout
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/** SwiftUI's ideal size for a Color or a shape on each axis: what it takes along an axis offered no limit. */
internal val SHAPE_IDEAL_SIZE = 10.dp

/**
 * Fills what it is offered, as fillMaxSize does, and takes SwiftUI's ideal size ([SHAPE_IDEAL_SIZE]) along
 * an axis offered no limit, as a SwiftUI Color or shape does in a ScrollView or a lazy stack (measured on
 * iOS, fixtures scrollview-vertical-content, lazyvstack-expanding-child). fillMaxSize took the minimum
 * there, usually 0, and the view was not drawn. A Spacer filling a ZStack passes its minLength as [idealSize].
 */
internal fun Modifier.fillOfferedOrIdeal(idealSize: Dp = SHAPE_IDEAL_SIZE): Modifier = layout { measurable, constraints ->
    val ideal = idealSize.roundToPx()
    val width = if (constraints.hasBoundedWidth) constraints.maxWidth else ideal.coerceAtLeast(constraints.minWidth)
    val height = if (constraints.hasBoundedHeight) constraints.maxHeight else ideal.coerceAtLeast(constraints.minHeight)
    val placeable = measurable.measure(Constraints.fixed(width, height))
    layout(width, height) { placeable.place(0, 0) }
}
