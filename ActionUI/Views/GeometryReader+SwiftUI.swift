// SwiftUI rendering of GeometryReader; its portable part is in Core/Elements/GeometryReader.swift.

import SwiftUI

extension GeometryReader: ActionUISwiftUIRenderer {
    static func buildView(_ element: any ActionUIElementBase, _ model: ViewModel, _ windowUUID: String, _ properties: [String: Any], _ logger: any ActionUILogger) -> any SwiftUI.View {
        let content = element.subviews?["content"] as? any ActionUIElementBase ?? ActionUIElement(id: ActionUIElement.generateNegativeID(), type: "EmptyView", properties: [:], subviews: nil)
        let props = Props(properties)
        let alignment = resolveAlignment(props.alignment)

        let container = GeometryReaderContainer(element: element, model: model, windowUUID: windowUUID, alignment: alignment) {
            if let windowModel = ActionUIModel.shared.windowModels[windowUUID],
               let childModel = windowModel.viewModels[content.id] {
                ActionUIView(element: content, model: childModel, windowUUID: windowUUID)
            } else {
                SwiftUI.EmptyView()
            }
        }
        // A row's view model is made again at each render of its container: the row keeps its view.
        guard model.templateContext == nil else { return container }
        // Another view model (a LoadableView that loaded again) is another view: the size is reported only
        // when it changes or a view appears, and the new model has none yet.
        return container.id(ObjectIdentifier(model))
    }

    /// Resolves an alignment string to SwiftUI.Alignment.
    /// Defaults to .topLeading (GeometryReader's native default).
    private static func resolveAlignment(_ alignment: Props.Alignment) -> SwiftUI.Alignment {
        switch alignment {
        case .center: return .center
        case .top: return .top
        case .bottom: return .bottom
        case .leading: return .leading
        case .trailing: return .trailing
        case .topTrailing: return .topTrailing
        case .bottomLeading: return .bottomLeading
        case .bottomTrailing: return .bottomTrailing
        case .topLeading: return .topLeading
        }
    }

    /// Wrapper view that uses SwiftUI.GeometryReader and reports size changes
    /// back to the ViewModel's states["size"], and to sizeChangeActionID.
    private struct GeometryReaderContainer<Content: SwiftUI.View>: SwiftUI.View {
        let element: any ActionUIElementBase
        let model: ViewModel
        let windowUUID: String
        let alignment: SwiftUI.Alignment
        @ViewBuilder let content: Content
        @SwiftUI.State private var rowReports = SizeReports()

        var body: some SwiftUI.View {
            let _ = model.trackAllChanges()
            SwiftUI.GeometryReader { proxy in
                content
                    .frame(
                        maxWidth: alignment == .topLeading ? nil : .infinity,
                        maxHeight: alignment == .topLeading ? nil : .infinity,
                        alignment: alignment
                    )
                    .onChange(of: proxy.size) { _, newSize in
                        let sizeArray = [Double(newSize.width), Double(newSize.height)]
                        if model.states["size"] as? [Double] != sizeArray {
                            DispatchQueue.main.async {
                                model.states["size"] = sizeArray
                            }
                        }
                    }
                    .onAppear {
                        let sizeArray = [Double(proxy.size.width), Double(proxy.size.height)]
                        if model.states["size"] as? [Double] != sizeArray {
                            DispatchQueue.main.async {
                                model.states["size"] = sizeArray
                            }
                        }
                    }
            }
            .background {
                // The size for sizeChangeActionID is measured under the on-screen keyboard too, as AdaptiveView's.
                SwiftUI.Color.clear
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                        GeometryReader.sizeChanged(width: size.width, height: size.height, element: element, model: model, windowUUID: windowUUID,
                                                   rowReports: model.templateContext == nil ? nil : rowReports)
                    }
                    .ignoresSafeArea(.keyboard)
            }
        }
    }
}
