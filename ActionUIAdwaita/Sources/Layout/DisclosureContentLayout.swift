// Sources/Layout/DisclosureContentLayout.swift
/*
 The holder of a DisclosureGroup's children column on GTK: it gives the column the frame SwiftUI
 gives a disclosure group's content, centered in the group's width, as wide as a stack child would
 be (its natural width, or all of the width up to its frame's maximum when a child expands) and as
 tall as the holder. The column clips what its children draw to that frame, as macOS cuts a
 child's shadow at the content's edges (measured on macOS 27: a shadow below a shape stops at the
 column's sides and bottom).
 Without the holder the column was as wide as the group, so a clip there would cut only above and
 below.
*/

import CAdwaita

nonisolated(unsafe) private var disclosureContentLayoutType: GType = 0

@MainActor
enum DisclosureContentLayout {
    /// A new holder with `column` in it, the column clipping its children.
    static func makeHolder(_ column: WidgetPointer) -> WidgetPointer {
        let holder = makeContainer(layoutType: layoutType())
        gtk_widget_set_overflow(column, GTK_OVERFLOW_HIDDEN)
        gtk_widget_set_parent(column, holder)
        return holder
    }

    /// The column in `holder`.
    static func column(_ holder: WidgetPointer) -> WidgetPointer? {
        gtk_widget_get_first_child(holder)
    }

    static func layoutType() -> GType {
        if disclosureContentLayoutType != 0 { return disclosureContentLayoutType }
        var info = GTypeInfo()
        info.class_size = guint16(MemoryLayout<GtkLayoutManagerClass>.size)
        info.instance_size = guint16(MemoryLayout<GtkLayoutManager>.size)
        info.class_init = { klass, _ in
            guard let klass else { return }
            let layoutClass = klass.assumingMemoryBound(to: GtkLayoutManagerClass.self)
            layoutClass.pointee.get_request_mode = { _, _ in GTK_SIZE_REQUEST_HEIGHT_FOR_WIDTH }
            layoutClass.pointee.measure = { _, widget, orientation, forSize, minimum, natural, minimumBaseline, naturalBaseline in
                guard let widget else { return }
                let size = MainActor.assumeIsolated { DisclosureContentLayout.measure(widget, orientation, forSize: Int(forSize)) }
                minimum?.pointee = Int32(clamping: size.minimum)
                natural?.pointee = Int32(clamping: size.natural)
                minimumBaseline?.pointee = -1
                naturalBaseline?.pointee = -1
            }
            layoutClass.pointee.allocate = { _, widget, width, height, _ in
                guard let widget else { return }
                MainActor.assumeIsolated { DisclosureContentLayout.allocate(widget, width: Int(width), height: Int(height)) }
            }
        }
        disclosureContentLayoutType = g_type_register_static(gtk_layout_manager_get_type(), "ActionUIDisclosureContentLayout", &info, GTypeFlags(rawValue: 0))
        return disclosureContentLayoutType
    }

    /// The column's width in a holder `width` wide.
    private static func columnWidth(_ column: WidgetPointer, width: Int) -> Int {
        let size = Gtk.Widget(column).measure(GTK_ORIENTATION_HORIZONTAL)
        let range: StackChild = Gtk.Widget(column).expands(GTK_ORIENTATION_HORIZONTAL)
            ? .expanding(minimum: size.minimum, cap: LayoutCaps.cap(column, GTK_ORIENTATION_HORIZONTAL))
            : .fixed(minimum: size.minimum, natural: size.natural)
        return range.size(offered: width)
    }

    private static func measure(_ widget: WidgetPointer, _ orientation: GtkOrientation, forSize: Int) -> (minimum: Int, natural: Int) {
        guard let column = layoutChildren(widget).first else { return (0, 0) }
        // Height for width: the column's height at the width allocate gives it.
        let columnForSize = orientation == GTK_ORIENTATION_VERTICAL && forSize >= 0 ? columnWidth(column, width: forSize) : -1
        let size = Gtk.Widget(column).measure(orientation, forSize: columnForSize)
        return (size.minimum, size.natural)
    }

    private static func allocate(_ widget: WidgetPointer, width: Int, height: Int) {
        guard let column = layoutChildren(widget).first else { return }
        let columnWidth = columnWidth(column, width: width)
        var origin = graphene_point_t(x: Float(StackSolver.centeredStart(length: columnWidth, available: width)), y: 0)
        gtk_widget_allocate(column, Int32(clamping: columnWidth), Int32(clamping: height), -1,
                            gsk_transform_translate(nil, &origin))
    }
}
