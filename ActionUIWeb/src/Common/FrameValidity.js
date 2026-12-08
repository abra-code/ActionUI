// Common/FrameValidity.js
//
// The checks a `frame` passes before a renderer applies it, as Apple's ModifierParsing.frame makes them and
// Android's FrameValidity.kt mirrors: a frame SwiftUI ignores as a whole is dropped, a negative size is laid out
// as 0, and every spelling of infinity is written "infinity". Each warning names the element. A minimum equal to
// its maximum is then written as the fixed size it amounts to.

// The frame's sizes as SwiftUI takes them: it warns of a negative one and lays it out as 0 (measured on iOS and
// macOS, frame-negative-size), where CSS drops a negative length as invalid.
const FRAME_SIZES = ["width", "height", "minWidth", "idealWidth", "maxWidth", "minHeight", "idealHeight", "maxHeight"];

// A frame SwiftUI's renderer ignores as a whole (ModifierParsing.frame): one that mixes keys of the fixed form
// (width, height) with keys of the flexible form, or whose size is not a number or "inf" / "infinity" (any case).
const FIXED_FRAME_SIZES = ["width", "height"];

// "inf" or "infinity" in any case, as Apple's JSONNumber.double reads a size. Only a maximum can be infinite: SwiftUI
// warns of any other infinite size ("negative or non-finite") and does not apply it.
const MAXIMUM_SIZES = ["maxWidth", "maxHeight"];
const isInfinity = (value) => typeof value === "string" && ["inf", "infinity"].includes(value.toLowerCase());

function invalidFrameReason(frame) {
    const has = (key) => Object.prototype.hasOwnProperty.call(frame, key);
    const flexible = FRAME_SIZES.filter((key) => !FIXED_FRAME_SIZES.includes(key));
    if (FIXED_FRAME_SIZES.some(has) && flexible.some(has)) {
        return "it mixes the fixed form (width, height) with the flexible form (minimum, ideal and maximum sizes)";
    }
    const wrong = FRAME_SIZES.find((key) => has(key) && typeof frame[key] !== "number" && !isInfinity(frame[key]));
    return wrong === undefined ? null : `its "${wrong}" is not a number or "infinity"`;
}

// The frame as applyFrame reads it: an invalid one dropped, a negative size 0 (with a warning naming the element,
// as Android's), and every spelling of infinity "infinity". SwiftUI reads "Infinity" or "INF" as it reads
// "infinity" (frame-infinity-any-case); applyFrame then fills on a maximum. Any other infinite size is a string
// applyFrame does not apply, with a warning: SwiftUI ignores an infinite fixed or ideal size, and draws nothing in
// the whole window for an infinite minimum.
export function withValidFrame(properties, logger, element) {
    const frame = properties?.frame;
    if (typeof frame !== "object" || frame === null || Array.isArray(frame)) return properties;
    const name = `${element.type}${element.id > 0 ? ` (id ${element.id})` : ""}`;
    const reason = invalidFrameReason(frame);
    if (reason !== null) {
        logger.log(`Ignoring the frame of ${name}: ${reason}`, "warning");
        const { frame: _ignored, ...rest } = properties;
        return rest;
    }
    const negative = FRAME_SIZES.filter((key) => typeof frame[key] === "number" && frame[key] < 0);
    const spelled = FRAME_SIZES.filter((key) => isInfinity(frame[key]) && frame[key] !== "infinity");
    const unbounded = FRAME_SIZES.filter((key) => isInfinity(frame[key]) && !MAXIMUM_SIZES.includes(key));
    if (unbounded.length > 0) {
        logger.log(`Invalid frame dimension (non-finite) of ${name}: ${unbounded.join(", ")} not applied`, "warning");
    }
    if (negative.length > 0) {
        logger.log(`Invalid frame dimension (negative) of ${name}: ${negative.join(", ")} laid out as 0`, "warning");
    }
    const fixed = { ...frame };
    for (const key of negative) fixed[key] = 0;
    for (const key of spelled) fixed[key] = "infinity";
    const pinned = pinEqualBounds(fixed);
    if (negative.length === 0 && spelled.length === 0 && pinned.length === 0) return properties;
    return { ...properties, frame: fixed };
}

// The axes of a flexible frame whose minimum and maximum are the same number: SwiftUI clamps the offer to that one
// size, whatever the ideal, so the frame is that fixed size (frame(minHeight: 20, maxHeight: 20) is frame(height: 20);
// measured on macOS, labeledcontent-long-title-shares-row: a row holding such a Color and a Text is as tall as the
// Text). Written as the fixed size, so the frame neither grows to a cap nor makes its stack expand. Changes `frame`
// in place; returns the axes it pinned.
const AXIS_SIZES = [
    { fixed: "width", minimum: "minWidth", ideal: "idealWidth", maximum: "maxWidth" },
    { fixed: "height", minimum: "minHeight", ideal: "idealHeight", maximum: "maxHeight" },
];
function pinEqualBounds(frame) {
    const pinned = [];
    for (const axis of AXIS_SIZES) {
        const minimum = frame[axis.minimum];
        if (typeof minimum !== "number" || frame[axis.maximum] !== minimum) continue;
        frame[axis.fixed] = minimum;
        delete frame[axis.minimum];
        delete frame[axis.ideal];
        delete frame[axis.maximum];
        pinned.push(axis.fixed);
    }
    return pinned;
}
