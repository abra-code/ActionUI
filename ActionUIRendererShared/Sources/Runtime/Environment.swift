// Sources/Runtime/Environment.swift
/*
 The base modifiers SwiftUI passes down to descendants through its environment, resolved for one
 node from its own properties and its ancestors', the nearest setting winning:
 multilineTextAlignment, textSelection, buttonStyle, labelsHidden, controlSize and tint; and whether it
 is inside a Form, which a Form sets for its descendants (ActionUIAdwaitaRenderer.environment), as
 SwiftUI's Form passes its style down: its controls show their titles in its label column.

 Each node computes its environment once per sync, from its parent's and its own properties
 (parents sync first), and keeps it; renderers read the kept value. When a sync changes a node's
 environment, its children are marked dirty and recompute theirs, so a change reaches the
 descendants that inherit it, and an ancestor's other property changes (its padding, its value)
 re-sync no descendant.
*/

@MainActor
struct Environment: Equatable {
    /// How the lines of multi-line text align (SwiftUI's default: leading).
    var multilineTextAlignment = BaseModifiers.TextAlignment.leading
    /// Whether text can be selected (SwiftUI's default: no).
    var textSelectable = false
    /// nil: the platform's default style (never automatic).
    var buttonStyle: BaseModifiers.ButtonStyleName?
    /// Controls show no title of their own (SwiftUI's labelsHidden).
    var labelsHidden = false
    /// How large controls are (ControlSizeCSS); nil for regular, GNOME's own size.
    var controlSize: BaseModifiers.ControlSizeName?
    /// The tint (a color or shape style, as written); nil: none, the platform's accent.
    var tint: String?
    /// Inside a Form: a TextField or SecureField shows its title before it, for the label column
    /// (FormFieldTitle), where it is the placeholder elsewhere; a LabeledContent puts its title on
    /// the content's first text baseline.
    var inForm = false

    /// This environment with an element's own settings applied over it: the nearest setting
    /// wins; automatic sets no button style, so one from further up stays (as on Apple);
    /// labelsHidden from any ancestor stays.
    func applying(_ modifiers: BaseModifiers) -> Environment {
        var environment = self
        if let alignment = modifiers.multilineTextAlignment {
            environment.multilineTextAlignment = alignment
        }
        switch modifiers.textSelection {
        case .enabled: environment.textSelectable = true
        case .disabled: environment.textSelectable = false
        case nil: break
        }
        if let style = modifiers.buttonStyle, style != .automatic {
            environment.buttonStyle = style
        }
        if modifiers.labelsHidden {
            environment.labelsHidden = true
        }
        if let size = modifiers.controlSize {
            environment.controlSize = size
        }
        // A tint that is no color is left out, as Apple's renderer leaves it out: one from further
        // up stays.
        if let tint = modifiers.tint, ShapeStyleSpec.parse(tint) != nil {
            environment.tint = tint
        }
        return environment
    }
}
