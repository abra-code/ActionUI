// Core/Elements/GeometryReader.swift
/*
 Sample JSON for GeometryReader:
 {
   "type": "GeometryReader",
   "id": 1,              // Required: Non-zero positive integer (size is reported via states on this model)
   "content": {          // Required: Single child view. Note: Declared as a top-level key in JSON but stored in subviews["content"] by ActionUIElement.init(from:).
     "type": "Text", "properties": { "text": "Content" }
   },
   "properties": {
     "alignment": "center", // Optional: Content alignment — "topLeading" (SwiftUI default), "center", "top",
                             //   "bottom", "leading", "trailing", "topTrailing", "bottomLeading", "bottomTrailing".
                             //   GeometryReader's SwiftUI default is topLeading; set "center" to center content.
     "sizeChangeActionID": "reader.resized"  // Optional: Fired with the first size, then when the size has changed and settled
   }
 }

 // Behavior: GeometryReader is a greedy container — it expands to fill all available space
 // offered by its parent, regardless of its content's size. This makes it useful for:
 //   - Forcing a view to fill available space (e.g., full-screen overlays)
 //   - Reading the container's size for responsive layout decisions
 // SwiftUI default alignment is .topLeading (not .center like most containers).
 //
 // The container's size is exposed via observable state so clients can react to layout:
 //   states["size"]  [Double, Double]   Container width and height as [width, height].
 //                                      Updated when the container's size changes.
 //                                      Read via getElementState(windowUUID:, viewID:, key: "size").
 //
 // sizeChangeActionID tells the client about a new size, whatever its cause: a window resized, a phone
 // turned, a sidebar shown. It fires once with the first size, then once a change has settled (no other
 // for 0.15 seconds), so a window being dragged does not send an action for each frame; states["size"]
 // follows every change. The action's context is {"width": W, "height": H}, in points.
 // The on-screen keyboard does not count: a size that it alone changed fires nothing, and the width and
 // height are those without it.
 // In a "template" the action comes from the container that has it, with the row's index as viewPartID.
 //
 // Platform behavior: Identical on iOS and macOS — always greedy, always topLeading default.
 // As a subview of HStack/VStack, GeometryReader consumes all remaining flexible space,
 // pushing siblings to their minimum size. Use with care in stacks.
 //
 // Note: These properties are specific to GeometryReader. Baseline View properties (padding, hidden,
 // foregroundStyle, font, background, frame, opacity, cornerRadius, actionID, disabled) and additional
 // View protocol modifiers are inherited and applied via ActionUIRegistry.shared.applyViewModifiers(to:
 // baseView, properties: element.properties).
*/

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

extension GeometryReader {
    /// GeometryReader's properties, parsed from the raw dictionary. Built at the start of every render.
    struct Props: Sendable {
        enum Alignment: String, Sendable, CaseIterable {
            case topLeading, top, topTrailing, leading, center, trailing, bottomLeading, bottom, bottomTrailing
        }

        /// A name that is not one of the nine, or no string, is topLeading (GeometryReader's own default).
        var alignment = Alignment.topLeading
        var sizeChangeActionID: String?

        init(_ properties: [String: Any]) {
            sizeChangeActionID = properties["sizeChangeActionID"] as? String
            alignment = (properties["alignment"] as? String).flatMap(Alignment.init(rawValue:)) ?? .topLeading
        }
    }
}

struct GeometryReader: ActionUIElementSpec {
    static var valueType: Any.Type = Void.self
    static var initialValue: (ViewModel) -> Any? = { model in model.value }
    static var parseStringValue: ((String, String?, any ActionUILogger) -> Any?)? = nil
    static var serializeValueToString: ((Any, String?, any ActionUILogger) -> String?)? = nil
    static var insertableContainers: [String: ContainerShape]? = nil

    static var initialStates: (ViewModel) -> [String: Any] = { model in
        var states = model.states
        if states["size"] == nil {
            states["size"] = [0.0, 0.0] as [Double]
        }
        return states
    }

    /// How long a size must stay the same before sizeChangeActionID fires.
    static let settleNanoseconds: UInt64 = 150_000_000

    /// The renderer gave the element `width` x `height` points, not counting the on-screen keyboard: fires
    /// sizeChangeActionID, later, if the size stays. May be called during a layout pass, and with the same
    /// size again. A size with no area (a closed pane, a view not laid out yet) is no size.
    /// `rowReports` is for a renderer that makes a row's view model again at each render of its container: the
    /// row's reports, kept with its view.
    static func sizeChanged(width: Double, height: Double, element: any ActionUIElementBase, model: ViewModel, windowUUID: String, rowReports: SizeReports? = nil) {
        guard width > 0, height > 0, Props(model.properties).sizeChangeActionID != nil else { return }
        let reports = rowReports ?? model.elementCache as? SizeReports ?? SizeReports()
        if rowReports == nil { model.elementCache = reports }
        let size = [width, height]
        guard size != reports.latest else { return }
        reports.latest = size
        // The first size waits for the end of the layout pass only, and takes along any other of that pass.
        let isFirst = reports.sent == nil
        if isFirst, reports.pending != nil { return }
        reports.pending?.cancel()
        let id = element.id
        // The container may have rendered again since: the row is still there while its reports are.
        let rowModel = rowReports == nil ? nil : model
        reports.pending = Task { @MainActor [weak model, weak reports] in
            if !isFirst {
                do { try await Task.sleep(nanoseconds: settleNanoseconds) } catch { return }
            }
            guard let model = rowModel ?? model, let reports, !Task.isCancelled else { return }
            reports.pending = nil
            guard let size = reports.latest, size != reports.sent else { return }
            reports.sent = size
            send(size, elementID: id, model: model, windowUUID: windowUUID)
        }
    }

    private static func send(_ size: [Double], elementID: Int, model: ViewModel, windowUUID: String) {
        // The window may have closed since, or the element been removed.
        guard let actionID = Props(model.properties).sizeChangeActionID,
              let windowModel = ActionUIModel.shared.windowModels[windowUUID],
              model.templateContext != nil || windowModel.viewModels[elementID] === model else { return }
        let context: [String: Any] = ["width": size[0], "height": size[1]]
        if let row = model.templateContext {
            ActionUIModel.shared.actionHandler(actionID, windowUUID: windowUUID, viewID: row.parentID, viewPartID: row.rowIndex, context: context, model: model)
        } else {
            ActionUIModel.shared.actionHandler(actionID, windowUUID: windowUUID, viewID: elementID, viewPartID: 0, context: context, model: model)
        }
    }

    /// What sizeChangeActionID was last fired with, and what it waits to be fired with. Kept with the view
    /// model, so an element drawn again (another tab, another layout) at the same size fires nothing.
    @MainActor final class SizeReports {
        fileprivate var latest: [Double]?
        fileprivate var sent: [Double]?
        fileprivate var pending: Task<Void, Never>?
    }
}
