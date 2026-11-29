// Sources/Layout/ZOrder.swift
/*
 zIndex on GTK. GTK draws a container's children in sibling order, the last on top, and picks
 (hit-tests) from the last back; it has no z-index of its own. So a container keeps its children in
 z order among its siblings: by zIndex, lowest first, equal values in the elements' order, as
 SwiftUI orders a container's children. Drawing and clicks follow it.

 - The layouts place the children in the elements' order, not the siblings': when the two differ,
   the container keeps the elements' order attached, and layoutChildren (and the grid's rows)
   read it.
 - A view's zIndex is recorded on its box (RenderNode.sync, from its base modifiers); a change
   syncs its parent again, which sorts again. Before a child's first sync, its element's own
   zIndex stands in.
 - A Group's zIndex orders the Group among its siblings; its children are ordered among
   themselves (Group+Adwaita). A background or overlay view's zIndex is not applied, as it never
   lifts a decoration past its element on Apple.
 - Assistive technologies follow the siblings, so they read the children in z order. Tab moves
   by position on the screen (GTK sorts focus geometrically), not by sibling order.
*/

import CAdwaita

/// A view's zIndex, recorded on its box. A box without one has zIndex 0.
@MainActor
final class BoxZIndex {
    var value: Double
    init(_ value: Double) { self.value = value }
}

/// A container's children in the elements' order, kept while it differs from the siblings'.
@MainActor
final class ElementOrder {
    var widgets: [WidgetPointer] = []
}

private let boxZIndexKey = AttachKey<BoxZIndex>("actionui-z-index")
private let elementOrderKey = AttachKey<ElementOrder>("actionui-element-order")

@MainActor
enum ZOrder {
    /// The zIndex as ordered: a value that is not finite counts as 0.
    private static func normalized(_ value: Double?) -> Double {
        guard let value, value.isFinite else { return 0 }
        return value
    }

    /// Records `zIndex` on `box`. True when it differs from what was recorded before (0 when
    /// nothing was): the box's container then sorts again.
    static func record(_ zIndex: Double?, on box: WidgetPointer) -> Bool {
        let value = normalized(zIndex)
        if let existing = attached(on: box, key: boxZIndexKey) {
            guard existing.value != value else { return false }
            existing.value = value
            return true
        }
        guard value != 0 else { return false }
        attach(BoxZIndex(value), to: box, key: boxZIndexKey)
        return true
    }

    /// The zIndex `node`'s box sorts by: the one its last sync recorded; before its first sync,
    /// its element's own, recorded now so that a different value at the sync sorts again.
    static func zIndex(of node: RenderNode) -> Double {
        let box: WidgetPointer = node.outerWidget
        if let recorded = attached(on: box, key: boxZIndexKey) {
            return recorded.value
        }
        let initial = normalized(node.element.properties.double(forKey: "zIndex"))
        _ = record(initial, on: box)
        return initial
    }

    /// Makes `children` (widgets in the elements' order, each with its zIndex) `container`'s
    /// children after `first` (nil: from the start), in z order, moving only those out of place,
    /// and keeps the elements' order for the layouts when it differs.
    static func place(_ children: [(widget: WidgetPointer, zIndex: Double)], in container: WidgetPointer,
                      after first: WidgetPointer? = nil) {
        let sorted = children.indices.sorted { left, right in
            children[left].zIndex != children[right].zIndex
                ? children[left].zIndex < children[right].zIndex
                : left < right
        }
        var previous = first
        for index in sorted {
            let widget = children[index].widget
            // Already in place: nothing to do (gtk_widget_insert_after would still relayout).
            if gtk_widget_get_parent(widget) != container || gtk_widget_get_prev_sibling(widget) != previous {
                gtk_widget_insert_after(widget, container, previous)
            }
            previous = widget
        }
        let inElementOrder = sorted.elementsEqual(children.indices)
        if let order = attached(on: container, key: elementOrderKey) {
            let widgets = inElementOrder ? [] : (first.map { [$0] } ?? []) + children.map(\.widget)
            if order.widgets != widgets {
                order.widgets = widgets
                gtk_widget_queue_resize(container)
            }
        } else if !inElementOrder {
            let order = ElementOrder()
            order.widgets = (first.map { [$0] } ?? []) + children.map(\.widget)
            attach(order, to: container, key: elementOrderKey)
            gtk_widget_queue_resize(container)
        }
    }

    /// `container`'s children in the elements' order: the siblings, or the order place kept. A
    /// kept widget that is no longer a child is left out, and a child it does not name follows
    /// in sibling order (only the widgets that are children are compared, none is dereferenced).
    static func elementOrder(_ container: WidgetPointer) -> [WidgetPointer] {
        let siblings = Gtk.Widget(container).children.map(\.pointer)
        guard let order = attached(on: container, key: elementOrderKey), !order.widgets.isEmpty else { return siblings }
        let current = Set(siblings)
        var result = order.widgets.filter { current.contains($0) }
        if result.count != siblings.count {
            let named = Set(result)
            result += siblings.filter { !named.contains($0) }
        }
        return result
    }
}
