// Helpers/PopoverHelper.swift

import SwiftUI

// Helper view that applies .popover modifier with a binding to the parent model's states["popoverVisible"]
// For non-Button views, adds an onTapGesture to toggle visibility. Button handles its own toggle in its action.
// Fires popoverActionID when the popover is shown.
@MainActor
struct PopoverModifierView<Content: SwiftUI.View>: SwiftUI.View {
    let content: Content
    let popoverElement: any ActionUIElementBase
    /// The popover content's own model; nil in a template row, where the content is built for the row.
    let popoverModel: ViewModel?
    /// The template row the carrier is in, or nil.
    let row: TemplateContext?
    /// Holds the presentation flag: the carrier's model, or in a template row the window's holder for
    /// that row (ViewModel.presentationModel).
    let parentModel: ViewModel
    /// The presenting element's view model, which judges popoverActionID: in a template row the row's
    /// own, not the window's model for the id it carries (parentModel), which may be another element's.
    let actionModel: ViewModel
    let windowUUID: String
    let elementID: Int
    let arrowEdge: Edge
    let popoverActionID: String?
    let addTapGesture: Bool

    var body: some SwiftUI.View {
        let _ = popoverModel?.trackAllChanges()
        let _ = parentModel.trackAllChanges()
        let isPresented = Binding<Bool>(
            get: { parentModel.states["popoverVisible"] as? Bool ?? false },
            set: { parentModel.states["popoverVisible"] = $0 }
        )
        if addTapGesture {
            content
                .onTapGesture {
                    let willShow = !(parentModel.states["popoverVisible"] as? Bool ?? false)
                    parentModel.states["popoverVisible"] = willShow
                    if willShow, let actionID = popoverActionID {
                        ActionUIModel.shared.actionHandler(actionID, windowUUID: windowUUID, viewID: row?.parentID ?? elementID, viewPartID: row?.rowIndex ?? 0, model: actionModel)
                    }
                }
                .modifier(RowPresentationReset(row: row, holder: parentModel, flag: "popoverVisible"))
                .popover(isPresented: isPresented, arrowEdge: arrowEdge) {
                    // Its own presentation context with its own bar: an enclosing navigation
                    // container's persistentToolbar stops here.
                    PersistentToolbar.acrossPresentation(
                        PresentedContent(element: popoverElement, model: popoverModel, row: row, holder: parentModel, windowUUID: windowUUID)
                    )
                }
        } else {
            content
                .modifier(RowPresentationReset(row: row, holder: parentModel, flag: "popoverVisible"))
                .popover(isPresented: isPresented, arrowEdge: arrowEdge) {
                    // Its own presentation context with its own bar: an enclosing navigation
                    // container's persistentToolbar stops here.
                    PersistentToolbar.acrossPresentation(
                        PresentedContent(element: popoverElement, model: popoverModel, row: row, holder: parentModel, windowUUID: windowUUID)
                    )
                }
        }
    }
}
