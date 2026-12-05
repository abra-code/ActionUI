// ActionUITests/Common/RendererWitnessTests.swift
/*
 The protocol-extension default of ActionUISwiftUIRenderer.applyModifiers (it returns the view unchanged)
 must never stand in for an element's own applyModifiers. In March 2026 (Xcode 26.4, commit 62e3f22d) a
 default of this kind, then a computed property beside the elements' stored closures, was what the
 registry called: every element's own modifiers were silently skipped. These tests call each
 applyModifiers the way the registry does, through `any ActionUISwiftUIRenderer.Type`, and compare the
 result with a direct call on the concrete type, which always picks the type's own function.
*/

import XCTest
import SwiftUI
@testable import ActionUI

// Renderers declared outside ActionUI's module, as an add-on's are, in the three shapes one can take.

@MainActor private var probeCalls: [String] = []

private struct ProbeStruct: ActionUISwiftUIRenderer {
    static func buildView(_ element: any ActionUIElementBase, _ model: ViewModel, _ windowUUID: String,
                          _ properties: [String: Any], _ logger: any ActionUILogger) -> any SwiftUI.View {
        SwiftUI.EmptyView()
    }

    static func applyModifiers(_ view: any SwiftUI.View, _ element: any ActionUIElementBase, _ windowUUID: String,
                               _ properties: [String: Any], _ logger: any ActionUILogger) -> any SwiftUI.View {
        probeCalls.append("ProbeStruct")
        return view.padding(1)
    }
}

private struct ProbeExtension {}

extension ProbeExtension: ActionUISwiftUIRenderer {
    static func buildView(_ element: any ActionUIElementBase, _ model: ViewModel, _ windowUUID: String,
                          _ properties: [String: Any], _ logger: any ActionUILogger) -> any SwiftUI.View {
        SwiftUI.EmptyView()
    }

    static func applyModifiers(_ view: any SwiftUI.View, _ element: any ActionUIElementBase, _ windowUUID: String,
                               _ properties: [String: Any], _ logger: any ActionUILogger) -> any SwiftUI.View {
        probeCalls.append("ProbeExtension")
        return view.padding(1)
    }
}

private final class ProbeClass: ActionUISwiftUIRenderer {
    static func buildView(_ element: any ActionUIElementBase, _ model: ViewModel, _ windowUUID: String,
                          _ properties: [String: Any], _ logger: any ActionUILogger) -> any SwiftUI.View {
        SwiftUI.EmptyView()
    }

    static func applyModifiers(_ view: any SwiftUI.View, _ element: any ActionUIElementBase, _ windowUUID: String,
                               _ properties: [String: Any], _ logger: any ActionUILogger) -> any SwiftUI.View {
        probeCalls.append("ProbeClass")
        return view.padding(1)
    }
}

@MainActor
final class RendererWitnessTests: XCTestCase {
    private var logger: XCTestLogger!

    override func setUp() async throws {
        try await super.setUp()
        logger = XCTestLogger(maxLevel: .verbose)
        ActionUIModel.shared.logger = logger
        ActionUIRegistry.shared.resetForTesting()
        ActionUIModel.resetForTesting()
        probeCalls = []
    }

    override func tearDown() async throws {
        ActionUIRegistry.shared.resetForTesting()
        ActionUIModel.resetForTesting()
        logger = nil
        try await super.tearDown()
    }

    private func element(_ type: String, _ properties: [String: Any]) throws -> any ActionUIElementBase {
        try ActionUIElement(from: ["id": 1, "type": type, "properties": properties], logger: logger)
    }

    private func typeName(_ view: any SwiftUI.View) -> String {
        String(describing: Swift.type(of: view))
    }

    /// An add-on's own applyModifiers is the one called through the protocol, whatever shape it has.
    func testARendererOutsideActionUIIsCalledThroughTheProtocol() throws {
        let probe = try element("VStack", [:])
        let renderers: [any ActionUISwiftUIRenderer.Type] = [ProbeStruct.self, ProbeExtension.self, ProbeClass.self]
        for renderer in renderers {
            _ = renderer.applyModifiers(SwiftUI.Text("x"), probe, "window", [:], logger)
        }
        XCTAssertEqual(probeCalls, ["ProbeStruct", "ProbeExtension", "ProbeClass"],
                       "the protocol-extension default ran in place of a renderer's own applyModifiers")
    }

    /// Every built-in element with its own applyModifiers, called through the registry's table as the
    /// registry calls it, gives what a direct call on the element's type gives, and changes the view.
    func testEachElementsOwnApplyModifiersIsTheOneTheRegistryCalls() throws {
        var cases: [(type: String, direct: (any SwiftUI.View, any ActionUIElementBase, [String: Any]) -> any SwiftUI.View, properties: [String: Any])] = [
            ("DatePicker", { DatePicker.applyModifiers($0, $1, "window", $2, self.logger) }, ["displayStyle": "compact"]),
            ("Gauge", { Gauge.applyModifiers($0, $1, "window", $2, self.logger) }, ["style": "accessoryLinear"]),
            ("Image", { Image.applyModifiers($0, $1, "window", $2, self.logger) }, ["imageScale": "large"]),
            ("List", { List.applyModifiers($0, $1, "window", $2, self.logger) }, ["listStyle": "plain"]),
            ("NavigationSplitView", { NavigationSplitView.applyModifiers($0, $1, "window", $2, self.logger) }, ["style": "balanced"]),
            ("Picker", { Picker.applyModifiers($0, $1, "window", $2, self.logger) }, ["pickerStyle": "menu"]),
            ("ProgressView", { ProgressView.applyModifiers($0, $1, "window", $2, self.logger) }, ["progressViewStyle": "linear"]),
            ("ScrollView", { ScrollView.applyModifiers($0, $1, "window", $2, self.logger) }, [:]),
            ("TabView", { TabView.applyModifiers($0, $1, "window", $2, self.logger) }, ["style": "tabBarOnly"]),
            ("TextField", { TextField.applyModifiers($0, $1, "window", $2, self.logger) }, ["lineLimit": 3]),
            ("Toggle", { Toggle.applyModifiers($0, $1, "window", $2, self.logger) }, ["style": "switch"]),
            ("View", { View.applyModifiers($0, $1, "window", $2, self.logger) }, ["padding": 10]),
        ]
        #if canImport(UIKit)
        cases.append(("SecureField", { SecureField.applyModifiers($0, $1, "window", $2, self.logger) }, ["textContentType": "password"]))
        #endif

        for testCase in cases {
            let item = try element(testCase.type, testCase.properties)
            let input: any SwiftUI.View = SwiftUI.Text("x")
            let direct = testCase.direct(input, item, testCase.properties)
            XCTAssertNotEqual(typeName(direct), typeName(input),
                              "\(testCase.type): these properties should make its own applyModifiers change the view")

            let renderer = try XCTUnwrap(ActionUIRegistry.shared.renderers[testCase.type], "\(testCase.type) is not registered")
            let viaProtocol = renderer.applyModifiers(input, item, "window", testCase.properties, logger)
            XCTAssertEqual(typeName(viaProtocol), typeName(direct),
                           "\(testCase.type): the registry did not call the element's own applyModifiers")
        }
    }
}
