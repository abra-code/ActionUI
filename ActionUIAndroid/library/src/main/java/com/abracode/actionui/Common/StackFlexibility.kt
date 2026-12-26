package com.abracode.actionui.Common

import com.abracode.actionui.Helpers.clampFrameLength
import com.abracode.actionui.Helpers.clampLength
import com.abracode.actionui.Helpers.isCollapsed
import com.abracode.actionui.Views.isStackGroupSection
import com.abracode.actionui.Views.slotLeaf
import com.abracode.actionui.Views.stackSlots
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
 *     text field, segmented picker, slider, linear progress view or gauge only across (in width); a Spacer along its
 *     stack's axis; a Divider across its stack (the line a VStack draws is as wide as the stack), and
 *     outside one in its width only (a horizontal line, as SwiftUI's); a GroupBox with a title in
 *     width (one without a title as a container, below).
 *     The list follows the Linux renderer's, measured against SwiftUI.
 *  3. Its children: a container (a stack, a Group, a GroupBox, a ScrollView across its axes)
 *     expands where one of its children expands without a cap, as SwiftUI propagates flexibility.
 *
 * [stackHorizontal] is the axis of the stack the element is in (true: an HStack), null outside one.
 */
internal fun expandsAlong(element: ActionUIElement, horizontal: Boolean, stackHorizontal: Boolean?): Boolean {
    if (element.isCollapsed()) return false // it takes no room at all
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
        // A segmented Picker is as wide as it is offered, as a TextField (a UISegmentedControl fills its row
        // on iOS; StackLayout.kt, isWidthGreedyLeaf); the other styles keep their size.
        "Picker" -> if (horizontal && props.string("pickerStyle") == "segmented") return true
        // A bar gauge is as wide as it is offered; a circular one keeps its size.
        "Gauge" -> return horizontal && props.string("style")?.startsWith("accessoryCircular") != true
        // A lazy stack or grid takes the room across its axis, and along it only its content's: it offers
        // its children no limit there, so a flexible child takes its ideal size (measured on iOS,
        // lazyvstack-expanding-child: a Color in a LazyVStack is 10 tall and the LazyVStack too).
        "LazyVStack", "LazyVGrid" -> return horizontal
        "LazyHStack", "LazyHGrid" -> return !horizontal
        // A Grid takes the room it is offered along an axis where one of its cells does (its flexible
        // columns or rows share it, Views/Grid.kt sizeGridLines; measured on iOS, grid-in-hstack-shares).
        "Grid" -> return element.rows.orEmpty().flatten().any {
            expandsAlong(it, horizontal, stackHorizontal = null) && frameCap(it, horizontal) == null
        }
        // A GroupBox with a title takes the width it is offered; one without hugs its content unless a
        // child expands (measured on iOS: groupbox-titled-in-hstack, groupbox-untitled-in-hstack).
        "GroupBox" -> if (horizontal && props.string("title") != null) return true
        "Spacer" -> return stackHorizontal == null || stackHorizontal == horizontal
        // Across its stack; outside one a horizontal line, as SwiftUI's (Views/Divider.kt draws it so): it
        // fills its width only, so a frame or a grid row centers it rather than stretching it.
        "Divider" -> return if (stackHorizontal == null) horizontal else stackHorizontal != horizontal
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
        // A Section with no header is a Group in a stack (Views/Group.kt, stackSlots); outside one, a column.
        "Section" -> isStackGroupSection(element) && stackHorizontal == true
        "VStack", "LazyVStack", "GroupBox", "Form" -> false
        "Group" -> stackHorizontal
        else -> null
    }
    // Only a child that expands without a cap makes it expand: one capped by its frame stops the
    // container at its cap, as SwiftUI's stack does (measured to its natural size, the container
    // gives that child its cap).
    var children = element.children.orEmpty() + listOfNotNull(element.content, element.template)
    if (element.type !in CONTAINERS) return ActionUIRegistry.lookup(element.type)?.fillsOfferedRoom == true
    // A ZStack's Spacers make it expand only when it holds nothing else; beside another view they take no room
    // and the ZStack keeps that view's size (measured on iOS and macOS: spacer-in-zstack-fills,
    // zstack-spacer-beside-color). A Group's children are layers of their own (Views/Group.kt, stackSlots), as
    // the web's markExpansion reads them (layoutChildren).
    if (element.type == "ZStack") {
        val layers = stackSlots(children)
        if (layers.any { slotLeaf(it).type != "Spacer" }) children = layers.filter { slotLeaf(it).type != "Spacer" }
    }
    return children.any { expandsAlong(it, horizontal, childStack) && frameCap(it, horizontal) == null }
}

/**
 * The most a stack takes along an axis when the only children that expand there are capped (a frame
 * maximum, or a stack of such children), as SwiftUI's stack is flexible up to its children's caps
 * (measured on iOS: two VStacks each holding a Color capped at 200 share a 300-wide HStack 150 and
 * 150). Along the stack's own axis the children's sizes and the gaps between them; across it the
 * largest. A child counts by its cap or its fixed frame size, and the stack's own padding is added to
 * the sum. Null when the stack has no capped
 * child, has its own frame along the axis, is built from a template, or holds a child
 * whose size the tree does not give (text, a child with padding, a child with an ideal size):
 * measured to its natural size then, as before.
 */
internal fun stackCap(element: ActionUIElement, horizontal: Boolean): Float? = stackRange(element, horizontal)?.second

/**
 * [stackCap] with the stack's minimum first: its children's minimums (a capped child's frame
 * minimum, else 0) added the same way, as SwiftUI's stack is never smaller than they are (measured
 * on macOS: a VStack holding a Color framed 200 to 250 takes 200 of a 300-wide HStack beside a
 * Color, not half).
 */
internal fun stackRange(element: ActionUIElement, horizontal: Boolean): Pair<Float, Float>? {
    val stackAxisHorizontal: Boolean? = when (element.type) {
        "HStack" -> true
        "VStack", "GroupBox" -> false
        "ZStack" -> null
        else -> return null
    }
    // A GroupBox: its content is a VStack (Views/GroupBox.kt) inside the card's inset, under its title,
    // whose height the tree does not give. With a title it takes the width it is offered, past any cap.
    if (element.type == "GroupBox" && element.properties.string("title") != null) return null
    val props = element.properties
    val frame = props?.get("frame") as? JsonObject
    if (frame?.get(if (horizontal) "width" else "height") != null || frame?.get(if (horizontal) "maxWidth" else "maxHeight") != null) {
        return null
    }
    // Around the children, in the minimum and in the cap (a picture in a frame drawn as padding).
    val around = (props?.let { paddingAlong(it, horizontal) } ?: 0f) + if (element.type == "GroupBox") 2 * GROUP_BOX_INSET else 0f
    // A template's rows replace the children (HStack, VStack, ZStack) and are known only when shown.
    if (element.template != null) return null
    // No part of the cap and no gap, as in the stack (Views/Group.kt, stackSlots): an EmptyView, a collapsed view.
    val children = element.children.orEmpty().filter { it.type != "EmptyView" && !it.isCollapsed() }
    if (children.isEmpty()) return null
    var anyCapped = false
    val ranges = children.map { child ->
        if (child.properties?.get("padding") != null) return null
        val childFrame = child.properties?.get("frame") as? JsonObject
        // An ideal size: SwiftUI sizes such a stack from its children's ideals (fixtures
        // hstack-ideal-*), which its natural measurement gives; not a cap.
        if (childFrame?.get(if (horizontal) "idealWidth" else "idealHeight") != null) return null
        val fixed = (childFrame?.get(if (horizontal) "width" else "height") as? JsonPrimitive)?.doubleOrNull?.let(::clampFrameLength)?.toFloat()
        val nested = if (fixed == null) stackRange(child, horizontal) else null
        when {
            fixed != null -> fixed to fixed
            nested != null -> {
                anyCapped = true
                nested
            }
            expandsAlong(child, horizontal, stackAxisHorizontal) -> {
                anyCapped = true
                val cap = frameCap(child, horizontal) ?: return null
                val minimum = (childFrame?.get(if (horizontal) "minWidth" else "minHeight") as? JsonPrimitive)?.doubleOrNull?.let(::clampFrameLength)?.toFloat()
                (minimum ?: 0f) to cap
            }
            else -> return null
        }
    }
    if (!anyCapped) return null
    if (stackAxisHorizontal != horizontal) return ranges.maxOf { it.first } + around to ranges.maxOf { it.second } + around
    // Along the stack: the gaps too. An HStack given no spacing has SwiftUI's default, but none next to
    // a Spacer's edge (stackGaps, spacerAtEdge; measured on macOS: none next to a Spacer with a frame either).
    val given = (props?.get("spacing") as? JsonPrimitive)?.doubleOrNull?.let(::clampLength)?.toFloat()
    val spacing = given ?: if (stackAxisHorizontal == true || element.type == "GroupBox") DEFAULT_STACK_SPACING.value else 0f
    val gaps = (0 until children.size - 1).sumOf { i ->
        val besideSpacer = given == null &&
            (spacerAtEdge(children[i], horizontal, leading = false) || spacerAtEdge(children[i + 1], horizontal, leading = true))
        (if (besideSpacer) 0f else spacing).toDouble()
    }.toFloat()
    return ranges.sumOf { it.first.toDouble() }.toFloat() + gaps + around to
        ranges.sumOf { it.second.toDouble() }.toFloat() + gaps + around
}

/**
 * The least width a GroupBox with a title takes in an HStack: its widest child that the tree sizes (a
 * fixed width, a frame minimum, a stack's minimum) plus the inset on both sides, as SwiftUI never makes it
 * narrower than its content (measured on iOS, groupbox-titled-min-width: content 150 wide gives 182 of a
 * 200-wide row). Its own padding adds to it (inside its frame); a finite frame maximum caps it, and a frame
 * width or minimum replaces it, as SwiftUI's frame answers so (measured on macOS: a titled GroupBox 160 wide
 * framed maxWidth 100 is 100 at any offer, framed minWidth 50 is 50 when offered nothing). Null for one
 * without a title (stackRange sizes it), along a vertical axis, built from a template, or when no child
 * gives a width.
 */
internal fun titledGroupBoxMinimum(element: ActionUIElement, horizontal: Boolean): Float? {
    if (element.type != "GroupBox" || !horizontal || element.properties.string("title") == null) return null
    val frame = element.properties?.get("frame") as? JsonObject
    if (frame?.get("width") != null || frame?.get("minWidth") != null || element.template != null) return null
    val widths = element.children.orEmpty().filterNot { it.isCollapsed() }.mapNotNull { child ->
        val childFrame = child.properties?.get("frame") as? JsonObject
        val fixed = (childFrame?.get("width") as? JsonPrimitive)?.doubleOrNull?.let(::clampFrameLength)?.toFloat()
        val minimum = (childFrame?.get("minWidth") as? JsonPrimitive)?.doubleOrNull?.let(::clampFrameLength)?.toFloat()
        fixed ?: minimum ?: stackRange(child, horizontal = true)?.first ?: titledGroupBoxMinimum(child, horizontal = true)
    }
    val least = widths.maxOrNull()?.let { it + 2 * GROUP_BOX_INSET + (element.properties?.let { paddingAlong(it, true) } ?: 0f) }
        ?: return null
    return frameCap(element, horizontal)?.let { minOf(it, least) } ?: least
}

/** A GroupBox's inset around its content (dp), the same on iOS (measured: content 16 in from each edge). */
internal const val GROUP_BOX_INSET = 16f

/** An element's finite frame maximum along an axis (dp): the most a flexible child takes. */
internal fun frameCap(element: ActionUIElement, horizontal: Boolean): Float? {
    val frame = element.properties?.get("frame") as? JsonObject ?: return null
    if (frame[if (horizontal) "width" else "height"] != null) return null
    return (frame[if (horizontal) "maxWidth" else "maxHeight"] as? JsonPrimitive)?.doubleOrNull?.let(::clampFrameLength)?.toFloat()
}

private fun JsonObject?.string(key: String): String? = (this?.get(key) as? JsonPrimitive)?.contentOrNull

/** Views that take all the room they are offered, in width and height. */
private val EXPANDS_BOTH = setOf(
    "Color", "Rectangle", "RoundedRectangle", "Circle", "Ellipse", "Capsule", "ShapeView",
    "Canvas", "Chart", "GeometryReader", "AdaptiveView", "List", "Table", "Form", "Map", "WebView", "VideoPlayer",
    "TextEditor", "TabView", "NavigationStack", "NavigationSplitView",
)

/** Views that take the room they are offered in width only. */
private val EXPANDS_ACROSS = setOf(
    "TextField", "SecureField", "Slider", "ContentUnavailableView", "DisclosureGroup", "LabeledContent",
    "ControlGroup",
)

/** Containers whose children decide whether they expand. */
private val CONTAINERS = setOf(
    "HStack", "VStack", "ZStack", "LazyHStack", "LazyVStack", "Group", "GroupBox", "Section",
    "ScrollView", "ScrollViewReader",
)
