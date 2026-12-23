// Collapse.js - the `collapsed` property: a view that is taken out of the layout and stays built.
// Apple shows an EmptyView in place of such a view; here its outermost node takes a class, and the layout passes
// (ModifierResolver.js) read it as they read an EmptyView. A module of its own, with no imports, so that the menus
// can use it without a cycle through the modifier resolver.

// On the outermost node of a view that is `collapsed`: it takes no place at all (theme.css: display none).
export const COLLAPSED_CLASS = "aui-collapsed";

// Leaves an item of a toolbar or a menu out while its `hidden` or `collapsed` is on: those are lists of actions, with no
// place to keep. Returns false for any other view.
export function syncLeftOut(node) {
    const out = node.auiIsHidden === true || node.auiIsCollapsed === true;
    if (node.dataset?.auiChrome) {
        const item = node.closest?.(".aui-chrome-item");
        item?.classList.toggle("aui-chrome-hidden", out);
        if (!out && item) announceAppeared(item);
        return true;
    }
    if (node.auiMenuNodes) {
        for (const part of node.auiMenuNodes) part.classList.toggle(COLLAPSED_CLASS, out);
        return true;
    }
    return false;
}

// Marks the item of a menu that `nodes` draw (a submenu's row and its panel), and leaves it out when its element is
// authored `hidden` or `collapsed` (syncLeftOut).
export function markMenuItem(nodes, properties) {
    if (nodes.length === 0) return;
    const [node] = nodes;
    node.auiMenuNodes = nodes;
    node.auiIsHidden = properties?.hidden === true;
    node.auiIsCollapsed = properties?.collapsed === true;
    syncLeftOut(node);
}

// The onAppearActionID of the views in `root` that were in a collapsed view when they were built: they appear now, except
// those in another collapsed view.
export function announceAppeared(root) {
    const waiting = [...(root.querySelectorAll?.("[data-aui-awaits-appear]") ?? [])];
    if (root.dataset?.auiAwaitsAppear !== undefined) waiting.unshift(root);
    for (const node of waiting) node.auiAnnounceAppear?.();
}
