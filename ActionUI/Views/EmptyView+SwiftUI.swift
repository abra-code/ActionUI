// SwiftUI rendering of EmptyView; its portable part is in Core/Elements/EmptyView.swift.

import SwiftUI

extension EmptyView: ActionUISwiftUIRenderer {
    static func buildView(_ _: any ActionUIElementBase, _ _: ViewModel, _ _: String, _ _: [String: Any], _ _: any ActionUILogger) -> any SwiftUI.View {
        return SwiftUI.EmptyView()
    }
}
