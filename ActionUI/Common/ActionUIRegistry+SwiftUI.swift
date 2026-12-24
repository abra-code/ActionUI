// Common/ActionUIRegistry+SwiftUI.swift
/*
 The SwiftUI renderers of the built-in element types, keyed like ActionUIRegistry.builtInSpecs
 (Core/Elements/BuiltInElements.swift), and the SwiftUI side of ActionUIRendererHooks.
*/

import SwiftUI

extension ActionUIRegistry {
    static let builtInSwiftUIRenderers: [String: any ActionUISwiftUIRenderer.Type] = [
        "AdaptiveView": AdaptiveView.self,
        "AsyncImage": AsyncImage.self,
        "Button": Button.self,
        "Canvas": Canvas.self,
        "Capsule": Capsule.self,
        "Chart": Chart.self,
        "Circle": Circle.self,
        "Color": Color.self,
        "ColorPicker": ColorPicker.self,
        "ContentUnavailableView": ContentUnavailableView.self,
        "ControlGroup": ControlGroup.self,
        "DatePicker": DatePicker.self,
        "DisclosureGroup": DisclosureGroup.self,
        "Divider": Divider.self,
        "Ellipse": Ellipse.self,
        "EmptyView": EmptyView.self,
        "Form": Form.self,
        "Gauge": Gauge.self,
        "GeometryReader": GeometryReader.self,
        "Grid": Grid.self,
        "Group": Group.self,
        "GroupBox": GroupBox.self,
        "HSplitView": HSplitView.self,
        "HStack": HStack.self,
        "Image": Image.self,
        "Label": Label.self,
        "LabeledContent": LabeledContent.self,
        "LazyHGrid": LazyHGrid.self,
        "LazyHStack": LazyHStack.self,
        "LazyVGrid": LazyVGrid.self,
        "LazyVStack": LazyVStack.self,
        "Link": Link.self,
        "List": List.self,
        "LoadableView": LoadableView.self,
        "Map": Map.self,
        "Menu": Menu.self,
        "NavigationLink": NavigationLink.self,
        "NavigationSplitView": NavigationSplitView.self,
        "NavigationStack": NavigationStack.self,
        "Picker": Picker.self,
        "ProgressView": ProgressView.self,
        "Rectangle": Rectangle.self,
        "RoundedRectangle": RoundedRectangle.self,
        "ScrollView": ScrollView.self,
        "ScrollViewReader": ScrollViewReader.self,
        "Section": Section.self,
        "SecureField": SecureField.self,
        "ShareLink": ShareLink.self,
        "Slider": Slider.self,
        "Spacer": Spacer.self,
        "Stepper": Stepper.self,
        "Tab": Tab.self,
        "Table": Table.self,
        "TabView": TabView.self,
        "Text": Text.self,
        "TextEditor": TextEditor.self,
        "TextField": TextField.self,
        "Toggle": Toggle.self,
        "ToolbarItem": ToolbarItem.self,
        "ToolbarItemGroup": ToolbarItemGroup.self,
        "VideoPlayer": VideoPlayer.self,
        "View": View.self,
        "VSplitView": VSplitView.self,
        "VStack": VStack.self,
        "WebView": WebView.self,
        "ZStack": ZStack.self,
    ]

    // ActionUIRendererHooks.structuralMutation for SwiftUI: an animated insert or removal runs
    // inside withAnimation, so the element's .transition() plays.
    static func swiftUIStructuralMutation(animated: Bool, body: () -> Void) {
        if animated {
            withAnimation { body() }
        } else {
            body()
        }
    }
}

// The SwiftUI half of the registry: the renderer table, add-on registration, and building and
// modifying views. The spec table and the JSON-load queries are in Core/Common/ActionUIRegistry.swift.
extension ActionUIRegistry {
    // Each element type's SwiftUI renderer, keyed like `specs`. Static because an extension
    // cannot add stored instance properties; the registry is a single shared instance.
    private static var swiftUIRenderers: [String: any ActionUISwiftUIRenderer.Type] = [:]

    internal var renderers: [String: any ActionUISwiftUIRenderer.Type] {
        get { Self.swiftUIRenderers }
        set { Self.swiftUIRenderers = newValue }
    }

    // The SwiftUI built-ins, after loadBuiltIns has filled `specs`: the renderer table and the
    // SwiftUI hooks.
    internal func loadRendererBuiltIns() {
        renderers = Self.builtInSwiftUIRenderers
        ActionUIRendererHooks.structuralMutation = Self.swiftUIStructuralMutation
        // The resource folders (the host's, then the bundle's) are the hooks' default on Apple, so a screen
        // loaded from the bundle before the registry starts is trusted too (ActionUIRendererHooks).
        ActionUIRendererHooks.markdown = { (try? AttributedString(markdown: $0)) ?? AttributedString($0) }
        ActionUIRendererHooks.colorHex = { ColorHelper.colorToHex(ColorHelper.color(for: $0)) }
        ActionUIRendererHooks.hostValue = { value in
            (value as? SwiftUI.Color).flatMap(ColorHelper.hostSpec(for:)) ?? value
        }
        ActionUIRendererHooks.nativeValue = { FoundationBridge.native($0) }
        Text.parseStringValue = Text.swiftUIParseStringValue
        Text.serializeValueToString = Text.swiftUISerializeValueToString
        TextEditor.parseStringValue = TextEditor.swiftUIParseStringValue
        TextEditor.serializeValueToString = TextEditor.swiftUISerializeValueToString
    }

    /// Registers an external, add-on view-construction type so its `type` token can be used in
    /// ActionUI JSON exactly like a built-in element. Intended for optional plug-in libraries that
    /// link against ActionUI (for example a custom `Chat` element) and self-register at launch.
    ///
    /// Apple platforms have no guaranteed pre-`main` discovery hook for a statically linked Swift
    /// type (unlike the ActionUIAndroid map providers, where a manifest-declared ContentProvider
    /// self-registers purely on link), so an add-on exposes a tiny `register()` entry point that the
    /// host app calls once at startup, before any window referencing the type is built. Registration
    /// is idempotent; a later call for the same token replaces the earlier construction type.
    ///
    /// - Parameters:
    ///   - type: a type conforming to ``ActionUIViewConstruction``.
    ///   - typeName: the JSON `type` token to bind. Defaults to the Swift type's own name
    ///     (e.g. `Chat` -> "Chat"), matching how built-in elements are keyed.
    public func register(_ type: any ActionUIViewConstruction.Type, as typeName: String? = nil) {
        let key = typeName ?? String(describing: type)
        specs[key] = type
        renderers[key] = type
        logger.log("Registered custom view type: \(key)", .verbose)
    }

    // Builds a SwiftUI view for an element from its current properties, leaving value and
    // view-specific state to buildView
    func buildView(for element: any ActionUIElementBase, model: ViewModel, windowUUID: String, properties: [String: Any]) -> any SwiftUI.View {
        // Merge any runtime structural mutations (insertElement / removeElement) before
        // passing the element to view-specific construction. Each type's buildView still
        // reads element.subviews[container]; the merged element makes those reads see the live state.
        let effectiveElement = applyDynamicSubviews(to: element, model: model)

        if let constructionType = renderers[effectiveElement.type] {
            return constructionType.buildView(effectiveElement, model, windowUUID, properties, logger)
        }
        logger.log("No construction type found for element ID \(effectiveElement.id) of type '\(effectiveElement.type)' in window \(windowUUID), returning EmptyView", .warning)

        return SwiftUI.EmptyView()
    }


    /// The openURL action of a less-trusted element: a link the trust policy allows goes on to the
    /// action around it (the host's, if it set one, else the system's); a refused one is discarded.
    private struct LessTrustedLinks: ViewModifier {
        @Environment(\.openURL) private var inherited
        let windowUUID: String
        let viewID: Int

        func body(content: Content) -> some SwiftUI.View {
            content.environment(\.openURL, OpenURLAction { url in
                guard ActionUIRegistry.opensLink(url, windowUUID: windowUUID, viewID: viewID) else { return .discarded }
                inherited(url)
                return .handled
            })
        }
    }

    /// Whether a link in the element `viewID` may open `url` (ActionUIModel.allows); a refusal is
    /// logged, and the click does nothing.
    static func opensLink(_ url: URL, windowUUID: String, viewID: Int) -> Bool {
        guard ActionUIModel.shared.allows(.openLink(url), windowUUID: windowUUID, viewID: viewID) else {
            ActionUIModel.shared.logger.log("Not opening \(url.absoluteString) from element \(viewID) of window \(windowUUID): the trust policy refuses it", .warning)
            return false
        }
        return true
    }

    // Applies modifiers to a view, using a ViewModel for dynamic updates
    // Design decision: Uses the current properties in model to support dynamic property changes (e.g., disabled) via setProperty, ensuring SwiftUI refreshes
    // Applies baseline View modifiers first, then view-specific modifiers, per the guide's modifier separation principle
    func applyViewModifiers(to view: any SwiftUI.View, properties: [String: Any], element: any ActionUIElementBase, model: ViewModel, windowUUID: String) -> AnyView {
        
        var modifiedView = view
        // First apply specialized view modifications if available (View.applyModifiers can erase specific view type)
        if let constructionType = renderers[element.type] {
            modifiedView = constructionType.applyModifiers(modifiedView, element, windowUUID, properties, logger)
        } else {
            logger.log("No modifier registration found for element ID \(element.id) of type '\(element.type)', applying base modifiers only", .warning)
        }
        
        // Apply base View modifications dynamically
        // Design decision: Delegates baseline modifiers (e.g., padding, disabled, hidden) to View.applyModifiers to centralize shared logic
        let baseProperties = baseModifierProperties(properties, forElementType: element.type)
        modifiedView = View.applyBaseModifiers(modifiedView, element, windowUUID, baseProperties, logger, model: model)
        // The base actions that fire without a click, judged by the element's view model.
        modifiedView = View.applyActionModifiers(modifiedView, element: element, model: model, windowUUID: windowUUID, properties: baseProperties)

        // Whole-container tap (Helpers/ContainerAction+SwiftUI.swift): a VStack/HStack/ZStack
        // carrying an actionID becomes ONE tap target. Applied here, last, because the target
        // has to cover the container's FINAL box - the frame, padding and background that
        // View.applyModifiers just added. Applied inside buildView instead, the shape sizes to
        // the stack's intrinsic content, and a padded full-width tinted row is dead everywhere
        // its children do not happen to draw. A no-op for every other element type, and for a
        // tappable container that declares no actionID.
        modifiedView = ContainerAction.apply(
            modifiedView, element: element, model: model, windowUUID: windowUUID, properties: properties
        )

        // Less-trusted content opens only the addresses the trust policy allows: Link and links in
        // Markdown text open through the openURL action, which its elements get here (and the
        // rows of a template inherit from their container). Trusted content keeps the system's.
        if model.origin?.trust == .lessTrusted {
            modifiedView = AnyView(modifiedView).modifier(LessTrustedLinks(windowUUID: windowUUID, viewID: element.id))
        }

        // Inside a ScrollViewReader, the element's id is the identity the reader scrolls to
        // (Views/ScrollViewReader+SwiftUI.swift); outermost, so it names the whole element.
        return AnyView(AnyView(modifiedView).modifier(ScrollTargetIdentity(id: element.id)))
    }
}
