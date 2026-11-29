// Sources/Runtime/AnimationTiming.swift
/*
 An element's `animation` as the WinUI renderer runs it: SwiftUI's curve, with its duration, delay and
 speed, as the GTK renderer's AnimationTiming reads them. Measured on macOS 27 (the curves' own
 descriptions, and values recorded frame by frame from a live window):
 - linear, easeIn, easeOut and easeInOut are cubic Bezier curves, 0.35 s unless a duration is given:
   (0, 0, 1, 1), (0.42, 0, 1, 1), (0, 0, 0.58, 1) and (0.42, 0, 0.58, 1).
 - The rest are springs, a response (0.5 s unless a duration is given) and a damping ratio: spring,
   smooth and default 1.0 (default is the smooth spring, not easeInOut), snappy 0.85, bouncy 0.7,
   interactiveSpring 0.85 with a 0.15 s response whatever the duration.
 - speed divides the delay as well as the duration, and a spring's response.

 A spring is SwiftUI's: mass 1, stiffness (2 pi / response)^2, the damping ratio given, starting at
 rest. It can pass its target and come back (bouncy, snappy). It ends once it stays within a
 thousandth of the way from its target.
*/

// exp, cos, sin, sqrt: FoundationEssentials does not bring the C math library on Windows.
#if canImport(Darwin)
import Darwin
#elseif os(Windows)
import ucrt
#endif

struct AnimationTiming: Equatable {
    enum Curve: Equatable {
        /// A cubic Bezier from (0, 0) to (1, 1) through these control points, over `duration` seconds.
        case bezier(x1: Double, y1: Double, x2: Double, y2: Double, duration: Double)
        /// A spring with this response (seconds) and damping ratio, mass 1.
        case spring(response: Double, dampingRatio: Double)
    }

    var curve: Curve
    /// Seconds before the animation starts.
    var delay: Double
    /// Seconds from the start to the end: a Bezier's duration, a spring's settling time.
    let duration: Double

    /// SwiftUI's default duration of the timed curves, and response of the springs.
    static let timedDuration = 0.35
    static let springResponse = 0.5
    /// How close to its target a spring stays once it has ended, as a share of the way.
    static let springRest = 0.001

    init(curve: Curve, delay: Double = 0) {
        self.curve = curve
        self.delay = delay
        switch curve {
        case let .bezier(_, _, _, _, seconds):
            duration = seconds
        case let .spring(response, dampingRatio):
            duration = Self.springSettling(response: response, dampingRatio: dampingRatio)
        }
    }

    init(_ animation: BaseModifiers.Animation) {
        let speed = animation.speed > 0 && animation.speed.isFinite ? animation.speed : 1
        let given = animation.duration.flatMap { $0 > 0 && $0.isFinite ? $0 : nil }
        // At most a million seconds (a delay in a timer's 32-bit milliseconds), a response of at least a
        // millisecond.
        func seconds(_ value: Double) -> Double { min(value, 1_000_000) }
        func spring(_ value: Double) -> Double { max(seconds(value), 0.001) }
        let timed = seconds((given ?? Self.timedDuration) / speed)
        let response = spring((given ?? Self.springResponse) / speed)
        let curve: Curve
        switch animation.curve {
        case .linear: curve = .bezier(x1: 0, y1: 0, x2: 1, y2: 1, duration: timed)
        case .easeIn: curve = .bezier(x1: 0.42, y1: 0, x2: 1, y2: 1, duration: timed)
        case .easeOut: curve = .bezier(x1: 0, y1: 0, x2: 0.58, y2: 1, duration: timed)
        case .easeInOut: curve = .bezier(x1: 0.42, y1: 0, x2: 0.58, y2: 1, duration: timed)
        case .default, .spring, .smooth: curve = .spring(response: response, dampingRatio: 1)
        case .snappy: curve = .spring(response: response, dampingRatio: 0.85)
        case .bouncy: curve = .spring(response: response, dampingRatio: 0.7)
        case .interactiveSpring: curve = .spring(response: spring(0.15 / speed), dampingRatio: 0.85)
        }
        let delay = animation.delay.isFinite ? max(animation.delay, 0) : 0
        self.init(curve: curve, delay: seconds(delay / speed))
    }

    /// The share of the way gone `elapsed` seconds after the start (after the delay): 0 at the start, 1
    /// at the end; a spring can pass 1 on the way.
    func progress(at elapsed: Double) -> Double {
        guard elapsed > 0 else { return 0 }
        guard elapsed < duration else { return 1 }
        switch curve {
        case let .bezier(x1, y1, x2, y2, seconds):
            return Self.bezierValue(x1: x1, y1: y1, x2: x2, y2: y2, at: elapsed / seconds)
        case let .spring(response, dampingRatio):
            return 1 - Self.springDisplacement(response: response, dampingRatio: dampingRatio, at: elapsed)
        }
    }

    /// The curve's progress at evenly spaced times from the start to the end, 60 a second (at most 601,
    /// at least the two ends), for an animation WinUI runs from them (Paint: colors).
    var samples: [Double] {
        let count = min(max(Int((duration * 60).rounded(.up)) + 1, 2), 601)
        return (0..<count).map { progress(at: duration * Double($0) / Double(count - 1)) }
    }

    // MARK: Springs

    /// How far a spring released at rest one unit from its target is from it `time` seconds later (1 at
    /// the start, toward 0; negative past the target). SwiftUI's curves have damping ratios of at most 1,
    /// which is critical damping.
    static func springDisplacement(response: Double, dampingRatio: Double, at time: Double) -> Double {
        let natural = 2 * Double.pi / response
        guard dampingRatio < 1 else {
            return exp(-natural * time) * (1 + natural * time)
        }
        let decay = dampingRatio * natural
        let damped = natural * (1 - dampingRatio * dampingRatio).squareRoot()
        return exp(-decay * time) * (cos(damped * time) + decay / damped * sin(damped * time))
    }

    /// When a spring stays within `springRest` of its target from then on: the first time its envelope
    /// (the largest its displacement can be from then on) is that close, searched in steps of a 500th of
    /// its response, for at most 50 responses.
    static func springSettling(response: Double, dampingRatio: Double) -> Double {
        let natural = 2 * Double.pi / response
        func envelope(_ time: Double) -> Double {
            if dampingRatio < 1 {
                let damped = natural * (1 - dampingRatio * dampingRatio).squareRoot()
                let ratio = dampingRatio * natural / damped
                return exp(-dampingRatio * natural * time) * (1 + ratio * ratio).squareRoot()
            }
            // Critically damped, it falls toward the target without passing it.
            return springDisplacement(response: response, dampingRatio: dampingRatio, at: time)
        }
        let step = response / 500
        var time = 0.0
        for _ in 0..<25_000 {
            if envelope(time) < springRest { return time }
            time += step
        }
        return time
    }

    // MARK: Bezier curves

    /// The value of the Bezier curve through (x1, y1) and (x2, y2) at `x`, 0 to 1 (the share of the
    /// duration gone): the curve's y where its x is `x`.
    static func bezierValue(x1: Double, y1: Double, x2: Double, y2: Double, at x: Double) -> Double {
        guard x > 0 else { return 0 }
        guard x < 1 else { return 1 }
        // Each coordinate is 3(1-s)^2 s p1 + 3(1-s) s^2 p2 + s^3 = ((a s + b) s + c) s.
        func coefficients(_ p1: Double, _ p2: Double) -> (a: Double, b: Double, c: Double) {
            let c = 3 * p1
            let b = 3 * (p2 - p1) - c
            return (1 - c - b, b, c)
        }
        let cx = coefficients(x1, x2)
        let cy = coefficients(y1, y2)
        func sample(_ k: (a: Double, b: Double, c: Double), _ s: Double) -> Double { ((k.a * s + k.b) * s + k.c) * s }
        // Newton's method from s = x, then bisection where the slope is too flat to trust it (x is
        // monotonic in s, as both x control points lie in 0...1).
        var s = x
        for _ in 0..<8 {
            let error = sample(cx, s) - x
            if abs(error) < 1e-7 { return sample(cy, s) }
            let slope = (3 * cx.a * s + 2 * cx.b) * s + cx.c
            if abs(slope) < 1e-6 { break }
            s -= error / slope
        }
        var low = 0.0
        var high = 1.0
        s = x
        for _ in 0..<60 {
            let value = sample(cx, s)
            if abs(value - x) < 1e-7 { break }
            if value < x { low = s } else { high = s }
            s = (low + high) / 2
        }
        return sample(cy, s)
    }
}
