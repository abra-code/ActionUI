// Tests for the Chat element on the web (add-ons/ActionUIChat/ActionUIChat.js): what it adds to ChatView. ChatView has its
// own tests, in its repository.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { installDom, makeLogger } from "./dom-stub.mjs";
import { ChatTransport, registerTransport } from "../add-ons/ActionUIChat/ChatView/ChatView.js";

let buildElementView, ActionUIModel, ActionUIElement, applyElementProperty, setSizeClass, swallowPress, dom;
before(async () => {
    installDom();
    await import("../src/ActionUI.js"); // registers every core view
    await import("../add-ons/ActionUIChat/ActionUIChat.js");
    ({ buildElementView } = await import("../src/Common/ActionUIRegistry.js"));
    ({ ActionUIModel } = await import("../src/Common/ActionUIModel.js"));
    ({ ActionUIElement } = await import("../src/Common/ActionUIElement.js"));
    ({ applyElementProperty } = await import("../src/Common/ModifierResolver.js"));
    ({ setSizeClass } = await import("../src/Helpers/Modality.js"));
    ({ swallowPress } = await import("../src/Helpers/PopoverPlacement.js"));
});
beforeEach(() => { dom = installDom(); setSizeClass(null); });

const made = [];
class TestTransport extends ChatTransport {
    isStopped = false;
    start(emit) { this.emit = emit; emit({ event: "sessionReady", sessionID: "s", configOptions: [] }); }
    send() {}
    stop() { this.isStopped = true; }
}
registerTransport("adapter-test", () => {
    const transport = new TestTransport();
    made.push(transport);
    return transport;
});
const CONFIG = { protocol: "adapter-test", transport: { apiKey: "secret-key" } };
const LESS_TRUSTED = { source: "remote", url: "https://other.example/a.json", trust: "lessTrusted" };
const message = (id, text = id) => ({ type: "message", message: { id, role: "agent", text } });
const transcript = (...items) => ({ version: 1, items });
const settled = () => new Promise(setImmediate); // a session gives the store its events a moment later
const textOf = (node) => node.textContent + node.children.map(textOf).join("");

/** An element with a Chat of the id 5, or the Chat itself. */
function build(raw, origin) {
    made.length = 0;
    const logger = makeLogger();
    const model = new ActionUIModel("", logger);
    const actions = [];
    model.actionDispatcher = (actionID, _window, viewID, _part, context) => actions.push([actionID, viewID, context]);
    const element = ActionUIElement.fromObject(raw, logger);
    const ctx = { model, windowUUID: "", logger, origin, build: (child) => buildElementView(child, ctx) };
    const view = buildElementView(element, ctx);
    const node = view.classList.contains("aui-chat") ? view : view.querySelectorAll(".aui-chat")[0];
    return {
        view, node, model, actions, logger,
        all: (selector) => node.querySelectorAll(selector),
        set: (name, value) => model.setElementState(5, name, value),
        warnings: () => logger.messages.filter(({ level }) => level === "warning").map(({ message: text }) => text),
        /** As the browser does it. */
        place: async () => { node.isConnected = true; node.chatPlaced(); await settled(); },
        remove: () => { node.isConnected = false; node.chatRemoved(); },
    };
}
const chat = (properties = {}, origin) => build({ type: "Chat", id: 5, properties }, origin);

test("the states reach the chat, those set before it is in the page too, and can be read back", async () => {
    const one = chat();
    one.set("content", transcript(message("a")));
    one.set("config", CONFIG);
    assert.equal(made.length, 0);
    await one.place();
    one.set("append", message("b"));
    one.set("other", 1);
    assert.equal(made.length, 1);
    assert.deepEqual(one.all(".cv-list")[0].children.map(textOf), ["Agenta", "Agentb"]);
    assert.deepEqual(one.model.getElementState(5, "config"), CONFIG);
    one.remove();
    assert.equal(made[0].isStopped, true);
});

test("a chat in less trusted content takes no config, and the warning does not show it", async () => {
    const one = chat({}, LESS_TRUSTED);
    await one.place();
    one.set("config", CONFIG);
    one.set("content", transcript(message("a")));
    assert.deepEqual([made.length, one.warnings().length], [0, 1]);
    assert.match(one.warnings()[0], /less trusted/);
    assert.doesNotMatch(JSON.stringify(one.logger.messages), /secret/);
    assert.equal(one.all(".cv-list")[0].children.length, 1);
});

test("links follow the trust policy", async () => {
    const links = async (origin) => {
        const one = chat({}, origin);
        await one.place();
        one.set("content", transcript(message("a", "[web](https://a.example/) [call](tel:123) [bad](javascript:alert(1))")));
        return one.all("a").map(({ href }) => href);
    };
    assert.deepEqual(await links(), ["https://a.example/", "tel:123"]);
    assert.deepEqual((await links(LESS_TRUSTED)).filter(Boolean), ["https://a.example/"]);
});

test("pictures follow the host's configuration: its default, its limit, its image origins and the page's own server", async () => {
    const { resetConfigurationForTesting } = await import("../src/Common/Configuration.js");
    const markdown = "![own](http://localhost/a.png) ![named](https://img.example.com/b.png) ![other](https://example.com/c.png)";
    const held = async (properties) => {
        const one = chat(properties);
        await one.place();
        one.set("content", transcript(message("a", markdown)));
        return one.all(".rt-image-held").length;
    };
    try {
        assert.equal(await held({}), 2, "on-click by default; the page's own picture loads");
        assert.equal(await held({ remoteImages: "automatic" }), 0);
        resetConfigurationForTesting({ trust: { remoteImageOrigins: ["https://img.example.com"] } });
        assert.equal(await held({}), 1, "the named server's picture loads too");
        resetConfigurationForTesting({ trust: { remoteImages: "automatic", remoteImagesLimit: "on-click" } });
        assert.equal(await held({ remoteImages: "automatic" }), 2, "the limit holds");
        const odd = chat({ remoteImages: "auto" });
        assert.deepEqual(odd.warnings(), ["Chat remoteImages 'auto' is not automatic, on-click or never; using on-click"]);
        assert.deepEqual(chat({ remoteImages: null }).warnings(), ["Chat remoteImages 'null' is not automatic, on-click or never; using on-click"]);
    } finally {
        resetConfigurationForTesting();
    }
});

test("a picture message follows the setting as a picture in text does; avatars follow only a limit of never", async () => {
    const { resetConfigurationForTesting } = await import("../src/Common/Configuration.js");
    const held = async (properties, url) => {
        const one = chat(properties);
        await one.place();
        one.set("content", transcript({ type: "image", id: "p", role: "agent", image: { url } }));
        assert.equal(one.all(".rt-image").length, 1, "the picture is drawn");
        return one.all(".rt-image-held").length;
    };
    const avatars = async (properties) => {
        const one = chat({ ...properties, appearance: { alignment: "dual", showAvatars: true } });
        await one.place();
        one.set("content", transcript({ type: "message", message: { id: "a", role: "remote", text: "a", senderID: "bo", avatarURL: "https://example.com/bo.png" } }));
        return one.all(".cv-avatar").flatMap((avatar) => avatar.querySelectorAll("img")).length;
    };
    try {
        resetConfigurationForTesting({ trust: { remoteImageOrigins: ["https://img.example.com"] } });
        assert.equal(await held({}, "https://img.example.com/b.png"), 0, "on-click by default: the named server's loads");
        assert.equal(await held({}, "https://example.com/c.png"), 1, "and another server's waits");
        assert.equal(await held({ remoteImages: "automatic" }, "https://img.example.com/b.png"), 0);
        assert.equal(await held({ remoteImages: "automatic" }, "https://example.com/c.png"), 0, "automatic: none waits");
        assert.equal(await held({ remoteImages: "never" }, "https://img.example.com/b.png"), 1);
        assert.equal(await avatars({ remoteImages: "never" }), 1);
        resetConfigurationForTesting({ trust: { remoteImagesLimit: "never" } });
        assert.equal(await avatars({ remoteAvatars: "automatic" }), 0);
    } finally {
        resetConfigurationForTesting();
    }
});

test("each event goes to its action ID, and JSON goes along as the context", async () => {
    const one = chat({ messageActionID: "message", errorActionID: "error", entryActionID: "entry", approveToolActionID: 5 });
    await one.place();
    one.set("config", CONFIG);
    await settled();
    for (const event of [
        { event: "messageStart", itemID: "m", role: "agent" }, { event: "messageDelta", itemID: "m", text: "Hi" },
        { event: "messageEnd", itemID: "m", stopReason: "end_turn" }, { event: "error", message: "no", recoverable: true },
        { event: "permissionRequest", request: { id: "p", title: "May I?", options: [] } },
    ]) made[0].emit(event);
    await settled();
    const seen = one.actions.map(([actionID, viewID, context]) => [actionID, viewID, context === null ? null : JSON.parse(context).type]);
    assert.deepEqual(seen.filter(([name]) => name !== "entry"), [["message", 5, null], ["error", 5, null]]);
    assert.ok(seen.some(([name, , type]) => name === "entry" && type === "message"));
    assert.deepEqual(one.warnings(), ["Chat approveToolActionID must be a String; ignoring"]);
});

test("the button to attach a file is there with its action ID only", () => {
    assert.equal(chat({ attachActionID: "attach" }).all(".cv-attach").length, 1);
    assert.equal(chat().all(".cv-attach").length, 0);
});

test("a disabled view disables the chat, also one around it, and ChatView has the last word on its controls", async () => {
    const one = build({ type: "VStack", id: 1, properties: { disabled: true }, children: [{ type: "Chat", id: 5, properties: {} }] });
    const [enabled] = one.all(".cv-enabled");
    const [send] = one.all(".cv-send");
    const [field] = one.all(".cv-field");
    assert.equal(enabled.disabled, true);
    await one.place();
    one.set("config", CONFIG);
    await settled();
    applyElementProperty(one.view, "disabled", false, one.logger);
    assert.deepEqual([enabled.disabled, field.disabled, send.disabled], [false, false, true], "there is nothing to send");
    applyElementProperty(one.view, "disabled", true, one.logger);
    assert.equal(enabled.disabled, true);
});

test("a chat that comes into a view disabled before is disabled, and enabled again in one that is not", async () => {
    const one = chat();
    const [enabled] = one.all(".cv-enabled");
    const disabled = document.createElement("div");
    disabled.classList.add("aui-disabled");
    disabled.appendChild(one.node);
    await one.place();
    assert.equal(enabled.disabled, true);
    one.remove();
    document.createElement("div").appendChild(one.node);
    await one.place();
    assert.equal(enabled.disabled, false);
    one.remove();
});

test("the chat has the size class of ActionUI, and follows it while it is in the page", async () => {
    setSizeClass("compact");
    const one = chat();
    const isCompact = () => one.node.classList.contains("cv-compact");
    assert.equal(isCompact(), true);
    await one.place();
    setSizeClass("regular");
    assert.equal(isCompact(), false);
    one.remove();
    setSizeClass("compact");
    assert.equal(isCompact(), false, "nothing holds on to a chat that is gone");
    await one.place();
    assert.equal(isCompact(), true);
    one.remove();
});

test("one press, key or click does one thing, in the chat or in ActionUI around it", () => {
    const { node } = chat();
    const around = document.createElement("div");
    around.appendChild(node);
    let touches = 0;
    around.addEventListener("touchstart", () => { touches += 1; });
    assert.equal(node.fire("keydown", { key: "Escape", defaultPrevented: true }).auiEscapeTaken, true);
    assert.equal(node.fire("keydown", { key: "Escape" }).auiEscapeTaken, undefined);
    assert.equal(node.fire("contextmenu", { defaultPrevented: true }).auiContextMenuTaken, true);
    assert.equal(node.fire("contextmenu").auiContextMenuTaken, undefined);
    node.fire("touchstart");
    assert.equal(touches, 1);
    swallowPress({});
    node.fire("touchstart");
    assert.equal(touches, 1, "this touch has closed a menu of ActionUI");
    dom.fireDocument("click", { type: "click", detail: 1 });
    node.fire("touchstart");
    assert.equal(touches, 2);
});

test("the Chat brings no Diff element along", () => {
    const run = `await import("./test/dom-stub.mjs").then(({ installDom }) => installDom());
        await import("./src/ActionUI.js"); await import("./add-ons/ActionUIChat/ActionUIChat.js");
        const { getConstruction } = await import("./src/Common/ActionUIRegistry.js");
        console.log(Boolean(getConstruction("Chat")), Boolean(getConstruction("Diff")));`;
    const { stdout, stderr } = spawnSync(process.execPath, ["--input-type=module", "-e", run], { cwd: new URL("..", import.meta.url), encoding: "utf8" });
    assert.equal(stdout.trim(), "true false", stderr);
});

test("the network transports register with one import each", async () => {
    await import("../add-ons/ActionUIChat/OpenAIChatTransport.js");
    await import("../add-ons/ActionUIChat/AcpRemoteTransport.js");
    for (const config of [{ protocol: "openai-sse", transport: { baseURL: "" } }, { protocol: "acp-remote", transport: {} }]) {
        const one = chat();
        await one.place();
        one.set("config", config);
        assert.ok(one.logger.messages.some(({ message: text }) => text.includes(`'${config.protocol}' not viable`)), config.protocol);
        one.remove();
    }
});
