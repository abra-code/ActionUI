// Views/TintRenderTests.swift
/*
 A tint of "tint" is the tint itself. SwiftUI resolves .tint(.tint) through itself until the stack
 overflows (measured on iOS 27.2: the app crashed), so the view keeps the tint it inherits, as on
 the web. Rendered with the SwiftUI renderer into a bitmap and checked by pixels.
*/

#if os(macOS)
import XCTest
import SwiftUI
import AppKit
@testable import ActionUI

@MainActor
final class TintRenderTests: XCTestCase {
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

    /// A 100 x 100 white window: a VStack tinted red around a VStack with the given tint, which holds a 40 x 40
    /// Rectangle filled with the tint.
    private func render(innerTint: String) throws -> NSBitmapImageRep {
        let json: [String: Any] = [
            "type": "VStack", "id": 1,
            "properties": ["spacing": 0, "background": "#FFFFFF", "tint": "#FF0000", "frame": ["width": 100, "height": 100]],
            "children": [
                ["type": "VStack", "id": 2, "properties": ["tint": innerTint],
                 "children": [
                    ["type": "Rectangle", "id": 3, "properties": ["fill": "tint", "frame": ["width": 40, "height": 40]]],
                 ]],
            ],
        ]
        let model = ActionUIModel.shared
        ActionUIModel.resetForTesting()
        let windowUUID = UUID().uuidString
        let element = try model.loadDescription(from: json, windowUUID: windowUUID)
        let viewModel = try XCTUnwrap(model.windowModels[windowUUID]?.viewModels[element.id])
        let host = NSHostingView(rootView: ActionUIView(element: element, model: viewModel, windowUUID: windowUUID))
        host.frame = NSRect(x: 0, y: 0, width: 100, height: 100)
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return bitmap
    }

    /// The color of the pixel at the center of the bitmap, in sRGB.
    private func center(_ bitmap: NSBitmapImageRep) throws -> NSColor {
        let pixel = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2))
        return try XCTUnwrap(pixel.usingColorSpace(.sRGB))
    }

    func testATintOfTintKeepsTheInheritedTint() throws {
        let color = try center(render(innerTint: "tint"))
        XCTAssertGreaterThan(color.redComponent, 0.9)
        XCTAssertLessThan(color.greenComponent, 0.3)
        XCTAssertLessThan(color.blueComponent, 0.3)
    }

    func testAColorTintStillApplies() throws {
        let color = try center(render(innerTint: "#0000FF"))
        XCTAssertLessThan(color.redComponent, 0.3)
        XCTAssertGreaterThan(color.blueComponent, 0.9)
    }
}
#endif
