// Sources/Elements/AdaptiveView+Adwaita.swift
/*
 AdaptiveView on GTK: a container laid out as a GeometryReader's (greedy, offering its content its whole
 size), with the content centered, that shows one of its layouts. Core chooses the layout for a size
 (AdaptiveView.sizeChanged).

 The layout is changed before GTK draws: widgets may not be replaced while GTK lays them out, so it
 happens at the end of the frame clock's "layout" signal. GTK then lays out again before it paints (the
 clock runs the phase up to four times in one frame), so neither the old layout at the new size nor an
 empty first frame is drawn. Outside a window there is no clock, and the change follows on the next turn
 of the main loop.
*/

import CAdwaita
import Dispatch

private let adaptiveStateKey = AttachKey<AdaptiveState>("actionui-adaptive")

@MainActor private final class AdaptiveState {
    weak var node: RenderNode?
    /// The size allocated since the layout was last chosen.
    var newSize: (width: Int, height: Int)?
    /// The place of the layout whose widgets are in the container.
    var shownLayout: Int?
    private var clock: UnsafeMutableRawPointer?
    private var clockHandler: gulong = 0

    init(node: RenderNode) {
        self.node = node
    }

    /// The widget got a frame clock (it is realized). The handler is there before the first layout.
    func watchClock(of widget: WidgetPointer) {
        stopWatchingClock()
        guard let clock = gtk_widget_get_frame_clock(widget) else { return }
        self.clock = UnsafeMutableRawPointer(clock)
        clockHandler = connectSignal(UnsafeMutableRawPointer(clock), "layout", .instanceOnly, after: true) { [weak self] in
            self?.chooseLayout()
        }
    }

    func stopWatchingClock() {
        if let clock {
            g_signal_handler_disconnect(clock, clockHandler)
        }
        clock = nil
    }

    func allocated(width: Int, height: Int) {
        // Only a size for another layout asks for one more layout pass: the clock runs at most four in a
        // frame, and each level of nested AdaptiveViews needs one.
        guard let node, width > 0, height > 0,
              let index = AdaptiveLayout.index(in: AdaptiveView.layouts(of: node.element), width: Double(width), height: Double(height)),
              index != node.model.layoutInUse else {
            newSize = nil
            return
        }
        newSize = (width, height)
        if let clock {
            // Already in that phase, or an allocation outside it: either way it comes before the paint.
            gdk_frame_clock_request_phase(OpaquePointer(clock), GDK_FRAME_CLOCK_PHASE_LAYOUT)
        } else {
            _ = runAfter(milliseconds: 0) { [weak self] in self?.chooseLayout() }
        }
    }

    private func chooseLayout() {
        guard let size = newSize, let node, node.isAttached, let widget = node.widget else { return }
        newSize = nil
        let element = node.element
        let model = node.model
        let windowUUID = node.windowUUID
        var dismissActions: [PresentationDismissal] = []
        guard AdaptiveView.sizeChanged(width: Double(size.width), height: Double(size.height), element: element, model: model,
                                       windowUUID: windowUUID, leaving: {
                                           dismissActions = $0
                                           syncContainerChildren(node, widget, [])
                                       }) else { return }
        // The change marked the node; its new widgets are made now, not after the paint.
        SyncScheduler.shared.flush()
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                AdaptiveView.layoutChanged(element: element, model: model, windowUUID: windowUUID)
                for action in dismissActions { action.fire(windowUUID: windowUUID) }
            }
        }
    }
}

extension AdaptiveView: ActionUIAdwaitaRenderer {
    static func makeWidget(_ node: RenderNode) -> WidgetPointer {
        let widget = makeContainer(layoutType: GeometryReader.layoutType())
        guard node.model.templateContext == nil else {
            ActionUIModel.shared.logger.log(templateWarning, .warning)
            return widget
        }
        let state = AdaptiveState(node: node)
        attach(state, to: widget, key: adaptiveStateKey)
        let geometry = GeometryState()
        geometry.horizontal = .center
        geometry.vertical = .center
        geometry.alignsOverflow = true
        geometry.allocated = { [weak state] in state?.allocated(width: $0, height: $1) }
        attach(geometry, to: widget, key: geometryStateKey)
        gtk_widget_set_hexpand(widget, 1)
        gtk_widget_set_vexpand(widget, 1)
        let instance = UnsafeMutableRawPointer(widget)
        connectSignal(instance, "realize", .instanceOnly) { [weak state] in state?.watchClock(of: widget) }
        connectSignal(instance, "unrealize", .instanceOnly) { [weak state] in state?.stopWatchingClock() }
        return widget
    }

    static func update(_ widget: WidgetPointer, _ node: RenderNode) {
        guard let state = attached(on: widget, key: adaptiveStateKey) else {
            Gtk.Widget(node.outerWidget).isVisible = false  // in a template, as an EmptyView
            return
        }
        // The value is set with the layout in use (WindowModel.useLayout).
        _ = node.model.value
        if state.shownLayout != node.model.layoutInUse {
            // Two layouts may have one id in common at their root: new widgets all the same.
            state.shownLayout = node.model.layoutInUse
            syncContainerChildren(node, widget, [])
        }
        syncContainerChildren(node, widget, content(of: node.element, model: node.model).map { [$0] } ?? [])
    }
}
