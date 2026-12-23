// Tests for the image cells of a Table and a List (src/Helpers/DataImageCell.js): a cell with no text
// shows no image and logs nothing, whatever its dataInterpretation; one with text shows its image.

import { test, before } from "node:test";
import assert from "node:assert/strict";
import { installDom, makeLogger } from "./dom-stub.mjs";

let buildDataImageCell;

before(async () => {
    installDom();
    ({ buildDataImageCell } = await import("../src/Helpers/DataImageCell.js"));
});

test("a cell with no text shows no image and logs nothing", async () => {
    for (const interpretation of ["mixed", "systemName", "path", "resourceName", "assetName"]) {
        const logger = makeLogger();
        const cell = buildDataImageCell("", interpretation, logger, "Table");
        assert.equal(cell.className, "aui-image aui-image-empty", interpretation);
        await new Promise((resolve) => setTimeout(resolve, 0)); // a symbol without a mapping warns later
        assert.equal(logger.messages.length, 0, interpretation);
    }
});

test("a path shows its image", () => {
    for (const interpretation of ["mixed", "path"]) {
        const cell = buildDataImageCell("a.png", interpretation, makeLogger(), "Table");
        assert.equal(cell.tagName.toLowerCase(), "img", interpretation);
        assert.equal(cell.src, "a.png", interpretation);
    }
});
