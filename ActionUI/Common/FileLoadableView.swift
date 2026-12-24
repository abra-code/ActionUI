//
//  FileLoadableView.swift
//  ActionUI
//

import SwiftUI

// View for synchronous loading: a local file, a bundle resource, or a description already in memory
@MainActor
public struct FileLoadableView: SwiftUI.View {
    // Where the description came from, for log messages: the file URL, or the name the caller gave to
    // in-memory data.
    let source: String
    let windowUUID: String
    let isContentView: Bool
    let parentID: Int
    let viewDidLoadActionID: String?
    let logger: any ActionUILogger

    private let element: ActionUIElement?
    private let error: Error?

    /// `around`: the origin of the content a LoadableView is in, when its renderer knows it (a
    /// template row's); nil: looked up by `parentID`.
    public init(fileURL: URL, windowUUID: String, isContentView: Bool, parentID: Int = 0, around: JSONContentOrigin? = nil,
                viewDidLoadActionID: String? = nil, logger: any ActionUILogger) {
        self.init(fileURL: fileURL, windowUUID: windowUUID, isContentView: isContentView, parentID: parentID, around: around,
                  viewDidLoadActionID: viewDidLoadActionID, shown: nil, logger: logger)
    }

    /// `shown`: what this LoadableView's view showed last (LoadableNestingGuard keeps it).
    init(fileURL: URL, windowUUID: String, isContentView: Bool, parentID: Int, around: JSONContentOrigin?,
         viewDidLoadActionID: String?, shown: ActionUIContentLoader.ShownContent?, logger: any ActionUILogger) {
        let format = ActionUIContentLoader.format(of: fileURL)
        logger.log("Determined format '\(format)' for file URL \(fileURL)", .debug)
        self.init(source: fileURL.absoluteString, origin: .file(fileURL), format: format, windowUUID: windowUUID, isContentView: isContentView, parentID: parentID, around: around, viewDidLoadActionID: viewDidLoadActionID, shown: shown, logger: logger) {
            try ActionUIContentLoader.readRegularFile(fileURL)
        }
    }

    /// Loads a description the caller already holds in memory, for example one compiled into the
    /// program. `sourceName` identifies the data in log messages. `format` is "json" or "plist".
    public init(data: Data, format: String = "json", sourceName: String, windowUUID: String, isContentView: Bool, parentID: Int = 0, viewDidLoadActionID: String? = nil, logger: any ActionUILogger) {
        self.init(source: sourceName, origin: nil, format: format, windowUUID: windowUUID, isContentView: isContentView, parentID: parentID, around: nil, viewDidLoadActionID: viewDidLoadActionID, shown: nil, logger: logger) {
            data
        }
    }

    // `origin`: where the data is read from (JSONContentOrigin), nil for data the host holds.
    private init(source: String, origin: ActionUIContentLoader.Source?, format: String, windowUUID: String, isContentView: Bool, parentID: Int, around: JSONContentOrigin?, viewDidLoadActionID: String?, shown: ActionUIContentLoader.ShownContent?, logger: any ActionUILogger, loadData: () throws -> Data) {
        self.source = source
        self.windowUUID = windowUUID
        self.isContentView = isContentView
        self.parentID = parentID
        self.viewDidLoadActionID = viewDidLoadActionID
        self.logger = logger

        // Perform synchronous loading in init
        do {
            // SwiftUI makes this view again whenever it draws the LoadableView again: what that
            // loaded from this file stays, with the values the app set in it.
            if !isContentView, let origin,
               let loaded = try ActionUIContentLoader.contentToShowAgain(from: origin, windowUUID: windowUUID, parentID: parentID, around: around, shown: shown) {
                self.element = loaded
                self.error = nil
                return
            }
            let data = try loadData()
            self.element = try ActionUIContentLoader.load(data: data, format: format, windowUUID: windowUUID, isContentView: isContentView, parentID: parentID, source: origin, around: around)
            shown?.showLastLoad(windowUUID: windowUUID, parentID: parentID)
            logger.log("Successfully loaded \(format) for LoadableView from \(source)", .debug)
            self.error = nil
            // Defer fireViewDidLoad to after current body evaluation completes
            let capturedWindowUUID = windowUUID
            let capturedParentID = parentID
            let capturedActionID = viewDidLoadActionID
            Task { @MainActor in
                ActionUIContentLoader.fireViewDidLoad(windowUUID: capturedWindowUUID, parentID: capturedParentID, actionID: capturedActionID)
            }
        } catch {
            self.element = nil
            self.error = error
            logger.log("Failed to load description for LoadableView from \(source): \(error)", .error)
        }
    }

    public var body: some SwiftUI.View {
        if let error = error {
            SwiftUI.Text("Failed to load view: \(error.localizedDescription)")
                .foregroundStyle(.red)
        } else if let element = element,
                  let windowModel = ActionUIModel.shared.windowModels[windowUUID],
                  let viewModel = windowModel.viewModels[element.id] {
            let coreView = ActionUIView(element: element, model: viewModel, windowUUID: windowUUID)
            if isContentView {
                // Window root: attach window-level sheet/fullScreenCover/alert/confirmationDialog.
                // windowRootSafeArea goes on the root CONTENT, not around WindowModalView: the
                // toast overlay in there must stay inside the safe area, below the titlebar.
                WindowModalView(windowModel: windowModel, content: AnyView(coreView.windowRootSafeArea(rootElementType: element.type)), windowUUID: windowUUID)
            } else {
                // Sub-view instance (tab pane, detail view, etc.) — no window-level modifiers
                coreView
            }
        } else {
            SwiftUI.Text("No content loaded")
        }
    }
}

// MARK: - Nesting

private struct ActionUILoadableSourcesKey: EnvironmentKey {
    static let defaultValue: [String] = []
}

extension EnvironmentValues {
    /// The sources of the LoadableViews this view is inside, outermost first.
    var actionUILoadableSources: [String] {
        get { self[ActionUILoadableSourcesKey.self] }
        set { self[ActionUILoadableSourcesKey.self] = newValue }
    }
}

/// Shows a LoadableView's content unless its source is already being shown by a LoadableView
/// around it (JSON that loads itself, directly or through others, would load without end)
/// or the LoadableViews are nested too deep (the rule is Core's `ActionUIContentLoader.nestingRefusal`).
/// The content view is made only when it may show, so a refused file is never read.
@MainActor
struct LoadableNestingGuard<Content: SwiftUI.View>: SwiftUI.View {
    @Environment(\.actionUILoadableSources) private var sources
    let source: String
    let logger: any ActionUILogger
    let content: (ActionUIContentLoader.ShownContent) -> Content
    /// What this view of the LoadableView showed last: SwiftUI keeps it as long as the view.
    @State private var shown = ActionUIContentLoader.ShownContent()

    init(source: String, logger: any ActionUILogger, @ViewBuilder content: @escaping (ActionUIContentLoader.ShownContent) -> Content) {
        self.source = source
        self.logger = logger
        self.content = content
    }

    var body: some SwiftUI.View {
        if let refusal = ActionUIContentLoader.nestingRefusal(source, inside: sources) {
            SwiftUI.Text("Failed to load view: \(refusal)")
                .foregroundStyle(.red)
                .onAppear { logger.log("LoadableView: not loading \(source): \(refusal)", .error) }
        } else {
            content(shown).environment(\.actionUILoadableSources, sources + [source])
        }
    }
}
