// Sources/Styling/ColorRGBA.swift
/*
 Colors (Core's ColorSpec) as the shim's ActionUIWinUIColor. The named hues (red, blue, ...) are SwiftUI's, in
 the light theme and the dark one (measured on macOS 27.2: SwiftUI resolves them to AppKit's system colors in
 each appearance): Windows has no named palette of its own. They are theme colors of ActionUI's own, which the
 shim's theme lookup knows besides WinUI's (registerThemeColors), so what paints with one (Paint) follows the
 element's theme as WinUI's own brushes do; the light values here are only what a plain color needs where no element's theme is
 known. A translucent color (.opacity) multiplies the alpha. What follows the system (primary, secondary,
 accentColor, and the semantic styles) is the WinUI theme's brush instead (Paint); the values below for those are
 only a fallback. What draws its own pixels (Canvas, Chart) resolves them through ThemeColors: the theme brush's
 color in the element's theme.

 High contrast takes the dark values.
*/

import CWinUI

enum ColorRGBA {
    /// `color` as red, green, blue and alpha in 0...1.
    static func resolve(_ color: ColorSpec) -> ActionUIWinUIColor {
        switch color {
        case let .rgba(red, green, blue, alpha):
            return ActionUIWinUIColor(red: red, green: green, blue: blue, alpha: alpha)
        case let .named(name):
            return named(name)
        case let .withOpacity(base, opacity):
            var resolved = resolve(base)
            resolved.alpha *= opacity
            return resolved
        }
    }

    /// The color a color string in ActionUI JSON names; nil when it is not a color (a semantic style, or
    /// not a color at all).
    static func parse(_ text: String?) -> ActionUIWinUIColor? {
        ColorSpec.parse(text).map(resolve)
    }

    private static func rgb(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double = 1) -> ActionUIWinUIColor {
        ActionUIWinUIColor(red: red / 255, green: green / 255, blue: blue / 255, alpha: alpha)
    }

    /// A named hue's light and dark values (sRGB, 0...255).
    private struct Hue {
        let light: (Double, Double, Double)
        let dark: (Double, Double, Double)
    }

    private static let hues: [ColorName: Hue] = [
        .red: Hue(light: (255, 56, 60), dark: (255, 66, 69)),
        .orange: Hue(light: (255, 141, 40), dark: (255, 146, 48)),
        .yellow: Hue(light: (255, 204, 0), dark: (255, 214, 0)),
        .green: Hue(light: (52, 199, 89), dark: (48, 209, 88)),
        .mint: Hue(light: (0, 200, 179), dark: (0, 218, 195)),
        .teal: Hue(light: (0, 195, 208), dark: (0, 210, 224)),
        .cyan: Hue(light: (0, 192, 232), dark: (60, 211, 254)),
        .blue: Hue(light: (0, 136, 255), dark: (0, 145, 255)),
        .indigo: Hue(light: (97, 85, 245), dark: (109, 124, 255)),
        .purple: Hue(light: (203, 48, 224), dark: (219, 52, 242)),
        .pink: Hue(light: (255, 45, 85), dark: (255, 55, 95)),
        .brown: Hue(light: (172, 127, 94), dark: (183, 138, 102)),
        .gray: Hue(light: (142, 142, 147), dark: (152, 152, 157)),
    ]

    /// The theme brush that paints the named hue `name` in the element's theme; nil for a name that is no hue
    /// (black, white, clear, and what follows the system).
    static func themeBrush(_ name: ColorName) -> String? {
        hues[name] == nil ? nil : "ActionUIColor\(name.rawValue.prefix(1).uppercased())\(name.rawValue.dropFirst())Brush"
    }

    /// What separates a theme brush's name from an opacity the shim applies to its color ("<brush>@0.1").
    static let opacitySeparator: Character = "@"

    /// Whether `brush` is a named hue's theme brush (themeBrush), with an opacity after it or not.
    static func isHueBrush(_ brush: String) -> Bool {
        hueBrushes.contains(split(brush).brush)
    }

    /// Whether `brush` is painted with a brush of the shim's own, which may move to a color during an animation:
    /// a named hue's, or any theme brush with an opacity (the shim makes a brush for it).
    static func isOwnBrush(_ brush: String) -> Bool {
        isHueBrush(brush) || brush.contains(opacitySeparator)
    }

    /// A theme brush name as its brush and the opacity after it (1 when none).
    static func split(_ name: String) -> (brush: String, opacity: Double) {
        guard let at = name.firstIndex(of: opacitySeparator) else { return (name, 1) }
        return (String(name[..<at]), Double(name[name.index(after: at)...]) ?? 1)
    }

    private static let hueBrushes = Set(hues.keys.compactMap { themeBrush($0) })

    /// A named hue's light value, from its theme brush's name (themeBrush, with an opacity after it or not); nil
    /// for another name.
    static func lightValue(ofHueBrush name: String) -> ActionUIWinUIColor? {
        let (brush, opacity) = split(name)
        return hues.first { themeBrush($0.key) == brush }.map {
            rgb($0.value.light.0, $0.value.light.1, $0.value.light.2, min(max(opacity, 0), 1))
        }
    }

    /// Gives the shim the named hues' light and dark values, once: before anything paints with them
    /// (RenderNode). When it fails, they paint as plain light colors (hueBrushesAdded).
    @MainActor static func registerThemeColors() {
        guard !registrationTried else { return }
        registrationTried = true
        let entries = hues.compactMap { name, hue in themeBrush(name).map { (String($0.dropLast("Brush".count)), hue) } }
        let names = CStrings(entries.map(\.0))
        let colors = zip(names.pointers, entries).map { name, entry in
            let hue = entry.1
            return ActionUIWinUIThemeColor(name: name, light: rgb(hue.light.0, hue.light.1, hue.light.2),
                                           dark: rgb(hue.dark.0, hue.dark.1, hue.dark.2))
        }
        let added = withExtendedLifetime(names) {
            colors.withUnsafeBufferPointer { actionUIWinUIAddThemeColors($0.baseAddress, UInt32($0.count)) }
        }
        hueBrushesAdded = added
        if !added {
            ActionUIModel.shared.logger.log("Colors: \(WinUIError.last("adding the named colors to the theme")); they keep their light values", .error)
        }
    }

    @MainActor private static var registrationTried = false
    /// Whether the shim knows the hues' theme brushes (registerThemeColors). Written once on the
    /// main thread before anything paints; Paint reads it.
    nonisolated(unsafe) static var hueBrushesAdded = false

    private static func named(_ name: ColorName) -> ActionUIWinUIColor {
        if let hue = hues[name] {
            return rgb(hue.light.0, hue.light.1, hue.light.2)
        }
        switch name {
        case .accentColor: return named(.blue)
        case .black: return rgb(0, 0, 0)
        case .white: return rgb(255, 255, 255)
        case .clear: return rgb(0, 0, 0, 0)
        case .primary: return rgb(0, 0, 0, 0.85)
        case .secondary: return rgb(0, 0, 0, 0.5)
        default: return rgb(0, 0, 0)
        }
    }
}

/// Colors for what one element draws itself (a Canvas's or a Chart's drawing): the named colors that follow
/// the system (primary, secondary, accentColor) as the element's theme has them (light, dark or high
/// contrast), the rest as ColorRGBA gives them. Each theme color is looked up once; make one per drawing, as
/// the theme may change between drawings.
@MainActor final class ThemeColors {
    private let element: OpaquePointer
    /// Each theme brush's color, nil for one that could not be read (logged once).
    private var found: [String: ActionUIWinUIColor?] = [:]

    init(element: OpaquePointer) {
        self.element = element
    }

    /// The theme's primary text color: what text and symbols draw in by default.
    private(set) lazy var text: ActionUIWinUIColor = actionUIWinUIElementThemeTextColor(element)

    /// `color` as drawn in the role `role` (accentColor is a text color as a foreground, a fill as a
    /// background).
    func resolve(_ color: ColorSpec, role: Paint.Role = .background) -> ActionUIWinUIColor {
        if case let .withOpacity(base, opacity) = color {
            var resolved = resolve(base, role: role)
            resolved.alpha *= opacity
            return resolved
        }
        switch Paint.paint(color, role: role) {
        case let .color(resolved):
            return resolved
        case let .theme(key):
            return theme(key) ?? ColorRGBA.resolve(color)
        }
    }

    private func theme(_ key: String) -> ActionUIWinUIColor? {
        if let known = found[key] {
            return known
        }
        var color = ActionUIWinUIColor()
        guard actionUIWinUIElementThemeColor(element, key, &color) else {
            ActionUIModel.shared.logger.log("No theme color: \(WinUIError.last("reading the theme brush \(key)"))", .warning)
            found[key] = .some(nil)
            return nil
        }
        found[key] = color
        return color
    }
}
