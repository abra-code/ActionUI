// SwiftUI rendering of TextField; its portable part is in Core/Elements/TextField.swift.

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

extension TextField: ActionUISwiftUIRenderer {
    static func buildView(_ element: any ActionUIElementBase, _ model: ViewModel, _ windowUUID: String, _ properties: [String: Any], _ logger: any ActionUILogger) -> any SwiftUI.View {
        let props = Props(properties)
        let title = props.title
        let prompt = props.prompt.map { SwiftUI.Text($0) }
        let initialValue = Self.initialValue(model) as? String ?? ""
        let actionID = props.actionID
        let valueChangeActionID = props.valueChangeActionID

        let onSubmit = {
            TextField.userSubmitted(element: element, model: model, windowUUID: windowUUID, props: props)
        }

        // Formatted numeric TextField
        if let format = props.format {
            let onValueChange: (String) -> Void = { newValue in
                DispatchQueue.main.async {
                    model.value = newValue
                    if let valueChangeActionID {
                        ActionUIModel.shared.actionHandler(valueChangeActionID, windowUUID: windowUUID, viewID: element.id, viewPartID: 0, model: model)
                    }
                }
            }

            let formatted = AnyView(
                NumberFormatSpec.buildFormattedTextField(
                    title: title,
                    prompt: prompt,
                    format: format,
                    model: model,
                    defaultValue: initialValue,
                    onValueChange: onValueChange
                )
            )
            return TextFieldFocusContainer(onSubmit: onSubmit) {
                // A submit handler makes the field consume Return on macOS. Without an actionID
                // there is nothing to run, so leave Return to the window's default button.
                if actionID != nil {
                    formatted.onSubmit(onSubmit)
                } else {
                    formatted
                }
            }
        }

        // Standard text TextField
        let textBinding = mainActorBinding(
            get: { model.value as? String ?? initialValue },
            set: { newValue in
                guard model.value as? String != newValue else {
                    return
                }
                // Use DispatchQueue.main.async to guarantee deferred execution and avoid
                // "publishing changes from within view updates" warning
                DispatchQueue.main.async {
                    TextField.userEditedText(newValue, element: element, model: model, windowUUID: windowUUID, props: props)
                }
            }
        )

        let isVertical = props.axis == .vertical

        let field = isVertical
            ? AnyView(SwiftUI.TextField(title, text: textBinding, prompt: prompt, axis: .vertical))
            : AnyView(SwiftUI.TextField(title, text: textBinding, prompt: prompt))
        return TextFieldFocusContainer(onSubmit: onSubmit) {
            // A submit handler makes the field consume Return on macOS. Without an actionID
            // there is nothing to run, so leave Return to the window's default button.
            if actionID != nil {
                field.onSubmit(onSubmit)
            } else {
                field
            }
        }
    }

    static func applyModifiers(_ view: any SwiftUI.View, _ _: any ActionUIElementBase, _ _: String, _ properties: [String: Any], _ logger: any ActionUILogger) -> any SwiftUI.View {
        var modifiedView = view
        let props = Props(properties)
        #if canImport(UIKit)
        if let textContentType = props.textContentType {
            modifiedView = modifiedView.textContentType(UITextContentType(rawValue: textContentType))
        }
        #endif

        // Apply lineLimit: exact Int, or range via {min, max}
        switch props.lineLimit {
        case .exact(let exact):
            modifiedView = modifiedView.lineLimit(exact)
        case .range(let min?, let max?):
            modifiedView = modifiedView.lineLimit(min...max)
        case .range(let min?, nil):
            modifiedView = modifiedView.lineLimit(min...)
        case .range(nil, let max?):
            modifiedView = modifiedView.lineLimit(...max)
        case .range(nil, nil), nil:
            break
        }

        return modifiedView
    }
}
