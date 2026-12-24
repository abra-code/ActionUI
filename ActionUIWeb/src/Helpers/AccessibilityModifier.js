// AccessibilityModifier.js: accessibilityLabel, accessibilityHint and accessibilityHidden, what a screen reader says for
// a view. SwiftUI's modifiers of the same names; ARIA attributes here.
//
//   * accessibilityLabel: aria-label. It replaces what the view would say by itself, its text included.
//   * accessibilityHint: aria-description, read after the name and the role. The help of a disabled view, which says why
//     it is disabled, is read after it.
//   * accessibilityHidden: aria-hidden on the view and what is drawn around it. A screen reader skips it all, and so does
//     the Tab key: focus must not land on something that is never announced. A click still works.
//
// The label goes where a screen reader looks for a name: on the field, menu or button a view is built around, and on the
// view itself otherwise. A plain box can have no name in ARIA, so a named one gets a role: an image, which is read as one
// item with that name and nothing inside, or a group when it holds something to operate.

const FIELDS = "input, textarea, select";
const INTERACTIVE_TAGS = ["button", "input", "textarea", "select", "a", "summary", "iframe", "video"];
const INTERACTIVE = [...INTERACTIVE_TAGS, "[tabindex]"].join(", ");
// A field made of several controls, each with a name of its own: the choices of a Picker, the days of a calendar.
const FIELD_GROUPS = ".aui-picker-radio, .aui-picker-segmented, .aui-calendar";
const FIELD_TYPES = new Set(["Toggle", "TextField", "SecureField", "TextEditor", "Slider", "DatePicker", "ColorPicker", "Picker"]);
// The element another view is built around: its button, its value, its page or video, its drawing.
const CORES = { Menu: "button", DisclosureGroup: "summary", ProgressView: "progress", Gauge: "meter", WebView: "iframe", VideoPlayer: "video", Chart: "svg" };
// Views whose content comes and goes, so what they hold now says nothing about later.
const COLLECTION_TYPES = new Set(["List", "Table", "Form", "ScrollView", "LazyVStack", "LazyHStack", "LazyVGrid", "LazyHGrid",
    "TabView", "NavigationStack", "NavigationSplitView", "LoadableView"]);
// Tags that take a name with no role of their own.
const NAMED_TAGS = new Set(["BUTTON", "INPUT", "TEXTAREA", "SELECT", "A", "SUMMARY", "FIELDSET", "DETAILS", "TABLE", "IMG",
    "VIDEO", "AUDIO", "IFRAME", "PROGRESS", "METER"]);

const PROPERTIES = { accessibilityLabel: "string", accessibilityHint: "string", accessibilityHidden: "boolean" };

// Applies the three properties a view is built with. Called once the view has its wrappers, which `hidden` covers too.
export function applyAccessibility(node, properties, logger) {
    let spoken = null;
    for (const name of Object.keys(PROPERTIES)) {
        const value = readValue(name, properties[name], logger);
        if (value !== undefined) (spoken ??= {})[name] = value;
    }
    if (spoken) node.auiSpoken = spoken;
    speakAgain(node);
}

// The view's `help`: its title attribute, which its caller sets, is read for an enabled view. For a disabled one see
// describe.
export function setHelp(node, help) {
    const text = typeof help === "string" && help !== "" ? help : undefined;
    if (node.auiHelp === text) return;
    node.auiHelp = text;
    speakAgain(node);
}

// What the view says, or where it goes, may have changed.
export function speakAgain(node) {
    if (node.auiSpoken || node.auiHelp || node.auiNamedTargets?.length > 0) show(node);
}

// One of them set at run time; null, "" or a value of the wrong type clears it.
export function setAccessibilityProperty(node, name, value, logger) {
    if (node.auiSpokenNode) {
        // A Tab's panel: the name and the hint are for its button in the tab bar, as in the JSON (TabView.js).
        if (name === "accessibilityHidden") return;
        node = node.auiSpokenNode;
    }
    node.auiSpoken = { ...(node.auiSpoken ?? {}), [name]: readValue(name, value, logger) };
    show(node);
}

// For a view that names its own node, as a toolbar button does with its title: an accessibilityLabel stays in front of
// that name, which comes back when the label is cleared.
export function setOwnName(target, name) {
    if (target.auiNamed?.labeled) {
        target.auiNamed.own = name || null;
        return;
    }
    if (name) target.setAttribute("aria-label", name);
    else target.removeAttribute("aria-label");
}

// Something was put in or taken out of `from`: a view around it with these properties covers what it holds now.
export function refreshAccessibility(from) {
    for (let node = from; node; node = node.parentNode) {
        speakAgain(node);
    }
}

// The boxes around `node` were taken away (a Section in a List, List.js): what they were given goes on the node itself.
export function speakWithoutBoxes(node) {
    node.auiSpokenRoot = node;
    speakAgain(node);
}

// The tabindex a control has, or would have outside the hidden view it is in; null for none. A view that changes the
// tabindex of its controls after it is built uses these two, so that a hidden one stays out of the tab order.
export function tabStop(control) {
    return control.auiTabStop !== undefined ? control.auiTabStop : control.getAttribute("tabindex") ?? null;
}
export function setTabStop(control, value) {
    if (control.auiTabStop !== undefined) control.auiTabStop = value;
    else if (value === null) control.removeAttribute("tabindex");
    else control.setAttribute("tabindex", String(value));
}

function readValue(name, value, logger) {
    if (value === undefined || value === null) return undefined;
    if (typeof value !== PROPERTIES[name]) {
        logger?.log(`Invalid type for ${name}: expected ${PROPERTIES[name] === "string" ? "String" : "Bool"}, got ${typeof value}, ignoring`, "warning");
        return undefined;
    }
    return value === "" || value === false ? undefined : value;
}

function show(node) {
    const { accessibilityLabel: label, accessibilityHint: hint, accessibilityHidden: hidden } = node.auiSpoken ?? {};
    const reason = node.classList.contains("aui-disabled") ? node.auiHelp : undefined;
    for (const target of node.auiNamedTargets ?? []) unname(target);
    // A view that reads a name of its own out of its content (Chart) takes the label itself.
    node.auiSetSpokenLabel?.(label);
    const targets = label || hint || reason ? nameTargets(node) : [];
    for (const target of targets) name(target, node, node.auiSetSpokenLabel ? undefined : label, describe(target, hint, reason), !label && !hint);
    node.auiNamedTargets = targets;
    hideFromScreenReaders(node, hidden === true);
}

// Where the name of the view goes.
function nameTargets(node) {
    // A container with an actionID is a button, and its box is what is tapped (ModifierResolver.wireInteractions).
    const box = node.auiSpokenRoot ? null : node.auiFrameBox;
    if (box?.getAttribute("role") === "button") return [box];
    const type = node.dataset.auiType;
    if (FIELD_TYPES.has(type) && !NAMED_TAGS.has(node.tagName)) {
        const groups = [...node.querySelectorAll(FIELD_GROUPS)];
        if (groups.length > 0) return groups;
        const fields = [...node.querySelectorAll(FIELDS)].filter((field) => field.type !== "radio");
        if (fields.length > 0) return fields;
    }
    if (Object.hasOwn(CORES, type)) {
        const [core] = node.querySelectorAll(CORES[type]);
        if (core) return [core];
    }
    return [node];
}

// The description: the hint, then why the view is disabled. A title on the target itself is read when there is no other
// description, so a reason that is there is not said twice.
function describe(target, hint, reason) {
    if (!reason || reason === hint) return hint;
    if (!hint) return target.title === reason ? undefined : reason;
    return hint + (/[.!?]$/.test(hint) ? " " : ". ") + reason;
}

function name(target, node, label, hint, keepsRole) {
    target.auiNamed = { own: target.getAttribute("aria-label") ?? null, labeled: Boolean(label), role: false };
    if (label) target.setAttribute("aria-label", label);
    if (hint) target.setAttribute("aria-description", hint);
    if (!keepsRole && target === node && !target.getAttribute("role") && !NAMED_TAGS.has(target.tagName)) {
        const operable = COLLECTION_TYPES.has(node.dataset.auiType) || node.querySelectorAll(INTERACTIVE).length > 0;
        target.setAttribute("role", operable ? "group" : "img");
        target.auiNamed.role = true;
    }
}

function unname(target) {
    const { own, labeled, role } = target.auiNamed;
    delete target.auiNamed;
    if (labeled && own) target.setAttribute("aria-label", own);
    else if (labeled) target.removeAttribute("aria-label");
    target.removeAttribute("aria-description");
    if (role) target.removeAttribute("role");
}

function hideFromScreenReaders(node, on) {
    const root = node.auiSpokenRoot ?? node.auiHiddenRoot ?? node.auiFrameBox ?? node;
    if (!on && !root.auiUnspoken) return;
    if (on) root.setAttribute("aria-hidden", "true");
    else root.removeAttribute("aria-hidden");
    root.auiUnspoken = on;
    // Not a root that takes no focus: a tabindex of -1 would let a click focus it.
    const focusable = INTERACTIVE_TAGS.includes(root.tagName.toLowerCase()) || tabStop(root) !== null;
    for (const control of [...(focusable ? [root] : []), ...root.querySelectorAll(INTERACTIVE)]) {
        if (isUnspoken(control)) {
            if (control.auiTabStop !== undefined) continue;
            control.auiTabStop = tabStop(control);
            control.setAttribute("tabindex", "-1");
        } else if (control.auiTabStop !== undefined) {
            const value = control.auiTabStop;
            delete control.auiTabStop;
            setTabStop(control, value);
        }
    }
}

// Inside a view with accessibilityHidden, or one itself.
function isUnspoken(control) {
    for (let node = control; node; node = node.parentNode) if (node.auiUnspoken) return true;
    return false;
}
