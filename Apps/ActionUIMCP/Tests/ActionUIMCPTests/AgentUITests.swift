// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

import Testing
import MCPStdio
@testable import ActionUIMCP

private func agentUI(_ value: JSONValue) throws -> AgentUI {
    try AgentUI(arguments: ["ui": value])
}

@Test func lazyHGridRowsArePropertiesNotChildren() throws {
    // LazyHGrid's "rows" are its row definitions, a property; Grid's "rows" hold child elements.
    let grid: JSONValue = ["type": "LazyHGrid", "id": 1,
                           "properties": ["rows": [["flexible": true], ["minimum": 40]], "spacing": 6],
                           "children": [["type": "Text", "properties": ["text": "One"]]]]
    #expect(throws: Never.self) { try agentUI(grid) }
}

@Test func lazyHGridRowsCanBeSetAsAProperty() {
    // update_window: the same exemption as in a show_ui description.
    let rows: JSONValue = [["flexible": true], ["minimum": 40]]
    #expect(AgentUI.checkProperty(type: "LazyHGrid", id: 1, name: "rows", value: rows).refusal == nil)
    #expect(AgentUI.checkProperty(type: "Grid", id: 1, name: "rows", value: rows).refusal != nil)
}

@Test func childKeysInsidePropertiesAreStillRefused() {
    let grid: JSONValue = ["type": "Grid", "id": 1, "properties": ["rows": [[["type": "Text", "properties": ["text": "One"]]]]]]
    #expect(throws: (any Error).self) { try agentUI(grid) }
    let stack: JSONValue = ["type": "VStack", "id": 1, "properties": ["children": [["type": "Text", "properties": ["text": "One"]]]]]
    #expect(throws: (any Error).self) { try agentUI(stack) }
}
