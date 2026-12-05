// Core/Common/ActionUIRendererHooks.swift
/*
 The few places where portable model code needs its renderer to take part in a change. Core sets a
 plain default; a renderer installs its own when it loads its built-in elements (SwiftUI:
 ActionUIRegistry.loadRendererBuiltIns in Common/ActionUIRegistry+SwiftUI.swift).
*/

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

@MainActor
enum ActionUIRendererHooks {
    /// Runs a structural mutation (an element inserted or removed). `animated` is true when the
    /// element declares a `transition`, so a renderer can play it; the default applies the change
    /// at once.
    static var structuralMutation: (_ animated: Bool, _ body: () -> Void) -> Void = { _, body in body() }

    /// Registers the add-ons linked into the program, for a host that cannot do it itself. ActionUIModel
    /// runs it once, before the first ActionUI JSON loads: not in its own init or the registry's, which run
    /// inside `shared`'s one-time initializer, so an add-on using either there would hang.
    static var registerLinkedAddOns: () -> Void = {}

    /// The folders of the app's own resources, whose JSON files are trusted (JSONContentOrigin): the
    /// host's resource folder, and the renderer's bundle folder. The default is [defaultResourceFolders];
    /// a renderer installs its own as the registry starts. Read it through [appResourceFolders].
    static var resourceFolders: () -> [String] = { defaultResourceFolders() }

    /// The app's resource folders, the registry started first so its renderer has installed them: a host
    /// may classify a file before anything else starts the registry (its first window loaded from a file,
    /// which is classified before the JSON is read).
    static func appResourceFolders() -> [String] {
        _ = ActionUIRegistry.shared
        return resourceFolders()
    }

    /// The host's resource folder and, on Apple, the app bundle's resources: on Apple the bundle is the
    /// app's own whatever has started, and the SwiftUI registry installs nothing of its own. The other
    /// renderers install their bundle folder as the registry starts ([appResourceFolders] starts it).
    static func defaultResourceFolders() -> [String] {
        #if canImport(Darwin)
        return [ActionUIResourceFolder.path, Bundle.main.resourcePath].compactMap { $0 }
        #else
        return ActionUIResourceFolder.path.map { [$0] } ?? []
        #endif
    }

    /// Markdown text as the AttributedString a Text element starts with. The default keeps the text
    /// as it is: FoundationEssentials has no Markdown parser.
    static var markdown: (String) -> AttributedString = { AttributedString($0) }

    /// A color value as the text getElementValueAsString gives: hex. The default writes an `.rgba`
    /// color and nothing for a named one, whose components only a renderer knows.
    static var colorHex: (ColorSpec) -> String? = { $0.hexText }

    /// A value a host passes to setElementValue, made into one the model stores: a renderer's own
    /// color type into a ColorSpec, say. The default keeps the value.
    static var hostValue: (Any) -> Any = { $0 }

    /// A value from a host with every container inside it made of Core's Swift-native values, as
    /// JSONValue reads them. The default keeps the value: only Apple has Foundation objects to convert.
    static var nativeValue: (Any) -> Any = { $0 }
}
