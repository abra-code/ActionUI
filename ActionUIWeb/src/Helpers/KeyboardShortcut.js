// KeyboardShortcut.js - the `keyboardShortcut` base modifier: a key that triggers a control from anywhere in its window,
// as SwiftUI's keyboardShortcut does (ActionUIAdwaita's ViewShortcut.swift is the same for Linux).
//
// The key does what a click on the control does; on a view that holds several controls it is the first one's, and a view
// with none ignores it. A disabled control ignores it, and so does one that is not on the page (another screen of a
// NavigationStack, another tab, a closed menu); a hidden one answers, as on Apple. While a modal dialog is open only the
// controls in it answer.
//
// The focused control goes first: a text field keeps what is typed in it, and a list, a slider, a menu or a button the
// user moved to with the keyboard keep the keys they use (focusUsesKey).
//
// Modifiers: "command" is the Command key on a Mac and Ctrl elsewhere, "control" is Ctrl. A browser keeps some
// combinations to itself (Command-T, Command-W, Command-N), which no page can take.

const SPECIAL_KEYS = {
    uparrow: "ArrowUp", downarrow: "ArrowDown", leftarrow: "ArrowLeft", rightarrow: "ArrowRight",
    escape: "Escape", delete: "Backspace", deleteforward: "Delete", home: "Home", end: "End",
    pageup: "PageUp", pagedown: "PageDown", clear: "Clear", tab: "Tab", space: " ", return: "Enter",
};
const MODIFIERS = ["command", "shift", "option", "control", "capslock"];
const NAVIGATION_KEYS = new Set(["ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight", "Home", "End", "PageUp", "PageDown"]);
// The keys a single-line text field leaves to the window: it has no use for them.
const KEYS_A_FIELD_LEAVES = new Set(["Escape", "Enter"]);

const CONTROLS = "button, a[href], summary, select, input";
// Inputs that are typed in; the others (a checkbox, a slider, a color) are not.
const TYPED_INPUTS = new Set(["text", "search", "password", "email", "url", "tel", "number", "date", "time", "datetime-local", "month", "week"]);
// Views that use the arrows and the keys like them, with the focus on them or in them.
const USES_NAVIGATION_KEYS = "select, input[type=radio], input[type=range], video, audio, table, [role=listbox], [role=grid], [role=tablist], "
    + "[role=menu], [role=radiogroup], [role=slider], [role=tree], .aui-list";

const documentsWithShortcuts = new WeakSet();

const onMac = () => /mac|iphone|ipad/i.test(globalThis.navigator?.platform ?? "");

// The key and modifiers of a keyboardShortcut property, or null for one that names no key.
export function parseShortcut(shortcut, logger) {
    if (typeof shortcut !== "object" || shortcut === null || typeof shortcut.key !== "string" || shortcut.key.length === 0) {
        if (shortcut !== undefined && shortcut !== null) logger.log("keyboardShortcut needs a 'key'; ignoring", "warning");
        return null;
    }
    const name = shortcut.key.toLowerCase();
    const special = Object.hasOwn(SPECIAL_KEYS, name) ? SPECIAL_KEYS[name] : null;
    if (special === null && [...shortcut.key].length !== 1) {
        logger.log(`Unknown keyboardShortcut key '${shortcut.key}'; ignoring`, "warning");
        return null;
    }
    // Not given, they are the command key; an empty list is the bare key.
    let names = ["command"];
    if (Array.isArray(shortcut.modifiers)) {
        const known = shortcut.modifiers.filter((m) => typeof m === "string" && MODIFIERS.includes(m.toLowerCase()));
        if (known.length < shortcut.modifiers.length) logger.log("Unknown modifiers in keyboardShortcut; ignoring them", "warning");
        if (known.length > 0 || shortcut.modifiers.length === 0) names = known.map((m) => m.toLowerCase());
    }
    return {
        key: special ?? name,
        isSpecial: special !== null,
        command: names.includes("command"),
        control: names.includes("control"),
        option: names.includes("option"),
        shift: names.includes("shift"),
    };
}

// Whether a keydown event is the shortcut's key with exactly its modifiers.
export function matchesShortcut(event, shortcut, mac = onMac()) {
    const control = shortcut.control || (shortcut.command && !mac);
    const command = shortcut.command && mac;
    if (event.ctrlKey !== control || event.metaKey !== command || event.altKey !== shortcut.option) return false;
    if (shortcut.isSpecial) return event.key === shortcut.key && event.shiftKey === shortcut.shift;
    const isLetter = shortcut.key.toUpperCase() !== shortcut.key;
    // "+" is typed with Shift on many keyboards: for a character that is no letter, Shift only counts when it is asked for.
    if (isLetter || shortcut.shift ? event.shiftKey !== shortcut.shift : false) return false;
    if (event.key.toLowerCase() === shortcut.key) return true;
    // Option types another character on a Mac, and Shift another digit or sign: the key itself is told by its place.
    if (!shortcut.option && !shortcut.shift) return false;
    return event.code === (isLetter ? `Key${shortcut.key.toUpperCase()}` : `Digit${shortcut.key}`);
}

// Gives `node` (an element's view) a shortcut in place of the one it had; undefined or null takes it away.
export function applyKeyboardShortcut(node, value, logger) {
    const shortcut = parseShortcut(value, logger);
    node.auiShortcut = shortcut;
    if (!shortcut) {
        delete node.dataset.auiShortcut;
        return;
    }
    node.dataset.auiShortcut = "";
    const doc = node.ownerDocument ?? document;
    if (documentsWithShortcuts.has(doc)) return;
    documentsWithShortcuts.add(doc);
    // On the document, after the focused control had the key: one that used it stopped it or prevented its default.
    doc.addEventListener("keydown", (event) => handleKey(event, doc));
}

function handleKey(event, doc) {
    if (event.defaultPrevented || event.isComposing || event.keyCode === 229) return;
    const focus = doc.activeElement && doc.activeElement !== doc.body ? doc.activeElement : null;
    const window = focus?.closest?.(".aui-window, .aui-window-overlays")?.parentNode ?? null;
    const dialog = [...doc.querySelectorAll("dialog[open]")].filter((d) => d.matches(":modal")).pop() ?? null;
    for (const node of doc.querySelectorAll("[data-aui-shortcut]")) {
        if (!node.auiShortcut || !matchesShortcut(event, node.auiShortcut)) continue;
        if (dialog ? !dialog.contains(node) : window && !window.contains(node)) continue;
        const control = controlOf(node);
        if (!control) continue;
        if (focus && focusUsesKey(event, focus)) return;
        event.preventDefault();
        // A held key moves on through the paintings of a gallery, but does not press Save again.
        if (event.repeat && !NAVIGATION_KEYS.has(event.key)) return;
        // Firefox clicks a focused button when the space comes up.
        if (event.key === " ") doc.addEventListener("keyup", (up) => up.preventDefault(), { once: true, capture: true });
        if (control.tagName === "SELECT") {
            control.focus();
            // Refused in a frame from another site; the focus is there then.
            try { control.showPicker?.(); } catch { /* the arrow keys choose */ }
        } else {
            control.click();
        }
        return;
    }
}

// The control the shortcut of `node` triggers: `node` itself or the first one in it that is on the page and enabled.
function controlOf(node) {
    const controls = node.matches(CONTROLS) ? [node] : [...node.querySelectorAll(CONTROLS)];
    return controls.find((control) => control.getClientRects().length > 0 && !control.disabled
        && !control.closest(".aui-disabled, .aui-disabled-inherited")) ?? null;
}

// Whether the focused element uses the key itself.
export function focusUsesKey(event, focus) {
    const typed = focus.isContentEditable || focus.tagName === "TEXTAREA"
        || (focus.tagName === "INPUT" && TYPED_INPUTS.has(focus.type));
    if (typed) {
        if (event.key === "Escape") return false;
        // A field moves and deletes by word and line with the modifiers too; other combinations are the window's.
        if (NAVIGATION_KEYS.has(event.key) || event.key === "Backspace" || event.key === "Delete") return true;
        if (event.ctrlKey || event.metaKey) return false;
        return focus.tagName !== "INPUT" || !KEYS_A_FIELD_LEAVES.has(event.key);
    }
    if (event.ctrlKey || event.metaKey || event.altKey) return false;
    if (NAVIGATION_KEYS.has(event.key)) return focus.closest(USES_NAVIGATION_KEYS) !== null;
    // The space and Return press what has the focus, when the user moved it there with the keyboard: a click leaves the
    // focus on a button too, which does not show it.
    if (event.key === " " || event.key === "Enter") return focus.matches(":focus-visible");
    return false;
}
