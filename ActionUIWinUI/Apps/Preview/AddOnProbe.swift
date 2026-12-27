// Apps/Preview/AddOnProbe.swift
/*
 An element built the way an add-on in its own package builds one: only ActionUI's public interface
 (ActionUIWinUIElement, RenderNode) and the shim's C functions. It shows its "text" property in a
 TextBlock, prefixed with "add-on: ", and takes the width it is offered. The preview registers it as
 "AddOnProbe" for TestFiles/AddOns.json, and again as "LinkedAddOnProbe" through the linked add-ons
 call below. ContentProbe is another, which shows ActionUI's own elements (TestFiles/AddOnContents.json).
*/

import ActionUI
import CWinUI

enum AddOnProbe: ActionUIWinUIElement {
    static var valueType: Any.Type { Void.self }
    static var initialValue: (ViewModel) -> Any? { { _ in nil } }
    static var initialStates: (ViewModel) -> [String: Any] { { _ in [:] } }
    static var parseStringValue: ((String, String?, any ActionUILogger) -> Any?)? { nil }
    static var serializeValueToString: ((Any, String?, any ActionUILogger) -> String?)? { nil }
    static var insertableContainers: [String: ContainerShape]? { nil }

    static func makeView(_ node: RenderNode) -> OpaquePointer? {
        actionUIWinUITextBlockCreate()
    }

    static func update(_ view: OpaquePointer, _ node: RenderNode) {
        let text = node.properties["text"] as? String ?? ""
        _ = actionUIWinUITextBlockSetText(view, "add-on: \(text)")
    }

    static func expansion(_ node: RenderNode) -> ActionUIExpansion {
        .horizontal
    }
}

/// Shows ActionUI's elements in its own object, as QuickLook does (RenderNode.showContent): the one of its "contents" that its
/// value names by its place, else its property "place", else the first. Each has an "element" and, for a Table, its "rows".
enum ContentProbe: ActionUIWinUIElement {
    @MainActor private final class Shown {
        var place: Int?
    }

    static var valueType: Any.Type { String.self }
    static var initialValue: (ViewModel) -> Any? { { ($0.value as? String) ?? "" } }
    static var initialStates: (ViewModel) -> [String: Any] { { $0.states } }
    static var parseStringValue: ((String, String?, any ActionUILogger) -> Any?)? { nil }
    static var serializeValueToString: ((Any, String?, any ActionUILogger) -> String?)? { nil }
    static var insertableContainers: [String: ContainerShape]? { nil }

    static func makeView(_ node: RenderNode) -> OpaquePointer? {
        node.state = Shown()
        return node.makeContentView()
    }

    static func update(_ view: OpaquePointer, _ node: RenderNode) {
        let place = [node.model.value, node.properties["place"]].lazy.compactMap { $0.flatMap { Double("\($0)") } }.first.map { Int($0) } ?? 0
        guard let shown = node.state as? Shown, shown.place != place else { return }
        shown.place = place
        let contents = node.properties["contents"] as? [[String: Any]] ?? []
        let content = contents.indices.contains(place) ? contents[place] : [:]
        do {
            try node.showContent(content["element"] as? [String: Any], rows: content["rows"] as? [[String]])
        } catch {
            ActionUIModel.shared.logger.log("ContentProbe: \(error)", .error)
        }
    }

    static func expansion(_ node: RenderNode) -> ActionUIExpansion {
        .horizontal
    }
}

/// What a library that links add-ons defines (ActionUIAdwaita/Library on Linux): ActionUI calls it once,
/// before the first UI description loads, for hosts that cannot call an add-on's register(). Here it
/// registers the probe a second time, as "LinkedAddOnProbe", so TestFiles/AddOns.json shows that the
/// call arrives.
@c public func ActionUILinkedAddOns_register() {
    MainActor.assumeIsolated {
        ActionUIRegistry.shared.register(AddOnProbe.self, as: "LinkedAddOnProbe")
    }
}
