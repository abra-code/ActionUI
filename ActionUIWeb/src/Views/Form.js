// Form.js — Form element.
// Web analog of ActionUI/Views/Form.swift (and ActionUIAndroid Views/Form.kt).
//
// A grouped form layout of rows (typically Sections, TextFields, Toggles, Pickers). On a desktop width it is
// the macOS Form: a titled row's title in a label column, its content in a content column, the Form as wide as
// its rows unless one fills (ModifierResolver.placeFormRows, theme.css). On a phone width it is the iOS
// inset-grouped column that fills the width. Like the Android port, it does not scroll on its own: SwiftUI's
// Form brings its own scroller, but here the scrolling belongs to an enclosing ScrollView (the same stance the
// renderer takes elsewhere). Form.swift declares no properties of its own (validateProperties passes through).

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
        // Reuses the vstack flex column on a phone (so Divider orientation comes for free); on a desktop
        // width .aui-form makes it a grid of the rows placeFormRows marks.
        node.className = "aui-stack aui-vstack aui-form";
        node.dataset.auiAxis = StackAxis.Vertical;
        buildFlatChildren(node, element, ctx);
        return node;
    },
});
