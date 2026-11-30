// Sources/Elements/FormattedTextField+WinUI.swift
/*
 A TextField with a number format (integer, decimal, percent, currency) on WinUI: the TextBox shows the
 value as the user's locale writes it (NumberFormatting, shared with Linux), and the value stays a
 String in the model, as on Apple ("12.0", "1234"). As the GTK renderer's FormattedTextField, measured
 on macOS 27 (SwiftUI's TextField(value:format:)):

 - Typing sets the value when the text starts with a number, at each change: "12abc" is 12. Text that
   does not ("abc", nothing) leaves the value as it was. An integer field drops the fraction ("0.999"
   is 0).
 - Return and leaving the field round the value to what the format shows (0.999 with two fraction
   digits is 1.0) and write it formatted again, which also undoes text that is no number.
 - Entering the field takes the value the text shows (a value of 1.239 shown as "1.24" becomes 1.24),
   as SwiftUI's field reads its text when editing begins.
 - The program changing the value while the user edits replaces the text; writing the same number
   another way ("12" for "12.0") is no change, as the binding reads a number.

 Each change of the value runs valueChangeActionID, as the Apple binding does; actionID runs after the
 rounding, so its handler sees the value shown. Such a field is one line whatever its axis, as on Apple,
 where the format takes precedence.
*/

import CWinUI

@MainActor
enum FormattedTextField {
    /// The box's text changed by the user's hand, or the focus entered it: the number at its start
    /// becomes the value.
    static func userChanged(_ box: WinUIObject, _ node: RenderNode, format: NumberFormatSpec) {
        guard let text = TextField.currentText(box), let number = NumberFormatting.number(from: text, format: format),
              let value = modelString(number, format) else { return }
        (node.state as? TextFieldState)?.formattedValue = value
        TextField.userEditedText(value, element: node.element, model: node.model, windowUUID: node.windowModel.windowUUID,
                                 props: TextField.Props(node.properties))
    }

    /// The box's focus changed: entering it takes the value its text shows (not when the focus was in
    /// it already, its window becoming active again); leaving it ends the editing.
    static func focusChanged(_ box: WinUIObject, _ node: RenderNode, format: NumberFormatSpec) {
        guard let state = node.state as? TextFieldState else { return }
        let focused = actionUIWinUIElementHasFocus(box.pointer)
        if !focused {
            state.editing = false
            return
        }
        guard !state.editing else { return }
        state.editing = true
        userChanged(box, node, format: format)
    }

    /// Return or the focus leaving: the value rounded to what is shown, written formatted again.
    static func commit(_ box: WinUIObject, _ node: RenderNode, format: NumberFormatSpec) {
        let props = TextField.Props(node.properties)
        let current = currentValue(node, props)
        let shown = NumberFormatting.string(number(of: current, format), format: format)
        let rounded = NumberFormatting.number(from: shown, format: format).flatMap { modelString($0, format) } ?? current
        let state = node.state as? TextFieldState
        state?.formattedValue = rounded
        TextField.userEditedText(rounded, element: node.element, model: node.model, windowUUID: node.windowModel.windowUUID,
                                 props: props)
        show(NumberFormatting.string(number(of: rounded, format), format: format), in: box, state: state)
    }

    /// The renderer's update: the value formatted, unless the user is editing the value the field itself
    /// wrote.
    static func update(_ box: WinUIObject, _ node: RenderNode, format: NumberFormatSpec) {
        let value = currentValue(node, TextField.Props(node.properties))
        guard let state = node.state as? TextFieldState else { return }
        let focused = actionUIWinUIElementHasFocus(box.pointer)
        // The focus can leave inside an update (the field disabled) before WinUI reports it.
        if !focused { state.editing = false }
        let changed = state.formattedValue.map { number(of: $0, format) != number(of: value, format) } ?? true
        guard changed || !focused else { return }
        state.formattedValue = value
        show(NumberFormatting.string(number(of: value, format), format: format), in: box, state: state)
    }

    /// Shows `text` in the box when it differs; WinUI's later report of the change is skipped as the
    /// renderer's own (TextFieldState.pendingSet).
    private static func show(_ text: String, in box: WinUIObject, state: TextFieldState?) {
        guard TextField.currentText(box) != text else { return }
        if actionUIWinUITextBoxSetText(box.pointer, text) {
            state?.pendingSet = text
        } else {
            ActionUIModel.shared.logger.log("TextField: \(WinUIError.last("showing a formatted value"))", .error)
        }
    }

    /// The model's value, else the initial one.
    private static func currentValue(_ node: RenderNode, _ props: TextField.Props) -> String {
        node.model.value as? String ?? props.initialValue
    }

    /// The value as the Apple binding reads it: Int(text) for an integer field, else Double(text); 0 when
    /// it is neither.
    static func number(of value: String, _ format: NumberFormatSpec) -> Double {
        if case .integer = format { return Int(value).map(Double.init) ?? 0 }
        return Double(value) ?? 0
    }

    /// The model's String for a number read from the text, as the Apple binding writes it: an integer
    /// field's without its fraction ("12"), else Double's ("12.0"); nil for an integer beyond Int.
    static func modelString(_ number: Double, _ format: NumberFormatSpec) -> String? {
        guard case .integer = format else { return String(number) }
        guard let integer = Int(exactly: number.rounded(.towardZero)) else { return nil }
        return String(integer)
    }
}
