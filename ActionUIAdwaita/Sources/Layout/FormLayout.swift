// Sources/Layout/FormLayout.swift
/*
 The label column of a Form, as macOS lays out a Form (measured on macOS 27, the layout parity
 fixtures): the titles of its LabeledContent, Picker, Stepper, ColorPicker, switch Toggle, TextField
 and SecureField rows end at a column as wide as the widest title, the content of every row starts
 8 points after it (the row's own spacing), and a row without a title starts there too. With no
 titled row there is no column, and the rows start at the Form's leading edge. An empty title makes
 a column of 0, so the content starts at 8. A control whose title labelsHidden hides is a row
 without a title, and a checkbox Toggle's title stays beside its checkbox in the content column
 (measured).

 The column takes a title's trailing edge as its row lays the title out at the row's natural
 width (at the Form's width when that is narrower: a long title wraps), not the title's width
 alone (measured): a row's leading padding, or a frame wider than the
 row's content, which is centered in it, moves the title and the column with it, and a Group's or
 Section's padding does the same to the rows it goes on.

 A row that is a stack takes its label from the titled controls inside it (measured): a TextField
 after a 30-point Color in an HStack row ends its title, and so the column, at 30 + 8 + its title;
 several titles in one row make the average of where they end, stack by stack (labelEnd).

 Rows are 8 apart, but 5 above a row with text when the row above has none (rowGaps, measured).

 The Form is a VStack (StackLayout) that moves each row by its offset here: a row with a label by
 the column less where its label ends, any other row by the column plus 8. A Section's or
 Group's rows are the Form's own (stackChildren), so their titles line up with the Form's.
*/

import CAdwaita

/// Attached to a Form's widget.
@MainActor
final class FormConfiguration {}

let formConfigurationKey = AttachKey<FormConfiguration>("actionui-form")

/// Attached to the widget of an element that shows its title in a Form's label column.
@MainActor
final class LabeledRowMarker {
    enum Layout {
        /// A LabeledContent: a StackLayout HStack of the title and the content, centered in a
        /// row wider than they are.
        case stack
        /// A control (Picker, Stepper, ColorPicker, switch Toggle, a text field in a Form): a
        /// GtkBox whose first child is the title, packed at its start; a hidden title
        /// (labelsHidden) is no title.
        case box
    }

    let layout: Layout

    init(_ layout: Layout) {
        self.layout = layout
    }
}

let labeledRowMarkerKey = AttachKey<LabeledRowMarker>("actionui-labeled-row")

@MainActor
enum FormLayout {
    /// The leading offset of each of `children` (a stack's children as it lays them out) when
    /// `widget` is a Form `width` wide (nil: not known, as when it is measured); nil when it is not
    /// a Form. `atMinimum`: for the Form's minimum width, each row laid out at its minimum (a long
    /// title as narrow as its widest word), so the Form is not held wider than its one-line titles.
    ///
    /// Given a width, the column leaves every row the room it needs after it (laidWidths), and a row
    /// whose title wraps there is that wide (widthCaps), as macOS narrows it (form-long-title-wider-
    /// content-row: the long title's row ends before the Form's edge). At the minimum width this gives
    /// the minimum's column again: measure and allocation agree. (macOS gives a row less than its
    /// content's minimum in that case; here every row keeps it.)
    static func offsets(_ widget: WidgetPointer, _ children: [WidgetPointer], width: Int? = nil,
                        atMinimum: Bool = false) -> [Int]? {
        guard attached(on: widget, key: formConfigurationKey) != nil else { return nil }
        let gap = StackSolver.length(StackLayout.defaultSpacing)
        let sizes = children.map { Gtk.Widget($0).measure(GTK_ORIENTATION_HORIZONTAL) }
        let widths: [Int]
        if !atMinimum, let width {
            widths = laidWidths(children, sizes, width: width)
        } else {
            widths = sizes.map { atMinimum ? $0.minimum : $0.natural }
        }
        let titles = children.indices.map { roundedLabelEnd(children[$0], width: widths[$0]) }
        guard let column = titles.compactMap({ $0 }).max() else {
            return Array(repeating: 0, count: children.count)
        }
        return titles.map { title in title.map { column - $0 } ?? column + gap }
    }

    /// The width each of a Form's `children` (rows) takes at most when the Form is `width` wide: the
    /// width its title was laid out at, for a row whose title wraps there (it ends elsewhere than at
    /// the row's natural width); nil for the others, and when `widget` is not a Form.
    static func widthCaps(_ widget: WidgetPointer, _ children: [WidgetPointer], width: Int) -> [Int?]? {
        guard attached(on: widget, key: formConfigurationKey) != nil else { return nil }
        let sizes = children.map { Gtk.Widget($0).measure(GTK_ORIENTATION_HORIZONTAL) }
        let widths = laidWidths(children, sizes, width: width)
        return children.indices.map { index in
            guard widths[index] < sizes[index].natural,
                  let end = roundedLabelEnd(children[index], width: widths[index]),
                  end != roundedLabelEnd(children[index], width: sizes[index].natural) else { return nil }
            return widths[index]
        }
    }

    /// The width each row is laid out at in a Form `width` wide: its natural width, but no more than the
    /// Form's width less the most room any row needs after the column, plus its own room, so a long title
    /// wraps there and every row's content keeps its minimum. A row's room: its minimum width less where
    /// its title ends at that width (the gap and its content's minimum); with no title, the gap and all
    /// of its minimum.
    private static func laidWidths(_ children: [WidgetPointer], _ sizes: [Gtk.Measurement], width: Int) -> [Int] {
        let gap = StackSolver.length(StackLayout.defaultSpacing)
        let room = children.indices.map { index in
            roundedLabelEnd(children[index], width: sizes[index].minimum).map { sizes[index].minimum - $0 } ?? gap + sizes[index].minimum
        }
        let reserved = room.max() ?? 0
        return children.indices.map { index in
            min(sizes[index].natural, max(width - reserved + room[index], sizes[index].minimum))
        }
    }

    /// The space between each two of a Form's `children` (rows): its spacing (8), but 5 above a row
    /// with text when the row above has none, as SwiftUI spaces a Form by its text (measured on
    /// macOS 27: below a Color, a Text, a LabeledContent, a row holding a Picker and a Section's
    /// header are 5 down; below a row with text, and between rows without text, 8). nil when
    /// `widget` is not a Form.
    static func rowGaps(_ widget: WidgetPointer, _ children: [WidgetPointer], _ stack: StackConfiguration) -> [Int]? {
        guard attached(on: widget, key: formConfigurationKey) != nil else { return nil }
        var gaps = StackLayout.uniformGaps(children, stack)
        let hasText = children.map(hasTextBaseline)
        for index in gaps.indices where !hasText[index] && hasText[index + 1] {
            gaps[index] = min(gaps[index], StackSolver.length(Form.rowSpacingBelowNoText))
        }
        return gaps
    }

    /// Whether a row has text (a first text baseline, Baselines), at its natural size.
    private static func hasTextBaseline(_ row: WidgetPointer) -> Bool {
        let width = Gtk.Widget(row).measure(GTK_ORIENTATION_HORIZONTAL).natural
        let height = Gtk.Widget(row).measure(GTK_ORIENTATION_VERTICAL, forSize: width).natural
        return Baselines.first(row, width: width, height: height) != nil
    }

    /// Where a row's label ends in the row laid out `width` wide (labelEnd(_:width:)), rounded; nil
    /// when nothing in the row has a title. A title too long for the row wraps, and the column is as
    /// wide as its longest line (measured on macOS 27: form-long-title-column, every row's content
    /// at 247 of 300). It can be negative (a negative leading padding on a short title; measured:
    /// the column is then negative too, and the other rows' content starts 8 after it), so it is
    /// not a StackSolver length.
    private static func roundedLabelEnd(_ row: WidgetPointer, width: Int) -> Int? {
        labelEnd(row, width: width).map { Int($0.rounded(.toNearestOrAwayFromZero)) }
    }

    /// Where the label of `widget` laid out `width` wide ends, from its leading edge, as SwiftUI
    /// combines the alignment a Form lines its labels up on (measured on macOS 27):
    /// - a LabeledContent's or a control's title: where the title ends;
    /// - an HStack, VStack or ZStack: the average of its children's, each where the stack places
    ///   the child (SwiftUI averages an alignment several children give: two titles 64 and 188
    ///   points in make a column of 126);
    /// - through the boxes around them, so padding and frames move it.
    /// nil when nothing in it has a title. A Form inside does not count: it lines up its own rows.
    private static func labelEnd(_ widget: WidgetPointer, width: Int) -> Double? {
        var widget = widget
        var start = 0
        var width = width
        while attached(on: widget, key: boxLayoutKey) != nil {
            guard let content = ModifierBox.content(of: widget), let inner = ModifierBox.element(inContent: content) else { return nil }
            let placement = ModifierBox.elementPlacement(inBox: widget, width: width)
            start += placement.start
            width = placement.width
            widget = inner
        }
        if let marker = attached(on: widget, key: labeledRowMarkerKey) {
            return titleEnd(widget, marker, width: width).map { Double(start + $0) }
        }
        guard attached(on: widget, key: formConfigurationKey) == nil else { return nil }
        let children: [WidgetPointer]
        let placements: [(x: Int, width: Int)]
        if attached(on: widget, key: stackConfigurationKey) != nil {
            children = stackChildren(widget)
            placements = StackLayout.horizontalPlacements(widget, children, width: width)
        } else if attached(on: widget, key: zStackConfigurationKey) != nil {
            children = stackChildren(widget)
            placements = ZStackLayout.horizontalPlacements(widget, width: width)
        } else {
            return nil
        }
        let ends = zip(children, placements).compactMap { child, place in
            labelEnd(child, width: place.width).map { Double(place.x) + $0 }
        }
        guard !ends.isEmpty else { return nil }
        return Double(start) + ends.reduce(0, +) / Double(ends.count)
    }

    /// Where the title of a LabeledContent or a control `width` wide ends in it; nil when its
    /// title is hidden.
    private static func titleEnd(_ widget: WidgetPointer, _ marker: LabeledRowMarker, width: Int) -> Int? {
        if marker.layout == .box {
            guard let title = Gtk.Widget(widget).firstChild, title.isVisible else { return nil }
            return title.measure(GTK_ORIENTATION_HORIZONTAL).natural
        }
        guard let stack = attached(on: widget, key: stackConfigurationKey) else { return nil }
        // An HStack of the title and the content, centered in a row wider than they are.
        let children = stackChildren(widget)
        let widths = StackLayout.childWidths(widget, children, width: width)
        guard let title = widths.first else { return nil }
        let length = StackSolver.length(of: widths, gaps: StackLayout.gaps(widget, children, stack))
        return StackSolver.centeredStart(length: length, available: width) + title
    }
}
