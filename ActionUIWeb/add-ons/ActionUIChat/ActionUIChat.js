// The Chat element on the web: a conversation with an agent or with people, as the ActionUIChat add-on draws it on the
// other platforms (Add-ons/ActionUIChat/Schemas/Chat.json). A page turns it on with one import after ActionUI.js:
//
//     import "./actionui/add-ons/ActionUIChat/ActionUIChat.js";
//
// This is the adapter between the element and ChatView, a component of its own (ChatView/, copied by
// Scripts/sync-web-component.sh). Here are the action IDs, the states and the trust policy; ActionUIChat.css has the look of
// ActionUI's theme.
//
// Properties: ChatView/ChatConfiguration.js. States, all given by the host at run time: `config`, `content`, `append`, `lead`
// and `search` (ChatView/ChatChannels.js). The element has no value. Its events go to the action IDs below; `entryActionID`
// and `resumeCheckpointActionID` get JSON text as the context.
//
// `config` can hold an address and a key. A Chat in content that is less trusted (src/Common/TrustPolicy.js), such as what a
// LoadableView has fetched from another server, is given none, as it could have taken the id the host writes to.

import {
    allows, HOST_ORIGIN, isCompactWidth, isViewDisabled, observeViewDisabled, onCompactWidthChange, pressIsSwallowed, registerElement,
    remoteImageRule, remoteImagesMode, TRUSTED,
} from "../../src/ActionUIAddOn.js";
import { ChatContent, ChatView, chatConfiguration } from "./ChatView/ChatView.js";

// The action ID of each event of ChatView/ChatHostEvents.js.
const ACTION_IDS = {
    send: "sendActionID",
    attach: "attachActionID",
    stop: "stopActionID",
    messageFinalized: "messageActionID",
    error: "errorActionID",
    toolApprovalRequested: "approveToolActionID",
    entry: "entryActionID",
    resumeCheckpoint: "resumeCheckpointActionID",
};
const STATES = ["config", "content", "append", "lead", "search"];
const STYLESHEETS = [
    "../../src/Helpers/Markdown/RichText/richtext.css", "../ActionUIDiff/DiffView/diffview.css", "ChatView/chatview.css", "ActionUIChat.css",
];

// The stylesheets are linked once, on the first build, from the folder of this module.
let areStylesheetsLinked = false;

function linkStylesheets(doc) {
    if (areStylesheetsLinked || !doc?.head) return;
    areStylesheetsLinked = true;
    for (const file of STYLESHEETS) {
        const link = doc.createElement("link");
        link.rel = "stylesheet";
        link.href = new URL(file, import.meta.url).href;
        link.dataset.auiAddOn = "ActionUIChat";
        doc.head.appendChild(link);
    }
}

function validateProperties(properties, logger) {
    const validated = { ...(properties ?? {}) };
    for (const name of Object.values(ACTION_IDS)) {
        if (validated[name] === undefined || typeof validated[name] === "string") continue;
        logger.log(`Chat ${name} must be a String; ignoring`, "warning");
        delete validated[name];
    }
    return validated;
}

// The states, for as long as the chat is in the page. It follows the size class of ActionUI for the same time, so that nothing
// holds on to a chat that is gone.
class ElementContent extends ChatContent {
    follow; // sets the size class
    placed; // the chat has come into the page

    observeChatConfig(handler) {
        this.placed();
        const ends = [onCompactWidthChange(this.follow), super.observeChatConfig(handler)];
        return () => { for (const end of ends) end(); };
    }
}

function buildView(element, properties, ctx) {
    linkStylesheets(document);
    const { logger, model } = ctx;
    const origin = ctx.origin ?? HOST_ORIGIN;
    // When the pictures load: what the element asks for, under the host's default, limit and image origins. A host
    // that loads no web images at all loads no avatars either.
    const asked = properties.remoteImages;
    if (asked !== undefined && !["automatic", "on-click", "never"].includes(asked)) {
        logger.log(`Chat remoteImages '${String(asked)}' is not automatic, on-click or never; using on-click`, "warning");
    }
    const mode = remoteImagesMode(asked);
    const allowed = { ...properties, remoteImages: mode };
    if (remoteImagesMode("automatic") === "never") allowed.remoteAvatars = "never";
    const configuration = {
        ...chatConfiguration(allowed, logger),
        attachEnabled: Boolean(properties.attachActionID),
        emitsEntryEvents: Boolean(properties.entryActionID),
    };
    const content = new ElementContent();
    const chat = new ChatView(configuration, {
        logger,
        contentSource: content,
        // Without an action ID nothing is dispatched. The origin goes along, as the model forgets it with the element.
        hostEvents: ({ event, json }) => model.dispatchAction(properties[ACTION_IDS[event]], element.id, 0, json ?? null, origin),
        allowsLink: (url) => allows({ capability: "openLink", url }, origin, logger),
        // ChatView holds a picture that is a message for a click under "automatic" too, so the rule goes along there as
        // well: a server whose pictures load at once under "on-click" must not wait under the looser setting.
        remoteImageRule: remoteImageRule(mode === "automatic" ? "on-click" : asked),
    });
    content.follow = () => { chat.sizeClass = isCompactWidth() ? "compact" : "regular"; };
    content.follow();
    const { node } = chat;
    node.classList.add("aui-chat");
    // After ActionUI has disabled or released the controls, so ChatView has the last word on each.
    observeViewDisabled(node, (isDisabled) => { chat.isEnabled = !isDisabled; });
    // A view around it may have been disabled before it came: ActionUI tells only of a change.
    content.placed = () => {
        content.follow();
        chat.isEnabled = !isViewDisabled(node);
    };
    shareEvents(node);

    if (element.id > 0) {
        model.bindState(element.id, {
            getState: (key) => (STATES.includes(key) ? content.get(key) : undefined),
            setState: (key, value) => {
                if (!STATES.includes(key)) return;
                if (key === "config" && origin.trust !== TRUSTED) {
                    logger.log(`Chat ${element.id} is in less trusted content and takes no config; ignoring it`, "warning");
                    return;
                }
                content.set(key, value);
            },
        });
    }
    return node;
}

// ActionUI and ChatView have menus of their own. One press, key or click still does one thing only.
function shareEvents(node) {
    // This touch has closed a menu or a popover of ActionUI, so it is no long press on a message.
    node.addEventListener("touchstart", (event) => { if (pressIsSwallowed()) event.stopPropagation(); }, { capture: true, passive: true });
    // These come here after ChatView, which prevents what it has taken. The marks are those of a popover and of `contextMenu`.
    node.addEventListener("keydown", (event) => { if (event.key === "Escape" && event.defaultPrevented) event.auiEscapeTaken = true; });
    node.addEventListener("contextmenu", (event) => { if (event.defaultPrevented) event.auiContextMenuTaken = true; });
}

/** The construction registered for "Chat", exported for tests. */
export const ChatConstruction = Object.freeze({
    valueType: "none",
    validateProperties,
    buildView,
    greedyAxes: () => [true, true],
});

registerElement("Chat", ChatConstruction);
