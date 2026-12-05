// SwiftUI rendering of Stepper; its portable part is in Core/Elements/Stepper.swift.

import SwiftUI

extension Stepper: ActionUISwiftUIRenderer {
    static func buildView(_ element: any ActionUIElementBase, _ model: ViewModel, _ windowUUID: String, _ properties: [String: Any], _ logger: any ActionUILogger) -> any SwiftUI.View {
        let initialValue = Self.initialValue(model) as? Double ?? 0.0
        let props = Props(properties)
        let step = props.step

        // labelFormat takes precedence; re-evaluated each body pass so label stays current.
        // This works because ActionUIView.body is re-run whenever model.value changes,
        // causing buildView to be called again with the updated value. Formatted by NumberPrintf,
        // not String(format:), which shows "0" for %d and crashes on %@ or %s.
        let currentValue = model.value as? Double ?? initialValue
        let label = Stepper.labelText(props, value: currentValue)

        let valueBinding = mainActorBinding(
            get: { model.value as? Double ?? initialValue },
            set: { newValue in
                guard model.value as? Double != newValue else { return }
                // DispatchQueue.main.async avoids "publishing changes from within view updates" warning.
                // actionID fires only on user interaction (binding setter), not programmatic updates.
                DispatchQueue.main.async {
                    Stepper.userSetValue(newValue, element: element, model: model, windowUUID: windowUUID, props: props)
                }
            }
        )

        if let range = props.range {
            return SwiftUI.Stepper(label, value: valueBinding, in: range, step: step)
        }
        return SwiftUI.Stepper(label, value: valueBinding, step: step)
    }
}
