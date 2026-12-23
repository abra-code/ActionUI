// Sources/Elements/Spacer+Adwaita.swift
/*
 Spacer on GTK: an empty widget that expands along its parent stack's axis (vertically in a
 GroupBox, whose content is a vertical stack, horizontally in LabeledContent's row; in both axes
 outside a stack), at least minLength long in that axis (8, SwiftUI's usual spacing, when not
 given, or when negative or infinite, as Apple ignores those), as SwiftUI's Spacer(minLength:) is.
*/

import CAdwaita

extension Spacer: ActionUIAdwaitaRenderer {
    static let defaultMinLength = 8.0

    static func makeWidget(_ node: RenderNode) -> WidgetPointer {
        let widget = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0)!
        // Its stack places it after the other children and puts no default spacing next to it.
        attach(SpacerMarker(), to: widget, key: spacerMarkerKey)
        return widget
    }

    static func update(_ widget: WidgetPointer, _ node: RenderNode) {
        let props = Props(node.properties)
        // A negative or infinite minLength is ignored (the default 8), as Apple ignores it.
        let given = props.minLength.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        let length = Int32(StackSolver.length(given ?? defaultMinLength))
        let axis = parentAxis(node)
        // In a ZStack beside another view it takes no room, and the ZStack keeps that view's size; alone
        // (with only Spacers or EmptyViews) it fills the ZStack both ways (measured on iOS and macOS:
        // zstack-spacer-beside-color, spacer-in-zstack-fills).
        let inert = axis == nil && node.decoration == nil && besideAnotherView(node)
        let horizontal = axis != .vertical && !inert
        let vertical = axis != .horizontal && !inert
        gtk_widget_set_size_request(widget, horizontal ? length : -1, vertical ? length : -1)
        gtk_widget_set_hexpand(widget, horizontal ? 1 : 0)
        gtk_widget_set_vexpand(widget, vertical ? 1 : 0)
    }

    /// Whether the Spacer is in a ZStack that holds a view other than a Spacer, an EmptyView or a collapsed one. A Group's
    /// children are the ZStack's own layers, as SwiftUI lays them out (the ZStack lays out a Group's
    /// children: Group.isFlattened), so a Spacer in a Group looks past it, and a Group holding only Spacers
    /// is no other view (measured on macOS: a ZStack holding a Group of a Spacer beside a Color is the
    /// Color's size). A ZStack with a template lays out one instance of its template per row
    /// (syncContent), so the template decides; its elements have no view models in the window (measured
    /// on macOS: ZStack { ForEach { Group { Spacer(); Color } } } is the Color's size).
    private static func besideAnotherView(_ node: RenderNode) -> Bool {
        var container = node.parent
        while let group = container, group.element.type == "Group", Group.isFlattened(group.widget) {
            container = group.parent
        }
        guard let zStack = container, zStack.element.type == "ZStack" else { return false }
        if let template = zStack.effectiveElement.subviews?["template"] as? any ActionUIElementBase {
            return holdsAnotherView([template], nil)
        }
        return holdsAnotherView(zStack.effectiveElement.subviews?["children"] as? [any ActionUIElementBase] ?? [],
                                zStack.model.templateContext == nil ? zStack.windowModel : nil)
    }

    /// The layers as they are now, with the children inserted into or removed from the ZStack or a
    /// Group in it at run time (effective subviews). Those are tracked reads, so the Spacer is updated
    /// when a layer comes or goes. `windowModel` is nil in a template row: its elements have no view
    /// models in the window (a registered one with the same id is another element's), and its Groups
    /// show their own children only (RenderNode.childModel).
    private static func holdsAnotherView(_ elements: [any ActionUIElementBase], _ windowModel: WindowModel?) -> Bool {
        elements.contains { element in
            if CollapsedHelper.isCollapsed(element, in: windowModel) { return false }
            switch element.type {
            case "Spacer", "EmptyView": return false
            case "Group" where element.subviews?["template"] == nil:
                let current = windowModel?.viewModels[element.id].map {
                    ActionUIRegistry.shared.applyDynamicSubviews(to: element, model: $0)
                } ?? element
                return holdsAnotherView(current.subviews?["children"] as? [any ActionUIElementBase] ?? [], windowModel)
            default: return true
            }
        }
    }

    /// The axis of the stack the element is in (from its parent element's type); nil outside a stack
    /// (also for a background or overlay view, which is not in its element's stack).
    /// In a Group or Section, its stack's (Group+Adwaita); one that no stack lays out is a VStack.
    /// Divider uses it too.
    static func parentAxis(_ node: RenderNode) -> StackAxis? {
        guard node.decoration == nil else { return nil }
        switch node.parent?.element.type {
        case "VStack", "LazyVStack", "GroupBox", "Form": return .vertical
        case "HStack", "LazyHStack", "LabeledContent": return .horizontal
        case "Group", "Section":
            guard let group = node.parent, Group.isFlattened(group.widget) else { return .vertical }
            return parentAxis(group)
        default: return nil
        }
    }
}
