// Section.js — Section element.
// Web analog of ActionUI/Views/Section.swift (and ActionUIAndroid Views/Section.kt).
//
// A named group of rows within a Form or other container: an optional `header`
// label above a leading-aligned column of `children`. The header is styled like
// a list-section label (small, secondary), matching the Android titleSmall/
// onSurfaceVariant rendering; in a Form it is the platform's (theme.css: plain
// body text on a desktop, iOS's larger semibold header on a phone). SwiftUI's footer is not modeled by this element
// on any platform. The template/setElementRows data-driven mode is deferred
// with the insertion API — only `children` renders.
//
// In a stack, a Section with no header is a Group instead: its children are the stack's own (buildView).
//
// Properties: header (String → the section label; absent/non-string omits it).

import { buildElementView, register } from "../Common/ActionUIRegistry.js";
import { StackAxis } from "../Common/StackAxis.js";
import { ContainerShape } from "../Common/ActionUIInsertion.js";
import { buildFlatChildren } from "../Helpers/InsertionHelper.js";

// The views that lay out a headerless Section's children as their own.
const STACK_TYPES = new Set(["HStack", "VStack", "ZStack", "LazyHStack", "LazyVStack"]);

register("Section", {
    valueType: "none",
    insertableContainers: { children: ContainerShape.FLAT },

    // Mirrors Section.swift validateProperties (warning text included verbatim).
    validateProperties: (properties, logger) => {
        const validated = { ...properties };
        if (validated.header !== undefined && typeof validated.header !== "string") {
            logger.log("Section header must be a String; ignoring", "warning");
            delete validated.header;
        }
        return validated;
    },

    buildView: (element, properties, ctx) => {
        // In a stack, a Section with no header lays out its children as the stack's own, as a Group does (measured
        // on macOS and iOS: section-hstack-children); Android's stackSlots reads it the same way. In a Form or a
        // List, or with a header, it is a column of rows.
        if (typeof properties.header !== "string" && STACK_TYPES.has(ctx.viewParentType)) {
            const node = document.createElement("div");
            node.className = "aui-group";
            // Like a Group, it passes the stack on to its children, so a Section or a Group in it lays out as the
            // stack's own too (as Android's stackSlots flattens them).
            const groupCtx = { ...ctx, parentType: ctx.viewParentType };
            groupCtx.build = (child) => buildElementView(child, groupCtx);
            buildFlatChildren(node, element, groupCtx);
            return node;
        }
        const node = document.createElement("section");
        node.className = "aui-stack aui-vstack aui-section";
        node.dataset.auiAxis = StackAxis.Vertical;

        if (typeof properties.header === "string") {
            const header = document.createElement("span");
            header.className = "aui-section-header";
            header.textContent = properties.header;
            node.appendChild(header);
        }
        // The optional header is not a tracked child, so insertions land after it.
        buildFlatChildren(node, element, ctx);
        return node;
    },
});
