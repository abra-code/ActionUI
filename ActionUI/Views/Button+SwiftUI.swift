// SwiftUI rendering of Button; its portable part is in Core/Elements/Button.swift.

import SwiftUI

extension Button: ActionUISwiftUIRenderer {
    // Builds the Button view, relying on ActionUIRegistry.build for state initialization
    // Design decision: No value state is initialized, as Button has no stateful value (valueType is Void)
    static func buildView(_ element: any ActionUIElementBase, _ model: ViewModel, _ windowUUID: String, _ properties: [String: Any], _ logger: any ActionUILogger) -> any SwiftUI.View {
        let props = Props(properties)
        let title = props.title
        let systemImage = props.systemImage
        let assetImage  = props.assetImage

        var buttonRole: ButtonRole?
        switch props.role {
        case .destructive: buttonRole = .destructive
        case .cancel: buttonRole = .cancel
        case nil: break
        }
        
        // Scale
        var imgScale = SwiftUI.Image.Scale.medium
        switch props.imageScale {
        case .small:  imgScale = .small
        case .medium: imgScale = .medium
        case .large:  imgScale = .large
        case nil: break
        }
        
        @ViewBuilder
        func makeLabel() -> some SwiftUI.View {
            if let assetName = assetImage, !assetName.isEmpty {
                if title.isEmpty {
                    SwiftUI.Image(assetName)
                        .imageScale(imgScale)
                } else {
                    SwiftUI.Label(title, image: assetName)
                        .imageScale(imgScale)
                }
            } else if let imgName = systemImage, !imgName.isEmpty {
                if title.isEmpty {
                    SwiftUI.Image(systemName: imgName)
                        .imageScale(imgScale)
                } else {
                    SwiftUI.Label(title, systemImage: imgName)
                        .imageScale(imgScale)
                }
            } else {
                SwiftUI.Text(title)
            }
        }
        
        return SwiftUI.Button(
            role: buttonRole,
            action: {
                // Popover, sheet, cover and actions, template-aware: Core's Button.userTapped.
                Button.userTapped(element: element, model: model, windowUUID: windowUUID, props: props)
            },
            label: {
                AnyView(makeLabel())
            }
        )
    }
}
