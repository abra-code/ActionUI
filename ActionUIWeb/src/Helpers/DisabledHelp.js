// DisabledHelp.js: the tooltip of a disabled view.
//
// `help` is the title attribute, and it is where the ActionUI JSON says why a view is disabled. But a disabled view takes
// no pointer (theme.css, aui-disabled), so that a click reaches what is behind it, and a browser shows the tooltip of
// what is under the pointer: the view around it. While the pointer is over a disabled view with a title, the view that
// is under the pointer is lent that title.

const DISABLED = ":is(.aui-disabled, .aui-disabled-inherited)";
const TITLED = `${DISABLED}[title], ${DISABLED} [title]`;

const documentsFollowed = new WeakSet();
let lent = null; // { to, view, title, own }: the element with a lent title, the view it is of, that title, and the one it had (null: none)

export function showHelpOfDisabledViews(doc) {
    if (!doc?.addEventListener || documentsFollowed.has(doc)) return;
    documentsFollowed.add(doc);
    doc.addEventListener("pointermove", (event) => {
        if (event.pointerType !== "touch") lendHelp(event.target, event.clientX, event.clientY);
    }, { passive: true });
}

export function lendHelp(target, x, y) {
    const view = disabledViewWithHelp(target, x, y);
    const title = view?.title;
    if (lent && (lent.to !== target || lent.title !== title)) takeBack();
    if (lent || !view) return;
    lent = { to: target, view, title, own: target.getAttribute("title") ?? null };
    target.setAttribute("title", title);
}

function takeBack() {
    const { to, title, own } = lent;
    lent = null;
    if (to.getAttribute("title") !== title) return; // set to something else meanwhile
    if (own === null) to.removeAttribute("title");
    else to.setAttribute("title", own);
}

// The innermost disabled view with a title at the point. It need not be inside `target`: under a disabled view in a ZStack
// is the view behind it.
function disabledViewWithHelp(target, x, y) {
    const views = target?.ownerDocument?.querySelectorAll(TITLED) ?? [];
    for (let i = views.length - 1; i >= 0; i--) {
        const view = views[i];
        const { left, right, top, bottom } = view.getBoundingClientRect();
        if (x < left || x >= right || y < top || y >= bottom || view.title === "" || view.contains(target)) continue;
        // One whose title is lent already is not asked again at each move: that restyles all it holds.
        if ((lent?.to === target && lent.view === view) || isOnTop(view, x, y)) return view;
    }
    return null;
}

// Whether the view would be under the pointer if it took one: not covered, scrolled out of sight or invisible.
function isOnTop(view, x, y) {
    const own = view.style.pointerEvents;
    view.style.pointerEvents = "auto";
    const top = view.ownerDocument.elementFromPoint(x, y);
    view.style.pointerEvents = own;
    return view.contains(top);
}
