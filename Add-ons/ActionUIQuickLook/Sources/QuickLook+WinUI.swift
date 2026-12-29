// Add-ons/ActionUIQuickLook/Sources/QuickLook+WinUI.swift
/*
 The QuickLook element on Windows, the counterpart of QuickLook.swift and QuickLook+Adwaita.swift: the same JSON (the sample
 and the properties are in QuickLook.swift). As on Linux, the element shows a file with ActionUI's own elements
 (QuickLookContent), and a file that none of them shows by its icon, name, kind and size, with a button (not for a program) that opens it in
 its own app.

 As on Apple: the value is the path (or a file: address), else "filePath"; the same source is not loaded again;
 valueChangeActionID fires after each new one; and the trust policy is asked about the file first. "previewStyle" is macOS
 only. "showsChrome" shows a header with the name and "Open".

 Built only from ActionUI's interface for add-ons (ActionUIWinUIElement, RenderNode) and the shim's C functions (CWinUI).
*/

#if os(Windows)

import ActionUI
import CWinUI
import FilePreviews
import FoundationEssentials
import WinSDK

struct QuickLook: ActionUIWinUIElement {
    static var valueType: Any.Type { String.self }
    static var initialValue: (ViewModel) -> Any? { { model in (model.value as? String) ?? "" } }
    static var initialStates: (ViewModel) -> [String: Any] { { model in model.states } }
    static var parseStringValue: ((String, String?, any ActionUILogger) -> Any?)? { nil }
    static var serializeValueToString: ((Any, String?, any ActionUILogger) -> String?)? { nil }
    static var insertableContainers: [String: ContainerShape]? { nil }

    static func makeView(_ node: RenderNode) -> OpaquePointer? {
        guard let content = ShimObject(adopting: node.makeContentView()), let view = QuickLookView(content: content) else {
            return nil
        }
        node.state = view
        return actionUIWinUIRetain(view.panel.pointer)
    }

    static func update(_ object: OpaquePointer, _ node: RenderNode) {
        guard let view = node.state as? QuickLookView else { return }
        let properties = node.properties
        let source = named(node.model.value) ?? named(properties["filePath"])
        view.showsHeader(properties["showsChrome"] as? Bool ?? false)
        guard source != view.source else { return }
        view.source = source
        show(source.flatMap(path), in: view, node)
        if let actionID = properties["valueChangeActionID"] as? String {
            // After this update, which fires no action itself.
            Task { @MainActor [weak node] in
                guard let node else { return }
                ActionUIModel.shared.actionHandler(actionID, windowUUID: node.windowUUID, viewID: node.element.id, viewPartID: 0,
                                                   model: node.model)
            }
        }
    }

    static func expansion(_ node: RenderNode) -> ActionUIExpansion { .both }

    /// It shows a file in whatever room it has.
    static func compression(_ node: RenderNode) -> ActionUIExpansion { .both }

    private static func named(_ value: Any?) -> String? {
        (value as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The full path that a source names, which is the one the trust policy is asked about and the one that is opened; nil
    /// for the address of something that is no file, and for a path that Windows cannot make whole. Nothing here touches
    /// the file: a path can reach a server.
    static func path(_ source: String) -> String? {
        guard source.lowercased().hasPrefix("file:") else {
            return fullPath(source)
        }
        guard let url = URL(string: source), url.isFileURL else { return nil }
        let path = url.path(percentEncoded: false)
        let host = url.host(percentEncoded: false) ?? ""
        guard host.isEmpty || host.lowercased() == "localhost" else {
            return fullPath("\\\\" + host + path)
        }
        // "/C:/folder" is C:\folder.
        let characters = Array(path.unicodeScalars.prefix(3))
        let hasDrive = characters.count == 3 && characters[0] == "/" && characters[2] == ":"
        return path.isEmpty ? nil : fullPath(hasDrive ? String(path.dropFirst()) : path)
    }

    /// Windows makes it from the text and the current folders.
    private static func fullPath(_ path: String) -> String? {
        path.withCString(encodedAs: UTF16.self) { text -> String? in
            let needed = GetFullPathNameW(text, 0, nil, nil)
            guard needed > 0 else { return nil }
            var buffer = [WCHAR](repeating: 0, count: Int(needed))
            let written = GetFullPathNameW(text, needed, &buffer, nil)
            guard written > 0, written < needed else { return nil }
            return String(decoding: buffer.prefix(Int(written)), as: UTF16.self)
        }
    }

    /// The part of a path after its last separator.
    static func name(_ path: String) -> String {
        path.unicodeScalars.lastIndex { $0 == "\\" || $0 == "/" }.map { String(path[path.unicodeScalars.index(after: $0)...]) } ?? path
    }

    private static func show(_ path: String?, in view: QuickLookView, _ node: RenderNode) {
        // Asked once for each file, as each question may log a refusal.
        let readable = path.flatMap { node.readsLocalFile($0) ? $0 : nil }
        var content = readable.flatMap { path in
            QuickLookContent.preview(path).flatMap {
                QuickLookContent($0, path: path, showsMarkdown: ActionUIRegistry.shared.isRegistered("RichText"))
            }
        }
        do {
            try node.showContent(content?.description, rows: content?.rows, file: content?.file)
        } catch {
            ActionUIModel.shared.logger.log("QuickLook: no content for \(path ?? ""): \(error)", .error)
            content = nil
        }
        let name = path.map(Self.name) ?? view.source
        // A source that may not be read looks as one that is not there. A folder is no file here.
        let size = content == nil ? readable.flatMap(RegularFile.size) : nil
        view.show(name: name, file: content != nil || size != nil ? readable : nil, hasContent: content != nil, size: size)
    }
}

/// One reference to a WinUI object of the shim's, given back when this goes.
final class ShimObject {
    let pointer: OpaquePointer

    init?(adopting pointer: OpaquePointer?) {
        guard let pointer else { return nil }
        self.pointer = pointer
    }

    deinit {
        actionUIWinUIRelease(pointer)
    }
}

/// The element's objects: the header, and under it the content or the information about the file.
@MainActor
final class QuickLookView {
    let panel: ShimObject
    private let layout: QuickLookLayout

    /// What was applied last.
    var source: String?
    /// The file that "Open" opens.
    private var file: String?

    /// Nil when an object could not be made; the shim's last error says why.
    init?(content: ShimObject) {
        guard let layout = QuickLookLayout(content: content) else { return nil }
        self.layout = layout
        // The panel keeps the layout until it is gone. On failure the shim has already given the layout back.
        guard let panel = ShimObject(adopting: actionUIWinUIPanelCreate(
            { context, _, available in
                let layout = context.map { Unmanaged<QuickLookLayout>.fromOpaque($0).takeUnretainedValue() }
                return MainActor.assumeIsolated { layout?.measure(available) ?? ActionUIWinUISize(width: 0, height: 0) }
            },
            { context, _, size in
                let layout = context.map { Unmanaged<QuickLookLayout>.fromOpaque($0).takeUnretainedValue() }
                MainActor.assumeIsolated { layout?.arrange(size) }
            },
            Unmanaged.passRetained(layout).toOpaque(),
            { context in context.map { Unmanaged<QuickLookLayout>.fromOpaque($0).release() } })) else { return nil }
        self.panel = panel
        for (index, child) in layout.children.enumerated() {
            guard actionUIWinUIPanelInsertChild(panel.pointer, Int32(index), child.pointer) else { return nil }
        }
        for button in [layout.headerButton, layout.button] {
            // The buttons go with this view's panel, and their handler holds the view weakly.
            guard actionUIWinUIButtonOnClick(
                button.pointer,
                { context in
                    let weak = context.map { Unmanaged<WeakView>.fromOpaque($0).takeUnretainedValue() }
                    MainActor.assumeIsolated { weak?.view?.openFile() }
                },
                Unmanaged.passRetained(WeakView(self)).toOpaque(),
                { context in context.map { Unmanaged<WeakView>.fromOpaque($0).release() } }) else { return nil }
        }
        show(name: nil, file: nil, hasContent: false, size: nil)
    }

    @MainActor
    private final class WeakView {
        weak var view: QuickLookView?
        init(_ view: QuickLookView) { self.view = view }
    }

    private func openFile() {
        if let file, !actionUIWinUIOpenFile(file) {
            ActionUIModel.shared.logger.log("QuickLook: cannot open \(file)", .error)
        }
    }

    func showsHeader(_ shows: Bool) {
        guard shows != layout.showsHeader else { return }
        layout.showsHeader = shows
        changed()
    }

    /// `file`: what both buttons open, unless it is a program; nil when there is nothing to open, which cannot be read then. Without content, the
    /// file's information shows: its icon, name, kind and `size`.
    func show(name: String?, file: String?, hasContent: Bool, size: Int?) {
        self.file = file
        layout.opens = ActionUIQuickLook.offersOpen && file.map { !actionUIWinUIFileIsProgram($0) } ?? false
        layout.showsDetail = file != nil
        layout.showsContent = hasContent
        layout.showsInformation = !hasContent && name != nil
        _ = actionUIWinUITextBlockSetText(layout.title.pointer, name ?? "No file")
        if let name, !hasContent {
            _ = actionUIWinUITextBlockSetText(layout.name.pointer, file == nil ? "Cannot read \(name)" : name)
            var details: [String] = []
            var large = false
            if let size {
                details = [Self.text(actionUIWinUICopyFileKind(name)), Self.text(actionUIWinUICopyByteSize(Int64(size)))].compactMap { $0 }
            }
            layout.iconSize = size != nil && actionUIWinUIImageShowFileIcon(layout.icon.pointer, name, &large) ? (large ? 96 : 48) : 0
            _ = actionUIWinUITextBlockClearRuns(layout.detail.pointer)
            _ = actionUIWinUITextBlockAddThemeRun(layout.detail.pointer, details.joined(separator: " - "), 0, "TextFillColorSecondaryBrush")
        }
        changed()
    }

    /// The shim's string, which goes.
    private static func text(_ string: UnsafeMutablePointer<CChar>?) -> String? {
        guard let string else { return nil }
        defer { actionUIWinUIFreeString(string) }
        let text = String(cString: string)
        return text.isEmpty ? nil : text
    }

    private func changed() {
        layout.applyVisibility()
        _ = actionUIWinUIElementInvalidateMeasure(panel.pointer)
    }
}

/// Lays the element out: the header over its whole width, and the content, or the information in the middle, in the rest.
@MainActor
final class QuickLookLayout {
    let title: ShimObject
    let headerButton: ShimObject
    let separator: ShimObject
    let content: ShimObject
    let icon: ShimObject
    let name: ShimObject
    let detail: ShimObject
    let button: ShimObject

    var showsHeader = false
    var showsContent = false
    var showsInformation = false
    var showsDetail = false
    /// Whether the buttons are there: not for a program, which nothing in a preview may start, or when the host offers none.
    var opens = false
    /// The side of the icon's square; 0 without one.
    var iconSize = 0.0

    private static let margin = 12.0
    private static let headerPadding = 6.0
    private static let spacing = 6.0
    /// The information's parts that show, with the size of each, from the last measure pass.
    private var column: [(object: ShimObject, size: ActionUIWinUISize)] = []
    private var titleSize = ActionUIWinUISize(width: 0, height: 0)
    private var headerButtonSize = ActionUIWinUISize(width: 0, height: 0)

    var children: [ShimObject] { [title, headerButton, separator, content, icon, name, detail, button] }

    init?(content: ShimObject) {
        guard let title = ShimObject(adopting: actionUIWinUITextBlockCreate()),
              let headerButton = ShimObject(adopting: actionUIWinUIButtonCreate()),
              let separator = ShimObject(adopting: actionUIWinUIPanelCreate({ _, _, _ in ActionUIWinUISize(width: 0, height: 0) },
                                                                            { _, _, _ in }, nil, nil)),
              let icon = ShimObject(adopting: actionUIWinUIImageCreate()),
              let name = ShimObject(adopting: actionUIWinUITextBlockCreate()),
              let detail = ShimObject(adopting: actionUIWinUITextBlockCreate()),
              let button = ShimObject(adopting: actionUIWinUIButtonCreate()) else { return nil }
        self.title = title
        self.headerButton = headerButton
        self.separator = separator
        self.content = content
        self.icon = icon
        self.name = name
        self.detail = detail
        self.button = button
        _ = actionUIWinUITextBlockSetTrimmed(title.pointer, true)
        _ = actionUIWinUIElementSetBrush(separator.pointer, ActionUIWinUIBrushBackground, nil, "DividerStrokeColorDefaultBrush")
        for heading in [title, name] {
            _ = actionUIWinUIElementSetFont(heading.pointer, nil, 0, 600)
        }
        for text in [name, detail] {
            _ = actionUIWinUITextBlockSetWraps(text.pointer, true)
            _ = actionUIWinUITextBlockSetAlignment(text.pointer, ActionUIWinUITextCenter)
        }
        for each in [headerButton, button] {
            _ = actionUIWinUIButtonSetTitle(each.pointer, "Open")
            _ = actionUIWinUIElementSetToolTip(each.pointer, "Open in default app")
        }
        _ = actionUIWinUIButtonSetStyle(headerButton.pointer, ActionUIWinUIButtonStyleBorderless)
        _ = actionUIWinUIImageSetStretch(icon.pointer, ActionUIWinUIImageStretchFit)
    }

    func applyVisibility() {
        let shown: [(ShimObject, Bool)] = [
            (title, showsHeader), (headerButton, showsHeader && opens), (separator, showsHeader),
            (content, showsContent), (icon, showsInformation && iconSize > 0), (name, showsInformation),
            (detail, showsInformation && showsDetail),
            // One button to open the file.
            (button, showsInformation && opens && !showsHeader),
        ]
        for (object, shows) in shown {
            _ = actionUIWinUIElementSetCollapsed(object.pointer, !shows)
        }
    }

    private var headerHeight: Double {
        showsHeader ? max(titleSize.height, headerButtonSize.height) + 2 * Self.headerPadding + 1 : 0
    }

    func measure(_ available: ActionUIWinUISize) -> ActionUIWinUISize {
        let unbounded = ActionUIWinUISize(width: .infinity, height: .infinity)
        headerButtonSize = actionUIWinUIElementMeasure(headerButton.pointer, unbounded)
        titleSize = actionUIWinUIElementMeasure(title.pointer, ActionUIWinUISize(
            width: max(available.width - headerButtonSize.width - 3 * Self.margin, 0), height: .infinity))
        _ = actionUIWinUIElementMeasure(separator.pointer, ActionUIWinUISize(width: available.width, height: 1))
        let rest = ActionUIWinUISize(width: available.width, height: max(available.height - headerHeight, 0))
        let contentSize = actionUIWinUIElementMeasure(content.pointer, rest)
        let inside = ActionUIWinUISize(width: max(available.width - 2 * Self.margin, 0), height: .infinity)
        column = []
        if showsInformation {
            for object in [icon, name, detail, button] {
                let offered = object === icon ? ActionUIWinUISize(width: iconSize, height: iconSize) : inside
                let size = actionUIWinUIElementMeasure(object.pointer, offered)
                if size.height > 0 {
                    column.append((object, object === icon ? offered : size))
                }
            }
        }
        let width = max(contentSize.width, (column.map(\.size.width).max() ?? 0) + 2 * Self.margin,
                        showsHeader ? titleSize.width + headerButtonSize.width + 3 * Self.margin : 0)
        let height = headerHeight + max(contentSize.height, columnHeight)
        return ActionUIWinUISize(width: available.width.isFinite ? available.width : width,
                                 height: available.height.isFinite ? available.height : height)
    }

    private var columnHeight: Double {
        column.map(\.size.height).reduce(0, +) + Self.spacing * Double(max(column.count - 1, 0))
    }

    func arrange(_ size: ActionUIWinUISize) {
        func place(_ object: ShimObject, _ x: Double, _ y: Double, _ width: Double, _ height: Double) {
            _ = actionUIWinUIElementArrange(object.pointer, ActionUIWinUIRect(x: x, y: y, width: max(width, 0), height: max(height, 0)))
        }
        let top = headerHeight
        let line = max(titleSize.height, headerButtonSize.height)
        place(title, Self.margin, Self.headerPadding + (line - titleSize.height) / 2,
              size.width - headerButtonSize.width - 3 * Self.margin, titleSize.height)
        place(headerButton, size.width - headerButtonSize.width - Self.margin, Self.headerPadding + (line - headerButtonSize.height) / 2,
              headerButtonSize.width, headerButtonSize.height)
        place(separator, 0, top - 1, size.width, 1)
        place(content, 0, top, size.width, size.height - top)
        var y = top + max((size.height - top - columnHeight) / 2, 0)
        for (object, wanted) in column {
            // The texts center their lines in the whole width.
            let isText = object === name || object === detail
            let width = isText ? size.width - 2 * Self.margin : wanted.width
            place(object, (size.width - width) / 2, y, width, wanted.height)
            y += wanted.height + Self.spacing
        }
    }
}

#endif
