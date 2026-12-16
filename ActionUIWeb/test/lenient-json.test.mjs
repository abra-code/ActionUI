import { test } from "node:test";
import assert from "node:assert/strict";
import { parseLenientJSON } from "../src/Helpers/LenientJSON.js";
import { ActionUIElement } from "../src/Common/ActionUIElement.js";

// Apple (JSONParser.swift) and Android (ActionUIJson.kt) accept a trailing comma and a byte order mark; several demo
// files (NavigationStack.json, Button.json) have a trailing comma, so the web reads them too.
test("ActionUI JSON may have a trailing comma before a closing brace or bracket", () => {
    assert.deepEqual(parseLenientJSON('{"a": [1, 2,], "b": {"c": true,},\n}'), { a: [1, 2], b: { c: true } });
    assert.deepEqual(parseLenientJSON('[ {"x": 1} ,\n\t]'), [{ x: 1 }]);
});

test("a comma inside a string stays, and escaped quotes do not end the string", () => {
    assert.deepEqual(parseLenientJSON('{"t": "a,}", "u": "q\\",]",}'), { t: "a,}", u: 'q",]' });
});

test("a byte order mark at the start is skipped", () => {
    assert.deepEqual(parseLenientJSON(String.fromCharCode(0xfeff) + '{"a": 1,}'), { a: 1 });
});

test("text that is not JSON still fails, with the error for the text as written", () => {
    for (const bad of ["{,}", "[,]", "[1,,]", '{"a": 1,,}', "{bad", ""]) {
        assert.throws(() => parseLenientJSON(bad), SyntaxError, bad);
    }
    // Also when the text went through the cleanup and still failed.
    for (const bad of ["{bad", "[1,,]"]) {
        let strict;
        try { JSON.parse(bad); } catch (error) { strict = error.message; }
        assert.throws(() => parseLenientJSON(bad), { message: strict }, bad);
    }
});

test("an element is built from JSON with a trailing comma", () => {
    const logger = { log() {} };
    const element = ActionUIElement.fromJSONString('{"type": "Text", "properties": {"text": "Hi",},}', logger);
    assert.equal(element.type, "Text");
});
