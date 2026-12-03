// Sources/Layout/FittedWidth.swift
/*
 How wide a view is when its parent offers it a width, where that is less than the offer: SwiftUI
 asks a view its size for a proposal (sizeThatFits), and a Text that wraps is as wide as its
 longest line at the proposed width, not as the proposal (measured on macOS 27: a wrapped Text's
 background, border and bubble end at its longest line; WinUI's TextBlock measures the same way).
 GTK's measure has no such question: a wrapping GtkLabel's natural width is its text on one line,
 so a parent gave it all it offered.

 - A wrapping label: its text laid out at the offered width (a copy of its Pango layout), as wide
   as the longest line. Laid out again at that width it breaks at the same places: each line still
   fits, and the word after it did not fit even in the wider offer.
 - A ModifierBox without a frame across (and no safe area inset view): its padding and its
   element's fitted width (ModifierBox.fittedWidth). A frame sets the box's width itself; inside
   it, the element is fitted and placed by the frame's alignment (ModifierBox.elementSize).
 - A VStack: its widest child, fitted; an HStack without a child that expands across: its fitted
   children and gaps, when shared out of that width they keep their widths (else the offer;
   StackLayout.fittedWidth). A lazy stack takes all it is offered. A ZStack:
   its widest child (ZStackLayout.fittedWidth).
 - Anything else: the offer, as before.

 Parents that place children by what they are offered ask it: VStack, HStack (an expanding child,
 a Spacer, takes what a fitted child leaves, as SwiftUI's HStack offers the most flexible child
 the rest), ZStack, a List row, and a box's frame. Others (a Grid's cells, a ScrollView's content,
 a window's root) still give a wrapping Text all of it; there the label places its lines by
 Text.boxPosition.
*/

import CAdwaita

/// The last fitted width of a label, attached to it: layout passes ask the same question many
/// times. The label replaces its layout object when its text, attributes or style change; the
/// cache holds a reference to the one it measured, so a new layout never takes its address.
@MainActor
private final class FittedLabelCache {
    var layout: OpaquePointer?
    var heldLayout: OwnedObject?
    var natural = -1
    var given = -1
    var width = 0
}

private let fittedLabelCacheKey = AttachKey<FittedLabelCache>("actionui-fitted-label")

@MainActor
enum FittedWidth {
    /// How wide `widget` is when its parent gives it `width` (what the parent would allocate it
    /// without asking): at most `width`.
    static func width(_ widget: WidgetPointer, given width: Int) -> Int {
        guard width > 0 else { return width }
        let view = Gtk.Widget(widget)
        if view.isA(gtk_label_get_type()) {
            return gtk_label_get_wrap(opaque(widget)) != 0 ? labelWidth(widget, given: width) : width
        }
        if view.isA(ModifierBox.boxType()) {
            return ModifierBox.fittedWidth(widget, given: width)
        }
        if attached(on: widget, key: stackConfigurationKey) != nil {
            return StackLayout.fittedWidth(widget, given: width)
        }
        if attached(on: widget, key: zStackConfigurationKey) != nil {
            return ZStackLayout.fittedWidth(widget, given: width)
        }
        return width
    }

    /// A wrapping label's longest line at `given` (its own padding added: what its measure adds
    /// to the text's width on one line), or `given` when the text fits on one line there.
    private static func labelWidth(_ label: WidgetPointer, given: Int) -> Int {
        let measured = Gtk.Widget(label).measure(GTK_ORIENTATION_HORIZONTAL)
        guard given < measured.natural, let source = gtk_label_get_layout(opaque(label)) else { return given }
        let owner = UnsafeMutableRawPointer(label)
        let cache: FittedLabelCache
        if let existing = attached(on: owner, key: fittedLabelCacheKey) {
            cache = existing
        } else {
            cache = FittedLabelCache()
            attach(cache, to: owner, key: fittedLabelCacheKey)
        }
        if cache.layout == source, cache.natural == measured.natural, cache.given == given {
            return cache.width
        }
        guard let layout = pango_layout_copy(source) else { return given }
        defer { g_object_unref(UnsafeMutableRawPointer(layout)) }
        // The lines' own widths: left aligned, not justified (a centered line would be measured
        // from the layout's leading edge).
        pango_layout_set_alignment(layout, PANGO_ALIGN_LEFT)
        pango_layout_set_justify(layout, 0)
        pango_layout_set_width(layout, -1)
        let extra = max(measured.natural - logicalWidth(layout), 0)
        let room = max(given - extra, 1)
        pango_layout_set_width(layout, Int32(clamping: room * Int(PANGO_SCALE)))
        let width = min(given, max(logicalWidth(layout) + extra, measured.minimum))
        if cache.layout != source {
            cache.heldLayout = OwnedObject(retaining: source)
            cache.layout = source
        }
        cache.natural = measured.natural
        cache.given = given
        cache.width = width
        return width
    }

    /// The layout's logical width in whole pixels, rounded up so the lines still fit in it.
    private static func logicalWidth(_ layout: OpaquePointer) -> Int {
        var logical = PangoRectangle()
        pango_layout_get_extents(layout, nil, &logical)
        let scale = Int(PANGO_SCALE)
        return (Int(logical.width) + scale - 1) / scale
    }
}
