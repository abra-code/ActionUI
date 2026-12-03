package com.abracode.actionui.Common

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull

/**
 * Whether an element takes the room it is offered along an axis, as SwiftUI's views do, read from
 * the element tree (a stack must know it before measuring: Compose measures a child once). A stack
 * shares its room among such children ([stackChildDataFor]) instead of letting the first one take
 * all of it.
 *
 * In order:
 *  1. Its frame: a fixed size along the axis does not expand; an infinite maximum does; a finite
 *     maximum expands up to it (the cap is the stack's to apply).
 *  2. Its type: a Color, a shape, a resizable image and the views that fill what they are given
 *     (List, ScrollView along its axes, a map, a web view, a text editor, ...) expand both ways; a
 *     text field, slider, linear progress view or gauge only across (in width); a Spacer along its
 *     stack's axis; a Divider across its stack (the line a VStack draws is as wide as the stack).
 *     The list follows the Linux renderer's, measured against SwiftUI.
 *  3. Its children: a container (a stack, a Group, a GroupBox, a ScrollView across its axes)
 *     expands where one of its children expands without a cap, as SwiftUI propagates flexibility.
 *
 * [stackHorizontal] is the axis of the stack the element is in (true: an HStack), null outside one.
 */
internal fun expandsAlong(element: ActionUIElement, horizontal: Boolean, stackHorizontal: Boolean?): Boolean {
    val props = element.properties
    val frame = props?.get("frame") as? JsonObject
    val fixedKey = if (horizontal) "width" else "height"
    val maxKey = if (horizontal) "maxWidth" else "maxHeight"
    fun frameValue(key: String) = frame?.get(key) as? JsonPrimitive
    val fixed = frameValue(fixedKey)
    if (fixed != null) return fixed.contentOrNull == "infinity"
    val maximum = frameValue(maxKey)
    if (maximum != null && (maximum.contentOrNull == "infinity" || maximum.doubleOrNull != null)) return true

    when (element.type) {
        in EXPANDS_BOTH -> return true
        in EXPANDS_ACROSS -> return horizontal
        // A bar is as wide as it is offered; a spinner (circular, or automatic without a value)
        // keeps its size.
        "ProgressView" -> return horizontal && when (props.string("progressViewStyle")) {
            "linear" -> true
            "circular" -> false
            else -> props?.get("value") != null
        }
        // A bar gauge is as wide as it is offered; a circular one keeps its size.
        "Gauge" -> return horizontal && props.string("style")?.startsWith("accessoryCircular") != true
        "LazyVStack", "LazyVGrid" -> if (horizontal) return true
        "LazyHStack", "LazyHGrid" -> if (!horizontal) return true
        "Spacer" -> return stackHorizontal == null || stackHorizontal == horizontal
        "Divider" -> return stackHorizontal == null || stackHorizontal != horizontal
        "Image", "AsyncImage" -> return props?.get("resizable")?.let { (it as? JsonPrimitive)?.booleanOrNull } == true
        "ScrollView" -> {
            val axis = props.string("axis") ?: "vertical"
            if (axis == "both" || (axis == "horizontal") == horizontal) return true
        }
    }

    // A container expands where a child does. Its children's stack is its own axis (a Group's is
    // the stack it is in).
    val childStack: Boolean? = when (element.type) {
        "HStack", "LazyHStack" -> true
        "VStack", "LazyVStack", "GroupBox", "Section", "Form" -> false
        "Group" -> stackHorizontal
        else -> null
    }
    // Only a child that expands without a cap makes it expand: one capped by its frame stops the
    // container at its cap, as SwiftUI's stack does (measured to its natural size, the container
    // gives that child its cap).
    val children = element.children.orEmpty() + listOfNotNull(element.content, element.template)
    if (element.type !in CONTAINERS) return false
    return children.any { expandsAlong(it, horizontal, childStack) && frameCap(it, horizontal) == null }
}

/** An element's finite frame maximum along an axis (dp): the most a flexible child takes. */
internal fun frameCap(element: ActionUIElement, horizontal: Boolean): Float? {
    val frame = element.properties?.get("frame") as? JsonObject ?: return null
    if (frame[if (horizontal) "width" else "height"] != null) return null
    return (frame[if (horizontal) "maxWidth" else "maxHeight"] as? JsonPrimitive)?.doubleOrNull?.toFloat()
}

private fun JsonObject?.string(key: String): String? = (this?.get(key) as? JsonPrimitive)?.contentOrNull

/** Views that take all the room they are offered, in width and height. */
private val EXPANDS_BOTH = setOf(
    "Color", "Rectangle", "RoundedRectangle", "Circle", "Ellipse", "Capsule", "ShapeView",
    "Canvas", "Chart", "GeometryReader", "List", "Form", "Table", "Map", "WebView", "VideoPlayer",
    "TextEditor", "TabView", "NavigationStack", "NavigationSplitView",
)

/** Views that take the room they are offered in width only. */
private val EXPANDS_ACROSS = setOf(
    "TextField", "SecureField", "Slider", "ContentUnavailableView", "DisclosureGroup",
)

/** Containers whose children decide whether they expand. */
private val CONTAINERS = setOf(
    "HStack", "VStack", "ZStack", "LazyHStack", "LazyVStack", "Group", "GroupBox", "Section",
    "ScrollView", "ScrollViewReader",
)
