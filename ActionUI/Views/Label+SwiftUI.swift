// SwiftUI rendering of Label; its portable part is in Core/Elements/Label.swift.

import SwiftUI

extension Label: ActionUISwiftUIRenderer {
    static func buildView(_ element: any ActionUIElementBase, _ model: ViewModel, _ windowUUID: String, _ properties: [String: Any], _ _: any ActionUILogger) -> any SwiftUI.View {
        
        let props = Props(properties)
        let initialValue = Self.initialValue(model) as? String ?? ""
        
        if let systemImage = props.systemImage {
            return SwiftUI.Label(initialValue, systemImage: systemImage)
        } else if let imageName = props.imageName {
            return SwiftUI.Label(initialValue, image: imageName)
        }
        
        return SwiftUI.Label(initialValue, systemImage: "").labelStyle(.titleOnly)
    }
}
