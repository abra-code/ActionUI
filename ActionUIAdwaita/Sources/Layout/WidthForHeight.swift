// Sources/Layout/WidthForHeight.swift
/*
 How wide a row of a horizontal lazy stack is in a stack of a given height. SwiftUI offers such a
 row the stack's height and no width, and a picture scaled to fit is then as wide as its height
 makes it. GTK measures the other way, a height for a width: a picture's natural width is its
 image's own, so its row stayed that wide when the height left the picture smaller.

 - A picture that keeps its aspect ratio and is scaled (GTK_CONTENT_FIT_CONTAIN, shrinkable): the
   height times its aspect ratio, also past the image's own size, as SwiftUI's resizable image.
 - A ModifierBox: its element's width at the height its frame and padding leave, in the frame's
   width limits.
 - A VStack: its widest child. The children without such a picture keep their natural heights, and
   those with one share the rest.
 - An HStack: its children and gaps, each child at the stack's height. A ZStack: its widest child.
 - Anything else: its natural width.

 Only a row with such a picture in it is measured this way (follows); others keep their natural
 width, which no height changes.
*/

import CAdwaita

@MainActor
enum WidthForHeight {
    /// Whether `widget`'s width depends on the height it is given: it is, or holds, a picture
    /// scaled to fit, in views this can measure.
    static func follows(_ widget: WidgetPointer) -> Bool {
        if aspectRatio(widget) != nil { return true }
        if let box = box(widget) {
            guard box.layout.frame.horizontal.fixed == nil, box.layout.frame.horizontal.ideal == nil else { return false }
            return follows(box.element)
        }
        return children(widget).contains(where: follows)
    }

    /// The width of `widget` offered `height` and no width; at least its minimum.
    static func width(_ widget: WidgetPointer, height: Int) -> Int {
        let measured = Gtk.Widget(widget).measure(GTK_ORIENTATION_HORIZONTAL)
        guard follows(widget) else { return max(measured.natural, measured.minimum) }
        return max(fittedWidth(widget, height: max(height, 0)), measured.minimum)
    }

    private static func fittedWidth(_ widget: WidgetPointer, height: Int) -> Int {
        if let ratio = aspectRatio(widget) {
            // Rounded down: the picture's height for this width is then not above `height`.
            return Int(Double(height) * ratio)
        }
        if let (element, layout) = box(widget) {
            let frame = layout.frame.vertical
            var room = frame.fixed ?? height
            if let maximum = frame.maximum { room = min(room, maximum) }
            if let minimum = frame.minimum { room = max(room, minimum) }
            let padding = layout.padding.horizontal.total
            let content = max(width(element, height: room - layout.padding.vertical.total) + padding, 0)
            let minimum = max(Gtk.Widget(element).measure(GTK_ORIENTATION_HORIZONTAL).minimum + padding, 0)
            return layout.frame.horizontal.naturalSize(content: content, contentMinimum: minimum)
        }
        let children = children(widget)
        guard let stack = attached(on: widget, key: stackConfigurationKey) else {
            return children.map { width($0, height: height) }.max() ?? 0
        }
        let gaps = StackLayout.gaps(widget, children, stack).reduce(0, +)
        guard stack.axis == .vertical else {
            return children.reduce(gaps) { $0 + width($1, height: height) }
        }
        let following = children.filter(follows)
        let others = children.filter { !follows($0) }
        var room = height - gaps
        var widest = 0
        for child in others {
            let childWidth = width(child, height: height)
            widest = max(widest, childWidth)
            let size = Gtk.Widget(child).measure(GTK_ORIENTATION_VERTICAL, forSize: childWidth)
            room -= max(size.natural, size.minimum)
        }
        let share = max(room, 0) / max(following.count, 1)
        return following.reduce(widest) { max($0, width($1, height: share)) }
    }

    /// The aspect ratio (width over height) of the image a picture scales to fit; nil for another
    /// widget, and for a picture that fills or keeps its image's size.
    private static func aspectRatio(_ widget: WidgetPointer) -> Double? {
        guard Gtk.Widget(widget).isA(gtk_picture_get_type()) else { return nil }
        let picture = opaque(widget)
        guard gtk_picture_get_can_shrink(picture) != 0, gtk_picture_get_content_fit(picture) == GTK_CONTENT_FIT_CONTAIN,
              let paintable = gtk_picture_get_paintable(picture) else { return nil }
        let ratio = gdk_paintable_get_intrinsic_aspect_ratio(paintable)
        return ratio > 0 ? ratio : nil
    }

    /// A ModifierBox's element and layout; nil for another widget and for a box with a safe area
    /// inset view, which takes some of its height.
    private static func box(_ widget: WidgetPointer) -> (element: WidgetPointer, layout: BoxLayout)? {
        guard Gtk.Widget(widget).isA(ModifierBox.boxType()), !ModifierBox.hasInsetView(widget),
              let layout = attached(on: widget, key: boxLayoutKey),
              let content = layoutChildren(widget).first,
              let element = ModifierBox.layoutElement(inContent: content), !Group.spansStack(element) else { return nil }
        return (element, layout)
    }

    /// The children of a stack (VStack, HStack, ZStack); none for another widget and for a lazy
    /// stack, which fills the height.
    private static func children(_ widget: WidgetPointer) -> [WidgetPointer] {
        if let stack = attached(on: widget, key: stackConfigurationKey) {
            return stack.isLazy || Group.isFlattened(widget) ? [] : stackChildren(widget)
        }
        return attached(on: widget, key: zStackConfigurationKey) != nil ? stackChildren(widget) : []
    }
}
