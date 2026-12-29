// Add-ons/ActionUIQuickLook/Sources/QuickLook.swift
/*
 Sample JSON for QuickLook:
 {
   "type": "QuickLook",
   "id": 1,                  // Required: Non-zero positive integer for runtime programmatic interaction
   "properties": {
     "filePath": "/path/to/file.pdf",     // Optional: Local path to preview (a relative one starts from the folder of the JSON file); seeds the element value
     "previewStyle": "normal",            // Optional: macOS only; "normal" or "compact"; default "normal"; ignored elsewhere
     "showsChrome": false,                // Optional: Bool; show preview chrome - a nav bar (title + share/actions) on
                                          //           iOS, or a header (file name + share/open) on macOS, (file name + open) on Linux and Windows; default false
     "valueChangeActionID": "ql.changed"  // Optional: Fired after the previewed item changes (a reload is dispatched)
   }
 }

 An embedded, in-process Quick Look preview pane, implemented as an ActionUI add-on (registered via
 ActionUIQuickLook.register()):
   macOS          - QLPreviewView (NSViewRepresentable).
   iOS / visionOS - QLPreviewController (UIViewControllerRepresentable, inline child).
   tvOS / watchOS - a graceful "not available" label.
   Linux, Windows - ActionUI's own elements, as there is no Quick Look: Image (pictures), VideoPlayer (sound and video),
                    WebView (HTML, PDF), RichText (Markdown, when the app has that add-on, else its text), Table (CSV and
                    TSV), TextEditor (other text). Any other file has its icon, name, kind and size, with a
                    button that opens it in its own app, and on a Linux desktop with GNOME's previewer, Sushi, one that shows
                    it in Sushi's window. On Windows a type that File Explorer's preview pane shows has one that opens such a
                    preview in a window.
 Quick Look previews local files only, so there is no remote "url" property - just "filePath" / the value.

 Observable state (via getElementValue / setElementValue):
   value (String)   Current source file path. Write a local file path to preview a different file;
                    valueChangeActionID fires after the preview reloads. "" means no source (shows nothing).

 Baseline View properties (padding, hidden, foregroundStyle, font, background, frame, opacity,
 cornerRadius, actionID, disabled, onAppearActionID, onDisappearActionID, etc.) are inherited from base View.

 Implementation note: conforms to ActionUI's public ActionUIViewConstruction contract. The type and its
 witnesses are internal to this module - an internal type conforming to a public protocol keeps internal
 witnesses; only ActionUIQuickLook.register() is public. Defined in a file that does not import Apple's
 QuickLook module, so the type name does not clash with it; the system QuickLook APIs are used in
 QuickLookRepresentable.swift.
 */

import SwiftUI
import ActionUI

struct QuickLook: ActionUIViewConstruction {

    // The element's runtime value is the source path / file-URL string.
    static var valueType: Any.Type = String.self

    static func buildView(_ element: any ActionUIElementBase, _ model: ViewModel, _ windowUUID: String, _ properties: [String: Any], _ logger: any ActionUILogger) -> any SwiftUI.View {
        #if os(macOS)
        return QuickLookMacView(model: model, properties: properties, element: element,
                                windowUUID: windowUUID, logger: logger)
        #elseif os(iOS) || os(visionOS)
        return QLPreviewRepresentable(model: model, properties: properties, element: element,
                                      windowUUID: windowUUID, logger: logger)
        #else
        return SwiftUI.Label("Quick Look is not available on this platform", systemImage: "eye.slash")
        #endif
    }

    // No applyModifiers of its own: the registry applies the baseline View modifiers (frame, padding, background, ...).

    // Value-primary element. The filePath JSON seed is resolved inside the representable (the
    // element's current properties stay internal to ActionUI, so initialValue cannot read them).
    // Returns "" (not nil) when no value is set yet, so the non-Void String valueType has a
    // non-nil initial value - mirroring WebView, and avoiding the engine's "initial value not
    // provided" error. An empty string means "no source" (the representable shows nothing until the
    // host drives a path via setElementValue).
    static var initialValue: (ViewModel) -> Any? = { model in (model.value as? String) ?? "" }

    static var initialStates: (ViewModel) -> [String: Any] = { model in model.states }

    static var parseStringValue: ((String, String?, any ActionUILogger) -> Any?)? = nil
    static var serializeValueToString: ((Any, String?, any ActionUILogger) -> String?)? = nil

    // Leaf view: no child containers accept runtime insertions.
    static var insertableContainers: [String: ContainerShape]? = nil
}
