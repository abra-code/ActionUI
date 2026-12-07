// Sources/Layout/StackLayout.swift
/*
 VStack and HStack on GTK: a GtkLayoutManager subclass, registered from Swift, that measures and
 places a container's children with StackSolver's arithmetic.

 - Cross axis: every child is offered the stack's cross size and takes it clamped to its range (a
   child that expands in that axis takes all of it, up to its frame's maximum). The children form
   a block as wide as the widest of them, centered in the stack; each child is aligned inside the
   block by the stack's alignment, so VStack(alignment: .leading) aligns to the stack's leading
   edge, not the window's. An HStack on firstTextBaseline or lastTextBaseline lines up its
   children's first text baselines instead (Baselines; one without text by its bottom).
 - Main axis: StackSolver.mainSizes, the group centered when it does not fill the stack (aligned
   as its fixed frame aligns it when that frame proposes the stack its size). Spacers
   (SpacerMarker on the child) come last and get no default spacing, as in SwiftUI; a child with a
   LayoutPriority (a LabeledContent's title) is offered space before the others.
 - Height for width: a VStack's children are measured for the width they get, and an HStack's
   height is measured for the widths it gives its children, so wrapping text gets taller in a
   narrower stack.
 - A child expands where GTK's computed expand flag says so (set by its renderer, or by its frame
   through its modifier box, and propagated from its own children as in SwiftUI), up to the cap
   LayoutCaps finds for it: its frame's maximum, or what its own children take at most.
 - A lazy stack (LazyVStack, LazyHStack; StackConfiguration.isLazy) lays out as measured on macOS
   27: it takes all the room it is offered across its axis, its children aligned in that whole
   size (a LazyVStack is as wide as its column, in an HStack it takes the rest of the width), and
   does not expand along it, each child taking its natural length there (a Color is 10 long, not
   stretched). Its renderer sets its expand flags (setLazy).
*/

import CAdwaita

/// A stack's axis.
enum StackAxis {
    case vertical, horizontal
}

/// A stack's settings, attached to its container widget; the renderer's update sets them.
@MainActor
final class StackConfiguration {
    var axis: StackAxis
    var spacing: Int
    /// The stack was given no spacing (SwiftUI's default): there is none next to a Spacer.
    var isDefaultSpacing: Bool
    var alignment: StackSolver.Alignment
    /// An HStack lines up its children's first text baselines (firstTextBaseline and
    /// lastTextBaseline; Baselines) instead of aligning them by `alignment`.
    var alignsBaselines = false
    /// A LazyVStack or LazyHStack: it fills across its axis and gives each child its natural
    /// length along it (setLazy).
    var isLazy = false

    init(axis: StackAxis, spacing: Int, isDefaultSpacing: Bool, alignment: StackSolver.Alignment) {
        self.axis = axis
        self.spacing = spacing
        self.isDefaultSpacing = isDefaultSpacing
        self.alignment = alignment
    }
}

/// Attached to a Spacer's widget: its stack places it after the other children and puts no
/// default spacing next to it (StackChild.isSpacer). A box wrapping a Spacer must carry it too.
@MainActor
final class SpacerMarker {}

/// Attached to a stack's child that SwiftUI offers space before its siblings (StackChild.priority):
/// a LabeledContent's title.
@MainActor
final class LayoutPriority {
    let value: Int

    init(_ value: Int) {
        self.value = value
    }
}

let stackConfigurationKey = AttachKey<StackConfiguration>("actionui-stack")
let spacerMarkerKey = AttachKey<SpacerMarker>("actionui-spacer")
let layoutPriorityKey = AttachKey<LayoutPriority>("actionui-layout-priority")

nonisolated(unsafe) private var stackLayoutType: GType = 0

@MainActor
enum StackLayout {
    /// SwiftUI's usual spacing between controls, for a stack that gives none.
    static let defaultSpacing = 8.0

    /// A new, empty stack container.
    static func makeStack(axis: StackAxis) -> WidgetPointer {
        let widget = makeContainer(layoutType: layoutType())
        attach(StackConfiguration(axis: axis, spacing: 0, isDefaultSpacing: false, alignment: .center),
               to: widget, key: stackConfigurationKey)
        return widget
    }

    /// Makes a stack lay out as a LazyVStack or LazyHStack: it expands across its axis whatever its
    /// children do, and not along it, where each child takes its natural length.
    static func setLazy(_ widget: WidgetPointer) {
        guard let configuration = attached(on: widget, key: stackConfigurationKey) else { return }
        configuration.isLazy = true
        let fillsWidth = configuration.axis == .vertical
        gtk_widget_set_hexpand(widget, fillsWidth ? 1 : 0)
        gtk_widget_set_vexpand(widget, fillsWidth ? 0 : 1)
    }

    /// Sets a stack's spacing (nil: SwiftUI's default, none next to a Spacer) and alignment (an
    /// HStack's by text baselines with `alignsBaselines`), relaying it out only when they changed.
    static func configure(_ widget: WidgetPointer, spacing: Double?, alignment: StackSolver.Alignment,
                          alignsBaselines: Bool = false) {
        guard let configuration = attached(on: widget, key: stackConfigurationKey) else { return }
        let points = StackSolver.length(spacing ?? defaultSpacing)
        let isDefault = spacing == nil
        guard configuration.spacing != points || configuration.isDefaultSpacing != isDefault
                || configuration.alignment != alignment || configuration.alignsBaselines != alignsBaselines else { return }
        configuration.spacing = points
        configuration.isDefaultSpacing = isDefault
        configuration.alignment = alignment
        configuration.alignsBaselines = alignsBaselines
        gtk_widget_queue_resize(widget)
    }

    static func layoutType() -> GType {
        if stackLayoutType != 0 { return stackLayoutType }
        var info = GTypeInfo()
        info.class_size = guint16(MemoryLayout<GtkLayoutManagerClass>.size)
        info.instance_size = guint16(MemoryLayout<GtkLayoutManager>.size)
        info.class_init = { klass, _ in
            guard let klass else { return }
            let layoutClass = klass.assumingMemoryBound(to: GtkLayoutManagerClass.self)
            layoutClass.pointee.get_request_mode = { _, _ in GTK_SIZE_REQUEST_HEIGHT_FOR_WIDTH }
            layoutClass.pointee.measure = { _, widget, orientation, forSize, minimum, natural, minimumBaseline, naturalBaseline in
                guard let widget else { return }
                let size = MainActor.assumeIsolated { StackLayout.measure(widget, orientation, forSize: Int(forSize)) }
                minimum?.pointee = Int32(clamping: size.minimum)
                natural?.pointee = Int32(clamping: size.natural)
                minimumBaseline?.pointee = -1
                naturalBaseline?.pointee = -1
            }
            layoutClass.pointee.allocate = { _, widget, width, height, _ in
                guard let widget else { return }
                MainActor.assumeIsolated { StackLayout.allocate(widget, width: Int(width), height: Int(height)) }
            }
        }
        stackLayoutType = g_type_register_static(gtk_layout_manager_get_type(), "ActionUIStackLayout", &info, GTypeFlags(rawValue: 0))
        return stackLayoutType
    }

    // MARK: Measuring children

    private struct Measured {
        var minimum: Int
        var natural: Int
    }

    private static func measureChild(_ child: WidgetPointer, _ orientation: GtkOrientation, forSize: Int = -1) -> Measured {
        let size = Gtk.Widget(child).measure(orientation, forSize: forSize)
        return Measured(minimum: size.minimum, natural: size.natural)
    }

    /// A child as StackSolver sees it in one axis, measured for `forSize` in the other. Along a
    /// lazy stack's axis (`natural`) it takes its natural length, neither more nor less.
    private static func stackChild(_ child: WidgetPointer, _ orientation: GtkOrientation, forSize: Int = -1,
                                   natural: Bool = false) -> StackChild {
        let size = measureChild(child, orientation, forSize: forSize)
        var result: StackChild
        if natural {
            let length = max(size.natural, size.minimum)
            result = .fixed(minimum: length, natural: length)
        } else if Gtk.Widget(child).expands(orientation) {
            result = .expanding(minimum: size.minimum, cap: LayoutCaps.cap(child, orientation, forSize: forSize))
        } else {
            result = .fixed(minimum: size.minimum, natural: size.natural)
        }
        result.isSpacer = isSpacer(child)
        result.priority = attached(on: child, key: layoutPriorityKey)?.value ?? 0
        return result
    }

    private static func isSpacer(_ child: WidgetPointer) -> Bool {
        attached(on: child, key: spacerMarkerKey) != nil
    }

    /// The spacing between the stack's neighboring children (none next to a Spacer when the stack
    /// was given no spacing); a Form's rows are spaced by FormLayout.
    static func gaps(_ widget: WidgetPointer, _ children: [WidgetPointer], _ stack: StackConfiguration) -> [Int] {
        FormLayout.rowGaps(widget, children, stack) ?? uniformGaps(children, stack)
    }

    /// The stack's spacing between every two neighbors (none next to a Spacer's edge when the stack
    /// was given no spacing: spacerAtEdge).
    static func uniformGaps(_ children: [WidgetPointer], _ stack: StackConfiguration) -> [Int] {
        guard children.count > 1 else { return [] }
        guard stack.isDefaultSpacing else { return Array(repeating: stack.spacing, count: children.count - 1) }
        return (1..<children.count).map { index in
            let besideSpacer = spacerAtEdge(children[index - 1], stack.axis, leading: false)
                || spacerAtEdge(children[index], stack.axis, leading: true)
            return besideSpacer ? 0 : stack.spacing
        }
    }

    /// Whether `child`'s leading (else trailing) edge along `axis` is a Spacer's, so that a stack
    /// given no spacing puts none on that side of it, as SwiftUI does: a Spacer's box
    /// (SpacerMarker), or the box of a stack along the same axis whose first (last) child is such.
    /// Measured on macOS and iOS: an HStack holding only a Spacer gets no spacing in an HStack
    /// (hstack-spacer-only-stack-no-spacing); HStack { Spacer; Color } none before it and the
    /// default after it, HStack { Color; Spacer } the reverse (hstack-nested-spacer-leading-edge,
    /// hstack-nested-spacer-trailing-edge). It still shares the room as any expanding child
    /// (StackChild.isSpacer stays a Spacer's own: hstack-spacer-stack-shares-room).
    static func spacerAtEdge(_ child: WidgetPointer, _ axis: StackAxis, leading: Bool) -> Bool {
        if isSpacer(child) {
            return true
        }
        // The element's widget, through the boxes around it (a Group's child box wraps the
        // element's own box).
        // Padding or a frame hides the nested stack's edge, a background does not (measured on macOS
        // and iOS: hstack-padded-nested-spacer-edge, hstack-framed-nested-spacer-edge,
        // hstack-background-nested-spacer-edge).
        var widget = child
        while let layout = attached(on: widget, key: boxLayoutKey) {
            if layout.padding.horizontal.total != 0 || layout.padding.vertical.total != 0
                || layout.frame.horizontal != .none || layout.frame.vertical != .none {
                return false
            }
            guard let content = ModifierBox.content(of: widget),
                  let inner = ModifierBox.element(inContent: content) else { return false }
            widget = inner
        }
        guard let inner = attached(on: widget, key: stackConfigurationKey), inner.axis == axis, !inner.isLazy,
              let edge = leading ? stackChildren(widget).first : stackChildren(widget).last else {
            return false
        }
        return spacerAtEdge(edge, axis, leading: leading)
    }

    private static func configuration(_ widget: WidgetPointer) -> StackConfiguration {
        attached(on: widget, key: stackConfigurationKey)
            ?? StackConfiguration(axis: .vertical, spacing: 0, isDefaultSpacing: false, alignment: .center)
    }

    private static func orientations(_ axis: StackAxis) -> (main: GtkOrientation, cross: GtkOrientation) {
        axis == .vertical
            ? (GTK_ORIENTATION_VERTICAL, GTK_ORIENTATION_HORIZONTAL)
            : (GTK_ORIENTATION_HORIZONTAL, GTK_ORIENTATION_VERTICAL)
    }

    /// Each of `children`'s widths when the stack is `width` wide, as allocate gives them: a
    /// VStack offers each its width (less its offset in a Form), an HStack shares the width out
    /// along its axis.
    static func childWidths(_ widget: WidgetPointer, _ children: [WidgetPointer], width: Int) -> [Int] {
        let stack = configuration(widget)
        if stack.axis == .vertical {
            return verticalChildWidths(widget, children, offsets: leadingOffsets(widget, children, width: width), width: width)
        }
        return horizontalWidths(widget, children, width: width, gaps: gaps(widget, children, stack),
                                proposal: exactProposal(widget, GTK_ORIENTATION_HORIZONTAL)?.size)
    }

    /// What the stack is proposed along `orientation` when that is known exactly: its box's fixed
    /// frame, less the padding, as SwiftUI's frame proposes its size to its content, and how the
    /// frame aligns its content there. A box with no frame there passes on what it is proposed,
    /// less its padding, so a Group's frame (on a child box around the element's own box,
    /// Group+Adwaita) counts too. nil when no box gives a fixed size there: the stack was given
    /// what it takes, where SwiftUI's parent usually proposed more (StackSolver.mainSizes).
    private static func exactProposal(_ widget: WidgetPointer, _ orientation: GtkOrientation)
        -> (size: Int, alignment: StackSolver.Alignment)? {
        guard let content = gtk_widget_get_parent(widget), let box = gtk_widget_get_parent(content),
              ModifierBox.content(of: box) == content, ModifierBox.element(inContent: content) == widget,
              let layout = attached(on: UnsafeMutableRawPointer(box), key: boxLayoutKey) else { return nil }
        let padding = layout.padding(orientation).total
        if let fixed = layout.frame(orientation).fixed {
            return (max(fixed - padding, 0), layout.alignment(orientation))
        }
        // A safe area inset view along the axis would take its room out of what is passed on.
        let hasInset = layoutChildren(box).contains { child in
            attached(on: UnsafeMutableRawPointer(child), key: decorationMarkerKey).map { $0.place == .inset && $0.liesAlong(orientation) } ?? false
        }
        guard layout.frame(orientation) == .none, !hasInset, let outer = exactProposal(box, orientation) else { return nil }
        return (max(outer.size - padding, 0), outer.alignment)
    }

    /// Where the children, `length` long with their gaps, start along the axis of a stack
    /// `available` long: centered, as SwiftUI's parent centers a stack. Shared out of an exact
    /// proposal they can take less than the stack's allocation (its children's largest sizes),
    /// where SwiftUI's stack is as long as its children and its frame aligns it: aligned as the
    /// frame aligns its content then (measured: hstack-ideal-exact-width-leading).
    private static func groupStart(length: Int, available: Int,
                                   proposal: (size: Int, alignment: StackSolver.Alignment)?) -> Int {
        guard let proposal else { return StackSolver.centeredStart(length: length, available: available) }
        return StackSolver.alignedOffset(size: length, block: available, alignment: proposal.alignment)
    }

    /// A VStack's children's widths when it is `width` wide: each is offered the width less its
    /// offset, and a wrapping Text takes its longest line of it (FittedWidth).
    private static func verticalChildWidths(_ widget: WidgetPointer, _ children: [WidgetPointer], offsets: [Int], width: Int) -> [Int] {
        // A Form row whose title wraps is as wide as the width its title was laid out at (FormLayout).
        let caps = FormLayout.widthCaps(widget, children, width: width)
        return children.enumerated().map { index, child in
            let offered = min(width - offsets[index], caps?[index] ?? Int.max)
            return FittedWidth.width(child, given: stackChild(child, GTK_ORIENTATION_HORIZONTAL).size(offered: offered))
        }
    }

    /// An HStack's children's widths when it is `width` wide (StackSolver.mainSizes): a wrapping
    /// Text takes its longest line of what it is offered, and the children offered space after it
    /// share what it leaves (FittedWidth). A lazy stack's children take their natural widths.
    private static func horizontalWidths(_ widget: WidgetPointer, _ children: [WidgetPointer], width: Int,
                                         gaps: [Int], proposal: Int?) -> [Int] {
        let stack = configuration(widget)
        let ranges = children.map { stackChild($0, GTK_ORIENTATION_HORIZONTAL, natural: stack.isLazy) }
        return StackSolver.mainSizes(ranges, available: width, gaps: gaps, proposal: proposal,
                                     fit: stack.isLazy ? nil : { FittedWidth.width(children[$0], given: $1) })
    }

    /// The stack's width when its parent gives it `width` (FittedWidth): a VStack as wide as its
    /// widest child, an HStack its children and gaps; a lazy stack, an HStack with a child that
    /// expands across (a Spacer takes the rest), or a Group's flattened stack, `width`.
    static func fittedWidth(_ widget: WidgetPointer, given width: Int) -> Int {
        let stack = configuration(widget)
        let children = stackChildren(widget)
        guard !stack.isLazy, !Group.isFlattened(widget), !children.isEmpty else { return width }
        if stack.axis == .vertical {
            let offsets = leadingOffsets(widget, children, width: width)
            let widths = verticalChildWidths(widget, children, offsets: offsets, width: width)
            return min(width, zip(offsets, widths).map(+).max() ?? width)
        }
        guard !children.contains(where: { Gtk.Widget($0).expands(GTK_ORIENTATION_HORIZONTAL) }) else { return width }
        let gaps = Self.gaps(widget, children, stack)
        let proposal = exactProposal(widget, GTK_ORIENTATION_HORIZONTAL)?.size
        let widths = horizontalWidths(widget, children, width: width, gaps: gaps, proposal: proposal)
        let fitted = StackSolver.length(of: widths, gaps: gaps)
        guard fitted < width else { return width }
        // Given `fitted`, the stack shares that out anew, and a child offered less than it took of
        // `width` can wrap into other lines (two wrapping Texts: the first offered half of the
        // narrower width): only a width the children keep their widths in is the stack's own.
        let refitted = horizontalWidths(widget, children, width: fitted, gaps: gaps, proposal: proposal)
        return refitted == widths ? fitted : width
    }

    /// Where each of `children` starts across a stack `width` wide, and its width, as allocate
    /// places it: an HStack's one after another, centered as a group; a VStack's in a block as
    /// wide as the widest of them (from its offset in a Form; a LazyVStack's as wide as the stack),
    /// centered, each aligned in the block by the stack's alignment. FormLayout reads it to find
    /// the titles inside a row.
    static func horizontalPlacements(_ widget: WidgetPointer, _ children: [WidgetPointer], width: Int) -> [(x: Int, width: Int)] {
        let stack = configuration(widget)
        if stack.axis == .horizontal {
            let gaps = Self.gaps(widget, children, stack)
            let proposal = exactProposal(widget, GTK_ORIENTATION_HORIZONTAL)
            let widths = horizontalWidths(widget, children, width: width, gaps: gaps, proposal: proposal?.size)
            var x = groupStart(length: StackSolver.length(of: widths, gaps: gaps), available: width, proposal: proposal)
            return widths.enumerated().map { index, size in
                defer { x += size + (index < gaps.count ? gaps[index] : 0) }
                return (x, size)
            }
        }
        let offsets = leadingOffsets(widget, children, width: width)
        let widths = verticalChildWidths(widget, children, offsets: offsets, width: width)
        // A lazy stack's children are aligned in its whole width.
        let widest = zip(offsets, widths).map(+).max() ?? 0
        let block = stack.isLazy ? max(widest, width) : widest
        let blockStart = StackSolver.centeredStart(length: block, available: width)
        return widths.indices.map { index in
            let aligned = StackSolver.alignedOffset(size: widths[index], block: block - offsets[index], alignment: stack.alignment)
            return (blockStart + offsets[index] + aligned, widths[index])
        }
    }

    /// Each child's leading offset: after a Form's label column (FormLayout), else 0. `width`: the
    /// stack's width, when known (nil: its rows at their natural widths, as when it is measured).
    /// `atMinimum`: for the stack's minimum width (FormLayout.offsets).
    static func leadingOffsets(_ widget: WidgetPointer, _ children: [WidgetPointer], width: Int? = nil,
                               atMinimum: Bool = false) -> [Int] {
        FormLayout.offsets(widget, children, width: width, atMinimum: atMinimum) ?? Array(repeating: 0, count: children.count)
    }

    // MARK: Measure

    private static func measure(_ widget: WidgetPointer, _ orientation: GtkOrientation, forSize: Int) -> Measured {
        // A Group's widget whose stack places its children takes no size of its own: its box is
        // given the whole stack, which may be smaller than its children stacked (an HStack's
        // height), and GTK (with consistency checks) refuses an allocation below the minimum.
        if Group.isFlattened(widget) { return Measured(minimum: 0, natural: 0) }
        let stack = configuration(widget)
        let children = stackChildren(widget)
        guard !children.isEmpty else { return Measured(minimum: 0, natural: 0) }
        let (main, cross) = orientations(stack.axis)
        // Height for width: the children's heights at the widths the stack gives them (a VStack
        // offers each its width, an HStack shares it out).
        var forSizes = Array(repeating: -1, count: children.count)
        if orientation == GTK_ORIENTATION_VERTICAL, forSize >= 0 {
            forSizes = childWidths(widget, children, width: forSize)
        }

        if orientation == main {
            // Only along the axis: a Form's gaps walk its rows for text (FormLayout.rowGaps).
            let spacing = Self.gaps(widget, children, stack).reduce(0, +)
            var total = Measured(minimum: spacing, natural: spacing)
            for (index, child) in children.enumerated() {
                let size = measureChild(child, main, forSize: forSizes[index])
                // A lazy stack's children keep their natural length: it cannot be made shorter.
                total.minimum += stack.isLazy ? max(size.natural, size.minimum) : size.minimum
                total.natural += size.natural
            }
            return total
        }

        // Cross axis: the widest child, from its offset in a Form.
        let offsets = cross == GTK_ORIENTATION_HORIZONTAL
            ? leadingOffsets(widget, children) : Array(repeating: 0, count: children.count)
        let minimumOffsets = cross == GTK_ORIENTATION_HORIZONTAL
            ? leadingOffsets(widget, children, atMinimum: true) : offsets
        if stack.alignsBaselines, cross == GTK_ORIENTATION_VERTICAL {
            return baselineHeight(children, forSizes: forSizes)
        }
        var total = Measured(minimum: 0, natural: 0)
        for (index, child) in children.enumerated() {
            let size = measureChild(child, cross, forSize: forSizes[index])
            total.minimum = max(total.minimum, minimumOffsets[index] + size.minimum)
            total.natural = max(total.natural, offsets[index] + size.natural)
        }
        return total
    }

    /// The height of an HStack that lines up its children's first text baselines (placements):
    /// the most of a child above its baseline and the most below, each at the child's minimum and
    /// natural height, and its width (`forSizes`, else its natural width).
    private static func baselineHeight(_ children: [WidgetPointer], forSizes: [Int]) -> Measured {
        var above = Measured(minimum: 0, natural: 0)
        var below = Measured(minimum: 0, natural: 0)
        for (index, child) in children.enumerated() {
            let size = measureChild(child, GTK_ORIENTATION_VERTICAL, forSize: forSizes[index])
            let width = forSizes[index] >= 0 ? forSizes[index] : measureChild(child, GTK_ORIENTATION_HORIZONTAL).natural
            let minimumBaseline = Baselines.first(child, width: width, height: size.minimum) ?? size.minimum
            let naturalBaseline = Baselines.first(child, width: width, height: size.natural) ?? size.natural
            above.minimum = max(above.minimum, minimumBaseline)
            above.natural = max(above.natural, naturalBaseline)
            below.minimum = max(below.minimum, size.minimum - minimumBaseline)
            below.natural = max(below.natural, size.natural - naturalBaseline)
        }
        return Measured(minimum: above.minimum + below.minimum, natural: above.natural + below.natural)
    }

    // MARK: Allocate

    private static func allocate(_ widget: WidgetPointer, width: Int, height: Int) {
        // A Group's widget whose stack places its children: nothing to place here but the child
        // boxes of a Group in it whose children the stack places too.
        if Group.isFlattened(widget) {
            Group.allocateNestedGroups(in: widget, width: width, height: height)
            return
        }
        Group.allocateGroups(in: widget, width: width, height: height)
        let children = stackChildren(widget)
        guard !children.isEmpty else { return }
        for (child, place) in zip(children, placements(widget, children, width: width, height: height)) {
            var origin = graphene_point_t(x: Float(place.x), y: Float(place.y))
            gtk_widget_allocate(child, Int32(clamping: place.width), Int32(clamping: place.height), -1,
                                gsk_transform_translate(nil, &origin))
        }
    }

    /// Each of `children`'s place and size in a stack `width` x `height`, as allocate gives them.
    /// The widths and places across first (horizontalPlacements); the heights depend on them. A
    /// VStack's children follow one another, centered as a group; an HStack's are aligned in a
    /// block as tall as the tallest, centered, or line up their first text baselines (Baselines;
    /// one without text by its bottom), the block then as tall as the most above a baseline and
    /// the most below one.
    static func placements(_ widget: WidgetPointer, _ children: [WidgetPointer], width: Int, height: Int)
        -> [(x: Int, y: Int, width: Int, height: Int)] {
        let stack = configuration(widget)
        let gaps = Self.gaps(widget, children, stack)
        let across = horizontalPlacements(widget, children, width: width)
        var heights: [Int]
        var ys: [Int]
        if stack.axis == .vertical {
            let rows = children.enumerated().map {
                stackChild($1, GTK_ORIENTATION_VERTICAL, forSize: across[$0].width, natural: stack.isLazy)
            }
            let proposal = exactProposal(widget, GTK_ORIENTATION_VERTICAL)
            heights = StackSolver.mainSizes(rows, available: height, gaps: gaps, proposal: proposal?.size)
            var position = groupStart(length: StackSolver.length(of: heights, gaps: gaps), available: height, proposal: proposal)
            ys = heights.enumerated().map { index, size in
                defer { position += size + (index < gaps.count ? gaps[index] : 0) }
                return position
            }
        } else {
            heights = children.enumerated().map {
                stackChild($1, GTK_ORIENTATION_VERTICAL, forSize: across[$0].width).size(offered: height)
            }
            if stack.alignsBaselines {
                let baselines = children.indices.map {
                    Baselines.first(children[$0], width: across[$0].width, height: heights[$0]) ?? heights[$0]
                }
                let above = baselines.max() ?? 0
                let below = zip(heights, baselines).map { $0 - $1 }.max() ?? 0
                let blockStart = StackSolver.centeredStart(length: above + below, available: height)
                ys = baselines.map { blockStart + above - $0 }
            } else {
                // A LazyHStack's children are aligned in its whole height.
                let tallest = heights.max() ?? 0
                let block = stack.isLazy ? max(tallest, height) : tallest
                let blockStart = StackSolver.centeredStart(length: block, available: height)
                ys = heights.map { blockStart + StackSolver.alignedOffset(size: $0, block: block, alignment: stack.alignment) }
            }
        }
        return children.indices.map { (across[$0].x, ys[$0], across[$0].width, heights[$0]) }
    }
}
