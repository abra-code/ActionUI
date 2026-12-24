// SwiftUI rendering of AdaptiveView; its portable part is in Core/Elements/AdaptiveView.swift.

import SwiftUI

extension AdaptiveView: ActionUISwiftUIRenderer {
    static func buildView(_ element: any ActionUIElementBase, _ model: ViewModel, _ windowUUID: String, _ _: [String: Any], _ logger: any ActionUILogger) -> any SwiftUI.View {
        guard model.templateContext == nil else {
            logger.log("An AdaptiveView in a template shows nothing: put the element with the template in its layouts instead", .warning)
            return SwiftUI.EmptyView()
        }
        // Another view model (a LoadableView that loaded again) is another view: the size is reported
        // only when it changes or a view appears, and the new model has no layout yet.
        return AdaptiveContainer(element: element, model: model, windowUUID: windowUUID)
            .id(ObjectIdentifier(model))
    }

    /// Draws the layout in use and reports the size. The choice is made after a layout pass, as it changes
    /// view models, and SwiftUI then updates again before it draws: neither a wrong layout nor an empty
    /// first one is seen.
    private struct AdaptiveContainer: SwiftUI.View {
        let element: any ActionUIElementBase
        let model: ViewModel
        let windowUUID: String

        var body: some SwiftUI.View {
            // The value is set with the layout in use (WindowModel.useLayout).
            let _ = model.value
            FilledSpace {
                if let content = AdaptiveView.content(of: element, model: model),
                   let contentModel = ActionUIModel.shared.windowModels[windowUUID]?.viewModels[content.id] {
                    ActionUIView(element: content, model: contentModel, windowUUID: windowUUID)
                        .id(model.layoutInUse)
                }
            }
            .background {
                SwiftUI.Color.clear
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                        guard AdaptiveView.sizeChanged(width: size.width, height: size.height, element: element, model: model, windowUUID: windowUUID) else { return }
                        // Once the views are replaced, as onAppearActionID.
                        Task { @MainActor in
                            AdaptiveView.layoutChanged(element: element, model: model, windowUUID: windowUUID)
                        }
                    }
                    // Measured under the on-screen keyboard too, which must not turn an upright screen
                    // into a wide one while someone types. The layout itself still makes room for it.
                    .ignoresSafeArea(.keyboard)
            }
        }
    }

    /// Takes the space it is offered, whatever is in it, and gives it to its content, centered.
    private struct FilledSpace: SwiftUI.Layout {
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            proposal.replacingUnspecifiedDimensions()
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            for subview in subviews {
                subview.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: ProposedViewSize(bounds.size))
            }
        }
    }
}
