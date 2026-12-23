// Core/Helpers/CollapsedHelper.swift
/*
 The questions about the `collapsed` property that the renderers ask before they have a view: whether
 an element is out of the layout now, and which rows of a template container are shown.
*/

@MainActor
enum CollapsedHelper {
    /// Whether `element` is out of the layout now: its view model's current property in `windowModel`,
    /// else its own. A tracked read. Without a window model (a template row's elements, which have
    /// none of their own in the window) the element's own property.
    static func isCollapsed(_ element: any ActionUIElementBase, in windowModel: WindowModel?) -> Bool {
        let properties = windowModel?.viewModels[element.id].map {
            ActionUIRegistry.shared.currentProperties(element: element, model: $0)
        } ?? element.properties
        return properties["collapsed"] as? Bool == true
    }

    /// The indices of the content rows whose instance of `template` is in the layout: all of them, or,
    /// for a template with `collapsed`, those it is false for ("$2" reads the row's second column).
    static func shownRowIndices(of template: (any ActionUIElementBase)?, rows: [[String]]) -> [Int] {
        switch template?.properties["collapsed"] {
        case let collapsed as Bool:
            return collapsed ? [] : Array(rows.indices)
        case let text as String:
            return rows.indices.filter {
                TemplateHelper.rowBool(TemplateHelper.substituteString(text, row: rows[$0])) != true
            }
        default:
            return Array(rows.indices)
        }
    }
}
