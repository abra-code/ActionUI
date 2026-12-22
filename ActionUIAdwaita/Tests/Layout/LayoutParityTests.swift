// Tests/Layout/LayoutParityTests.swift
/*
 The GTK side of the layout parity battery (the LayoutParity folder at the repository root): every
 fixture is laid out by the GTK renderer at its root's size, and each Color's frame is checked
 against LayoutParity/expected/<fixture>.json, which the Apple side recorded from SwiftUI's own
 layout (ActionUITests/Views/LayoutParityTests.swift).

 Only frames are compared, not pixels. A fixture GTK does not match yet is listed with the
 reason (knownDifferences); one whose outcome depends on the system's fonts passes either way
 (fontDependent).
*/

import XCTest
import CAdwaita
@testable import ActionUI

/// One fixture's recorded layout (the Apple side's LayoutParityExpectation).
private struct Expectation: Codable {
    var size: [Double]
    var frames: [String: [Double]]
}

@MainActor
final class LayoutParityTests: XCTestCase {
    /// Fixtures GTK does not match yet, with the reason. A fixture that starts to match fails the
    /// test until it is removed here.
    private static let knownDifferences: [String: String] = [
        "button-beside-rigid-frame-wider-than-room": gnomeControlSizeReason,
        "button-in-content-capped-stack": gnomeControlSizeReason,
        "button-long-titles-fill-width": gnomeControlSizeReason,
        "button-long-titles-in-narrow-column": gnomeControlSizeReason,
        "button-long-titles-squeezed-in-row": gnomeControlSizeReason,
        "button-padded-in-content-capped-stack": gnomeControlSizeReason,
        "button-short-titles-each-style": gnomeControlSizeReason,
        "form-long-title-wider-content-row": "A long title beside a content of minimum 50, and a short one beside a content of minimum 150: macOS lines both contents up at 199 and gives the second 101, less than its minimum; GTK wraps the long title so that every row keeps its content's minimum (FormRendererTests). Fonts differ too.",
        "grid-long-text-beside-flexible": "A long Text beside a flexible cell in a Grid row: both systems share the row, 146 and 146 (as iOS does); macOS wraps the text to 144 and gives the Color the 2 left. The leftover depends on the font's line breaks, so GTK keeps the share",
        "hstack-nested-leaves-room-to-sibling": lazyGridInRowReason,
        "hstack-nested-takes-less-than-share": lazyGridInRowReason,
        "lazyhgrid-in-vstack-between-capped": lazyGridInRowReason,
        "lazyvgrid-fixed-column-in-hstack-beside-capped": lazyGridInRowReason,
        "lazyvgrid-in-hstack-before-fixed": lazyGridInRowReason,
        "lazyvgrid-in-hstack-beside-flexible": lazyGridInRowReason,
        "lazyvgrid-in-hstack-between-capped": lazyGridInRowReason,
        "lazyvgrid-group-children-take-cells": groupInLazyGridReason,
        "lazyvgrid-group-padding-per-cell": groupInLazyGridReason,
        "menu-and-button-in-narrow-form": gnomeControlSizeReason,
        "menu-in-content-capped-stack": gnomeControlSizeReason,
        "menu-long-title-in-narrow-column": gnomeControlSizeReason,
        "menu-pair-in-row": gnomeControlSizeReason,
        "navigationstack-ideal-narrower-fill": gnomeHeaderBarReason,
        "navigationstack-ideal-narrower-fill-overlay": gnomeHeaderBarReason,
        "navigationstack-ideal-wider-fill": gnomeHeaderBarReason,
        "navigationstack-ideal-wider-fill-overlay": gnomeHeaderBarReason,
        "tabview-color-fills-tab": gnomeTabBarReason,
        "tabview-content-centered-in-vstack": gnomeTabBarReason,
        "tabview-in-hstack-between-fixed": gnomeTabBarReason,
        "textfield-own-background-height": "A TextField with its own background and padding: SwiftUI draws the plain field, a line of text inside the author's box (52 on macOS); GTK's entry keeps its own frame and 34-pixel minimum inside the padding (62)",
        "vstack-default-spacing-around-lazyhgrid": lazyGridInRowReason,
        "vstack-default-spacing-around-scrollview": "Not diagnosed: GTK draws a 20-tall framed ScrollView's content 19 points above where SwiftUI puts it (the spacing around it matches)",
    ]

    /// Fixtures whose outcome depends on the system's fonts and text layout, not on the renderer:
    /// the layout rule matches macOS, but where a long text wraps, and how tall its lines are,
    /// differs between systems. These pass whether they match or not, and print which. With CI's
    /// setup (Ubuntu 26.04, Adwaita Sans 11: Scripts/ci-linux.sh) form-long-title-column matches
    /// and the others differ by the numbers given; a system with another text stack (Debian 13,
    /// even with Adwaita Sans) differs in all three.
    private static let fontDependent: [String: String] = [
        "form-long-title-column": "The long title wraps and sets the label column, and every row's content starts after it, as on macOS; with other fonts the title's longest line, and so the column, differ (Debian 13: content at 233, not 247).",
        "labeledcontent-long-title-long-value": "The title is offered the row less the value's minimum (its widest word) and wraps, as on macOS, but the title's longest line differs (CI: the value starts at 214, not 228; Debian 13: 245).",
        "labeledcontent-long-title-shares-row": "The title wraps and the content takes the rest, as on macOS (LabeledContentRendererTests checks the split), but GTK's two title lines are 36 tall where macOS's are 32 (CI: the content's split matches within a point; Debian 13: the title's longest line is 225, not 239).",
    ]

    /// GTK keeps GNOME's own button and menu button (34 pixels tall, libadwaita's padding and the system font), where
    /// macOS's are 24 tall with its own bezel and font, so every frame beside or around one moves.
    private static let gnomeControlSizeReason = "GNOME's own button and menu button size: 34 tall with libadwaita's padding and the system font, where macOS's are 24 tall with its bezel"

    /// The height differs, the filled width does not: these fixtures test that a filling view ignores its ideal size.
    private static let gnomeHeaderBarReason = "GTK draws a NavigationStack page's header bar (46) inside the stack; on macOS the title goes in the window's title bar, so the page starts at the top"

    /// GTK draws a TabView as GNOME does, a view switcher bar above the selected tab (46 tall), where macOS puts a
    /// segmented control on the top edge of an inset box (the tab's content 27 from the top, 3 from the sides and bottom).
    private static let gnomeTabBarReason = "GNOME's view switcher bar above the tab (its content 46 down, full width), where macOS centers a segmented control on the top edge of an inset box (27 down, 3 in from the sides and bottom)"

    /// In SwiftUI each child of a Group in a lazy grid takes a cell of its own, the Group's modifiers
    /// applying to each (measured on iOS and macOS, lazyvgrid-group-*); GTK's grid puts the Group's
    /// children in one cell, stacked.
    private static let groupInLazyGridReason = "SwiftUI gives each child of a Group in a lazy grid a cell of its own, the Group's modifiers applying to each; GTK puts the Group's children in one cell"

    /// SwiftUI's HStack ranks a LazyVGrid (a VStack a LazyHGrid) as having no flexibility, though the
    /// grid takes all it is offered (measured on iOS and macOS, lazyvgrid-in-hstack-*,
    /// lazyhgrid-in-vstack-between-capped): it is offered an even share with the rigid siblings, in
    /// their order, before the flexible ones. Between two Colors capped at 50 it keeps a third of the
    /// room and the row is centered; before a Color fixed at 300 it keeps half and the row overflows;
    /// after it, it gets the rest, as GTK's does. GTK's grid expands, so it is offered the rest last.
    private static let lazyGridInRowReason = "SwiftUI's stack offers a lazy grid its share with the rigid siblings, before the flexible ones, and the grid keeps all of it; a capped sibling takes only what it needs of the rest and the row is centered; GTK's grid expands and gets the rest"

    /// Frames may differ by this much: SwiftUI places at fractions of a point, GTK whole pixels.
    private static let tolerance = 1.0

    /// The LayoutParity folder: this file is ActionUIAdwaita/Tests/Layout/LayoutParityTests.swift.
    private static let folder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("LayoutParity")

    private var windows: [AdwaitaWindow] = []

    override func setUp() async throws {
        // No super.setUp(): XCTestCase's does nothing, and on Linux calling it from the main actor
        // sends the non-Sendable test case across actors, which Swift 6 refuses.
        try AdwaitaTestHost.initialize()
        ActionUIRegistry.shared.loadBuiltIns()
    }

    override func tearDown() async throws {
        windows = []
        AdwaitaTestHost.drainMainLoop()
        ActionUIRegistry.shared.loadBuiltIns()
    }

    func testTheGTKRendererMatchesSwiftUIsFrames() throws {
        let fixtures = try FileManager.default
            .contentsOfDirectory(atPath: Self.folder.appendingPathComponent("fixtures").path)
            .filter { $0.hasSuffix(".json") }
            .sorted()
        XCTAssertFalse(fixtures.isEmpty, "no fixtures in \(Self.folder.path)/fixtures")
        for file in fixtures {
            let name = String(file.dropLast(".json".count))
            let expected = try JSONDecoder().decode(Expectation.self, from: Data(contentsOf:
                Self.folder.appendingPathComponent("expected").appendingPathComponent(file)))
            let differences = try differences(name, expected)
            if let reason = Self.fontDependent[name] {
                let outcome = differences.isEmpty ? "matches" : differences.joined(separator: "; ")
                print("[layout parity] \(name): depends on fonts (\(reason)): \(outcome)")
            } else if let reason = Self.knownDifferences[name] {
                if differences.isEmpty {
                    XCTFail("\(name) now matches SwiftUI: remove it from knownDifferences")
                } else {
                    print("[layout parity] \(name): known difference (\(reason)): \(differences.joined(separator: "; "))")
                }
            } else {
                for difference in differences {
                    XCTFail("\(name): \(difference)")
                }
            }
        }
    }

    /// Lays the fixture out at its size and lists each Color frame that differs from SwiftUI's.
    private func differences(_ name: String, _ expected: Expectation) throws -> [String] {
        let windowUUID = "layout-parity-\(name)"
        defer { ActionUIModel.shared.windowModels[windowUUID] = nil }
        let data = try Data(contentsOf: Self.folder.appendingPathComponent("fixtures").appendingPathComponent(name + ".json"))
        _ = try ActionUIModel.shared.loadDescription(from: data, format: "json", windowUUID: windowUUID)
        let window = AdwaitaWindow(windowModel: try XCTUnwrap(ActionUIModel.shared.windowModels[windowUUID]))
        windows.append(window)
        let root = try XCTUnwrap(window.root)
        gtk_widget_allocate(root.outerWidget, Int32(expected.size[0]), Int32(expected.size[1]), -1, nil)

        var result: [String] = []
        for (id, frame) in expected.frames.sorted(by: { $0.key < $1.key }) {
            guard let elementID = Int(id), let node = Self.node(elementID, in: root) else {
                result.append("element \(id) was not rendered")
                continue
            }
            var bounds = graphene_rect_t()
            _ = gtk_widget_compute_bounds(node.widget, root.outerWidget, &bounds)
            // The part inside the root, as the recording reads it from the root's pixels: a view that
            // overflows the root (a frame wider than the room, as SwiftUI lets it) is clipped there.
            let left = max(Double(bounds.origin.x), 0)
            let top = max(Double(bounds.origin.y), 0)
            let right = min(Double(bounds.origin.x + bounds.size.width), expected.size[0])
            let bottom = min(Double(bounds.origin.y + bounds.size.height), expected.size[1])
            let actual = [left, top, max(right - left, 0), max(bottom - top, 0)]
            if zip(frame, actual).contains(where: { abs($0 - $1) > Self.tolerance }) {
                result.append("element \(id) is \(actual), SwiftUI's is \(frame)")
            }
        }
        return result
    }

    private static func node(_ id: Int, in node: RenderNode) -> RenderNode? {
        if node.element.id == id { return node }
        // With the background, overlay and safe area inset views, which are not child nodes.
        for child in Array(node.childNodes.values) + (node.decorations?.nodes ?? []) {
            if let found = self.node(id, in: child) { return found }
        }
        return nil
    }
}
