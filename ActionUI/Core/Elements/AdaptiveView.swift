// Core/Elements/AdaptiveView.swift
/*
 Sample JSON for AdaptiveView:
 {
   "type": "AdaptiveView",
   "id": 1,              // Optional: Non-zero positive integer; needed to read the value
   "layouts": [          // Required: The arrangements to choose from, in order. Note: Declared as a top-level key in JSON but stored in subviews["layouts"] by ActionUIElement.init(from:).
     {
       "name": "wide",   // Required: String, another one for each layout; the element's value while this layout is shown
       "when": [         // Optional: One condition, or an array of them of which one is enough. Without it the layout always matches, so it goes last
         { "minWidth": 480, "orientation": "landscape" },  // Everything in one condition must hold
         { "minWidth": 600 }
       ],
       "content": { "type": "HStack", "children": [] }     // Required: Single child view
     },
     {
       "name": "narrow",
       "content": { "type": "VStack", "children": [] }
     }
   ],
   "properties": {
     "valueChangeActionID": "layout.changed"  // Optional: Fired when another layout is shown, the first one included
   }
 }

 // Conditions: "minWidth", "maxWidth", "minHeight", "maxHeight" (points, the limit itself included) and
 // "orientation": "landscape" (wider than high) or "portrait" (all else, a square too).
 //
 // The first layout that matches is shown; when none does, the last one. The size compared is the space
 // the element is given, not the screen's or the window's, and any change of it counts: a window resized,
 // a phone turned, a sidebar shown. The on-screen keyboard does not count.
 //
 // AdaptiveView fills the space it is given, as GeometryReader does, so its size never depends on the
 // layout it shows. A layout smaller than that space is centered in it.
 //
 // The same id in two layouts is the same element, drawn in two ways: its value, rows and states are
 // shared, and a property set by the app applies in both. The properties its JSON gives come from the
 // layout shown, and so does its value until the app or the user changes it. Its type may differ (an
 // HStack here, a VStack there) unless both types have a value and of different kinds: a Text and a
 // Toggle cannot share an id. An id in one layout only exists all the time: its rows can be set while it is not shown.
 //
 // Another layout is a new view: scroll positions and keyboard focus are not kept. Only the layout shown
 // is built, so a picture or a LoadableView in another one loads nothing. An open sheet, cover or popover
 // stays open when the next layout has its element too; otherwise it closes, its dismiss action fires, and
 // it stays closed when its layout is shown again.
 //
 // Not for use in a "template", nor in a ScrollView along the direction it scrolls (there is no end to
 // the space there): put the ScrollView in the layouts.
 //
 // Observable state:
 //   value (String?)  The name of the layout shown; nil before the first one. Read-only.
 //
 // Note: Baseline View properties (padding, hidden, foregroundStyle, font, background, frame, opacity,
 // cornerRadius, actionID, disabled) and additional View protocol modifiers are inherited.
*/

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

struct AdaptiveView: ActionUIElementSpec {
    /// AdaptiveView's properties, parsed from the raw dictionary.
    struct Props: Sendable {
        var valueChangeActionID: String?

        init(_ properties: [String: Any]) {
            valueChangeActionID = properties["valueChangeActionID"] as? String
        }
    }

    /// The name of the layout shown.
    static var valueType: Any.Type = String?.self
    static var initialValue: (ViewModel) -> Any? = { model in model.value }
    static var valueIsReadOnly: Bool { true }
    static var parseStringValue: ((String, String?, any ActionUILogger) -> Any?)? = nil
    static var serializeValueToString: ((Any, String?, any ActionUILogger) -> String?)? = nil
    static var insertableContainers: [String: ContainerShape]? = nil
    static var initialStates: (ViewModel) -> [String: Any] = { model in model.states }

    static let templateWarning = "An AdaptiveView in a template shows nothing: put the element with the template in its layouts instead"

    /// The element's layouts, in order.
    static func layouts(of element: any ActionUIElementBase) -> [AdaptiveLayout] {
        element.subviews?[ActionUISubviewContainers.layoutsKey] as? [AdaptiveLayout] ?? []
    }

    /// The view to draw now: the content of the layout in use. nil before the first size.
    static func content(of element: any ActionUIElementBase, model: ViewModel) -> ActionUIElement? {
        let layouts = layouts(of: element)
        guard let index = model.layoutInUse, layouts.indices.contains(index) else { return nil }
        return layouts[index].content
    }

    /// The renderer gave the element `width` x `height` points: chooses the layout for that size. True when
    /// it is another one: the renderer then replaces the view, and calls layoutChanged when the old one is
    /// gone. Not to be called while a view renders. A size with no area (a closed pane, a view not laid
    /// out yet) changes nothing. `leaving` runs before a change, while the view models still describe the
    /// old layout: a renderer that keeps its views takes the old ones out there. It gets the dismiss actions
    /// of the sheets and covers that close because only the old layout has them. SwiftUI fires these itself
    /// as the views go; another renderer fires them after layoutChanged.
    static func sizeChanged(width: Double, height: Double, element: any ActionUIElementBase, model: ViewModel, windowUUID: String,
                            leaving: ([PresentationDismissal]) -> Void = { _ in }) -> Bool {
        guard width > 0, height > 0,
              let windowModel = ActionUIModel.shared.windowModels[windowUUID],
              windowModel.viewModels[element.id] === model,
              let index = AdaptiveLayout.index(in: layouts(of: element), width: width, height: height),
              index != model.layoutInUse else { return false }
        leaving(windowModel.closePresentations(of: element, model: model, next: index))
        return windowModel.useLayout(index, of: element, model: model)
    }

    /// Fires valueChangeActionID: another layout is shown.
    static func layoutChanged(element: any ActionUIElementBase, model: ViewModel, windowUUID: String) {
        if let actionID = Props(model.properties).valueChangeActionID {
            ActionUIModel.shared.actionHandler(actionID, windowUUID: windowUUID, viewID: element.id, viewPartID: 0, model: model)
        }
    }
}

/// What a sheet or a cover fires when it closes with the layout its element is in.
@MainActor
struct PresentationDismissal {
    let actionID: String
    let viewID: Int
    let model: ViewModel

    func fire(windowUUID: String) {
        ActionUIModel.shared.actionHandler(actionID, windowUUID: windowUUID, viewID: viewID, viewPartID: 0, model: model)
    }
}

/// One of an AdaptiveView's layouts: its name, the sizes it is for, and its view.
struct AdaptiveLayout: Sendable, Equatable {
    /// What must hold for a size, all of it. A limit counts as inside.
    struct Condition: Sendable, Equatable {
        enum Orientation: String, Sendable, CaseIterable {
            case landscape, portrait
        }

        var minWidth: Double?
        var maxWidth: Double?
        var minHeight: Double?
        var maxHeight: Double?
        var orientation: Orientation?

        func holds(width: Double, height: Double) -> Bool {
            if let minWidth, width < minWidth { return false }
            if let maxWidth, width > maxWidth { return false }
            if let minHeight, height < minHeight { return false }
            if let maxHeight, height > maxHeight { return false }
            switch orientation {
            case .landscape: return width > height
            case .portrait: return width <= height
            case nil: return true
            }
        }
    }

    let name: String
    /// One of them is enough. nil: the layout is for every size.
    let conditions: [Condition]?
    /// nil when the JSON gives none, or none for this platform: the layout then shows nothing.
    let content: ActionUIElement?

    func matches(width: Double, height: Double) -> Bool {
        conditions?.contains { $0.holds(width: width, height: height) } ?? true
    }

    /// The first layout for the size, or the last one when none is. nil when there are no layouts.
    static func index(in layouts: [AdaptiveLayout], width: Double, height: Double) -> Int? {
        layouts.firstIndex { $0.matches(width: width, height: height) } ?? layouts.indices.last
    }
}

// Reading and writing the JSON.
extension AdaptiveLayout {
    /// `when` as JSON gives it, already in plain Swift values.
    init(name: Any?, when: Any?, content: ActionUIElement?, logger: (any ActionUILogger)?) {
        if let name = name as? String, !name.isEmpty {
            self.name = name
        } else {
            logger?.log("A layout of an AdaptiveView has no name", .warning)
            self.name = ""
        }
        self.conditions = Self.conditions(when, logger: logger)
        self.content = content
    }

    /// A condition that cannot be read in full is left out, so it never holds: what an older ActionUI
    /// does not know must not make a layout match more sizes than its author meant.
    private static func conditions(_ when: Any?, logger: (any ActionUILogger)?) -> [Condition]? {
        switch when {
        case nil, is ActionUIJSONNull:
            return nil
        case let one as [String: Any]:
            return [Condition(one, logger: logger)].compactMap { $0 }
        case let list as [Any]:
            return list.compactMap { item in
                guard let condition = item as? [String: Any] else {
                    logger?.log("Ignoring a condition of an AdaptiveView's layout: it is not an object", .warning)
                    return nil
                }
                return Condition(condition, logger: logger)
            }
        default:
            logger?.log("Ignoring 'when' of an AdaptiveView's layout: it must be a condition or an array of them", .warning)
            return []
        }
    }

    /// `when` in the form JSON gives it: nil, or an array of conditions.
    var whenValue: [[String: Any]]? {
        conditions?.map(\.jsonValue)
    }
}

extension AdaptiveLayout.Condition {
    private static let limits: [(key: String, path: WritableKeyPath<Self, Double?> & Sendable)] = [
        ("minWidth", \.minWidth), ("maxWidth", \.maxWidth), ("minHeight", \.minHeight), ("maxHeight", \.maxHeight)
    ]

    init?(_ json: [String: Any], logger: (any ActionUILogger)?) {
        for (key, value) in json {
            if let limit = Self.limits.first(where: { $0.key == key }), let number = JSONNumber.plain(value) {
                self[keyPath: limit.path] = number
            } else if key == "orientation", let orientation = (value as? String).flatMap(Orientation.init(rawValue:)) {
                self.orientation = orientation
            } else {
                logger?.log("Ignoring a condition of an AdaptiveView's layout: '\(key)' is not known or has a wrong value", .warning)
                return nil
            }
        }
    }

    var jsonValue: [String: Any] {
        var json: [String: Any] = [:]
        for limit in Self.limits {
            json[limit.key] = self[keyPath: limit.path]
        }
        json["orientation"] = orientation?.rawValue
        return json
    }
}

extension AdaptiveLayout: Codable {
    private enum CodingKeys: String, CodingKey {
        case name, when, content
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func plain(_ key: CodingKeys) throws -> Any? {
            guard try container.contains(key) && !container.decodeNil(forKey: key) else { return nil }
            return try AnyCodable.convertAnyCodableToAny(container.decode(AnyCodable.self, forKey: key))
        }
        self.init(
            name: try plain(.name),
            when: try plain(.when),
            content: try container.decodeIfPresent(ElementSlot.self, forKey: .content)?.element,
            logger: decoder.logger
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        if let whenValue {
            try container.encode(AnyCodable.convertAnyToAnyCodable(whenValue), forKey: .when)
        }
        try container.encodeIfPresent(content, forKey: .content)
    }
}
