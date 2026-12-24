// Core/Common/ActionUIElement.swift
/*
 Sample JSON for ActionUIElementBase (base structure for all elements):
 {
   "type": "View",       // Matches the SwiftUI view or other element class name (e.g., "NavigationStack", "NavigationLink", "NavigationSplitView")
   "id": 1,              // Optional: Non-zero positive integer for runtime programmatic interaction
   "properties": {},     // Optional: Dictionary of view-specific properties
   "children": [],       // Optional: Array of child elements. Note: Handled as a top-level key in JSON but stored in subviews["children"]
   "rows": [             // Optional: Array of arrays of child elements (for Grid). Note: Handled as a top-level key in JSON but stored in subviews["rows"]
     [
       { "type": "Text", "properties": { "text": "Cell1" } },
       { "type": "Button", "properties": { "title": "Click" } }
     ]
   ],
   "content": {          // Optional: Single child view (for NavigationStack, etc.). Note: Handled as a top-level key in JSON but stored in subviews["content"]
     "type": "Text", "properties": { "text": "Home" }
   },
   "destination": {      // Optional: Single child view (for NavigationLink). Note: Handled as a top-level key in JSON but stored in subviews["destination"]
     "type": "Text", "properties": { "text": "Detail" }
   },
   "sidebar": {          // Optional: Single child view (for NavigationSplitView). Note: Handled as a top-level key in JSON but stored in subviews["sidebar"]
     "type": "Text", "properties": { "text": "Sidebar" }
   },
   "detail": {           // Optional: Single child view (for NavigationSplitView). Note: Handled as a top-level key in JSON but stored in subviews["detail"]
     "type": "Text", "properties": { "text": "Detail" }
   },
   "label": {           // Optional: Single child view (for Menu). Note: Handled as a top-level key in JSON but stored in subviews["label"]
     "type": "Image", "properties": { "systemName": "ellipsis.circle" }
   },
   "popover": {          // Optional: Single child view for popover content (attachable to any view). Note: Handled as a top-level key in JSON but stored in subviews["popover"]
     "type": "Text", "properties": { "text": "Popover content" }
   },
   "layouts": [],        // Optional: Array of { "name", "when", "content" }, the arrangements an AdaptiveView chooses from (AdaptiveLayout). Note: Handled as a top-level key in JSON but stored in subviews["layouts"]
   "destinations": []    // Optional: Array of destination elements to switch on their id in NavigationStack & NavigationSplitView detail pane. Note: Handled as a top-level key in JSON but stored in subviews["destinations"]
   "commands": [],       // Optional: Array of command elements. Note: Handled as a top-level key in JSON but stored in subviews["commands"]
 }
*/

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

// Protocol defining the structure of an ActionUIElementBase, used for JSON-based UI construction.
// Sendable: elements are effectively-immutable JSON-derived data passed into SwiftUI's @Sendable
// binding/action closures. The concrete type is a value-type struct (see ActionUIElement), so this
// conformance is safe; the only non-Sendable members are the [String: Any] payload dictionaries,
// which carry value semantics.
public protocol ActionUIElementBase: Identifiable, Codable, Sendable {
    var id: Int { get }
    var type: String { get }
    var properties: [String: Any] { get }
    var subviews: [String: Any]? { get } // optional dictionary with "children", "rows", "content", "destination", "sidebar", "detail", "label", "popover", "destinations", "toolbar", "persistentToolbar", "overlay", "background", "layouts"
}

// An element type is an ActionUIElementSpec (Core/Common/ActionUIElementSpec.swift) and, on Apple,
// an ActionUISwiftUIRenderer (Common/ActionUISwiftUIRenderer.swift); ActionUIViewConstruction names
// the two together.

// Concrete implementation of ActionUIElementBase with data for constructing SwiftUI views and other elements.
// @unchecked Sendable: this is a value-type struct whose only non-Sendable stored members are the
// [String: Any] properties/subviews payloads. Those are JSON-derived data with value semantics (copied,
// never shared by reference), so concurrent use across isolation domains cannot race. The compiler
// can't prove [String: Any] is Sendable, hence the explicit unchecked annotation.
public struct ActionUIElement: ActionUIElementBase, @unchecked Sendable {
    public let id: Int
    public let type: String
    public let properties: [String: Any]
    public var subviews: [String: Any]?
    
    // Counter for generating unique negative IDs when not specified.
    // Protected by a lock so it is safe to call from any thread (e.g. Decodable init).
    // Starts at -2: -1 is never assigned, so the C adapter and the language bindings can
    // return it to mean "no element" (a failed insert).
    private static let negativeIDLock = Lock()
    nonisolated(unsafe) private static var negativeIDCounter: Int = -2

    // Generates a unique negative ID for elements without an explicit ID
    internal static func generateNegativeID() -> Int {
        negativeIDLock.withLock {
            let id = negativeIDCounter
            negativeIDCounter -= 1
            return id
        }
    }
    
    // The id an element's JSON gives it, or a generated one. Ids in JSON are positive: 0 stands for
    // no element (the host's own actions are judged as viewID 0) and negative ids are the ones this
    // counter hands out, so either would make the element pass for something else - the host, or
    // another element that has no id of its own. Such an id is replaced by a generated one, with a
    // warning.
    static func explicitOrGeneratedID(_ id: Int?, type: String?, logger: (any ActionUILogger)?) -> Int {
        guard let id else {
            return generateNegativeID()
        }
        if id > 0 {
            return id
        }
        logger?.log("Ignoring id \(id) on \(type ?? "an element"): an id must be a positive integer", .warning)
        return generateNegativeID()
    }

    // Initializes a ActionUIElement with explicit values
    init(id: Int, type: String, properties: [String: Any], subviews: [String: Any]?) {
        self.id = id
        self.type = type
        self.properties = properties
        self.subviews = subviews
    }

    // Codable conformance for encoding
    enum ElementCodingKeys: String, CodingKey {
        case id, type, properties, children, rows, content, destination, sidebar, detail, label, popover, commands, destinations, template, sheet, fullScreenCover, toolbar, persistentToolbar, overlay, background, contextMenu, contextMenuPreview, swipeActions, safeAreaInset, layouts
    }
    
    public init(from decoder: Decoder) throws {
        let logger = decoder.logger
        let container = try decoder.container(keyedBy: ElementCodingKeys.self)
        type = try container.decode(String.self, forKey: .type)
        id = ActionUIElement.explicitOrGeneratedID(try container.decodeIfPresent(Int.self, forKey: .id), type: type, logger: logger)
        let decodedProperties = try container.decodeIfPresent([String: AnyCodable].self, forKey: .properties) ?? [:]
        var convertedProperties: [String: Any] = [:]
        for (key, value) in decodedProperties {
            do {
                convertedProperties[key] = try AnyCodable.convertAnyCodableToAny(value)
            } catch {
                logger?.log("Failed to convert property '\(key)' for type '\(type)': \(error)", .error)
            }
        }
        properties = convertedProperties

        // Initialize subviews if any subview keys are present
        subviews = nil // Start with nil
        // `contextMenu` is an array subview (the menu's action items) because SwiftUI's
        // `.contextMenu(menuItems:preview:)` takes a ViewBuilder of items; see the
        // single-child `contextMenuPreview` below for the optional preview half.
        // `swipeActions` is likewise an array subview (the swipe action Buttons) - SwiftUI's
        // `.swipeActions(edge:allowsFullSwipe:)` is a ViewBuilder of Buttons; each Button
        // carries an optional `edge` ("leading"/"trailing") read at apply time (View.swift).
        // `persistentToolbar` holds the same ToolbarItem shapes as `toolbar`, but belongs to a
        // navigation container rather than to one screen: its items stay in the bar on every
        // screen inside that container (see NavigationStack / NavigationSplitView).
        for key in ["children", "destinations", "toolbar", "persistentToolbar", "contextMenu", "swipeActions"] {
            if let slots = try container.decodeIfPresent([ElementSlot].self, forKey: ElementCodingKeys(rawValue: key)!) {
                let children = slots.compactMap(\.element)
                if subviews == nil { subviews = [:] }
                subviews![key] = children
            }
        }
        
        if let rowSlots = try container.decodeIfPresent([[ElementSlot]].self, forKey: .rows) {
            let rows = rowSlots.map { $0.compactMap(\.element) }
            if subviews == nil { subviews = [:] }
            subviews!["rows"] = rows
        }
        
        // `contextMenuPreview` is the optional single arbitrary view shown above the
        // menu on long-press (SwiftUI's `.contextMenu` preview: ViewBuilder); the
        // action items live in the `contextMenu` array above.
        for key in ["content", "destination", "sidebar", "detail", "label", "popover", "template", "sheet", "fullScreenCover", "overlay", "background", "contextMenuPreview", "safeAreaInset"] {
            if var child = try container.decodeIfPresent(ElementSlot.self, forKey: ElementCodingKeys(rawValue: key)!)?.element {
                if key == "template" {
                    child = ActionUIElement.normalizeTemplateIDs(child)
                }
                if subviews == nil { subviews = [:] }
                subviews![key] = child
            }
        }

        // Decode commands array for WindowGroup
        if let commandSlots = try container.decodeIfPresent([ElementSlot].self, forKey: .commands) {
            let commandsArray = commandSlots.compactMap(\.element)
            if !commandsArray.isEmpty {
                if subviews == nil { subviews = [:] }
                subviews!["commands"] = commandsArray
            }
        }

        // Only an AdaptiveView's: "layouts" of another element type (an add-on's) is its own.
        if type == "AdaptiveView", let layouts = try container.decodeIfPresent([AdaptiveLayout].self, forKey: .layouts) {
            if subviews == nil { subviews = [:] }
            subviews![ActionUISubviewContainers.layoutsKey] = layouts
        }
    }
    
    public func encode(to encoder: Encoder) throws {
        let logger = encoder.logger
        var container = encoder.container(keyedBy: ElementCodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(type, forKey: .type)
        var encodableProperties: [String: AnyCodable] = [:]
        for (key, value) in properties {
            do {
                encodableProperties[key] = try AnyCodable.convertAnyToAnyCodable(value)
            } catch {
                logger?.log("Failed to encode property '\(key)' for type '\(type)': \(error)", .error)
            }
        }
        try container.encodeIfPresent(encodableProperties, forKey: .properties)

        // Early exit if subviews is nil
        guard let subviews else {
            try container.encodeNil(forKey: .children)
            try container.encodeNil(forKey: .rows)
            try container.encodeNil(forKey: .content)
            try container.encodeNil(forKey: .destination)
            try container.encodeNil(forKey: .sidebar)
            try container.encodeNil(forKey: .detail)
            try container.encodeNil(forKey: .popover)
            try container.encodeNil(forKey: .sheet)
            try container.encodeNil(forKey: .fullScreenCover)
            try container.encodeNil(forKey: .toolbar)
            try container.encodeNil(forKey: .overlay)
            try container.encodeNil(forKey: .background)
            return
        }
        
        // Encode children, destinations, toolbar, persistentToolbar, contextMenu, and swipeActions arrays
        for key in ["children", "destinations", "toolbar", "persistentToolbar", "contextMenu", "swipeActions"] {
            if let children = subviews[key] as? [ActionUIElement] {
                try container.encodeIfPresent(children, forKey: ElementCodingKeys(rawValue: key)!)
            } else {
                try container.encodeNil(forKey: ElementCodingKeys(rawValue: key)!)
            }
        }
        
        // Encode rows
        if let rows = subviews["rows"] as? [[ActionUIElement]] {
            try container.encodeIfPresent(rows, forKey: .rows)
        } else {
            try container.encodeNil(forKey: .rows)
        }
        
        // Encode single child views
        for key in ["content", "destination", "sidebar", "detail", "label", "popover", "template", "sheet", "fullScreenCover", "overlay", "background", "contextMenuPreview", "safeAreaInset"] {
            if let child = subviews[key] as? ActionUIElement {
                try container.encodeIfPresent(child, forKey: ElementCodingKeys(rawValue: key)!)
            } else {
                try container.encodeNil(forKey: ElementCodingKeys(rawValue: key)!)
            }
        }
        
        // Encode commands array
        if let commands = subviews["commands"] as? [ActionUIElement] {
            try container.encode(commands, forKey: .commands)
        } else {
            try container.encodeNil(forKey: .commands)
        }

        if let layouts = subviews[ActionUISubviewContainers.layoutsKey] as? [AdaptiveLayout] {
            try container.encode(layouts, forKey: .layouts)
        }
    }
    
    // Initializes a ActionUIElement from a dictionary (e.g., parsed JSON)
    init(from dictionary: [String: Any], logger: any ActionUILogger) throws {
        guard let type = dictionary["type"] as? String else {
            throw ActionUIError("Missing type")
        }
        let id = ActionUIElement.explicitOrGeneratedID(dictionary["id"] as? Int, type: type, logger: logger)
        let properties = dictionary["properties"] as? [String: Any] ?? [:]
        var subviews: [String: Any]?
        
        for key in ["children", "destinations", "toolbar", "persistentToolbar"] {
            let childrenArray = dictionary[key] as? [[String: Any]]
            // Note: JSON specifies "children"/"destinations"/"toolbar"/"persistentToolbar" as top-level keys, but we move them to subviews
            let children = try childrenArray?.compactMap { try ElementSlot.element(from: $0, logger: logger) }
            if children != nil {
                if subviews == nil { subviews = [:] }
                subviews![key] = children
            }
        }
                
        // Decode rows for Grid
        // Note: JSON specifies "rows" as a top-level key, but we move it to subviews["rows"]
        if let rowsArray = dictionary["rows"] as? [[[String: Any]]] {
            let rows = try rowsArray.map { row in
                try row.compactMap { try ElementSlot.element(from: $0, logger: logger) }
            }
            
            if subviews == nil { subviews = [:] }
            subviews!["rows"] = rows
        }
        
        // Decode single child views for navigation components
        // Note: JSON specifies "content", "destination", "sidebar", "detail", "template" as top-level keys, but we move them to subviews
        for key in ["content", "destination", "sidebar", "detail", "label", "popover", "template", "sheet", "fullScreenCover", "overlay", "background", "safeAreaInset"] {
            if let childDict = dictionary[key] as? [String: Any] {
                do {
                    guard var childElement = try ElementSlot.element(from: childDict, logger: logger) else { continue }
                    if key == "template" {
                        childElement = ActionUIElement.normalizeTemplateIDs(childElement)
                    }
                    if subviews == nil { subviews = [:] }
                    subviews![key] = childElement
                } catch {
                    // Log error and skip invalid child, leaving property unset
                    logger.log("Failed to parse \(key) element: \(error)", .error)
                }
            }
        }
        
        let commandsArray = dictionary["commands"] as? [[String: Any]]
        // Note: JSON specifies "commands" as a top-level key, but we move it to subviews["commands"]
        let commands = try commandsArray?.compactMap { try ElementSlot.element(from: $0, logger: logger) }
        if commands != nil {
            if subviews == nil { subviews = [:] }
            subviews!["commands"] = commands
        }

        if type == "AdaptiveView", let layoutDicts = dictionary["layouts"] as? [[String: Any]] {
            if subviews == nil { subviews = [:] }
            subviews![ActionUISubviewContainers.layoutsKey] = try layoutDicts.map { layout in
                let content = try (layout["content"] as? [String: Any]).flatMap { try ElementSlot.element(from: $0, logger: logger) }
                return AdaptiveLayout(name: layout["name"], when: layout["when"], content: content, logger: logger)
            }
        }

        self.init(id: id, type: type, properties: properties, subviews: subviews)
    }
}

/// A child element as decoded: nil for an object with no "type", which is skipped so the rest of
/// the JSON loads. PlatformFilter leaves such an object when an element's type is given only
/// for other platforms ("type:macos" and no "type"), and the element is not shown on this one, as
/// the Android renderer (no builder for an empty type) and the Web renderer (no element without a
/// type) skip it. ActionUI JSON whose root has no type still fails to load.
struct ElementSlot: Decodable {
    let element: ActionUIElement?

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: ActionUIElement.ElementCodingKeys.self)
        guard container.contains(.type) else {
            decoder.logger?.log(ElementSlot.skippedMessage, .info)
            element = nil
            return
        }
        element = try ActionUIElement(from: decoder)
    }

    /// The element `dictionary` describes, or nil when it has no "type" (skipped).
    static func element(from dictionary: [String: Any], logger: any ActionUILogger) throws -> ActionUIElement? {
        guard dictionary["type"] != nil else {
            logger.log(skippedMessage, .info)
            return nil
        }
        return try ActionUIElement(from: dictionary, logger: logger)
    }

    static let skippedMessage = "Skipped an element with no type (its type is given only for other platforms, or missing)"
}

// Extension providing template ID normalization.
// Template elements are stateless blueprints — they are never registered in ViewModels
// and never addressed by host code. Their IDs only need to be self-consistent so that
// two decodes of the same JSON produce equal results.
//
// Auto-generated live-view IDs count down from -2 toward Int.min. To make template IDs
// visually and numerically distinct — and to guarantee they can never collide with any
// live-view auto-generated ID in practice — normalized template IDs are placed at the
// opposite end of the negative range, counting up from Int.min:
//   template ordinal 1 → Int.min + 1
//   template ordinal 2 → Int.min + 2
//   ...
// Positive (user-assigned) IDs are preserved unchanged.
extension ActionUIElement {
    // Sentinel base for normalized template IDs. Chosen to be unreachable by the
    // auto-generated counter (which starts at -2 and decrements one per element per session).
    static let templateIDBase = Int.min

    static func normalizeTemplateIDs(_ root: ActionUIElement) -> ActionUIElement {
        var counter = 1
        return normalizeTemplateID(root, counter: &counter)
    }

    private static func normalizeTemplateID(_ element: ActionUIElement, counter: inout Int) -> ActionUIElement {
        let normalizedID: Int
        if element.id < 0 {
            normalizedID = templateIDBase + counter
            counter += 1
        } else {
            normalizedID = element.id
        }

        guard var subviews = element.subviews else {
            return ActionUIElement(id: normalizedID, type: element.type, properties: element.properties, subviews: nil)
        }

        for key in ["children", "destinations", "toolbar", "persistentToolbar"] {
            if let children = subviews[key] as? [ActionUIElement] {
                subviews[key] = children.map { normalizeTemplateID($0, counter: &counter) }
            }
        }
        if let rows = subviews["rows"] as? [[ActionUIElement]] {
            subviews["rows"] = rows.map { row in row.map { normalizeTemplateID($0, counter: &counter) } }
        }
        for key in ["content", "destination", "sidebar", "detail", "label", "popover"] {
            if let child = subviews[key] as? ActionUIElement {
                subviews[key] = normalizeTemplateID(child, counter: &counter)
            }
        }

        return ActionUIElement(id: normalizedID, type: element.type, properties: element.properties, subviews: subviews)
    }
}

// Extension to make ActionUIElement Equatable
extension ActionUIElement: Equatable {
    public static func == (lhs: ActionUIElement, rhs: ActionUIElement) -> Bool {
        // Compare id, type, and properties
        guard lhs.id == rhs.id,
              lhs.type == rhs.type,
              PropertyComparison.arePropertiesEqual(lhs.properties, rhs.properties) else {
            return false
        }
        
        // Handle nil and empty subviews
        let lhsSubviews = lhs.subviews ?? [:]
        let rhsSubviews = rhs.subviews ?? [:]
        guard lhsSubviews.keys.sorted() == rhsSubviews.keys.sorted() else {
            return false
        }
        
        // Compare all subviews keys. Driven from the shared container registry plus
        // "template" (which the descendant traversal omits but equality must include).
        // The per-key switch matches each value by its runtime shape, so key order is
        // irrelevant — adding a container to ActionUISubviewContainers covers == too.
        let comparableKeys = ActionUISubviewContainers.arrayKeys
            + [ActionUISubviewContainers.rowsKey]
            + ActionUISubviewContainers.singleKeys
            + [ActionUISubviewContainers.layoutsKey, "template"]
        for key in comparableKeys {
            let lhsValue = lhsSubviews[key]
            let rhsValue = rhsSubviews[key]
            
            switch (lhsValue, rhsValue) {
            case (nil, nil):
                continue
            case (let lhsChildren as [ActionUIElement], let rhsChildren as [ActionUIElement]):
                guard lhsChildren.count == rhsChildren.count,
                      zip(lhsChildren, rhsChildren).allSatisfy({ $0 == $1 }) else {
                    return false
                }
            case (let lhsRows as [[ActionUIElement]], let rhsRows as [[ActionUIElement]]):
                guard lhsRows.count == rhsRows.count,
                      zip(lhsRows, rhsRows).allSatisfy({ zip($0, $1).allSatisfy({ $0 == $1 }) }) else {
                    return false
                }
            case (let lhsChild as ActionUIElement, let rhsChild as ActionUIElement):
                guard lhsChild == rhsChild else {
                    return false
                }
            case (let lhsLayouts as [AdaptiveLayout], let rhsLayouts as [AdaptiveLayout]):
                guard lhsLayouts == rhsLayouts else {
                    return false
                }
            case (nil, _), (_, nil):
                return false
            default:
                return false // Type mismatch or unsupported type
            }
        }
        
        return true
    }
}

// Canonical declaration of an element's subview containers, grouped by shape.
// Single source of truth for every descendant traversal (id collection, lookup,
// view-model population) so adding a new container key is a one-line change here
// rather than an edit to each hand-written walk — the drift that previously let
// "overlay"/"background"/"toolbar"/"commands" fall out of individual walks.
//
// `template` is intentionally absent: it is a stateless per-row blueprint, never
// registered in the ViewModel pool nor traversed as a live child. Structural ops
// that DO need it (Codable, normalizeTemplateID, ==) handle it explicitly.
enum ActionUISubviewContainers {
    /// Container keys holding an array of child elements.
    static let arrayKeys = ["children", "destinations", "toolbar", "persistentToolbar", "commands", "contextMenu", "swipeActions"]
    /// Container key holding an array-of-arrays of child elements (Grid rows).
    static let rowsKey = "rows"
    /// Container keys holding a single child element.
    static let singleKeys = ["content", "destination", "sidebar", "detail", "label",
                             "popover", "sheet", "fullScreenCover", "overlay", "background",
                             "contextMenuPreview", "safeAreaInset"]
    /// Container key holding an AdaptiveView's layouts ([AdaptiveLayout]), each with a child element.
    static let layoutsKey = "layouts"
}

extension ActionUIElementBase {
    // All direct child elements across every named container, in a stable order.
    // The one traversal shared by all descendant walks — see ActionUISubviewContainers.
    // `template` is excluded by design (stateless blueprint).
    var childElements: [any ActionUIElementBase] { childElements(layouts: true) }

    // `layouts`: whether those in an AdaptiveView's layouts, which may have ids in common, are among them.
    func childElements(layouts includesLayouts: Bool) -> [any ActionUIElementBase] {
        guard let subviews, !subviews.isEmpty else { return [] }
        var result: [any ActionUIElementBase] = []
        for key in ActionUISubviewContainers.arrayKeys {
            if let arr = subviews[key] as? [any ActionUIElementBase] {
                result.append(contentsOf: arr)
            }
        }
        if let rows = subviews[ActionUISubviewContainers.rowsKey] as? [[any ActionUIElementBase]] {
            for row in rows { result.append(contentsOf: row) }
        }
        for key in ActionUISubviewContainers.singleKeys {
            if let child = subviews[key] as? any ActionUIElementBase {
                result.append(child)
            }
        }
        if includesLayouts, let layouts = subviews[ActionUISubviewContainers.layoutsKey] as? [AdaptiveLayout] {
            result.append(contentsOf: layouts.compactMap(\.content))
        }
        return result
    }
}

// Extension to find an element by ID in the element hierarchy
// Design decision: Recursive search supports nested JSON structures, reaching views at any depth
extension ActionUIElementBase {
    func findElement(by viewID: Int) -> (any ActionUIElementBase)? {
        if self.id == viewID { return self }
        for child in childElements {
            if let found = child.findElement(by: viewID) { return found }
        }
        return nil
    }
}
