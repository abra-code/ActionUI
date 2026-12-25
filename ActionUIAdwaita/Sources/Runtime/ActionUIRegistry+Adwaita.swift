// Sources/Runtime/ActionUIRegistry+Adwaita.swift
/*
 The GTK renderer half of ActionUIRegistry (the SwiftUI half is
 ActionUI/Common/ActionUIRegistry+SwiftUI.swift): the renderer table, keyed like the spec table,
 and the placeholder for element types that have no GTK renderer yet.
*/

import CLinkedAddOns

extension ActionUIRegistry {
    // The GTK renderers of the built-in element types; the others render as the placeholder.
    static let builtInAdwaitaRenderers: [String: any ActionUIAdwaitaRenderer.Type] = [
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
        "Group": Group.self,
        "Grid": Grid.self,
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
        "Map": Map.self,
        "List": List.self,
        "LoadableView": LoadableView.self,
        "Menu": Menu.self,
        "NavigationLink": NavigationLink.self,
        "NavigationSplitView": NavigationSplitView.self,
        "NavigationStack": NavigationStack.self,
        "Picker": Picker.self,
        "ProgressView": ProgressView.self,
        "Rectangle": Rectangle.self,
        "RoundedRectangle": RoundedRectangle.self,
        "Section": Section.self,
        "ScrollView": ScrollView.self,
        "ScrollViewReader": ScrollViewReader.self,
        "SecureField": SecureField.self,
        "ShareLink": ShareLink.self,
        "Slider": Slider.self,
        "Stepper": Stepper.self,
        "TabView": TabView.self,
        "Table": Table.self,
        "Spacer": Spacer.self,
        "Text": Text.self,
        "TextEditor": TextEditor.self,
        "TextField": TextField.self,
        "Toggle": Toggle.self,
        "VSplitView": VSplitView.self,
        "VStack": VStack.self,
        "VideoPlayer": VideoPlayer.self,
        "WebView": WebView.self,
        "ZStack": ZStack.self,
    ]

    // Static because an extension cannot add stored instance properties; the registry is a single
    // shared instance.
    private static var adwaitaRenderers: [String: any ActionUIAdwaitaRenderer.Type] = [:]
    private static var typesReportedMissing: Set<String> = []

    internal var renderers: [String: any ActionUIAdwaitaRenderer.Type] {
        get { Self.adwaitaRenderers }
        set { Self.adwaitaRenderers = newValue }
    }

    // The GTK built-ins, after loadBuiltIns has filled `specs`, and the markdown parser for Text and
    // TextEditor (a markdown property, or a value set with the "markdown" content type). Core's other
    // default hooks stay.
    internal func loadRendererBuiltIns() {
        renderers = Self.builtInAdwaitaRenderers
        Self.typesReportedMissing = []
        ActionUIRendererHooks.markdown = MarkdownText.attributedString(markdown:)
        ActionUIRendererHooks.registerLinkedAddOns = actionUIRegisterLinkedAddOns
        // The folder bundled resources are found in (the host's resource folder, else the program's).
        ActionUIRendererHooks.resourceFolders = { AppBundle.folder.map { [$0] } ?? [] }
        // Dates in the user's time zone, which FoundationEssentials alone does not know.
        LocalTime.offset = SystemTimeOffset.seconds(at:)
        let parseMarkdown: (String, String?, any ActionUILogger) -> Any? = { value, contentType, _ in
            contentType == "markdown" ? MarkdownText.attributedString(markdown: value) : nil
        }
        Text.parseStringValue = parseMarkdown
        TextEditor.parseStringValue = parseMarkdown
    }

    /// The renderer for an element type, or the placeholder (logged once per type) when the type
    /// has none on Linux.
    func adwaitaRenderer(forElementType type: String) -> any ActionUIAdwaitaRenderer.Type {
        if let renderer = renderers[type] {
            return renderer
        }
        if Self.typesReportedMissing.insert(type).inserted {
            logger.log("\(type) is not available on Linux yet; showing a placeholder", .warning)
        }
        return PlaceholderRenderer.self
    }
}
