// SwiftUI rendering of Canvas; its portable part is in Core/Elements/Canvas.swift.

import SwiftUI

extension Canvas: ActionUISwiftUIRenderer {
    static func buildView(_ element: any ActionUIElementBase, _ model: ViewModel, _ windowUUID: String, _ properties: [String: Any], _ logger: any ActionUILogger) -> any SwiftUI.View {
        let props = Props(properties)
        let ops = props.operations
        let bg = ColorHelper.resolveColor(props.backgroundColor) ?? .clear
        let coord = props.coordinateMode.rawValue
        let actionID = props.actionID
        // The image files the canvas may read, decided here (the drawing closure is not on the main
        // actor): nil for trusted content, which reads any. In a template row the container asks
        // (the row has no view model).
        let readerID = model.templateContext?.parentID ?? element.id
        let readableFiles: Set<String>? = ActionUIModel.shared.origin(windowUUID: windowUUID, viewID: readerID)?.trust == .trusted
            ? nil
            : Set(CanvasRenderer.imageFilePaths(in: ops).filter { ActionUIModel.shared.readsLocalFile($0, windowUUID: windowUUID, viewID: readerID) })
        
        return SwiftUI.Canvas { context, size in
            if bg != .clear {
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(bg))
            }
            
            var mutableContext = context
            CanvasRenderer.draw(ops, into: &mutableContext, size: size, coordMode: coord, logger: logger, readableFiles: readableFiles)
        }
        .onTapGesture {
            if let id = actionID {
                ActionUIModel.shared.actionHandler(id, windowUUID: windowUUID, viewID: element.id, viewPartID: 0, model: model)
            }
        }
    }
}
