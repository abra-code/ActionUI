// Tests/Markdown/MarkdownTextTests.swift
/*
 Tests for markdown as SwiftUI's Text shows it on Linux and Windows: the characters and inline styles
 of the AttributedString, against what Apple's AttributedString(markdown:) gives on macOS 27 for the
 same source (measured). The Pango markup GTK draws it from is tested in
 ActionUIAdwaita/Tests/Markdown/MarkdownPangoTests.swift. No display is needed.
*/

import XCTest
@testable import ActionUI

@MainActor
final class MarkdownTextTests: XCTestCase {
    private struct Run: Equatable {
        var text: String
        var style: MarkdownStyle = []
        var link: String?
    }

    private func runs(_ markdown: String) -> [Run] {
        let attributed = MarkdownText.attributedString(markdown: markdown)
        return attributed.runs.map { run in
            Run(text: String(attributed[run.range].characters), style: run[MarkdownStyleAttribute.self] ?? [],
                link: run.link?.absoluteString)
        }
    }

    func testBlocksRunTogetherAsInApplesAttributedString() {
        let source = "# Title\nFirst line\nsame paragraph  \nnew line\n\n- one\n- **two**\n\n```\ncode\n```\n---\n> quoted"
        let attributed = MarkdownText.attributedString(markdown: source)
        XCTAssertEqual(String(attributed.characters), "TitleFirst line same paragraph\nnew lineonetwocode\n\u{2E3B}quoted")
    }

    func testInlineStylesAndLinks() {
        XCTAssertEqual(runs("Plain **bold** *italic* ~~gone~~ `code` [link](https://example.com) and snake_case_word"), [
            Run(text: "Plain "), Run(text: "bold", style: .bold), Run(text: " "), Run(text: "italic", style: .italic),
            Run(text: " "), Run(text: "gone", style: .strikethrough), Run(text: " "), Run(text: "code", style: .code),
            Run(text: " "), Run(text: "link", link: "https://example.com"), Run(text: " and snake_case_word"),
        ])
        XCTAssertEqual(runs("***both*** and `**not bold**`"), [
            Run(text: "both", style: [.bold, .italic]), Run(text: " and "), Run(text: "**not bold**", style: .code),
        ])
    }

    func testTheTextOfALinkHasNoStylesOfItsOwn() {
        // AttributedString(markdown:) on macOS 27 drops the styles inside a link, also for a URL it refuses; a style
        // around the link stays.
        for source in ["[x **b** y](https://example.com)", "[x _b_ y](https://example.com)",
                       "[x `b` y](https://example.com)", "[x ~~b~~ y](https://example.com)"] {
            XCTAssertEqual(runs(source), [Run(text: "x b y", link: "https://example.com")], source)
        }
        XCTAssertEqual(runs("A **x [bold link](https://example.com) y** B"), [
            Run(text: "A "), Run(text: "x ", style: .bold), Run(text: "bold link", style: .bold, link: "https://example.com"),
            Run(text: " y", style: .bold), Run(text: " B"),
        ])
    }

    func testABareURLLinks() {
        XCTAssertEqual(runs("a < b & \"c\" 'd' https://example.com/x?a=1&b=2."), [
            Run(text: "a < b & \"c\" 'd' "),
            Run(text: "https://example.com/x?a=1&b=2", link: "https://example.com/x?a=1&b=2"),
            Run(text: "."),
        ])
    }

    func testStylesOrLinksDecideBetweenRunsAndPlainText() {
        XCTAssertFalse(MarkdownText.hasStylesOrLinks(MarkdownText.attributedString(markdown: "just text, a < b")),
                       "no styles: a renderer shows plain text")
        XCTAssertFalse(MarkdownText.hasStylesOrLinks(AttributedString("a plain value")))
        XCTAssertTrue(MarkdownText.hasStylesOrLinks(MarkdownText.attributedString(markdown: "plain and **bold**")))
        XCTAssertTrue(MarkdownText.hasStylesOrLinks(MarkdownText.attributedString(markdown: "see https://example.com")),
                      "an autolink alone counts")
    }
}
