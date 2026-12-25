// The Diff element on the web: a line diff of two texts, as the ActionUIDiff add-on draws it on the other platforms
// (Add-ons/ActionUIDiff/Schemas/Diff.json). A page turns it on with one import after ActionUI.js:
//
//     import "./actionui/add-ons/ActionUIDiff/ActionUIDiff.js";
//
//   oldText, newText    the two sides; a side with neither a text nor a file is empty.
//   oldFile, newFile    a path from the folder of the JSON file, else read against the page, and fetched from the page's
//                       server, UTF-8 and up to 4 MB, if the trust policy allows it. The element says which file it
//                       cannot read. A side's text wins over its file.
//   contextLines        unchanged lines kept around each change (3); the rest collapse to "N unchanged lines".
//   maxRenderedLines    the lines drawn before a note says how many more there are (300).
//
// The element only shows: it has no value and fires no action of its own. The host changes any of the six properties
// with setElementProperty. A selection spans the rows, and a copy has the lines without the numbers and the markers.
// On first use the element links its stylesheets (ActionUIDiff.css beside this file, and DiffView's).

import { registerElement } from "../../src/ActionUIAddOn.js";
import { DiffConstruction } from "./DiffConstruction.js";

registerElement("Diff", DiffConstruction);

export { DiffConstruction }; // for tests
