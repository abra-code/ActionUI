// Sources/Markdown/MarkdownText.swift
/*
 Markdown as SwiftUI's Text shows it, for Text on Linux and Windows. The source is parsed with
 RichText's parser (copied into Markdown/RichText by Scripts/sync-richtext-markdown.sh), which follows Apple's parser
 (cmark-gfm, behind AttributedString(markdown:)) for common input. The document becomes an
 AttributedString with the same characters Apple's has. The GtkLabel draws it from Pango markup
 (ActionUIAdwaita/Sources/Markdown/MarkdownText+Pango.swift), WinUI's TextBlock from its runs
 (ActionUIWinUI/Sources/Elements/Text+WinUI.swift).

 - Inline styles only, as SwiftUI's Text draws: bold, italic, strikethrough, code (monospaced) and
   links, autolinks included. Blocks run together with no separator, as in Apple's
   AttributedString(markdown:): a soft line break is a space, a hard one a new line, a code block
   keeps its text and ends in a new line, a thematic break is U+2E3B, an image shows its alt text.
 - The text of a link has no styles of its own (a bold word in a link is drawn plain), as in
   AttributedString(markdown:) on Apple; a style around the link stays.
 - FoundationEssentials has the link attribute but not Apple's inlinePresentationIntent, so the
   styles are an attribute of ActionUI's own (MarkdownStyleAttribute).
*/

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// The inline styles of markdown text.
struct MarkdownStyle: OptionSet, Hashable, Sendable {
    let rawValue: Int

    static let bold = MarkdownStyle(rawValue: 1 << 0)
    static let italic = MarkdownStyle(rawValue: 1 << 1)
    static let strikethrough = MarkdownStyle(rawValue: 1 << 2)
    static let code = MarkdownStyle(rawValue: 1 << 3)
}

/// The attribute that carries a run's MarkdownStyle.
enum MarkdownStyleAttribute: AttributedStringKey {
    typealias Value = MarkdownStyle
    static let name = "ActionUI.markdownStyle"
}

enum MarkdownText {
    /// Whether a run of `attributed` has a markdown style or a link: when not, a renderer shows its
    /// characters as plain text.
    static func hasStylesOrLinks(_ attributed: AttributedString) -> Bool {
        attributed.runs.contains { $0.link != nil || !($0[MarkdownStyleAttribute.self] ?? []).isEmpty }
    }

    /// The markdown as the AttributedString SwiftUI's Text shows.
    static func attributedString(markdown: String) -> AttributedString {
        var result = AttributedString()
        append(RichTextMarkdownParser.parse(markdown), to: &result)
        return result
    }

    private static func append(_ blocks: [RichTextBlock], to result: inout AttributedString) {
        for block in blocks {
            switch block {
            case .heading(_, let inlines), .paragraph(let inlines):
                append(inlines, style: [], link: nil, to: &result)
            case .codeBlock(_, let code):
                result.append(AttributedString(code.hasSuffix("\n") ? code : code + "\n"))
            case .blockQuote(let children):
                append(children, to: &result)
            case .list(_, _, _, let items):
                for item in items {
                    append(item, to: &result)
                }
            case .thematicBreak:
                result.append(AttributedString("\u{2E3B}"))
            case .table(let headers, _, let rows):
                for cell in headers {
                    append(cell, style: [], link: nil, to: &result)
                }
                for row in rows {
                    for cell in row {
                        append(cell, style: [], link: nil, to: &result)
                    }
                }
            }
        }
    }

    private static func append(_ inlines: [RichTextInline], style: MarkdownStyle, link: URL?, inLink: Bool = false,
                               to result: inout AttributedString) {
        // Inside a link, the Apple parser drops the styles of the link text (a bold word in a link is drawn plain); a
        // style around the link stays. (Measured: AttributedString(markdown:) and Text on macOS 27 and iOS 27.2, also
        // for a URL it refuses.)
        func adding(_ added: MarkdownStyle) -> MarkdownStyle { inLink ? style : style.union(added) }
        func run(_ text: String, _ style: MarkdownStyle) {
            var piece = AttributedString(text)
            if !style.isEmpty {
                piece[MarkdownStyleAttribute.self] = style
            }
            piece.link = link
            result.append(piece)
        }
        for inline in inlines {
            switch inline {
            case .text(let text):
                run(text, style)
            case .emphasis(let children):
                append(children, style: adding(.italic), link: link, inLink: inLink, to: &result)
            case .strong(let children):
                append(children, style: adding(.bold), link: link, inLink: inLink, to: &result)
            case .strikethrough(let children):
                append(children, style: adding(.strikethrough), link: link, inLink: inLink, to: &result)
            case .code(let code):
                run(code, adding(.code))
            case .link(let text, let url):
                append(text, style: style, link: URL(string: url) ?? link, inLink: true, to: &result)
            case .image(let alt, _):
                run(alt, style)
            case .lineBreak:
                run("\n", style)
            }
        }
    }
}
