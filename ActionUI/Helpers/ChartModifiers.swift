// Helpers/ChartModifiers.swift
//
// The Chart element's view modifiers, applied as one chain whose type never changes. Every
// modifier is always applied, with a neutral value where the description is silent, so a
// replaced description changes values, not the view's type: SwiftUI keeps the same chart and can
// animate between the two. Each neutral value draws pixel-identically to leaving the modifier out.
// Where Swift Charts has no neutral value (an axis label; a color, symbol, line style or symbol
// size range), a view modifier of fixed type leaves the modifier out instead; adding or removing
// one of those recreates the chart.

import Foundation
import SwiftUI
import Charts

/// One ScaleDomain type for automatic and explicit domains. `chartXScale(domain:)` is generic
/// over its domain type, so `.automatic`, `0...100` and `["A", "B"]` would each give the chain a
/// different type. ScaleDomain's single requirement is forwarded to Apple's own conforming types.
struct ForwardingDomain: ScaleDomain {
    let domain: ChartDomain

    init(_ domain: ChartDomain) {
        self.domain = domain
    }

    func _makeScaleDomain() -> _ScaleDomainOutputs {
        switch domain {
        case .automatic(let includesZero, let reversed):
            return AutomaticScaleDomain.automatic(includesZero: includesZero, reversed: reversed)._makeScaleDomain()
        case .numbers(let range):
            return range._makeScaleDomain()
        case .dates(let range):
            return range._makeScaleDomain()
        case .strings(let values):
            return values._makeScaleDomain()
        }
    }
}

/// One PositionScaleRange type for plot-dimension padding and explicit point ranges, for the
/// same reason as ForwardingDomain. `.plotDimension` with no padding draws exactly like no range.
struct ForwardingPositionRange: PositionScaleRange {
    typealias VisualValue = CGFloat
    let range: ChartPositionRange

    init(_ range: ChartPositionRange) {
        self.range = range
    }

    func _makeScaleRange() -> _ScaleRangeOutputs<CGFloat> {
        switch range {
        case .defaultPlotDimension:
            return PlotDimensionScaleRange.plotDimension._makeScaleRange()
        case .plotDimension(let start, let end):
            return PlotDimensionScaleRange.plotDimension(startPadding: CGFloat(start), endPadding: CGFloat(end))._makeScaleRange()
        case .points(let range):
            return (CGFloat(range.lowerBound)...CGFloat(range.upperBound))._makeScaleRange()
        }
    }
}

/// One ScaleRange type for a list of colors and a gradient, for the same reason as
/// ForwardingDomain. Both of Apple's types map values to Color.
struct ForwardingColorRange: ScaleRange {
    typealias VisualValue = SwiftUI.Color
    let range: ChartColorRange

    init(_ range: ChartColorRange) {
        self.range = range
    }

    func _makeScaleRange() -> _ScaleRangeOutputs<SwiftUI.Color> {
        switch range {
        case .colors(let colors):
            return colors.map(ColorHelper.color(for:))._makeScaleRange()
        case .gradient(let colors):
            return Gradient(colors: colors.map(ColorHelper.color(for:)))._makeScaleRange()
        }
    }
}

// The foreground style and symbol size scales have no neutral range: an empty color list draws
// differently from no scale, and an empty size list stops the app inside Swift Charts (so do
// empty symbol and line style lists on iOS: ChartSymbolScaler, ChartLineStyleScaler). Without a
// range they take the domain-only form, which draws exactly like no scale; the modifier's own
// type stays the same either way (adding or removing a range recreates the chart, as a branch).
struct ChartForegroundStyleScaler: ViewModifier {
    let domain: ForwardingDomain
    let range: ForwardingColorRange?

    func body(content: Content) -> some SwiftUI.View {
        if let range {
            content.chartForegroundStyleScale(domain: domain, range: range)
        } else {
            content.chartForegroundStyleScale(domain: domain)
        }
    }
}

// An axis label has no neutral form: an empty Text or EmptyView reserves space under the axis,
// and even a zero-size view with zero spacing moves a chart with a continuous size legend. Without
// a label the modifier is left out; its own type stays the same either way (adding or removing a
// label recreates the chart, as a branch).
struct ChartAxisLabeler: ViewModifier {
    let axis: ChartAxis
    let spec: ChartAxisSpec

    func body(content: Content) -> some SwiftUI.View {
        if let label = spec.label {
            let position = spec.labelPosition.annotationPosition, alignment = spec.labelAlignment?.alignment
            let spacing = spec.labelSpacing.map { CGFloat($0) }
            if axis == .horizontal {
                content.chartXAxisLabel(position: position, alignment: alignment, spacing: spacing) {
                    SwiftUI.Text(label)
                }
            } else {
                content.chartYAxisLabel(position: position, alignment: alignment, spacing: spacing) {
                    SwiftUI.Text(label)
                }
            }
        } else {
            content
        }
    }
}

struct ChartSymbolSizeScaler: ViewModifier {
    let domain: ForwardingDomain
    let range: ClosedRange<CGFloat>?

    func body(content: Content) -> some SwiftUI.View {
        if let range {
            content.chartSymbolSizeScale(domain: domain, range: range)
        } else {
            content.chartSymbolSizeScale(domain: domain)
        }
    }
}

// An empty symbol or line style list stops an iOS app inside Swift Charts as soon as a mark sets
// symbol(by:) or lineStyle(by:) (it picks each group's entry by a remainder over the list's
// length); macOS happens to draw it like no scale. Without a list they take the domain-only form.
struct ChartSymbolScaler: ViewModifier {
    let domain: ForwardingDomain
    let range: [BasicChartSymbolShape]

    func body(content: Content) -> some SwiftUI.View {
        if range.isEmpty {
            content.chartSymbolScale(domain: domain)
        } else {
            content.chartSymbolScale(domain: domain, range: range)
        }
    }
}

struct ChartLineStyleScaler: ViewModifier {
    let domain: ForwardingDomain
    let range: [StrokeStyle]

    func body(content: Content) -> some SwiftUI.View {
        if range.isEmpty {
            content.chartLineStyleScale(domain: domain)
        } else {
            content.chartLineStyleScale(domain: domain, range: range)
        }
    }
}

extension SwiftUI.View {
    /// - Parameter plotStyle: applies the description's chartPlotStyle (baseline View
    ///   properties) to the plot area; nil when the description has none.
    @MainActor
    func chartModifiers(_ spec: ChartSpec, plotStyle: ((any SwiftUI.View) -> AnyView)?) -> some SwiftUI.View {
        self
            .chartXScale(domain: ForwardingDomain(spec.x.domain), range: ForwardingPositionRange(spec.x.range), type: spec.x.scaleType?.scaleType)
            .chartYScale(domain: ForwardingDomain(spec.y.domain), range: ForwardingPositionRange(spec.y.range), type: spec.y.scaleType?.scaleType)
            .modifier(ChartForegroundStyleScaler(domain: ForwardingDomain(spec.styles.foregroundDomain), range: spec.styles.foregroundRange.map(ForwardingColorRange.init)))
            .modifier(ChartSymbolScaler(domain: ForwardingDomain(spec.styles.symbolDomain), range: spec.styles.symbolRange.map(\.symbolShape)))
            .modifier(ChartLineStyleScaler(domain: ForwardingDomain(spec.styles.lineStyleDomain), range: spec.styles.lineStyleRange.map(\.strokeStyle)))
            .modifier(ChartSymbolSizeScaler(domain: ForwardingDomain(spec.styles.symbolSizeDomain),
                                            range: spec.styles.symbolSizeRange.map { CGFloat($0.lowerBound)...CGFloat($0.upperBound) }))
            // Axis content is always given (a plain AxisMarks() draws like none), then visibility.
            .chartXAxis { ChartAxisContentBuilder.content(spec.x.marks) }
            .chartXAxis(spec.x.visibility.visibility)
            .chartYAxis { ChartAxisContentBuilder.content(spec.y.marks) }
            .chartYAxis(spec.y.visibility.visibility)
            .modifier(ChartAxisLabeler(axis: .horizontal, spec: spec.x))
            .modifier(ChartAxisLabeler(axis: .vertical, spec: spec.y))
            .chartLegend(position: spec.legendPosition.annotationPosition, alignment: nil, spacing: nil)
            .chartLegend(spec.legendVisibility.visibility)
            .chartPlotStyle { plot in plot.modifier(ChartPlotStyler(style: plotStyle)) }
    }
}

// Applies a plot style, or passes the plot through untouched. The modifier's own type never
// changes, so the chart keeps its type whether or not a description has a plot style; wrapping
// an unstyled plot in AnyView instead moves a few pixels of antialiasing.
struct ChartPlotStyler: ViewModifier {
    let style: ((any SwiftUI.View) -> AnyView)?

    func body(content: Content) -> some SwiftUI.View {
        if let style {
            style(content)
        } else {
            content
        }
    }
}
