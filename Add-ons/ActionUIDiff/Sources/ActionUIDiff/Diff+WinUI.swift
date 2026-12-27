// Add-ons/ActionUIDiff/Sources/ActionUIDiff/Diff+WinUI.swift
/*
 The Diff element on Windows, the counterpart of Diff.swift and Diff+Adwaita.swift: the same JSON (the sample and
 the properties are in Diff.swift) over DiffWinUIView (DiffViewWinUI/), which draws the diff with WinUI.

 As on Apple and Linux: display-only (no value), every property live, text winning over file per side
 (DiffInput.swift), and a file that cannot be read shown as a "Cannot read <path>" note instead of a diff.
*/

#if os(Windows)

import ActionUI
import CWinUI
import DiffViewWinUI

struct Diff: ActionUIWinUIElement {
    // Display-only element: no observable runtime value.
    static var valueType: Any.Type { Void.self }
    static var initialValue: (ViewModel) -> Any? { { model in model.value } }
    static var initialStates: (ViewModel) -> [String: Any] { { model in model.states } }
    static var parseStringValue: ((String, String?, any ActionUILogger) -> Any?)? { nil }
    static var serializeValueToString: ((Any, String?, any ActionUILogger) -> String?)? { nil }
    static var insertableContainers: [String: ContainerShape]? { nil }

    static func makeView(_ node: RenderNode) -> OpaquePointer? {
        let made = DiffWinUIView { message, level in
            ActionUIModel.shared.logger.log(message, level == .error ? .error : .warning)
        }
        guard let made else { return nil }
        node.state = made
        // The node takes over a reference of its own; the view keeps its own.
        return actionUIWinUIRetain(made.object)
    }

    static func update(_ view: OpaquePointer, _ node: RenderNode) {
        guard let diffView = node.state as? DiffWinUIView else { return }
        let properties = node.properties
        let logger = ActionUIModel.shared.logger
        // The trust policy is asked about each file, as for the built-in Image's; DiffInput asks about the full
        // path Windows opens.
        let readsFile: (String) -> Bool = { node.readsLocalFile($0) }
        let oldInput = resolveInput(text: properties["oldText"], file: properties["oldFile"], side: "old", logger: logger, readsFile: readsFile)
        let newInput = resolveInput(text: properties["newText"], file: properties["newFile"], side: "new", logger: logger, readsFile: readsFile)

        // A file that could not be read is a note listing the path(s), not a diff against an empty side, which
        // would look like a whole file removed or added.
        var unreadablePaths: [String] = []
        if case .unreadable(let path) = oldInput {
            unreadablePaths.append(path)
        }
        if case .unreadable(let path) = newInput {
            unreadablePaths.append(path)
        }
        guard unreadablePaths.isEmpty, case .text(let oldText) = oldInput, case .text(let newText) = newInput else {
            diffView.show(note: unreadablePaths.map { "Cannot read \($0)" }.joined(separator: "\n"))
            return
        }

        let contextLines = intProperty(properties, key: "contextLines", default: 3, minimum: 0, logger: logger)
        let maxRenderedLines = intProperty(properties, key: "maxRenderedLines", default: 300, minimum: 1, logger: logger)
        diffView.show(oldText: oldText, newText: newText, contextLines: contextLines, maxRenderedLines: maxRenderedLines)
    }

    static func expansion(_ node: RenderNode) -> ActionUIExpansion {
        .horizontal
    }

    /// A row's line wraps, so a stack can make the element narrower, as a Text.
    static func compression(_ node: RenderNode) -> ActionUIExpansion {
        .horizontal
    }
}

#endif
