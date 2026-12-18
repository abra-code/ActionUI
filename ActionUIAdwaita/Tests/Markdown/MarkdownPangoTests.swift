// Tests/Markdown/MarkdownPangoTests.swift
/*
 Tests for the Pango markup a GtkLabel draws markdown text from (MarkdownText+Pango.swift); the
 AttributedString itself is tested in ActionUIRendererShared/Tests/Markdown/MarkdownTextTests.swift.
 No display is needed.
*/

import XCTest
@testable import ActionUI

@MainActor
final class MarkdownPangoTests: XCTestCase {
    func testPangoMarkup() {
        XCTAssertNil(MarkdownText.pangoMarkup(MarkdownText.attributedString(markdown: "just text, a < b")),
                     "no styles: the label shows plain text")
        XCTAssertEqual(MarkdownText.pangoMarkup(MarkdownText.attributedString(markdown: "**a** *b* ~~c~~ `d` <e>")),
                       "<b>a</b> <i>b</i> <s>c</s> <tt>d</tt> &lt;e&gt;")
        XCTAssertEqual(MarkdownText.pangoMarkup(MarkdownText.attributedString(markdown: "[go **now**](https://e.com/?a=1&b='2') x")),
                       "<a href=\"https://e.com/?a=1&amp;b=&#39;2&#39;\">go now</a> x",
                       "one <a> around the text of a link, its URL escaped; the bold word in it is drawn plain, as on Apple")
    }

    func testEscapingFollowsGMarkup() {
        XCTAssertEqual(MarkdownText.escaped("a&b<c>d\"e'f\u{1}g\u{7F}h\u{85}i\u{9F}j\tk"),
                       "a&amp;b&lt;c&gt;d&quot;e&#39;f&#x1;g&#x7f;h\u{85}i&#x9f;j\tk")
    }
}
