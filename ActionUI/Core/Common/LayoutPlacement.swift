// Core/Common/LayoutPlacement.swift
/*
 The elements in an AdaptiveView's layouts. The same id in two layouts is one element drawn in two ways,
 so it has one view model, made when the JSON loads, whichever layout is shown. That model holds the
 properties the shown layout gives the element; WindowModel.useLayout exchanges them when another layout
 is shown, and keeps what the app and the user changed.
*/

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// One step from an AdaptiveView into one of its layouts.
struct LayoutStep: Hashable, Sendable {
    let adaptiveViewID: Int
    /// The layout's place in "layouts".
    let layout: Int
}

/// The layouts an element is in, from the outermost AdaptiveView inward; empty for an element in none.
typealias LayoutPath = [LayoutStep]

/// What the view model of an element in a layout keeps to move between layouts.
@MainActor
final class LayoutPlacement {
    /// The layout whose JSON the view model describes now: the one shown, or the last one that had the
    /// element (the first one in the JSON before any was shown).
    var path: LayoutPath
    /// Whether another layout has an element with this id too.
    var isShared = false
    /// The properties the app set, which apply in every layout; nil for one that setting removed.
    private(set) var hostProperties: [String: Any?] = [:]
    /// Whether the value is still the one the JSON gives, and so follows the layout shown.
    var valueIsFromJSON = true
    /// ViewModel.dynamicSubviews in each layout, for an element in several: an insertion or a removal
    /// changes the children in all of them.
    var dynamicSubviews: [LayoutPath: [String: Any]] = [:]

    init(path: LayoutPath) {
        self.path = path
    }

    func noteHostProperty(_ name: String, _ value: Any?) {
        hostProperties.updateValue(value, forKey: name)
    }

    /// A layout's properties with those the app set in their place.
    func applyingHostProperties(to properties: [String: Any]) -> [String: Any] {
        var result = properties
        for (name, value) in hostProperties {
            result[name] = value
        }
        return result
    }
}

extension ViewModel {
    /// Whether what `flag` presents ("sheetVisible") only moves with its element to another layout of an
    /// AdaptiveView: `path` is the layout of the view that presented it. SwiftUI reports a dismissal then too,
    /// as it replaces that view, but nobody dismissed anything: the flag is still set, and the view of the new
    /// layout presents it.
    func staysPresented(_ flag: String, from path: LayoutPath?) -> Bool {
        placement?.path != path && states[flag] as? Bool == true
    }
}

extension WindowModel {
    /// The view models of the elements in an AdaptiveView's layouts, one for each id.
    func populateLayouts(of element: any ActionUIElementBase, path: LayoutPath) -> [Int: ViewModel] {
        var models: [Int: ViewModel] = [:]
        for (index, layout) in AdaptiveView.layouts(of: element).enumerated() {
            guard let content = layout.content else { continue }
            let step = LayoutStep(adaptiveViewID: element.id, layout: index)
            for (id, model) in populateViewModelsUntracked(from: content, path: path + [step]) {
                if let first = models[id] {
                    share(first, with: model, id: id)
                } else {
                    models[id] = model
                }
            }
        }
        return models
    }

    /// `other` was made for the same id in a later layout: the first one stands for both.
    private func share(_ model: ViewModel, with other: ViewModel, id: Int) {
        if !Self.canShareValue(model.elementType, other.elementType) {
            logger.log("Id \(id) in window \(windowUUID) is a \(model.elementType) in one layout of an AdaptiveView and a \(other.elementType) in another: their values differ in kind, so they cannot share an id", .error)
        }
        model.placement?.isShared = true
        hasElementsInSeveralPlaces = true
        // A state only one of them starts with, such as the rows of a "template".
        model.states.merge(other.states) { first, _ in first }
    }

    /// Whether elements of the two types can be one element: a row of pictures in one layout and a column
    /// in another, a Table and a List. Not when both have a value, of different kinds.
    private static func canShareValue(_ type: String, _ other: String) -> Bool {
        guard type != other else { return true }
        let registry = ActionUIRegistry.shared
        let values = [type, other].map { registry.getElementValueType(forElementType: $0) }
        return values.contains { $0 == Void.self } || values[0] == values[1]
    }

    /// Shows layout `index` of the AdaptiveView `element` from now on. False when it is shown already.
    /// Not to be called while a view renders: it changes view models.
    func useLayout(_ index: Int, of element: any ActionUIElementBase, model: ViewModel) -> Bool {
        let layouts = AdaptiveView.layouts(of: element)
        guard layouts.indices.contains(index), model.layoutInUse != index else { return false }
        model.layoutInUse = index
        if let content = layouts[index].content {
            let step = LayoutStep(adaptiveViewID: element.id, layout: index)
            place(content, at: (model.placement?.path ?? []) + [step])
        }
        // Set last, and also when two layouts have one name: this is the change that renderers see.
        model.value = layouts[index].name
        logger.log("AdaptiveView \(element.id) in window \(windowUUID) shows layout '\(layouts[index].name)'", .debug)
        return true
    }

    /// Before layout `next` of the AdaptiveView `element` is shown: marks as closed the open sheets, covers
    /// and popovers of elements that only the layout shown now has, so they do not open again by themselves
    /// when it comes back. The dismiss actions of those are returned. An element that the next layout has too
    /// keeps its open sheet.
    func closePresentations(of element: any ActionUIElementBase, model: ViewModel, next: Int) -> [PresentationDismissal] {
        let layouts = AdaptiveView.layouts(of: element)
        func visit(_ index: Int, _ scope: LayoutScope, _ body: (ActionUIElement) -> Void) {
            guard layouts.indices.contains(index), let content = layouts[index].content else { return }
            func walk(_ placed: PlacedElement) {
                body(placed.element)
                for child in placedChildren(of: placed, layout: scope) { walk(child.placed) }
            }
            let step = LayoutStep(adaptiveViewID: element.id, layout: index)
            walk(PlacedElement(element: content, path: (model.placement?.path ?? []) + [step]))
        }
        guard let shown = model.layoutInUse else { return [] }
        var open: [(element: ActionUIElement, flags: [String])] = []
        visit(shown, .inUse) { one in
            guard let states = viewModels[one.id]?.states else { return }
            let flags = ["sheet", "fullScreenCover", "popover"].filter { states["\($0)Visible"] as? Bool == true }
            if !flags.isEmpty { open.append((one, flags)) }
        }
        guard !open.isEmpty else { return [] }
        var staying: Set<Int> = []
        visit(next, .all) { staying.insert($0.id) }

        var actions: [PresentationDismissal] = []
        for (one, flags) in open where !staying.contains(one.id) {
            guard let model = viewModels[one.id] else { continue }
            let modifiers = BaseModifiers(model.properties)
            for flag in flags {
                model.states["\(flag)Visible"] = false
                let actionID = flag == "sheet" ? modifiers.sheetOnDismissActionID
                    : flag == "fullScreenCover" ? modifiers.fullScreenCoverOnDismissActionID : nil
                if let actionID, !actionID.isEmpty, one.subviews?[flag] != nil {
                    actions.append(PresentationDismissal(actionID: actionID, viewID: one.id, model: model))
                }
            }
        }
        return actions
    }

    /// The layout with `element` in it is shown: the element and those below it get its properties.
    private func place(_ element: ActionUIElement, at path: LayoutPath) {
        guard let model = viewModels[element.id] else { return }
        if let placement = model.placement, placement.path != path {
            placement.path = path
            if placement.isShared {
                describe(model, placement, by: element)
            }
        }
        for child in placedChildren(of: PlacedElement(element: element, path: path), layout: .inUse) {
            place(child.placed.element, at: child.placed.path)
        }
    }

    /// The view model of an element in several layouts, brought to the JSON of the one now shown. What
    /// the app or the user changed stays: the value, the properties set, the rows and states.
    private func describe(_ model: ViewModel, _ placement: LayoutPlacement, by element: ActionUIElement) {
        let fresh = UntrackedReads.perform { makeViewModel(for: element) }
        let takesValue = placement.valueIsFromJSON || !Self.canShareValue(model.elementType, fresh.elementType)
        if element.type == "AdaptiveView" {
            // It has other layouts here. The one with the name shown so far goes on.
            let shown = UntrackedReads.perform { model.value as? String }
            model.layoutInUse = AdaptiveView.layouts(of: element).firstIndex { $0.name == shown }
        }
        model.redescribe(as: fresh, properties: placement.applyingHostProperties(to: fresh.properties),
                         dynamicSubviews: placement.dynamicSubviews[placement.path], takingValue: takesValue)
        if takesValue { placement.valueIsFromJSON = true }
    }
}
