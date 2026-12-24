// WidthForHeight.js - the width of a picture scaled to fit where no width is offered: in a horizontal ScrollView or a
// LazyHStack. SwiftUI offers it the height there and it answers with the width that keeps its proportions; CSS gives it the
// width of its file, whatever the height, so a frame around a picture that had shrunk had empty bands at its sides.
//
// CSS settles widths before heights, so the width is set once the height is known, and again whenever that changes.

// Between the picture and what scrolls, these offer it a width.
const OFFERS_WIDTH = ".aui-scroll-vertical, .aui-lazyvstack, .aui-lazyvgrid, .aui-list, .aui-form, .aui-table, .aui-grid";
const FRAME_WIDTHS = ["width", "idealWidth", "maxWidth"];

// Whether no view around `node` offers it a width, up to the LazyHStack or horizontal ScrollView it is in.
export function hasNoWidthOffered(node) {
    for (let view = node.parentNode; view?.classList; view = view.parentNode) {
        if (view.classList.contains("aui-lazyhstack") || view.classList.contains("aui-scroll-horizontal")) return true;
        if (view.matches(OFFERS_WIDTH)) return false;
        const frame = view.auiBoxPass?.properties?.frame;
        if (typeof frame === "object" && frame !== null && FRAME_WIDTHS.some((key) => frame[key] !== undefined)) return false;
    }
    return false;
}

// `node` shows `img`, scaled to fit. Returns a function that ends it.
export function followHeight(node, img) {
    const fit = () => {
        const height = node.clientHeight;
        if (!(height > 0 && img.naturalWidth > 0 && img.naturalHeight > 0) || !hasNoWidthOffered(node)) {
            if (node.style.contain === "size") {
                node.style.contain = "";
                node.style.containIntrinsicSize = "";
            }
            return;
        }
        // Its height still asks for the file's: it must not follow the width set here, or it could not grow again.
        node.style.contain = "size";
        node.style.containIntrinsicSize = `${height * img.naturalWidth / img.naturalHeight}px ${img.naturalHeight}px`;
    };
    const observer = new ResizeObserver(fit);
    observer.observe(node);
    img.addEventListener("load", fit);
    return () => {
        observer.disconnect();
        img.removeEventListener("load", fit);
        node.style.contain = "";
        node.style.containIntrinsicSize = "";
    };
}
