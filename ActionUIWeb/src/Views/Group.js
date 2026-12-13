// Group.js — Group element.
// Web analog of ActionUI/Views/Group.swift and ActionUIAndroid Views/Group.kt.
//
// A transparent passthrough container: it groups its `children` without imposing
// any layout of its own - the children participate in the *parent's* layout
// directly, exactly as SwiftUI's Group (which has no geometry) and Android's
// passthrough Group do. The web realizes this with CSS `display:contents`
// (.aui-group in theme.css): the group box generates no box, so its children flow
// into the enclosing stack/grid as if the Group were not there.
//
// A Group's padding and frame (with the background, corner radius, opacity and effects the frame box carries) go on
// each child, as SwiftUI applies them to each child: each child gets its own frame box. Without padding or a frame,
// that paint is not honored, as the Group node draws nothing; wrap the children in a VStack/HStack to decorate them
// as a unit. A Group nested in a framed Group gets one box around all its children, where SwiftUI frames each.
//
// Deferral: the data-driven `template` / setElementRows mode is deferred with the
// insertion API, as on the stacks and lazy grids - only `children` renders today.

import { register } from "../Common/ActionUIRegistry.js";
import { ContainerShape } from "../Common/ActionUIInsertion.js";
import { buildFlatChildren } from "../Helpers/InsertionHelper.js";
import { needsFrameBox, wrapWithFrameBox } from "../Common/ModifierResolver.js";

register("Group", {
    valueType: "none",
    insertableContainers: { children: ContainerShape.FLAT },

    // Group.swift declares no properties; validateProperties passes through.
    validateProperties: (properties) => properties,

    buildView: (element, properties, ctx) => {
        // A Group among a List's children is one row of the List, so a Section in it, which learns the List as its
        // parent through the Group, is laid out in that row, not as rows of the List inside it (List.js, Section.js).
        ctx.listRows = undefined;
        const node = document.createElement("div");
        node.className = "aui-group";
        // SwiftUI applies a Group's padding and frame to each child, which then sits in the parent's layout (measured
        // on macOS: group-padding-per-child, group-frame-per-child), so each child gets its own frame box with them,
        // a child the host inserts later too (the binding's wrap). The runtime paint and effect appliers reach every
        // box (auiPaintsChildren), and the Group's tap, hover, drop, help and context menu are wired on each box
        // (applyViewModifiers, then node.auiWireChild for a child inserted later), as SwiftUI makes each child a target.
        if (!needsFrameBox(properties)) {
            buildFlatChildren(node, element, ctx);
            return node;
        }
        const wrap = (child) => {
            const box = wrapWithFrameBox(child, node, properties, ctx.logger);
            delete node.auiFrameBox;
            // An EmptyView stays empty in its box, as buildElementView marks a framed one.
            if (child.classList.contains("aui-empty") || child.classList.contains("aui-wraps-empty")) box.classList.add("aui-wraps-empty");
            node.auiWireChild?.(box);
            return box;
        };
        node.auiPaintsChildren = true;
        buildFlatChildren(node, element, ctx, { wrap });
        return node;
    },
});
