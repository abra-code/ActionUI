// dom-stub.mjs — a minimal DOM / window shim for the node:test suite.
//
// ActionUIWeb has no build step and zero runtime dependencies; the tests follow
// suit and add zero third-party dependencies (the only "dependency" is the Node.js
// runtime itself - see test/README.md). This stub covers the slice of the DOM the
// renderer actually touches: element `style`, `classList`, `dataset`, `append` /
// `appendChild` / `insertBefore`, `addEventListener`, `set/get/removeAttribute`, `focus` /
// `blur` (tracked via `document.activeElement`), and a no-op `querySelector`,
// plus a `document` (createElement + visibilitychange events), a `window`
// (matchMedia + pagehide events), and a `ResizeObserver` that never auto-fires (a
// test drives it via the controller's `fireResize`).
//
// matchMedia is controllable, mirroring `fireResize`: it resolves a
// `prefers-reduced-motion` query against `setReducedMotion(on)` and a
// `min-width` / `max-width` query against `setViewportWidth(px)` (default a wide
// 1024, so compact-width branches are off unless a test opts in), a `max-height`
// one against `setViewportHeight(px)` (768) and `pointer: coarse` against
// `setCoarsePointer(on)` (a mouse). This lets the
// pure modality predicates (Helpers/Modality.js) be exercised headlessly.
//
// It is intentionally NOT a real DOM: there is no layout, no rendering, no CSSOM.
// The tests assert DOM *mutations* (which styles/classes/attributes/listeners a
// function sets), not pixels or computed layout - that is what the renderer's logic
// is, and what a unit test can pin down. For real rendering/animation/layout you need
// a browser (a future, optional Playwright tier). If hand-stubbing ever gets tedious,
// jsdom drops in as a single devDependency with no test changes.

// The currently-focused stub element (the analog of document.activeElement), set by
// el.focus() and exposed via documentShim.activeElement. Reset per installDom.
let focusedElement = null;

// Removes a node from whatever parent currently holds it, so an insert can re-add it.
// The node's STRUCTURE, stored as properties here but never an attribute in a real
// DOM - see getAttribute below. Deliberately NOT `value` / `checked`: those really are
// attributes, and `<progress>` expresses indeterminate by REMOVING `value`
// (`Views/ProgressView.js`), so guarding them would make removeAttribute a silent
// no-op for the one element that most needs it - a test asserting indeterminate would
// then pass in every state.
const NODE_OWN_KEYS = new Set([
    "style", "children", "classList", "className", "parentNode", "dataset", "nodeType",
    "textContent", "tagName", "__events", "previousElementSibling",
]);

function detachNode(node) {
    const parent = node.parentNode;
    if (!parent) return;
    parent.children = parent.children.filter((n) => n !== node);
    node.parentNode = null;
}

// A fake element exposing the surface the renderer uses.
export function makeElement(tag = "div") {
    const classes = new Set();
    const events = {};
    const el = {
        tagName: String(tag).toUpperCase(),
        nodeType: 1, // an element node
        type: "",
        placeholder: "",
        value: "",
        title: "",
        textContent: "",
        // className and classList are one set of classes, as in the DOM: a class set either way is seen both ways.
        get className() { return [...classes].join(" "); },
        set className(value) {
            classes.clear();
            for (const c of String(value).split(/\s+/)) if (c) classes.add(c);
        },
        disabled: false,
        // style is a plain bag of inline props; setProperty/getPropertyValue cover the
        // CSSOM custom-property path the renderer uses (e.g. --aui-swipe-color, --aui-gauge-fill).
        style: {
            setProperty(name, val) { this[name] = val; },
            getPropertyValue(name) { return this[name] ?? ""; },
            removeProperty(name) { const old = this[name] ?? ""; delete this[name]; return old; },
        },
        dataset: {},
        children: [],
        classList: {
            add: (...names) => { for (const c of names) classes.add(c); },
            remove: (...names) => { for (const c of names) classes.delete(c); },
            toggle: (c, force) => {
                const on = force === undefined ? !classes.has(c) : !!force;
                if (on) classes.add(c); else classes.delete(c);
                return on;
            },
            contains: (c) => classes.has(c),
        },
        parentNode: null,
        // The sibling before this node among its parent's children, as List.js reads it for a selected row's neighbor.
        get previousElementSibling() {
            const siblings = el.parentNode?.children ?? [];
            const at = siblings.indexOf(el);
            return at > 0 ? siblings[at - 1] : null;
        },
        // Nearest ancestor-OR-SELF matching `selector`, which is the part of `closest` the
        // renderer depends on: ModifierResolver asks ".aui-disabled" ("is this node, or
        // anything above it, disabled?") and List.js asks a comma-separated tag list
        // ("button, input, select, textarea, a") to tell a click on a control from a click
        // on inert row content. Starting at the node ITSELF, not its parent, is what makes
        // the first question answer true for a container carrying its own `disabled`.
        // Unsupported selector shapes return null rather than throwing, matching the
        // permissive spirit of the rest of this stub.
        closest(selector) {
            if (typeof selector !== "string") return null;
            const parts = selector.split(",").map((s) => s.trim()).filter(Boolean);
            // A class set either way counts: through classList, or by assigning className
            // (which is how most views name their root node).
            const hasClass = (n, cls) => !!n.classList?.contains(cls)
                || (typeof n.className === "string" && n.className.split(/\s+/).includes(cls));
            const matches = (n) => parts.some((part) => (part.startsWith(".")
                ? hasClass(n, part.slice(1))
                : n.tagName === part.toUpperCase()));
            for (let n = el; n; n = n.parentNode) {
                if (matches(n)) return n;
            }
            return null;
        },
        // True for the node itself and for any descendant, as in the DOM.
        contains(other) {
            for (let n = other; n; n = n.parentNode) {
                if (n === el) return true;
            }
            return false;
        },
        // Attributes are plain properties on the node, which is enough for the
        // renderer (it only ever sets and clears them) and lets a test read one back
        // as either `node.id` or `node.getAttribute("id")`.
        // The tabindex attribute and the tabIndex property are one value, a number in the property.
        setAttribute(key, val) { if (key === "tabindex") el.tabIndex = Number(val); else el[key] = val; },
        // ATTRIBUTES only. The stub keeps them as plain properties, so a naive lookup
        // would also answer for the node's own machinery - `getAttribute("style")`
        // returning the style OBJECT, `getAttribute("children")` an array - which is
        // not what any caller means and would quietly pass a wrong assertion.
        getAttribute(key) {
            if (NODE_OWN_KEYS.has(key)) return null;
            // A boolean attribute: present ("") when on, absent (null) when off, as in a browser.
            if (key === "disabled") return el.disabled === true ? "" : null;
            if (key === "tabindex") return el.tabIndex === undefined ? null : String(el.tabIndex);
            const v = el[key];
            return v === undefined || typeof v === "function" ? null : v;
        },
        // Needed by any element that clears an attribute to express a state - a
        // ProgressView drops `value` to become indeterminate - so without it the
        // stub threw on rendering one at all.
        removeAttribute(key) { if (!NODE_OWN_KEYS.has(key)) delete el[key === "tabindex" ? "tabIndex" : key]; },
        // Inserting a node that already has a parent MOVES it: the real DOM detaches it
        // from the old parent first, and code that reparents a node (NavigationStack moves
        // one persistent-toolbar node between panes) relies on that to keep exactly one
        // live node per element id. Without the detach the stub reported the node in every
        // pane it had ever been in, so a one-instance assertion failed no matter what the
        // renderer did - it could not tell a correct move from a per-pane copy.
        append(...nodes) { nodes.forEach((n) => { if (n) { detachNode(n); n.parentNode = el; el.children.push(n); } }); },
        appendChild(node) { if (node) { detachNode(node); node.parentNode = el; el.children.push(node); } return node; },
        insertBefore(node, ref) {
            if (!node) return node;
            if (node === ref) return node; // the real DOM makes this a no-op
            detachNode(node);
            node.parentNode = el;
            const i = ref ? el.children.indexOf(ref) : -1;
            if (i < 0) el.children.push(node); else el.children.splice(i, 0, node);
            return node;
        },
        replaceChildren(...nodes) {
            el.children.forEach((n) => { if (n && n.parentNode === el) n.parentNode = null; });
            nodes.forEach((n) => { if (n) detachNode(n); });
            nodes.forEach((n) => { if (n) n.parentNode = el; });
            el.children = nodes;
        },
        remove() {
            const parent = el.parentNode;
            if (parent) { parent.children = parent.children.filter((n) => n !== el); el.parentNode = null; }
        },
        // Text nodes are children here too, so childNodes is the children list (the RichText image view).
        get childNodes() { return el.children; },
        removeChild(node) {
            if (!el.children.includes(node)) throw new Error("removeChild: not a child");
            detachNode(node);
            return node;
        },
        addEventListener(name, fn) { (events[name] ||= new Set()).add(fn); },
        removeEventListener(name, fn) { events[name]?.delete(fn); },
        focus() { focusedElement = el; },          // tracked via document.activeElement
        blur() { if (focusedElement === el) focusedElement = null; },
        querySelector() { return null; },
        // Minimal descendant query: class (".foo") or tag selectors. Enough
        // for List's children-mode applySelectionStyles (querySelectorAll(".aui-list-row")).
        querySelectorAll(selector) {
            // A comma-separated list of those too (ModifierResolver's "button, input, textarea, select").
            const parts = typeof selector === "string" ? selector.split(",").map((part) => part.trim()).filter(Boolean) : [];
            // An attribute presence selector ("[data-aui-id]") matches a dataset entry, which is how views set them.
            const datasetKey = (part) => part.slice(6, -1).replace(/-([a-z])/g, (_, c) => c.toUpperCase());
            const matches = (n) => parts.some((part) => {
                if (part.startsWith(".")) return typeof n.className === "string" && n.className.split(/\s+/).includes(part.slice(1));
                if (part.startsWith("[data-") && part.endsWith("]")) return n.dataset?.[datasetKey(part)] !== undefined;
                if (part === "[tabindex]") return n.tabIndex !== undefined;
                if (part === "*") return true;
                // A tag with one class ("a.aui-link").
                const dot = part.indexOf(".");
                if (dot > 0) {
                    return n.tagName === part.slice(0, dot).toUpperCase()
                        && typeof n.className === "string" && n.className.split(/\s+/).includes(part.slice(dot + 1));
                }
                return n.tagName === part.toUpperCase();
            });
            const out = [];
            const walk = (n) => { for (const c of n.children) { if (matches(c)) out.push(c); walk(c); } };
            walk(el);
            return out;
        },
        // The element's own listener sets, reachable from a descendant so `fire` can
        // walk up and bubble. Not a DOM property - the real DOM keeps this private.
        __events: events,
        // --- test helpers (not part of the DOM API) ---
        // `fire` dispatches on this element and then walks UP the parent chain, the way
        // a real DOM event bubbles. Bubbling is what makes a nested-handler test honest:
        // a Button inside a container that also carries an actionID triggers BOTH
        // listeners in a browser, so a stub that only ever fired locally could neither
        // see that double dispatch nor prove a guard against it. `stopPropagation()`
        // ends the walk, as in the DOM. Pass `{ bubbles: false }` for the events that
        // genuinely do not bubble (focus, blur).
        //
        // stopPropagation() ends the walk at the end of the CURRENT node's listeners, as
        // in the DOM: the remaining listeners on that node still run, only ancestors are
        // skipped. (Skipping the rest of the current node's listeners too would be
        // stopImmediatePropagation, which nothing here needs.)
        //
        // preventDefault is a no-op that records itself. It exists because bubbling made
        // ancestor handlers reachable from a descendant `fire` for the first time, and
        // several of them call it (Views/List.js, Views/NavigationStack.js,
        // Helpers/ContextMenuModifier.js). Without it those handlers would throw on an
        // event this stub synthesized rather than on anything the renderer did wrong.
        fire(name, ev = {}) {
            const { bubbles = true, ...rest } = ev;
            let propagating = true;
            // preventDefault goes BEFORE the spread so a caller-supplied spy still wins -
            // several tests pass one and assert it was called. stopPropagation goes AFTER,
            // because the walk below depends on it and a caller must not be able to
            // substitute one that does not stop anything.
            const event = {
                target: el,
                defaultPrevented: false,
                preventDefault() { event.defaultPrevented = true; },
                ...rest,
                stopPropagation() { propagating = false; },
            };
            for (let n = el; n; n = n.parentNode) {
                const handlers = n.__events?.[name];
                if (handlers) {
                    event.currentTarget = n;
                    [...handlers].forEach((fn) => fn(event));
                }
                if (!bubbles || !propagating) break;
            }
            return event;
        },
        listenerCount(name) { return events[name] ? events[name].size : 0; },
    };
    return el;
}

// A minimal ResizeObserver stub: it records observed targets and the callback but
// never fires on its own (real layout is a browser concern), so code guarded by
// `typeof ResizeObserver !== "undefined"` builds without auto-resizing - e.g. the
// Table never auto-fills, NavigationSplitView/TabView stay expanded - until a test
// explicitly drives it via the controller's `fireResize`.
class ResizeObserverStub {
    constructor(callback) {
        this.callback = callback;
        this.targets = [];
        ResizeObserverStub.instances.push(this);
    }
    observe(target) { this.targets.push(target); }
    unobserve(target) { this.targets = this.targets.filter((t) => t !== target); }
    disconnect() { this.targets = []; }
}
ResizeObserverStub.instances = [];

// Installs `global.document` and `global.window`, returning a controller the test
// uses to drive and inspect them. Call once per test for isolation.
export function installDom() {
    const created = [];
    let visibility = "visible";
    let reducedMotion = false;
    let viewportWidth = 1024; // a wide (desktop) default: compact-width queries are false unless a test opts in
    let viewportHeight = 768;
    let coarsePointer = false; // a mouse unless a test opts into touch
    ResizeObserverStub.instances = []; // reset for isolation
    focusedElement = null;             // reset focus tracking

    const makeTarget = () => {
        const events = {};
        return {
            api: {
                addEventListener(name, fn) { (events[name] ||= new Set()).add(fn); },
                removeEventListener(name, fn) { events[name]?.delete(fn); },
            },
            fire(name, ev = {}) { [...(events[name] || [])].forEach((fn) => fn(ev)); },
            count(name) { return events[name] ? events[name].size : 0; },
        };
    };
    const docTarget = makeTarget();
    const winTarget = makeTarget();

    const documentShim = {
        ...docTarget.api,
        get visibilityState() { return visibility; },
        get activeElement() { return focusedElement; },
        createElement(tag) { const el = makeElement(tag); created.push(el); return el; },
        // SVG elements (Gauge): the namespace is not modeled.
        createElementNS(_namespace, tag) { const el = makeElement(tag); created.push(el); return el; },
        // A text node (markdown in a Text, RichText): an element named "#text" with nodeType 3 and its characters in
        // data, as the RichText find code reads them.
        createTextNode(text) {
            const el = makeElement("#text");
            el.textContent = String(text);
            el.nodeType = 3;
            Object.defineProperty(el, "data", { get: () => el.textContent, set: (value) => { el.textContent = String(value); } });
            return el;
        },
    };
    const windowShim = {
        ...winTarget.api,
        matchMedia(query) { return { matches: evaluateMedia(query) }; },
    };

    // Resolve the slice of media queries the renderer asks about: reduced-motion
    // against the flag, min/max-width and max-height against the current viewport,
    // and pointer against the touch flag. A comma list matches when one of its
    // queries does, and a query joined by "and" when all of its features do.
    // Anything else is treated as not matching.
    function evaluateFeature(feature) {
        if (feature.includes("reduced-motion")) return reducedMotion;
        if (feature.includes("pointer: coarse")) return coarsePointer;
        const maxHeight = feature.match(/max-height:\s*(\d+)/);
        if (maxHeight) return viewportHeight <= Number(maxHeight[1]);
        const max = feature.match(/max-width:\s*(\d+)/);
        if (max) return viewportWidth <= Number(max[1]);
        const min = feature.match(/min-width:\s*(\d+)/);
        if (min) return viewportWidth >= Number(min[1]);
        return false;
    }
    function evaluateMedia(query) {
        return query.split(",").some((one) => one.split(" and ").every((feature) => evaluateFeature(feature)));
    }

    global.document = documentShim;
    global.window = windowShim;
    global.ResizeObserver = ResizeObserverStub;

    return {
        created,
        document: documentShim,
        window: windowShim,
        // Fire any ResizeObserver observing `target` with a content-box `width`,
        // driving the width-class collapse code (NavigationSplitView / TabView).
        fireResize: (target, width) => {
            for (const obs of ResizeObserverStub.instances) {
                if (obs.targets.includes(target)) obs.callback([{ target, contentRect: { width } }], obs);
            }
        },
        findCreated: (pred) => created.find(pred),
        fireDocument: (name, ev) => docTarget.fire(name, ev),
        fireWindow: (name, ev) => winTarget.fire(name, ev),
        documentListenerCount: (name) => docTarget.count(name),
        windowListenerCount: (name) => winTarget.count(name),
        setVisibility: (state) => { visibility = state; },
        setReducedMotion: (on) => { reducedMotion = on; },
        setViewportWidth: (px) => { viewportWidth = px; },
        setViewportHeight: (px) => { viewportHeight = px; },
        setCoarsePointer: (on) => { coarsePointer = on; },
    };
}

// A recording logger matching the renderer's `{ log(message, level) }` shape, with
// helpers to assert messages by level/substring.
export function makeLogger() {
    const messages = [];
    return {
        messages,
        log(message, level = "info") { messages.push({ message, level }); },
        warned(substr) { return messages.some((m) => m.level === "warning" && m.message.includes(substr)); },
        warningCount() { return messages.filter((m) => m.level === "warning").length; },
    };
}
