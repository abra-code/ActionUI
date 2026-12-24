// What the chat uses of RichText, from the copies that ActionUI has already, so that a page loads RichText once. ChatView has
// its own version of this file, with the same names, for the copies in its repository.

export { parseMarkdown } from "../../../src/Helpers/Markdown/RichText/RichTextMarkdownParser.js";
export { renderDocument } from "../../../src/Helpers/Markdown/RichText/RichTextDOMRenderer.js";
export { createImageMaker } from "../../../src/Helpers/Markdown/RichText/RichTextImages.js";
export { allowedLink, allowsImage, isRemoteImage, RichTextRemoteImages } from "../../../src/Helpers/Markdown/RichText/RichTextURLPolicy.js";
export { defaultSearchOptions, isValidQuery, matches, ranges } from "../../../src/Helpers/Markdown/RichText/RichTextSearch.js";
export { plainText } from "../../../src/Helpers/Markdown/RichText/RichTextPlainText.js";
export { CURRENT_HIGHLIGHT, documentText, MATCH_HIGHLIGHT, rangeEndpoints } from "../../../src/Helpers/Markdown/RichText/RichTextFindHighlighter.js";
export { attachFindKeys, RichTextFindBar } from "../../../src/Helpers/Markdown/RichText/RichTextFindBar.js";
