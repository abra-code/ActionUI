// Add-ons/ActionUIQuickLook/Tests/QuickLookTests/QuickLookGtkTests.swift
//
// The element on Linux: which of ActionUI's elements a file gets, and in a real application window how a new value, a file
// that no element shows, a missing one and the header look. An application runs once in a process, so the window's part is
// one scripted test, whose steps run on the application's main loop, with QuickLook under a wrapper that keeps the node.

#if os(Linux)

import XCTest
import ActionUI
import ActionUIAdwaitaApplication
import CAdwaita
import Dispatch
import FilePreviews
import FoundationEssentials
@testable import ActionUIQuickLook

/// QuickLook with its nodes kept by element id.
private struct KeptQuickLook: ActionUIAdwaitaElement {
    static var nodes: [Int: RenderNode] = [:]

    static var valueType: Any.Type { QuickLook.valueType }
    static var initialValue: (ViewModel) -> Any? { QuickLook.initialValue }
    static var initialStates: (ViewModel) -> [String: Any] { QuickLook.initialStates }
    static var parseStringValue: ((String, String?, any ActionUILogger) -> Any?)? { nil }
    static var serializeValueToString: ((Any, String?, any ActionUILogger) -> String?)? { nil }
    static var insertableContainers: [String: ContainerShape]? { nil }

    static func makeWidget(_ node: RenderNode) -> OpaquePointer {
        nodes[node.element.id] = node
        return QuickLook.makeWidget(node)
    }

    static func update(_ widget: OpaquePointer, _ node: RenderNode) {
        QuickLook.update(widget, node)
    }
}

@MainActor
final class QuickLookGtkTests: XCTestCase {
    private typealias Widget = UnsafeMutablePointer<GtkWidget>
    private let windowUUID = "quick-look"
    private var folder = URL(fileURLWithPath: "/")
    private var stepsRun = 0

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("quick-look-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func file(_ name: String, _ bytes: [UInt8]) throws -> String {
        let url = folder.appendingPathComponent(name)
        try Data(bytes).write(to: url)
        return url.path
    }

    private func file(_ name: String, _ text: String) throws -> String {
        try file(name, Array(text.utf8))
    }

    private func content(_ path: String, showsMarkdown: Bool = true) -> QuickLookContent? {
        QuickLookContent.preview(path).flatMap { QuickLookContent($0, path: path, showsMarkdown: showsMarkdown) }
    }

    func testEachTypeOfFileGetsItsElement() throws {
        func type(_ path: String, showsMarkdown: Bool = true) -> String? {
            content(path, showsMarkdown: showsMarkdown)?.description["type"] as? String
        }
        XCTAssertEqual(type(try file("a.png", "x")), "Image")
        XCTAssertEqual(type(try file("a.mp4", "x")), "VideoPlayer")
        XCTAssertEqual(type(try file("a.txt", "x")), "TextEditor")
        XCTAssertEqual(type(try file("a.bin", [0, 1, 2])), nil)
        XCTAssertEqual(type(folder.path), nil)
        XCTAssertEqual(type(try file("a.RTF", "{\\rtf1 x}")), nil, "its text is only its source")
        let markdown = try file("a.md", "# A")
        XCTAssertEqual(type(markdown), "ScrollView")
        XCTAssertEqual(type(markdown, showsMarkdown: false), "TextEditor", "without the add-on that draws it")
        let page = try XCTUnwrap(content(try file("a b.html", "<p>")))
        XCTAssertEqual(page.description["type"] as? String, "WebView")
        XCTAssertEqual(page.file, folder.appendingPathComponent("a b.html").path)
        let document = try XCTUnwrap(content(try file("a.pdf", "%PDF-1.4")))
        XCTAssertEqual(document.description["type"] as? String, "WebView")
        XCTAssertEqual(document.file, folder.appendingPathComponent("a.pdf").path)
        let table = try XCTUnwrap(content(try file("a.csv", "x,y\n1,2\n")))
        XCTAssertEqual(table.description["type"] as? String, "Table")
        XCTAssertEqual(table.rows, [["1", "2"]])
    }

    func testASourceIsAPathOrAFileAddress() {
        XCTAssertEqual(QuickLook.path("/a b/c.txt"), "/a b/c.txt")
        XCTAssertEqual(QuickLook.path("file:///a%20b/c.txt"), "/a b/c.txt")
        XCTAssertNil(QuickLook.path("file://server/c.txt"), "another computer's")
        XCTAssertNil(QuickLook.path("file:"))
    }

    func testThePreviewerGetsNoPage() {
        for type in ["text/html", "application/xhtml+xml", "application/x-mozilla-bookmarks"] {
            XCTAssertFalse(DesktopPreviewer.shows(contentType: type), type)
        }
        for type in ["font/ttf", "application/zip", "application/pdf", "application/octet-stream",
                     "application/vnd.openxmlformats-officedocument.wordprocessingml.document"] {
            XCTAssertTrue(DesktopPreviewer.shows(contentType: type), type)
        }
    }

    private var view: QuickLookView? { KeptQuickLook.nodes[1]?.state as? QuickLookView }

    private func text(_ label: Widget?) -> String? {
        label.map { String(cString: gtk_label_get_text(OpaquePointer($0))) }
    }

    private func isVisible(_ widget: Widget?) -> Bool {
        widget.map { gtk_widget_get_visible($0) != 0 } ?? false
    }

    /// The names of the types of the content's widgets.
    private func contentTypes() -> Set<String> {
        var types: Set<String> = []
        func walk(_ widget: Widget) {
            types.insert(String(cString: g_type_name_from_instance(UnsafeMutableRawPointer(widget).assumingMemoryBound(to: GTypeInstance.self))))
            var child = gtk_widget_get_first_child(widget)
            while let current = child {
                walk(current)
                child = gtk_widget_get_next_sibling(current)
            }
        }
        if let content = view.map({ Widget($0.content) }) {
            walk(content)
        }
        return types
    }

    func testTheElementInAWindow() throws {
        try XCTSkipUnless(gtk_init_check() != 0, "needs a display")
        // The C entry point, on the thread the application runs on: it holds on the main actor there too.
        ActionUIQuickLook_register()
        ActionUIRegistry.shared.register(KeptQuickLook.self, as: "QuickLook")
        let text = try file("text.txt", "hello")
        let table = try file("table.csv", "x,y\n1,2\n")
        let binary = try file("data.bin", [0, 1, 2, 3])
        let another = try file("other.bin", [0, 1, 2])
        let pdf = try file("report.pdf", "%PDF-1.4")
        // A page by its content, and too large for the text view.
        let page = try file("page.data", "<!DOCTYPE html><html>" + String(repeating: " ", count: FilePreview.maxTextBytes))
        // A page by its name (FilePreview), though the desktop takes it for a picture, which the previewer may show.
        let drawing = try file("drawing.svg", "<svg xmlns=\"http://www.w3.org/2000/svg\"><script>1</script></svg>")
        let missing = folder.appendingPathComponent("missing.txt").path
        var fired = 0
        var opened: [String] = []
        ActionUIModel.shared.registerActionHandler(for: "changed") { _, _, _, _, _ in fired += 1 }
        let open = QuickLookView.open
        QuickLookView.open = { path, _ in opened.append(path) }
        let (isInstalled, showInPreviewer) = (DesktopPreviewer.isInstalled, DesktopPreviewer.show)
        var hasPreviewer = true
        var previewed: [String] = []
        var previewerFails: (@MainActor (String) -> Void)?
        DesktopPreviewer.isInstalled = { hasPreviewer }
        DesktopPreviewer.show = { path, failed in
            previewed.append(path)
            previewerFails = failed
        }
        let webViewNeeds = QuickLook.webViewNeeds
        QuickLook.webViewNeeds = { "needs a package" }
        let (policy, logger) = (ActionUIModel.shared.trustPolicy, ActionUIModel.shared.logger)
        let recorder = WarningRecorder()
        defer {
            QuickLookView.open = open
            (DesktopPreviewer.isInstalled, DesktopPreviewer.show) = (isInstalled, showInPreviewer)
            QuickLook.webViewNeeds = webViewNeeds
            ActionUIQuickLook.offersOpen = true
            ActionUIQuickLook.offersHeader = true
            (ActionUIModel.shared.trustPolicy, ActionUIModel.shared.logger) = (policy, logger)
        }
        func show(_ value: String) {
            ActionUIModel.shared.setElementValue(windowUUID: windowUUID, viewID: 1, value: value)
        }

        // Each step runs after the updates of the one before it, on the main loop, and after the click of a button that was
        // activated, which GTK gives 250 ms later.
        let steps: [() -> Void] = [
            { [self] in
                XCTAssertTrue(contentTypes().contains("GtkTextView"), "\(contentTypes())")
                XCTAssertEqual(fired, 1, "the first file counts")
                XCTAssertFalse(isVisible(view?.header))
                XCTAssertFalse(isVisible(view?.information))
                XCTAssertGreaterThan(view.map { gtk_widget_get_height($0.widget) } ?? 0, 200, "it fills its place")
                show(table)
            },
            { [self] in
                XCTAssertTrue(contentTypes().contains("GtkColumnView"), "\(contentTypes())")
                XCTAssertFalse(contentTypes().contains("GtkTextView"), "in place of the text")
                XCTAssertEqual(fired, 2)
                show(table)
                show(URL(fileURLWithPath: binary).absoluteString)
            },
            { [self] in
                XCTAssertEqual(fired, 3)
                XCTAssertFalse(isVisible(view.map { Widget($0.content) }))
                XCTAssertTrue(isVisible(view?.information))
                XCTAssertEqual(self.text(view?.name), "data.bin")
                XCTAssertTrue(self.text(view?.detail)?.contains(" - 4") == true, self.text(view?.detail) ?? "")
                XCTAssertTrue(isVisible(view?.icon))
                XCTAssertTrue(isVisible(view?.previewerButton))
                _ = view.map { gtk_widget_activate($0.button) }
                _ = view.map { gtk_widget_activate($0.previewerButton) }
            },
            { [self] in
                XCTAssertEqual(opened, [binary])
                XCTAssertEqual(previewed, [binary])
                XCTAssertFalse(isVisible(view?.note))
                previewerFails?("it ended")
                XCTAssertTrue(isVisible(view?.note), "a preview that did not come up is no silence")
                XCTAssertFalse(isVisible(view?.header))
                ActionUIModel.shared.setElementProperty(windowUUID: windowUUID, viewID: 1, propertyName: "showsChrome", value: true)
            },
            { [self] in
                XCTAssertTrue(isVisible(view?.header) && isVisible(view?.headerButton))
                XCTAssertTrue(isVisible(view?.information))
                XCTAssertFalse(isVisible(view?.button), "one button to open the file")
                XCTAssertTrue(isVisible(view?.previewerButton), "the header has none")
                show(page)
            },
            { [self] in
                XCTAssertEqual(self.text(view?.name), "page.data")
                XCTAssertFalse(isVisible(view?.previewerButton), "a page would get the network")
                XCTAssertFalse(isVisible(view?.note))
                show(drawing)
            },
            { [self] in
                XCTAssertEqual(self.text(view?.name), "drawing.svg")
                XCTAssertFalse(isVisible(view?.previewerButton), "a page by its name, whatever its type")
                hasPreviewer = false
                show(binary)
            },
            { [self] in
                XCTAssertFalse(isVisible(view?.previewerButton), "a desktop without the previewer")
                XCTAssertTrue(isVisible(view?.headerButton))
                hasPreviewer = true
                ActionUIQuickLook.offersOpen = false
                show(another)
            },
            { [self] in
                XCTAssertEqual(self.text(view?.name), "other.bin")
                XCTAssertFalse(isVisible(view?.headerButton) || isVisible(view?.button), "the host offers no opening")
                XCTAssertTrue(isVisible(view?.previewerButton), "it still shows the file")
                ActionUIModel.shared.setElementProperty(windowUUID: windowUUID, viewID: 1, propertyName: "showsChrome", value: false)
            },
            { [self] in
                XCTAssertFalse(isVisible(view?.button), "without the header too")
                ActionUIModel.shared.setElementProperty(windowUUID: windowUUID, viewID: 1, propertyName: "showsChrome", value: true)
                ActionUIQuickLook.offersOpen = true
                show(pdf)
            },
            { [self] in
                XCTAssertEqual(self.text(view?.name), "report.pdf")
                XCTAssertTrue(isVisible(view?.icon) && isVisible(view?.headerButton))
                XCTAssertTrue(isVisible(view?.note))
                XCTAssertEqual(self.text(view?.note), "needs a package")
                XCTAssertTrue(isVisible(view?.previewerButton))
                previewerFails?("it ended")
                XCTAssertEqual(self.text(view?.note), "needs a package", "that was another file")
                show(missing)
            },
            { [self] in
                XCTAssertEqual(self.text(view?.name), "Cannot read missing.txt")
                XCTAssertFalse(isVisible(view?.button) || isVisible(view?.previewerButton) || isVisible(view?.icon) || isVisible(view?.detail) || isVisible(view?.note))
                XCTAssertTrue(isVisible(view?.header))
                XCTAssertEqual(self.text(view?.title), "missing.txt")
                XCTAssertFalse(isVisible(view?.headerButton), "there is nothing to open")
                show("")
            },
            { [self] in
                XCTAssertTrue(contentTypes().contains("GtkTextView"), "without a value, filePath is shown")
                XCTAssertFalse(isVisible(view?.information))
                XCTAssertEqual(self.text(view?.title), "text.txt")
                XCTAssertTrue(isVisible(view?.headerButton))
                XCTAssertEqual(fired, 10)
                ActionUIModel.shared.trustPolicy = RefusingFileLinks()
                ActionUIModel.shared.logger = recorder
                show(binary)
            },
            { [self] in
                XCTAssertEqual(self.text(view?.name), "data.bin", "the file still shows")
                XCTAssertFalse(isVisible(view?.headerButton) || isVisible(view?.button), "the content may not open a file")
                XCTAssertEqual(recorder.warnings.filter { $0.hasPrefix("Not offering to open a file in its app for element 1 ") }.count, 1,
                               "\(recorder.warnings)")
                show(another)
            },
            { [self] in
                XCTAssertFalse(isVisible(view?.headerButton) || isVisible(view?.button))
                XCTAssertEqual(recorder.warnings.filter { $0.hasPrefix("Not offering to open a file in its app for element 1 ") }.count, 1,
                               "a refusal is logged once")
                ActionUIModel.shared.trustPolicy = policy
                ActionUIQuickLook.offersHeader = false
                show(binary)
            },
            { [self] in
                XCTAssertFalse(isVisible(view?.header), "the host shows no header, whatever the JSON says")
                XCTAssertTrue(isVisible(view?.button), "so the button is with the file's information, and the content may open it again")
            },
        ]

        let document = #"{"type": "QuickLook", "id": 1, "properties": {"filePath": "\#(text)", "valueChangeActionID": "changed", "previewStyle": "normal"}}"#
        let app = AdwaitaApplication.shared
        app.applicationID = "com.abracode.actionui.quicklook.tests"
        app.handlers.windowWillPresent = { _ in
            self.run(steps[...]) {
                app.terminate()
            }
        }
        app.presentWindow(json: Data(document.utf8), windowUUID: windowUUID, title: nil)
        XCTAssertEqual(app.run(), 0)
        XCTAssertEqual(stepsRun, steps.count, "every step ran")
    }

    /// Refuses a link to a local file and keeps ActionUI's decisions otherwise.
    private struct RefusingFileLinks: ActionUITrustPolicy {
        func allows(_ capability: ActionUICapability, for origin: JSONContentOrigin) -> Bool {
            if case .openLink(let url) = capability, url.isFileURL {
                return false
            }
            return DefaultTrustPolicy.allowsByDefault(capability, for: origin)
        }
    }

    /// Keeps the warnings logged, all on the main loop here.
    private final class WarningRecorder: ActionUILogger, @unchecked Sendable {
        private(set) var warnings: [String] = []

        func log(_ message: String, _ level: LoggerLevel) {
            if level == .warning {
                warnings.append(message)
            }
        }
    }

    private func run(_ steps: ArraySlice<() -> Void>, then finish: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(500)) {
            MainActor.assumeIsolated {
                guard let step = steps.first else {
                    finish()
                    return
                }
                step()
                self.stepsRun += 1
                self.run(steps.dropFirst(), then: finish)
            }
        }
    }
}

#endif
