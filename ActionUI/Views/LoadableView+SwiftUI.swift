// SwiftUI rendering of LoadableView; its portable part is in Core/Elements/LoadableView.swift.

import SwiftUI
import Foundation

extension LoadableView: ActionUISwiftUIRenderer {
    static func buildView(_ element: any ActionUIElementBase, _ model: ViewModel, _ windowUUID: String, _ properties: [String: Any], _ logger: any ActionUILogger) -> any SwiftUI.View {

        let props = Props(properties)
        let isContentView = false
        let viewDidLoadActionID = props.viewDidLoadActionID
        // The window notes the source shown, so that content from another is not shown again. Not a
        // template row's: the rows' LoadableViews share one id, which may even be another element's.
        func showSource(_ source: ActionUIContentLoader.Source?) {
            guard model.templateContext == nil else { return }
            ActionUIModel.shared.windowModels[windowUUID]?.showSource(source, parentID: element.id)
        }
        // Use model.value if set (heuristics to interpret), else fall back to the current properties
        guard let value = Self.initialValue(model) as? String, !value.isEmpty else {
            logger.log("No valid source for LoadableView, displaying error SwiftUI.Text", .warning)
            showSource(nil)
            return SwiftUI.Text("No valid source provided")
        }

        // Where the text points (Core/Common/ActionUIContentLoader.swift): a remote URL, a file, or a
        // resource of the app: in the host's resource folder (ActionUIResourceFolder), then
        // bundled with the program.
        let source = ActionUIContentLoader.source(
            for: value,
            bundleURL: resourceURL,
            logger: logger
        )
        showSource(try? source.get())
        // In a template row it is judged by its row's container, and may not carry another element's
        // id, whose place in the window its content would take.
        if let refusal = ActionUIContentLoader.templateIDRefusal(windowUUID: windowUUID, viewID: element.id, model: model, logger: logger) {
            return SwiftUI.Text("Failed to load view: \(refusal)").foregroundStyle(.red)
        }
        let around = ActionUIContentLoader.templateSurroundings(windowUUID: windowUUID, model: model)
        // The trust policy may refuse the source (ActionUICapability.load), before anything is read.
        if case .success(let found) = source,
           let refusal = ActionUIContentLoader.loadRefusal(found, windowUUID: windowUUID, parentID: element.id, around: around, logger: logger) {
            return SwiftUI.Text("Failed to load view: \(refusal)").foregroundStyle(.red)
        }
        switch source {
        case .failure(let error):
            return SwiftUI.Text(error.message)
        // Each kind behind LoadableNestingGuard (Common/FileLoadableView.swift): JSON that
        // loads itself is refused at the repeat, and nesting stops at a fixed depth.
        case .success(.remote(let url)):
            return LoadableNestingGuard(source: ActionUIContentLoader.nestingKey(for: .remote(url)), logger: logger) { shown in
                RemoteLoadableView(url: url, windowUUID: windowUUID, isContentView: isContentView, parentID: element.id, around: around, viewDidLoadActionID: viewDidLoadActionID, shown: shown, logger: logger)
                    // Another address is another view, with a load of its own.
                    .id(url)
            }
        case .success(.file(let fileURL)):
            return LoadableNestingGuard(source: ActionUIContentLoader.nestingKey(for: .file(fileURL)), logger: logger) { shown in
                FileLoadableView(fileURL: fileURL, windowUUID: windowUUID, isContentView: isContentView, parentID: element.id, around: around, viewDidLoadActionID: viewDidLoadActionID, shown: shown, logger: logger)
            }
        }
    }

    /// A resource of the app by name and extension: in the host's resource folder
    /// (ActionUIResourceFolder), then in the main bundle.
    nonisolated static func resourceURL(_ name: String, _ ext: String) -> URL? {
        ActionUIResourceFolder.file("\(name).\(ext)").map { URL(fileURLWithPath: $0) }
            ?? Bundle.main.url(forResource: name, withExtension: ext)
    }
}
