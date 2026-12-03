package com.abracode.actionui.Helpers.Chart

import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject

/*
 A chart's plot style. The port of ChartLayout+PlotStyle.swift.

 A plot style is a layer of its own, over the axes: its background hides the gridlines and any
 category labels on y, the marks draw on it, and its opacity, corner radius and clip shape take all
 of that together. Its border draws square around the layer, padding moves the plot and its axes in
 from the border, and a frame sets the plot's size, centered in its room.

 Swift reads the properties through BaseModifiers (Core/Helpers/BaseModifiers.swift and
 ModifierParsing.swift). Android has no portable copy of it (ModifierResolver turns properties
 straight into Compose modifiers), so PlotModifiers below reads the few that a plot style uses, by
 the same rules: a value that is not usable is as if absent.
*/

/**
 * What a chartPlotStyle asks of the plot, read as any view's properties are. Shadow, offset and
 * foregroundStyle are not drawn.
 */
internal class ChartPlotStyle(properties: Map<String, JsonElement>) {
    private val modifiers = PlotModifiers(properties)
    val background: ColorSpec? = ColorSpec.parse(modifiers.background)
    /** The border's width and ink. */
    val border: Pair<Double, ChartInk>? = modifiers.border?.let { border ->
        border.width to ChartInk.color(ColorSpec.parse(border.color) ?: ColorSpec.named(ColorName.black))
    }
    private val radius: Double

    init {
        // A corner radius and a rounded clip shape both clip, so the larger shows.
        var radius = modifiers.cornerRadius ?: 0.0
        val clip = modifiers.clipShape
        if (clip is PlotModifiers.ClipShape.roundedRectangle) {
            radius = swiftMax(radius, swiftMin(clip.radiusX, clip.radiusY))
        }
        this.radius = swiftMax(radius, 0.0)
    }

    /**
     * The size a frame sets, centered in the plot's room even when larger than it. A minimum
     * or a maximum limits the room, and an ideal size changes nothing (measured on macOS 27).
     */
    fun framed(area: ChartRect): ChartRect {
        val frame = modifiers.frame ?: return area
        val width = size(area.width, frame.width, frame.minWidth, frame.maxWidth)
        val height = size(area.height, frame.height, frame.minHeight, frame.maxHeight)
        return ChartRect(area.x + (area.width - width) / 2, area.y + (area.height - height) / 2, width, height)
    }

    private fun size(room: Double, fixed: Double?, lowest: Double?, highest: Double?): Double {
        var size = fixed ?: room
        if (highest != null) size = swiftMin(size, highest)
        if (lowest != null) size = swiftMax(size, lowest)
        return if (size.isFinite() && size >= 0) size else room
    }

    fun padded(frame: ChartRect): ChartRect {
        val top: Double
        val leading: Double
        val bottom: Double
        val trailing: Double
        when (val padding = modifiers.padding) {
            null -> return frame
            is PlotModifiers.Padding.system -> {
                top = systemPadding
                leading = systemPadding
                bottom = systemPadding
                trailing = systemPadding
            }
            is PlotModifiers.Padding.uniform -> {
                top = padding.value
                leading = padding.value
                bottom = padding.value
                trailing = padding.value
            }
            is PlotModifiers.Padding.edges -> {
                top = padding.top
                leading = padding.leading
                bottom = padding.bottom
                trailing = padding.trailing
            }
        }
        // Padding past the frame leaves a point of plot, in the middle (measured on macOS 27).
        val width = swiftMax(frame.width - leading - trailing, 1.0)
        val height = swiftMax(frame.height - top - bottom, 1.0)
        return ChartRect(
            frame.x + (frame.width - width + leading - trailing) / 2,
            frame.y + (frame.height - height + top - bottom) / 2,
            width, height,
        )
    }

    /** null when the marks need no layer, so a chart without a style draws as it always did. */
    fun layer(frame: ChartRect): ChartPlotLayer? {
        val opacity = swiftMin(swiftMax(modifiers.opacity ?: 1.0, 0.0), 1.0)
        // A corner radius of 0 clips too (measured on macOS 27).
        val clips = modifiers.clipShape != null || modifiers.cornerRadius != null
        if (background == null && !(opacity < 1) && !clips) return null
        // The largest is half the short side, however large the radius.
        return ChartPlotLayer(frame, swiftMin(radius, swiftMin(frame.width, frame.height) / 2), opacity, clips)
    }

    private companion object {
        const val systemPadding = 16.0
    }
}

/** The view properties a plot style reads, by BaseModifiers' and ModifierParsing's rules. */
private class PlotModifiers(properties: Map<String, JsonElement>) {
    sealed interface Padding {
        /** "default": the platform's standard padding. */
        data object system : Padding
        data class uniform(val value: Double) : Padding
        data class edges(val top: Double, val leading: Double, val bottom: Double, val trailing: Double) : Padding
    }

    class Frame(
        val width: Double?,
        val height: Double?,
        val minWidth: Double?,
        val maxWidth: Double?,
        val minHeight: Double?,
        val maxHeight: Double?,
    )

    class Border(val color: String?, val width: Double)

    sealed interface ClipShape {
        data object rectangle : ClipShape
        data object circle : ClipShape
        data object capsule : ClipShape
        data object ellipse : ClipShape
        data class roundedRectangle(val radiusX: Double, val radiusY: Double) : ClipShape
    }

    val padding: Padding? = padding(properties["padding"])
    val frame: Frame? = frame(properties["frame"])
    val background: String? = properties["background"].asString
    val cornerRadius: Double? = properties["cornerRadius"].looseDouble
    val clipShape: ClipShape? = clipShape(properties["clipShape"])
    /** Only in 0...1. */
    val opacity: Double? = properties["opacity"].looseDouble?.takeIf { it in 0.0..1.0 }
    val border: Border? = border(properties["border"])

    private companion object {
        val fixedFrameKeys = listOf("width", "height")
        val flexibleFrameKeys = listOf("minWidth", "idealWidth", "maxWidth", "minHeight", "idealHeight", "maxHeight")

        fun padding(value: JsonElement?): Padding? {
            val dict = value.asObject
            if (dict != null) {
                val top = dict["top"].looseDouble
                val leading = dict["leading"].looseDouble
                val bottom = dict["bottom"].looseDouble
                val trailing = dict["trailing"].looseDouble
                if (top == null && leading == null && bottom == null && trailing == null) return null
                return Padding.edges(top ?: 0.0, leading ?: 0.0, bottom ?: 0.0, trailing ?: 0.0)
            }
            value.looseDouble?.let { return Padding.uniform(it) }
            if (value.asString?.lowercase() == "default") return Padding.system
            return null
        }

        fun frame(value: JsonElement?): Frame? {
            val dict = value as? JsonObject ?: return null
            val hasFixed = fixedFrameKeys.any { dict.has(it) }
            val hasFlexible = flexibleFrameKeys.any { dict.has(it) }
            if (hasFixed && hasFlexible) return null
            for (key in fixedFrameKeys + flexibleFrameKeys) {
                if (dict.has(key) && dict[key].looseDouble == null) return null
            }
            return Frame(
                width = dict["width"].looseDouble,
                height = dict["height"].looseDouble,
                minWidth = dict["minWidth"].looseDouble,
                maxWidth = dict["maxWidth"].looseDouble,
                minHeight = dict["minHeight"].looseDouble,
                maxHeight = dict["maxHeight"].looseDouble,
            )
        }

        fun border(value: JsonElement?): Border? {
            val dict = value as? JsonObject ?: return null
            val color = dict["color"].asString
            val width = dict["width"].looseDouble
            if ((dict.has("color") && color == null) || (dict.has("width") && width == null)) return null
            return Border(color, width ?: 1.0)
        }

        fun clipShape(value: JsonElement?): ClipShape? {
            val name = value.asString
            if (name != null) {
                return when (name) {
                    "rectangle" -> ClipShape.rectangle
                    "circle" -> ClipShape.circle
                    "capsule" -> ClipShape.capsule
                    "ellipse" -> ClipShape.ellipse
                    else -> null
                }
            }
            val dict = value as? JsonObject ?: return null
            if (dict["type"].asString != "roundedRectangle") return null
            dict["cornerRadius"].looseDouble?.let { return ClipShape.roundedRectangle(it, it) }
            val radiusX = dict["cornerRadiusX"].looseDouble
            val radiusY = dict["cornerRadiusY"].looseDouble
            if (radiusX != null && radiusY != null) return ClipShape.roundedRectangle(radiusX, radiusY)
            return null
        }
    }
}
