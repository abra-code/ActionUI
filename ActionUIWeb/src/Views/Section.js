// Section.js — Section element.
// Web analog of ActionUI/Views/Section.swift (and ActionUIAndroid Views/Section.kt).
//
// A named group of rows within a Form or other container: an optional `header`
// label above a leading-aligned column of `children`. The header is styled like
// a list-section label (small, secondary), matching the Android titleSmall/
// onSurfaceVariant rendering; in a Form it is the platform's (theme.css: plain
// body text on a desktop, iOS's larger semibold header on a phone). SwiftUI's footer is not modeled by this element
// on any platform.
//
// In a stack, a Section with no header is a Group instead: its children are the stack's own (buildView).
//
// Properties: header (String → the section label; absent/non-string omits it).

import { buildElementView, register } from "../Common/ActionUIRegistry.js";
import { StackAxis } from "../Common/StackAxis.js";
import { ContainerShape } from "../Common/ActionUIInsertion.js";
import { buildFlatChildren } from "../Helpers/InsertionHelper.js";
import { renderTemplateRows } from "../Helpers/TemplateHelper.js";
import { isCompactWidth } from "../Helpers/Modality.js";

// The views that lay out a headerless Section's children as their own.
const STACK_TYPES = new Set(["HStack", "VStack", "ZStack", "LazyHStack", "LazyVStack"]);
const VERTICAL_STACK_TYPES = new Set(["VStack", "LazyVStack"]);

register("Section", {
    valueType: "none",
    insertableContainers: { children: ContainerShape.FLAT },
    // The rows of the `template` mode (none until the host sets them).
    initialStates: () => ({ content: [] }),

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
        // A `template` takes precedence over static children; its rows follow the header, as the children do.
        const template = element.template();
        const addChildren = (node, childCtx, options) => (template
            ? renderTemplateRows(node, element, template, childCtx, options) : buildFlatChildren(node, element, childCtx, options));
        // In a stack, a Section with no header lays out its children as the stack's own, as a Group does (measured
        // on macOS and iOS: section-hstack-children); Android's stackSlots reads it the same way. In a Form or a
        // List, or with a header, it is a column of rows.
        // On a phone a Section with a header in a vertical stack lays out the same way, its header a plain Text before
        // its children, the stack spacing between them (iOS 27.2, the Section demo: the header, its Text and the Text
        // before the Section evenly spaced in the stack, the header in the body style). It is chosen when the view is
        // built; a later change of the size class leaves it.
        const phoneHeader = typeof properties.header === "string" && VERTICAL_STACK_TYPES.has(ctx.viewParentType)
            && isCompactWidth();
        if ((typeof properties.header !== "string" && STACK_TYPES.has(ctx.viewParentType)) || phoneHeader) {
            const node = document.createElement("div");
            node.className = "aui-group";
            if (phoneHeader) {
                const header = document.createElement("span");
                header.className = "aui-text aui-section-header-text";
                header.textContent = properties.header;
                node.appendChild(header);
            }
            // Like a Group, it passes the stack on to its children, so a Section or a Group in it lays out as the
            // stack's own too (as Android's stackSlots flattens them).
            const groupCtx = { ...ctx, parentType: ctx.viewParentType };
            groupCtx.build = (child) => buildElementView(child, groupCtx);
            addChildren(node, groupCtx);
            return node;
        }
        // Among a List's children, its children are the List's own rows, each selectable by its id, under its header,
        // which is no row (measured on iOS 27.2 and macOS 27; Android, Linux and Windows do the same). Its node holds
        // them and draws nothing itself (theme.css), so the List's rows and the Section's insertions stay as they are.
        if (ctx.viewParentType === "List" && typeof ctx.listRows === "function") {
            const node = document.createElement("div");
            node.className = "aui-list-rows aui-list-section";
            if (typeof properties.header === "string") {
                const header = document.createElement("div");
                header.className = "aui-section-header";
                header.textContent = properties.header;
                node.appendChild(header);
                // In a selectable List (a listbox) the Section is a group of its options, named by its header.
                node.setAttribute("role", "group");
                node.setAttribute("aria-label", properties.header);
            }
            // A template's rows have no id to select them by, nor have the rows a row's view gives the List (a Group's
            // children, id 0 as every element of a template's).
            if (template) {
                const listRows = ctx.listRows;
                ctx.listRows = (view) => listRows(view, null);
            }
            addChildren(node, ctx, { wrap: ctx.listRows });
            return node;
        }
        // Anywhere else its children are laid out in it: a Group in it is not rows of a List around it.
        ctx.listRows = undefined;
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
        addChildren(node, ctx);
        return node;
    },
});
