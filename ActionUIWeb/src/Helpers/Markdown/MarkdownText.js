// Markdown as Text in SwiftUI shows it, for Text on the web: the port of
// ActionUIRendererShared/Sources/Markdown/MarkdownText.swift (Linux and Windows) and of the Android
// MarkdownText.kt. The source is parsed with the RichText parser (copied into ./RichText by
// Scripts/sync-richtext-markdown.sh), which follows the Apple parser (cmark-gfm, behind
// AttributedString(markdown:)) for common input, so the text has the same characters as Apple's.
//
// - Inline styles only, as Text in SwiftUI draws: bold, italic, strikethrough, code (monospaced) and
//   links, autolinks included. Blocks run together with no separator, as in Apple's
//   AttributedString(markdown:): a soft line break is a space, a hard one a new line, a code block
//   keeps its text and ends in a new line, a thematic break is U+2E3B, an image shows its alt text.
// - The text of a link has no styles of its own, as in the AttributedString of Apple; a style around the link stays.
// - The runs that go to one URL are one link, as they are one link run in the AttributedString of Apple: a
//   link with a bold word in it is a single link to click and for a screen reader to read.

import { RichTextMarkdownParser } from "./RichText/RichTextMarkdownParser.js";

// The markdown as runs of text, each with its style ({ bold, italic, strikethrough, code }) and the
// URL of the link it is in, or null. `isLink(url)` says whether a link URL makes a link (Apple's
// URL(string:) reads it); where it does not, the text stays in the link around it, if any.
export function markdownRuns(markdown, isLink) {
    const runs = [];
    appendBlocks(RichTextMarkdownParser.parse(markdown), runs, isLink);
    return runs;
}

// Fills `node` with the markdown: text, its styles as b, i, s and code elements, and each link as the
// element `makeLink(url)` returns (null: the link text with no link).
export function appendMarkdown(node, markdown, isLink, makeLink) {
    const runs = markdownRuns(markdown, isLink);
    let start = 0;
    while (start < runs.length) {
        const url = runs[start].url;
        let end = start + 1;
        while (end < runs.length && runs[end].url === url) end += 1;
        const parent = (url !== null ? makeLink(url) : null) ?? node;
        for (const run of runs.slice(start, end)) parent.appendChild(styled(run));
        if (parent !== node) node.appendChild(parent);
        start = end;
    }
}

function styled(run) {
    let content = document.createTextNode(run.text);
    for (const [flag, tag] of [["code", "code"], ["strikethrough", "s"], ["italic", "i"], ["bold", "b"]]) {
        if (!run.style[flag]) continue;
        const element = document.createElement(tag);
        element.appendChild(content);
        content = element;
    }
    return content;
}

const PLAIN = Object.freeze({ bold: false, italic: false, strikethrough: false, code: false });

function appendBlocks(blocks, runs, isLink) {
    for (const block of blocks) {
        switch (block.kind) {
            case "Heading":
            case "Paragraph":
                appendInlines(block.inlines, PLAIN, null, runs, isLink);
                break;
            case "CodeBlock":
                runs.push({ text: block.code.endsWith("\n") ? block.code : block.code + "\n", style: PLAIN, url: null });
                break;
            case "BlockQuote":
                appendBlocks(block.blocks, runs, isLink);
                break;
            case "ListBlock":
                for (const item of block.items) appendBlocks(item, runs, isLink);
                break;
            case "ThematicBreak":
                runs.push({ text: "\u2E3B", style: PLAIN, url: null });
                break;
            case "Table":
                for (const cell of block.headers) appendInlines(cell, PLAIN, null, runs, isLink);
                for (const row of block.rows) for (const cell of row) appendInlines(cell, PLAIN, null, runs, isLink);
                break;
        }
    }
}

function appendInlines(inlines, style, url, runs, isLink, inLink = false) {
    const run = (text, runStyle) => {
        if (text.length > 0) runs.push({ text, style: runStyle, url });
    };
    // Inside a link, the Apple parser drops the styles of the link text (a bold word in a link is drawn plain); a style
    // around the link stays. (Measured: AttributedString(markdown:) and Text on macOS 27, also for a URL it refuses.)
    const add = (key) => (inLink ? style : { ...style, [key]: true });
    for (const inline of inlines) {
        switch (inline.kind) {
            case "Text": run(inline.value, style); break;
            case "Emphasis": appendInlines(inline.children, add("italic"), url, runs, isLink, inLink); break;
            case "Strong": appendInlines(inline.children, add("bold"), url, runs, isLink, inLink); break;
            case "Strikethrough": appendInlines(inline.children, add("strikethrough"), url, runs, isLink, inLink); break;
            case "Code": run(inline.value, add("code")); break;
            // A URL that URL(string:) on Apple refuses leaves the text in the link around it, if any.
            case "Link": appendInlines(inline.text, style, isLink(inline.url) ? inline.url : url, runs, isLink, true); break;
            case "Image": run(inline.alt, style); break;
            case "LineBreak": run("\n", style); break;
        }
    }
}
