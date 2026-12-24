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

import { register } from "../Common/ActionUIRegistry.js";
import { ContainerShape } from "../Common/ActionUIInsertion.js";
import { buildFlatChildren } from "../Helpers/InsertionHelper.js";
import { renderTemplateRows } from "../Helpers/TemplateHelper.js";
import { holdsOneView, needsFrameBox, wrapWithFrameBox } from "../Common/ModifierResolver.js";

register("Group", {
    valueType: "none",
    insertableContainers: { children: ContainerShape.FLAT },
    // The rows of the `template` mode (none until the host sets them).
    initialStates: () => ({ content: [] }),

    // Group.swift declares no properties; validateProperties passes through.
    validateProperties: (properties) => properties,

    buildView: (element, properties, ctx) => {
        // Among a List's children, or in a Section that gives the List its rows (Section.js passes the List's rows on
        // only then), its children are the List's own rows, each selectable by its id, with nothing between them and
        // the rows around it (measured on iOS 27.2: List.groupSelect; Android, Linux and Windows do the same). A
        // Section or a Group in it is the List's too: it learns the List as its parent through this one. Its node holds
        // them and draws nothing (theme.css), as a Section's does. Anywhere else, a Section in it is laid out in the
        // Group's place, not as rows of a List around it.
        const listRows = (ctx.viewParentType === "List" || ctx.viewParentType === "Section") && typeof ctx.listRows === "function"
            ? ctx.listRows : null;
        const template = element.template();
        if (!listRows) ctx.listRows = undefined;
        // A template's rows have no id to select them by, nor have the rows a row's view gives the List (a Section's
        // children, id 0 as every element of a template's).
        else if (template) ctx.listRows = (view) => listRows(view, null);
        const node = document.createElement("div");
        node.className = listRows ? "aui-list-rows aui-list-group" : "aui-group";
        // SwiftUI applies a Group's padding and frame to each child, which then sits in the parent's layout (measured
        // on macOS: group-padding-per-child, group-frame-per-child), so each child gets its own frame box with them,
        // a child the host inserts later too (the binding's wrap). The runtime paint and effect appliers reach every
        // box (auiPaintsChildren), and the Group's tap, hover, drop, help and context menu are wired on each box
        // (applyViewModifiers, then node.auiWireChild for a child inserted later), as SwiftUI makes each child a target.
        // In a List, the row holds the child's box.
        const framed = needsFrameBox(properties);
        // A `template` takes precedence over static children; each row's view is a child as far as the above goes.
        const addChildren = (options) => (template ? renderTemplateRows(node, element, template, ctx, options) : buildFlatChildren(node, element, ctx, options));
        if (!framed && !listRows) {
            addChildren();
            return node;
        }
        const boxed = (child) => {
            const box = wrapWithFrameBox(child, node, properties, ctx.logger);
            delete node.auiFrameBox;
            // An EmptyView stays empty in its box, as buildElementView marks a framed one, and so does a collapsed view.
            holdsOneView(box, child);
            node.auiWireChild?.(box);
            box.auiBoxOfGroup = node;
            return box;
        };
        const wrap = (child, id) => {
            const view = framed ? boxed(child) : child;
            return listRows ? listRows(view, id) : view;
        };
        if (framed) {
            node.auiPaintsChildren = true;
            // In a List the boxes are in the rows (ModifierResolver paints and wires them).
            if (listRows) node.auiChildBoxes = () => [...node.children].flatMap((row) => [...(row.children ?? [])].filter((child) => child.auiBoxOfGroup === node));
        }
        addChildren({ wrap });
        return node;
    },
});
