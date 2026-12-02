// Sources/Elements/Picker+WinUI.swift
/*
 Picker on WinUI: the title beside the choice, as macOS shows it and as the Linux renderer does, in
 Windows' own controls:
 - menu, wheel and no style: a ComboBox (macOS shows a wheel as its menu);
 - segmented: a SelectorBar, the Windows App SDK's selector of side-by-side items;
 - radioGroup: a RadioButtons group, a column of radio buttons with the title beside the first; with
   horizontalRadioGroupLayout a row of them.
 The title, 8 points, then the control; an empty title keeps its gap (as for every control on macOS,
 measured on macOS 27); labelsHidden hides the title and its gap.

 - The options are the items, in order. A menu with sections shows each titled section under its heading
   and starts an untitled one after the first with a line, as SwiftUI's Section does in a menu and as the
   Linux renderer does; headings and lines cannot be chosen (the arrow keys pass over them). A radio group
   and segments show the items alone.
 - The selected item is the one whose tag is the value, else the first option (Picker.initialValue); a
   value that is no option's tag selects none.
 - Choosing an item runs Core's Picker.userSelected (the value, then actionID with the tag as
   context). The controls also report the renderer's own selection, which the handler ignores (it
   is the index the renderer last selected; userSelected would not, for a first option shown in
   place of a value that is no String).
 - The style is read when the element is made (a later change of style keeps the first control).
 - controlSize, the element's own or its nearest ancestor's: the choice's font when it has none,
   and a menu's combo box sized as a button (ControlSizing); a segmented or radio group Picker takes
   the font only. The title keeps its font, as on macOS (measured).

 Its accessible name is accessibilityLabel, else the title, also when labelsHidden hides it.

 A menu's box is as wide as the item it shows (a ComboBox's own sizing). When another item is shown or the
 options change, the box is measured afresh after the layout pass (the ComboBox shows a new item only late
 in the pass) and its own width is the Picker's answer once, so its parent lays itself out again: a parent
 measures the Picker again at the width it arranged it at, which would otherwise cut a wider item.

 Not yet: a radio group's section headings (Linux shows them); the box as wide as its widest item, as
 macOS's pop-up button and the Linux renderer's dropdown are (it grows and shrinks with the choice).
*/

import CWinUI
import Dispatch

/// A node state whose element is a WinUI control in a TitledControlLayout: accessibility tools read
/// the control, not the panel around it and its title (ActionUIWinUIRenderer.accessibleObject).
@MainActor protocol TitledControlHolder: AnyObject {
    var titledControl: WinUIObject? { get }
}

/// A title beside a control, `spacing` apart: a Picker's.
@MainActor
final class TitledControlLayout: FormLabeledLayout {
    static let spacing = 8.0

    let panel: LayoutPanel
    let title: WinUIObject
    let control: WinUIObject
    /// labelsHidden: no title and no gap.
    var titleHidden = false {
        didSet {
            if titleHidden != oldValue {
                panel.invalidateLayout()
                // In a Form the column may change without this row's size.
                formChanged?()
            }
        }
    }
    /// The control's rows of equal height (a radio group's buttons in a column), for the title to sit
    /// centered on the first; 1 centers it on the whole control.
    var rows = 1 {
        didSet { if rows != oldValue { panel.invalidateLayout() } }
    }
    /// The control takes the width the row has after the title (a text field in a Form, as wide as
    /// it is offered), rather than its own.
    var controlFills = false {
        didSet { if controlFills != oldValue { panel.invalidateLayout() } }
    }
    private var shownTitle: String?
    private var measuredTitle = ActionUIWinUISize(width: 0, height: 0)
    private var measuredControl = ActionUIWinUISize(width: 0, height: 0)
    /// Whether the control's next measure is a fresh one (controlChanged).
    private var remeasuresControl = false

    /// Whether a fresh measure is already asked for after the current pass (controlChanged).
    private var remeasurePending = false

    /// The control shows other content (another item, other items), which can be wider: measured afresh, and
    /// answered at its own width once (measure), in a layout after the current pass. A ComboBox shows a newly
    /// selected item only late in the pass that measures it, and the parent measures this panel at the width
    /// it arranged it at, which caps the control there (traced on the Windows VM: a Picker set to a longer
    /// option stayed as wide as before, its control measuring 186 unbounded and 86 at the offer). The panel's
    /// changed answer reaches its ActionUI parent as any changed answer does (LayoutPanel's measurePanel).
    func controlChanged() {
        guard !remeasurePending else { return }
        remeasurePending = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.remeasurePending = false
                self.remeasuresControl = true
                self.panel.invalidateLayout()
            }
        }
    }

    /// The title's width as the row lays it out, nil when labelsHidden hides it.
    func formTitleWidth() -> Double? {
        titleHidden ? nil : steadyTitle.width(title.measure(ActionUIWinUISize(width: .infinity, height: .infinity)).width)
    }

    /// The width the title is laid out with: steady from one measure to the next (SteadyTitleWidth).
    private var steadyTitle = SteadyTitleWidth()

    init(control: WinUIObject) throws(WinUIError) {
        panel = try LayoutPanel()
        guard let title = WinUIObject(adopting: actionUIWinUITextBlockCreate()) else {
            throw WinUIError.last("creating a title")
        }
        self.title = title
        self.control = control
        try panel.append(title)
        try panel.append(control)
        panel.measure = { [unowned self] available in measure(available) }
        panel.arrange = { [unowned self] finalSize in arrange(finalSize) }
    }

    func setTitle(_ text: String) {
        guard text != shownTitle else { return }
        if !actionUIWinUITextBlockSetText(title.pointer, text) {
            ActionUIModel.shared.logger.log("Picker: \(WinUIError.last("setting the title"))", .error)
            return
        }
        shownTitle = text
        steadyTitle.reset()
        panel.invalidateLayout()
        // In a Form its row keeps its size; the Form works its column out again.
        formChanged?()
    }

    /// Asks the Form this row is in to lay its rows out again (FormColumn sets it).
    var formChanged: (() -> Void)?

    private var leading: Double { titleHidden ? 0 : measuredTitle.width + Self.spacing }

    private func measure(_ available: ActionUIWinUISize) -> ActionUIWinUISize {
        let titleSize = title.measure(ActionUIWinUISize(width: .infinity, height: .infinity))
        measuredTitle = titleHidden ? ActionUIWinUISize(width: 0, height: 0)
                                    : ActionUIWinUISize(width: steadyTitle.width(titleSize.width), height: titleSize.height)
        let offer = ActionUIWinUISize(width: available.width.isFinite ? max(available.width - leading, 0) : .infinity,
                                      height: available.height)
        // The control's own width, unbounded, on the measure controlChanged asks for; else none.
        var freshWidth = 0.0
        if remeasuresControl {
            remeasuresControl = false
            // Offered another width first, so that WinUI measures the control and its parts again rather
            // than keep their last size for the same offer.
            let fresh = control.measure(ActionUIWinUISize(width: offer.width.isFinite ? .infinity : 0, height: offer.height))
            freshWidth = offer.width.isFinite ? fresh.width : 0
        }
        // A parent measures the panel again at the width it arranged it at, so the offer caps the control
        // there: on the fresh measure the control is measured at its own width, wider than the offer when it
        // grew, and arranged at it as far as the room allows. The changed answer has the parent lay itself
        // out again (LayoutPanel's measurePanel) with room for it.
        let controlOffer = freshWidth > (offer.width.isFinite ? offer.width : .infinity)
            ? ActionUIWinUISize(width: freshWidth, height: offer.height) : offer
        measuredControl = control.measure(controlOffer)
        if controlFills && offer.width.isFinite {
            measuredControl.width = max(measuredControl.width, offer.width)
        }
        return ActionUIWinUISize(width: leading + measuredControl.width, height: max(measuredTitle.height, measuredControl.height))
    }

    private func arrange(_ finalSize: ActionUIWinUISize) {
        // At their own sizes, centered in a wider frame (macOS centers its pop-up button there, as the
        // Linux renderer does); in a narrower one the control gets what is left.
        // A control that fills starts after the title.
        let start = controlFills ? 0 : max((finalSize.width - leading - measuredControl.width) / 2, 0)
        let room = max(finalSize.width - leading, 0)
        let controlWidth = controlFills ? room : min(measuredControl.width, room)
        let controlY = (finalSize.height - measuredControl.height) / 2
        let firstRow = measuredControl.height / Double(max(rows, 1))
        let titleY = controlY + (firstRow - measuredTitle.height) / 2
        title.arrange(ActionUIWinUIRect(x: start, y: titleY, width: measuredTitle.width, height: measuredTitle.height))
        control.arrange(ActionUIWinUIRect(x: start + leading, y: controlY, width: controlWidth, height: measuredControl.height))
    }
}

/// One row of a Picker's control: an option, or in a menu a section's heading or a line.
struct PickerRow: Equatable {
    enum Kind: Int32 {
        case item = 0, header = 1, divider = 2
    }

    let kind: Kind
    let title: String
    /// The option's index in the Picker's options; nil for a heading or a line.
    let option: Int?

    init(_ kind: Kind, _ title: String, option: Int? = nil) {
        self.kind = kind
        self.title = title
        self.option = option
    }

    /// A menu's rows for `sections`, as the Linux renderer's dropdown shows them: a titled section under its
    /// heading, an untitled one after the first option with a line before it; an empty section shows nothing.
    static func menu(_ sections: [Picker.Props.OptionSection]) -> [PickerRow] {
        var rows: [PickerRow] = []
        var option = 0
        for section in sections where !section.items.isEmpty {
            if let title = section.title, !title.isEmpty {
                rows.append(PickerRow(.header, title))
            } else if option > 0 {
                rows.append(PickerRow(.divider, ""))
            }
            for item in section.items {
                rows.append(PickerRow(.item, item.title, option: option))
                option += 1
            }
        }
        return rows
    }
}

/// A Picker's layout and what its control shows.
@MainActor final class PickerState: TitledControlHolder {
    let layout: TitledControlLayout
    var titledControl: WinUIObject? { layout.control }
    let kind: ActionUIWinUIChoiceKind
    /// The control's rows as last set (a menu's headings and lines among its items).
    var rows: [PickerRow]?
    /// The options' tags, in the options' order.
    var tags: [String] = []
    /// The option each row of the control shows, by its index in `tags`; nil for a heading or a line.
    var rowOptions: [Int?] = []
    /// The row the renderer last selected: a selection event reporting it is the renderer's own
    /// (which can show a tag that is not the value: the first option for a value that is no String).
    var shownIndex = -1
    var appliedAppearance: TextAppearance?
    var appliedControlAppearance: TextAppearance?
    var appliedBox: ControlSizing.Box?

    init(layout: TitledControlLayout, kind: ActionUIWinUIChoiceKind) {
        self.layout = layout
        self.kind = kind
    }
}

extension Picker: ActionUIWinUIRenderer {
    /// The title, as SwiftUI names the control after it (the control has no title of its own: in a
    /// Form it is the separate text in the label column).
    static func defaultAccessibleName(_ node: RenderNode) -> String? {
        Props(node.properties).title
    }

    /// The control for the element's style; read without tracking, at creation.
    static func kind(_ node: RenderNode) -> ActionUIWinUIChoiceKind {
        switch UntrackedReads.perform({ Props(node.properties).style }) {
        case .segmented: return ActionUIWinUIChoiceSegments
        case .radioGroup: return ActionUIWinUIChoiceRadio
        case .menu, .wheel, nil: return ActionUIWinUIChoiceMenu
        }
    }

    static func makeView(_ node: RenderNode) throws(WinUIError) -> WinUIObject {
        let kind = kind(node)
        guard let control = WinUIObject(adopting: actionUIWinUIChoiceCreate(kind)) else {
            throw WinUIError.last("creating a Picker's control")
        }
        let layout = try TitledControlLayout(control: control)
        let state = PickerState(layout: layout, kind: kind)
        node.state = state
        WinUIEvents.connect(control, actionUIWinUIChoiceOnSelectionChanged, "a Picker's selection") { [weak node, weak state, weak control] in
            guard let node, let state, let control, node.isAttached else { return }
            let row = Int(actionUIWinUIChoiceGetSelectedIndex(control.pointer))
            guard state.rowOptions.indices.contains(row), row != state.shownIndex else { return }
            guard let option = state.rowOptions[row] else {
                // A heading or a line (a closed menu's Home key selects row 0, a heading, and a typed
                // letter can reach one; its arrow keys pass over them): the nearest option the same way,
                // else the nearest the other way (Home: the first option), else the row shown before.
                // Its own event follows.
                let step = row < state.shownIndex ? -1 : 1
                let ahead = stride(from: row + step, to: step < 0 ? -1 : state.rowOptions.count, by: step)
                let behind = stride(from: row - step, to: step < 0 ? state.rowOptions.count : -1, by: -step)
                let next = ahead.first { state.rowOptions[$0] != nil }
                    ?? behind.first { state.rowOptions[$0] != nil } ?? state.shownIndex
                if !actionUIWinUIChoiceSetSelectedIndex(control.pointer, Int32(next)) {
                    ActionUIModel.shared.logger.log("Picker: \(WinUIError.last("selecting an option"))", .error)
                }
                return
            }
            state.shownIndex = row
            // The box shows another item, which can be wider (TitledControlLayout.controlChanged).
            state.layout.controlChanged()
            Picker.userSelected(state.tags[option], element: node.element, model: node.model,
                                windowUUID: node.windowModel.windowUUID, props: Props(node.properties))
        }
        return layout.panel.object
    }

    static func update(_ view: WinUIObject, _ node: RenderNode) {
        guard let state = node.state as? PickerState else { return }
        let layout = state.layout
        let props = Props(node.properties)
        layout.setTitle(props.title)
        layout.titleHidden = node.isLabelsHidden
        // The title keeps its color when the Picker is disabled: macOS dims only the control (measured).
        let enabled = !(node.isDisabled || node.isHidden)
        if state.appliedAppearance != node.textAppearance {
            state.appliedAppearance = node.textAppearance
            node.textAppearance.apply(to: layout.title, what: "a Picker's title")
        }
        let appearance = ControlSizing.appearance(node)
        if state.appliedControlAppearance != appearance {
            state.appliedControlAppearance = appearance
            appearance.apply(to: layout.control, what: "a Picker")
            layout.panel.invalidateLayout()
        }
        if state.kind == ActionUIWinUIChoiceMenu {
            let box = ControlSizing.box(ControlSizing.comboBox, node, appearance: appearance)
            if box != state.appliedBox {
                state.appliedBox = box
                ControlSizing.apply(box, to: layout.control, what: "a Picker's menu")
                layout.panel.invalidateLayout()
            }
        }
        node.applyAccessibilityHidden(to: layout.title)
        node.applyAccessibilityHidden(to: layout.control)
        // RenderNode enables the view, which is the layout's panel (no Control): the control is
        // enabled here.
        if !actionUIWinUIElementSetEnabled(layout.control.pointer, enabled) {
            ActionUIModel.shared.logger.log("Picker: \(WinUIError.last("enabling the control"))", .error)
        }
        let options = props.options
        state.tags = options.map(\.tag)
        let rows = state.kind == ActionUIWinUIChoiceMenu ? PickerRow.menu(props.sections)
                                                          : options.enumerated().map { PickerRow(.item, $1.title, option: $0) }
        state.rowOptions = rows.map(\.option)
        if rows != state.rows {
            state.rows = rows
            let titles = rows.map(\.title)
            let set: Bool
            if state.kind == ActionUIWinUIChoiceMenu {
                let kinds = rows.map { Int32(truncatingIfNeeded: $0.kind.rawValue) }
                set = withCStrings(titles) { titles in
                    kinds.withUnsafeBufferPointer { actionUIWinUIChoiceSetRows(layout.control.pointer, $0.baseAddress, titles, Int32(rows.count)) }
                }
            } else {
                set = withCStrings(titles) { actionUIWinUIChoiceSetItems(layout.control.pointer, $0, Int32(titles.count)) }
            }
            if !set {
                ActionUIModel.shared.logger.log("Picker: \(WinUIError.last("setting the options"))", .error)
            }
            layout.controlChanged()
        }
        if state.kind == ActionUIWinUIChoiceRadio {
            if !actionUIWinUIChoiceSetColumns(layout.control.pointer, props.horizontalRadioGroupLayout ? Int32(max(options.count, 1)) : 1) {
                ActionUIModel.shared.logger.log("Picker: \(WinUIError.last("laying out the radio buttons"))", .error)
            }
            // The title beside the first button: a column has a row per button.
            layout.rows = props.horizontalRadioGroupLayout ? 1 : max(options.count, 1)
        }
        let value = Picker.initialValue(node.model) as? String
        let option = value.flatMap { state.tags.firstIndex(of: $0) }
        let index = option.flatMap { option in state.rowOptions.firstIndex(of: option) } ?? -1
        let shownBefore = Int(actionUIWinUIChoiceGetSelectedIndex(layout.control.pointer))
        // Before the call, whose event can come at once; after it, what the control shows.
        state.shownIndex = index
        if !actionUIWinUIChoiceSetSelectedIndex(layout.control.pointer, Int32(index)) {
            ActionUIModel.shared.logger.log("Picker: \(WinUIError.last("selecting an option"))", .error)
        }
        state.shownIndex = Int(actionUIWinUIChoiceGetSelectedIndex(layout.control.pointer))
        if state.shownIndex != shownBefore {
            // Another item shown, which can be wider (as in the selection handler).
            layout.controlChanged()
        }
    }

    /// Calls `body` with `strings` as an array of C strings, valid during the call.
    static func withCStrings<Result>(_ strings: [String], _ body: (UnsafePointer<UnsafePointer<CChar>?>?) -> Result) -> Result {
        let copies: [UnsafeMutablePointer<CChar>] = strings.map { string in
            let utf8 = Array(string.utf8CString)
            let copy = UnsafeMutablePointer<CChar>.allocate(capacity: utf8.count)
            copy.initialize(from: utf8, count: utf8.count)
            return copy
        }
        defer { copies.forEach { $0.deallocate() } }
        let pointers: [UnsafePointer<CChar>?] = copies.map { UnsafePointer($0) }
        return pointers.withUnsafeBufferPointer { body($0.baseAddress) }
    }
}
