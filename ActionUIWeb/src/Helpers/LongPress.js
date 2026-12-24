// LongPress.js - what a touch has to do to be a long press: to stay for a time, more or less where it began. For the
// `contextMenu` modifier (ContextMenuModifier.js).

/** How long, in milliseconds: the convention of the platforms. */
export const LONG_PRESS_MS = 500;

// A finger that lies on the screen still moves a little, as its area changes. The long press of UIKit and SwiftUI allows
// 10 points as well.
const ALLOWED_MOVEMENT = 10;

/**
 * For the touchstart of a press: a function that tells of a later touchmove whether the finger has left the place. A second
 * finger counts as that too: two of them pinch or scroll, also while the first one keeps still.
 */
export function touchPlace(event) {
    const start = event.touches?.[0];
    return (moved) => {
        const now = moved.touches?.[0];
        if (!start || !now || moved.touches.length > 1) return true;
        return Math.hypot(now.clientX - start.clientX, now.clientY - start.clientY) > ALLOWED_MOVEMENT;
    };
}

/**
 * Calls `end` when a second finger touches the page. It can be on another view, and the one with the press would hear nothing
 * of it while both keep still. Returns a function that ends the watch.
 */
export function watchForSecondFinger(end) {
    const touched = (event) => { if (event.touches?.length > 1) end(); };
    document.addEventListener("touchstart", touched, { capture: true, passive: true });
    return () => document.removeEventListener("touchstart", touched, { capture: true });
}
