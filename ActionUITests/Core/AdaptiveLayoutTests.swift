// Core/AdaptiveLayoutTests.swift
/*
 Which layout an AdaptiveView shows at which size: the cases every platform checks
 (FormatParity/adaptive-layout-cases.json at the repository root), and reading and writing "layouts".
*/

import XCTest
@testable import ActionUI

@MainActor
final class AdaptiveLayoutTests: XCTestCase {
    private struct Cases: Decodable {
        struct Case: Decodable {
            struct Size: Decodable {
                let width: Double
                let height: Double
                let expected: String
            }
            let note: String
            let sizes: [Size]
        }
        let cases: [Case]
    }

    private static var casesFile: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("FormatParity/adaptive-layout-cases.json")
    }

    private func layouts(_ json: String) throws -> [AdaptiveLayout] {
        let data = Data(#"{"type": "AdaptiveView", "layouts": \#(json)}"#.utf8)
        return AdaptiveView.layouts(of: try JSONDecoder().decode(ActionUIElement.self, from: data))
    }

    func testCases() throws {
        let data = try Data(contentsOf: Self.casesFile)
        let cases = try JSONDecoder().decode(Cases.self, from: data).cases
        // The layouts through ActionUI's own reading of the file.
        let raw = try JSONValue(parsing: data).anyValue as? [String: Any]
        let rawCases = try XCTUnwrap(raw?["cases"] as? [[String: Any]])
        XCTAssertEqual(rawCases.count, cases.count)
        XCTAssertGreaterThan(cases.count, 5)
        for (item, rawCase) in zip(cases, rawCases) {
            // The two ways to load an element: a dictionary, and JSON text.
            let element: [String: Any] = ["type": "AdaptiveView", "layouts": try XCTUnwrap(rawCase["layouts"])]
            let fromDictionary = AdaptiveView.layouts(of: try ActionUIElement(from: element, logger: ConsoleLogger(maxLevel: .error)))
            let text = try XCTUnwrap(JSONValue(any: element)).text()
            let fromText = AdaptiveView.layouts(of: try JSONDecoder().decode(ActionUIElement.self, from: Data(text.utf8)))
            XCTAssertEqual(fromText, fromDictionary, item.note)
            for size in item.sizes {
                let index = AdaptiveLayout.index(in: fromText, width: size.width, height: size.height)
                XCTAssertEqual(index.map { fromText[$0].name }, size.expected, "\(item.note), \(size.width) x \(size.height)")
            }
        }
    }

    func testNoLayoutsGiveNoIndex() throws {
        XCTAssertNil(AdaptiveLayout.index(in: [], width: 100, height: 100))
        XCTAssertEqual(try layouts("[]"), [])
    }

    func testContentOfALayout() throws {
        let found = try layouts(#"[{"name": "a", "content": {"type": "Text", "id": 5}}, {"name": "b"}, {"content": {"properties": {}}}]"#)
        XCTAssertEqual(found.map(\.name), ["a", "b", ""])
        XCTAssertEqual(found.map(\.content?.id), [5, nil, nil], "a layout without a view, or with one for another platform only, shows nothing")
    }

    func testTheContentsAreFoundInTheTree() throws {
        let data = Data(#"{"type": "AdaptiveView", "id": 1, "layouts": [{"name": "a", "content": {"type": "VStack", "id": 2, "children": [{"type": "Text", "id": 3}]}}, {"name": "b", "content": {"type": "Text", "id": 4}}]}"#.utf8)
        let element = try JSONDecoder().decode(ActionUIElement.self, from: data)
        XCTAssertEqual(element.childElements.map(\.id), [2, 4])
        XCTAssertEqual(element.findElement(by: 3)?.type, "Text")
        XCTAssertEqual(element.findElement(by: 4)?.type, "Text")
    }

    func testWritingAndReadingAgain() throws {
        let data = Data(#"{"type": "AdaptiveView", "id": 1, "layouts": [{"name": "a", "when": [{"minWidth": 480, "orientation": "landscape"}, {"maxHeight": 20.5}], "content": {"type": "Text", "id": 2}}, {"name": "b", "when": {"maxWidth": 3, "minHeight": 1}}, {"name": "c"}]}"#.utf8)
        let element = try JSONDecoder().decode(ActionUIElement.self, from: data)
        let again = try JSONDecoder().decode(ActionUIElement.self, from: JSONEncoder().encode(element))
        XCTAssertEqual(again, element)
        XCTAssertEqual(AdaptiveView.layouts(of: again).map(\.conditions?.count), [2, 1, nil])
    }

    func testElementsWithOtherLayoutsAreNotEqual() throws {
        func element(_ width: Int, _ text: String) throws -> ActionUIElement {
            try JSONDecoder().decode(ActionUIElement.self, from: Data(#"{"type": "AdaptiveView", "id": 1, "layouts": [{"name": "a", "when": {"minWidth": \#(width)}, "content": {"type": "Text", "id": 2, "properties": {"text": "\#(text)"}}}]}"#.utf8))
        }
        XCTAssertEqual(try element(1, "x"), try element(1, "x"))
        XCTAssertNotEqual(try element(1, "x"), try element(2, "x"))
        XCTAssertNotEqual(try element(1, "x"), try element(1, "y"))
    }

    /// "layouts" on another element type (an add-on's) is not read, so it cannot fail the load.
    func testLayoutsOfAnotherElementAreLeftAlone() throws {
        let element = try JSONDecoder().decode(ActionUIElement.self, from: Data(#"{"type": "FixtureCanvas", "layouts": "grid"}"#.utf8))
        XCTAssertNil(element.subviews)
    }
}
