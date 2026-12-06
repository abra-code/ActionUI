// Views/WebLayoutParityTests.swift
/*
 The web side of the layout parity battery (the LayoutParity folder at the repository root): every
 fixture is rendered by ActionUIWeb in a WKWebView, as a browser renders it, and each Color's frame
 is read from the pixels of a snapshot and checked against LayoutParity/expected/<fixture>.json,
 which the Apple side recorded from SwiftUI's own layout (LayoutParityTests.swift).

 - The page loads ActionUIWeb's own files (src/, theme.css) through a URL scheme handler, so no
   server runs; the harness page renders one fixture at a time with Window.fromJSON(...).present.
 - Reading paint, not DOM boxes, catches what CSS paints differently (a background under padding).
 - WebKit is the engine of Safari; Chrome and Firefox lay out the same CSS the same way for these
   fixtures (flexbox and grid, no text).
*/

#if os(macOS)
import XCTest
import AppKit
import WebKit

/// Serves ActionUIWeb's files, and the harness page, to the test's web view.
@MainActor
private final class WebFiles: NSObject, WKURLSchemeHandler {
    static let scheme = "actionui-web"

    /// ActionUIWeb: this file is ActionUITests/Views/WebLayoutParityTests.swift.
    static let folder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("ActionUIWeb")

    /// Renders a fixture at the top leading corner of the page, on white.
    static let harness = """
        <!doctype html>
        <html><head><meta charset="utf-8">
        <link rel="stylesheet" href="/theme.css">
        <style>html, body { margin: 0; padding: 0; background: #ffffff; } #stage { display: flex; align-items: flex-start; }</style>
        </head><body><div id="stage"></div>
        <script>
        // A module that fails to load or to run is reported here, not as a page that never gets ready.
        window.addEventListener("error", (event) => {
            window.harnessError ??= event.message || `could not load ${event.target?.src || "a module"}`;
        }, true);
        </script>
        <script type="module">
        import { Window } from "/src/ActionUI.js";
        let current = null;
        window.renderFixture = (json) => {
            current?.dismiss();
            current = Window.fromJSON(json);
            current.present(document.getElementById("stage"));
        };
        window.harnessReady = true;
        </script></body></html>
        """

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else {
            task.didFailWithError(URLError(.badURL))
            return
        }
        let data: Data?
        if url.path == "/harness.html" {
            data = Data(Self.harness.utf8)
        } else {
            // Only files inside ActionUIWeb: url.path decodes "%2F", so "/..%2F" would climb out.
            let folder = Self.folder.standardizedFileURL.path + "/"
            let file = Self.folder.appendingPathComponent(url.path).standardizedFileURL
            data = file.path.hasPrefix(folder) ? try? Data(contentsOf: file) : nil
        }
        guard let data else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let types = ["html": "text/html", "js": "text/javascript", "mjs": "text/javascript", "css": "text/css",
                     "json": "application/json", "map": "text/plain", "svg": "image/svg+xml"]
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": types[url.pathExtension] ?? "application/octet-stream"])!
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}

/// What a call run with a deadline returned or threw, once it has.
@MainActor
private final class Outcome<T> {
    var result: Result<T, any Error>?
}

/// A WebKit call that did not return in time, or a harness page that failed.
private struct WebHarnessError: Error, CustomStringConvertible {
    let description: String
}

@MainActor
final class WebLayoutParityTests: XCTestCase {
    /// Fixtures the web renderer does not match yet, with the causes. A fixture that starts to
    /// match fails the test until it is removed here. ActionUIWeb/README.md describes them for
    /// users ("Known layout differences from SwiftUI"). The causes, found with this test:
    /// - baseline: an HStack on firstTextBaseline aligns CSS baselines, and CSS gives a box without text a baseline from its content or edge where SwiftUI lines it up by its bottom (an expanding child, a framed child, a stack without text)
    /// - padding: a view's own CSS padding is a floor under its flex share (flex-basis 0 cannot go below it), so ContentUnavailableView takes 316 of 600 where SwiftUI shares 300 and 300
    /// - form: a Form fills its parent's width with its rows at the leading edge, where macOS's hugs its rows and is centered like a VStack; its rows sit 4 lower beside a filling row; no label column
    /// - grid: a Grid's tracks are sized by their content, so a flexible cell (an unframed Color) is not drawn and the Grid does not share its stack, where SwiftUI shares the Grid's size among its columns and rows like a stack and the flexible cell fills its column and row; a Spacer or Divider in a Grid is such a cell, and an EmptyView keeps a cell (and a row of only EmptyViews a row and its spacing), where SwiftUI gives it none
    /// - geometry: a GeometryReader's share in a stack grows with its content, and flexible content in it is not drawn, where SwiftUI shares the stack like a Color and gives the content the reader's size; in a ScrollView it takes its content's length and centers it, where SwiftUI's is its ideal 10 with the content at its top leading corner
    /// - group: a Group's padding or frame goes on one box around the whole Group, which lays its children out in a column, where SwiftUI applies them to each child in the parent stack
    /// - labeledtitle: a LabeledContent's title stays on one line, so a title longer than the row pushes the content out of it, where SwiftUI wraps the title and leaves the content its minimum; letting the title wrap made the VStack size the row from the title's narrowest layout (one word per line)
    /// - lazygrid: the web's LazyVGrid and LazyHGrid do not lay out as SwiftUI's: a cell without a width in a LazyVGrid (a height in a LazyHGrid), such as an unframed Color, is not drawn, where SwiftUI fills its column (row) with it; the tracks are not 8 points apart and their block starts at the leading (top) edge instead of at the grid's alignment; and a cell sits at the start of its line instead of centered in it
    /// - lazystack: the web's LazyVStack lays out as a VStack: a child that expands along its axis (an unframed Color) shares the stack's height with the stack's siblings, where SwiftUI gives it its ideal length (10) and the LazyVStack does not grow
    /// - ideal: a stack offered its ideal length or a little more gives each child its ideal size (flex items keep their basis), where SwiftUI offers each child an even share of what is left and can leave one short
    /// - minimum: an expanding child's minimum is added to its share of the remainder (CSS flex-basis auto) instead of being sized first; basis 0 would do that but collapses a greedy child (a List with padding) to nothing in a stack sized by its content
    /// - spacerstack: a nested HStack whose first or last view is a Spacer gets the default spacing on that side in its HStack, where SwiftUI puts none there, as next to a Spacer (and the HStack then shares less room with a flexible sibling)
    /// - framedspacer: a Spacer with a frame (or in a Group with one) gets the default spacing on both sides in its HStack, where SwiftUI puts none next to it, as next to any Spacer
    /// - safearea: a safeAreaInset view and its content are not laid out along the edge: filling content is not drawn, and a bar beside fixed content is drawn over it at the same place, where SwiftUI puts the bar along the edge, safeAreaSpacing (8 by default) away and aligned by safeAreaAlignment, and gives the content the rest of the room
    /// - scrollview: a ScrollView's share along its axis grows with its content, its content is not offered the ScrollView's size across the axis, and an unframed Color in it collapses (vertical) or fills the rest (horizontal), where SwiftUI shares the axis like a Color, sizes across to the content, and gives the content its ideal length
    /// - section: a Section outside a List or Form is a column of its own, where SwiftUI lays out its children as the stack's own, as a Group's (in an HStack side by side, a Spacer in it taking the HStack's room)
    /// - overflow: a stack wider than its frame (children whose minimums add up to more than the room) starts at the frame's leading edge and spills over the trailing one, where SwiftUI centers it in the frame and it spills over both edges
    /// - text: a stack holding a Text (a GroupBox's title) is never given a size limit, so it grows past its children's caps, where SwiftUI's stops at them
    /// - textfield: a TextEditor framed to a height is drawn taller than its frame (the next view starts below it), where SwiftUI keeps the editor in its frame
    /// - recording: not a web difference: the macOS recording has no frames for Colors inside a List (its capture does not draw a List's rows), so the web's rows have nothing to match; such a fixture is for iOS (Android checks it)
    private static let knownDifferences: [String: String] = [
        "contentunavailable-width-600": "padding",
        "disclosure-list-children": "recording",
        "divider-hstack-height": "minimum",
        "form-empty-control-title": "form",
        "form-empty-text-field-title": "form",
        "form-filling-row": "form",
        "form-long-title-column": "labeledtitle",
        "form-long-title-wider-content-row": "labeledtitle",
        "form-nested-title-in-hstack": "form",
        "form-nested-titles-average": "form",
        "form-rows-hug": "form",
        "form-section-spacer": "form",
        "form-sections-add-no-space": "form",
        "form-spacer-row": "form",
        "form-text-row-spacing": "form",
        "form-title-on-content-bottom": "form",
        "form-titled-rows-on-baselines": "form",
        "geometry-fills-with-flexible-content": "geometry",
        "geometry-in-hstack-shares": "geometry",
        "geometry-in-scrollview": "geometry",
        "geometry-in-vstack-shares": "geometry",
        "grid-divider-in-row": "grid",
        "grid-emptyview-row-takes-no-row": "grid",
        "grid-emptyview-takes-no-cell": "grid",
        "grid-flexible-cell": "grid",
        "grid-flexible-cell-in-horizontal-scrollview": "grid",
        "grid-flexible-lines": "grid",
        "grid-group-children-take-cells": "grid",
        "grid-group-spacer-column-last": "grid",
        "grid-group-spacer-row-last": "grid",
        "grid-ideal-in-leading-vstack": "grid",
        "grid-in-hstack-shares": "grid",
        "grid-long-text-beside-flexible": "grid",
        "grid-spacer-column-last": "grid",
        "grid-spacer-explicit-spacing": "grid",
        "grid-spacer-mixed-lines": "grid",
        "grid-spacer-row-last": "grid",
        "group-frame-ideal-hstack": "group",
        "group-frame-per-child": "group",
        "group-padding-per-child": "group",
        "groupbox-titled-capped-in-hstack": "text",
        "hstack-baseline-expanding": "baseline",
        "hstack-baseline-frame-bottom": "baseline",
        "hstack-baseline-stack-without-text": "baseline",
        "hstack-ideal-exact-width": "ideal",
        "hstack-min-width-overflows": "overflow",
        "hstack-nested-leaves-room-to-sibling": "lazygrid",
        "hstack-nested-takes-less-than-share": "lazygrid",
        "hstack-group-framed-spacer-fixed": "framedspacer",
        "hstack-group-of-framed-spacer-fixed": "framedspacer",
        "hstack-spacer-framed-fixed": "framedspacer",
        "hstack-ideal-exact-width-leading": "ideal",
        "hstack-ideal-slightly-wider": "ideal",
        "hstack-larger-minimum-first": "minimum",
        "hstack-spacer-only-stack-no-spacing": "spacerstack",
        "hstack-nested-spacer-leading-edge": "spacerstack",
        "hstack-background-nested-spacer-edge": "spacerstack",
        "hstack-spacer-stack-shares-room": "spacerstack",
        "ignoressafearea-background-under-inset": "safearea",
        "ignoressafearea-child-under-inset": "safearea",
        "ignoressafearea-fixed-at-edges": "safearea",
        "ignoressafearea-fixed-bottom": "safearea",
        "ignoressafearea-fixed-centered": "safearea",
        "ignoressafearea-other-edge": "safearea",
        "ignoressafearea-overlay-under-inset": "safearea",
        "labeledcontent-long-title-shares-row": "labeledtitle",
        "lazyhgrid-fixed-alignment-top": "lazygrid",
        "lazyhgrid-in-vstack-between-capped": "lazygrid",
        "lazyhgrid-two-flexible": "lazygrid",
        "lazyvgrid-alignment-leading": "lazygrid",
        "lazyvgrid-emptyview-takes-no-cell": "lazygrid",
        "lazyvgrid-fixed-and-flexible": "lazygrid",
        "lazyvgrid-fixed-column-in-hstack-beside-capped": "lazygrid",
        "lazyvgrid-fixed-only": "lazygrid",
        "lazyvgrid-flexible-cells": "lazygrid",
        "lazyvgrid-group-children-take-cells": "lazygrid",
        "lazyvgrid-group-padding-per-cell": "lazygrid",
        "lazyvgrid-in-hstack-after-fixed": "lazygrid",
        "lazyvgrid-in-hstack-before-fixed": "lazygrid",
        "lazyvgrid-in-hstack-beside-fixed": "lazygrid",
        "lazyvgrid-in-hstack-beside-flexible": "lazygrid",
        "lazyvgrid-in-hstack-between-capped": "lazygrid",
        "lazyvgrid-in-vstack-hugs": "lazygrid",
        "lazyvgrid-two-flexible": "lazygrid",
        "lazyvstack-expanding-child": "lazystack",
        "nested-unbounded-spacer": "minimum",
        "safearea-bottom-filling": "safearea",
        "safearea-bottom-fixed": "safearea",
        "safearea-bottom-spacing": "safearea",
        "safearea-capped-content": "safearea",
        "safearea-capped-width-leading": "safearea",
        "safearea-fixed-filling-bar": "safearea",
        "safearea-hstack-share": "safearea",
        "safearea-inset-wider": "safearea",
        "safearea-leading-filling": "safearea",
        "safearea-scroll-list": "safearea",
        "safearea-top-aligned": "safearea",
        "safearea-unframed-bar": "safearea",
        "scrollview-horizontal-content": "scrollview",
        "scrollview-horizontal-in-hstack": "scrollview",
        "scrollview-horizontal-lazyhstack-in-vstack": "scrollview",
        "scrollview-vertical-content": "scrollview",
        "scrollview-vertical-expanding-content": "scrollview",
        "scrollview-vertical-in-vstack": "scrollview",
        "scrollview-vertical-lazyvstack-in-hstack": "scrollview",
        "section-group-hstack-spacer": "section",
        "section-hstack-children": "section",
        "table-empty-in-vstack": "minimum",
        "table-empty-padded-in-vstack": "minimum",
        "texteditor-fixed-height-fills-width": "textfield",
        "vstack-default-spacing-around-lazyhgrid": "lazygrid",
        "vstack-default-spacing-around-lazyvgrid": "lazygrid",
        "vstack-ideal-exact-height-top": "ideal",
        "zstack-spacer-in-scrollview": "scrollview",
    ]

    /// The LayoutParity folder: this file is ActionUITests/Views/WebLayoutParityTests.swift.
    private static let folder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("LayoutParity")

    private var window: NSWindow?
    private var files: WebFiles?

    override func tearDown() async throws {
        window?.orderOut(nil)
        window = nil
        files = nil
        try await super.tearDown()
    }

    /// A web view showing the harness page, ready to render.
    private func makeWebView() async throws -> WKWebView {
        let files = WebFiles()
        self.files = files
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(files, forURLScheme: WebFiles.scheme)
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800), configuration: configuration)
        let window = NSWindow(contentRect: webView.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = webView
        window.orderFrontRegardless()
        self.window = window
        webView.load(URLRequest(url: URL(string: "\(WebFiles.scheme)://local/harness.html")!))
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            // "" once ready, the error once one is reported, nil while loading.
            let state = try await withDeadline(5, "asking the harness page whether it is ready") {
                try? await webView.evaluateJavaScript("window.harnessReady === true ? '' : (window.harnessError ?? null)") as? String
            }
            if state == "" { return webView }
            if let state {
                XCTFail("the harness page failed: \(state)")
                throw WebHarnessError(description: "the harness page failed")
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw WebHarnessError(description: "the harness page did not load within 20 s")
    }

    /// Runs `body`, and fails the test when it has not returned after `seconds`: a WebKit call that
    /// never returns (a promise that never settles, a snapshot that never comes) would otherwise
    /// block the whole run. The abandoned call is left running.
    private func withDeadline<T>(_ seconds: TimeInterval, _ what: String,
                                 _ body: @escaping @MainActor () async throws -> T) async throws -> T {
        let outcome = Outcome<T>()
        let finished = expectation(description: what)
        Task { @MainActor in
            do { outcome.result = .success(try await body()) } catch { outcome.result = .failure(error) }
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: seconds)
        guard let result = outcome.result else { throw WebHarnessError(description: "\(what) took over \(Int(seconds)) s") }
        return try result.get()
    }

    func testTheWebRendererMatchesSwiftUIsFrames() async throws {
        let webView = try await makeWebView()
        let fixtures = try FileManager.default
            .contentsOfDirectory(at: Self.folder.appendingPathComponent("fixtures"), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertFalse(fixtures.isEmpty, "no fixtures in \(Self.folder.path)/fixtures")
        for fixture in fixtures {
            let name = fixture.deletingPathExtension().lastPathComponent
            let expected = try JSONDecoder().decode(LayoutParityExpectation.self, from: Data(contentsOf:
                Self.folder.appendingPathComponent("expected").appendingPathComponent(name + ".json")))
            let differences = try await differences(fixture, expected, in: webView)
            if let reason = Self.knownDifferences[name] {
                if differences.isEmpty {
                    XCTFail("\(name) now matches SwiftUI: remove it from knownDifferences")
                } else {
                    print("[web layout parity] \(name): known difference (\(reason)): \(differences.joined(separator: "; "))")
                }
            } else {
                for difference in differences {
                    XCTFail("\(name): \(difference)")
                }
            }
        }
    }

    /// Renders the fixture and lists each Color frame that differs from SwiftUI's.
    private func differences(_ fixture: URL, _ expected: LayoutParityExpectation, in webView: WKWebView) async throws -> [String] {
        let data = try Data(contentsOf: fixture)
        let parsed = try JSONSerialization.jsonObject(with: data)
        let (width, height) = try LayoutParityPixels.rootSize(of: parsed, fixture: fixture.lastPathComponent)
        // Rendered, its layout forced, then a turn of the page's event loop. (Animation frames do
        // not run for a window WebKit thinks is hidden.) The children of a lazy stack or grid and
        // a List's rows have content-visibility: auto, which skips drawing them until the browser
        // has found them on screen in a rendering update that may not come before the snapshot:
        // they are drawn here as on screen.
        let json = String(decoding: data, as: UTF8.self)
        try await withDeadline(30, "rendering \(fixture.lastPathComponent)") {
            _ = try await webView.callAsyncJavaScript("""
                if (!document.getElementById("parity-visible")) {
                    const style = document.createElement("style");
                    style.id = "parity-visible";
                    style.textContent = ".aui-lazyvstack > *, .aui-lazyhstack > *, .aui-lazyvgrid > *, .aui-lazyhgrid > *, .aui-list-row { content-visibility: visible !important; }";
                    document.head.appendChild(style);
                }
                renderFixture(json);
                document.body.getBoundingClientRect();
                await new Promise(done => setTimeout(done, 0));
                return true;
                """, arguments: ["json": json], contentWorld: .page)
        }
        let configuration = WKSnapshotConfiguration()
        configuration.rect = CGRect(x: 0, y: 0, width: width, height: height)
        let image = try await withDeadline(30, "the snapshot of \(fixture.lastPathComponent)") {
            try await webView.takeSnapshot(configuration: configuration)
        }
        let bitmap = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        let measured = LayoutParityPixels.frames(in: bitmap, width: width, leaves: LayoutParityPixels.leaves(of: parsed),
                                                 fixture: fixture.lastPathComponent)
        var result: [String] = []
        for (id, frame) in expected.frames.sorted(by: { $0.key < $1.key }) {
            guard let actual = measured[id] else {
                result.append("element \(id) is not drawn, SwiftUI's is \(frame)")
                continue
            }
            if zip(frame, actual).contains(where: { abs($0 - $1) > LayoutParityTests.tolerance }) {
                result.append("element \(id) is \(actual), SwiftUI's is \(frame)")
            }
        }
        for id in Set(measured.keys).subtracting(expected.frames.keys).sorted() {
            result.append("element \(id) is drawn at \(measured[id]!), SwiftUI draws none")
        }
        return result
    }
}
#endif
