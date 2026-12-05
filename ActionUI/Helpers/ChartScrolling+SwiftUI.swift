// Helpers/ChartScrolling+SwiftUI.swift
//
// The Swift Charts view modifiers for chart scrolling (ChartScrollSpec,
// Core/Helpers/Chart/ChartScrolling.swift). None of them has a neutral form (an empty set of
// scrollable axes already moves pixels), so a chart that declares no scrolling gets none.

import Foundation
import SwiftUI
import Charts

// One modifier for all of it, of one type whatever the description says; declaring or
// removing scrolling recreates the chart.
struct ChartScroller: ViewModifier {
    let spec: ChartScrollSpec
    // The keys as described: `spec` as drawn has a too short length lengthened for the rows, so
    // it changes with them.
    let described: ChartScrollSpec

    func body(content: Content) -> some SwiftUI.View {
        if spec.isEmpty {
            content
        } else {
            content
                .chartScrollableAxes(spec.axes.axisSet)
                .modifier(ChartVisibleDomainSetter(axis: .horizontal, length: spec.xLength))
                .modifier(ChartVisibleDomainSetter(axis: .vertical, length: spec.yLength))
                .modifier(ChartScrollPositioner(axis: .horizontal, initial: spec.initialX, scroll: described))
                .modifier(ChartScrollPositioner(axis: .vertical, initial: spec.initialY, scroll: described))
        }
    }
}

struct ChartVisibleDomainSetter: ViewModifier {
    let axis: ChartAxis
    let length: ChartVisibleLength?

    func body(content: Content) -> some SwiftUI.View {
        switch (axis, length) {
        case (.horizontal, .amount(let value)?): content.chartXVisibleDomain(length: value)
        case (.horizontal, .categories(let count)?): content.chartXVisibleDomain(length: count)
        case (.vertical, .amount(let value)?): content.chartYVisibleDomain(length: value)
        case (.vertical, .categories(let count)?): content.chartYVisibleDomain(length: count)
        default: content
        }
    }
}

// The scroll position along one axis, starting at the description's initial position. Swift Charts
// reads chartScrollPosition(initialX:) only when the chart first appears, and a replaced description
// keeps the chart, so the position is a binding instead: the place the user scrolled to is kept with
// the scroll keys it was reached under, and a replaced description whose scroll keys differ starts
// again at its own initial position, as the shared renderer does (Chart+Adwaita.swift). New rows
// alone keep the place.
struct ChartScrollPositioner: ViewModifier {
    let axis: ChartAxis
    let initial: ChartScalar?
    let scroll: ChartScrollSpec

    private struct Scrolled {
        let scroll: ChartScrollSpec
        let position: ChartScalar
    }
    @State private var scrolled: Scrolled?

    func body(content: Content) -> some SwiftUI.View {
        // Swift Charts does not write the binding when the chart appears or its description is
        // replaced (measured), only as the user scrolls; a place reached under keys since replaced
        // is dropped, so keys changed back start again too.
        positioned(content).onChange(of: scroll) { scrolled = nil }
    }

    @ViewBuilder
    private func positioned(_ content: Content) -> some SwiftUI.View {
        switch initial {
        case .string(let value)?:
            position(content, value, { if case .string(let s) = $0 { s } else { nil } }, { .string($0) })
        case .number(let value)?:
            position(content, value, { if case .number(let n) = $0 { n } else { nil } }, { .number($0) })
        case .integer(let value)?:
            position(content, value, { if case .integer(let n) = $0 { n } else { nil } }, { .integer($0) })
        case .date(let value)?:
            position(content, value, { if case .date(let d) = $0 { d } else { nil } }, { .date($0) })
        case nil:
            content
        }
    }

    @ViewBuilder
    private func position<P: Plottable>(_ content: Content, _ initial: P, _ value: @escaping (ChartScalar) -> P?,
                                        _ scalar: @escaping (P) -> ChartScalar) -> some SwiftUI.View {
        let scroll = self.scroll
        let scrolled = $scrolled
        let binding = Binding<P>(
            get: {
                guard let place = scrolled.wrappedValue, place.scroll == scroll else { return initial }
                return value(place.position) ?? initial
            },
            set: { scrolled.wrappedValue = Scrolled(scroll: scroll, position: scalar($0)) }
        )
        if axis == .horizontal {
            content.chartScrollPosition(x: binding)
        } else {
            content.chartScrollPosition(y: binding)
        }
    }
}
