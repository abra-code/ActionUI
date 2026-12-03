// Sources/Elements/List+Sections.swift
/*
 A Section or a Group among a List's children on GTK: its children are the List's own rows, as
 SwiftUI makes them (measured on macOS 27): each child is a row of its own, at the row's leading
 edge and selectable by its id, and a Section's header is a line of text above its first row. A
 Group adds its rows with nothing between them.

 - The Section (or Group) keeps its children's nodes and puts each child's box in a child box of
   its own (a ModifierBox with the element's modifiers, as Group's child boxes take them), which it
   holds here (ListSectionRows) instead of placing it in its widget. The List puts those boxes in
   its rows (List.placeRows), after the Section has synced (its children are synced after it) and
   whenever its content changes.
 - The header is the Section's own box, holding its header label, shown as GTK's header of the
   Section's first row (gtk_list_box_row_set_header): not a row, so it is not selected, has no
   index among the rows, and takes no line of its own from the list box (its rule draws one). A
   Group's box, or an untitled Section's, is there too, empty and 0 tall: the element's box is
   shown with its rows, so its onAppearActionID and onDisappearActionID fire as before.
 - A template Section's rows all have the template's element id, so a value naming that id selects
   the first of them (as for a List's own template rows shown as children: none are).
 - The header's place, measured on macOS 27 in a List: plain, a block two rows tall (48 points,
   the line below it included) from the line below the row before it, its text 8.5 points above
   its own line and as far in as the rows' text, 11 points bold in the secondary color (13 for the
   rows); sidebar, a block one row tall (32 points) with no line, its text 2 points left of the
   rows'. The List's rules (List.cellRules) follow those in pixels, a sidebar's block as tall as
   libadwaita's sidebar rows.

 Not yet: an empty Section shows no header (it has no first row to put it on) and its box is not
 shown; a Section's or Group's own context menu, hover, drop and background or overlay views reach
 no row (SwiftUI gives a Group's modifiers to each child); a Section or Group inside a Section or
 Group of the List is laid out as in a stack, in one row; in the grouped styles the header is
 inside the card (libadwaita has no section of a boxed list), and libadwaita's rounded bottom
 corners of the last row's highlight are square (its rule finds the last row by row:last-child,
 and the headers come after the rows among the list box's children).
*/

import CAdwaita

/// A Section's or Group's child boxes as List rows, in order, each with its own reference: they
/// live in the List's rows, not in the Section's widget.
@MainActor
final class ListSectionRows {
    final class Row {
        weak var node: RenderNode?
        let box: OwnedObject

        init(node: RenderNode, box: WidgetPointer) {
            self.node = node
            self.box = OwnedObject(retaining: box)
        }
    }

    var rows: [Row] = []
}

let listSectionRowsKey = AttachKey<ListSectionRows>("actionui-list-section-rows")

/// The header a List row shows above it (a Section's box), kept on the row for the list box's
/// header function.
@MainActor
final class ListRowHeader {
    let widget: WidgetPointer?

    init(_ widget: WidgetPointer?) {
        self.widget = widget
    }
}

let listRowHeaderKey = AttachKey<ListRowHeader>("actionui-list-row-header")

@MainActor
enum ListSections {
    /// The header's class: the List's rules (List.cellRules) place and style it.
    static let headerClass = "actionui-list-section-header"

    /// True when `node` is a Section or a Group whose children are a List's rows: a child of a
    /// List in the children form (a list box), not a background or overlay view.
    static func makesRows(_ node: RenderNode) -> Bool {
        guard node.renderer == Section.self || node.renderer == Group.self,
              node.decoration == nil, let parent = node.parent, parent.renderer == List.self else { return false }
        return parent.widgetKind == 0
    }

    /// The child boxes `node` (a Section or Group that makesRows) shows as the List's rows.
    static func rows(of node: RenderNode) -> [ListSectionRows.Row] {
        guard let widget = node.widget else { return [] }
        return attached(on: UnsafeMutableRawPointer(widget), key: listSectionRowsKey)?.rows ?? []
    }

    /// Syncs what `node` (a Section or Group that makesRows) shows, its children or its template
    /// instances, into child boxes it keeps for the List, with the element's box modifiers on each,
    /// and has the List place them in its rows. `header`: the box shows a header's text (a
    /// Section with one), which the List's rules give its place.
    static func sync(_ widget: WidgetPointer, _ node: RenderNode, header: Bool) {
        let owner = UnsafeMutableRawPointer(widget)
        let kept: ListSectionRows
        if let existing = attached(on: owner, key: listSectionRowsKey) {
            kept = existing
        } else {
            kept = ListSectionRows()
            attach(kept, to: owner, key: listSectionRowsKey)
        }
        Gtk.Widget(node.outerWidget).setCSSClass(headerClass, header)
        let modifiers = BaseModifiers(node.properties)
        let trigger = BoxAnimation.trigger(node, modifiers.animation)
        var rows: [ListSectionRows.Row] = []
        syncContent(node, rowsOwner: widget, insert: { child, _ in
            let row = kept.rows.first { $0.node === child } ?? ListSectionRows.Row(node: child, box: ModifierBox.wrap(child.outerWidget))
            ModifierBox.applyBoxModifiers(row.box.widget, modifiers,
                                          timing: BoxAnimation.timing(modifiers.animation, trigger: trigger, box: row.box.widget))
            rows.append(row)
        }, remove: { child in
            // The List takes the emptied box's row away when it places the rows again.
            if gtk_widget_get_parent(child.outerWidget) != nil {
                gtk_widget_unparent(child.outerWidget)
            }
        })
        kept.rows = rows
        // Untracked: what placeRows reads is the List's (its children, its selection, the other
        // Sections' headers), and the List's own sync tracks it; tracked here, every selection
        // change would sync each Section of the List again.
        if let list = node.parent {
            UntrackedReads.perform { List.placeRows(list) }
        }
    }

    /// Shows `row`'s header (ListRowHeader): the list box's header function, run for each row
    /// when its headers are invalidated. A header still shown above another row leaves it first.
    static func updateHeader(_ row: UnsafeMutablePointer<GtkListBoxRow>) {
        let wanted = attached(on: UnsafeMutableRawPointer(row), key: listRowHeaderKey)?.widget
        guard gtk_list_box_row_get_header(row) != wanted else { return }
        if let wanted, gtk_widget_get_parent(wanted) != nil, let box = gtk_widget_get_parent(typed(row)) {
            var index: Int32 = 0
            while let other = gtk_list_box_get_row_at_index(OpaquePointer(box), index) {
                if gtk_list_box_row_get_header(other) == wanted {
                    gtk_list_box_row_set_header(other, nil)
                    break
                }
                index += 1
            }
        }
        gtk_list_box_row_set_header(row, wanted)
    }
}
