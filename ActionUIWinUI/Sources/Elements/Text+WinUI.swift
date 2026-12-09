// Sources/Elements/Text+WinUI.swift
/*
 Text on WinUI: a TextBlock showing the value (a String or an AttributedString set at run time),
 else the markdown property's text, else the text property, as on Apple and Linux. It wraps as
 SwiftUI's Text does, at word boundaries and inside a word that does not fit, when offered less
 width than one line needs (in a VStack narrower than the line, or in a row that cannot give it its
 one line: StackLayout).

 The font and foregroundStyle, its own or inherited, are drawn as TextAppearance describes (WinUI's
 type ramp, the theme's text colors).

 multilineTextAlignment, its own or inherited, lines up the wrapped lines (leading, center, trailing),
 as on Apple and Linux. The TextBlock is as wide as its widest line, as SwiftUI's Text box is, so its
 parent places the box and the alignment places the lines in it.

 textSelection, its own or inherited, lets the user select the text with the pointer and copy it
 (WinUI's selectable TextBlock, its context menu's Copy and Ctrl+C), as on Apple and Linux. It is no
 tab stop and takes no first focus, as SwiftUI's selectable Text; a click on it takes the keyboard
 focus (for Ctrl+C). WinUI's selection takes the pointer's press and tap: a popover a selectable
 Text shows on a tap does not open from a click on its text, and a List row is not selected by a
 click on a selectable Text in it (its padding still selects it); how macOS handles both is not
 measured yet.

 Markdown (the markdown property, or a value set from a markdown string) shows as SwiftUI's Text shows
 it, with the parser Linux uses (ActionUIRendererShared/Sources/Markdown/MarkdownText.swift): inline
 styles only, bold, italic, strikethrough, code in the monospaced face, and links, blocks run together.
 A text with a style or a link is the TextBlock's runs, else its plain text. A link is a Hyperlink in
 the theme's link color that opens nothing itself: a click, or Enter on it, asks the trust policy
 (RenderNode.openLink) as Link does, and Linux's Text. A link whose text has several styles
 ("[go **now**](...)") is one Hyperlink, one tab stop, as on Apple and Linux. In a disabled Text the
 links look the same and are no links, as in SwiftUI's disabled Text: WinUI disables only controls,
 and a TextBlock is none.
*/

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import CWinUI

extension Text: ActionUIWinUIRenderer {
    /// A Text wraps, so a row can make it narrower than its one line, as SwiftUI's.
    static func compression(_ node: RenderNode) -> Expansion { .horizontal }

    static func makeView(_ node: RenderNode) throws(WinUIError) -> WinUIObject {
        guard let text = WinUIObject(adopting: actionUIWinUITextBlockCreate()) else {
            throw WinUIError.last("creating a TextBlock")
        }
        guard actionUIWinUITextBlockSetWraps(text.pointer, true) else {
            throw WinUIError.last("making a TextBlock wrap")
        }
        return text
    }

    static func update(_ view: WinUIObject, _ node: RenderNode) {
        node.applyTextAppearance(to: view, what: "a Text")
        let state = node.state as? ShownText ?? ShownText()
        node.state = state
        let alignment: ActionUIWinUITextAlignment
        switch node.textAppearance.multilineAlignment {
        case .center?: alignment = ActionUIWinUITextCenter
        case .trailing?: alignment = ActionUIWinUITextTrailing
        case .leading?, nil: alignment = ActionUIWinUITextLeading
        }
        if alignment != state.alignment {
            if actionUIWinUITextBlockSetAlignment(view.pointer, alignment) {
                state.alignment = alignment
            } else {
                ActionUIModel.shared.logger.log("Text: \(WinUIError.last("aligning a TextBlock's lines"))", .error)
            }
        }
        let selectable = node.textAppearance.textSelection == .enabled
        if selectable != state.selectable {
            if actionUIWinUITextBlockSetSelectable(view.pointer, selectable) {
                state.selectable = selectable
            } else {
                ActionUIModel.shared.logger.log("Text: \(WinUIError.last("making a TextBlock selectable"))", .error)
            }
        }
        // Set only when it changed: a new text changes the TextBlock's size, and WinUI lays its
        // parents out again.
        let attributed = displayedAttributedText(node.model.value, node.properties)
        if MarkdownText.hasStylesOrLinks(attributed) {
            // Set again when the node is disabled, hidden or shown again: then its links are no links.
            if state.runs != attributed || state.linksWereOff != linksAreOff(node) {
                if setRuns(attributed, of: view, node) {
                    state.runs = attributed
                    state.linksWereOff = linksAreOff(node)
                    state.text = nil
                } else {
                    // The TextBlock may hold part of the runs: neither text is remembered, so the next update
                    // sets its text again, whichever it is.
                    state.runs = nil
                    state.text = nil
                    ActionUIModel.shared.logger.log("Text: \(WinUIError.last("setting a TextBlock's runs"))", .error)
                }
            }
        } else {
            let shown = String(attributed.characters)
            if state.text != shown || state.runs != nil {
                // From runs: cleared first, so a plain text equal to the runs' characters still replaces
                // their styles (as Linux resets its label's markup).
                let cleared = state.runs == nil || actionUIWinUITextBlockClearRuns(view.pointer)
                if cleared && actionUIWinUITextBlockSetText(view.pointer, shown) {
                    state.text = shown
                    state.runs = nil
                } else {
                    // Not remembered, so the next update tries again.
                    ActionUIModel.shared.logger.log("Text: \(WinUIError.last("setting a TextBlock's text"))", .error)
                }
            }
        }
    }

    /// Replaces the TextBlock's text with `attributed`'s runs: each in its markdown styles, a run with a
    /// link as a link that opens it when the node's content may (RenderNode.openLink: the trust policy,
    /// as on Linux), a new line in a run as a line break. Runs in a row with one address are one link, as
    /// in Apple's AttributedString, however many styles its text has. A disabled node's links look the
    /// same and are no links, as in SwiftUI's disabled Text. False when a step failed (WinUIError.last).
    private static func setRuns(_ attributed: AttributedString, of view: WinUIObject, _ node: RenderNode) -> Bool {
        guard actionUIWinUITextBlockClearRuns(view.pointer) else { return false }
        // The address of the link the TextBlock ends with, which the next run with that address continues.
        var openLink: URL?
        for run in attributed.runs {
            let text = String(attributed[run.range].characters)
            let style = runStyle(run[MarkdownStyleAttribute.self] ?? [])
            if let link = run.link {
                if linksAreOff(node) {
                    // The theme's link color and underline, as a Hyperlink is drawn.
                    let underline = UInt32(truncatingIfNeeded: ActionUIWinUIRunUnderline.rawValue)
                    guard actionUIWinUITextBlockAddThemeRun(view.pointer, text, style | underline, linkBrush) else {
                        return false
                    }
                } else if link == openLink {
                    guard actionUIWinUITextBlockAddLinkRun(view.pointer, text, style) else {
                        return false
                    }
                } else {
                    let context = Unmanaged.passRetained(TextLinkTarget(url: link.absoluteString, node: node)).toOpaque()
                    guard actionUIWinUITextBlockAddLink(view.pointer, text, style, openTextLink, context, releaseTextLink) else {
                        return false
                    }
                    openLink = link
                }
                continue
            }
            openLink = nil
            // A new line inside a run (a hard break, the end of a code block) is a LineBreak: a Run's text
            // is one line.
            var first = true
            for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                if !first, !actionUIWinUITextBlockAddLineBreak(view.pointer) {
                    return false
                }
                first = false
                if !line.isEmpty, !actionUIWinUITextBlockAddRun(view.pointer, String(line), style) {
                    return false
                }
            }
        }
        return true
    }

    /// Whether the node's links are drawn as plain text: when it is disabled, as SwiftUI's disabled Text,
    /// or hidden. A hidden box is only transparent (ModifierBox), and a Hyperlink is no control, so it
    /// would still take the keyboard focus, unseen, and Enter would open it.
    private static func linksAreOff(_ node: RenderNode) -> Bool {
        node.isDisabled || node.isHidden
    }

    /// The shim's run style flags for markdown's inline styles.
    private static func runStyle(_ style: MarkdownStyle) -> UInt32 {
        var flags: UInt32 = 0
        if style.contains(.bold) { flags |= UInt32(truncatingIfNeeded: ActionUIWinUIRunBold.rawValue) }
        if style.contains(.italic) { flags |= UInt32(truncatingIfNeeded: ActionUIWinUIRunItalic.rawValue) }
        if style.contains(.strikethrough) { flags |= UInt32(truncatingIfNeeded: ActionUIWinUIRunStrikethrough.rawValue) }
        if style.contains(.code) { flags |= UInt32(truncatingIfNeeded: ActionUIWinUIRunMonospace.rawValue) }
        return flags
    }

    /// What a Text with `value` and `properties` shows, as plain text.
    static func displayedText(_ value: Any?, _ properties: [String: Any]) -> String {
        String(displayedAttributedText(value, properties).characters)
    }

    /// What a Text with `value` and `properties` shows: the value, else the markdown (parsed by
    /// ActionUIRendererHooks.markdown), else the text property, as on Linux.
    static func displayedAttributedText(_ value: Any?, _ properties: [String: Any]) -> AttributedString {
        if let attributed = value as? AttributedString {
            return attributed
        }
        if let plain = value as? String {
            return AttributedString(plain)
        }
        let props = Props(properties)
        return props.markdown.map(ActionUIRendererHooks.markdown) ?? AttributedString(props.text)
    }
}

/// The text a Text node's TextBlock shows (nil before the first update).
@MainActor final class ShownText {
    /// The plain text last set; nil when the TextBlock shows runs (or before the first update).
    var text: String?
    /// The styled text last set as runs; nil when the TextBlock shows plain text.
    var runs: AttributedString?
    /// Whether the node was disabled or hidden when the runs were set, which drew its links as no links
    /// (Text.linksAreOff).
    var linksWereOff = false
    /// The line alignment last given to the TextBlock; nil before the first.
    var alignment: ActionUIWinUITextAlignment?
    /// Whether the TextBlock was last made selectable; nil before the first.
    var selectable: Bool?
}

/// A link's context: the address and its node, which it does not keep alive.
@MainActor
private final class TextLinkTarget {
    let url: String
    weak var node: RenderNode?

    init(url: String, node: RenderNode?) {
        self.url = url
        self.node = node
    }
}

/// The theme brush a disabled Text's links are drawn in. It is the color a Hyperlink takes (its
/// HyperlinkForeground resource names it) and the one Paint uses for .link, and it follows the theme
/// of the Text's own section.
private let linkBrush = "AccentTextFillColorPrimaryBrush"

private let openTextLink: ActionUIWinUICallback = { context in
    let target = context.map { Unmanaged<TextLinkTarget>.fromOpaque($0).takeUnretainedValue() }
    MainActor.assumeIsolated {
        guard let target, let node = target.node else { return }
        node.openLink(target.url)
    }
}

private let releaseTextLink: ActionUIWinUICallback = { context in
    guard let context else { return }
    Unmanaged<TextLinkTarget>.fromOpaque(context).release()
}
