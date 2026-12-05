// SwiftUI rendering of ProgressView; its portable part is in Core/Elements/ProgressView.swift.

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

extension ProgressView: ActionUISwiftUIRenderer {
    static func buildView(_ element: any ActionUIElementBase, _ model: ViewModel, _ windowUUID: String, _ properties: [String: Any], _ logger: any ActionUILogger) -> any SwiftUI.View {
        let props = Props(properties)
        let title: String? = props.title

        // states["progress"] wins over the initial JSON value; total defaults to 1.0 when a value
        // is present (matching the documented contract and the Android/Web ports).
        let progressView: any SwiftUI.View
        if let (value, total) = ProgressView.determinateProgress(model, props) {
            progressView = title != nil ?
            SwiftUI.ProgressView(title!, value: value, total: total) :
            SwiftUI.ProgressView(value: value, total: total)
        } else {
            progressView = title != nil ?
            SwiftUI.ProgressView(title!) :
            SwiftUI.ProgressView()
        }
        
        return progressView
            .onTapGesture {
                ProgressView.userTapped(element: element, model: model, windowUUID: windowUUID, props: props)
            }
    }
    
    static func applyModifiers(_ view: any SwiftUI.View, _ _: any ActionUIElementBase, _ _: String, _ properties: [String: Any], _ logger: any ActionUILogger) -> any SwiftUI.View {
        var modifiedView = view
        let props = Props(properties)
        switch props.style {
        case .linear:
            // The only way to ask for an indeterminate LINEAR bar. SwiftUI has
            // one - an indeterminate ProgressView styled .linear animates as a
            // bar - but with no style applied macOS resolves an indeterminate
            // ProgressView to the circular spinner, so a caller that wants a bar
            // of a known width for a phase it cannot measure had no way to say
            // so.
            modifiedView = modifiedView.progressViewStyle(.linear)
        case .circular:
            modifiedView = modifiedView.progressViewStyle(.circular)
        case .automatic, nil:
            // "automatic", or nothing asked for: the platform default, which is
            // what this element has always done.
#if canImport(UIKit)
            // Indeterminate (the circular spinner on iOS) when no value is supplied;
            // a missing total no longer implies indeterminate — it defaults to 1.0 in
            // buildView when a value is present.
            if props.value == nil {
                modifiedView = modifiedView.progressViewStyle(.circular)
            }
#endif
            break
        }
        return modifiedView
    }
}
