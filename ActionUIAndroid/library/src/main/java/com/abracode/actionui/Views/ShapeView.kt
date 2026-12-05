package com.abracode.actionui.Views

import androidx.compose.foundation.layout.Spacer as LayoutSpacer
import com.abracode.actionui.Common.fillOfferedOrIdeal
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.DrawStyle
import androidx.compose.ui.graphics.drawscope.Fill
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.unit.dp
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Helpers.LocalActionUIForegroundStyled
import com.abracode.actionui.Helpers.resolveShapePaint

/**
 * Shared rendering glue for the stateless shape elements - `Rectangle`,
 * `RoundedRectangle`, `Capsule`, `Circle`, `Ellipse` (each in its own file,
 * mirroring `ActionUI/Views/Rectangle.swift` and siblings).
 *
 * Every shape renders by drawing its geometry into a zero-content
 * [androidx.compose.foundation.layout.Spacer] via `Modifier.drawBehind`. This is
 * deliberately uniform and maps each SwiftUI shape onto the [DrawScope]
 * primitive with the **same geometry**, which is more faithful than reusing
 * Compose `Shape` objects (e.g. Compose's `CircleShape` degenerates to a capsule
 * on a non-square box, unlike SwiftUI `Circle`).
 *
 * `fill` / `stroke` / `strokeLineWidth` resolve through the shared
 * [resolveShapePaint] (`Helpers/ShapeStyleHelper.kt`); a stroke maps to a Compose
 * [Stroke] `DrawStyle`, a fill to [Fill]. Each shape builder only describes its
 * geometry by passing a [draw] lambda to [ShapeView].
 *
 * ## Sizing: a shape is greedy
 *
 * A SwiftUI shape accepts the full proposal - it expands to fill whatever its
 * parent offers. The `fillOfferedOrIdeal` below declares that greed in Compose terms;
 * without it the zero-content `Spacer` wraps to 0x0 inside a fixed `frame`'s
 * `wrapContentSize` (which hands the content *loose* constraints so natural-size
 * widgets like an M3 Button are never crushed - see `applyFrameContentAlignment`
 * in `ModifierResolver.kt`) and the shape draws nothing. Along an axis offered no
 * limit (height inside a vertical scroller) it takes SwiftUI's ideal size, 10.
 */
@Composable
internal fun ShapeView(
    element: ActionUIElement,
    modifier: Modifier,
    draw: DrawScope.(color: Color, style: DrawStyle) -> Unit
) {
    val props = element.properties
    val logger = LocalActionUILogger.current
    // SwiftUI fills an unstyled shape with its foreground style: an author's foregroundStyle on the
    // shape or an ancestor, else `.primary`, whose analog is onSurface.
    val colorScheme = MaterialTheme.colorScheme
    val defaultColor = if (LocalActionUIForegroundStyled.current) LocalContentColor.current else colorScheme.onSurface
    val paint = remember(props, colorScheme, defaultColor) { resolveShapePaint(props, defaultColor, logger, colorScheme) }

    LayoutSpacer(
        modifier = modifier.fillOfferedOrIdeal().drawBehind {
            val style: DrawStyle = paint.strokeWidthDp?.let { Stroke(it.dp.toPx()) } ?: Fill
            draw(paint.color, style)
        }
    )
}
