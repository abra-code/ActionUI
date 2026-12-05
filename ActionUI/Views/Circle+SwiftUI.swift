// SwiftUI rendering of Circle; its portable part is in Core/Elements/Circle.swift.

import SwiftUI

extension Circle: ActionUISwiftUIRenderer {
    static func buildView(_ _: any ActionUIElementBase, _ _: ViewModel, _ _: String, _ properties: [String: Any], _ _: any ActionUILogger) -> any SwiftUI.View {
        let props = Props(properties)
        if let fillStr = props.fill, let style = ColorHelper.resolveShapeStyle(fillStr) {
            return SwiftUI.Circle().fill(style)
        }
        if let strokeStr = props.stroke, let style = ColorHelper.resolveShapeStyle(strokeStr) {
            let lineWidth = CGFloat(props.strokeLineWidth)
            return SwiftUI.Circle().stroke(style, lineWidth: lineWidth)
        }
        return SwiftUI.Circle()
    }
}
