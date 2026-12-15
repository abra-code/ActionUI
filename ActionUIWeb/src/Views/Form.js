// Form.js — Form element.
// Web analog of ActionUI/Views/Form.swift (and ActionUIAndroid Views/Form.kt).
//
// A grouped form layout of rows (typically Sections, TextFields, Toggles, Pickers). On a desktop width it is
// the macOS Form: a titled row's title in a label column, its content in a content column, the Form as wide as
// its rows unless one fills (ModifierResolver.placeFormRows, theme.css). On a phone it is iOS's inset-grouped list
// (ModifierResolver.placePhoneFormRows): it fills what it is offered and scrolls its rows, as SwiftUI's Form does
// there. Form.swift declares no properties of its own (validateProperties passes through).

import { register } from "../Common/ActionUIRegistry.js";
import { StackAxis } from "../Common/StackAxis.js";
import { ContainerShape } from "../Common/ActionUIInsertion.js";
import { buildFlatChildren } from "../Helpers/InsertionHelper.js";

register("Form", {
    valueType: "none",
    insertableContainers: { children: ContainerShape.FLAT },

    // Mirrors Form.swift validateProperties (a pass-through).
    validateProperties: (properties) => properties,

    buildView: (element, properties, ctx) => {
        const node = document.createElement("div");
        // A vstack, so a Divider row is horizontal; theme.css makes it a grid of the rows placeFormRows marks, the
        // macOS columns on a desktop width and iOS's inset-grouped cards on a phone.
        node.className = "aui-stack aui-vstack aui-form";
        node.dataset.auiAxis = StackAxis.Vertical;
        buildFlatChildren(node, element, ctx);
        return node;
    },
});
