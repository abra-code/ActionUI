// Views/LayoutParityTests.swift
/*
 The Apple side of the layout parity battery (the LayoutParity folder at the repository root).
 Each fixture is ActionUI JSON whose root has a fixed frame and whose leaves are Colors,
 each its own color. This test renders a fixture with the SwiftUI renderer, draws it into a bitmap
 and reads each Color's frame from its pixels, so it measures SwiftUI's own layout with no hook in
 the renderer.

 - Normally it checks the measured frames against LayoutParity/expected/<fixture>.json.
 - With ACTIONUI_LAYOUT_RECORD=1 in the environment it writes those files instead (the
   reference every other renderer's parity test checks against).
 - On iOS (the simulator) it checks and records LayoutParity/expected-ios/ instead: the reference
   for the mobile renderers (Android), which match iOS, not macOS. xcodebuild passes the
   variable to the test as TEST_RUNNER_ACTIONUI_LAYOUT_RECORD=1. A fixture with no iOS recording
   yet is skipped.
 - On macOS, a fixture whose SwiftUI layout changed in a macOS release (changedInRelease) is
   not checked on a system older than that release.
*/

#if os(macOS) || os(iOS)
import XCTest
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif
@testable import ActionUI

/// One fixture's recorded layout: the root's size and each Color's frame, [x, y, width, height]
/// in points from the root's top leading corner, keyed by element id.
struct LayoutParityExpectation: Codable, Equatable {
    var size: [Double]
    var frames: [String: [Double]]
}

@MainActor
final class LayoutParityTests: XCTestCase {
    private var logger: XCTestLogger!

    override func setUp() async throws {
        try await super.setUp()
        logger = XCTestLogger(maxLevel: .warning)
        ActionUIModel.shared.logger = logger
        ActionUIRegistry.shared.resetForTesting()
        ActionUIModel.resetForTesting()
    }

    override func tearDown() async throws {
        ActionUIRegistry.shared.resetForTesting()
        ActionUIModel.resetForTesting()
        logger = nil
        try await super.tearDown()
    }

    /// The LayoutParity folder: this file is ActionUITests/Views/LayoutParityTests.swift.
    private static let folder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("LayoutParity")

    /// Frames may differ by this much: SwiftUI places at fractions of a point, the bitmap has two
    /// pixels per point, and GTK places whole pixels.
    static let tolerance = 1.0

    /// The recordings this platform checks: macOS's, or iOS's for the mobile renderers.
    #if os(iOS)
    static let expectedFolder = "expected-ios"
    #else
    static let expectedFolder = "expected"
    #endif

    #if os(macOS)
    /// Fixtures whose SwiftUI layout changed in a macOS release, with the first release that lays
    /// them out as recorded. On an older system they are not checked (nor recorded), and the test
    /// prints why. Measured: macOS 27.0.1 (CI's image) gives a Spacer in an expanded
    /// DisclosureGroup the free height, so the views after it move down (in
    /// disclosure-vstack-spacer the blue Color is at 252, not 52); macOS 27.2.1 gives it only its
    /// minimum, as iOS does.
    static let changedInRelease: [String: (since: OperatingSystemVersion, reason: String)] = [
        "disclosure-form-spacer": (OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 0),
                                   "a Spacer in an expanded DisclosureGroup takes the free height before macOS 27.2"),
        "disclosure-vstack-spacer": (OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 0),
                                     "a Spacer in an expanded DisclosureGroup takes the free height before macOS 27.2"),
    ]
    #endif

    func testTheSwiftUIRendererMatchesTheRecordedFrames() throws {
        let record = ProcessInfo.processInfo.environment["ACTIONUI_LAYOUT_RECORD"] == "1"
        let fixtures = try FileManager.default
            .contentsOfDirectory(at: Self.folder.appendingPathComponent("fixtures"), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertFalse(fixtures.isEmpty, "no fixtures in \(Self.folder.path)/fixtures")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        for fixture in fixtures {
            let name = fixture.deletingPathExtension().lastPathComponent
            #if os(macOS)
            if let change = Self.changedInRelease[name], !ProcessInfo.processInfo.isOperatingSystemAtLeast(change.since) {
                let since = change.since
                print("[layout parity] \(name): not checked on macOS \(ProcessInfo.processInfo.operatingSystemVersionString): recorded on \(since.majorVersion).\(since.minorVersion) or later (\(change.reason))")
                continue
            }
            #endif
            let measured = try measure(fixture)
            let expectedURL = Self.folder.appendingPathComponent(Self.expectedFolder).appendingPathComponent(name + ".json")
            if record {
                try FileManager.default.createDirectory(at: expectedURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try (encoder.encode(measured) + Data("\n".utf8)).write(to: expectedURL)
                continue
            }
            #if os(iOS)
            guard FileManager.default.fileExists(atPath: expectedURL.path) else { continue }
            #endif
            let expected = try JSONDecoder().decode(LayoutParityExpectation.self, from: Data(contentsOf: expectedURL))
            Self.compare(fixture: name, expected: expected, measured: measured)
        }
    }

    /// Reports each frame that differs by more than the tolerance.
    static func compare(fixture: String, expected: LayoutParityExpectation, measured: LayoutParityExpectation,
                        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(Set(measured.frames.keys), Set(expected.frames.keys), "\(fixture): the measured elements", file: file, line: line)
        for (id, frame) in expected.frames.sorted(by: { $0.key < $1.key }) {
            guard let actual = measured.frames[id] else { continue }
            let differs = zip(frame, actual).contains { abs($0 - $1) > tolerance }
            if differs {
                XCTFail("\(fixture): element \(id) is \(actual), SwiftUI's is \(frame)", file: file, line: line)
            }
        }
    }

    // MARK: Measuring

    private func measure(_ fixture: URL) throws -> LayoutParityExpectation {
        let data = try Data(contentsOf: fixture)
        let parsed = try JSONSerialization.jsonObject(with: data)
        let (width, height) = try LayoutParityPixels.rootSize(of: parsed, fixture: fixture.lastPathComponent)

        ActionUIModel.resetForTesting()
        let windowUUID = UUID().uuidString
        let model = ActionUIModel.shared
        let element = try model.loadDescription(from: data, format: "json", windowUUID: windowUUID)
        let viewModel = try XCTUnwrap(model.windowModels[windowUUID]?.viewModels[element.id])
        let root = ActionUIView(element: element, model: viewModel, windowUUID: windowUUID)
        #if os(macOS)
        let host = NSHostingView(rootView: root)
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let frames = LayoutParityPixels.frames(in: bitmap, width: width, leaves: LayoutParityPixels.leaves(of: parsed),
                                               fixture: fixture.lastPathComponent)
        #else
        let frames = try Self.iOSFrames(root, width: width, height: height, leaves: LayoutParityPixels.leaves(of: parsed))
        #endif
        return LayoutParityExpectation(size: [width, height], frames: frames)
    }

    #if os(iOS)
    /// The leaves' frames as SwiftUI on iOS lays out `root` in a `width` x `height` window with no
    /// safe area insets, drawn at 2 pixels per point and read in sRGB.
    private static func iOSFrames(_ root: some SwiftUI.View, width: Double, height: Double,
                                  leaves: [LayoutParityPixels.Leaf]) throws -> [String: [Double]] {
        let controller = UIHostingController(rootView: root)
        controller.safeAreaRegions = []
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: width, height: height)
        } else {
            window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: height))
        }
        window.rootViewController = controller
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        controller.view.frame = window.bounds
        controller.view.layoutIfNeeded()
        // SwiftUI commits what it draws on the run loop.
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        controller.view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(bounds: controller.view.bounds, format: format).image { context in
            controller.view.layer.render(in: context.cgContext)
        }
        let picture = try XCTUnwrap(image.cgImage)
        let pixelsWide = picture.width
        let pixelsHigh = picture.height
        var pixels = [UInt8](repeating: 0, count: pixelsWide * pixelsHigh * 4)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: pixelsWide, height: pixelsHigh, bitsPerComponent: 8,
                                          bytesPerRow: pixelsWide * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(picture, in: CGRect(x: 0, y: 0, width: pixelsWide, height: pixelsHigh))
            return true
        }
        XCTAssertTrue(drawn, "the picture could not be read in sRGB")
        return LayoutParityPixels.frames(inSRGB: pixels, pixelsWide: pixelsWide, pixelsHigh: pixelsHigh, width: width, leaves: leaves)
    }
    #endif
}
#endif
