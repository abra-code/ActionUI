// ControlGroup.js - ControlGroup element.
// Web analog of ActionUI/Core/Elements/ControlGroup.swift.
//
// Properties: title (String, optional): the accessible name of the group; SwiftUI shows it only where a group
// collapses into a menu, which the web does not do. Children: the controls, usually Buttons and Menus.
//
// The controls sit side by side in one bezel, drawn plain, as SwiftUI draws them. On a desktop, as on macOS 27, the
// group hugs its controls in the look of a bordered Button: each control is its title and 12 on each side, a short line
// sits between controls, and a Menu shows a small chevron right after its title. On a phone, as on iOS 27.2 (the
// ControlGroup demo), it is a gray capsule 32 tall that fills the width, the controls sharing it evenly, with no lines.
// A padding on a control is not drawn inside a group (measured on macOS 27: a Button with padding "default" is the
// same width there).

import { register } from "../Common/ActionUIRegistry.js";
import { ContainerShape } from "../Common/ActionUIInsertion.js";
import { refreshExpansion } from "../Common/ModifierResolver.js";
import { buildFlatChildren } from "../Helpers/InsertionHelper.js";
import { isCompactWidth, onCompactWidthChange } from "../Helpers/Modality.js";

// A group fills the width on a phone and hugs its controls on a desktop; it follows a change of the size class, as a
// titled ColorPicker does.
function fillWidth(group) {
    const fills = isCompactWidth();
    const changed = group.classList.contains("aui-expands-w") !== fills;
    group.classList.toggle("aui-expands-w", fills);
    return changed;
}
let watchingWidth = false;
function watchWidth() {
    if (watchingWidth) return;
    watchingWidth = true;
    onCompactWidthChange(() => {
        const parents = new Set();
        for (const group of document.querySelectorAll?.(".aui-controlgroup") ?? []) {
            if (fillWidth(group) && group.parentNode) parents.add(group.parentNode);
        }
        for (const parent of parents) refreshExpansion(parent);
    });
}

register("ControlGroup", {
    valueType: "none",
    insertableContainers: { children: ContainerShape.FLAT },
    // ControlGroup.swift reads the title as a String and ignores anything else, without a warning.
    validateProperties: (properties) => ({ ...properties }),
    buildView: (element, properties, ctx) => {
        const group = document.createElement("div");
        group.className = "aui-controlgroup";
        group.setAttribute("role", "group");
        if (typeof properties.title === "string" && properties.title) group.setAttribute("aria-label", properties.title);
        buildFlatChildren(group, element, ctx);
        fillWidth(group);
        watchWidth();
        return group;
    },
});
