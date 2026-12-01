// Sources/Markdown/MarkdownText+Pango.swift
/*
 Markdown text (ActionUIRendererShared/Sources/Markdown/MarkdownText.swift) as the Pango markup a
 GtkLabel draws: bold, italic, strikethrough, code (<tt>) and links (GtkLabel's <a href>).
*/

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

extension MarkdownText {
    /// Pango markup for the GtkLabel, with GtkLabel's <a href> for links; nil when no run has a
    /// style or a link, so the label shows the plain text.
    static func pangoMarkup(_ attributed: AttributedString) -> String? {
        let runs = attributed.runs
        guard hasStylesOrLinks(attributed) else {
            return nil
        }
        var markup = ""
        var openLink: URL?
        for run in runs {
            if run.link != openLink {
                if openLink != nil {
                    markup += "</a>"
                }
                if let link = run.link {
                    markup += "<a href=\"" + escaped(link.absoluteString) + "\">"
                }
                openLink = run.link
            }
            var text = escaped(String(attributed[run.range].characters))
            let style = run[MarkdownStyleAttribute.self] ?? []
            if style.contains(.code) {
                text = "<tt>" + text + "</tt>"
            }
            if style.contains(.strikethrough) {
                text = "<s>" + text + "</s>"
            }
            if style.contains(.italic) {
                text = "<i>" + text + "</i>"
            }
            if style.contains(.bold) {
                text = "<b>" + text + "</b>"
            }
            markup += text
        }
        if openLink != nil {
            markup += "</a>"
        }
        return markup
    }

    /// The text escaped for markup, as g_markup_escape_text escapes it: the five XML characters,
    /// and the control characters GMarkup takes only as character references.
    static func escaped(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.utf8.count)
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            case "'": result += "&#39;"
            default:
                let value = scalar.value
                if (value >= 0x1 && value <= 0x8) || value == 0xB || value == 0xC || (value >= 0xE && value <= 0x1F)
                    || (value >= 0x7F && value <= 0x84) || (value >= 0x86 && value <= 0x9F) {
                    result += "&#x" + String(value, radix: 16) + ";"
                } else {
                    result.unicodeScalars.append(scalar)
                }
            }
        }
        return result
    }
}
