// Sources/Layout/ModifierBox.swift
/*
 The box every element's widget sits in, which applies the base modifiers, in
 View.applyModifiers' order. Two widgets, so painting follows the frame, not the space the box is
 given:

   ModifierBox (outer)    the frame (fixed, min, ideal, max) by its layout manager, with
                          FrameSolver's arithmetic; offset, rotation and scale in the transform it
                          gives the content group; hidden, opacity; the shadow, drawn in the shape
                          of what is drawn as SwiftUI's is (not a box shadow)
     content group        exactly the frame's size: the padding and the element's alignment in
                          it; background, cornerRadius and clipShape (rounded and clipped), border
       element widget     disabled, help; font, foregroundStyle and tint, which its descendants
                          inherit; the accessibility label, hint, hidden state and identifier
                          (the box and the content group have the generic role, unnamed
                          panels assistive technologies pass over: GTK leaves a presentation
                          or none widget out of the tree with all its descendants)

 A background view lies in the content group before the element widget, an overlay view in the
 outer box after the content group (NodeDecorations); neither changes the box's size. A safe area
 inset view lies in the outer box along an edge, which it adds its length and spacing to; the frame
 takes the rest. SwiftUI applies the inset after the frame, so one that expands makes even a fixed
 frame's box expand (frameExpansion): across its edge the box takes the width offered, and along
 it the inset takes the extra length, the frame keeping its own at the far edge (insetTakesExtra).
 An element inside the content that ignores the safe area, touching the frame's edge next to the
 inset, is offered the inset's room there too (inheritedSafeAreaReach).

 Parents lay out the outer box: a stack sees the frame's size, its expansion (the box's
 compute_expand, frameExpansion) and its cap (LayoutCaps reads the frame from the box), and a
 Spacer's marker is carried over to its box.

 - hidden keeps the element's space, as SwiftUI's .hidden() does: the box is transparent and takes
   no input or focus, but it is laid out.
 - A box given more than its frame takes (the window's root, a filling GTK parent) centers the
   frame in the extra space, as SwiftUI's parent would; the content never gets that space, and
   the background fills only the frame. Without a size or maximum of its own, the frame of content
   that expands only so far (LayoutCaps) stops at that cap, and an element in a bigger frame stops
   at its own cap and is aligned in it, as SwiftUI's views stop at their size. A height cap is
   measured at the frame's width, so text that wraps there counts with all its lines.
 - disabled makes the element's widget insensitive, which GTK passes on to its descendants.
 - offset, rotation and scale move what is drawn, not the layout, as in SwiftUI: offset first,
   then rotation around the center, then scale around its anchor.
 - The animation modifier moves opacity, offset, rotation, scale and the shadow through the box's
   BoxAnimator, and colors and rounding through a CSS transition armed on the content group and
   the element widget (BoxAnimation).

 Known differences from the Apple renderer's order (View.applyModifiers):
 - The border is a CSS outline on the content group, so it moves with offset, rotation and scale
   and follows a corner radius; SwiftUI's border stays at the layout frame and square. Drawing it
   by hand would lose the theme's colors for named border colors.
 - opacity fades the whole box, border and shadow included; on Apple it applies before the border
   and shadow, which stay unfaded. (hidden hides the whole element on every renderer.)
*/

import CAdwaita

/// What a box lays out, attached to the outer box and set by update.
@MainActor
final class BoxLayout {
    var padding = (horizontal: PaddingAxis(), vertical: PaddingAxis())
    var frame = (horizontal: FrameAxis.none, vertical: FrameAxis.none)
    /// The minimum height that takes the place of the frame's, for a window's root taller than the
    /// screen (ModifierBox.setMinimumHeight); nil: the frame's own.
    var minimumHeight: Int?
    var alignment = (horizontal: StackSolver.Alignment.center, vertical: StackSolver.Alignment.center)
    /// Offset, then rotation in degrees around the center, then scale around `scaleAnchor`.
    var offset = (x: 0.0, y: 0.0)
    var rotation = 0.0
    var scale = (x: 1.0, y: 1.0)
    var scaleAnchor = (x: 0.5, y: 0.5)
    /// An insertion transition's own effects, outside the element's (SwiftUI applies .transition
    /// after the other modifiers): a scale around `transitionAnchor`, then a move by a share of the
    /// frame's size (`transitionMove`, -1 to the leading or top edge) and an offset in points. Set
    /// by the box's BoxAnimator.
    var transitionScale = (x: 1.0, y: 1.0)
    var transitionAnchor = (x: 0.5, y: 0.5)
    var transitionMove = (x: 0.0, y: 0.0)
    var transitionOffset = (x: 0.0, y: 0.0)
    /// How far past the frame a background or overlay view that ignores the safe area reaches on
    /// each edge (safeAreaReach), set as the box is allocated.
    var safeAreaReach = (top: 0, bottom: 0, leading: 0, trailing: 0)
    /// The edges the element itself ignores the safe area on (its ignoresSafeArea): its content
    /// reaches into the room an ancestor's safe area inset view takes there (inheritedSafeAreaReach).
    var ignoredSafeAreaEdges: Set<DecorationMarker.Edge> = []

    func padding(_ orientation: GtkOrientation) -> PaddingAxis {
        orientation == GTK_ORIENTATION_HORIZONTAL ? padding.horizontal : padding.vertical
    }

    func frame(_ orientation: GtkOrientation) -> FrameAxis {
        orientation == GTK_ORIENTATION_HORIZONTAL ? frame.horizontal : frame.vertical
    }

    func alignment(_ orientation: GtkOrientation) -> StackSolver.Alignment {
        orientation == GTK_ORIENTATION_HORIZONTAL ? alignment.horizontal : alignment.vertical
    }

    var hasTransform: Bool {
        offset != (0, 0) || rotation != 0 || scale != (1, 1)
    }

    var hasTransition: Bool {
        transitionScale != (1, 1) || transitionMove != (0, 0) || transitionOffset != (0, 0)
    }
}

/// The shadow a box draws, attached to the outer box (set by its BoxAnimator).
@MainActor
final class BoxShadow {
    var value: ShadowValue?
}

/// The accessibility values last given to an element's widget, attached to it.
@MainActor
final class AccessibilityState {
    var label: String?
    var hint: String?
    var hidden = false
    var identifier: String?
}

let boxLayoutKey = AttachKey<BoxLayout>("actionui-box")
let boxShadowKey = AttachKey<BoxShadow>("actionui-shadow")
let accessibilityStateKey = AttachKey<AccessibilityState>("actionui-accessibility")

nonisolated(unsafe) private var boxLayoutType: GType = 0
nonisolated(unsafe) private var contentLayoutType: GType = 0
nonisolated(unsafe) private var boxWidgetType: GType = 0
nonisolated(unsafe) private var boxParentClass: UnsafeMutablePointer<GtkWidgetClass>?
nonisolated(unsafe) private var contentGroupType: GType = 0
nonisolated(unsafe) private var contentParentClass: UnsafeMutablePointer<GtkWidgetClass>?

@MainActor
enum ModifierBox {
    /// SwiftUI's shadow color when none is given (ColorHelper.defaultShadowColor).
    static let defaultShadowColor = GdkRGBA(red: 0, green: 0, blue: 0, alpha: 0.33)

    /// A new box holding `widget` in its content group. The box carries the widget's
    /// SpacerMarker, so its stack treats the box as the Spacer.
    static func wrap(_ widget: WidgetPointer) -> WidgetPointer {
        let box: WidgetPointer = typed(OpaquePointer(g_object_new_with_properties(boxType(), 0, nil, nil)!))
        let manager: UnsafeMutablePointer<GtkLayoutManager> = typed(OpaquePointer(g_object_new_with_properties(layoutType(), 0, nil, nil)!))
        gtk_widget_set_layout_manager(box, manager)
        attach(BoxLayout(), to: box, key: boxLayoutKey)
        attach(BoxShadow(), to: box, key: boxShadowKey)
        if let marker = attached(on: widget, key: spacerMarkerKey) {
            attach(marker, to: box, key: spacerMarkerKey)
        }
        let content: WidgetPointer = typed(OpaquePointer(g_object_new_with_properties(contentWidgetType(), 0, nil, nil)!))
        let contentManager: UnsafeMutablePointer<GtkLayoutManager> = typed(OpaquePointer(g_object_new_with_properties(contentType(), 0, nil, nil)!))
        gtk_widget_set_layout_manager(content, contentManager)
        gtk_widget_set_parent(content, box)
        gtk_widget_set_parent(widget, content)
        return box
    }

    /// The content group of a box: the widget between the box and the element's widget.
    static func content(of box: WidgetPointer) -> WidgetPointer? {
        Gtk.Widget(box).firstChild?.pointer
    }

    /// The element's widget in a content group: its child that is not a background view
    /// (NodeDecorations), which comes before it.
    static func element(inContent content: WidgetPointer) -> WidgetPointer? {
        Gtk.Widget(content).children.map(\.pointer).first { attached(on: UnsafeMutableRawPointer($0), key: decorationMarkerKey) == nil }
    }

    /// The element's widget in a content group when it is laid out (not an EmptyView's, not one
    /// GTK hides), for measuring and placing.
    static func layoutElement(inContent content: WidgetPointer) -> WidgetPointer? {
        element(inContent: content).flatMap { gtk_widget_should_layout($0) != 0 ? $0 : nil }
    }

    /// The background or overlay views among `parent`'s children (a content group's or a box's).
    private static func decorations(_ parent: WidgetPointer) -> [(WidgetPointer, DecorationMarker)] {
        layoutChildren(parent).compactMap { child in
            attached(on: UnsafeMutableRawPointer(child), key: decorationMarkerKey).map { (child, $0) }
        }
    }

    /// Places a background or overlay view's box in the frame at (x, y), `width` x `height`: offered
    /// the frame, as SwiftUI offers it the view's size, a view that expands fills it and another
    /// takes its own size up to it, aligned in it.
    /// A view that ignores the safe area and, so placed, touches an edge of the frame that `reach`
    /// goes past (safeAreaReach) is offered that much more there, from its new top leading corner,
    /// as SwiftUI's ignoresSafeArea offers its view (measured, the ignoressafearea layout parity
    /// fixtures: a Color fills the reached space; a fixed-size view centered in the frame stays,
    /// one aligned to the edge at the inset moves to the box's edge, one aligned to the bottom or
    /// trailing edge stays).
    private static func allocateDecoration(_ child: WidgetPointer, _ marker: DecorationMarker,
                                           x: Int, y: Int, width: Int, height: Int,
                                           reach: (top: Int, bottom: Int, leading: Int, trailing: Int),
                                           moved transition: OpaquePointer? = nil) {
        let widget = Gtk.Widget(child)
        func size(in width: Int, _ height: Int) -> (width: Int, height: Int) {
            let horizontal = measureChild(child, GTK_ORIENTATION_HORIZONTAL, forSize: -1)
            let childWidth = widget.expands(GTK_ORIENTATION_HORIZONTAL) ? width : max(horizontal.minimum, min(horizontal.natural, width))
            let vertical = measureChild(child, GTK_ORIENTATION_VERTICAL, forSize: childWidth)
            let childHeight = widget.expands(GTK_ORIENTATION_VERTICAL) ? height : max(vertical.minimum, min(vertical.natural, height))
            return (childWidth, childHeight)
        }
        var childSize = size(in: width, height)
        var childX = x + StackSolver.alignedOffset(size: childSize.width, block: width, alignment: marker.alignment.horizontal)
        var childY = y + StackSolver.alignedOffset(size: childSize.height, block: height, alignment: marker.alignment.vertical)
        let edges = marker.ignoredSafeAreaEdges
        let top = edges.contains(.top) && childY <= y ? reach.top : 0
        let bottom = edges.contains(.bottom) && childY + childSize.height >= y + height ? reach.bottom : 0
        let leading = edges.contains(.leading) && childX <= x ? reach.leading : 0
        let trailing = edges.contains(.trailing) && childX + childSize.width >= x + width ? reach.trailing : 0
        if top + bottom + leading + trailing > 0 {
            childX -= leading
            childY -= top
            childSize = size(in: childSize.width + leading + trailing, childSize.height + top + bottom)
        }
        var origin = graphene_point_t(x: Float(childX), y: Float(childY))
        gtk_widget_allocate(child, Int32(clamping: childSize.width), Int32(clamping: childSize.height), -1,
                            gsk_transform_translate(gsk_transform_ref(transition), &origin))
    }

    /// Applies the node's base modifiers to its box, its content group and its widget.
    static func update(_ box: WidgetPointer, _ node: RenderNode, _ modifiers: BaseModifiers) {
        let widget: WidgetPointer = node.widget
        let timing = BoxAnimation.timing(modifiers.animation, trigger: BoxAnimation.trigger(node, modifiers.animation), box: box)
        applyBoxModifiers(box, modifiers, timing: timing)
        if node.takeEntrance(), let transition = modifiers.transition {
            // A Group's modifiers apply to each of its children (Group+Adwaita), its transition
            // too: the box of a Group a stack lays out is not moved.
            for target in Group.childBoxes(of: widget) ?? [box] {
                BoxAnimation.enter(target, transition)
            }
        }
        // A tappable container's tap covers its frame, the content group, not the space the box
        // is given beyond it (ContainerTap).
        for area in NodeDecorations.pointerAreas(node) {
            ContainerTap.apply(node, box: area)
        }
        applyText(widget, modifiers, timing: timing)
        applyAccessibility(widget, node, modifiers)

        Gtk.Widget(widget).isSensitive = modifiers.disabled != true
        // On the control itself, which GTK activates: a switch toggle's switch, not the box that
        // holds it beside its title.
        ViewShortcut.apply(modifiers.keyboardShortcut, to: node.renderer.accessibleWidget(widget))
        let help = modifiers.help.flatMap { $0.isEmpty ? nil : $0 }
        if swiftString(gtk_widget_get_tooltip_text(widget)) != help {
            gtk_widget_set_tooltip_text(widget, help)
        }
    }

    /// Applies what the box itself draws and lays out: padding, frame, paint, shadow, effects,
    /// opacity and hidden, animated with `timing` (BoxAnimation; nil: at once). A Group's box
    /// around each of its children takes these from the Group (Group+Adwaita), as SwiftUI applies
    /// a Group's modifiers to each child.
    static func applyBoxModifiers(_ box: WidgetPointer, _ modifiers: BaseModifiers, timing: AnimationTiming? = nil) {
        applyLayout(box, modifiers)
        if let content = content(of: box) {
            let changed = applyPaint(content, modifiers)
            applyTransition(content, timing, changed: changed, properties: paintTransitions)
        }
        BoxAnimation.show(visuals(modifiers), on: box, timing: timing)
        // Neither the pointer nor keyboard focus reaches a hidden element (can-focus false on the
        // box keeps focus out of its descendants too).
        let targetable: gboolean = modifiers.hidden ? 0 : 1
        if gtk_widget_get_can_target(box) != targetable {
            gtk_widget_set_can_target(box, targetable)
        }
        if gtk_widget_get_can_focus(box) != targetable {
            gtk_widget_set_can_focus(box, targetable)
        }
    }

    // MARK: Layout settings

    /// Padding, frame and alignment, and the scale anchor. The box's BoxAnimator sets the offset,
    /// rotation and scale.
    private static func applyLayout(_ box: WidgetPointer, _ modifiers: BaseModifiers) {
        guard let layout = attached(on: box, key: boxLayoutKey) else { return }
        let ignored = NodeDecorations.ignoredEdges(modifiers)
        if ignored != layout.ignoredSafeAreaEdges {
            layout.ignoredSafeAreaEdges = ignored
            gtk_widget_queue_allocate(box)
        }
        let padding = paddingAxes(modifiers.padding)
        var frame = frameAxes(modifiers.frame)
        frame.vertical = vertical(frame.vertical, minimum: layout.minimumHeight)
        let alignment = alignmentAxes(modifiers.frame?.alignment)
        let anchor = unitPoint(modifiers.scale?.anchor ?? .center)
        let layoutChanged = layout.padding != padding || layout.frame != frame || layout.alignment != alignment
        guard layoutChanged || layout.scaleAnchor != anchor else { return }
        layout.padding = padding
        layout.frame = frame
        layout.alignment = alignment
        layout.scaleAnchor = anchor
        // GTK asks compute_expand again (frameExpansion reads the new frame): each change of a
        // flag makes it ask, and left unset it does not use the box's own hexpand or vexpand.
        gtk_widget_set_hexpand_set(box, 1)
        gtk_widget_set_hexpand_set(box, 0)
        gtk_widget_set_vexpand_set(box, 1)
        gtk_widget_set_vexpand_set(box, 0)
        if layoutChanged {
            gtk_widget_queue_resize(box)
            if let content = content(of: box) {
                gtk_widget_queue_resize(content)
            }
        } else {
            gtk_widget_queue_allocate(box)
        }
    }

    /// Gives `box`, the box of a window's root, `height` as its minimum height in place of its
    /// frame's, now and in later updates. A fixed height stays. With nil the frame's own comes back
    /// in the node's next sync.
    static func setMinimumHeight(_ height: Int?, on box: WidgetPointer) {
        guard let layout = attached(on: box, key: boxLayoutKey), layout.minimumHeight != height else { return }
        layout.minimumHeight = height
        guard let height else { return }
        layout.frame.vertical = vertical(layout.frame.vertical, minimum: height)
        gtk_widget_queue_resize(box)
    }

    private static func vertical(_ frame: FrameAxis, minimum: Int?) -> FrameAxis {
        guard let minimum, frame.fixed == nil else { return frame }
        return .flexible(minimum: minimum, ideal: frame.ideal, maximum: frame.maximum)
    }

    private static func finite(_ value: Double?, _ fallback: Double) -> Double {
        guard let value, value.isFinite else { return fallback }
        return value
    }

    /// The box's expansion where its frame decides it, over the container's rule (the content and
    /// a safe area inset view): a frame that fills expands it, and a fixed one does not, unless the
    /// box's safe area inset view expands there. SwiftUI applies the inset after the frame, so an
    /// inset that fills across its edge widens a view of a fixed size to the width offered, and one
    /// that fills along it takes the extra length (measured: the safearea-fixed-filling-bar and
    /// safearea-unframed-bar layout parity fixtures). A frame that decides nothing leaves the rule.
    static func frameExpansion(_ box: WidgetPointer, _ hexpand: UnsafeMutablePointer<gboolean>?, _ vexpand: UnsafeMutablePointer<gboolean>?) {
        guard let layout = attached(on: box, key: boxLayoutKey) else { return }
        let inset = insetView(box)?.0
        for (orientation, result) in [(GTK_ORIENTATION_HORIZONTAL, hexpand), (GTK_ORIENTATION_VERTICAL, vexpand)] {
            guard let result, let expands = layout.frame(orientation).expands else { continue }
            let insetExpands = inset.map { gtk_widget_compute_expand($0, orientation) != 0 } ?? false
            result.pointee = expands || insetExpands ? 1 : 0
        }
    }

    /// Whether the box's safe area inset view takes the box's extra length along its edge (lying
    /// along `orientation`): it expands there and the frame does not, so the frame keeps its own
    /// length at the far edge and the inset view the rest, as SwiftUI lays them out (measured: the
    /// safearea-unframed-bar fixture). When both expand the frame is centered in the room left, as
    /// before (not measured).
    private static func insetTakesExtra(_ box: WidgetPointer, _ orientation: GtkOrientation) -> Bool {
        guard let (child, marker) = insetView(box), marker.liesAlong(orientation),
              gtk_widget_compute_expand(child, orientation) != 0, let content = layoutChildren(box).first else { return false }
        switch layout(ofBox: box).frame(orientation).expands {
        case true?: return false
        case false?: return true
        case nil: return gtk_widget_compute_expand(content, orientation) == 0
        }
    }

    static func paddingAxes(_ padding: BaseModifiers.Padding?) -> (horizontal: PaddingAxis, vertical: PaddingAxis) {
        switch padding {
        case nil:
            return (PaddingAxis(), PaddingAxis())
        case .system:
            let value = FrameSolver.systemPadding
            return (PaddingAxis(before: value, after: value), PaddingAxis(before: value, after: value))
        case let .uniform(length):
            let value = StackSolver.signedLength(length)
            return (PaddingAxis(before: value, after: value), PaddingAxis(before: value, after: value))
        case let .edges(top, leading, bottom, trailing):
            return (PaddingAxis(before: StackSolver.signedLength(leading), after: StackSolver.signedLength(trailing)),
                    PaddingAxis(before: StackSolver.signedLength(top), after: StackSolver.signedLength(bottom)))
        }
    }

    static func frameAxes(_ frame: BaseModifiers.Frame?) -> (horizontal: FrameAxis, vertical: FrameAxis) {
        guard let frame else { return (.none, .none) }
        // As View.applyModifiers does: a fixed frame wins over the flexible keys.
        if frame.isFixed {
            return (FrameAxis(fixed: frame.width.map { StackSolver.length($0) }),
                    FrameAxis(fixed: frame.height.map { StackSolver.length($0) }))
        }
        return (.flexible(minimum: frame.minWidth.map(length), ideal: frame.idealWidth.map(length), maximum: frame.maxWidth.map(maximum)),
                .flexible(minimum: frame.minHeight.map(length), ideal: frame.idealHeight.map(length), maximum: frame.maxHeight.map(maximum)))
    }

    private static func length(_ value: Double) -> Int {
        StackSolver.length(value)
    }

    private static func maximum(_ value: Double) -> Int {
        value == .infinity ? FrameAxis.infinity : StackSolver.length(value)
    }

    static func alignmentAxes(_ alignment: BaseModifiers.AlignmentName?) -> (horizontal: StackSolver.Alignment, vertical: StackSolver.Alignment) {
        switch alignment ?? .center {
        case .center: return (.center, .center)
        case .leading: return (.start, .center)
        case .trailing: return (.end, .center)
        case .top: return (.center, .start)
        case .bottom: return (.center, .end)
        case .topLeading: return (.start, .start)
        case .topTrailing: return (.end, .start)
        case .bottomLeading: return (.start, .end)
        case .bottomTrailing: return (.end, .end)
        }
    }

    /// An anchor name as a unit point: (0, 0) top leading, (1, 1) bottom trailing.
    static func unitPoint(_ name: BaseModifiers.AlignmentName) -> (x: Double, y: Double) {
        let axes = alignmentAxes(name)
        func fraction(_ alignment: StackSolver.Alignment) -> Double {
            switch alignment {
            case .start: return 0
            case .center: return 0.5
            case .end: return 1
            }
        }
        return (fraction(axes.horizontal), fraction(axes.vertical))
    }

    // MARK: Painting

    /// The CSS properties of the content group's paint that the animation modifier animates.
    static let paintTransitions = ["background-color", "outline-color", "outline-width", "outline-offset",
                                   "border-top-left-radius", "border-top-right-radius",
                                   "border-bottom-right-radius", "border-bottom-left-radius"]

    /// What the box draws itself that an animation can move (BoxAnimation).
    static func visuals(_ modifiers: BaseModifiers) -> BoxVisuals {
        BoxVisuals(opacity: min(max(finite(modifiers.opacity, 1), 0), 1), hidden: modifiers.hidden,
                   offsetX: finite(modifiers.offset?.x, 0), offsetY: finite(modifiers.offset?.y, 0),
                   rotation: finite(modifiers.rotationDegrees, 0),
                   scaleX: finite(modifiers.scale?.x, 1), scaleY: finite(modifiers.scale?.y, 1),
                   shadow: shadowValue(modifiers.shadow))
    }

    /// Arms a CSS transition of `properties` on `widget` for a sync that animates (`timing`), so
    /// the style changes of this sync move with its curve. A sync that does not animate disarms it
    /// only when it changes the style (`changed`), so the transition it would cut short, started
    /// by a sync before, runs to its end.
    private static func applyTransition(_ widget: WidgetPointer, _ timing: AnimationTiming?, changed: Bool, properties: [String]) {
        if let timing {
            StyleSheet.shared.apply(timing.cssDeclarations(properties), to: widget, slot: "transition")
        } else if changed {
            StyleSheet.shared.apply([], to: widget, slot: "transition")
        }
    }

    /// The content group's background, rounding and clip, and border. Returns whether any of
    /// their classes changed.
    @discardableResult
    private static func applyPaint(_ content: WidgetPointer, _ modifiers: BaseModifiers) -> Bool {
        let background = modifiers.background.flatMap(ShapeStyleSpec.parse).map {
            ["background-color: \(ColorCSS.value($0));"]
        } ?? []
        var changed = StyleSheet.shared.apply(background, to: content, slot: "background")

        let radius = cornerRadius(modifiers)
        changed = StyleSheet.shared.apply(radius.map { ["border-radius: \($0);"] } ?? [], to: content, slot: "shape") || changed
        let clips = radius != nil
        let overflow = clips ? GTK_OVERFLOW_HIDDEN : GTK_OVERFLOW_VISIBLE
        if gtk_widget_get_overflow(content) != overflow {
            gtk_widget_set_overflow(content, overflow)
        }

        var border: [String] = []
        if let spec = modifiers.border, spec.width.isFinite, spec.width > 0 {
            let width = FontCSS.pixels(spec.width)
            let color = ColorSpec.parse(spec.color).map(ColorCSS.value) ?? "#000000"
            // Inside the frame, as SwiftUI's border, drawn over the content.
            border = ["outline: \(width)px solid \(color);", "outline-offset: -\(width)px;"]
        }
        return StyleSheet.shared.apply(border, to: content, slot: "border") || changed
    }

    /// The CSS border-radius of cornerRadius and clipShape (clipShape wins, as it clips after),
    /// nil for neither. A circle in a frame that is not square is an ellipse here.
    static func cornerRadius(_ modifiers: BaseModifiers) -> String? {
        switch modifiers.clipShape {
        case .circle, .ellipse:
            return "50%"
        case .capsule:
            return "9999px"
        case .rectangle:
            // No rounding, but a clip to the frame (a non-nil result turns the clip on).
            return "0"
        case let .roundedRectangle(radiusX, radiusY):
            return "\(FontCSS.pixels(max(radiusX, 0.1)))px / \(FontCSS.pixels(max(radiusY, 0.1)))px"
        case nil:
            break
        }
        guard let radius = modifiers.cornerRadius, radius.isFinite, radius > 0 else { return nil }
        return "\(FontCSS.pixels(radius))px"
    }

    /// The shadow a box draws for `shadow`; nil for none.
    private static func shadowValue(_ shadow: BaseModifiers.Shadow?) -> ShadowValue? {
        guard let shadow, shadow.radius.isFinite, shadow.x.isFinite, shadow.y.isFinite else { return nil }
        let color = ColorSpec.parse(shadow.color).map { spec -> GdkRGBA in
            let value = ColorCSS.components(spec)
            return GdkRGBA(red: Float(value.red), green: Float(value.green), blue: Float(value.blue), alpha: Float(value.alpha))
        } ?? defaultShadowColor
        // GSK's blur radius is twice the deviation, and a view's is the deviation (measured on
        // macOS 27: 8 fades at 7.6). A Canvas's shadow is not: its radius is GSK's as it is.
        return ShadowValue(red: color.red, green: color.green, blue: color.blue, alpha: color.alpha,
                           dx: Float(shadow.x), dy: Float(shadow.y), radius: CanvasFilter.radius(shadow.radius * 2))
    }

    /// The element widget's font, foreground color and tint, which its descendants inherit (not
    /// its background and overlay views, outside the widget, as on Apple: NodeDecorations). A
    /// foreground color changed by a sync that animates moves with its curve: the transition is
    /// armed on the element widget only then, as it takes the place of the widget's own (a
    /// libadwaita button's hover fade) until a sync changes the color at once.
    private static func applyText(_ widget: WidgetPointer, _ modifiers: BaseModifiers, timing: AnimationTiming?) {
        if let value = modifiers.font {
            let style = FontCSS.style(FontSpec.parse(value, logger: ActionUIModel.shared.logger))
            StyleSheet.shared.apply(style.declarations, named: style.classes, to: widget, slot: "font")
        } else {
            StyleSheet.shared.apply([], to: widget, slot: "font")
        }
        let foreground = modifiers.foregroundStyle.flatMap(ShapeStyleSpec.parse).map { ["color: \(ColorCSS.value($0));"] } ?? []
        if StyleSheet.shared.apply(foreground, to: widget, slot: "foreground") {
            applyTransition(widget, timing, changed: true, properties: ["color"])
        }
        // libadwaita's accent: controls draw with --accent-bg-color, text and links with
        // --accent-color.
        let tint = modifiers.tint.flatMap(ShapeStyleSpec.parse).map { style -> [String] in
            let value = ColorCSS.value(style)
            return ["--accent-bg-color: \(value);", "--accent-color: \(value);"]
        } ?? []
        StyleSheet.shared.apply(tint, to: widget, slot: "tint")
    }

    // MARK: Accessibility

    /// The element's accessible name (accessibilityLabel, else the renderer's default name) and
    /// hint, written to the renderer's accessible widget; its hidden state (accessibilityHidden,
    /// or hidden, which keeps it out of the tree as on Apple and Android) and its identifier,
    /// which GTK has no property for: it becomes the widget's name, which test tools and the
    /// inspector show.
    private static func applyAccessibility(_ widget: WidgetPointer, _ node: RenderNode, _ modifiers: BaseModifiers) {
        let state: AccessibilityState
        if let existing = attached(on: widget, key: accessibilityStateKey) {
            state = existing
        } else {
            state = AccessibilityState()
            attach(state, to: widget, key: accessibilityStateKey)
        }
        let accessible = OpaquePointer(widget)
        let named = OpaquePointer(node.renderer.accessibleWidget(widget))
        // A label or hint is written on every update, not only when it changed: a widget can
        // write the same properties itself (GtkLabel sets its label from its text), and GTK
        // ignores a write of the value it already has. Only the reset depends on the last value.
        let label = [modifiers.accessibilityLabel, node.renderer.defaultAccessibleLabel(node)]
            .compactMap { $0 }.first { !$0.isEmpty }
        if label != nil || state.label != nil {
            state.label = label
            setString(named, GTK_ACCESSIBLE_PROPERTY_LABEL, label)
        }
        // The hint, else the help text, which SwiftUI's .help also gives assistive technologies (a
        // disabled view's has both), after the value the renderer gives (accessibleValue), as
        // VoiceOver reads a value before the hint.
        let parts = [node.renderer.accessibleValue(node), modifiers.spokenHint].compactMap { $0 }.filter { !$0.isEmpty }
        let hint = parts.isEmpty ? nil : parts.joined(separator: ". ")
        if hint != nil || state.hint != nil {
            state.hint = hint
            setString(named, GTK_ACCESSIBLE_PROPERTY_DESCRIPTION, hint)
        }
        let hidden = modifiers.hidden || modifiers.accessibilityHidden == true
        if state.hidden != hidden {
            state.hidden = hidden
            // Shown again: the state GTK keeps itself, hidden while unmapped.
            setHidden(accessible, hidden || gtk_widget_get_mapped(widget) == 0)
        }
        let identifier = modifiers.accessibilityIdentifier.flatMap { $0.isEmpty ? nil : $0 }
        if state.identifier != identifier {
            state.identifier = identifier
            // nil restores the default name, the widget's type name (as the name property's
            // default, NULL, does).
            gtk_widget_set_name(widget, identifier)
        }
    }

    /// Sets the hidden state.
    static func setHidden(_ accessible: OpaquePointer, _ hidden: Bool) {
        var value = GValue()
        gtk_accessible_state_init_value(GTK_ACCESSIBLE_STATE_HIDDEN, &value)
        g_value_set_boolean(&value, hidden ? 1 : 0)
        var name = GTK_ACCESSIBLE_STATE_HIDDEN
        gtk_accessible_update_state_value(accessible, 1, &name, &value)
        g_value_unset(&value)
    }

    /// GTK sets a widget's hidden state to false whenever it maps, after its map handlers run, so
    /// the content group hides its element again once it has mapped it (the element maps inside
    /// the content group's map).
    private static func contentMapped(_ content: WidgetPointer) {
        guard let widget = element(inContent: content),
              attached(on: widget, key: accessibilityStateKey)?.hidden == true else { return }
        setHidden(OpaquePointer(widget), true)
    }

    /// Sets a string accessibility property, or resets it for nil.
    private static func setString(_ accessible: OpaquePointer, _ property: GtkAccessibleProperty, _ text: String?) {
        guard let text else {
            gtk_accessible_reset_property(accessible, property)
            return
        }
        var value = GValue()
        gtk_accessible_property_init_value(property, &value)
        g_value_set_string(&value, text)
        var name = property
        gtk_accessible_update_property_value(accessible, 1, &name, &value)
        g_value_unset(&value)
    }

    // MARK: The widgets and layout managers

    /// The content group: a container with no meaning to assistive technologies, which keeps a
    /// hidden element hidden from them when it maps.
    static func contentWidgetType() -> GType {
        if contentGroupType != 0 { return contentGroupType }
        let parent = actionUIContainerType()
        var info = GTypeInfo()
        info.class_size = guint16(MemoryLayout<GtkWidgetClass>.size)
        info.instance_size = guint16(MemoryLayout<GtkWidget>.size)
        info.class_init = { klass, _ in
            guard let klass else { return }
            contentParentClass = g_type_class_peek_parent(klass)?.assumingMemoryBound(to: GtkWidgetClass.self)
            let widgetClass = klass.assumingMemoryBound(to: GtkWidgetClass.self)
            widgetClass.pointee.map = { widget in
                guard let widget else { return }
                contentParentClass?.pointee.map?(widget)
                MainActor.assumeIsolated { ModifierBox.contentMapped(widget) }
            }
            gtk_widget_class_set_css_name(widgetClass, "actionui-content")
            gtk_widget_class_set_accessible_role(widgetClass, GTK_ACCESSIBLE_ROLE_GENERIC)
        }
        contentGroupType = g_type_register_static(parent, "ActionUIContentGroup", &info, GTypeFlags(rawValue: 0))
        return contentGroupType
    }

    /// The outer box: a container that draws its content with the box's shadow.
    static func boxType() -> GType {
        if boxWidgetType != 0 { return boxWidgetType }
        let parent = actionUIContainerType()
        var info = GTypeInfo()
        info.class_size = guint16(MemoryLayout<GtkWidgetClass>.size)
        info.instance_size = guint16(MemoryLayout<GtkWidget>.size)
        info.class_init = { klass, _ in
            guard let klass else { return }
            boxParentClass = g_type_class_peek_parent(klass)?.assumingMemoryBound(to: GtkWidgetClass.self)
            let widgetClass = klass.assumingMemoryBound(to: GtkWidgetClass.self)
            widgetClass.pointee.snapshot = { widget, snapshot in
                guard let widget, let snapshot else { return }
                MainActor.assumeIsolated { ModifierBox.snapshot(widget, snapshot) }
            }
            // The container's rule (the content and a safe area inset view expand it), then the
            // frame's: see frameExpansion.
            widgetClass.pointee.compute_expand = { widget, hexpand, vexpand in
                boxParentClass?.pointee.compute_expand?(widget, hexpand, vexpand)
                guard let widget else { return }
                MainActor.assumeIsolated { ModifierBox.frameExpansion(widget, hexpand, vexpand) }
            }
            gtk_widget_class_set_css_name(widgetClass, "actionui-box")
            gtk_widget_class_set_accessible_role(widgetClass, GTK_ACCESSIBLE_ROLE_GENERIC)
        }
        boxWidgetType = g_type_register_static(parent, "ActionUIModifierBox", &info, GTypeFlags(rawValue: 0))
        return boxWidgetType
    }

    private static func snapshot(_ box: WidgetPointer, _ snapshot: OpaquePointer) {
        let drawChildren = { boxParentClass?.pointee.snapshot?(box, snapshot) }
        guard var shadow = attached(on: box, key: boxShadowKey)?.value?.gsk else {
            drawChildren()
            return
        }
        gtk_snapshot_push_shadow(snapshot, &shadow, 1)
        drawChildren()
        gtk_snapshot_pop(snapshot)
    }

    /// The outer box's layout: the frame, centered when the box is bigger, with the transform.
    static func layoutType() -> GType {
        if boxLayoutType != 0 { return boxLayoutType }
        var info = GTypeInfo()
        info.class_size = guint16(MemoryLayout<GtkLayoutManagerClass>.size)
        info.instance_size = guint16(MemoryLayout<GtkLayoutManager>.size)
        info.class_init = { klass, _ in
            guard let klass else { return }
            let layoutClass = klass.assumingMemoryBound(to: GtkLayoutManagerClass.self)
            layoutClass.pointee.get_request_mode = { _, _ in GTK_SIZE_REQUEST_HEIGHT_FOR_WIDTH }
            layoutClass.pointee.measure = { _, widget, orientation, forSize, minimum, natural, minimumBaseline, naturalBaseline in
                guard let widget else { return }
                let size = MainActor.assumeIsolated { ModifierBox.measureBox(widget, orientation, forSize: Int(forSize)) }
                minimum?.pointee = Int32(clamping: size.minimum)
                natural?.pointee = Int32(clamping: size.natural)
                minimumBaseline?.pointee = -1
                naturalBaseline?.pointee = -1
            }
            layoutClass.pointee.allocate = { _, widget, width, height, _ in
                guard let widget else { return }
                MainActor.assumeIsolated { ModifierBox.allocateBox(widget, width: Int(width), height: Int(height)) }
            }
        }
        boxLayoutType = g_type_register_static(gtk_layout_manager_get_type(), "ActionUIModifierLayout", &info, GTypeFlags(rawValue: 0))
        return boxLayoutType
    }

    /// The content group's layout: the padding, and the element aligned in what is left.
    static func contentType() -> GType {
        if contentLayoutType != 0 { return contentLayoutType }
        var info = GTypeInfo()
        info.class_size = guint16(MemoryLayout<GtkLayoutManagerClass>.size)
        info.instance_size = guint16(MemoryLayout<GtkLayoutManager>.size)
        info.class_init = { klass, _ in
            guard let klass else { return }
            let layoutClass = klass.assumingMemoryBound(to: GtkLayoutManagerClass.self)
            layoutClass.pointee.get_request_mode = { _, _ in GTK_SIZE_REQUEST_HEIGHT_FOR_WIDTH }
            layoutClass.pointee.measure = { _, widget, orientation, forSize, minimum, natural, minimumBaseline, naturalBaseline in
                guard let widget else { return }
                let size = MainActor.assumeIsolated { ModifierBox.measureContent(widget, orientation, forSize: Int(forSize)) }
                minimum?.pointee = Int32(clamping: size.minimum)
                natural?.pointee = Int32(clamping: size.natural)
                minimumBaseline?.pointee = -1
                naturalBaseline?.pointee = -1
            }
            layoutClass.pointee.allocate = { _, widget, width, height, _ in
                guard let widget else { return }
                MainActor.assumeIsolated { ModifierBox.allocateContent(widget, width: Int(width), height: Int(height)) }
            }
        }
        contentLayoutType = g_type_register_static(gtk_layout_manager_get_type(), "ActionUIContentLayout", &info, GTypeFlags(rawValue: 0))
        return contentLayoutType
    }

    // MARK: Measuring and placing

    private static func layout(ofBox box: WidgetPointer) -> BoxLayout {
        attached(on: box, key: boxLayoutKey) ?? BoxLayout()
    }

    /// The BoxLayout of the box a content group is in.
    private static func layout(ofContent content: WidgetPointer) -> BoxLayout {
        gtk_widget_get_parent(content).map { layout(ofBox: $0) } ?? BoxLayout()
    }

    private static func measureChild(_ child: WidgetPointer, _ orientation: GtkOrientation, forSize: Int) -> Gtk.Measurement {
        Gtk.Widget(child).measure(orientation, forSize: forSize)
    }

    /// The frame's size in one axis when the box is `boxSize`: what the frame takes of it (a
    /// parent may give more than the frame asked for). Without a size or maximum of its own, a
    /// frame of content that expands only so far (a VStack of capped children, a
    /// ContentUnavailableView) stops at the box's cap, as SwiftUI's view stops at its own size, so
    /// the background, border and shadow stop there too and the frame is centered in the rest.
    private static func frameSize(_ box: WidgetPointer, _ content: WidgetPointer, _ layout: BoxLayout,
                                  _ orientation: GtkOrientation, boxSize: Int, forSize: Int = -1) -> Int {
        let measured = measureChild(content, orientation, forSize: forSize)
        let frame = layout.frame(orientation)
        let expands = Gtk.Widget(content).expands(orientation)
        let size = frame.size(in: boxSize, contentMinimum: measured.minimum, contentNatural: measured.natural,
                              contentExpands: expands)
        guard expands, frame.fixed == nil, frame.maximum == nil,
              let cap = LayoutCaps.frameCap(box, layout, orientation, forSize: forSize) else {
            return size
        }
        return max(min(size, cap), frame.minimumSize(content: measured.minimum))
    }

    /// The element's width when its box's frame is `width` wide, as allocateContent gives it
    /// (LayoutCaps measures the element's height cap at it).
    static func elementWidth(inFrame box: WidgetPointer, width: Int) -> Int {
        guard let content = layoutChildren(box).first, let element = layoutElement(inContent: content) else { return width }
        let layout = layout(ofBox: box)
        let frameWidth = frameSize(box, content, layout, GTK_ORIENTATION_HORIZONTAL, boxSize: width)
        return elementSize(element, layout, GTK_ORIENTATION_HORIZONTAL, size: frameWidth)
    }

    /// Where the element starts in a box `width` wide, and its width, as allocateBox and
    /// allocateContent place it: the frame centered in the box, the padding before, the element
    /// aligned in the padded frame (FormLayout finds a title's trailing edge through the boxes
    /// around its row). The box's offset, rotation and scale move no layout.
    static func elementPlacement(inBox box: WidgetPointer, width: Int) -> (start: Int, width: Int) {
        guard let content = layoutChildren(box).first, let element = layoutElement(inContent: content) else { return (0, width) }
        let layout = layout(ofBox: box)
        let inset = insetRoom(box, GTK_ORIENTATION_HORIZONTAL, crossSize: -1)
        let room = max(width - inset.before - inset.after, 0)
        let frameWidth = frameSize(box, content, layout, GTK_ORIENTATION_HORIZONTAL, boxSize: room)
        let elementWidth = elementSize(element, layout, GTK_ORIENTATION_HORIZONTAL, size: frameWidth)
        let padding = layout.padding.horizontal
        let start = inset.before + StackSolver.centeredStart(length: frameWidth, available: room) + padding.before
            + StackSolver.alignedOffset(size: elementWidth, block: frameWidth - padding.total, alignment: layout.alignment.horizontal)
        return (start, elementWidth)
    }

    static func measureBox(_ box: WidgetPointer, _ orientation: GtkOrientation, forSize: Int) -> (minimum: Int, natural: Int) {
        guard let content = layoutChildren(box).first else { return (0, 0) }
        let layout = layout(ofBox: box)
        // Height for width: the content group's height at the frame's width in a box that wide.
        var contentForSize = -1
        if forSize >= 0, orientation == GTK_ORIENTATION_VERTICAL {
            let inset = insetRoom(box, GTK_ORIENTATION_HORIZONTAL, crossSize: -1)
            contentForSize = frameSize(box, content, layout, GTK_ORIENTATION_HORIZONTAL,
                                       boxSize: max(forSize - inset.before - inset.after, 0))
        }
        let measured = measureChild(content, orientation, forSize: contentForSize)
        let frame = layout.frame(orientation)
        var minimum = frame.minimumSize(content: measured.minimum)
        var natural = frame.naturalSize(content: measured.natural, contentMinimum: measured.minimum)
        // A safe area inset view adds its length and spacing along its edge; across it, the box is
        // as long as the longer of the two.
        if let (child, marker) = insetView(box) {
            if marker.liesAlong(orientation) {
                let inset = insetRoom(box, orientation, crossSize: forSize)
                minimum += inset.before + inset.after
                natural += inset.before + inset.after
            } else {
                let across = measureChild(child, orientation, forSize: -1)
                minimum = max(minimum, across.minimum)
                natural = max(natural, insetSize(child, marker, crossSize: -1).across)
            }
        }
        return (minimum, natural)
    }

    /// The largest size a box takes (LayoutCaps): its frame's (`frameCap`, given the frame's
    /// width), with a safe area inset view's length and spacing added along its edge; across it,
    /// the larger of the frame's and the view's, as a bar that fills across widens a fixed view.
    static func cap(_ box: WidgetPointer, _ orientation: GtkOrientation, forSize: Int, frameCap: (Int) -> Int?) -> Int? {
        guard let (child, marker) = insetView(box), let content = layoutChildren(box).first else { return frameCap(forSize) }
        // A height cap for a box `forSize` wide is its frame's for the frame's width there.
        var frameWidth = -1
        if forSize >= 0, orientation == GTK_ORIENTATION_VERTICAL {
            let inset = insetRoom(box, GTK_ORIENTATION_HORIZONTAL, crossSize: -1)
            frameWidth = frameSize(box, content, layout(ofBox: box), GTK_ORIENTATION_HORIZONTAL,
                                   boxSize: max(forSize - inset.before - inset.after, 0))
        }
        guard let frame = frameCap(frameWidth) else { return nil }
        if marker.liesAlong(orientation) {
            // One that fills along its edge takes the extra length (insetTakesExtra), up to its own.
            if gtk_widget_compute_expand(child, orientation) != 0 {
                return LayoutCaps.largestSize(child, orientation, forSize: forSize).map { frame + $0 + marker.spacing }
            }
            let inset = insetRoom(box, orientation, crossSize: forSize)
            return frame + inset.before + inset.after
        }
        return LayoutCaps.largestSize(child, orientation).map { max(frame, $0) }
    }

    /// The box's safe area inset view and its marker (NodeDecorations), if any.
    private static func insetView(_ box: WidgetPointer) -> (WidgetPointer, DecorationMarker)? {
        decorations(box).first { $0.1.place == .inset }
    }

    /// A safe area inset view's size: across its edge it fills `crossSize` when it expands, else it
    /// takes its natural size up to it (its natural size when `crossSize` is -1); along the edge,
    /// its natural length for that.
    private static func insetSize(_ child: WidgetPointer, _ marker: DecorationMarker, crossSize: Int) -> (across: Int, along: Int) {
        let alongVertical = marker.edge == .top || marker.edge == .bottom
        let acrossOrientation = alongVertical ? GTK_ORIENTATION_HORIZONTAL : GTK_ORIENTATION_VERTICAL
        let alongOrientation = alongVertical ? GTK_ORIENTATION_VERTICAL : GTK_ORIENTATION_HORIZONTAL
        let measured = measureChild(child, acrossOrientation, forSize: -1)
        var across = measured.natural
        if crossSize >= 0 {
            across = Gtk.Widget(child).expands(acrossOrientation) ? crossSize : max(measured.minimum, min(measured.natural, crossSize))
        }
        let along = measureChild(child, alongOrientation, forSize: alongVertical ? across : -1).natural
        return (across, along)
    }

    /// The room a safe area inset view takes from the box along `orientation` (`crossSize` across,
    /// -1 when not known): its length and spacing, before the frame (top, leading) or after it
    /// (bottom, trailing); none along the other axis, or without an inset.
    private static func insetRoom(_ box: WidgetPointer, _ orientation: GtkOrientation, crossSize: Int) -> (before: Int, after: Int) {
        guard let (child, marker) = insetView(box), marker.liesAlong(orientation) else { return (0, 0) }
        let room = insetSize(child, marker, crossSize: crossSize).along + marker.spacing
        return marker.edge == .top || marker.edge == .leading ? (room, 0) : (0, room)
    }

    /// How far past the frame (at `frame` in a box `width` x `height`) a view that ignores the
    /// safe area reaches on each edge: through the room the box's safe area inset view takes on its
    /// edge, to the box's edge, when the frame reaches that room (as SwiftUI's view reaches into the
    /// safe area the inset sets, measured: the ignoressafearea layout parity fixtures).
    private static func safeAreaReach(_ box: WidgetPointer, frame: (x: Int, y: Int, width: Int, height: Int),
                                      width: Int, height: Int) -> (top: Int, bottom: Int, leading: Int, trailing: Int) {
        var reach = (top: 0, bottom: 0, leading: 0, trailing: 0)
        guard let (_, marker) = insetView(box) else { return reach }
        // An inset view taking the extra length takes all the room past the frame, which touches it.
        let vertical = marker.edge == .top || marker.edge == .bottom
        let takesExtra = insetTakesExtra(box, vertical ? GTK_ORIENTATION_VERTICAL : GTK_ORIENTATION_HORIZONTAL)
        switch marker.edge {
        case .top:
            if takesExtra || frame.y <= insetRoom(box, GTK_ORIENTATION_VERTICAL, crossSize: width).before { reach.top = max(frame.y, 0) }
        case .bottom:
            let end = frame.y + frame.height
            if takesExtra || end >= height - insetRoom(box, GTK_ORIENTATION_VERTICAL, crossSize: width).after { reach.bottom = max(height - end, 0) }
        case .leading:
            if takesExtra || frame.x <= insetRoom(box, GTK_ORIENTATION_HORIZONTAL, crossSize: height).before { reach.leading = max(frame.x, 0) }
        case .trailing:
            let end = frame.x + frame.width
            if takesExtra || end >= width - insetRoom(box, GTK_ORIENTATION_HORIZONTAL, crossSize: height).after { reach.trailing = max(width - end, 0) }
        }
        return reach
    }

    /// Places a safe area inset view along its edge of a box `width` x `height`.
    private static func allocateInset(_ box: WidgetPointer, width: Int, height: Int, frame: (x: Int, y: Int, width: Int, height: Int),
                                      moved transition: OpaquePointer?) {
        guard let (child, marker) = insetView(box) else { return }
        var rect = (x: 0, y: 0, width: 0, height: 0)
        switch marker.edge {
        case .top, .bottom:
            let size = insetSize(child, marker, crossSize: width)
            rect.width = size.across
            // Taking the extra length: all but the frame's and the spacing (contentFrame).
            let along = insetTakesExtra(box, GTK_ORIENTATION_VERTICAL) ? max(size.along, height - frame.height - marker.spacing) : size.along
            rect.height = min(along, height)
            rect.x = StackSolver.alignedOffset(size: size.across, block: width, alignment: marker.alignment.horizontal)
            rect.y = marker.edge == .top ? 0 : height - rect.height
        case .leading, .trailing:
            let size = insetSize(child, marker, crossSize: height)
            rect.height = size.across
            let along = insetTakesExtra(box, GTK_ORIENTATION_HORIZONTAL) ? max(size.along, width - frame.width - marker.spacing) : size.along
            rect.width = min(along, width)
            rect.y = StackSolver.alignedOffset(size: size.across, block: height, alignment: marker.alignment.vertical)
            rect.x = marker.edge == .leading ? 0 : width - rect.width
        }
        if marker.edge == .leading || marker.edge == .trailing {
            _ = measureChild(child, GTK_ORIENTATION_VERTICAL, forSize: rect.width)
        }
        var origin = graphene_point_t(x: Float(rect.x), y: Float(rect.y))
        gtk_widget_allocate(child, Int32(clamping: rect.width), Int32(clamping: rect.height), -1,
                            gsk_transform_translate(gsk_transform_ref(transition), &origin))
    }

    static func allocateBox(_ box: WidgetPointer, width: Int, height: Int) {
        guard let content = layoutChildren(box).first else { return }
        // A Group whose stack lays its children out as its own spans the stack (Group+Adwaita).
        if let element = layoutElement(inContent: content), Group.spansStack(element) {
            allocateWhole(content, width: width, height: height)
            return
        }
        let layout = layout(ofBox: box)
        var frame = contentFrame(box, width: width, height: height)
        // An element that ignores the safe area is offered the room of an ancestor's safe area inset
        // view it touches, from its new top leading corner, as a background view is (allocateDecoration).
        let inherited = inheritedSafeAreaReach(box, layout, frame: frame)
        if inherited != (0, 0, 0, 0) {
            let offered = contentFrame(box, width: width + inherited.leading + inherited.trailing,
                                       height: height + inherited.top + inherited.bottom)
            frame = (offered.x - inherited.leading, offered.y - inherited.top, offered.width, offered.height)
        }
        let reach = safeAreaReach(box, frame: frame, width: width, height: height)
        if reach != layout.safeAreaReach {
            layout.safeAreaReach = reach
            // The background views (allocateContent) reach with it, though the content group may
            // keep its size and place, when GTK would not allocate it again.
            gtk_widget_queue_allocate(content)
            // So do the views inside that ignore the safe area (inheritedSafeAreaReach).
            queueInheritedReach(box)
        }
        // An insertion transition moves the overlay and safe area inset views too, which SwiftUI
        // applies before .transition: in the box's coordinates, nil when there is none.
        let transition = transitionTransform(layout, frame: frame)
        defer { gsk_transform_unref(transition) }
        var origin = graphene_point_t(x: Float(frame.x), y: Float(frame.y))
        var transform = gsk_transform_translate(gsk_transform_ref(transition), &origin)
        if layout.hasTransform {
            transform = applyEffects(transform, layout, width: Double(frame.width), height: Double(frame.height))
        }
        gtk_widget_allocate(content, Int32(clamping: frame.width), Int32(clamping: frame.height), -1, transform)
        // Overlay views: at the frame's place in the layout, not moved by its transform.
        for (child, marker) in decorations(box) where marker.place == .overlay {
            allocateDecoration(child, marker, x: frame.x, y: frame.y, width: frame.width, height: frame.height,
                               reach: layout.safeAreaReach, moved: transition)
        }
        allocateInset(box, width: width, height: height, frame: frame, moved: transition)
    }

    /// How far an element that ignores the safe area (its box's ignoredSafeAreaEdges) reaches past
    /// its frame on each edge: through the room a safe area inset view of an ancestor's box takes on
    /// that edge, where the element's frame touches the ancestor's frame there, as SwiftUI's safe
    /// area reaches the views inside the content that touch its edge (measured: the layout parity
    /// fixture ignoressafearea-child-under-inset, a filling Color in a VStack reaching under the
    /// VStack's bottom inset). Every ancestor box with an inset counts; the farthest reach wins.
    private static func inheritedSafeAreaReach(_ box: WidgetPointer, _ layout: BoxLayout,
                                               frame: (x: Int, y: Int, width: Int, height: Int)) -> (top: Int, bottom: Int, leading: Int, trailing: Int) {
        var reach = (top: 0, bottom: 0, leading: 0, trailing: 0)
        let edges = layout.ignoredSafeAreaEdges
        // A background or overlay view reaches through its own element's inset (safeAreaReach).
        guard !edges.isEmpty, attached(on: UnsafeMutableRawPointer(box), key: decorationMarkerKey) == nil else { return reach }
        var below = box
        var ancestor = gtk_widget_get_parent(box)
        while let current = ancestor {
            // Not past a scrolling container (its scrolling moves the content without allocating
            // it again) or a popover (another surface).
            if stopsSafeAreaReach(current) { break }
            defer { below = current }
            ancestor = gtk_widget_get_parent(current)
            // Only the frame's own reach counts (so not through a gap a frame centered away from
            // the inset leaves, safeAreaReach), and not for the inset view's own content.
            guard let reached = attached(on: current, key: boxLayoutKey)?.safeAreaReach,
                  let (inset, marker) = insetView(current), inset != below,
                  edges.contains(marker.edge) else { continue }
            switch marker.edge {
            case .top: if reached.top == 0 { continue }
            case .bottom: if reached.bottom == 0 { continue }
            case .leading: if reached.leading == 0 { continue }
            case .trailing: if reached.trailing == 0 { continue }
            }
            var bounds = graphene_rect_t()
            guard gtk_widget_compute_bounds(box, current, &bounds) != 0 else { continue }
            // The ancestor is being allocated around this box: its size is already its new one.
            let width = Int(gtk_widget_get_width(current))
            let height = Int(gtk_widget_get_height(current))
            let around = contentFrame(current, width: width, height: height)
            let x = Int(Double(bounds.origin.x).rounded()) + frame.x
            let y = Int(Double(bounds.origin.y).rounded()) + frame.y
            // Touching within a pixel: places are whole pixels on both sides.
            switch marker.edge {
            case .top:
                if y <= around.y + 1 { reach.top = max(reach.top, y) }
            case .bottom:
                let end = y + frame.height
                if end >= around.y + around.height - 1 { reach.bottom = max(reach.bottom, height - end) }
            case .leading:
                if x <= around.x + 1 { reach.leading = max(reach.leading, x) }
            case .trailing:
                let end = x + frame.width
                if end >= around.x + around.width - 1 { reach.trailing = max(reach.trailing, width - end) }
            }
        }
        return reach
    }

    /// Whether the walk of inheritedSafeAreaReach stops at `widget`: a scrolling container, whose
    /// scrolling moves its content without allocating it again (and which SwiftUI's ScrollView
    /// turns the safe area into content margins for), or a popover, another surface.
    private static func stopsSafeAreaReach(_ widget: WidgetPointer) -> Bool {
        let gtkWidget = Gtk.Widget(widget)
        return gtkWidget.isA(gtk_scrolled_window_get_type()) || gtkWidget.isA(gtk_native_get_type())
    }

    /// Asks the boxes under `widget` that ignore the safe area to be allocated again, as the reach
    /// of the box around them changes: GTK does not allocate a widget again whose size it keeps.
    private static func queueInheritedReach(_ widget: WidgetPointer) {
        var child = gtk_widget_get_first_child(widget)
        while let current = child {
            child = gtk_widget_get_next_sibling(current)
            if stopsSafeAreaReach(current) { continue }
            if let layout = attached(on: current, key: boxLayoutKey), !layout.ignoredSafeAreaEdges.isEmpty {
                gtk_widget_queue_allocate(current)
            }
            queueInheritedReach(current)
        }
    }

    /// The insertion transition's transform in a box whose frame is `frame`: a scale around its
    /// anchor in the frame, then the move by a share of the frame's size and the offset. nil without
    /// one.
    private static func transitionTransform(_ layout: BoxLayout, frame: (x: Int, y: Int, width: Int, height: Int)) -> OpaquePointer? {
        guard layout.hasTransition else { return nil }
        let width = Double(frame.width)
        let height = Double(frame.height)
        var origin = graphene_point_t(x: Float(frame.x), y: Float(frame.y))
        var back = graphene_point_t(x: -origin.x, y: -origin.y)
        var transform = gsk_transform_translate(nil, &origin)
        let move = (x: layout.transitionMove.x * width + layout.transitionOffset.x,
                    y: layout.transitionMove.y * height + layout.transitionOffset.y)
        if move != (0, 0) {
            var point = graphene_point_t(x: Float(move.x), y: Float(move.y))
            transform = gsk_transform_translate(transform, &point)
        }
        if layout.transitionScale != (1, 1) {
            var anchor = graphene_point_t(x: Float(width * layout.transitionAnchor.x), y: Float(height * layout.transitionAnchor.y))
            var away = graphene_point_t(x: -anchor.x, y: -anchor.y)
            transform = gsk_transform_translate(transform, &anchor)
            transform = gsk_transform_scale(transform, Float(layout.transitionScale.x), Float(layout.transitionScale.y))
            transform = gsk_transform_translate(transform, &away)
        }
        return gsk_transform_translate(transform, &back)
    }

    /// Where the content group (the frame) is in a box `width` x `height`, and its size, as
    /// allocateBox places it: centered in a box bigger than it, as SwiftUI's parent centers it, in
    /// the room a safe area inset view leaves it.
    /// The box's offset, rotation and scale move no layout. Baselines reads it too.
    static func contentFrame(_ box: WidgetPointer, width: Int, height: Int) -> (x: Int, y: Int, width: Int, height: Int) {
        guard let content = layoutChildren(box).first else { return (0, 0, width, height) }
        let layout = layout(ofBox: box)
        // The room a safe area inset view leaves the frame.
        let across = insetRoom(box, GTK_ORIENTATION_HORIZONTAL, crossSize: height)
        let roomWidth = max(width - across.before - across.after, 0)
        let frameWidth = frameSize(box, content, layout, GTK_ORIENTATION_HORIZONTAL, boxSize: roomWidth)
        let down = insetRoom(box, GTK_ORIENTATION_VERTICAL, crossSize: width)
        let roomHeight = max(height - down.before - down.after, 0)
        let frameHeight = frameSize(box, content, layout, GTK_ORIENTATION_VERTICAL, boxSize: roomHeight, forSize: frameWidth)
        var x = across.before + StackSolver.centeredStart(length: frameWidth, available: roomWidth)
        var y = down.before + StackSolver.centeredStart(length: frameHeight, available: roomHeight)
        // An inset view taking the extra length leaves the frame at the far edge (allocateInset), by
        // its edge: its length and spacing can both be 0.
        let edge = insetView(box)?.1.edge
        if insetTakesExtra(box, GTK_ORIENTATION_HORIZONTAL) {
            x = edge == .leading ? width - frameWidth : 0
        }
        if insetTakesExtra(box, GTK_ORIENTATION_VERTICAL) {
            y = edge == .top ? height - frameHeight : 0
        }
        return (x, y, frameWidth, frameHeight)
    }

    /// Gives `child` the whole `width` x `height` at its parent's origin (measured first, as GTK
    /// expects of an allocated widget).
    private static func allocateWhole(_ child: WidgetPointer, width: Int, height: Int) {
        _ = measureChild(child, GTK_ORIENTATION_HORIZONTAL, forSize: -1)
        _ = measureChild(child, GTK_ORIENTATION_VERTICAL, forSize: width)
        gtk_widget_allocate(child, Int32(clamping: width), Int32(clamping: height), -1, nil)
    }

    /// Scale around its anchor, rotation around the center, and the offset, composed so a point
    /// of the content is offset first, then rotated, then scaled, as SwiftUI applies them.
    private static func applyEffects(_ start: OpaquePointer?, _ layout: BoxLayout, width: Double, height: Double) -> OpaquePointer? {
        var transform = start
        if layout.scale != (1, 1) {
            var anchor = graphene_point_t(x: Float(width * layout.scaleAnchor.x), y: Float(height * layout.scaleAnchor.y))
            var back = graphene_point_t(x: -anchor.x, y: -anchor.y)
            transform = gsk_transform_translate(transform, &anchor)
            transform = gsk_transform_scale(transform, Float(layout.scale.x), Float(layout.scale.y))
            transform = gsk_transform_translate(transform, &back)
        }
        if layout.rotation != 0 {
            var center = graphene_point_t(x: Float(width / 2), y: Float(height / 2))
            var back = graphene_point_t(x: -center.x, y: -center.y)
            transform = gsk_transform_translate(transform, &center)
            transform = gsk_transform_rotate(transform, Float(layout.rotation))
            transform = gsk_transform_translate(transform, &back)
        }
        if layout.offset != (0, 0) {
            var offset = graphene_point_t(x: Float(layout.offset.x), y: Float(layout.offset.y))
            transform = gsk_transform_translate(transform, &offset)
        }
        return transform
    }

    /// The element's size in one axis in a content group of `size`: offered the size less the
    /// padding, clamped to its own range, up to its cap when it expands (a frame bigger than a
    /// capped VStack centers the VStack, as SwiftUI's frame does, rather than widening it).
    private static func elementSize(_ element: WidgetPointer, _ layout: BoxLayout, _ orientation: GtkOrientation,
                                    size: Int, forSize: Int = -1) -> Int {
        let measured = measureChild(element, orientation, forSize: forSize)
        let expands = Gtk.Widget(element).expands(orientation)
        let cap = expands ? LayoutCaps.cap(element, orientation, forSize: forSize) : nil
        let offered = FrameSolver.contentSize(in: size, padding: layout.padding(orientation), minimum: measured.minimum,
                                              natural: measured.natural, expands: expands, cap: cap)
        // Across, a wrapping Text (or a stack of them) is as wide as its longest line, placed by
        // the frame's alignment (FittedWidth).
        return orientation == GTK_ORIENTATION_HORIZONTAL ? FittedWidth.width(element, given: offered) : offered
    }

    /// Whether a safe area inset view shares the box with its content (WidthForHeight).
    static func hasInsetView(_ box: WidgetPointer) -> Bool {
        insetView(box) != nil
    }

    /// The box's width when its parent gives it `width` (FittedWidth): without a frame across or
    /// a safe area inset view, its padding and its element's fitted width; else `width`.
    static func fittedWidth(_ box: WidgetPointer, given width: Int) -> Int {
        guard let content = layoutChildren(box).first, let element = layoutElement(inContent: content),
              !Group.spansStack(element), insetView(box) == nil else { return width }
        let layout = layout(ofBox: box)
        guard layout.frame.horizontal == .none else { return width }
        let elementWidth = elementSize(element, layout, GTK_ORIENTATION_HORIZONTAL, size: width)
        return min(width, max(elementWidth + layout.padding.horizontal.total, 0))
    }

    static func measureContent(_ content: WidgetPointer, _ orientation: GtkOrientation, forSize: Int) -> (minimum: Int, natural: Int) {
        guard let element = layoutElement(inContent: content) else { return (0, 0) }
        let layout = layout(ofContent: content)
        var elementForSize = -1
        if forSize >= 0, orientation == GTK_ORIENTATION_VERTICAL {
            elementForSize = elementSize(element, layout, GTK_ORIENTATION_HORIZONTAL, size: forSize)
        }
        let measured = measureChild(element, orientation, forSize: elementForSize)
        let padding = layout.padding(orientation).total
        // Negative padding can take the padded size below 0; GTK sizes are never negative.
        return (max(measured.minimum + padding, 0), max(measured.natural + padding, 0))
    }

    static func allocateContent(_ content: WidgetPointer, width: Int, height: Int) {
        guard let element = layoutElement(inContent: content) else { return }
        if Group.spansStack(element) {
            allocateWhole(element, width: width, height: height)
            return
        }
        let frame = elementFrame(content, width: width, height: height)
        var origin = graphene_point_t(x: Float(frame.x), y: Float(frame.y))
        gtk_widget_allocate(element, Int32(clamping: frame.width), Int32(clamping: frame.height), -1,
                            gsk_transform_translate(nil, &origin))
        // Background views: the framed size, behind the element.
        let reach = layout(ofContent: content).safeAreaReach
        for (child, marker) in decorations(content) where marker.place == .background {
            allocateDecoration(child, marker, x: 0, y: 0, width: width, height: height, reach: reach)
        }
    }

    /// Where the element is in a content group `width` x `height`, and its size, as
    /// allocateContent places it: after the padding, aligned in what is left by the frame's
    /// alignment. Baselines reads it too.
    static func elementFrame(_ content: WidgetPointer, width: Int, height: Int) -> (x: Int, y: Int, width: Int, height: Int) {
        guard let element = layoutElement(inContent: content) else { return (0, 0, width, height) }
        let layout = layout(ofContent: content)
        let elementWidth = elementSize(element, layout, GTK_ORIENTATION_HORIZONTAL, size: width)
        let elementHeight = elementSize(element, layout, GTK_ORIENTATION_VERTICAL, size: height, forSize: elementWidth)
        let horizontal = layout.padding.horizontal
        let vertical = layout.padding.vertical
        let x = horizontal.before + StackSolver.alignedOffset(size: elementWidth, block: width - horizontal.total,
                                                             alignment: layout.alignment.horizontal)
        let y = vertical.before + StackSolver.alignedOffset(size: elementHeight, block: height - vertical.total,
                                                           alignment: layout.alignment.vertical)
        return (x, y, elementWidth, elementHeight)
    }
}
