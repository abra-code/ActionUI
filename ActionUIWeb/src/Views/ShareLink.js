// ShareLink.js — ShareLink element.
// Web analog of ActionUI/Views/ShareLink.swift (SwiftUI.ShareLink, the system
// share sheet) and ActionUIAndroid Views/ShareLink.kt (Intent(ACTION_SEND)).
//
// Renders the system share affordance: a Button (the share glyph + "Share...", the
// Button's classes and `buttonStyle`, bordered by default) as macOS draws it (measured on
// macOS 27: the push button "Share..." with the square.and.arrow.up glyph, 92 wide where a
// Button "Share" with the same glyph is 81). At compact width it is also "Share..." (iOS 27.2), and with
// no buttonStyle an accent-colored borderless button. It invokes the Web Share API
// (navigator.share) - the browser's own share sheet, the analog of Apple's share sheet /
// Android's ACTION_SEND chooser.
// A missing/invalid item renders nothing (the Swift/Android EmptyView fallback,
// same warning).
//
// Properties (ShareLink.swift): item (String url), subject (String), message
// (String). subject -> the share title, message -> the share text, item -> url.
//
// Divergences:
//   * navigator.share requires a user gesture (the click satisfies it) and a
//     secure context (https / localhost). When it is unavailable (older browser
//     or insecure origin) the button falls back to copying the item to the
//     clipboard (navigator.clipboard) and logging - a graceful degrade, not a
//     crash. A user-cancelled share (AbortError) is swallowed silently.
//   * setElementProperty can change the item of a ShareLink that has one; an
//     item that is no valid URL then leaves the one before (Apple shows nothing).
//   * item validity is "a non-empty String" (the browser handles the URL);
//     type validation stays verbatim Swift.

import { allows } from "../Common/TrustPolicy.js";
import { ENVIRONMENT_BUTTON_STYLES, ENVIRONMENT_CONTROL_SIZES, register } from "../Common/ActionUIRegistry.js";
import { sfSymbolGlyph } from "../Helpers/SymbolIcon.js";
import { BUTTON_STYLES } from "./Button.js";
import { isOpenedURL } from "../Helpers/URLPolicy.js";

const SHARE_CONTROL_SIZES = new Set(["mini", "small", "large", "extraLarge"]);

register("ShareLink", {
    valueType: "none",

    // Mirrors ShareLink.swift validateProperties (warning text included verbatim).
    validateProperties: (properties, logger) => {
        const validated = { ...properties };

        if (typeof validated.item === "string") {
            if (validated.item.trim().length === 0) {
                logger.log(`Invalid ShareLink item '${validated.item}', ignoring`, "warning");
                delete validated.item;
            }
        } else if (validated.item !== undefined) {
            logger.log(`Invalid type for ShareLink item: expected String, got ${typeof validated.item}, ignoring`, "warning");
            delete validated.item;
        }

        if (validated.subject !== undefined && typeof validated.subject !== "string") {
            logger.log(`Invalid type for ShareLink subject: expected String, got ${typeof validated.subject}, ignoring`, "warning");
            delete validated.subject;
        }

        if (validated.message !== undefined && typeof validated.message !== "string") {
            logger.log(`Invalid type for ShareLink message: expected String, got ${typeof validated.message}, ignoring`, "warning");
            delete validated.message;
        }

        return validated;
    },

    buildView: (element, properties, ctx) => {
        let item = sharedItem(properties.item, ctx);
        if (item === null) {
            ctx.logger.log("ShareLink missing valid URL, returning EmptyView", "warning");
            const empty = document.createElement("div");
            empty.className = "aui-empty";
            return empty;
        }

        const subject = typeof properties.subject === "string" ? properties.subject : undefined;
        const message = typeof properties.message === "string" ? properties.message : undefined;

        const node = document.createElement("button");
        // Its own buttonStyle, or one set on a view around it (ctx.buttonStyle, the environment value), which
        // "automatic" or an unknown own value keeps, as on Apple.
        const ownStyle = properties.buttonStyle;
        const chosen = ENVIRONMENT_BUTTON_STYLES.has(ownStyle) ? ownStyle : (ctx.buttonStyle ?? ownStyle);
        const style = BUTTON_STYLES.has(chosen) ? chosen : null;
        node.className = `aui-button aui-button-${style ?? "bordered"} aui-sharelink`;
        // "automatic" adds no modifier on Apple (View+SwiftUI.swift), so it is the default look, as no style is.
        if (!style || style === "automatic") node.classList.add("aui-sharelink-default");
        // The control size, its own or one set on a view around it (ctx.controlSize), sizes it as it does a Button.
        const size = ENVIRONMENT_CONTROL_SIZES.has(properties.controlSize) ? properties.controlSize : ctx.controlSize;
        if (SHARE_CONTROL_SIZES.has(size)) node.classList.add(`aui-control-${size}`);
        const glyph = sfSymbolGlyph("square.and.arrow.up", {}, ctx.logger, (n) =>
            `ShareLink glyph '${n}' has no SF->Material mapping.`);
        if (glyph) {
            node.classList.add("aui-button-has-icon");
            node.appendChild(glyph);
        }
        const label = document.createElement("span");
        label.className = "aui-button-title";
        label.textContent = "Share";
        // The title ends in an ellipsis on macOS and iOS 27.2 (it opens the share sheet); a toolbar item has none
        // (theme.css hides it there).
        const ellipsis = document.createElement("span");
        ellipsis.className = "aui-sharelink-ellipsis";
        ellipsis.textContent = "\u2026";
        label.appendChild(ellipsis);
        node.appendChild(label);

        node.addEventListener("click", () => share(item, subject, message, ctx.logger));
        node.auiSetSharedItem = (value) => {
            const next = sharedItem(value, ctx);
            if (next === null) ctx.logger.log("ShareLink item is not a valid URL; keeping the one before", "warning");
            else item = next;
        };
        return node;
    },

    liveProperties: {
        // A ShareLink with no valid item is an empty view, which has no button to give one to.
        item: (node, value, logger) => {
            if (node.auiSetSharedItem) node.auiSetSharedItem(value);
            else logger.log("ShareLink was made without a valid item; its item cannot be set", "warning");
        },
    },
});

// The URL to share, or null when `value` is none, or is not one this content may share: less-trusted content shares only
// what the trust policy lets it open (web and mail by default).
function sharedItem(value, ctx) {
    const item = typeof value === "string" ? value.trim() : "";
    if (item.length === 0 || !isOpenedURL(item)) return null;
    if (allows({ capability: "openLink", url: item }, ctx.origin, ctx.logger)) return item;
    ctx.logger.log(`ShareLink not sharing ${item}: the trust policy refuses it`, "warning");
    return null;
}

// Invokes the Web Share API, falling back to the clipboard when it is unavailable.
function share(url, subject, message, logger) {
    const data = { url };
    if (subject !== undefined) data.title = subject;
    if (message !== undefined) data.text = message;

    if (typeof navigator.share === "function") {
        navigator.share(data).catch((err) => {
            // A user-cancelled share is not an error worth surfacing.
            if (err && err.name === "AbortError") return;
            logger.log(`ShareLink share failed (${err && err.name ? err.name : "error"}); ` +
                `copying the link to the clipboard instead.`, "warning");
            copyToClipboard(url, logger);
        });
        return;
    }
    logger.log("ShareLink: Web Share API unavailable (needs a secure context); " +
        "copying the link to the clipboard instead.", "warning");
    copyToClipboard(url, logger);
}

function copyToClipboard(text, logger) {
    if (navigator.clipboard && typeof navigator.clipboard.writeText === "function") {
        navigator.clipboard.writeText(text).catch((err) => {
            logger.log(`ShareLink clipboard copy failed: ${err}`, "warning");
        });
    } else {
        logger.log("ShareLink: clipboard unavailable; nothing shared.", "warning");
    }
}
