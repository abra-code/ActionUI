// Text.js — Text element.
// Web analog of ActionUI/Views/Text.swift (PoC subset).
//
// Properties: text (String, defaults to ""), markdown (String, takes precedence
// over text). Markdown is drawn as Text in SwiftUI draws it (Helpers/Markdown/MarkdownText.js):
// inline styles and links, the blocks run together.
// Observable value: the displayed string (get/setElementValue round-trips); for markdown the
// text it shows, as the characters of the AttributedString of Apple. A string set later is plain text,
// as on Apple (Text.swift: a String value is shown verbatim).

import { register } from "../Common/ActionUIRegistry.js";
import { appendMarkdownRuns, markdownRuns } from "../Helpers/Markdown/MarkdownText.js";
import { linkDestination, wireLink } from "./Link.js";

// Markdown wins over text (matching Text.swift).
function displayString(properties) {
    return (typeof properties.markdown === "string")
        ? markdownRuns(properties.markdown, isLink).map((run) => run.text).join("")
        : (properties.text ?? "");
}

// The string a markdown Text shows, left by buildView for initialValue, which the registry calls right after it for
// the same element: the markdown is parsed once per build.
const shownMarkdown = new WeakMap();

// A link URL makes a link where URL(string:) on Apple reads it, as for a Link.
function isLink(url) {
    return linkDestination(url) !== "none";
}

register("Text", {
    valueType: "string",

    // Mirrors Text.swift validateProperties (warning text included verbatim).
    validateProperties: (properties, logger) => {
        const validated = { ...properties };
        if (validated.markdown !== undefined && typeof validated.markdown !== "string") {
            logger.log("Text markdown must be a String; ignoring", "warning");
            delete validated.markdown;
        }
        if (validated.text !== undefined && validated.markdown !== undefined) {
            logger.log("Text has both text and markdown; markdown takes precedence", "warning");
        }
        return validated;
    },

    initialValue: (element, properties) => {
        const shown = shownMarkdown.get(element);
        shownMarkdown.delete(element);
        return shown ?? displayString(properties);
    },

    buildView: (element, properties, ctx) => {
        const node = document.createElement("span");
        node.className = "aui-text";
        if (typeof properties.markdown === "string") {
            // Each link opens as a Link opens (Link.js wireLink): the trust policy, a disabled view around it.
            const runs = markdownRuns(properties.markdown, isLink);
            appendMarkdownRuns(node, runs, (url) => {
                const link = document.createElement("a");
                link.className = "aui-link aui-text-link";
                wireLink(link, url, linkDestination(url), ctx);
                return link;
            });
            shownMarkdown.set(element, runs.map((run) => run.text).join(""));
        } else {
            node.textContent = displayString(properties);
        }
        if (element.id > 0) {
            ctx.model.bind(element.id, {
                getValue: () => node.textContent,
                setValue: (value) => { node.textContent = String(value); },
            });
        }
        return node;
    },
});
