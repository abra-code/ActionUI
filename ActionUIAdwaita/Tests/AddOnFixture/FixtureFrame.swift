// Tests/AddOnFixture/FixtureFrame.swift
/*
 An element that shows ActionUI's elements in its own widget, as QuickLook does, in a module that imports ActionUI without
 @testable: a box with a label over the content. Its value, or else its property "shows", names one of `contents`, which has
 what to show.
*/

import ActionUI
import CAdwaita

public struct FixtureFrame: ActionUIAdwaitaElement {
    public struct Content {
        let description: [String: Any]
        let rows: [[String]]?
        let file: String?

        public init(_ description: [String: Any], rows: [[String]]? = nil, file: String? = nil) {
            self.description = description
            self.rows = rows
            self.file = file
        }
    }

    @MainActor private final class Shown {
        var name: String?
        let content = RenderNode.makeContentWidget()
    }

    public static var contents: [String: Content] = [:]
    /// The errors that showContent threw.
    public private(set) static var errors: [String] = []

    public static func register() {
        ActionUIRegistry.shared.register(FixtureFrame.self, as: "FixtureFrame")
        contents = [:]
        errors = []
    }

    public static var valueType: Any.Type { String.self }
    public static var initialValue: (ViewModel) -> Any? { { ($0.value as? String) ?? "" } }
    public static var initialStates: (ViewModel) -> [String: Any] { { $0.states } }
    public static var parseStringValue: ((String, String?, any ActionUILogger) -> Any?)? { nil }
    public static var serializeValueToString: ((Any, String?, any ActionUILogger) -> String?)? { nil }
    public static var insertableContainers: [String: ContainerShape]? { nil }

    public static func makeWidget(_ node: RenderNode) -> OpaquePointer {
        let shown = Shown()
        node.state = shown
        let box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0)!
        let pointer = UnsafeMutableRawPointer(box).assumingMemoryBound(to: GtkBox.self)
        gtk_box_append(pointer, gtk_label_new("frame"))
        gtk_box_append(pointer, UnsafeMutablePointer<GtkWidget>(shown.content))
        return OpaquePointer(box)
    }

    public static func update(_ widget: OpaquePointer, _ node: RenderNode) {
        guard let shown = node.state as? Shown else { return }
        let value = (node.model.value as? String).flatMap { $0.isEmpty ? nil : $0 }
        let name = value ?? (node.properties["shows"] as? String) ?? ""
        guard name != shown.name else { return }
        shown.name = name
        let content = contents[name]
        do {
            try node.showContent(content?.description, rows: content?.rows, file: content?.file, in: shown.content)
        } catch {
            errors.append("\(error)")
        }
    }
}
