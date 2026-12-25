// Helpers/SheetHelper.swift

import SwiftUI

// Helper view that applies .sheet modifier bound to the parent model's states["sheetVisible"].
// Fires sheetOnDismissActionID when the sheet is dismissed.
// Unlike popover, no tap gesture is added — sheets are opened programmatically via setElementState
// or by a Button that declares a "sheet" subview (Button.swift sets sheetVisible = true on tap).
@MainActor
struct SheetModifierView<Content: SwiftUI.View>: SwiftUI.View {
    let content: Content
    let sheetElement: any ActionUIElementBase
    /// The sheet content's own model; nil in a template row, where the content is built for the row.
    let sheetModel: ViewModel?
    /// The template row the carrier is in, or nil.
    let row: TemplateContext?
    /// Holds the presentation flag: the carrier's model, or in a template row the window's holder for
    /// that row (ViewModel.presentationModel).
    let parentModel: ViewModel
    /// The presenting element's view model, which judges its dismissal action: in a template row the
    /// row's own, not the window's model for the id it carries (parentModel), which may be another element's.
    let actionModel: ViewModel
    let windowUUID: String
    let elementID: Int
    let onDismissActionID: String?
    @State private var layout = PresentingLayout()

    var body: some SwiftUI.View {
        let _ = sheetModel?.trackAllChanges()
        let _ = parentModel.trackAllChanges()
        let _ = layout.note(parentModel)
        let isPresented = Binding<Bool>(
            get: { parentModel.states["sheetVisible"] as? Bool ?? false },
            set: { parentModel.states["sheetVisible"] = $0 }
        )
        content
            .modifier(RowPresentationReset(row: row, holder: parentModel, flag: "sheetVisible"))
            .sheet(isPresented: isPresented, onDismiss: {
                if let actionID = onDismissActionID, !parentModel.staysPresented("sheetVisible", from: layout.path) {
                    ActionUIModel.shared.actionHandler(actionID, windowUUID: windowUUID, viewID: row?.parentID ?? elementID, viewPartID: row?.rowIndex ?? 0, model: actionModel)
                }
            }) {
                // A sheet is its own presentation context with its own bar, so an enclosing
                // navigation container's persistentToolbar stops here - see
                // PersistentToolbar.acrossPresentation.
                PersistentToolbar.acrossPresentation(
                    PresentedContent(element: sheetElement, model: sheetModel, row: row, holder: parentModel, windowUUID: windowUUID)
                )
            }
    }
}

// Helper view that applies .fullScreenCover on iOS (unavailable on macOS; falls back to .sheet).
// Fires fullScreenCoverOnDismissActionID when dismissed.
@MainActor
struct FullScreenCoverModifierView<Content: SwiftUI.View>: SwiftUI.View {
    let content: Content
    let coverElement: any ActionUIElementBase
    /// The cover content's own model; nil in a template row, where the content is built for the row.
    let coverModel: ViewModel?
    /// The template row the carrier is in, or nil.
    let row: TemplateContext?
    /// Holds the presentation flag: the carrier's model, or in a template row the window's holder for
    /// that row (ViewModel.presentationModel).
    let parentModel: ViewModel
    /// The presenting element's view model, which judges its dismissal action: in a template row the
    /// row's own, not the window's model for the id it carries (parentModel), which may be another element's.
    let actionModel: ViewModel
    let windowUUID: String
    let elementID: Int
    let onDismissActionID: String?
    @State private var layout = PresentingLayout()

    var body: some SwiftUI.View {
        let _ = coverModel?.trackAllChanges()
        let _ = parentModel.trackAllChanges()
        let _ = layout.note(parentModel)
        let isPresented = Binding<Bool>(
            get: { parentModel.states["fullScreenCoverVisible"] as? Bool ?? false },
            set: { parentModel.states["fullScreenCoverVisible"] = $0 }
        )
        let dismissAction = {
            if let actionID = onDismissActionID, !parentModel.staysPresented("fullScreenCoverVisible", from: layout.path) {
                ActionUIModel.shared.actionHandler(actionID, windowUUID: windowUUID, viewID: row?.parentID ?? elementID, viewPartID: row?.rowIndex ?? 0, model: actionModel)
            }
        }
        let coverContent = PersistentToolbar.acrossPresentation(
            PresentedContent(element: coverElement, model: coverModel, row: row, holder: parentModel, windowUUID: windowUUID)
        )
#if os(iOS)
        content
            .modifier(RowPresentationReset(row: row, holder: parentModel, flag: "fullScreenCoverVisible"))
            .fullScreenCover(isPresented: isPresented, onDismiss: dismissAction) {
                coverContent
            }
#else
        // macOS: fullScreenCover unavailable — fall back to sheet
        content
            .modifier(RowPresentationReset(row: row, holder: parentModel, flag: "fullScreenCoverVisible"))
            .sheet(isPresented: isPresented, onDismiss: dismissAction) {
                coverContent
            }
#endif
    }
}

/// The layout of an AdaptiveView that a presenting view was first drawn in. SwiftUI evaluates the view once
/// more after the switch to another layout, before it goes, and the model then has the new layout's path.
@MainActor
private final class PresentingLayout {
    private(set) var path: LayoutPath?
    private var isNoted = false

    func note(_ model: ViewModel) {
        guard !isNoted else { return }
        isNoted = true
        path = model.placement?.path
    }
}

/// The content of a sheet, cover or popover: the subview with its own model, or, for a carrier in a
/// template row, the subview built for that row, as the row itself is built (its "$1"... filled in
/// from the row, its actions naming the container and the row).
@MainActor
struct PresentedContent: SwiftUI.View {
    let element: any ActionUIElementBase
    let model: ViewModel?
    let row: TemplateContext?
    /// In a template row, the row's presentation holder, which keeps the content's view models.
    let holder: ViewModel
    let windowUUID: String

    var body: some SwiftUI.View {
        if let row {
            TemplateHelper.buildPresentedContent(
                element, row: row, holder: holder, windowUUID: windowUUID, logger: ActionUIModel.shared.logger
            )
        } else if let model {
            ActionUIView(element: element, model: model, windowUUID: windowUUID)
        }
    }
}

/// In a template row, closes the carrier's presentation for good when the carrier leaves the screen
/// (its row removed, its container gone). SwiftUI takes the sheet or popover down with the view but
/// leaves the flag set in the window's holder, so a row showing the same data at that index later
/// would open it again. Outside a template it does nothing: there the flag is the element's state,
/// which the host owns.
struct RowPresentationReset: ViewModifier {
    let row: TemplateContext?
    let holder: ViewModel
    let flag: String

    func body(content: Content) -> some SwiftUI.View {
        if row != nil {
            content.onDisappear { holder.states[flag] = false }
        } else {
            content
        }
    }
}
