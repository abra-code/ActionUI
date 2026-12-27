// Add-ons/ActionUIDiff/Sources/DiffViewWinUI/DiffWinUIView.swift
/*
 DiffView's view for WinUI, the counterpart of its SwiftUI view and of DiffGtkView: DiffView's model and presentation
 (DiffComputer, DiffPresentation), drawn as the GTK view draws it: a column of rows on a faint rounded background; each
 row the old and new line numbers, the +/- marker and the line, on a red tint for a removed line and a green one for an
 added line; "N unchanged lines" where context collapsed; and the same notes for identical texts, inputs too large to
 diff, and a diff cut at maxRenderedLines.

 The view takes the width it is offered and is as tall as its rows; a long diff goes in a ScrollView. Each piece of text
 is a selectable TextBlock, and a long line wraps.

 It is built only from the shim's C functions (CWinUI) and WinUISupport, and knows nothing of ActionUI: the Diff element
 (ActionUIDiff/Diff+WinUI.swift) and other views use it alike. The look is the WinUI renderer's for the SwiftUI styles
 DiffView uses: caption text is 12 points (Cascadia Mono, else Consolas, for the lines); secondary text is the theme's
 secondary text brush; Color.red and Color.green are the renderer's at 12 percent; the background is the theme's subtle
 fill. A theme brush is taken when an object is made, so a change of theme builds the rows again.
*/

#if os(Windows)

import CWinUI
import DiffView
import FoundationEssentials
import WinSDK
import WinUISupport

// MARK: - Layouts

/// A column: each child as wide as the column less its horizontal space, one under the other.
@MainActor
final class DiffColumnLayout: WinUIPanelLayout {
    /// A child, and the space kept on each side of it (horizontal) and above and below it (vertical).
    struct Item {
        let object: ShimObject
        let horizontal: Double
        let vertical: Double
    }

    var items: [Item] = []
    private var heights: [Double] = []

    func measure(_ available: ActionUIWinUISize) -> ActionUIWinUISize {
        heights = []
        var width = 0.0
        var height = 0.0
        for item in items {
            let offered = ActionUIWinUISize(width: available.width.isFinite ? max(available.width - 2 * item.horizontal, 0) : .infinity,
                                            height: .infinity)
            let size = actionUIWinUIElementMeasure(item.object.pointer, offered)
            heights.append(size.height)
            width = max(width, size.width + 2 * item.horizontal)
            height += size.height + 2 * item.vertical
        }
        // The width it is offered, as the SwiftUI view takes it.
        return ActionUIWinUISize(width: available.width.isFinite ? available.width : width, height: height)
    }

    func arrange(_ size: ActionUIWinUISize) {
        var y = 0.0
        for (index, item) in items.enumerated() {
            let height = index < heights.count ? heights[index] : 0
            _ = actionUIWinUIElementArrange(item.object.pointer,
                                            ActionUIWinUIRect(x: item.horizontal, y: y + item.vertical,
                                                              width: max(size.width - 2 * item.horizontal, 0), height: height))
            y += height + 2 * item.vertical
        }
    }
}

/// A diff row: the old and new line numbers right-aligned in 34-point columns with 4 points after each, the marker
/// centered in 14 points, and the line in the rest, wrapping; all at the top, with a point above and below, as the
/// GTK view's row.
@MainActor
final class DiffRowLayout: WinUIPanelLayout {
    static let numberWidth = 34.0
    static let numberGap = 4.0
    static let markerWidth = 14.0
    static let padding = 1.0

    /// Where the line starts, after numbers measured `oldWidth` and `newWidth` wide.
    static func textX(oldWidth: Double, newWidth: Double) -> Double {
        max(numberWidth, oldWidth) + max(numberWidth, newWidth) + 2 * numberGap + markerWidth
    }

    let oldNumber: ShimObject
    let newNumber: ShimObject
    let marker: ShimObject
    let text: ShimObject
    private var sizes: [ActionUIWinUISize] = []

    init(oldNumber: ShimObject, newNumber: ShimObject, marker: ShimObject, text: ShimObject) {
        self.oldNumber = oldNumber
        self.newNumber = newNumber
        self.marker = marker
        self.text = text
    }

    var cells: [ShimObject] { [oldNumber, newNumber, marker, text] }

    func measure(_ available: ActionUIWinUISize) -> ActionUIWinUISize {
        let unbounded = ActionUIWinUISize(width: .infinity, height: .infinity)
        let oldSize = actionUIWinUIElementMeasure(oldNumber.pointer, unbounded)
        let newSize = actionUIWinUIElementMeasure(newNumber.pointer, unbounded)
        let markerSize = actionUIWinUIElementMeasure(marker.pointer, unbounded)
        // The line is measured for the width arrange gives it, after numbers wider than their columns too.
        let textX = Self.textX(oldWidth: oldSize.width, newWidth: newSize.width)
        let textOffer = ActionUIWinUISize(width: available.width.isFinite ? max(available.width - textX, 0) : .infinity,
                                          height: .infinity)
        sizes = [oldSize, newSize, markerSize, actionUIWinUIElementMeasure(text.pointer, textOffer)]
        let height = sizes.map(\.height).max() ?? 0
        let width = available.width.isFinite ? available.width : textX + sizes[3].width
        return ActionUIWinUISize(width: width, height: height + 2 * Self.padding)
    }

    func arrange(_ size: ActionUIWinUISize) {
        guard sizes.count == 4 else { return }
        // A number wider than its column (five digits and more) takes the width it needs, as a GTK label does.
        let oldWidth = max(Self.numberWidth, sizes[0].width)
        let newWidth = max(Self.numberWidth, sizes[1].width)
        let frames = [
            ActionUIWinUIRect(x: 0, y: Self.padding, width: oldWidth, height: sizes[0].height),
            ActionUIWinUIRect(x: oldWidth + Self.numberGap, y: Self.padding, width: newWidth, height: sizes[1].height),
            ActionUIWinUIRect(x: oldWidth + newWidth + 2 * Self.numberGap, y: Self.padding, width: Self.markerWidth,
                              height: sizes[2].height),
        ]
        let textX = Self.textX(oldWidth: sizes[0].width, newWidth: sizes[1].width)
        for (cell, frame) in zip(cells, frames + [ActionUIWinUIRect(x: textX, y: Self.padding, width: max(size.width - textX, 0),
                                                                     height: sizes[3].height)]) {
            _ = actionUIWinUIElementArrange(cell.pointer, frame)
        }
    }
}

// MARK: - The view

/// A diff of two texts: a rounded box, its column, and what the column shows.
@MainActor
public final class DiffWinUIView {
    /// What the column shows: a diff, or a note in its place.
    private enum Shown: Equatable {
        case diff(oldText: String, newText: String, contextLines: Int, maxRenderedLines: Int)
        case note(String)
    }

    static let monospaceFamily = "Cascadia Mono, Consolas"
    /// The WinUI renderer's caption and caption2 size.
    static let captionSize = 12.0
    /// The WinUI renderer's Color.red and Color.green (SwiftUI's), at 12 percent.
    static let removedTint = ActionUIWinUIColor(red: 255.0 / 255, green: 59.0 / 255, blue: 48.0 / 255, alpha: 0.12)
    static let addedTint = ActionUIWinUIColor(red: 52.0 / 255, green: 199.0 / 255, blue: 89.0 / 255, alpha: 0.12)

    private let box: ShimObject
    private let log: WinUIProblemLog
    private let columnPanel: ShimObject
    private let column: DiffColumnLayout
    private var shown: Shown?

    /// The view's WinUI object. The view keeps it, and must itself be kept while it shows: without the view the object
    /// does not follow the theme.
    public var object: OpaquePointer { box.pointer }

    /// An empty view; nil when WinUI cannot make it. `log` gets its problems, then and later.
    public init?(log: @escaping WinUIProblemLog) {
        let column = DiffColumnLayout()
        guard let panel = makePanel(column) else {
            log("Diff: making its column failed: \(lastShimError())", .error)
            return nil
        }
        guard let box = ShimObject(adopting: actionUIWinUIRoundedBoxCreate(panel.pointer)) else {
            log("Diff: making its box failed: \(lastShimError())", .error)
            return nil
        }
        self.column = column
        columnPanel = panel
        self.box = box
        self.log = log
        _ = actionUIWinUIRoundedBoxSetCornerRadius(box.pointer, 6)
        paintBackground()
        // Theme brushes are taken when an object is made: a new theme builds everything again.
        let context = Unmanaged.passRetained(WeakDiffView(self)).toOpaque()
        if !actionUIWinUIElementOnActualThemeChanged(box.pointer, diffThemeChanged, context, releaseWeakDiffView) {
            log("Diff: following the theme failed: \(lastShimError())", .warning)
        }
    }

    /// Shows the diff of two texts; the same as shown changes nothing. `contextLines` is at least 0 and
    /// `maxRenderedLines` at least 1.
    public func show(oldText: String, newText: String, contextLines: Int = 3, maxRenderedLines: Int = 300) {
        show(.diff(oldText: oldText, newText: newText, contextLines: contextLines, maxRenderedLines: maxRenderedLines))
    }

    /// Shows `note` in place of a diff, for texts there are none of (a file that cannot be read).
    public func show(note: String) {
        show(.note(note))
    }

    private func show(_ what: Shown) {
        guard what != shown else { return }
        shown = what
        rebuild()
    }

    /// Builds the column again, as the theme has it now.
    fileprivate func themeChanged() {
        paintBackground()
        rebuild()
    }

    private func paintBackground() {
        _ = actionUIWinUIElementSetBrush(box.pointer, ActionUIWinUIBrushBackground, nil, "SubtleFillColorSecondaryBrush")
    }

    private func rebuild() {
        while actionUIWinUIPanelChildCount(columnPanel.pointer) > 0 {
            guard actionUIWinUIPanelRemoveChild(columnPanel.pointer, 0) else { break }
        }
        column.items = []
        switch shown {
        case .diff(let oldText, let newText, let contextLines, let maxRenderedLines):
            let result = DiffComputer.compute(oldText: oldText, newText: newText, context: contextLines)
            if result.exceedsSizeLimit {
                append(note(DiffPresentation.tooLargeNote), horizontal: 4, vertical: 4)
                append(label(DiffPresentation.fallbackText(newText), secondary: false, monospace: true, wraps: true),
                       horizontal: 6, vertical: 6)
            } else if result.isIdentical {
                append(note(DiffPresentation.identicalNote), horizontal: 4, vertical: 4)
            } else {
                appendHunks(result, maxRenderedLines: maxRenderedLines)
            }
        case .note(let text):
            // As the Linux element's note: secondary monospaced text, 6 points from the edges, not selectable.
            let note = label(text, secondary: true, monospace: true, wraps: true)
            if let note {
                _ = actionUIWinUITextBlockSetSelectable(note.pointer, false)
            }
            append(note, horizontal: 6, vertical: 6)
        case nil:
            break
        }
        _ = actionUIWinUIElementInvalidateMeasure(columnPanel.pointer)
    }

    private func appendHunks(_ result: DiffResult, maxRenderedLines: Int) {
        let visible = DiffPresentation.visibleLines(of: result, limit: maxRenderedLines)
        for hunk in result.hunks.prefix(visible.hunkCount) {
            if hunk.skippedBefore > 0 {
                append(gap(hunk.skippedBefore), horizontal: 0, vertical: 2)
            }
            let isLastVisible = hunk.id == visible.hunkCount - 1
            for line in isLastVisible ? Array(hunk.lines.prefix(visible.linesInLastHunk)) : hunk.lines {
                append(row(line), horizontal: 0, vertical: 0)
            }
        }
        if visible.truncatedLineCount > 0 {
            append(note(DiffPresentation.truncatedNote(Self.grouped(visible.truncatedLineCount))), horizontal: 4, vertical: 4)
        } else if result.trailingSkippedLines > 0 {
            append(gap(result.trailingSkippedLines), horizontal: 0, vertical: 2)
        }
    }

    private func append(_ object: ShimObject?, horizontal: Double, vertical: Double) {
        guard let object else { return }
        guard actionUIWinUIPanelInsertChild(columnPanel.pointer, Int32(column.items.count), object.pointer) else {
            log("Diff: adding a row failed: \(lastShimError())", .error)
            return
        }
        column.items.append(DiffColumnLayout.Item(object: object, horizontal: horizontal, vertical: vertical))
    }

    // MARK: Rows

    /// The numbers, the marker and the line, on the line's tint.
    private func row(_ line: DiffLine) -> ShimObject? {
        let marker = label(DiffPresentation.marker(line.kind), secondary: true, monospace: true, wraps: false)
        // An empty line keeps one line's height, as the SwiftUI view's " " does.
        let text = label(line.text.isEmpty ? " " : line.text, secondary: false, monospace: true, wraps: true)
        guard let oldNumber = number(line.oldNumber), let newNumber = number(line.newNumber), let marker, let text else {
            return nil
        }
        _ = actionUIWinUITextBlockSetAlignment(marker.pointer, ActionUIWinUITextCenter)
        let layout = DiffRowLayout(oldNumber: oldNumber, newNumber: newNumber, marker: marker, text: text)
        guard let row = makePanel(layout) else {
            log("Diff: making a row failed: \(lastShimError())", .error)
            return nil
        }
        for (index, cell) in layout.cells.enumerated() {
            _ = actionUIWinUIPanelInsertChild(row.pointer, Int32(index), cell.pointer)
        }
        switch line.kind {
        case .context:
            break
        case .removed:
            var tint = Self.removedTint
            _ = actionUIWinUIElementSetBrush(row.pointer, ActionUIWinUIBrushBackground, &tint, nil)
        case .added:
            var tint = Self.addedTint
            _ = actionUIWinUIElementSetBrush(row.pointer, ActionUIWinUIBrushBackground, &tint, nil)
        }
        return row
    }

    /// A line number, right-aligned; nothing for the side a line is not on.
    private func number(_ value: Int?) -> ShimObject? {
        let number = label(value.map(String.init) ?? "", secondary: true, monospace: true, wraps: false)
        if let number {
            _ = actionUIWinUITextBlockSetAlignment(number.pointer, ActionUIWinUITextTrailing)
        }
        return number
    }

    /// "N unchanged lines", centered.
    private func gap(_ count: Int) -> ShimObject? {
        let gap = label(DiffPresentation.gap(count, Self.grouped(count)), secondary: true, monospace: false, wraps: false)
        if let gap {
            _ = actionUIWinUITextBlockSetAlignment(gap.pointer, ActionUIWinUITextCenter)
        }
        return gap
    }

    /// A note at the left.
    private func note(_ text: String) -> ShimObject? {
        label(text, secondary: true, monospace: false, wraps: true)
    }

    /// A selectable text block in the caption size; `secondary` in the theme's secondary text color.
    private func label(_ text: String, secondary: Bool, monospace: Bool, wraps: Bool) -> ShimObject? {
        guard let label = ShimObject(adopting: actionUIWinUITextBlockCreate()) else {
            log("Diff: making a text failed: \(lastShimError())", .error)
            return nil
        }
        _ = actionUIWinUITextBlockSetText(label.pointer, text)
        _ = actionUIWinUITextBlockSetSelectable(label.pointer, true)
        _ = actionUIWinUITextBlockSetWraps(label.pointer, wraps)
        _ = actionUIWinUIElementSetFont(label.pointer, monospace ? Self.monospaceFamily : nil, Self.captionSize, 0)
        if secondary {
            _ = actionUIWinUIElementSetBrush(label.pointer, ActionUIWinUIBrushForeground, nil, "TextFillColorSecondaryBrush")
        }
        return label
    }

    /// `count` with the user's digit grouping ("1,234" in English, "1 234" in French): Windows' number format for
    /// the user's locale, its fraction cut off at the locale's decimal separator; the plain digits when Windows
    /// gives none.
    static func grouped(_ count: Int) -> String {
        let digits = String(count)
        var buffer = [WCHAR](repeating: 0, count: 64)
        let written = digits.withCString(encodedAs: UTF16.self) { value in
            GetNumberFormatEx(nil, 0, value, nil, &buffer, Int32(buffer.count))
        }
        guard written > 1 else { return digits }
        var text = Array(buffer.prefix(Int(written) - 1))
        var separator = [WCHAR](repeating: 0, count: 8)
        let length = GetLocaleInfoEx(nil, LCTYPE(LOCALE_SDECIMAL), &separator, Int32(separator.count))
        if length > 1 {
            let mark = Array(separator.prefix(Int(length) - 1))
            var start = text.count - mark.count
            while start >= 0 {
                if Array(text[start..<start + mark.count]) == mark {
                    text = Array(text[..<start])
                    break
                }
                start -= 1
            }
        }
        return String(decoding: text, as: UTF16.self)
    }
}

/// The theme callback's context: the view, not kept alive by it.
@MainActor
private final class WeakDiffView {
    weak var view: DiffWinUIView?

    init(_ view: DiffWinUIView) {
        self.view = view
    }
}

private let diffThemeChanged: ActionUIWinUICallback = { context in
    let weak = context.map { Unmanaged<WeakDiffView>.fromOpaque($0).takeUnretainedValue() }
    MainActor.assumeIsolated {
        weak?.view?.themeChanged()
    }
}

private let releaseWeakDiffView: ActionUIWinUICallback = { context in
    guard let context else { return }
    Unmanaged<WeakDiffView>.fromOpaque(context).release()
}

#endif
