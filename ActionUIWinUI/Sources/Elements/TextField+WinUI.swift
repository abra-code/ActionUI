// Sources/Elements/TextField+WinUI.swift
/*
 TextField on WinUI: a TextBox, as wide as it is offered (SwiftUI's TextField is greedy in width:
 defaultExpansion horizontal), as on Linux.

 - The text is the value, else the text property (Props.initialValue); an update sets it only when
   it differs, since setting the text moves the caret.
 - The placeholder is the prompt, else the title: macOS shows the title inside the field when there
   is no prompt.
 - Typing runs Core's TextField.userEditedText (the value, then valueChangeActionID); Return and
   leaving the field run TextField.userSubmitted (actionID), as on macOS and Linux. WinUI also
   reports the renderer's own text changes, a moment later: the report that matches the text an
   update set is skipped, so a late one cannot write an older text over a newer value (the program
   setting the value again before WinUI reported the first change).

 - In a Form (a row of it or of its Sections), the title stands before the field in the Form's label
   column (FormColumn) and the field fills the rest of the row, as macOS and Linux lay it out; the
   placeholder is then the prompt alone. An empty title makes a column of 0 (the field starts 8 in), as
   on Linux (measured on macOS); a title labelsHidden hides makes it a row without a title. Being in a
   Form is read when the element is made.

 A number format shows the value as the user's locale writes it (FormattedTextField).

 axis vertical makes a field of several lines, as SwiftUI's TextField(axis: .vertical) on macOS: its
 lines wrap and it grows with them, between the fewest and most lines lineLimit gives (a line being one
 of the field's font), and past the most its text scrolls without a scroll bar. Return alone submits, as
 in a one-line field; Shift, Control or Alt with Return starts a new line (Option or Control with
 Return on macOS). Its line breaks are read as "\n", as TextEditor reads them (a TextBox keeps "\r").
 A number format keeps a field to one line, as on Apple.

 Without an actionID, Return presses the default button of the field's window or sheet, in a field of
 several lines too.

 Not yet: the axis and a format changed at run time (a field keeps the kind it was made as); textContentType,
 multilineTextAlignment
 (SwiftUI lines up a field's text with it; Linux neither); Preview's UI Automation
 operations reach a field in a Form only through its layout (none does yet). Leaving the field is
 WinUI's LostFocus; whether it also comes when the window is deactivated or a context menu opens
 (Linux submits only when the focus moves to another control) is to be measured on a desktop.
*/

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import CWinUI

extension TextField: ActionUIWinUIRenderer {
    /// The title, as SwiftUI names the control after it (the control has no title of its own: in a
    /// Form it is the separate text in the label column).
    static func defaultAccessibleName(_ node: RenderNode) -> String? {
        Props(node.properties).title
    }

    static var defaultExpansion: Expansion { .horizontal }

    static func makeView(_ node: RenderNode) throws(WinUIError) -> WinUIObject {
        guard let box = WinUIObject(adopting: actionUIWinUITextBoxCreate()) else {
            throw WinUIError.last("creating a TextBox")
        }
        let state = TextFieldState()
        // Read when the field is made, as being in a Form is: nothing undoes a field's lines.
        let props = Props(node.properties)
        state.severalLines = props.axis == .vertical && props.format == nil
        node.state = state
        WinUIEvents.connect(box, actionUIWinUITextBoxOnTextChanged, "a TextBox's text change") { [weak node, weak box] in
            // With "\n" for each line break: a TextBox keeps them as "\r" (a field of several lines).
            guard let node, let box, node.isAttached, let text = TextEditor.editorText(box) else { return }
            // The report of an update's own change (WinUI reports it later, maybe merged with a
            // second one: the text is then the last set): not the user's.
            if let state = node.state as? TextFieldState, let pending = state.pendingSet {
                state.pendingSet = nil
                if text == pending {
                    return
                }
            }
            let props = Props(node.properties)
            if let format = props.format {
                FormattedTextField.userChanged(box, node, format: format)
                return
            }
            TextField.userEditedText(text, element: node.element, model: node.model, windowUUID: node.windowModel.windowUUID,
                                     props: props)
        }
        WinUIEvents.connect(box, actionUIWinUITextBoxOnSubmit, "a TextBox's submit") { [weak node, weak box] withReturn in
            guard let node, let box, node.isAttached else { return }
            let props = Props(node.properties)
            if let format = props.format {
                FormattedTextField.commit(box, node, format: format)
            }
            TextField.userSubmitted(element: node.element, model: node.model, windowUUID: node.windowModel.windowUUID, props: props)
            if withReturn, props.actionID == nil {
                pressDefaultButton(box)
            }
        }
        // A formatted field takes the value its text shows when editing begins, as SwiftUI's.
        WinUIEvents.connect(box, actionUIWinUIElementOnFocusChanged, "a TextBox's focus") { [weak node, weak box] in
            guard let node, let box, node.isAttached, let format = Props(node.properties).format else { return }
            FormattedTextField.focusChanged(box, node, format: format)
        }
        return try inFormLayout(node, box)
    }

    /// Return in a field without an actionID has nothing to run: it presses the default button of the field's
    /// window or sheet, as on macOS and Linux.
    static func pressDefaultButton(_ box: WinUIObject) {
        _ = actionUIWinUIElementPressDefaultButton(box.pointer)
    }

    /// The field in a Form: its title before it, in the label column (TextFieldState.layout); else the
    /// field itself.
    static func inFormLayout(_ node: RenderNode, _ box: WinUIObject) throws(WinUIError) -> WinUIObject {
        guard FormColumn.isRow(node) else { return box }
        let layout = try TitledControlLayout(control: box)
        layout.controlFills = true
        (node.state as? TextFieldState)?.layout = layout
        return layout.panel.object
    }

    /// The title of a field in a Form (`layout`): shown in the label column (an empty one 0 wide), none
    /// when labelsHidden hides it.
    static func showFormTitle(_ layout: TitledControlLayout, _ title: String, _ node: RenderNode) {
        layout.setTitle(title)
        layout.titleHidden = node.isLabelsHidden
        node.textAppearance.apply(to: layout.title, what: "a field's title")
        node.applyAccessibilityHidden(to: layout.title)
        // RenderNode applies both to the view, which is the layout's panel (no Control, no
        // automation peer): the field gets them here.
        node.applyAccessibilityHidden(to: layout.control)
        if !actionUIWinUIElementSetEnabled(layout.control.pointer, !(node.isDisabled || node.isHidden)) {
            ActionUIModel.shared.logger.log("TextField: \(WinUIError.last("enabling a field"))", .error)
        }
    }

    static func update(_ view: WinUIObject, _ node: RenderNode) {
        let props = Props(node.properties)
        let state = node.state as? TextFieldState
        // In a Form the view is the layout; the field is its control.
        let view = state?.layout?.control ?? view
        node.applyTextAppearance(to: view, what: "a TextField")
        if state?.severalLines == true {
            showLines(view, node, props, state)
        }
        let text = node.model.value as? String ?? props.initialValue
        var placeholder = props.prompt ?? props.title
        if let layout = state?.layout {
            showFormTitle(layout, props.title, node)
            placeholder = props.prompt ?? ""
        }
        // Set only when it differs (the shim compares too): setting it moves the caret, and WinUI
        // reports the change, which the handler then knows to skip.
        var ok = true
        if let format = props.format {
            FormattedTextField.update(view, node, format: format)
        } else if TextEditor.editorText(view) != TextEditor.lineFeeds(text) {
            ok = actionUIWinUITextBoxSetText(view.pointer, text)
            if ok {
                state?.pendingSet = TextEditor.lineFeeds(text)
            }
        }
        let placed = state?.placeholder == placeholder || actionUIWinUITextBoxSetPlaceholder(view.pointer, placeholder)
        if placed {
            state?.placeholder = placeholder
        }
        if !(ok && placed) {
            ActionUIModel.shared.logger.log("TextField: \(WinUIError.last("showing a TextField"))", .error)
        }
    }

    /// Makes `box` a field of several lines, its height between the fewest and most lines lineLimit gives
    /// (lineRange), a line being the height of a line of the field's font.
    static func showLines(_ box: WinUIObject, _ node: RenderNode, _ props: Props, _ state: TextFieldState?) {
        let range = lineRange(props.lineLimit)
        let font = TextAppearance.winUIFont(node.textAppearance.font)
        var width = 0.0
        var height = 0.0
        guard actionUIWinUIMeasureText("Ag", font.size > 0 ? font.size : 14, font.weight > 0 ? font.weight : 400, &width, &height),
              height.isFinite, height > 0 else {
            ActionUIModel.shared.logger.log("TextField: \(WinUIError.last("measuring a line"))", .error)
            return
        }
        let lines = FieldLines(min: range.min, max: range.max, lineHeight: height)
        guard state?.lines != lines else { return }
        // At most 1000 lines either way: a huge lineLimit would make a box too tall to lay out.
        if actionUIWinUITextBoxSetFieldLines(box.pointer, UInt32(min(range.min, 1000)), UInt32(min(range.max ?? 0, 1000)), height) {
            state?.lines = lines
        } else {
            ActionUIModel.shared.logger.log("TextField: \(WinUIError.last("making a field of several lines"))", .error)
        }
    }

    /// The fewest and most lines `lineLimit` shows on a vertical field, as SwiftUI reads it (as the GTK
    /// renderer's VerticalTextField): lineLimit n is at most n lines, from 1 (SwiftUI reserves no space
    /// without reservesSpace); a range at least its min and at most its max; none, from 1 without a most.
    static func lineRange(_ lineLimit: Props.LineLimit?) -> (min: Int, max: Int?) {
        switch lineLimit {
        case .exact(let lines):
            return (1, max(lines, 1))
        case .range(let lower, let upper):
            let least = max(lower ?? 1, 1)
            return (least, upper.map { max($0, least) })
        case nil:
            return (1, nil)
        }
    }

    /// The box's text now; nil when the shim could not read it.
    static func currentText(_ box: WinUIObject) -> String? {
        guard let copy = actionUIWinUITextBoxCopyText(box.pointer) else { return nil }
        defer { actionUIWinUIFreeString(copy) }
        return String(cString: copy)
    }
}

/// What a TextField node keeps: the placeholder shown (nil before the first update) and the text an
/// update set whose change WinUI has not reported yet.
@MainActor final class TextFieldState: TitledControlHolder {
    var placeholder: String?
    var pendingSet: String?
    /// A formatted field's value (the model's String) as it last showed or wrote it: an update that finds
    /// another comes from the program and replaces the text, also while the user edits
    /// (FormattedTextField). And whether the focus is in the field: a window that becomes active again
    /// gives the focus back to the field that kept it, which is no new editing.
    var formattedValue: String?
    var editing = false
    /// A field of several lines (axis vertical without a format, read when it is made), and its lines as
    /// last set.
    var severalLines = false
    var lines: FieldLines?
    /// A TextField or SecureField in a Form: its title before it, in the Form's label column.
    var layout: TitledControlLayout?
    var titledControl: WinUIObject? { layout?.control }
}

/// The fewest and most lines of a field of several lines, and a line's height.
struct FieldLines: Equatable {
    var min: Int
    var max: Int?
    var lineHeight: Double
}
