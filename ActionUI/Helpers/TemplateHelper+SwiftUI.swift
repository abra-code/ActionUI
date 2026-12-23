// Helpers/TemplateHelper+SwiftUI.swift
/*
 The SwiftUI side of TemplateHelper: building one template instance as a SwiftUI view through
 the registry. The column substitution, the row Booleans and the row write-back are in
 Core/Helpers/TemplateHelper.swift.
*/

import SwiftUI

extension TemplateHelper {
    // MARK: - Template View Building

    /// While the content of a template row's sheet, cover or popover is built, the row's presentation
    /// holder (WindowModel.rowPresentationModel), which keeps the content's view models; nil otherwise.
    private static var presentedContentHolder: ViewModel?

    /// The content of a sheet, cover or popover carried in a template row, built for the row as the row
    /// is (buildTemplateView), with the view models it had the last time it was built, kept in the row's
    /// presentation holder. SwiftUI builds the content again when the row's own control writes the row
    /// (a row-bound Toggle in the sheet), and fresh models would lose what the user typed in a TextField
    /// next to it. The models go with the holder: when the row shows other data, or is removed.
    static func buildPresentedContent(
        _ element: any ActionUIElementBase,
        row: TemplateContext,
        holder: ViewModel,
        windowUUID: String,
        logger: any ActionUILogger
    ) -> AnyView {
        let outer = presentedContentHolder
        presentedContentHolder = holder
        defer { presentedContentHolder = outer }
        return buildTemplateView(
            template: element, row: row.row, rowIndex: row.rowIndex, parentID: row.parentID,
            windowUUID: windowUUID, logger: logger
        )
    }

    /// Build a SwiftUI view from a template element and a single data row using
    /// the full ActionUI registry pipeline.
    ///
    /// A throw-away ViewModel is created with TemplateContext set, enabling:
    /// - Button to dispatch actions with parentID/rowIndex
    /// - Container views to render children via TemplateHelper
    /// - All registered view types to work with full property and modifier support
    ///
    /// - Parameters:
    ///   - template:    The template element (from subviews["template"] or a child thereof)
    ///   - row:         Column strings for this row
    ///   - rowIndex:    0-based row index; used as viewPartID in action dispatch
    ///   - parentID:    The owning container's element id; used as viewID in action dispatch
    ///   - windowUUID:  Window identifier
    ///   - logger:      Logger instance
    /// - Returns: A rendered SwiftUI view wrapped in AnyView
    static func buildTemplateView(
        template: any ActionUIElementBase,
        row: [String],
        rowIndex: Int,
        parentID: Int,
        windowUUID: String,
        logger: any ActionUILogger
    ) -> AnyView {
        let substitutedProps = instanceProperties(of: template, row: row, logger: logger)
        // Out of the layout, as in ActionUIView.
        if substitutedProps["collapsed"] as? Bool == true {
            return AnyView(SwiftUI.EmptyView())
        }

        let context = TemplateContext(parentID: parentID, rowIndex: rowIndex, row: row)
        let vm: ViewModel
        let key = RowPresentationKey(parentID: parentID, rowIndex: rowIndex, elementID: template.id)
        if let holder = presentedContentHolder, let kept = holder.presentedContentModels[key] {
            // Presented content built again: the model it had, with what the user entered in it. Its
            // properties follow the row when the row's own control wrote it.
            vm = kept
            if kept.templateContext?.row != row {
                kept.seedProperties(substitutedProps)
            }
        } else {
            vm = ViewModel()
            vm.seedProperties(substitutedProps)
            presentedContentHolder?.presentedContentModels[key] = vm
        }
        vm.templateContext = context
        // A carrier of a sheet, cover or popover keeps its shown flag in the window, not in this model,
        // which the next render replaces: an open sheet stays open while the container renders again.
        if ["popover", "sheet", "fullScreenCover"].contains(where: { template.subviews?[$0] is any ActionUIElementBase }),
           let context = vm.templateContext,
           let windowModel = ActionUIModel.shared.windowModels[windowUUID] {
            vm.presentationHolder = windowModel.rowPresentationModel(elementID: template.id, context: context)
        }

        // The reads of the throw-away model are not tracked: the container builds a new one on
        // every render, and a tracked read would make the container render again when a control in
        // the row writes it (a TextField or Slider setting its value), which builds the row from
        // its data again and resets the control.
        let registry = ActionUIRegistry.shared
        return UntrackedReads.perform {
            let view = registry.buildView(
                for: template, model: vm, windowUUID: windowUUID, properties: substitutedProps
            )
            return registry.applyViewModifiers(
                to: view, properties: substitutedProps, element: template, model: vm, windowUUID: windowUUID
            )
        }
    }
}
