package com.abracode.actionui.Helpers

import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.unit.IntSize
import kotlin.math.roundToInt

/**
 * Draws a decoded image whose own size is one dp per pixel, as SwiftUI shows an image file on iOS at one
 * point per pixel. Compose's BitmapPainter takes one screen pixel per image pixel, so an image that is not
 * resizable was a third of its size on a 3x screen. The density a PNG declares is not used, as UIKit does
 * not use it. [pixelsPerDp] is the screen's density.
 */
internal data class PixelPerDpPainter(private val image: ImageBitmap, private val pixelsPerDp: Float) : Painter() {
    private var alpha = 1f
    private var colorFilter: ColorFilter? = null

    override val intrinsicSize: Size
        get() = Size(image.width * pixelsPerDp, image.height * pixelsPerDp)

    override fun DrawScope.onDraw() {
        drawImage(
            image,
            dstSize = IntSize(size.width.roundToInt(), size.height.roundToInt()),
            alpha = alpha,
            colorFilter = colorFilter,
        )
    }

    override fun applyAlpha(alpha: Float): Boolean {
        this.alpha = alpha
        return true
    }

    override fun applyColorFilter(colorFilter: ColorFilter?): Boolean {
        this.colorFilter = colorFilter
        return true
    }
}
