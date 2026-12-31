// When an element that draws Markdown (RichText, Chat) fetches the web images in it, under the
// host's configuration: its default, its limit and its image origins (Common/Configuration.js).
//
// On the web an image on the page's own server counts as a web image like any other, since the
// browser fetches it the same way. That server holds the app's resources, so its images load at
// once where others wait for a click, as an image origin the host named does.

import { currentConfiguration, isRemoteImageOrigin, REMOTE_IMAGES } from "../Common/Configuration.js";
import { pageBaseURL } from "./URLPolicy.js";

const stricter = (a, b) => (REMOTE_IMAGES.indexOf(a) >= REMOTE_IMAGES.indexOf(b) ? a : b);

/**
 * What an element does whose "remoteImages" property gave `asked`: "automatic", "on-click" or "never". undefined
 * is no property, so the host's default; another value that is none of the three names, null too, is "on-click", so
 * a misspelling never turns into loading at once. The host's limit holds for all of them.
 */
export function remoteImagesMode(asked) {
    const { trust } = currentConfiguration();
    const mode = asked === undefined ? trust.remoteImages : (REMOTE_IMAGES.includes(asked) ? asked : "on-click");
    return stricter(mode, trust.remoteImagesLimit);
}

/**
 * The same for the one image at `address` (read against the page when relative): "automatic" in the place of
 * "on-click" when it comes from the page's own server or from one of the host's image origins. "never" stays.
 */
export function remoteImagesModeFor(asked, address) {
    const mode = remoteImagesMode(asked);
    if (mode !== "on-click") return mode;
    return isOwnOrigin(address) || isRemoteImageOrigin(absolute(address)) ? "automatic" : mode;
}

/**
 * The rule for single images of an element whose property gave `asked`: called with an address, it returns
 * "automatic" for an image that loads at once where the element holds images for a click, and undefined for the
 * others. null where there is nothing to say: the element loads all images or none.
 */
export function remoteImageRule(asked) {
    if (remoteImagesMode(asked) !== "on-click") return null;
    return (address) => (remoteImagesModeFor(asked, address) === "automatic" ? "automatic" : undefined);
}

function absolute(address) {
    try {
        return new URL(String(address), pageBaseURL()).href;
    } catch {
        return "";
    }
}

// Whether `address` is on the page's own server, over http or https. A page from a file has no server. The server is
// the one of the page's location: its base, which relative addresses start from, may be on another (<base href>).
function isOwnOrigin(address) {
    try {
        const base = pageBaseURL();
        const url = new URL(String(address), base);
        const own = globalThis.location?.origin ?? new URL(base).origin;
        return (url.protocol === "https:" || url.protocol === "http:") && url.origin === own;
    } catch {
        return false;
    }
}
