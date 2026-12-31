// ActionUIAddOn.js - what an add-on may use of ActionUI on the web, and nothing else.
//
// An add-on is an ES module in add-ons/<Name>/ that registers one or more element types when it is imported. A page
// turns it on with one import after ActionUI.js:
//
//     import { Application, Window } from "./actionui/src/ActionUI.js";
//     import "./actionui/add-ons/ActionUIRichText/ActionUIRichText.js";
//
// Static imports run before the page script, so the type is registered before the first window is built. Without the
// import, an element of that type draws the unknown-type placeholder and logs a warning.
//
// An add-on imports this file by a relative path inside the same ActionUI folder (../../src/ActionUIAddOn.js), so it
// shares the one registry the page uses. A page must load ActionUI from that folder only: a copy at another address
// would be a second registry that no window reads.
//
// The construction an add-on registers is the one the core views use (valueType, validateProperties, buildView,
// initialValue, initialStates), with one more optional field: greedyAxes(properties, node), returning
// [fillsWidth, fillsHeight], for a view that fills its proposal in SwiftUI (as a List or a TextEditor does). It is
// called when the view is built, with the validated properties and node null; a container (a node with the class
// aui-stack) is asked again on each layout pass of its stack, with its node and no properties. Only true counts.
//
// A view that applies a base View property itself (rounding its own picture, say) names it in handledBaseModifiers,
// { <propertyName>: (node, value, logger) => void }: buildView reads the property, the base modifiers skip it, and the
// function applies a value the host sets later with setElementProperty, or undefined or null to clear it.
// A view whose own properties the host may change while it is shown names them in liveProperties, with the same kind of
// function; it checks the value itself, as validateProperties is not run on it.

import { currentConfiguration } from "./Common/Configuration.js";

/** Registers a construction for an element type. A later registration of the same type replaces the earlier one. */
export { register as registerElement } from "./Common/ActionUIRegistry.js";

/**
 * The settings section the host gave for an add-on (configure({ addOns: { <name>: {...} } })), frozen, or null when
 * there is none. Read it while a view is built, not when the module loads: the host configures after its imports run,
 * and the configuration is fixed once the first window is made.
 */
export function addOnSettings(name) {
    const sections = currentConfiguration().addOns;
    return Object.hasOwn(sections, name) ? sections[name] : null;
}

/** The trust policy: whether content from an origin may use a capability (openURL, remote images, ...). */
export { allows, HOST_ORIGIN, TRUSTED, LESS_TRUSTED } from "./Common/TrustPolicy.js";

/**
 * When the web images of an element that draws Markdown load, under the host's configuration: the mode for what its
 * "remoteImages" property asks, the mode for one image, and the rule for single images to give a renderer.
 */
export { remoteImagesMode, remoteImagesModeFor, remoteImageRule } from "./Helpers/RemoteImages.js";

/** Links: wiring an anchor so it follows the trust policy and the disabled rules, as a Link view does. */
export { wireLink, linkDestination } from "./Views/Link.js";
export { isOpenedURL, pageBaseURL } from "./Helpers/URLPolicy.js";

// A text file on the page's server that a property names by its path, asked of the trust policy.
export { readPageFile } from "./Helpers/PageFile.js";

/**
 * Disabled views. A view that builds new content after a disabled state was applied calls
 * syncDisabledControls(node, isViewDisabled(node)) on it, as content added later is not reached otherwise.
 * A view that disables some of its controls by its own rules calls observeViewDisabled(node, (disabled) => ...)
 * to apply them again after a disabled state above it changes: releasing a view releases only what it disabled.
 */
export { syncDisabledControls, isViewDisabled, observeViewDisabled } from "./Common/ModifierResolver.js";

/**
 * True while a press that has closed a menu or a popover goes on. A view with a long press of its own does nothing then.
 */
export { pressIsSwallowed } from "./Helpers/PopoverPlacement.js";

/**
 * Whether the page draws the phone layout (the compact size class), and a function that calls a listener after each change
 * and returns a function that ends this.
 */
export { isCompactWidth, onCompactWidthChange } from "./Helpers/Modality.js";
