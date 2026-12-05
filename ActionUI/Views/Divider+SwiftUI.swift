// SwiftUI rendering of Divider; its portable part is in Core/Elements/Divider.swift.

import SwiftUI

extension Divider: ActionUISwiftUIRenderer {
    static func buildView(_ _: any ActionUIElementBase, _ _: ViewModel, _ _: String, _ _: [String: Any], _ _: any ActionUILogger) -> any SwiftUI.View {
        return SwiftUI.Divider()
    }
}
