// Sources/Styling/Paint.swift
/*
 What a style string in ActionUI JSON paints with on WinUI (Core's ShapeStyleSpec): a color of its own
 (ColorRGBA), or one of the WinUI theme's brushes, so a semantic style looks as a WinUI app looks
 (platform-native): the text colors (TextFillColor...), the accent (Accent...), the control fills
 (ControlFillColor...), the window backgrounds (SolidBackgroundFillColor...) and the divider.

 A style that depends on where it paints (primary is a text color, accentColor fills differently
 as text and as a background) takes the role: foreground or background.

 The named hues (red, blue, ...) are theme brushes of ActionUI's own (ColorRGBA), with SwiftUI's light and
 dark values, so they follow the element's theme as WinUI's brushes do; a translucent one ("blue.opacity(0.1)")
 and a translucent primary or secondary too, as "<brush>@<opacity>". A color that must be one value takes a
 hue's value in the element's theme at the time (an accent, a button's text tint: color(of:in:)), or its light
 value where no element is known (a shadow: fixedColor(of:)).

 Theme brushes are the element's theme's (light, dark or high contrast, which an ancestor's requested
 theme can make differ from the app's), and the shim paints them again when that theme changes (the
 system's light or dark mode switched while running), until the element is painted otherwise.
*/

import CWinUI

enum Paint: Equatable {
    case color(ActionUIWinUIColor)
    /// A WinUI theme resource's name.
    case theme(String)

    enum Role {
        case foreground, background
    }

    static func == (left: Paint, right: Paint) -> Bool {
        switch (left, right) {
        case let (.color(a), .color(b)):
            return a.red == b.red && a.green == b.green && a.blue == b.blue && a.alpha == b.alpha
        case let (.theme(a), .theme(b)):
            return a == b
        default:
            return false
        }
    }

    /// The paint `text` names for `role`; nil when it names none (or a style WinUI has no brush for).
    /// The tint and link styles paint with `tint` (the element's, TextAppearance) when it is a color.
    static func parse(_ text: String?, role: Role, tint: String? = nil) -> Paint? {
        guard let text, let spec = ShapeStyleSpec.parse(text) else { return nil }
        switch spec {
        case let .style(name):
            if name == .tint || name == .link, let tint, let tinted = parse(tint, role: role), tinted.isColor {
                return tinted
            }
            return theme(name, role: role).map { .theme($0) }
        case let .color(color):
            return paint(color, role: role)
        }
    }

    /// A color: its own RGBA, except the named colors that follow the system (primary, secondary,
    /// accentColor), which are the theme's, and the named hues, which are ActionUI's theme brushes.
    static func paint(_ color: ColorSpec, role: Role) -> Paint {
        // A translucent theme color stays one: the shim takes "<brush>@<opacity>" (ColorRGBA.opacitySeparator).
        // An opacity of an opacity is one: their product.
        if case let .withOpacity(base, opacity) = color, opacity.isFinite, case let .theme(name) = paint(base, role: role) {
            let (brush, inner) = ColorRGBA.split(name)
            return .theme("\(brush)\(ColorRGBA.opacitySeparator)\(min(max(opacity, 0), 1) * min(max(inner, 0), 1))")
        }
        if case let .named(name) = color {
            switch name {
            case .primary: return .theme("TextFillColorPrimaryBrush")
            case .secondary: return .theme("TextFillColorSecondaryBrush")
            case .accentColor: return .theme(role == .foreground ? "AccentTextFillColorPrimaryBrush" : "AccentFillColorDefaultBrush")
            default:
                if ColorRGBA.hueBrushesAdded, let brush = ColorRGBA.themeBrush(name) {
                    return .theme(brush)
                }
            }
        }
        return .color(ColorRGBA.resolve(color))
    }

    /// Whether it is a color, as a tint is: a color of its own or a named hue (not a semantic style).
    var isColor: Bool {
        switch self {
        case .color: true
        case let .theme(name): ColorRGBA.isHueBrush(name)
        }
    }

    /// The one color `paint` is in `view`'s theme now, for what takes a single color (an accent, a shadow, a
    /// button's text tint): its own, or a named hue's value in the element's theme (its light value when that
    /// cannot be read); nil for a semantic style or no paint. It does not change when the theme does later.
    @MainActor static func color(of paint: Paint?, in view: OpaquePointer?) -> ActionUIWinUIColor? {
        switch paint {
        case let .color(color)?:
            return color
        case let .theme(name)? where ColorRGBA.isHueBrush(name):
            var color = ActionUIWinUIColor()
            if let view, actionUIWinUIElementThemeColor(view, name, &color) {
                return color
            }
            return fixedColor(of: paint)
        default:
            return fixedColor(of: paint)
        }
    }

    /// The one color `paint` is where no element's theme is known: its own, or a named hue's light value; nil
    /// for a semantic style or no paint.
    static func fixedColor(of paint: Paint?) -> ActionUIWinUIColor? {
        switch paint {
        case let .color(color)?: color
        case let .theme(name)?: ColorRGBA.lightValue(ofHueBrush: name)
        case nil: nil
        }
    }

    private static func theme(_ name: ShapeStyleName, role: Role) -> String? {
        switch name {
        case .primary, .foreground: return "TextFillColorPrimaryBrush"
        case .secondary, .foregroundSecondary: return "TextFillColorSecondaryBrush"
        case .tertiary, .foregroundTertiary, .placeholder: return "TextFillColorTertiaryBrush"
        case .quaternary, .quinary, .foregroundQuaternary: return "TextFillColorDisabledBrush"
        case .tint, .link: return role == .foreground ? "AccentTextFillColorPrimaryBrush" : "AccentFillColorDefaultBrush"
        case .selection: return "AccentFillColorSelectedTextBackgroundBrush"
        case .separator: return "DividerStrokeColorDefaultBrush"
        case .background, .windowBackground: return "SolidBackgroundFillColorBaseBrush"
        case .backgroundSecondary: return "SolidBackgroundFillColorSecondaryBrush"
        case .backgroundTertiary: return "SolidBackgroundFillColorTertiaryBrush"
        // WinUI's own spelling.
        case .backgroundQuaternary: return "SolidBackgroundFillColorQuarternaryBrush"
        case .fill: return "ControlFillColorDefaultBrush"
        case .fillSecondary: return "ControlFillColorSecondaryBrush"
        case .fillTertiary: return "ControlFillColorTertiaryBrush"
        case .fillQuaternary: return "ControlFillColorDisabledBrush"
        }
    }

    /// The animation the colors painted now move with: set by RenderNode for the sync of an element whose
    /// animation runs (BoxAnimation), around its renderer's update and its box's; nil: they change at once.
    @MainActor private(set) static var animation: AnimationTiming?

    /// Runs `body` with `timing` as the animation the colors it paints move with.
    @MainActor @discardableResult
    static func animating<Result>(_ timing: AnimationTiming?, _ body: () -> Result) -> Result {
        let outer = animation
        animation = timing
        defer { animation = outer }
        return body()
    }

    /// Paints `property` of `view`; nil for the element's own default. False (logged) when the shim
    /// refused. During an animation (`animation`), a color replacing a solid one moves to it with the
    /// animation's curve, a named hue or a translucent theme color too (to its value in the element's theme,
    /// which it then follows); a theme brush of WinUI's or no paint still changes at once.
    @MainActor @discardableResult
    static func apply(_ paint: Paint?, _ property: ActionUIWinUIBrushProperty, to view: WinUIObject, what: String) -> Bool {
        let set: Bool
        switch paint {
        case nil:
            set = actionUIWinUIElementSetBrush(view.pointer, property, nil, nil)
        case var .color(color)?:
            if let timing = animation {
                set = timing.samples.withUnsafeBufferPointer { buffer in
                    actionUIWinUIElementAnimateBrush(view.pointer, property, &color, nil, timing.delay, timing.duration,
                                                     buffer.baseAddress, UInt32(buffer.count))
                }
            } else {
                set = actionUIWinUIElementSetBrush(view.pointer, property, &color, nil)
            }
        case let .theme(name)?:
            var color = ActionUIWinUIColor()
            if let timing = animation, ColorRGBA.isOwnBrush(name), actionUIWinUIElementThemeColor(view.pointer, name, &color) {
                // The theme's color moves in as a color of its own; painting the brush after it keeps that moving
                // color (the same color at rest) and follows the theme from then on.
                let moved = timing.samples.withUnsafeBufferPointer { buffer in
                    actionUIWinUIElementAnimateBrush(view.pointer, property, &color, nil, timing.delay, timing.duration,
                                                     buffer.baseAddress, UInt32(buffer.count))
                }
                set = moved && actionUIWinUIElementSetBrush(view.pointer, property, nil, name)
            } else {
                set = actionUIWinUIElementSetBrush(view.pointer, property, nil, name)
            }
        }
        if !set {
            ActionUIModel.shared.logger.log("Paint: \(WinUIError.last("painting \(what)"))", .error)
        }
        return set
    }
}
