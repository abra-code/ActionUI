// Views/AdaptiveViewRenderTests.swift
/*
 AdaptiveView in a window: it shows the layout for its own size, changes it with the size, fills its
 space, and never draws a layout at a size it is not for, nor an empty first picture.
*/

#if os(macOS)
import XCTest
import SwiftUI
import AppKit
@testable import ActionUI

@MainActor
final class AdaptiveViewRenderTests: XCTestCase {
    /// What was really drawn, in order: the probe's name and size.
    private static var drawings: [String] = []

    /// An element that notes each drawing of itself: AppKit draws a view when it puts it on screen, so
    /// a layout that is built and replaced before that leaves no note.
    private struct Probe: ActionUIViewConstruction {
        static var valueType: Any.Type { Void.self }
        static var initialValue: (ViewModel) -> Any? { { _ in nil } }
        static var initialStates: (ViewModel) -> [String: Any] { { $0.states } }
        static var parseStringValue: ((String, String?, any ActionUILogger) -> Any?)? { nil }
        static var serializeValueToString: ((Any, String?, any ActionUILogger) -> String?)? { nil }
        static var insertableContainers: [String: ContainerShape]? { nil }

        static func buildView(_ element: any ActionUIElementBase, _ model: ViewModel, _ windowUUID: String, _ properties: [String: Any], _ logger: any ActionUILogger) -> any SwiftUI.View {
            Representable(name: properties["name"] as? String ?? "?")
        }

        final class DrawingView: NSView {
            var name = ""
            override func draw(_ dirtyRect: NSRect) {
                AdaptiveViewRenderTests.drawings.append("\(name) \(Int(bounds.width))x\(Int(bounds.height))")
            }
            override func setFrameSize(_ newSize: NSSize) {
                super.setFrameSize(newSize)
                needsDisplay = true
            }
        }

        struct Representable: NSViewRepresentable {
            let name: String
            func makeNSView(context: Context) -> DrawingView { DrawingView() }
            func updateNSView(_ view: DrawingView, context: Context) { view.name = name }
            func sizeThatFits(_ proposal: ProposedViewSize, nsView: DrawingView, context: Context) -> CGSize? {
                proposal.replacingUnspecifiedDimensions()
            }
        }
    }

    private var windowUUID: String!
    private var window: NSWindow?

    override func setUp() async throws {
        try await super.setUp()
        ActionUIRegistry.shared.resetForTesting()
        ActionUIModel.resetForTesting()
        ActionUIModel.shared.logger = XCTestLogger(maxLevel: .warning)
        ActionUIRegistry.shared.register(Probe.self, as: "Probe")
        windowUUID = UUID().uuidString
        Self.drawings = []
    }

    override func tearDown() async throws {
        window?.orderOut(nil)
        window = nil
        ActionUIRegistry.shared.resetForTesting()
        ActionUIModel.resetForTesting()
        try await super.tearDown()
    }

    // MARK: Helpers

    private func probe(_ name: String, properties: [String: Any] = [:]) -> [String: Any] {
        ["type": "Probe", "id": 10, "properties": properties.merging(["name": name]) { a, _ in a }]
    }

    /// Wide from 300 points, else narrow.
    private func adaptive(wide: [String: Any], narrow: [String: Any], properties: [String: Any] = [:]) -> [String: Any] {
        ["type": "AdaptiveView", "id": 2, "properties": properties, "layouts": [
            ["name": "wide", "when": ["minWidth": 300], "content": wide],
            ["name": "narrow", "content": narrow],
        ]]
    }

    /// Puts the element in a window of that size, on screen. Nothing runs the run loop.
    private func show(_ root: [String: Any], width: CGFloat, height: CGFloat) throws {
        let element = try ActionUIModel.shared.loadDescription(from: root, windowUUID: windowUUID)
        let model = try XCTUnwrap(ActionUIModel.shared.windowModels[windowUUID]?.viewModels[element.id])
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: ActionUIView(element: element, model: model, windowUUID: windowUUID))
        host.sizingOptions = []
        window.contentView = host
        self.window = window
    }

    /// Lays out, draws and hands the picture to the screen, as AppKit does at the end of a turn of the run
    /// loop, which this does not run.
    private func display() {
        window?.contentView?.layoutSubtreeIfNeeded()
        window?.displayIfNeeded()
        CATransaction.flush()
    }

    private func resize(width: CGFloat, height: CGFloat) {
        window?.setContentSize(NSSize(width: width, height: height))
    }

    private func spin(_ seconds: Double = 0.3) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private var layout: String? { ActionUIModel.shared.getElementValue(windowUUID: windowUUID, viewID: 2) as? String }

    // MARK: Tests

    /// The second layout, so that a first drawing with the first one would be seen.
    func testTheFirstDrawingShowsTheRightLayout() throws {
        try show(adaptive(wide: probe("wide"), narrow: probe("narrow")), width: 200, height: 100)
        window?.orderFrontRegardless()
        display()
        XCTAssertEqual(Self.drawings, ["narrow 200x100"], "at once, without a turn of the run loop")
        spin()
        XCTAssertEqual(Set(Self.drawings), ["narrow 200x100"])
        XCTAssertEqual(layout, "narrow")
    }

    func testAResizeNeverDrawsALayoutAtTheOtherOnesSize() throws {
        try show(adaptive(wide: probe("wide"), narrow: probe("narrow")), width: 200, height: 100)
        window?.orderFrontRegardless()
        spin()
        Self.drawings = []
        for width in [250, 299, 300, 350, 310, 290, 500, 100] {
            resize(width: CGFloat(width), height: 100)
            display()
        }
        spin()
        XCTAssertEqual(layout, "narrow")
        for drawing in Self.drawings {
            let parts = drawing.split(separator: " ")
            let width = try XCTUnwrap(Int(parts[1].split(separator: "x")[0]))
            XCTAssertEqual(String(parts[0]), width >= 300 ? "wide" : "narrow", "\(Self.drawings)")
        }
        XCTAssertTrue(Self.drawings.contains("wide 500x100"), "\(Self.drawings)")
    }

    /// The size is the element's own, and an element beside it changes it.
    func testTheSizeIsTheSpaceTheElementIsGiven() throws {
        let side: [String: Any] = ["type": "Color", "id": 3, "properties": ["color": "red", "frame": ["width": 150], "collapsed": true]]
        try show(["type": "HStack", "id": 1, "properties": ["spacing": 0], "children": [side, adaptive(wide: probe("wide"), narrow: probe("narrow"))]],
                 width: 400, height: 100)
        display()
        XCTAssertEqual(layout, "wide")
        ActionUIModel.shared.setElementProperty(windowUUID: windowUUID, viewID: 3, propertyName: "collapsed", value: false)
        spin()
        display()
        XCTAssertEqual(layout, "narrow")
        XCTAssertEqual(Self.drawings.last, "narrow 250x100")
    }

    /// The content of a layout is wider than the space: the element still reports the space.
    func testALayoutThatIsTooLargeDoesNotKeepItself() throws {
        try show(adaptive(wide: probe("wide", properties: ["frame": ["width": 350, "height": 50]]), narrow: probe("narrow")), width: 400, height: 100)
        display()
        XCTAssertEqual(layout, "wide")
        resize(width: 250, height: 100)
        display()
        XCTAssertEqual(layout, "narrow")
        spin()
        XCTAssertEqual(layout, "narrow")
    }

    func testAppearanceActionsFollowTheLayoutShown() throws {
        var events: [String] = []
        for name in ["wide.on", "wide.off", "narrow.on", "narrow.off"] {
            ActionUIModel.shared.registerActionHandler(for: name) { _, _, _, _, _ in events.append(name) }
        }
        try show(adaptive(wide: probe("wide", properties: ["onAppearActionID": "wide.on", "onDisappearActionID": "wide.off"]),
                          narrow: probe("narrow", properties: ["onAppearActionID": "narrow.on", "onDisappearActionID": "narrow.off"])),
                 width: 400, height: 100)
        window?.orderFrontRegardless()
        display()
        spin()
        XCTAssertEqual(events, ["wide.on"], "the layout not shown is not built")
        resize(width: 200, height: 100)
        display()
        spin()
        XCTAssertEqual(events.sorted(), ["narrow.on", "wide.off", "wide.on"])
    }

    /// The view made again (as when a screen is opened again) shows the layout it had at once.
    func testMadeAgainItKeepsItsLayout() throws {
        try show(["type": "VStack", "id": 1, "children": [adaptive(wide: probe("wide"), narrow: probe("narrow"))]], width: 200, height: 100)
        window?.orderFrontRegardless()
        display()
        for collapsed in [true, false] {
            Self.drawings = []
            ActionUIModel.shared.setElementProperty(windowUUID: windowUUID, viewID: 2, propertyName: "collapsed", value: collapsed)
            spin()
        }
        XCTAssertEqual(Set(Self.drawings), ["narrow 200x100"])
    }

    /// A LoadableView that loads other content has a new view model at the same place: it shows a layout too.
    func testContentLoadedAgainShowsALayout() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("adaptive-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func file(_ name: String, id: Int) throws -> String {
            let url = folder.appendingPathComponent(name)
            var json = adaptive(wide: probe("wide"), narrow: probe("narrow"))
            json["id"] = id
            try JSONSerialization.data(withJSONObject: json).write(to: url)
            return url.path
        }
        let sources = [try file("First.json", id: 2), try file("Copy.json", id: 2), try file("Other.json", id: 3)]
        let root = try JSONSerialization.data(withJSONObject: [
            "type": "VStack", "id": 1, "children": [["type": "LoadableView", "id": 5, "properties": ["filePath": sources[0]]]],
        ] as [String: Any])
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: FileLoadableView(data: root, sourceName: "root", windowUUID: windowUUID, isContentView: true,
                                                                      logger: ActionUIModel.shared.logger).frame(width: 400, height: 100))
        window.orderFrontRegardless()
        self.window = window
        spin()
        XCTAssertEqual(layout, "wide")
        for (source, id) in [(sources[1], 2), (sources[2], 3)] {
            ActionUIModel.shared.setElementValue(windowUUID: windowUUID, viewID: 5, value: source)
            spin()
            XCTAssertEqual(ActionUIModel.shared.getElementValue(windowUUID: windowUUID, viewID: id) as? String, "wide", source)
        }
    }

    private func carrier(_ id: Int) -> [String: Any] {
        ["type": "Button", "id": id, "properties": ["title": "W", "sheetOnDismissActionID": "gone"],
         "sheet": ["type": "Color", "properties": ["color": "red", "frame": ["width": 100, "height": 60]]]]
    }

    /// Opens the sheet of 10 in the wide layout, then shows the narrow one and the wide one again: how many
    /// sheets are open each time, and the dismiss actions.
    private func sheets(narrow: [String: Any]) throws -> (open: [Int], dismissed: [Int]) {
        var dismissed: [Int] = []
        ActionUIModel.shared.registerActionHandler(for: "gone") { _, _, viewID, _, _ in
            MainActor.assumeIsolated { dismissed.append(viewID) }
        }
        try show(adaptive(wide: carrier(10), narrow: narrow), width: 400, height: 200)
        window?.orderFrontRegardless()
        spin()
        ActionUIModel.shared.setElementState(windowUUID: windowUUID, viewID: 10, key: "sheetVisible", value: true)
        spin(1)
        var open = [window?.sheets.count ?? 0]
        for width in [200.0, 400] {
            resize(width: width, height: 200)
            spin(1.2)
            open.append(window?.sheets.count ?? 0)
        }
        let result = (open, dismissed)
        for sheet in window?.sheets ?? [] { window?.endSheet(sheet) }
        spin()
        XCTAssertEqual(dismissed.count, result.1.count + (open.last ?? 0), "a sheet really dismissed fires, whatever its element's layouts")
        return result
    }

    func testASheetOnlyTheLayoutLeftHasClosesForGood() throws {
        let result = try sheets(narrow: ["type": "Text", "id": 11])
        XCTAssertEqual(result.open, [1, 0, 0])
        XCTAssertEqual(result.dismissed, [10])
    }

    func testASheetBothLayoutsHaveStays() throws {
        let result = try sheets(narrow: carrier(10))
        XCTAssertEqual(result.open, [1, 1, 1])
        XCTAssertEqual(result.dismissed, [], "it is still open")
    }

    func testNothingInATemplate() throws {
        ActionUIModel.shared.logger = ConsoleLogger(maxLevel: .error)
        try show(["type": "VStack", "id": 1, "template": adaptive(wide: probe("wide"), narrow: probe("narrow"))], width: 200, height: 100)
        ActionUIModel.shared.setElementRows(windowUUID: windowUUID, viewID: 1, rows: [["a"], ["b"]])
        window?.orderFrontRegardless()
        display()
        spin()
        XCTAssertEqual(Self.drawings, [])
    }
}
#endif
