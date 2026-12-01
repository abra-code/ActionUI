// Sources/Runtime/BoxAnimation.swift
/*
 The `animation` modifier on the WinUI renderer, as the GTK renderer's BoxAnimation runs it.

 When it runs, as on Apple (View.applyModifiers' .animation(_:value:)): a sync of an element that
 declares an animation animates when its trigger (BaseModifiers.Animation.trigger) differs from the
 one its box saw at the sync before. Without `value` that is every host mutation of the element
 (setElementProperty, setElementState, setElementValue); with it, a change of the watched property,
 state or value. The first sync, a sync in which the animation is new, and what the user's own input
 changes do not animate.

 What moves, with SwiftUI's curves (AnimationTiming): what the box draws itself (ModifierBox), its
 opacity, offset, rotation, scale, shadow and corner radius, from what the box shows (part of the way
 through an earlier animation too) to the new values, a frame at a time before WinUI draws each frame
 (CompositionTarget.Rendering), the frame's matrix computed in SwiftUI's order as for a value that does
 not animate. A spring can pass its target and come back, as SwiftUI's does; opacity stays in 0...1,
 a shadow's blur and a corner radius at 0 or more (and the radius at most half the frame's shorter
 side, as at rest). No radius is a radius of 0: a corner radius that appears or goes moves too. A
 new animation starts from rest where the last one was (SwiftUI's carries the speed on), as on Linux.
 The colors the element's sync paints (its background, border, foregroundStyle on a shape or text, a
 fill or stroke) move from the solid color painted before to the new one with the same curve, through
 a WinUI storyboard on the element's brush sampled from the curve (Paint.animating,
 actionUIWinUIElementAnimateBrush), a named color or a translucent theme color too (to its value in the
 element's theme); one of WinUI's theme brushes as the new paint, or none, changes at once.
 At once: hidden (whose opacity change is not animated, as hidden also stops input), a shadow that
 appears or goes, the scale anchor and the clip shape.
 Not animated yet: layout (a changed frame, padding or alignment, and what moves in a stack because of
 it, which SwiftUI animates too, and Linux does not); a RoundedRectangle's own cornerRadius property;
 the transition modifier's insertion.
*/

import CWinUI

/// What a box draws that an animation moves: opacity, offset, then rotation in degrees, then scale
/// (BoxGeometry.transform), the shadow, and the corner radius (0 for square).
struct BoxVisuals: Equatable {
    var opacity = 1.0
    var offsetX = 0.0
    var offsetY = 0.0
    var rotation = 0.0
    var scaleX = 1.0
    var scaleY = 1.0
    var shadow: BoxGeometry.Shadow?
    var cornerRadius = 0.0

    init() {}

    init(_ geometry: BoxGeometry) {
        cornerRadius = geometry.cornerRadius ?? 0
        opacity = geometry.opacity
        offsetX = geometry.offset.x
        offsetY = geometry.offset.y
        rotation = geometry.rotation
        scaleX = geometry.scale.x
        scaleY = geometry.scale.y
        shadow = geometry.shadow
    }

    /// The visuals `progress` of the way from `from` to `to` (0 is `from`, 1 is `to`; a spring passes 1
    /// and comes back). A shadow that appears or goes does so at once.
    static func interpolated(_ from: BoxVisuals, _ to: BoxVisuals, _ progress: Double) -> BoxVisuals {
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * progress }
        func unit(_ value: Double) -> Double { min(max(value, 0), 1) }
        var result = to
        result.opacity = unit(mix(from.opacity, to.opacity))
        result.offsetX = mix(from.offsetX, to.offsetX)
        result.offsetY = mix(from.offsetY, to.offsetY)
        result.rotation = mix(from.rotation, to.rotation)
        result.scaleX = mix(from.scaleX, to.scaleX)
        result.scaleY = mix(from.scaleY, to.scaleY)
        result.cornerRadius = max(mix(from.cornerRadius, to.cornerRadius), 0)
        if let start = from.shadow, let end = to.shadow {
            let color = ActionUIWinUIColor(red: unit(mix(start.color.red, end.color.red)),
                                           green: unit(mix(start.color.green, end.color.green)),
                                           blue: unit(mix(start.color.blue, end.color.blue)),
                                           alpha: unit(mix(start.color.alpha, end.color.alpha)))
            result.shadow = BoxGeometry.Shadow(color: color, radius: max(mix(start.radius, end.radius), 0),
                                               x: mix(start.x, end.x), y: mix(start.y, end.y))
        }
        return result
    }
}

/// One box's running animation: from what the box showed to its new visuals, drawn through `draw` at
/// each frame. Owned by its box; the frame tick and the delay hold it weakly.
@MainActor
final class BoxAnimator {
    /// Draws visuals on the box.
    private let draw: (BoxVisuals) -> Void
    private var from = BoxVisuals()
    private var to = BoxVisuals()
    private var timing = AnimationTiming(curve: .bezier(x1: 0, y1: 0, x2: 1, y2: 1, duration: 0))
    /// The frame tick (actionUIWinUIRenderingAdd), 0 when none.
    private var tickToken: UInt64 = 0
    /// The rendering time of the first frame after the delay, which the curve counts from.
    private var startSeconds: Double?
    /// Counts the animations started, so a delay that ends after its animation was stopped or replaced
    /// starts nothing.
    private var generation = 0
    private var waitsForDelay = false
    private var warned = false

    init(draw: @escaping (BoxVisuals) -> Void) {
        self.draw = draw
    }

    isolated deinit {
        stop()
    }

    /// Animates from `start` (what the box shows now) to `end` with `timing`. The box draws `start` first.
    func run(from start: BoxVisuals, to end: BoxVisuals, timing: AnimationTiming) {
        stop()
        from = start
        to = end
        self.timing = timing
        generation &+= 1
        // What changes at once (a shadow appearing or going) does so now.
        draw(BoxVisuals.interpolated(from, to, 0))
        guard timing.delay > 0 else {
            begin()
            return
        }
        let context = Unmanaged.passRetained(DelayedStart(self, generation: generation)).toOpaque()
        let milliseconds = Int32(min((timing.delay * 1000).rounded(), Double(Int32.max)))
        waitsForDelay = true
        if !actionUIWinUIPostDelayed(milliseconds, boxAnimationDelayEnded, context) {
            Unmanaged<DelayedStart>.fromOpaque(context).release()
            waitsForDelay = false
            failed(WinUIError.last("waiting for an animation's delay"))
        }
    }

    /// Stops the animation where it is: the box keeps what it drew last.
    func stop() {
        waitsForDelay = false
        startSeconds = nil
        if tickToken != 0 {
            actionUIWinUIRenderingRemove(tickToken)
            tickToken = 0
        }
    }

    /// The delay of animation `generation` ended.
    fileprivate func delayEnded(generation: Int) {
        guard waitsForDelay, generation == self.generation else { return }
        waitsForDelay = false
        begin()
    }

    /// Starts the frames.
    private func begin() {
        startSeconds = nil
        let context = Unmanaged.passRetained(WeakBoxAnimator(self)).toOpaque()
        tickToken = actionUIWinUIRenderingAdd(boxAnimationTick, context, releaseWeakBoxAnimator)
        if tickToken == 0 {
            failed(WinUIError.last("animating an element"))
        }
    }

    /// The box shows the end at once when frames cannot be had.
    private func failed(_ error: WinUIError) {
        if !warned {
            warned = true
            ActionUIModel.shared.logger.log("ModifierBox: \(error)", .warning)
        }
        draw(to)
    }

    /// One frame: the curve's value at its rendering time.
    fileprivate func tick(seconds: Double) {
        guard tickToken != 0 else { return }
        let start = startSeconds ?? seconds
        startSeconds = start
        let elapsed = seconds - start
        if elapsed >= timing.duration {
            stop()
            draw(to)
            return
        }
        draw(BoxVisuals.interpolated(from, to, timing.progress(at: elapsed)))
    }
}

/// A frame tick's context: the animator, not kept alive by it.
@MainActor
private final class WeakBoxAnimator {
    weak var animator: BoxAnimator?
    init(_ animator: BoxAnimator) { self.animator = animator }
}

/// A delay's context: the animator, not kept alive by it, and which of its animations waits.
@MainActor
private final class DelayedStart {
    weak var animator: BoxAnimator?
    let generation: Int
    init(_ animator: BoxAnimator, generation: Int) {
        self.animator = animator
        self.generation = generation
    }
}

private let boxAnimationTick: ActionUIWinUIRenderingCallback = { context, seconds in
    guard let context else { return }
    let box = Unmanaged<WeakBoxAnimator>.fromOpaque(context).takeUnretainedValue()
    MainActor.assumeIsolated {
        box.animator?.tick(seconds: seconds)
    }
}

private let releaseWeakBoxAnimator: ActionUIWinUICallback = { context in
    guard let context else { return }
    Unmanaged<WeakBoxAnimator>.fromOpaque(context).release()
}

/// Runs once: starts the animation if it still waits, and lets go of its context.
private let boxAnimationDelayEnded: ActionUIWinUICallback = { context in
    guard let context else { return }
    let start = Unmanaged<DelayedStart>.fromOpaque(context).takeRetainedValue()
    MainActor.assumeIsolated {
        start.animator?.delayEnded(generation: start.generation)
    }
}

extension BaseModifiers.Animation {
    /// What runs `node`'s animation (trigger(mutationToken:properties:states:value:)). Reads its view
    /// model, a tracked read: every host mutation syncs the element again.
    @MainActor
    func trigger(_ node: RenderNode) -> AnyHashable {
        trigger(mutationToken: node.model.mutationToken, properties: node.properties, states: node.model.states,
                value: node.model.value)
    }
}
