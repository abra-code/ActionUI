// A picture scaled to fit takes its width from its height where no width is offered (Helpers/WidthForHeight.js). What
// width that is needs a browser; here, which picture is followed.

import { test, before, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let getConstruction;

before(async () => {
    installDom();
    await import("../src/ActionUI.js");
    ({ getConstruction } = await import("../src/Common/ActionUIRegistry.js"));
});
beforeEach(() => { installDom(); });

test("an AsyncImage follows the image it shows, not one it replaced while that loaded", () => {
    const construction = getConstruction("AsyncImage");
    const properties = construction.validateProperties({ url: "https://example.com/a.png" }, makeLogger());
    let setValue = null;
    const model = { bind: (id, binding) => { setValue = binding.setValue; } };
    const node = construction.buildView({ type: "AsyncImage", id: 3, properties }, properties, { logger: makeLogger(), model });
    const first = node.children.find((child) => child.tagName?.toLowerCase() === "img");
    setValue("https://example.com/b.png");
    // The first image loads after it was replaced, as a detached image does in a browser.
    first.fire("load", {});
    assert.equal(node.auiEndFollowHeight ?? null, null, "the replaced image is not followed");
    const second = node.children.find((child) => child.tagName?.toLowerCase() === "img");
    second.fire("load", {});
    assert.equal(typeof node.auiEndFollowHeight, "function", "the shown image is");
});
