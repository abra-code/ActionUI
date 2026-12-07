// Sources/Elements/Group+Adwaita.swift
/*
 Group on GTK: its children laid out as its parent stack's own, as SwiftUI's Group has no layout
 of its own. Measured on macOS 27 (layout parity fixtures): a Group's modifiers apply to each child,
 not to the Group as a whole, so a Group padded 10 pads each child 10 and a Group framed 50 x 30
 puts each child in a 50 x 30 frame.

 - Each child's box sits in a child box of the Group's (a ModifierBox), which takes the Group's
   padding, frame, paint, shadow, effects, opacity and hidden. The Group's own box takes none of
   them (boxModifiers) but hidden, which also takes the Group's widget, and with it the children,
   out of the accessibility tree. Its children inherit the rest (font, foregroundStyle, disabled)
   through the Environment, as from any parent.
 - In a stack or a ZStack (a widget with a StackConfiguration or a ZStackConfiguration), the
   stack lays the child boxes out among its own children (stackChildren), with its spacing,
   Spacers and alignment. The Group's box and widget span the stack from its origin, so the child
   boxes are placed in the stack's coordinates; they measure 0 and contain no point of their own
   (passesPicks), so a click or hover beside the Group's children reaches the stack or a sibling
   before the Group, as SwiftUI's Group has no area of its own.
 - In a Grid row each child box is a cell of its own, as in SwiftUI (GridLayout; measured:
   grid-group-children-take-cells); the Group's box and widget span the Grid, as in a stack.
 - In an HSplitView or VSplitView each child box is a pane of its own, as on macOS (SplitLayout).
 - Among a List's children its children are the List's rows (List+Sections).
 - A Group in a Group (or in a headerless Section) whose children a stack or a ZStack lays out:
   the inner Group's children are that stack's own too, as in SwiftUI (measured on macOS and iOS:
   group-nested-hstack-spacer, section-group-hstack-spacer). The outer Group's child box around
   the inner Group then spans the stack, as the outer Group's box does, so the stack places the
   inner child boxes in its coordinates. Only when the outer Group applies nothing to each child
   that would move or paint that spanning box (padding, a frame, paint, a shadow, an offset, a
   rotation, a scale, a transition: GroupChildBoxMarker.passesThrough); otherwise, and in a Grid
   or a split view, the inner Group lays its children out as a VStack in its cell, as before.
 - Elsewhere (a window's root, inside another Group's child box that is not passed through) the
   Group lays its children out as a VStack with no spacing.
 - The template form shows one child per content row (setElementRows): the template shown with
   the row's data, as on Apple (syncContent).
*/

import CAdwaita

/// Attached to a Group's widget.
@MainActor
final class GroupMarker {}

let groupMarkerKey = AttachKey<GroupMarker>("actionui-group")

/// Attached to the box a Group puts around each of its children.
@MainActor
final class GroupChildBoxMarker {
    /// True when the Group applies nothing to each child that would move or paint the child box:
    /// a Group in it may then be laid out as the outer stack's children (Group.isFlattened), its
    /// child box spanning the stack. Opacity and hidden still reach the inner children, which are
    /// inside the box.
    var passesThrough = true

    /// Whether `modifiers`, a Group's, leave its child boxes passing through.
    static func passesThrough(_ modifiers: BaseModifiers) -> Bool {
        let noPadding: Bool
        switch modifiers.padding {
        case nil, .uniform(0), .edges(top: 0, leading: 0, bottom: 0, trailing: 0): noPadding = true
        default: noPadding = false
        }
        return noPadding && modifiers.frame == nil && modifiers.background == nil
            && modifiers.cornerRadius == nil && modifiers.clipShape == nil && modifiers.border == nil
            && modifiers.shadow == nil && modifiers.offset == nil && modifiers.rotationDegrees == nil
            && modifiers.scale == nil && modifiers.transition == nil
    }
}

let groupChildBoxMarkerKey = AttachKey<GroupChildBoxMarker>("actionui-group-child-box")

extension Group: ActionUIAdwaitaRenderer {
    static func makeWidget(_ node: RenderNode) -> WidgetPointer {
        let widget = StackLayout.makeStack(axis: .vertical)
        attach(GroupMarker(), to: widget, key: groupMarkerKey)
        return widget
    }

    static func update(_ widget: WidgetPointer, _ node: RenderNode) {
        // Among a List's children, its children are the List's rows (ListSections).
        if ListSections.makesRows(node) {
            ListSections.sync(widget, node, header: false)
            return
        }
        syncChildBoxes(widget, node, after: nil)
    }

    /// Puts the boxes of what `node` shows (its children, or its template instances) in child boxes
    /// of `widget`, in order after `first` (a Section's header box; nil: from the start), and applies
    /// the element's box modifiers to each (Section shares it).
    static func syncChildBoxes(_ widget: WidgetPointer, _ node: RenderNode, after first: WidgetPointer?) {
        let modifiers = BaseModifiers(node.properties)
        let trigger = BoxAnimation.trigger(node, modifiers.animation)
        var boxes: [(widget: WidgetPointer, zIndex: Double)] = []
        let passesThrough = GroupChildBoxMarker.passesThrough(modifiers)
        syncContent(node, rowsOwner: widget, insert: { child, _ in
            let box = childBox(of: child, in: widget) ?? makeChildBox(child)
            if let marker = attached(on: box, key: groupChildBoxMarkerKey), marker.passesThrough != passesThrough {
                marker.passesThrough = passesThrough
                gtk_widget_queue_resize(box)
                flatteningChanged(child)
            }
            // A new box goes in at once, as the modifiers below are applied to a box in the Group;
            // ZOrder.place puts every box in its place after.
            if gtk_widget_get_parent(box) != widget {
                gtk_widget_insert_after(box, widget, boxes.last?.widget ?? first)
            }
            // A child's box sorts by the child's zIndex (the child box takes the Group's).
            boxes.append((box, ZOrder.zIndex(of: child)))
            // Each child box keeps the trigger it saw, so a child shown for the first time does not
            // animate.
            ModifierBox.applyBoxModifiers(box, modifiers, timing: BoxAnimation.timing(modifiers.animation, trigger: trigger, box: box))
        }, remove: { child in
            let box = childBox(of: child, in: widget)
            gtk_widget_unparent(child.outerWidget)
            if let box {
                gtk_widget_unparent(box)
            }
        })
        ZOrder.place(boxes, in: widget, after: first)
    }

    /// After a child box's passesThrough changed: when `node` is a Group, whether it
    /// and the Groups nested in it are laid out as the stack's own changed. Their widgets measure
    /// differently now (0 when flattened), which a resize queued on the child box does not tell
    /// them (GTK clears the cached sizes of the widget and its ancestors only), and their children
    /// sync again, as a Spacer's or Divider's axis follows its stack (Spacer.parentAxis).
    private static func flatteningChanged(_ node: RenderNode) {
        guard attached(on: node.widget, key: groupMarkerKey) != nil else { return }
        gtk_widget_queue_resize(node.widget)
        for child in Array(node.childNodes.values) + templateRowNodes(node.widget) {
            child.setNeedsUpdate()
            flatteningChanged(child)
        }
    }

    /// The Group's own box applies none of what its child boxes do, except hidden: on the Group's
    /// widget it hides the children from assistive technologies too (ModifierBox.update), as
    /// SwiftUI's hidden does.
    static func boxModifiers(_ modifiers: BaseModifiers) -> BaseModifiers {
        var own = modifiers
        own.padding = nil
        own.frame = nil
        own.background = nil
        own.cornerRadius = nil
        own.clipShape = nil
        own.border = nil
        own.shadow = nil
        own.offset = nil
        own.rotationDegrees = nil
        own.scale = nil
        own.opacity = nil
        return own
    }

    // MARK: Layout

    /// The Group's widget inside `box`, when `box` is a Group's box (the stacks lay out its
    /// children as their own).
    static func widget(inBox box: WidgetPointer) -> WidgetPointer? {
        guard attached(on: box, key: boxLayoutKey) != nil,
              let content = ModifierBox.content(of: box),
              let element = ModifierBox.element(inContent: content),
              attached(on: element, key: groupMarkerKey) != nil else { return nil }
        return element
    }

    /// True when `widget` is a Group's widget whose children a stack, a ZStack, a Grid or a split
    /// view lays out: the container of its box is one, or (a Group in a Group) its box is the
    /// element of a passed-through child box of a Group whose children a stack or a ZStack lays out.
    static func isFlattened(_ widget: WidgetPointer) -> Bool {
        layingOutContainer(widget) != nil
    }

    /// The container that lays out the children of `widget`, a Group's widget; nil when the Group
    /// lays them out itself. A Grid or a split view looks one level into a Group (GridLayout,
    /// SplitLayout); a stack or a ZStack looks through nested ones (stackChildren).
    private static func layingOutContainer(_ widget: WidgetPointer) -> WidgetPointer? {
        guard attached(on: widget, key: groupMarkerKey) != nil,
              let content = gtk_widget_get_parent(widget),
              let box = gtk_widget_get_parent(content),
              let container = gtk_widget_get_parent(box) else { return nil }
        if attached(on: container, key: stackConfigurationKey) != nil
            || attached(on: container, key: zStackConfigurationKey) != nil
            || attached(on: container, key: gridConfigurationKey) != nil
            || attached(on: container, key: splitStateKey) != nil {
            return container
        }
        // A Group in a Group: `container` is the content group of the outer Group's child box.
        guard let childBox = gtk_widget_get_parent(container),
              attached(on: childBox, key: groupChildBoxMarkerKey)?.passesThrough == true,
              let outer = gtk_widget_get_parent(childBox),
              let outerContainer = layingOutContainer(outer),
              attached(on: outerContainer, key: stackConfigurationKey) != nil
                || attached(on: outerContainer, key: zStackConfigurationKey) != nil else { return nil }
        return outerContainer
    }

    /// The flattened Group's widget that `box`, a Group's child box, holds (a Group in a Group whose
    /// children the outer stack lays out as its own).
    static func nestedGroup(inChildBox box: WidgetPointer) -> WidgetPointer? {
        guard attached(on: box, key: groupChildBoxMarkerKey) != nil,
              let content = ModifierBox.content(of: box),
              let inner = ModifierBox.element(inContent: content),
              let group = widget(inBox: inner), isFlattened(group) else { return nil }
        return group
    }

    /// True when `element`, the element widget in a content group, spans the stack that lays out
    /// a Group's children: a flattened Group's widget, or the box of one (in a Group's child box).
    static func spansStack(_ element: WidgetPointer) -> Bool {
        isFlattened(element) || widget(inBox: element).map(isFlattened) == true
    }

    /// True for the widgets of a Group whose children a stack lays out, which span the stack: its
    /// box, its content group and its own widget. Their `contains` says no to every point
    /// (ContainerWidget, ModifierBox), so gtk_widget_pick passes through them to the stack or to
    /// a sibling before the Group, instead of stopping at the Group over the empty space and over
    /// every sibling that comes before it; the child boxes keep their own area.
    static func passesPicks(_ widget: WidgetPointer) -> Bool {
        if attached(on: widget, key: groupMarkerKey) != nil {
            return isFlattened(widget)
        }
        if attached(on: widget, key: boxLayoutKey) != nil {
            // A flattened Group's box, or a Group's child box holding one (a Group in a Group).
            guard let content = ModifierBox.content(of: widget),
                  let element = ModifierBox.element(inContent: content) else { return false }
            return spansStack(element)
        }
        // A content group (its box's first child): the element's widget.
        guard let box = gtk_widget_get_parent(widget), attached(on: box, key: boxLayoutKey) != nil,
              ModifierBox.content(of: box) == widget,
              let element = ModifierBox.element(inContent: widget) else { return false }
        return spansStack(element)
    }

    /// False for a Group's child box around an element that takes no place (an EmptyView, whose
    /// box is not laid out): a stack gives it no place and no spacing either.
    static func takesPlace(_ box: WidgetPointer) -> Bool {
        guard attached(on: box, key: groupChildBoxMarkerKey) != nil,
              let content = ModifierBox.content(of: box),
              let element = ModifierBox.element(inContent: content) else { return true }
        return gtk_widget_should_layout(element) != 0
    }

    /// Gives the boxes of the Groups among `container`'s children the whole container, from its
    /// origin, before the container places their children. Measured first, as GTK expects of an
    /// allocated widget; the box measures 0 (StackLayout.measure), so no width is needed.
    static func allocateGroups(in container: WidgetPointer, width: Int, height: Int) {
        for child in layoutChildren(container) where widget(inBox: child) != nil {
            _ = Gtk.Widget(child).measure(GTK_ORIENTATION_HORIZONTAL)
            _ = Gtk.Widget(child).measure(GTK_ORIENTATION_VERTICAL)
            gtk_widget_allocate(child, Int32(clamping: width), Int32(clamping: height), -1, nil)
        }
    }

    /// Gives the child boxes of `group`, a flattened Group's widget, that hold a Group laid out as
    /// the stack's own too (nestedGroup) the whole of `group`, which spans the stack, so the stack
    /// can place the inner child boxes in its coordinates. Called when `group` is allocated; its
    /// other child boxes the stack places.
    static func allocateNestedGroups(in group: WidgetPointer, width: Int, height: Int) {
        for child in layoutChildren(group) where nestedGroup(inChildBox: child) != nil {
            _ = Gtk.Widget(child).measure(GTK_ORIENTATION_HORIZONTAL)
            _ = Gtk.Widget(child).measure(GTK_ORIENTATION_VERTICAL)
            gtk_widget_allocate(child, Int32(clamping: width), Int32(clamping: height), -1, nil)
        }
    }

    /// The boxes a Group's or a Section's widget puts around its children (and a Section's header),
    /// in order; nil for another widget.
    static func childBoxes(of widget: WidgetPointer) -> [WidgetPointer]? {
        guard attached(on: widget, key: groupMarkerKey) != nil else { return nil }
        return ZOrder.elementOrder(widget).filter { attached(on: $0, key: groupChildBoxMarkerKey) != nil }
    }

    /// The child box around `child`'s box, when it is in `widget`.
    private static func childBox(of child: RenderNode, in widget: WidgetPointer) -> WidgetPointer? {
        guard let content = gtk_widget_get_parent(child.outerWidget),
              let box = gtk_widget_get_parent(content),
              gtk_widget_get_parent(box) == widget,
              attached(on: box, key: groupChildBoxMarkerKey) != nil else { return nil }
        return box
    }

    private static func makeChildBox(_ child: RenderNode) -> WidgetPointer {
        let box = ModifierBox.wrap(child.outerWidget)
        attach(GroupChildBoxMarker(), to: box, key: groupChildBoxMarkerKey)
        return box
    }
}

/// A stack's or ZStack's children as its layout places them (layoutChildren), with each Group
/// among them replaced by its child boxes, as SwiftUI lays a Group's children out as the stack's
/// own. A child box around an element that takes no place is left out.
@MainActor func stackChildren(_ widget: WidgetPointer) -> [WidgetPointer] {
    var children: [WidgetPointer] = []
    for child in layoutChildren(widget) {
        if let group = Group.widget(inBox: child) {
            children += groupStackChildren(group)
        } else if Group.takesPlace(child) {
            children.append(child)
        }
    }
    return children
}

/// The child boxes of `group`, a Group's widget, that a stack lays out, with those of a Group in
/// it that is laid out as the stack's own too (Group.nestedGroup) in its place.
@MainActor private func groupStackChildren(_ group: WidgetPointer) -> [WidgetPointer] {
    var children: [WidgetPointer] = []
    for box in layoutChildren(group) where Group.takesPlace(box) {
        if let inner = Group.nestedGroup(inChildBox: box) {
            children += groupStackChildren(inner)
        } else {
            children.append(box)
        }
    }
    return children
}
