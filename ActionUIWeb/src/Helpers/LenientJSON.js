// ActionUI JSON text is read as Apple reads it (ActionUI/Core/Helpers/JSONParser.swift) and as Android does
// (ActionUIJson.kt): a trailing comma before a closing "}" or "]", and a UTF-8 byte order mark at the start, are
// accepted, so a file that renders on Apple loads here too. Several of the demo files have a trailing comma.
//
// Strict JSON goes to JSON.parse alone. Only text it refuses is cleaned (the mark and the trailing commas taken out,
// strings left as they are) and parsed again; if that fails as well, the first error is thrown, so the message names
// the place in the text as it was written.

const BYTE_ORDER_MARK = String.fromCharCode(0xfeff);

// The value of the JSON `text`, as JSON.parse gives it, with the leniency above.
export function parseLenientJSON(text) {
    try {
        return JSON.parse(text);
    } catch (error) {
        if (typeof text !== "string") throw error;
        const cleaned = withoutTrailingCommas(text.startsWith(BYTE_ORDER_MARK) ? text.slice(1) : text);
        try {
            return JSON.parse(cleaned);
        } catch {
            throw error;
        }
    }
}

function isWhitespace(c) {
    return c === " " || c === "\t" || c === "\n" || c === "\r";
}

// `text` without each comma that, outside a string, comes right before a "}" or "]" (whitespace between) and after
// a value. A comma after "{", "[" or another comma is kept, so "{,}" and "[1,,]" stay invalid, as on Apple.
function withoutTrailingCommas(text) {
    const parts = [];
    let start = 0;
    let inString = false;
    let escaped = false;
    let previous = "";
    for (let i = 0; i < text.length; i++) {
        const c = text[i];
        if (inString) {
            if (escaped) escaped = false;
            else if (c === "\\") escaped = true;
            else if (c === "\"") inString = false;
            continue;
        }
        if (c === "\"") {
            inString = true;
            previous = c;
            continue;
        }
        if (isWhitespace(c)) continue;
        if (c === "," && previous !== "{" && previous !== "[" && previous !== ",") {
            let next = i + 1;
            while (next < text.length && isWhitespace(text[next])) next++;
            if (text[next] === "}" || text[next] === "]") {
                parts.push(text.slice(start, i));
                start = i + 1;
            }
        }
        previous = c;
    }
    parts.push(text.slice(start));
    return parts.join("");
}
