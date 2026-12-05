// Common/ActionUISwiftUIRenderer.swift
/*
 How an element type draws with SwiftUI. An element type is its spec (ActionUIElementSpec, shared
 by every renderer) plus this renderer; ActionUIViewConstruction names the two together, which is
 what a built-in element or an add-on element type implements on Apple.

 Main-actor functions, as SwiftUI views are built on the main actor and the Linux and Windows
 renderers' functions are main-actor too.
*/

import SwiftUI

@MainActor
public protocol ActionUISwiftUIRenderer {
    /// The element's SwiftUI view, from its element, its model, its window, its validated
    /// properties and the logger.
    static func buildView(_ element: any ActionUIElementBase, _ model: ViewModel, _ windowUUID: String,
                          _ properties: [String: Any], _ logger: any ActionUILogger) -> any SwiftUI.View

    /// The element's own modifiers on its view, applied before the modifiers every view takes. Default: none.
    static func applyModifiers(_ view: any SwiftUI.View, _ element: any ActionUIElementBase, _ windowUUID: String,
                               _ properties: [String: Any], _ logger: any ActionUILogger) -> any SwiftUI.View
}

public extension ActionUISwiftUIRenderer {
    static func applyModifiers(_ view: any SwiftUI.View, _ element: any ActionUIElementBase, _ windowUUID: String,
                               _ properties: [String: Any], _ logger: any ActionUILogger) -> any SwiftUI.View {
        view
    }
}

/// An element type on Apple: its spec and its SwiftUI renderer.
public typealias ActionUIViewConstruction = ActionUIElementSpec & ActionUISwiftUIRenderer
