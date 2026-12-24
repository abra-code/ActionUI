// PageFile.js - a text file a view's property names by its path (a Diff's oldFile). The web has no files of its own, so
// a path is read against the page and fetched from the page's server, as a LoadableView's filePath is, and nowhere else.
//
// The trust policy is asked first, as on the other platforms ({ capability: "readLocalFile", path }, the path as the
// absolute address). ActionUI's own policy refuses less-trusted content: the request carries the visitor's cookies, so
// the file may be the visitor's own data.

import { allows, isOnPageServer } from "../Common/TrustPolicy.js";
import { fetchWithTimeLimit, readUTF8Text } from "./JSONLimits.js";
import { pageBaseURL } from "./URLPolicy.js";

/**
 * The text of the file at `path`, for content of `origin`: pass the view's ctx.origin, as content without one counts as
 * the host's own. Rejects with an Error that says why when it is on another
 * server, refused by the trust policy, not there, larger than `maximumSize` bytes, or not UTF-8.
 */
export async function readPageFile(path, { origin, logger, maximumSize = 4 * 1024 * 1024 }) {
    const base = pageBaseURL();
    let address;
    try {
        // A blank path would be the page itself, as "" is in a link; elsewhere it names no file.
        if (typeof path !== "string" || path.trim() === "") throw new Error();
        address = new URL(path, base).href;
    } catch {
        throw new Error("it is no address");
    }
    if (!isOnPageServer(address, base)) throw new Error("it is not on the page's server");
    if (!allows({ capability: "readLocalFile", path: address }, origin, logger)) throw new Error("the trust policy refuses it");
    const response = await fetchWithTimeLimit(address);
    if (!response.ok) throw new Error(`HTTP ${response.status}`);
    if (response.url && !isOnPageServer(response.url, base)) throw new Error("it was redirected to another server");
    // The policy was asked about `address`; the text comes from where a redirect led, so it is asked about that too.
    if (response.url && response.url !== address && !allows({ capability: "readLocalFile", path: response.url }, origin, logger)) {
        throw new Error(`it was redirected to ${response.url}, and the trust policy refuses it`);
    }
    return readUTF8Text(response, maximumSize);
}
