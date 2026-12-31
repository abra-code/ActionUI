// Add-ons/ActionUIRichText/Sources/RichText+WinUI.swift
/*
 The RichText element on Windows, the counterpart of RichText.swift and RichText+Adwaita.swift: the same JSON (the
 sample and the properties are in RichText.swift) over RichTextWinUIView (RichTextWinUI/), which draws the document
 with WinUI. The element parses the Markdown, asks the trust policy about its local images and the links it opens, and
 follows states["search"].
*/

#if os(Windows)

import ActionUI
import CWinUI
import FoundationEssentials
import RichText
import RichTextWinUI

/// What an element instance keeps (RenderNode.state): the view, and what the element last gave it.
@MainActor
private final class RichTextElementState {
    struct Shown: Equatable {
        var markdown: String
        var baseURL: URL?
        var theme: RichTextTheme
    }

    let view: RichTextWinUIView
    private var shown: Shown?
    /// The last states["search"] applied, so a states change that delivers it again does not open a bar the reader
    /// closed; and the last value refused, so a host's mistake is said once.
    private var lastAppliedSearch: String?
    private var lastRejectedSearch: String?
    /// Delivers each change of the states, so "" and then a term in one go still count as two.
    var statesObservation: ActionUIObservation?

    init(view: RichTextWinUIView) {
        self.view = view
    }

    /// Shows `markdown` (its relative image paths resolved against `baseURL`, its local images as the node's
    /// content may read them) in `theme`; the same as shown changes nothing.
    func show(markdown: String, baseURL: URL?, theme: RichTextTheme, node: RenderNode) {
        let wanted = Shown(markdown: markdown, baseURL: baseURL, theme: theme)
        guard wanted != shown else { return }
        shown = wanted
        // The trust policy judges the file a file: image's URL names as Windows opens it (a host is a share).
        view.show(RichTextView.document(markdown: markdown, baseURL: baseURL, readsURL: { node.readsFileURL($0) }), theme: theme)
    }

    /// Applies a value of states["search"], as the GTK element does.
    func applySearch(_ value: Any?) {
        // nil: the key was never set - no opinion.
        guard let value else { return }
        guard let query = value as? String else {
            let description = String(describing: value)
            if description != lastRejectedSearch {
                lastRejectedSearch = description
                ActionUIModel.shared.logger.log("RichText search state must be a String; ignoring", .warning)
            }
            return
        }
        guard query != lastAppliedSearch else { return }
        lastAppliedSearch = query
        view.search(query)
    }
}

struct RichTextView: ActionUIWinUIElement {
    // The element's runtime value is the Markdown source string.
    static var valueType: Any.Type { String.self }

    // "" (not nil) when no value is set yet, so the String valueType has an initial value; an empty string means
    // "no runtime source", and update then falls back to the "markdown" property.
    static var initialValue: (ViewModel) -> Any? { { model in (model.value as? String) ?? "" } }

    // Seeded as an empty String, as on Apple and Linux: a state key's first write fixes its type, and these terms are
    // typed by people.
    static var initialStates: (ViewModel) -> [String: Any] {
        { model in
            var states = model.states
            if states["search"] == nil {
                states["search"] = ""
            }
            return states
        }
    }

    static var parseStringValue: ((String, String?, any ActionUILogger) -> Any?)? { nil }
    static var serializeValueToString: ((Any, String?, any ActionUILogger) -> String?)? { nil }
    static var insertableContainers: [String: ContainerShape]? { nil }

    static func makeView(_ node: RenderNode) -> OpaquePointer? {
        let made = RichTextWinUIView { message, level in
            ActionUIModel.shared.logger.log(message, level == .error ? .error : .warning)
        }
        guard let made else { return nil }
        // The content may open the link, or not (RenderNode.openLink).
        made.openLink = { [weak node] url in
            node?.openLink(url)
        }
        node.state = RichTextElementState(view: made)
        // The node takes over a reference of its own; the view keeps its own.
        return actionUIWinUIRetain(made.object)
    }

    /// The RichTextBlock, not the panel around it and its decorations: accessibility tools see the text.
    static func accessibleObject(_ view: OpaquePointer, _ node: RenderNode) -> OpaquePointer? {
        (node.state as? RichTextElementState)?.view.accessibleObject
    }

    static func update(_ view: OpaquePointer, _ node: RenderNode) {
        guard let state = node.state as? RichTextElementState else { return }
        let properties = node.properties
        // The runtime value wins, else the "markdown" property.
        let runtime = (node.model.value as? String).flatMap { $0.isEmpty ? nil : $0 }
        let markdown = runtime ?? (properties["markdown"] as? String) ?? ""
        // The base path is asked whether it is a folder only if the content may read it (RichText+LocalImages.swift).
        let baseURL = markdownBaseURL(properties["baseURL"], mayProbe: { node.readsLocalFile($0) })
        // Before the text, which a change builds again.
        state.view.setInert(node.isDisabled || node.isHidden)
        // Before the text: a rebuild starts its images with the policy (RichTextView+RemoteImages.swift).
        state.view.setRemoteImageRule(remoteImageRule(properties["remoteImages"]), key: remoteImageRuleKey(properties["remoteImages"]))
        state.view.setRemoteImages(effectiveRemoteImagesPolicy(properties["remoteImages"]))
        state.show(markdown: markdown, baseURL: baseURL, theme: theme(properties), node: node)
        // Before the search: a term shows the bar when it is on.
        state.view.setShowsBar(properties["showFindBar"] as? Bool ?? false)
        // After the text, which the search reads. In the first update, not makeView: it delivers the current states at
        // once. Not by reading the states here: updates coalesce, and a host's "" and then the same term must reach the
        // element as two changes (to open again a bar the reader closed).
        if state.statesObservation == nil {
            state.statesObservation = node.model.observeStates { [weak state] states in
                state?.applySearch(states["search"])
            }
        }
    }

    /// "fill" (the default) takes the width it is offered; "hug" takes its text's, wrapping only at what it is offered.
    static func expansion(_ node: RenderNode) -> ActionUIExpansion {
        node.properties["widthBehavior"] as? String == "hug" ? [] : .horizontal
    }

    /// Its text wraps, so a stack can make it narrower, as a Text.
    static func compression(_ node: RenderNode) -> ActionUIExpansion {
        .horizontal
    }

    // Starts from the package's default theme, overriding what the JSON gives (as on Linux).
    private static func theme(_ properties: [String: Any]) -> RichTextTheme {
        var theme = RichTextTheme.default
        switch properties["baseFontSize"] {
        case let size as any BinaryFloatingPoint: theme.baseFontSize = RichTextLength(Double(size))
        case let size as Int: theme.baseFontSize = RichTextLength(size)
        default: break
        }
        if let highlighting = properties["syntaxHighlighting"] as? Bool {
            theme.syntaxHighlighting = highlighting
        }
        return theme
    }
}

#endif
