// SwiftUI rendering of ScrollView; its portable part is in Core/Elements/ScrollView.swift.

import SwiftUI

extension ScrollView: ActionUISwiftUIRenderer {
    static func buildView(_ element: any ActionUIElementBase, _ model: ViewModel, _ windowUUID: String, _ properties: [String: Any], _ logger: any ActionUILogger) -> any SwiftUI.View {
        let content = element.subviews?["content"] as? any ActionUIElementBase ?? ActionUIElement(id: ActionUIElement.generateNegativeID(), type: "EmptyView", properties: [:], subviews: nil)
        let props = Props(properties)
        let axes: Axis.Set = {
            switch props.axis {
            case .horizontal: return .horizontal
            case .both: return [.horizontal, .vertical]
            case .vertical: return .vertical
            }
        }()
        
        return SwiftUI.ScrollView(axes, showsIndicators: props.showsIndicators) {
            if let windowModel = ActionUIModel.shared.windowModels[windowUUID],
               let childModel = windowModel.viewModels[content.id] {
                ActionUIView(element: content, model: childModel, windowUUID: windowUUID)
            } else {
                SwiftUI.EmptyView()
            }
        }
    }
    
    static func applyModifiers(_ view: any SwiftUI.View, _ element: any ActionUIElementBase, _ windowUUID: String, _ properties: [String: Any], _ logger: any ActionUILogger) -> any SwiftUI.View {
        var modifiedView = view
        let props = Props(properties)
        modifiedView = modifiedView.scrollIndicators(props.showsIndicators ? .automatic : .hidden)
        if let onRefreshActionID = props.onRefreshActionID {
            let viewID = element.id
            modifiedView = modifiedView.refreshable {
                await ActionUIModel.shared.runRefresh(windowUUID: windowUUID, viewID: viewID, actionID: onRefreshActionID)
            }
        }
        return modifiedView
    }
}
