// Add-ons/ActionUIQuickLook/Sources/QuickLook+Adwaita.swift
/*
 The QuickLook element on Linux, the counterpart of QuickLook.swift: the same JSON (the sample and the properties are in
 QuickLook.swift). Linux has no Quick Look that a program can put in its window, so the element shows a file with
 ActionUI's own elements (QuickLookContent), and a file that none of them shows by its icon, name, kind and size, with a
 button that opens it in its own app. Where the desktop has a previewer (DesktopPreviewer), a second button shows the file in
 that one's window.

 As on Apple: the value is the path (or a file: address), else "filePath"; the same source is not loaded again;
 valueChangeActionID fires after each new one; and the trust policy is asked about the file first. "previewStyle" is macOS
 only. "showsChrome" shows a header with the name and "Open".
*/

#if os(Linux)

import ActionUI
import CAdwaita
import FoundationEssentials

struct QuickLook: ActionUIAdwaitaElement {
    static var valueType: Any.Type { String.self }
    static var initialValue: (ViewModel) -> Any? { { model in (model.value as? String) ?? "" } }
    static var initialStates: (ViewModel) -> [String: Any] { { model in model.states } }
    static var parseStringValue: ((String, String?, any ActionUILogger) -> Any?)? { nil }
    static var serializeValueToString: ((Any, String?, any ActionUILogger) -> String?)? { nil }
    static var insertableContainers: [String: ContainerShape]? { nil }

    static func makeWidget(_ node: RenderNode) -> OpaquePointer {
        let view = QuickLookView()
        node.state = view
        return OpaquePointer(view.widget)
    }

    static func update(_ widget: OpaquePointer, _ node: RenderNode) {
        guard let view = node.state as? QuickLookView else { return }
        let properties = node.properties
        let source = named(node.model.value) ?? named(properties["filePath"])
        view.showsHeader(ActionUIQuickLook.offersHeader && properties["showsChrome"] as? Bool ?? false)
        guard source != view.source else { return }
        view.source = source
        show(source.flatMap(path), in: view, node)
        if let actionID = properties["valueChangeActionID"] as? String {
            // After this update, which fires no action itself.
            Task { @MainActor [weak node] in
                guard let node else { return }
                ActionUIModel.shared.actionHandler(actionID, windowUUID: node.windowUUID, viewID: node.element.id, viewPartID: 0,
                                                   model: node.model)
            }
        }
    }

    /// Tests replace it.
    static var webViewNeeds: () -> String? = { RenderNode.webViewNeeds }

    private static func named(_ value: Any?) -> String? {
        (value as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The path that a source names; nil for the address of something that is no local file.
    static func path(_ source: String) -> String? {
        guard source.lowercased().hasPrefix("file:") else {
            return URL(fileURLWithPath: source).path
        }
        guard let url = URL(string: source), url.isFileURL, ["", "localhost"].contains(url.host ?? ""), !url.path.isEmpty else {
            return nil
        }
        return url.path
    }

    private static func show(_ path: String?, in view: QuickLookView, _ node: RenderNode) {
        // Asked once for each file, as each question may log a refusal.
        let readable = path.flatMap { node.readsLocalFile($0) ? $0 : nil }
        let preview = readable.flatMap(QuickLookContent.preview)
        // Without WebKitGTK a page or a PDF is a file like any other, with what is missing named.
        let lacks = preview.map(QuickLookContent.isInWebView) == true ? webViewNeeds() : nil
        var content: QuickLookContent?
        if let readable, let preview, lacks == nil {
            content = QuickLookContent(preview, path: readable, showsMarkdown: ActionUIRegistry.shared.isRegistered("RichText"))
        }
        do {
            try node.showContent(content?.description, rows: content?.rows, file: content?.file, in: view.content)
        } catch {
            ActionUIModel.shared.logger.log("QuickLook: no content for \(path ?? ""): \(error)", .error)
            content = nil
        }
        view.showsContent(content != nil)
        let name = path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? view.source
        // A source that may not be read looks as one that is not there.
        let information = content == nil ? FileInformation(path: readable) : nil
        let file = content != nil || information != nil ? readable : nil
        // Opening is a link to the file, so the content must be allowed that link.
        let mayOpen = file.map { node.allowsLoggingOnce(.openLink(URL(fileURLWithPath: $0)), what: "offering to open a file in its app") } ?? false
        view.showName(name, file: file, mayOpen: mayOpen)
        view.showInformation(information, name: content == nil ? name : nil, note: lacks)
        // For a regular file, but not for a page, which would get the network there.
        if let information, let preview, preview != .web, DesktopPreviewer.shows(contentType: information.type) {
            view.offersPreviewer(DesktopPreviewer.isInstalled())
        } else {
            view.offersPreviewer(false)
        }
    }
}

/// What the desktop knows about a file without reading it.
struct FileInformation {
    /// The desktop's name for the type (a MIME type).
    let type: String
    let kind: String
    let size: String?
    let icon: OwnedIcon?

    /// Holds the icon's reference.
    final class OwnedIcon {
        let icon: OpaquePointer
        init(_ icon: OpaquePointer) {
            self.icon = icon
            g_object_ref(UnsafeMutableRawPointer(icon))
        }
        deinit { g_object_unref(UnsafeMutableRawPointer(icon)) }
    }

    /// Nil when there is nothing at `path`.
    init?(path: String?) {
        guard let path, let file = g_file_new_for_path(path) else { return nil }
        defer { g_object_unref(UnsafeMutableRawPointer(file)) }
        guard let information = g_file_query_info(file, "standard::type,standard::size,standard::content-type,standard::icon",
                                                  GFileQueryInfoFlags(rawValue: 0), nil, nil) else { return nil }
        defer { g_object_unref(UnsafeMutableRawPointer(information)) }
        type = g_file_info_get_content_type(information).map { String(cString: $0) } ?? "application/octet-stream"
        let description = g_content_type_get_description(type)
        kind = description.map { String(cString: $0) } ?? "File"
        g_free(description)
        if g_file_info_get_file_type(information) == G_FILE_TYPE_REGULAR, let text = g_format_size(guint64(max(g_file_info_get_size(information), 0))) {
            size = String(cString: text)
            g_free(text)
        } else {
            size = nil
        }
        icon = g_file_info_get_icon(information).map { OwnedIcon($0) }
    }
}

/// The element's widgets: the header, and under it the content or the information about the file.
@MainActor
final class QuickLookView {
    typealias Widget = UnsafeMutablePointer<GtkWidget>

    let widget: Widget
    let content = RenderNode.makeContentWidget()
    let header: Widget
    let title: Widget
    let headerButton: Widget
    let information: Widget
    let icon: Widget
    let name: Widget
    let detail: Widget
    let note: Widget
    let button: Widget
    let previewerButton: Widget
    private let buttons: Widget
    private let separator: Widget

    /// What was applied last.
    var source: String?
    /// The file that the buttons open and show.
    private var file: String?
    /// Whether the content may open the file.
    private var mayOpen = false
    private var opens: Bool { file != nil && mayOpen && ActionUIQuickLook.offersOpen }
    private var headerIsShown = false

    /// Opens a file in the app that the user has for it, as ActionUI opens a link (LinkOpener): the app does not get the
    /// remote server's address and token from the host's environment. Tests replace it.
    static var open: (String, Widget) -> Void = { path, widget in
        guard let file = g_file_new_for_path(path) else { return }
        defer { g_object_unref(UnsafeMutableRawPointer(file)) }
        guard let uri = g_file_get_uri(file) else { return }
        defer { g_free(uri) }
        LinkOpener.open(String(cString: uri), from: widget)
    }

    init() {
        widget = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0)
        gtk_widget_set_hexpand(widget, 1)
        gtk_widget_set_vexpand(widget, 1)

        header = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 12)
        for (edge, size) in [(gtk_widget_set_margin_start, 10), (gtk_widget_set_margin_end, 10),
                             (gtk_widget_set_margin_top, 6), (gtk_widget_set_margin_bottom, 6)] as [(@MainActor (Widget?, gint) -> Void, gint)] {
            edge(header, size)
        }
        title = gtk_label_new("No file")
        gtk_widget_add_css_class(title, "heading")
        gtk_label_set_ellipsize(OpaquePointer(title), PANGO_ELLIPSIZE_MIDDLE)
        gtk_label_set_xalign(OpaquePointer(title), 0)
        gtk_widget_set_hexpand(title, 1)
        headerButton = gtk_button_new_with_label("Open")
        gtk_widget_add_css_class(headerButton, "flat")
        gtk_widget_set_tooltip_text(headerButton, "Open in default app")
        gtk_widget_set_visible(headerButton, 0)
        separator = gtk_separator_new(GTK_ORIENTATION_HORIZONTAL)
        Self.append([title, headerButton], to: header)

        information = gtk_box_new(GTK_ORIENTATION_VERTICAL, 6)
        gtk_widget_set_valign(information, GTK_ALIGN_CENTER)
        gtk_widget_set_vexpand(information, 1)
        icon = gtk_image_new()
        gtk_image_set_pixel_size(OpaquePointer(icon), 96)
        name = gtk_label_new(nil)
        gtk_widget_add_css_class(name, "heading")
        detail = gtk_label_new(nil)
        gtk_widget_add_css_class(detail, "dim-label")
        note = gtk_label_new(nil)
        gtk_widget_add_css_class(note, "dim-label")
        for label in [name, detail, note] {
            gtk_label_set_wrap(OpaquePointer(label), 1)
            gtk_label_set_wrap_mode(OpaquePointer(label), PANGO_WRAP_WORD_CHAR)
            gtk_label_set_justify(OpaquePointer(label), GTK_JUSTIFY_CENTER)
        }
        previewerButton = gtk_button_new_with_label("Preview")
        gtk_widget_set_tooltip_text(previewerButton, "Show in the desktop's previewer")
        gtk_widget_set_visible(previewerButton, 0)
        button = gtk_button_new_with_label("Open")
        buttons = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8)
        gtk_widget_set_halign(buttons, GTK_ALIGN_CENTER)
        gtk_widget_set_margin_top(buttons, 6)
        Self.append([previewerButton, button], to: buttons)
        Self.append([icon, name, detail, buttons, note], to: information)

        Self.append([header, separator, Widget(content), information], to: widget)
        for hidden in [header, separator, information] {
            gtk_widget_set_visible(hidden, 0)
        }
        let actions: [(Widget, @MainActor (QuickLookView) -> Void)] = [(headerButton, { $0.openFile() }), (button, { $0.openFile() }),
                                                                       (previewerButton, { $0.showInPreviewer() })]
        for (each, action) in actions {
            // The buttons go with this view's widgets, and the box holds the view weakly.
            let box = Unmanaged.passRetained(ButtonAction(self, action)).toOpaque()
            let clicked: @convention(c) (UnsafeMutableRawPointer?, gpointer?) -> Void = { _, data in
                MainActor.assumeIsolated {
                    data.map { Unmanaged<ButtonAction>.fromOpaque($0).takeUnretainedValue() }?.run()
                }
            }
            g_signal_connect_data(UnsafeMutableRawPointer(each), "clicked", unsafeBitCast(clicked, to: GCallback.self), box,
                                  { data, _ in data.map { Unmanaged<ButtonAction>.fromOpaque($0).release() } }, GConnectFlags(rawValue: 0))
        }
    }

    private final class ButtonAction {
        private weak var view: QuickLookView?
        private let action: @MainActor (QuickLookView) -> Void

        init(_ view: QuickLookView, _ action: @escaping @MainActor (QuickLookView) -> Void) {
            self.view = view
            self.action = action
        }

        @MainActor
        func run() {
            view.map(action)
        }
    }

    private static func append(_ children: [Widget], to box: Widget) {
        for child in children {
            gtk_box_append(UnsafeMutableRawPointer(box).assumingMemoryBound(to: GtkBox.self), child)
        }
    }

    private func openFile() {
        if let file {
            Self.open(file, widget)
        }
    }

    private func showInPreviewer() {
        guard let file else { return }
        DesktopPreviewer.show(file) { [weak self] reason in
            ActionUIModel.shared.logger.log("QuickLook: the desktop's previewer did not show \(file): \(reason)", .warning)
            guard let self, self.file == file, gtk_widget_get_visible(self.previewerButton) != 0 else { return }
            self.showNote("The desktop's previewer cannot show this file. For an Office or RTF document it needs LibreOffice.")
        }
    }

    /// Whether the information about the file has the button for the desktop's previewer.
    func offersPreviewer(_ offers: Bool) {
        gtk_widget_set_visible(previewerButton, offers ? 1 : 0)
    }

    /// The header's name, and the file for the buttons; `mayOpen`: whether the content may open it in its app.
    func showName(_ name: String?, file: String?, mayOpen: Bool) {
        self.file = file
        self.mayOpen = mayOpen
        gtk_label_set_text(OpaquePointer(title), name ?? "No file")
        gtk_widget_set_visible(headerButton, opens ? 1 : 0)
        showButton()
    }

    /// The header, whose button is the one to open the file then.
    func showsHeader(_ shows: Bool) {
        headerIsShown = shows
        showButton()
        gtk_widget_set_visible(header, shows ? 1 : 0)
        gtk_widget_set_visible(separator, shows ? 1 : 0)
    }

    private func showButton() {
        gtk_widget_set_visible(button, opens && !headerIsShown ? 1 : 0)
    }

    func showsContent(_ shows: Bool) {
        gtk_widget_set_visible(Widget(content), shows ? 1 : 0)
    }

    private func showNote(_ text: String?) {
        gtk_label_set_text(OpaquePointer(note), text ?? "")
        gtk_widget_set_visible(note, text == nil ? 0 : 1)
    }

    /// Shows what is known about the file `text`, or that it cannot be read; without a name nothing. `note`: why there is no
    /// preview, when the user can change that.
    func showInformation(_ file: FileInformation?, name text: String?, note: String?) {
        gtk_widget_set_visible(information, text == nil ? 0 : 1)
        guard let text else {
            return
        }
        gtk_label_set_text(OpaquePointer(name), file == nil ? "Cannot read \(text)" : text)
        gtk_label_set_text(OpaquePointer(detail), [file?.kind, file?.size].compactMap { $0 }.joined(separator: " - "))
        gtk_widget_set_visible(detail, file == nil ? 0 : 1)
        showNote(note)
        gtk_widget_set_visible(icon, file?.icon == nil ? 0 : 1)
        if let icon = file?.icon?.icon {
            gtk_image_set_from_gicon(OpaquePointer(self.icon), icon)
        }
    }
}

#endif
