// Sources/Elements/List+Adwaita.swift
/*
 List on GTK: a GtkListBox in a GtkScrolledWindow (a GtkListView for the lazy forms), as greedy
 as SwiftUI's List (it shares a stack like a Color, measured: the list-in-hstack-shares and
 list-in-vstack-shares layout parity fixtures). Its three forms:

 - Rows (Form 1): one row per content row (setElementRows) whose first column is not empty,
   showing the first column in the cell itemType.viewType names: a Text; a Button at its natural
   width at the leading edge, taking the inherited buttonStyle, whose click fires itemType.actionID
   with the text (or with the row's index in the content for actionContext rowIndex); an Image
   reading the text as itemType.dataInterpretation says, a symbol at Image's medium size or a file
   at its own size; an AsyncImage loading the text as a URL (RemoteImages), a spinner until it has
   loaded and also when it cannot be loaded, then the image scaled to the row's width (SwiftUI's
   cell: resizable, scaledToFit, a ProgressView placeholder). Selectable whether or not an
   actionID is set: a selection the user makes becomes the value (the row's columns) and fires
   actionID (Core RowSelection); a double click (or Return) fires doubleClickActionID with the
   row's index in the content. Made lazily, in a GtkListView, as rows come into view
   (List+LazyRows.swift).
 - Children (Form 2): one row per child element's box. With an actionID, selectable: the value is
   the selected child's id as text, and actionID fires with the id as its context; without one,
   the rows are not selectable and the children handle their own input.
 - Template (Form 3): one row per content row, the template element shown with the row's data
   ($1 is its first column), selected and activated as rows are. A row whose data or place changes
   is made again; the others keep their widgets. Made lazily as the rows form is.

 The value selects its row when a host sets it; a rows change keeps the selection on its row
 (Core). Styles: automatic, inset and plain show rows separated by lines (none below the last
 row), as macOS draws them; sidebar uses libadwaita's navigation-sidebar; grouped and insetGrouped
 a card: libadwaita's boxed-list in the children form (a GtkListBox, the only list it draws one
 for), drawn by the rows themselves in the lazy forms (cardRules): each row paints the card's
 color and its line, the list's first and last rows (classes LazyListRows sets by position) the
 rounded ends, and the last row the card's shadow below it. libadwaita's shadow on the other
 sides falls outside the scrolled window, which cuts it, so a list box shows none there either.
 Row styling applies to the rows of every form, as on macOS (rowMetrics): listRowBackground fills
 a row that is not selected; listRowSeparator hidden takes the lines away, visible shows them in
 the sidebar too; listRowSeparatorTint colors them; listRowInsets sets the space around a row's
 content.

 onRefreshActionID does nothing (pull to refresh; desktops have none). A template row whose data
 changes is made again, so a control in it loses keyboard focus after a toggle (SwiftUI keeps rows
 by index).
*/

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import CAdwaita

/// A List's rows as last shown, attached to its scrolled window: the signal handlers map a row
/// back to its content row or child.
@MainActor
final class ListState {
    enum Mode {
        case rows, children, template
    }

    let box: WidgetPointer
    var mode = Mode.rows
    /// The content as drawn (rows mode), and the content index of each row shown.
    var drawnRows: [[String]] = []
    var shownIndices: [Int] = []
    /// The cell the rows show (rows mode), how an image cell reads its text, and each row's text as
    /// shown: a row whose text and cell are unchanged is left alone.
    var cellType = List.Props.ViewType.text
    var cellInterpretation = List.Props.DataInterpretation.systemName
    var cellTexts: [String] = []
    /// Whether the List's content may read a local file (LinkTrust.readsLocalFile for its node),
    /// set when the List is made; refusing until then.
    var readsFile: (String) -> Bool = { _ in false }
    /// The element id of each row's child (children mode).
    var childIDs: [Int] = []
    /// Each row's template instance (template mode).
    var rowNodes: [RenderNode] = []
    /// The list's environment when the rows were last updated: the rows are not child nodes, so
    /// the list's sync does not pass a changed environment on to them.
    var rowEnvironment = Environment()
    /// Whether a selection is the user's: GTK also selects the row focus moves onto.
    let input: UserInputWatch
    /// The lazy forms' rows, template or content rows (then `box` is their list view, not a
    /// GtkListBox); nil in the children form and the grouped styles.
    var lazy: LazyListRows?

    init(box: WidgetPointer) {
        self.box = box
        input = UserInputWatch(watching: box)
    }

    /// The list's widget was let go (the node replaced it when the style changed the form, or the
    /// node went): its template rows leave the tree with it.
    isolated deinit {
        for rowNode in rowNodes {
            rowNode.detach()
        }
    }
}

let listStateKey = AttachKey<ListState>("actionui-list")

extension List: ActionUIAdwaitaRenderer {
    /// An Image cell's symbol: Image's medium size.
    static let cellRules = "image.actionui-list-icon { -gtk-icon-size: 1.1em; }"

    /// A lazy list's card in the grouped styles, libadwaita 1.7's boxed-list (%card, %boxed_list_row)
    /// drawn by the rows: the list view shows what is behind it, as the scrolled window around a list
    /// box does; the rows' color and lines come from the List's own rules (applyStyle), which the
    /// row styling replaces (these rules set neither on a row that is not selected, so nothing here
    /// competes with them). The states are libadwaita's colors over the card's: a list box row is
    /// clear over its card, while here the row paints the card itself, under its line too (the line
    /// is translucent, over the card in a list box). The card's 1-pixel ring and shadows: libadwaita's
    /// 0 0 0 1px, 0 1px 3px 1px and 0 2px 6px 2px around a single row; around the first row moved up
    /// and the last row's moved down so that they do not reach the row beside it (spread and offset
    /// chosen to keep the reach away from it), which a later row would cover in the light style but
    /// not in the dark one, whose card color is translucent. On the sides they fall outside the
    /// scrolled window, as a list box's do, and show only around the rounded corners.
    static let cardRules = """
        listview.actionui-list-cards { background: none; }
        .actionui-list-cards > row { color: var(--card-fg-color); background-clip: border-box; }
        .actionui-list-cards > row.activatable:hover:not(:selected),
        .actionui-list-cards > row.activatable.has-open-popup:not(:selected) {
            background-image: linear-gradient(color-mix(in srgb, currentColor 3%, transparent), color-mix(in srgb, currentColor 3%, transparent));
        }
        .actionui-list-cards > row.activatable:active:not(:selected) {
            background-image: linear-gradient(color-mix(in srgb, currentColor 8%, transparent), color-mix(in srgb, currentColor 8%, transparent));
        }
        .actionui-list-cards > row:selected {
            background-color: var(--card-bg-color);
            background-image: linear-gradient(color-mix(in srgb, var(--accent-bg-color) 25%, transparent), color-mix(in srgb, var(--accent-bg-color) 25%, transparent));
        }
        .actionui-list-cards > row.activatable:selected:hover {
            background-image: linear-gradient(color-mix(in srgb, var(--accent-bg-color) 32%, transparent), color-mix(in srgb, var(--accent-bg-color) 32%, transparent));
        }
        .actionui-list-cards > row.activatable:selected:active {
            background-image: linear-gradient(color-mix(in srgb, var(--accent-bg-color) 39%, transparent), color-mix(in srgb, var(--accent-bg-color) 39%, transparent));
        }
        .actionui-list-cards > row.actionui-first-row {
            border-top-left-radius: 12px; border-top-right-radius: 12px;
            box-shadow: 0 -1px 0 0 RGB(0 0 6 / 3%), 0 -1.5px 3px -1.5px RGB(0 0 6 / 7%), 0 -3px 6px -3px RGB(0 0 6 / 3%);
        }
        .actionui-list-cards > row.actionui-last-row {
            border-bottom-left-radius: 12px; border-bottom-right-radius: 12px;
            box-shadow: 0 1px 0 0 RGB(0 0 6 / 3%), 0 2.5px 3px -0.5px RGB(0 0 6 / 7%), 0 5px 6px -1px RGB(0 0 6 / 3%);
        }
        .actionui-list-cards > row.actionui-first-row.actionui-last-row {
            box-shadow: 0 0 0 1px RGB(0 0 6 / 3%), 0 1px 3px 1px RGB(0 0 6 / 7%), 0 2px 6px 2px RGB(0 0 6 / 3%);
        }
        """

    /// 1 for the lazy template and content-rows forms (a GtkListView), 0 for the children form (a
    /// GtkListBox).
    static func widgetKind(_ node: RenderNode) -> Int {
        if node.effectiveElement.subviews?["template"] is any ActionUIElementBase { return 1 }
        return node.subviews("children").isEmpty ? 1 : 0
    }

    static func makeWidget(_ node: RenderNode) -> WidgetPointer {
        StyleSheet.shared.installFixedRules("actionui-list", cellRules)
        let scroller = gtk_scrolled_window_new()!
        gtk_scrolled_window_set_policy(OpaquePointer(scroller), GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC)
        gtk_widget_set_hexpand(scroller, 1)
        gtk_widget_set_vexpand(scroller, 1)
        if node.widgetKind == 1 {
            return makeLazyWidget(node, scroller)
        }
        let box = gtk_list_box_new()!
        // A double click (or Return) activates a row; a single click selects it.
        gtk_list_box_set_activate_on_single_click(OpaquePointer(box), 0)
        gtk_scrolled_window_set_child(OpaquePointer(scroller), box)
        // Rows at their natural heights, as SwiftUI gives them, and the list scrolls: the viewport
        // GTK adds gives its child only its minimum height when that is more than the list's, and
        // the list box then shrinks rows that can shrink (an AsyncImage cell's picture, a resizable
        // image) to nothing.
        if let viewport = gtk_widget_get_parent(box) {
            gtk_scrollable_set_vscroll_policy(OpaquePointer(viewport), GTK_SCROLL_NATURAL)
        }
        ViewportFocus.follow(scroller)
        let state = ListState(box: box)
        state.readsFile = { [weak node] in LinkTrust.readsLocalFile($0, node) }
        attach(state, to: scroller, key: listStateKey)
        connectUserSignal(box, "row-selected", .instanceAndArgument) { [weak node] in
            guard let node else { return }
            userSelected(node, state)
        }
        connectUserSignal(box, "row-activated", .instanceAndArgument) { [weak node] in
            guard let node else { return }
            userActivated(node, state)
        }
        NodeContextMenu.watchRows(of: box) { [weak node] y in
            guard let node, let row = gtk_list_box_get_row_at_y(OpaquePointer(box), Int32(y)) else { return nil }
            return rowNode(state, node, at: Int(gtk_list_box_row_get_index(row)))
        }
        return scroller
    }

    /// The lazy forms: a list view in the scrolled window, which virtualizes it.
    private static func makeLazyWidget(_ node: RenderNode, _ scroller: WidgetPointer) -> WidgetPointer {
        let showsTemplate = node.effectiveElement.subviews?["template"] is any ActionUIElementBase
        // The cells of the content-rows form, made as GTK binds their rows.
        weak var cellState: ListState?
        let lazy = LazyListRows(node: node, makeCell: showsTemplate ? nil : { [weak node] text, _ in
            guard let node, let state = cellState else { return rowLabel(text) }
            let cell = makeCell(text, state, node)
            if state.cellType == .button {
                Button.applyStyle(cell, node.environment.buttonStyle, role: nil)
            }
            return cell
        })
        let view = lazy.view
        // A double click (or Return) activates a row; a single click selects it.
        gtk_list_view_set_single_click_activate(OpaquePointer(view), 0)
        // Rows at their natural heights, as SwiftUI gives them (and as the list box's viewport is
        // set): by default the list view gives each row its minimum height, and a row that can
        // shrink (an AsyncImage cell's picture, a resizable image) is cut down to it.
        gtk_scrollable_set_vscroll_policy(OpaquePointer(view), GTK_SCROLL_NATURAL)
        gtk_scrolled_window_set_child(OpaquePointer(scroller), view)
        let state = ListState(box: view)
        state.readsFile = { [weak node] in LinkTrust.readsLocalFile($0, node) }
        state.mode = showsTemplate ? .template : .rows
        state.lazy = lazy
        cellState = state
        attach(state, to: scroller, key: listStateKey)
        connectUserSignal(UnsafeMutableRawPointer(lazy.selection), "notify::selected", .instanceAndArgument) { [weak node] in
            guard let node else { return }
            userSelected(node, state)
        }
        connectPosition(view, "activate") { [weak node, weak lazy] position in
            guard let node, let lazy, !UpdateGuard.isApplying else { return }
            // The row activated is selected first, as a list box selects the row it activates:
            // Return on a row focus moved onto without selecting it (Ctrl and an arrow key).
            lazy.select(Int(position))
            userActivated(node, state)
        }
        NodeContextMenu.watchRows(of: view) { [weak lazy] y in
            lazy?.rowNode(atY: y)
        }
        return scroller
    }

    /// The lazy forms' update: the style, the rows and the selection. The content-rows form shows
    /// the rows whose first column is not empty, a new cell type making every row again.
    private static func updateLazy(_ state: ListState, _ lazy: LazyListRows, _ node: RenderNode, _ props: Props) {
        applyStyle(state.box, props)
        // The children went (the list box showed them, and replacing it took their boxes out): their
        // nodes leave the tree, as the list box's switch to the rows form takes them out.
        if !node.childNodes.isEmpty {
            node.syncChildren([], insert: { _, _ in }, remove: { _ in })
        }
        if state.mode == .template {
            guard let template = node.effectiveElement.subviews?["template"] as? any ActionUIElementBase else { return }
            lazy.update(node, template: template)
            state.drawnRows = lazy.rows
            state.shownIndices = Array(lazy.rows.indices)
            select(state, position: RowSelection.selectedIndex(value: node.model.value, in: lazy.rows))
            return
        }
        let items = node.model.states["content"] as? [[String]] ?? []
        let shown = shownRowIndices(items)
        state.drawnRows = items
        state.shownIndices = shown
        let cellType = props.viewType
        let remake = cellType != state.cellType || (cellType == .image && props.dataInterpretation != state.cellInterpretation)
        state.cellType = cellType
        state.cellInterpretation = props.dataInterpretation
        state.cellTexts = shown.map { items[$0][0] }
        lazy.update(node, texts: state.cellTexts, remake: remake)
        if cellType == .button {
            // The inherited buttonStyle, as SwiftUI's Button cells take it; new cells take it when made.
            for bound in lazy.cells.values {
                Button.applyStyle(bound.cell, node.environment.buttonStyle, role: nil)
            }
        }
        let selected = RowSelection.selectedIndex(value: node.model.value, in: items).flatMap { shown.firstIndex(of: $0) }
        select(state, position: selected)
    }

    /// The node shown in row `index`: a child's or a template's row; nil for a content row.
    private static func rowNode(_ state: ListState, _ node: RenderNode, at index: Int) -> RenderNode? {
        switch state.mode {
        case .rows: nil
        case .children: index < state.childIDs.count ? node.childNodes[state.childIDs[index]] : nil
        case .template: index < state.rowNodes.count ? state.rowNodes[index] : nil
        }
    }

    static func update(_ widget: WidgetPointer, _ node: RenderNode) {
        guard let state = attached(on: widget, key: listStateKey) else { return }
        let props = Props(node.properties)
        if let lazy = state.lazy {
            updateLazy(state, lazy, node, props)
            return
        }
        applyStyle(state.box, props)
        let children = node.subviews("children")
        let template = node.effectiveElement.subviews?["template"] as? any ActionUIElementBase
        let mode: ListState.Mode = template != nil ? .template : children.isEmpty ? .rows : .children
        if mode != state.mode {
            removeAllRows(state, node)
            state.mode = mode
        }
        let box = OpaquePointer(state.box)
        switch mode {
        case .rows, .template:
            let selectable = GTK_SELECTION_SINGLE
            if gtk_list_box_get_selection_mode(box) != selectable {
                gtk_list_box_set_selection_mode(box, selectable)
            }
            if let template {
                // A kept row sees a changed environment (labelsHidden on the list); new rows
                // compute theirs when made.
                if node.environment != state.rowEnvironment {
                    state.rowEnvironment = node.environment
                    for rowNode in state.rowNodes {
                        SyncScheduler.shared.markDirty(rowNode)
                    }
                }
                updateTemplateRows(state, node, template)
            } else {
                updateRows(state, node, props)
            }
        case .children:
            // Choosable with an actionID, or as a split view's sidebar of destinations.
            let choosable = props.actionID != nil || NavigationSplitView.isDestinationSidebar(node)
            let selectable = choosable ? GTK_SELECTION_SINGLE : GTK_SELECTION_NONE
            if gtk_list_box_get_selection_mode(box) != selectable {
                gtk_list_box_set_selection_mode(box, selectable)
            }
            updateChildren(state, node, children)
        }
    }

    // MARK: Rows

    private static func updateRows(_ state: ListState, _ node: RenderNode, _ props: Props) {
        let items = node.model.states["content"] as? [[String]] ?? []
        let shown = shownRowIndices(items)
        state.drawnRows = items
        state.shownIndices = shown
        let box = OpaquePointer(state.box)
        let cellType = props.viewType
        if cellType != state.cellType || (cellType == .image && props.dataInterpretation != state.cellInterpretation) {
            gtk_list_box_remove_all(box)
            state.cellTexts = []
            state.cellType = cellType
            state.cellInterpretation = props.dataInterpretation
        }
        for (position, index) in shown.enumerated() {
            let text = items[index][0]
            if position < state.cellTexts.count {
                guard state.cellTexts[position] != text else { continue }
                state.cellTexts[position] = text
                if let row = gtk_list_box_get_row_at_index(box, Int32(position)) {
                    setCellText(row, text, state)
                }
            } else {
                state.cellTexts.append(text)
                gtk_list_box_append(box, makeCell(text, state, node))
            }
        }
        while let extra = gtk_list_box_get_row_at_index(box, Int32(shown.count)) {
            gtk_list_box_remove(box, typed(extra))
        }
        state.cellTexts.removeLast(max(0, state.cellTexts.count - shown.count))
        if cellType == .button {
            // The inherited buttonStyle, as SwiftUI's Button cells take it.
            var position: Int32 = 0
            while let row = gtk_list_box_get_row_at_index(box, position), let button = gtk_list_box_row_get_child(row) {
                Button.applyStyle(button, node.environment.buttonStyle, role: nil)
                position += 1
            }
        }
        let selected = RowSelection.selectedIndex(value: node.model.value, in: items).flatMap { shown.firstIndex(of: $0) }
        select(state, position: selected)
    }

    /// A new row's cell showing `text`, of the state's cell type.
    private static func makeCell(_ text: String, _ state: ListState, _ node: RenderNode) -> WidgetPointer {
        switch state.cellType {
        case .text:
            return rowLabel(text)
        case .button:
            // At its natural width at the leading edge, as SwiftUI's Button cell.
            let button = gtk_button_new_with_label(text)!
            gtk_widget_set_halign(button, GTK_ALIGN_START)
            gtk_widget_set_valign(button, GTK_ALIGN_CENTER)
            connectUserSignal(button, "clicked", .instanceOnly) { [weak node, weak state] in
                guard let node, let state else { return }
                buttonClicked(button, node, state)
            }
            return button
        case .image:
            return imageCell(text, state.cellInterpretation, readsFile: state.readsFile)
        case .asyncImage:
            return asyncImageCell(text, state)
        }
    }

    /// Shows `text` in an existing row's cell.
    private static func setCellText(_ row: UnsafeMutablePointer<GtkListBoxRow>, _ text: String, _ state: ListState) {
        switch state.cellType {
        case .text:
            if let label = gtk_list_box_row_get_child(row) { Gtk.Label(label).text = text }
        case .button:
            if let button = gtk_list_box_row_get_child(row) { gtk_button_set_label(typed(button), text) }
        case .image:
            // A symbol and a file are different widgets.
            gtk_list_box_row_set_child(row, imageCell(text, state.cellInterpretation, readsFile: state.readsFile))
        case .asyncImage:
            gtk_list_box_row_set_child(row, asyncImageCell(text, state))
        }
    }

    /// A row's text: wrapped, at the leading edge, as SwiftUI draws a Text in a List.
    private static func rowLabel(_ text: String) -> WidgetPointer {
        let label = gtk_label_new(text)!
        gtk_label_set_xalign(opaque(label), 0)
        gtk_label_set_wrap(opaque(label), 1)
        gtk_label_set_wrap_mode(opaque(label), PANGO_WRAP_WORD_CHAR)
        return label
    }

    /// An Image cell: the text read as itemType.dataInterpretation says (ImageSource, as SwiftUI's
    /// cell reads it), shown as Image shows it unresized: a symbol at the font's icon size, a file
    /// at its own size; at the leading edge.
    static func imageCell(_ text: String, _ interpretation: Props.DataInterpretation, readsFile: (String) -> Bool) -> WidgetPointer {
        let content = Image.content(ImageSource.resolve(text, interpretation: interpretation.rawValue, lookup: Image.lookup), readsFile: readsFile)
        let widget: WidgetPointer
        if case .file(let path) = content {
            widget = gtk_picture_new_for_filename(path)!
            gtk_picture_set_can_shrink(opaque(widget), 0)
        } else {
            widget = gtk_image_new_from_icon_name(Image.iconName(content))!
            Gtk.Widget(widget).setCSSClass("actionui-list-icon", true)
        }
        gtk_widget_set_halign(widget, GTK_ALIGN_START)
        gtk_widget_set_valign(widget, GTK_ALIGN_CENTER)
        return widget
    }

    /// An AsyncImage cell: the image the text names once RemoteImages has it, else a spinner at the
    /// leading edge that the image replaces when it arrives; one that cannot be loaded keeps the
    /// spinner, as SwiftUI's cell keeps its ProgressView placeholder.
    private static func asyncImageCell(_ text: String, _ state: ListState) -> WidgetPointer {
        // A file the List may not read is neither loaded nor shown from the texture kept for
        // another element: the spinner stays, as for one that cannot be loaded.
        let refused = URL(string: text).map { $0.isFileURL && !state.readsFile($0.path) } ?? false
        if !refused, let texture = RemoteImages.shared.texture(text) {
            return pictureCell(texture)
        }
        let spinner = adw_spinner_new()!
        gtk_widget_set_halign(spinner, GTK_ALIGN_START)
        gtk_widget_set_valign(spinner, GTK_ALIGN_CENTER)
        if refused { return spinner }
        RemoteImages.shared.load(text) { [weak state] loaded in
            guard loaded, let state, state.cellType == .asyncImage,
                  let texture = RemoteImages.shared.texture(text) else { return }
            // Every row still showing this text and waiting, wherever it is now.
            if let lazy = state.lazy {
                for (position, bound) in lazy.cells where state.cellTexts.indices.contains(position)
                    && state.cellTexts[position] == text && !Gtk.Widget(bound.cell).isA(gtk_picture_get_type()) {
                    lazy.replaceCell(at: position, with: pictureCell(texture))
                }
                return
            }
            let box = OpaquePointer(state.box)
            for (position, shown) in state.cellTexts.enumerated() where shown == text {
                guard let row = gtk_list_box_get_row_at_index(box, Int32(position)),
                      let child = gtk_list_box_row_get_child(row),
                      g_type_check_instance_is_a(UnsafeMutablePointer<GTypeInstance>(OpaquePointer(child)), gtk_picture_get_type()) == 0 else { continue }
                gtk_list_box_row_set_child(row, pictureCell(texture))
            }
        }
        return spinner
    }

    /// A loaded AsyncImage cell: the image as wide as the row, as tall as its aspect ratio makes it
    /// (SwiftUI's resizable, scaledToFit image, given the row's width).
    private static func pictureCell(_ texture: LoadedTexture) -> WidgetPointer {
        let picture = gtk_picture_new_for_paintable(texture.pointer)!
        gtk_picture_set_content_fit(opaque(picture), GTK_CONTENT_FIT_CONTAIN)
        return picture
    }

    /// A Button cell's click: itemType.actionID fires with the row's text, or its index in the
    /// content when actionContext is rowIndex, as SwiftUI's cell fires it.
    private static func buttonClicked(_ button: WidgetPointer, _ node: RenderNode, _ state: ListState) {
        let position: Int
        if state.lazy != nil {
            guard let bound = LazyListRows.position(of: button) else { return }
            position = bound
        } else {
            guard let row = gtk_widget_get_parent(button) else { return }
            position = Int(gtk_list_box_row_get_index(typed(row)))
        }
        guard state.shownIndices.indices.contains(position) else { return }
        let index = state.shownIndices[position]
        let props = Props(node.properties)
        node.fire(props.itemActionID, context: props.actionContext == .rowIndex ? index : state.drawnRows[index][0])
    }

    // MARK: Template rows

    private static func updateTemplateRows(_ state: ListState, _ node: RenderNode, _ template: any ActionUIElementBase) {
        let rows = node.model.states["content"] as? [[String]] ?? []
        state.drawnRows = rows
        state.shownIndices = Array(rows.indices)
        let box = OpaquePointer(state.box)
        for (index, row) in rows.enumerated() {
            // A row shown with the same data at the same place keeps its instance (and its widgets'
            // state); its index is in the instance's TemplateContext, the one its actions report.
            if index < state.rowNodes.count, state.rowNodes[index].model.templateContext?.row == row { continue }
            let rowNode = node.templateRowNode(template, row: row, rowIndex: index)
            if index < state.rowNodes.count {
                state.rowNodes[index].detach()
                if let old = gtk_list_box_get_row_at_index(box, Int32(index)) {
                    gtk_list_box_remove(box, typed(old))
                }
                state.rowNodes[index] = rowNode
            } else {
                state.rowNodes.append(rowNode)
            }
            insertHolder(box, rowNode.outerWidget, at: index)
        }
        while state.rowNodes.count > rows.count {
            state.rowNodes.removeLast().detach()
            if let extra = gtk_list_box_get_row_at_index(box, Int32(rows.count)) {
                gtk_list_box_remove(box, typed(extra))
            }
        }
        select(state, position: RowSelection.selectedIndex(value: node.model.value, in: rows))
    }

    /// Puts an element's box in a new row at `index`, in a holder that places it at the leading edge,
    /// as SwiftUI places a row's content; one that expands fills the row.
    private static func insertHolder(_ box: OpaquePointer, _ outer: WidgetPointer, at index: Int) {
        let holder = ListRowLayout.makeHolder()
        if gtk_widget_get_parent(outer) != nil {
            gtk_widget_unparent(outer)
        }
        gtk_widget_set_parent(outer, holder)
        gtk_list_box_insert(box, holder, Int32(index))
    }

    // MARK: Children

    private static func updateChildren(_ state: ListState, _ node: RenderNode, _ children: [any ActionUIElementBase]) {
        let box = OpaquePointer(state.box)
        node.syncChildren(children, insert: { child, index in
            let outer: WidgetPointer = child.outerWidget
            let row = Self.row(of: outer)
            if let row, gtk_list_box_row_get_index(typed(row)) == Int32(index) { return }
            if let row {
                // Moved: the node keeps the box alive while its row (and holder) goes.
                gtk_list_box_remove(box, row)
            }
            insertHolder(box, outer, at: index)
        }, remove: { child in
            if let row = Self.row(of: child.outerWidget) {
                gtk_list_box_remove(box, row)
            }
        })
        state.childIDs = children.map(\.id)
        let selected = RowSelection.selectedChildID(value: node.model.value).flatMap { state.childIDs.firstIndex(of: $0) }
        select(state, position: selected)
    }

    /// The list row holding a child's box (inside the holder that aligns it).
    private static func row(of outer: WidgetPointer) -> WidgetPointer? {
        Gtk.Widget(outer).parent?.parent?.pointer
    }

    // MARK: Selection

    /// Shows the selection at `position` among the rows (none for nil), without firing anything
    /// (the update runs inside UpdateGuard).
    private static func select(_ state: ListState, position: Int?) {
        if let lazy = state.lazy {
            lazy.select(position)
            return
        }
        let box = OpaquePointer(state.box)
        let current = gtk_list_box_get_selected_row(box).map { Int(gtk_list_box_row_get_index($0)) }
        guard current != position else { return }
        if let position, let row = gtk_list_box_get_row_at_index(box, Int32(position)) {
            gtk_list_box_select_row(box, row)
        } else {
            gtk_list_box_unselect_all(box)
        }
    }

    /// The position of the selected row, or nil.
    private static func selectedPosition(_ state: ListState) -> Int? {
        if let lazy = state.lazy {
            return lazy.selectedPosition
        }
        return gtk_list_box_get_selected_row(OpaquePointer(state.box)).map { Int(gtk_list_box_row_get_index($0)) }
    }

    private static func userSelected(_ node: RenderNode, _ state: ListState) {
        guard state.input.isActive else {
            // GTK's selection of a focused row, not the user's: show the model's again.
            UpdateGuard.applying { select(state, position: modelPosition(node, state)) }
            return
        }
        let props = Props(node.properties)
        let position = selectedPosition(state)
        switch state.mode {
        case .rows, .template:
            let index = position.flatMap { state.shownIndices.indices.contains($0) ? state.shownIndices[$0] : nil }
            guard let clicked = RowSelection.clickedRow(index: index, in: state.drawnRows) else { return }
            RowSelection.commitRowSelection(clicked, drawnRows: state.drawnRows, model: node.model, actionID: props.actionID,
                                            windowUUID: node.windowUUID, viewID: node.element.id)
        case .children:
            let childID = position.flatMap { state.childIDs.indices.contains($0) ? state.childIDs[$0] : nil }
            RowSelection.commitChildSelection(childID, model: node.model, actionID: props.actionID,
                                              windowUUID: node.windowUUID, viewID: node.element.id)
            // The content of a NavigationStack with destinations pushes the chosen child's; the
            // sidebar of a NavigationSplitView with destinations shows it in the detail.
            NavigationStack.contentListChose(node, childID: childID)
            NavigationSplitView.sidebarListChose(node, childID: childID)
        }
    }

    /// A double click or Return on a row: as SwiftUI's primaryAction, the row becomes the value and
    /// doubleClickActionID fires with its index in the content. When that changes the selection
    /// (Return on a row reached with Tab selects it in the same press), actionID fires first, as
    /// the first click of a double click fires it.
    private static func userActivated(_ node: RenderNode, _ state: ListState) {
        let props = Props(node.properties)
        guard state.mode != .children, let actionID = props.doubleClickActionID,
              let position = selectedPosition(state), state.shownIndices.indices.contains(position) else { return }
        let index = state.shownIndices[position]
        let current = node.model.states["content"] as? [[String]] ?? []
        let row = ActionUIModel.reconciledSelection(state.drawnRows[index], from: state.drawnRows, to: current)
        let changed = (node.model.value as? [String] ?? []) != row
        node.model.value = row
        if changed {
            node.fire(props.actionID)
        }
        node.fire(actionID, context: index)
    }

    // MARK: Style

    /// The style's look and the row styling. The rules are generated per look and aimed at the
    /// list's rows; they are the application's, so they win over libadwaita's list styles.
    private static func applyStyle(_ box: WidgetPointer, _ props: Props) {
        let widget = Gtk.Widget(box)
        let style = props.listStyle
        let sidebar = style == .sidebar
        let cards = style == .grouped || style == .insetGrouped
        let plain = !sidebar && !cards
        let lazy = widget.isA(gtk_list_view_get_type())
        // A list view's rows draw the card themselves (cardRules); libadwaita's is for a list box.
        let drawnCards = cards && lazy
        if drawnCards {
            StyleSheet.shared.installFixedRules("actionui-list-cards", cardRules)
        }
        widget.setCSSClass("navigation-sidebar", sidebar)
        widget.setCSSClass("boxed-list", cards && !lazy)
        widget.setCSSClass("actionui-list-cards", drawnCards)
        // A list box's card ends below its last row, as a list view's drawn card does (and an iOS
        // grouped list's): filling the scrolled window, the card would run on below the rows.
        if !lazy {
            let align = cards ? GTK_ALIGN_START : GTK_ALIGN_FILL
            if gtk_widget_get_valign(box) != align {
                gtk_widget_set_valign(box, align)
            }
        }
        let separators: Bool
        switch props.rowSeparator {
        case .hidden?: separators = false
        case .visible?: separators = !cards // the cards draw their own lines
        case .automatic?, nil: separators = plain
        }
        let showSeparators: gboolean = separators ? 1 : 0
        if lazy {
            if gtk_list_view_get_show_separators(OpaquePointer(box)) != showSeparators {
                gtk_list_view_set_show_separators(OpaquePointer(box), showSeparators)
            }
        } else if gtk_list_box_get_show_separators(OpaquePointer(box)) != showSeparators {
            gtk_list_box_set_show_separators(OpaquePointer(box), showSeparators)
        }

        let sheet = StyleSheet.shared
        // listRowBackground: a selected row shows the selection instead.
        let background = props.rowBackground.flatMap(ColorSpec.parse).map(ColorCSS.value)
        // A drawn card's rows paint its color unless the row styling gives them one.
        let rowColor = background ?? (drawnCards ? "var(--card-bg-color)" : nil)
        sheet.apply(rowColor.map { ["background-color: \($0);"] } ?? [], to: box, slot: "rowBackground",
                    selector: "{} > row:not(:selected)")
        var lines: [String] = []
        if props.rowSeparator == .hidden {
            lines.append("border-bottom-width: 0;") // the cards' lines
        } else if drawnCards {
            lines.append("border-bottom: 1px solid var(--card-shade-color);") // %boxed_list_row's
        }
        if let tint = props.rowSeparatorTint.flatMap(ColorSpec.parse) {
            lines.append("border-bottom-color: \(ColorCSS.value(tint));")
        }
        sheet.apply(lines, to: box, slot: "rowLines", selector: "{} > row")
        // No line below the last row, as on macOS (GTK draws one below every row). A list view binds
        // only some rows, so its last row is the one LazyListRows marks, not its last child.
        let lastRow = lazy ? "{} > row.\(LazyListRows.lastRowClass)" : "{} > row:last-child"
        sheet.apply(["border-bottom-width: 0;"], to: box, slot: "lastRowLine", selector: lastRow)
        let metrics = rowMetrics(plain: plain, background: background != nil, insets: props.rowInsets)
        sheet.apply(metrics.list, to: box, slot: "listPadding")
        sheet.apply(metrics.row, to: box, slot: "rowPadding", selector: "{} > row")
    }

    /// The list's padding and its rows' padding and minimum height, as CSS declarations. The plain
    /// styles draw macOS's rows: 24 points tall at least, the text 4 points from the row's top and
    /// bottom and 16 from the list's sides (8 of the list, 8 of the row; all 16 of the row when it
    /// has a background, which fills the row's width, as on macOS). listRowInsets replaces the 4
    /// points above and below, and adds its leading and trailing to the 16 (measured on macOS 27).
    /// The other styles keep libadwaita's rows unless listRowInsets is set. Leading is the left side
    /// (no right-to-left yet).
    static func rowMetrics(plain: Bool, background: Bool, insets: Props.RowInsets?) -> (list: [String], row: [String]) {
        let edges: (top: Double, leading: Double, bottom: Double, trailing: Double)?
        switch insets {
        case .uniform(let n)?: edges = (n, n, n, n)
        case .edges(let top, let leading, let bottom, let trailing)?: edges = (top, leading, bottom, trailing)
        case nil: edges = nil
        }
        guard plain || edges != nil else { return ([], []) }
        let inset = edges ?? (4, 0, 4, 0)
        let listSide: Double = plain && !background ? 8 : 0
        let rowSide = (plain ? 16 : 8) - listSide
        let list = plain ? ["padding: 4px \(css(listSide));"] : []
        var row = ["padding: \(css(inset.top)) \(css(rowSide + inset.trailing)) \(css(inset.bottom)) \(css(rowSide + inset.leading));"]
        if plain {
            row.append("min-height: \(css(max(0, 24 - inset.top - inset.bottom)));")
        }
        return (list, row)
    }

    /// A length in pixels, to a tenth; negative lengths and NaN are 0, huge ones 100000 (Int(1e20)
    /// traps, and "\(1e-7)" is "1e-07", which CSS refuses).
    private static func css(_ length: Double) -> String {
        let tenths = Int((min(max(0, length), 100_000) * 10).rounded())
        return tenths % 10 == 0 ? "\(tenths / 10)px" : "\(tenths / 10).\(tenths % 10)px"
    }

    private static func removeAllRows(_ state: ListState, _ node: RenderNode) {
        let box = OpaquePointer(state.box)
        if state.mode == .children {
            // The child nodes go too; a later children update makes them again.
            node.syncChildren([], insert: { _, _ in }, remove: { child in
                if let row = Self.row(of: child.outerWidget) {
                    gtk_list_box_remove(box, row)
                }
            })
        }
        for rowNode in state.rowNodes {
            rowNode.detach()
        }
        state.rowNodes = []
        gtk_list_box_remove_all(box)
        state.drawnRows = []
        state.shownIndices = []
        state.cellTexts = []
        state.childIDs = []
    }
}

extension List {
    /// The position among the rows of the model's selection.
    fileprivate static func modelPosition(_ node: RenderNode, _ state: ListState) -> Int? {
        switch state.mode {
        case .rows, .template:
            return RowSelection.selectedIndex(value: node.model.value, in: state.drawnRows).flatMap { state.shownIndices.firstIndex(of: $0) }
        case .children:
            return RowSelection.selectedChildID(value: node.model.value).flatMap { state.childIDs.firstIndex(of: $0) }
        }
    }
}
