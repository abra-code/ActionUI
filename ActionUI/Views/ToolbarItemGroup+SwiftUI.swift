// SwiftUI rendering of ToolbarItemGroup; its portable part is in Core/Elements/ToolbarItemGroup.swift.

import SwiftUI

extension ToolbarItemGroup: ActionUISwiftUIRenderer {
    // ToolbarItemGroup is never rendered standalone — buildView returns EmptyView.
    // Content is rendered inside ToolbarModifierView as part of the parent view's .toolbar modifier.
    static func buildView(_ _: any ActionUIElementBase, _ _: ViewModel, _ _: String, _ _: [String: Any], _ _: any ActionUILogger) -> any SwiftUI.View {
        SwiftUI.EmptyView()
    }
}
