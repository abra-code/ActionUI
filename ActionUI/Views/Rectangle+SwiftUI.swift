// SwiftUI rendering of Rectangle; its portable part is in Core/Elements/Rectangle.swift.

import SwiftUI

extension Rectangle: ActionUISwiftUIRenderer {
    static func buildView(_ _: any ActionUIElementBase, _ _: ViewModel, _ _: String, _ properties: [String: Any], _ _: any ActionUILogger) -> any SwiftUI.View {
        let props = Props(properties)
        if let fillStr = props.fill, let style = ColorHelper.resolveShapeStyle(fillStr) {
            return SwiftUI.Rectangle().fill(style)
        }
        if let strokeStr = props.stroke, let style = ColorHelper.resolveShapeStyle(strokeStr) {
            let lineWidth = CGFloat(props.strokeLineWidth)
            return SwiftUI.Rectangle().stroke(style, lineWidth: lineWidth)
        }
        return SwiftUI.Rectangle()
    }
}
