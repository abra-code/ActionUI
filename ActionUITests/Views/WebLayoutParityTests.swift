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
        import { Window, setSizeClass } from "/src/ActionUI.js";
        import { preloadSymbolMap } from "/src/Helpers/MaterialSymbolResolver.js";
        // An icon takes its glyph once the symbol map is in; loaded first, every fixture's icons are drawn alike.
        // The test page has no Material Symbols font (the host page loads it), so a glyph is the fallback's box.
        await preloadSymbolMap().catch(() => {});
        let current = null;
        window.setSizeClass = setSizeClass;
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
    /// - capped: a padded Button in a stack held to its content's width keeps its padded box at the stack's cap, the Button spilling out of it, where SwiftUI widens the box to the Button
    /// - controls: a bordered Button or a Menu fills the width it is offered where macOS insets its bezel (145 of 150, 195 of a Form's 200), and squeezed side by side they share by their titles' length (flexbox shrink) where SwiftUI shares evenly
    /// - form: a Form's label column holds only its rows' own titles, where macOS also lines up a titled control nested in a row (averaged over a VStack), and macOS gives the titles more beside a wider content minimum
    /// - lazygrid: a lazy grid keeps its even share of a stack, as SwiftUI's does, only directly in the stack; nested in a stack sized by its share it takes what is left, and beside a rigid view that overflows SwiftUI lays its columns out for different lengths
    /// - overflow: a stack holding a Button or a Menu is held to its room, so a rigid sibling wider than the room no longer pushes it out as SwiftUI's does (a 520-wide Color in 400)
    /// - minimum: an expanding child's minimum is added to its share of the remainder (CSS flex-basis auto) instead of being sized first; basis 0 would do that but collapses a greedy child (a List with padding) to nothing in a stack sized by its content
    /// - recording: not a web difference: the macOS recording has no frames for Colors inside a List (its capture does not draw a List's rows), so the web's rows have nothing to match; such a fixture is for iOS (Android checks it)
    private static let knownDifferences: [String: String] = [
        "button-beside-rigid-frame-wider-than-room": "overflow",
        "button-long-titles-fill-width": "controls",
        "button-long-titles-in-narrow-column": "controls",
        "button-long-titles-squeezed-in-row": "controls",
        "button-padded-in-content-capped-stack": "capped",
        "disclosure-list-children": "recording",
        "form-long-title-wider-content-row": "form",
        "form-nested-title-in-hstack": "form",
        "form-nested-titles-average": "form",
        "hstack-nested-leaves-room-to-sibling": "lazygrid",
        "hstack-nested-takes-less-than-share": "lazygrid",
        "lazyvgrid-in-hstack-before-fixed": "lazygrid",
        "menu-and-button-in-narrow-form": "controls",
        "menu-in-content-capped-stack": "controls",
        "table-empty-padded-in-vstack": "minimum",
    ]

    /// Fixtures the phone layout (the compact size class) does not match yet, against the iOS recordings, with the causes.
    /// A fixture that starts to match fails the test until it is removed here. The causes, found with this test:
    /// - minimum: a padded view that fills shares a row from its padding, so it gets the padding on top of an even share (a padded ContentUnavailableView 516 of 1000, where iOS shares 500 and 500; a padded empty Table 156 of 280, where iOS gives 140), as an expanding child's minimum on the desktop
    /// - form: a Form 250 wide gives a filling row 186 on iOS (8 more than its 36-point insets leave), the web 178
    /// - lazygrid: as on desktop (knownDifferences)
    /// - squeeze: six long Button titles in a column 400 tall need more than it has; SwiftUI shortens two of them (to two lines with an ellipsis) to fit, the web lets the column overflow
    /// - decorated: a Form row whose view has a background is at least 22 tall and its background with it (the background covers the row's box), where iOS keeps a one-line Menu and its background 20 tall in a 52-tall row
    private static let compactKnownDifferences: [String: String] = [
        "button-long-titles-in-narrow-column": "squeeze",
        "contentunavailable-padding": "minimum",
        "form-filling-row": "form",
        "hstack-nested-leaves-room-to-sibling": "lazygrid",
        "hstack-nested-takes-less-than-share": "lazygrid",
        "lazyvgrid-in-hstack-before-fixed": "lazygrid",
        "menu-and-button-in-narrow-form": "decorated",
        "table-empty-padded-in-vstack": "minimum",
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
        Self.restoreScrollerStyle()
        try await super.tearDown()
    }

    /// Overlay scrollbars, which take no width, for the web views of these tests: as on iOS, and as on a Mac with a
    /// trackpad. A Mac with no trackpad (the CI runner) shows classic scrollbars, and a Form that scrolls loses 17 points
    /// of width to one (a full-width row 211 wide where iOS draws it 228). The setting goes in the argument domain of
    /// this process only, which WebKit reads when a web view is made, and tearDown puts back what was there.
    private static let scrollerKey = "AppleShowScrollBars"
    private static var savedArguments: [String: Any]?

    private static func useOverlayScrollers() {
        let defaults = UserDefaults.standard
        let arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        if savedArguments == nil { savedArguments = arguments }
        var overlay = arguments
        overlay[scrollerKey] = "WhenScrolling"
        defaults.setVolatileDomain(overlay, forName: UserDefaults.argumentDomain)
    }

    private static func restoreScrollerStyle() {
        guard let saved = savedArguments else { return }
        UserDefaults.standard.setVolatileDomain(saved, forName: UserDefaults.argumentDomain)
        savedArguments = nil
    }

    /// A web view showing the harness page, ready to render.
    private func makeWebView() async throws -> WKWebView {
        let files = WebFiles()
        self.files = files
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(files, forURLScheme: WebFiles.scheme)
        Self.useOverlayScrollers()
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
        try await checkFixtures(sizeClass: "regular", expectedFolder: "expected", knownDifferences: Self.knownDifferences)
    }

    /// The phone layout (the compact size class) against the iOS recordings. The web view stays 1200 wide, so a fixture
    /// wider than a phone still renders whole; the host's size class choice switches the rule set.
    func testTheCompactWebRendererMatchesiOSFrames() async throws {
        try await checkFixtures(sizeClass: "compact", expectedFolder: "expected-ios", knownDifferences: Self.compactKnownDifferences)
    }

    private func checkFixtures(sizeClass: String, expectedFolder: String, knownDifferences: [String: String]) async throws {
        let webView = try await makeWebView()
        _ = try await withDeadline(5, "choosing the \(sizeClass) size class") {
            try await webView.callAsyncJavaScript("setSizeClass(sizeClass); return true;", arguments: ["sizeClass": sizeClass],
                                                  contentWorld: .page)
        }
        let fixtures = try FileManager.default
            .contentsOfDirectory(at: Self.folder.appendingPathComponent("fixtures"), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertFalse(fixtures.isEmpty, "no fixtures in \(Self.folder.path)/fixtures")
        for fixture in fixtures {
            let name = fixture.deletingPathExtension().lastPathComponent
            let recording = Self.folder.appendingPathComponent(expectedFolder).appendingPathComponent(name + ".json")
            // A fixture newer than the iOS recordings has none yet: it is checked once it is recorded on iOS.
            if expectedFolder != "expected" && !FileManager.default.fileExists(atPath: recording.path) {
                print("[web layout parity] \(name): no \(expectedFolder) recording, not checked")
                continue
            }
            let expected = try JSONDecoder().decode(LayoutParityExpectation.self, from: Data(contentsOf: recording))
            let differences = try await differences(fixture, expected, in: webView)
            if let reason = knownDifferences[name] {
                if differences.isEmpty {
                    XCTFail("\(name) now matches SwiftUI: remove it from \(sizeClass == "compact" ? "compactKnownDifferences" : "knownDifferences")")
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
