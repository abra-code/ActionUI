// Add-ons/ActionUIRichText/RichTextWinUI/RichTextWinUIView.swift
/*
 The RichText package's view for WinUI, the counterpart of its SwiftUI view and of RichTextGtkView: the package's model
 (RichTextDocument) drawn in one WinUI RichTextBlock, so the whole text is selectable and copyable as one, as on Apple
 platforms and Linux.

 What it draws: headings (bold, at the GTK renderer's scales of the body size), paragraphs, emphasis, strong,
 strikethrough, inline code (monospaced), links (in the theme's link color; opened as a Link opens its address, after
 RichText's own scheme check), line breaks, nested quotes (indented, in the secondary text color), lists (bullets or
 numbers, nested), fenced code (monospaced, line by line, in syntax colors when the theme asks), and behind the text,
 as on Apple platforms and Linux: code cards, quote bars, rules and the fill behind inline code; and tables as a grid,
 as the GTK renderer draws them: each row a paragraph of the same text, each cell placed at its column (left, center
 or right, as the Markdown aligns it) by a spacer before it, the columns as wide as their widest cell plus the
 theme's cell padding, lines at the column edges and between the rows, the header row bold on the code fill. A copy
 has a space between cells, where Linux has a tab. The cells are placed once the text is laid out, where WinUI's own
 measure of each cell is known (placeTables). Images are inline elements of the text at their places, loaded as
 setRemoteImages(_:) allows (RichTextWinUIImages.swift). search(_:) highlights the matches of a term in the text,
 as on Apple platforms and Linux (RichTextWinUIFind.swift), and setShowsBar(_:) puts a find bar above the text
 (RichTextWinUIFindBar.swift). Its keys work while the focus is inside the view, as on Linux: Ctrl+F, F3 or
 Ctrl+G, Shift+F3 or Shift+Ctrl+G, Enter and Shift+Enter in its field, Escape. A selection copies as plain text, as on
 Linux (Apple platforms copy attributed text). An inert view (setInert) looks the same and takes no input, as in
 SwiftUI and GTK: its links are plain text in the link color, a held image's placeholder takes no click, the find keys
 do nothing and the bar's controls are off (WinUI disables only controls). Not yet: a row wider than the view
 wraps (on Linux only its last cell wraps).

 Built only from the shim's C functions (CWinUI's rich text group) and WinUISupport. It knows nothing of ActionUI: the
 RichText element (Sources/RichText+WinUI.swift) and other views use it alike. The metrics are the GTK renderer's
 (RichTextGtkBuilder: heading scales, code scale) and RichTextTheme's (indent step, block and list spacing). A theme
 brush is taken when a run is made, so a change of theme builds the text again.
*/

#if os(Windows)

import CWinUI
import FoundationEssentials
import RichText
import WinUISupport

// The run style flags as the shim takes them (uint32_t): a C enum imports with a raw type that differs between
// platforms (Int32 on Windows).
private let boldRun = UInt32(truncatingIfNeeded: ActionUIWinUIRunBold.rawValue)
private let italicRun = UInt32(truncatingIfNeeded: ActionUIWinUIRunItalic.rawValue)
private let strikethroughRun = UInt32(truncatingIfNeeded: ActionUIWinUIRunStrikethrough.rawValue)
private let monospaceRun = UInt32(truncatingIfNeeded: ActionUIWinUIRunMonospace.rawValue)

/// A shape drawn behind the text, at the place of one or more paragraphs (their indices in the block).
enum RichTextDecoration {
    /// A rounded card behind a code block's paragraph, from `indent` to the right edge.
    case codeCard(paragraph: Int, indent: Double)
    /// A bar beside a paragraph of the innermost quote it is in, at `x`, as on Apple platforms and Linux.
    case quoteBar(paragraph: Int, x: Double)
    /// A line through a rule's paragraph, from `indent` to the right edge.
    case rule(paragraph: Int, indent: Double)
    /// The fill behind inline code, the `inline`th inline of its paragraph, in three parts: its first line, the full
    /// lines between (one shape over them), and its last line; a part it does not have gets no size.
    case inlineCode(paragraph: Int, inline: Int, part: InlineCodePart)
    /// The fill behind a table's header row.
    case tableHeader(table: Int, row: Int)
    /// A line at a table row's `edge`th column edge (0: the table's left edge).
    case tableColumnLine(table: Int, row: Int, edge: Int)
    /// A line above (the first row) or below a table row.
    case tableRowLine(table: Int, row: Int, below: Bool)
}

/// A table as built: each row's paragraph and, for each cell, its spacer and its inlines (indices in the paragraph),
/// for placing the cells once the text is laid out; and its column edges, from that placing.
struct RichTextWinUITable {
    struct Cell {
        /// The space run before the cell (none before the first), the spacer that places it, and its width now.
        var separator: Int?
        var spacer: Int
        var spacerWidth: Double = 0
        /// The cell's first and last inline; nil for an empty cell, which is measured from what is before it.
        var content: ClosedRange<Int>?
    }

    struct Row {
        var paragraph: Int
        var cells: [Cell] = []
    }

    var indent: Double
    var padding: Double
    var alignments: [RichTextColumnAlignment]
    var rows: [Row] = []
    /// The column edges, from the table's left edge to its right; empty until the cells are placed.
    var edges: [Double] = []
}

enum InlineCodePart {
    case first, middle, last
}

/// An inline of a paragraph: the key of its measured lines during one arrange.
struct RichTextInlineKey: Hashable {
    var paragraph: Int
    var inline: Int
}

/// A panel holding the RichTextBlock in front of the shapes drawn behind its text, and the find bar above it once
/// setShowsBar has been on; and what it shows.
@MainActor
public final class RichTextWinUIView {
    /// The view's object: a panel laid out here (measureRichText, arrangeRichText).
    private let panel: ShimObject
    private let block: ShimObject
    private let log: WinUIProblemLog
    /// Opens a clicked link, whose scheme RichText's policy took (http, https, mailto, tel). Nil: a click does nothing.
    public var openLink: (@MainActor (String) -> Void)?
    /// The shapes behind the text, one per decoration, the panel's first children.
    private(set) var shapes: [ShimObject] = []
    private var decorations: [RichTextDecoration] = []
    /// Each inline code's lines, measured once per arrange for its three shapes.
    private var inlineLines: [RichTextInlineKey: [ActionUIWinUIRect]] = [:]
    /// The tables, for placing their cells; how many layouts have moved cells since the text was built (bounded, in
    /// case a placing never settles).
    private var tables: [RichTextWinUITable] = []
    private var tablePlacings = 0
    /// The width at which every table was last found placed: at that width an arrange measures nothing again.
    private var tablesSettledAt: Double?
    /// The images in the text, and when their remote ones may load (setRemoteImages).
    private(set) var images: [RichTextWinUIImageSlot] = []
    /// The files on other computers that the user has clicked. A text that is built again shows them without a new click, as
    /// the cache does for an image from the web.
    private var clickedFiles: Set<URL> = []
    private var remoteImages: RichTextRemoteImages = .automatic
    private var remoteImageRule: (@MainActor (URL) -> RichTextRemoteImages?)?
    private var remoteImageRuleKey = ""
    /// Whether the block shows the document and the theme below: not before the first show.
    private var isShown = false
    private var document = RichTextDocument(blocks: [])
    private var theme = RichTextTheme.default
    /// Whether the view takes no input (setInert).
    private var inert = false
    /// Find in the text (RichTextWinUIFind.swift).
    private let find: RichTextWinUIFind
    /// The find bar above the text (RichTextWinUIFindBar.swift), made the first time setShowsBar is on, the
    /// panel's last child; whether it is on; and whether the bar shows (on, and the find presented).
    private var bar: RichTextWinUIFindBar?
    private var showsBar = false
    private var barShown = false
    /// The bar's height as the last measure found it (0 while it does not show).
    private var barHeight = 0.0

    /// The room for a code card's edge above the first paragraph and below the last one: WinUI leaves those margins out.
    private var edges = (top: 0.0, bottom: 0.0)

    /// The fill behind code (cards and inline code) and the color of quote bars and rules: theme brushes, as the
    /// GTK renderer derives them from the text color.
    static let codeFillBrush = "SubtleFillColorSecondaryBrush"
    static let separatorBrush = "DividerStrokeColorDefaultBrush"
    /// The space between a code card's edges and its text: beside it, and above and below it.
    static let codeInset = 10.0
    static let codeVerticalInset = 6.0
    /// A quote bar's width, and how far left of the quoted text it stands (Apple's and the GTK renderer's).
    static let quoteBarWidth = 3.0
    static let quoteBarGap = 12.0
    /// Inline code's fill: a little wider than its text, with rounded corners, as on Apple platforms.
    static let inlineCodeInset = 2.0
    static let inlineCodeCornerRadius = 3.0

    /// WinUI's body text size, the base when the theme names none.
    static let bodySize = 14.0
    /// The GTK renderer's heading scales of the body size (RichTextGtkBuilder.headingScale), h1 to h5 and below.
    static let headingScale: [Double] = [22.0 / 13, 17.0 / 13, 15.0 / 13, 1, 11.0 / 13]
    /// Code blocks' size, of the body size (RichTextGtkBuilder.codeScale).
    static let codeScale = 0.94
    static let secondaryBrush = "TextFillColorSecondaryBrush"
    /// The color a Hyperlink takes (its HyperlinkForeground resource names it): a link's text while links are off.
    static let linkBrush = "AccentTextFillColorPrimaryBrush"

    /// The view's WinUI object. The view keeps it, and must itself be kept while it shows: without the view the object
    /// lays out nothing.
    public var object: OpaquePointer { panel.pointer }

    /// The object accessibility tools read as the view: the text, not the panel around it and its decorations.
    public var accessibleObject: OpaquePointer { block.pointer }

    /// An empty view; nil when WinUI cannot make it. `log` gets its problems, then and later.
    public init?(log: @escaping WinUIProblemLog) {
        guard let block = ShimObject(adopting: actionUIWinUIRichTextBlockCreate()) else {
            log("RichText: making its text block failed: \(lastShimError())", .error)
            return nil
        }
        let layoutContext = Unmanaged.passRetained(WeakRichTextView()).toOpaque()
        guard let panel = ShimObject(adopting: actionUIWinUIPanelCreate(measureRichText, arrangeRichText, layoutContext,
                                                                        releaseWeakRichTextView)) else {
            log("RichText: making its panel failed: \(lastShimError())", .error)
            return nil
        }
        self.block = block
        self.panel = panel
        self.log = log
        find = RichTextWinUIFind(block: block.pointer, log: log)
        Unmanaged<WeakRichTextView>.fromOpaque(layoutContext).takeUnretainedValue().view = self
        guard actionUIWinUIPanelInsertChild(panel.pointer, 0, block.pointer) else {
            log("RichText: placing its text failed: \(lastShimError())", .error)
            return nil
        }
        let context = Unmanaged.passRetained(WeakRichTextView(self)).toOpaque()
        if !actionUIWinUIElementOnActualThemeChanged(block.pointer, richTextThemeChanged, context, releaseWeakRichTextView) {
            log("RichText: following the theme failed: \(lastShimError())", .warning)
        }
        // The find bar's keys, while the focus is in the view (the text, an image's placeholder, the bar).
        let keyContext = Unmanaged.passRetained(WeakRichTextView(self)).toOpaque()
        if !actionUIWinUIElementOnKeyEvents(panel.pointer, richTextKey, keyContext, releaseWeakRichTextView) {
            log("RichText: taking the find keys failed: \(lastShimError())", .warning)
        }
        find.onChange.append { [weak self] in
            self?.findChanged()
        }
    }

    /// Shows `document` in `theme`; the same as shown changes nothing.
    public func show(_ document: RichTextDocument, theme: RichTextTheme = .default) {
        guard !isShown || document != self.document || theme != self.theme else { return }
        isShown = true
        if document != self.document {
            find.mark([], current: nil)
        }
        self.document = document
        self.theme = theme
        rebuild()
    }

    /// Takes no input while `inert`: what shows the view is disabled or hidden. WinUI disables only controls, and none
    /// of the view's parts but the bar's are controls, so each part is turned off here. A disabled view
    /// looks the same and does nothing, as in SwiftUI: its links are plain text in the link color, a held
    /// image's placeholder loads nothing on a click, the find keys do nothing and the bar's controls are off.
    /// A hidden box is only transparent, so its parts would otherwise still take the keyboard focus unseen.
    /// A change builds the text again.
    public func setInert(_ inert: Bool) {
        guard inert != self.inert else { return }
        self.inert = inert
        bar?.setInert(inert)
        rebuild()
    }

    /// Asked when to load each local (`file:`) image, as RichTextGtkView.localImages. Without it they load at once, as
    /// showing a file sends nothing anywhere. One answered with `.never` does not show from the cache either. Set it
    /// before the first show, so it holds from the first load. It is asked about a file on another computer too, which
    /// also follows setRemoteImages: the stricter of the two holds.
    public var localImages: (@MainActor (URL) -> RichTextRemoteImages)? {
        didSet {
            startImages()
        }
    }

    private func startImages() {
        for image in images {
            image.start(policy: image.url.map(policy) ?? .automatic)
        }
    }

    private func policy(for url: URL) -> RichTextRemoteImages {
        if RichTextWinUIImageSlot.isOnAnotherComputer(url) {
            let answers = [remoteImages, localImages?(url) ?? .automatic]
            if answers.contains(.never) {
                return .never
            }
            return answers.contains(.onClick) && !clickedFiles.contains(url) ? .onClick : .automatic
        }
        if RichTextURLPolicy.isRemoteImage(url) {
            return remoteImageRule?(url) ?? remoteImages
        }
        return RichTextURLPolicy.isLocalImage(url) ? localImages?(url) ?? .automatic : .automatic
    }

    /// The host's answer for single remote images, in the place of setRemoteImages; nil from it leaves an image to that.
    /// It is not asked about a file on another computer, which keeps the stricter of the two other rules. `key` names
    /// what the rule answers: a call with the key of the last one changes nothing.
    public func setRemoteImageRule(_ rule: (@MainActor (URL) -> RichTextRemoteImages?)?, key: String) {
        guard key != remoteImageRuleKey else { return }
        remoteImageRuleKey = key
        remoteImageRule = rule
        startImages()
    }

    /// When the text's remote images may load; a change starts the ones it now allows (a held image loads at
    /// "automatic", or waits for a click at "on-click").
    public func setRemoteImages(_ policy: RichTextRemoteImages) {
        guard policy != remoteImages else { return }
        remoteImages = policy
        startImages()
    }

    /// An image took its size: the text is laid out again, and its tables placed again (one may hold the image).
    private func imageArrived() {
        inlineLines = [:]
        tablePlacings = 0
        tablesSettledAt = nil
        _ = actionUIWinUIElementInvalidateMeasure(block.pointer)
        _ = actionUIWinUIElementInvalidateMeasure(panel.pointer)
    }

    /// Builds the text again, as the theme has it now, and gives the find bar the theme's brushes.
    fileprivate func themeChanged() {
        rebuild()
        bar?.applyBrushes()
    }

    private func rebuild() {
        let baseSize = theme.baseFontSize.map { Double($0) } ?? Self.bodySize
        _ = actionUIWinUIRichTextBlockClear(block.pointer)
        _ = actionUIWinUIRichTextBlockSetFontSize(block.pointer, theme.baseFontSize.map { Double($0) } ?? 0)
        var builder = RichTextWinUIBuilder(block: block.pointer, theme: theme, baseSize: baseSize, view: self,
                                           linksOff: inert)
        builder.append(document.blocks, indent: 0, secondary: false)
        if let failure = builder.failure {
            log("RichText: \(failure)", .warning)
        }
        tables = builder.tables
        tablePlacings = 0
        tablesSettledAt = nil
        images = builder.images
        edges = builder.edges
        for image in images {
            image.sizeChanged = { [weak self] in self?.imageArrived() }
            if let url = image.url, RichTextWinUIImageSlot.isOnAnotherComputer(url) {
                image.clicked = { [weak self] in self?.clickedFiles.insert(url) }
            }
            image.inert = inert
        }
        startImages()
        replaceShapes(builder.decorations)
        _ = actionUIWinUIElementInvalidateMeasure(panel.pointer)
        find.textChanged()
    }

    /// Searches for `query`, a term from outside the view: it highlights its matches and, with setShowsBar on, shows
    /// the bar with it; a blank one clears them and closes the bar. The same term again opens a bar the reader closed.
    public func search(_ query: String) {
        // What Apple's element trims, whitespacesAndNewlines: U+200B counts, and a space with a mark on it does not.
        if query.unicodeScalars.allSatisfy({ $0.properties.isWhitespace || $0 == "\u{200B}" }) {
            if find.isPresented || !find.query.isEmpty {
                find.dismiss()
            }
            return
        }
        find.query = query
        if showsBar {
            // Without the focus: the reader is typing in the host's field, which is what sent this.
            find.present(focus: false)
        }
    }

    /// The colors of the find's matches, and of the one the reader is on.
    public static var foundColor: ActionUIWinUIColor { RichTextWinUIFind.matchColor }
    public static var currentFoundColor: ActionUIWinUIColor { RichTextWinUIFind.currentColor }

    /// Marks what the host has found, in the colors of the view's own find: UTF-16 ranges of the document's `renderedText`,
    /// and which of them the reader is on. Another document has none. While the view's own find has a term, its matches
    /// show instead.
    public func highlight(_ ranges: [Range<Int>], current: Int? = nil) {
        find.mark(ranges, current: current)
    }

    /// The line of the match that the reader is on, and where on it the match begins: a rectangle without a width, in the
    /// coordinates of `accessibleObject`. None without such a match, and before the layout.
    public var currentHighlightBounds: ActionUIWinUIRect? {
        guard let position = find.currentPosition?.lowerBound else { return nil }
        var bounds = ActionUIWinUIRect(x: 0, y: 0, width: 0, height: 0)
        return actionUIWinUIRichTextBlockPositionBounds(block.pointer, Int32(clamping: position), &bounds) ? bounds : nil
    }

    /// On, the bar shows while the find is presented, and the view takes the find keys. Off, the bar
    /// goes and the search stays, as on Apple platforms and Linux: its highlights stay, and turning it on again shows
    /// the bar as it was.
    public func setShowsBar(_ shows: Bool) {
        guard shows != showsBar else { return }
        showsBar = shows
        if shows, bar == nil {
            if let made = RichTextWinUIFindBar(find: find, log: log),
               actionUIWinUIPanelInsertChild(panel.pointer, actionUIWinUIPanelChildCount(panel.pointer), made.panel.pointer) {
                _ = actionUIWinUIElementSetCollapsed(made.panel.pointer, true)
                made.setInert(inert)
                bar = made
            } else {
                log("RichText: making the find bar failed: \(lastShimError())", .warning)
            }
        }
        findChanged()
    }

    /// The find changed: the bar shows what it holds, shows or goes, and takes the focus asked for.
    private func findChanged() {
        guard let bar else { return }
        bar.update()
        let shown = showsBar && find.isPresented
        if shown != barShown {
            // The focus in a bar that goes would be lost: it goes to the text, or on.
            if !shown, bar.hasFocus, !actionUIWinUIElementFocus(block.pointer) {
                bar.giveUpFocus()
            }
            barShown = shown
            _ = actionUIWinUIElementSetCollapsed(bar.panel.pointer, !shown)
            _ = actionUIWinUIElementInvalidateMeasure(panel.pointer)
        }
        if shown, find.focusRequested {
            find.focusRequested = false
            if !actionUIWinUIElementFocus(bar.field.pointer) {
                log("RichText: focusing the find field failed", .warning)
            }
        }
    }

    /// The find bar's keys, as on Linux with Control for Command, and Windows' own F3: Ctrl+F shows the bar (its field
    /// focused); while it shows, F3 or Ctrl+G and Shift+F3 or Shift+Ctrl+G step through the matches, as Enter and
    /// Shift+Enter in its field do, and Escape closes it.
    fileprivate func keyPressed(down: Bool, virtualKey: Int32, modifiers: UInt32) -> Bool {
        guard down, showsBar, bar != nil, !inert else { return false }
        // Caps Lock on is no modifier held.
        let held = modifiers & ~UInt32(ActionUIWinUIModifierCapsLock)
        let control = UInt32(ActionUIWinUIModifierControl)
        let shift = UInt32(ActionUIWinUIModifierShift)
        // VK_F (0x46), VK_G (0x47), VK_F3 (0x72), VK_RETURN (0x0D), VK_ESCAPE (0x1B).
        switch (virtualKey, held) {
        case (0x46, control):
            find.present()
            return true
        case (0x72, 0), (0x47, control):
            guard barShown else { return false }
            find.next()
            return true
        case (0x72, shift), (0x47, control | shift):
            guard barShown else { return false }
            find.previous()
            return true
        case (0x0D, 0), (0x0D, shift):
            guard barShown, let bar, actionUIWinUIElementHasFocus(bar.field.pointer) else { return false }
            if held == shift {
                find.previous()
            } else {
                find.next()
            }
            return true
        case (0x1B, 0):
            guard barShown else { return false }
            find.dismiss()
            return true
        default:
            return false
        }
    }

    /// The shapes for `decorations`, in place of the old ones, behind the text.
    private func replaceShapes(_ newDecorations: [RichTextDecoration]) {
        for _ in shapes {
            _ = actionUIWinUIPanelRemoveChild(panel.pointer, 0)
        }
        shapes = []
        decorations = []
        for decoration in newDecorations {
            let radius: Double = switch decoration {
            case .codeCard: Double(theme.codeCornerRadius)
            case .quoteBar: Self.quoteBarWidth / 2
            case .rule, .tableHeader, .tableColumnLine, .tableRowLine: 0
            case .inlineCode: Self.inlineCodeCornerRadius
            }
            let kind = radius > 0 ? ActionUIWinUIShapeRoundedRectangle : ActionUIWinUIShapeRectangle
            guard let shape = ShimObject(adopting: actionUIWinUIShapeCreate(kind)) else { continue }
            let brush = switch decoration {
            case .codeCard, .inlineCode, .tableHeader: Self.codeFillBrush
            case .quoteBar, .rule, .tableColumnLine, .tableRowLine: Self.separatorBrush
            }
            _ = actionUIWinUIElementSetBrush(shape.pointer, ActionUIWinUIBrushFill, nil, brush)
            if radius > 0 {
                _ = actionUIWinUIShapeSetCornerRadius(shape.pointer, radius)
            }
            guard actionUIWinUIPanelInsertChild(panel.pointer, Int32(shapes.count), shape.pointer) else { continue }
            shapes.append(shape)
            decorations.append(decoration)
        }
    }

    // MARK: - Layout

    func measure(_ available: ActionUIWinUISize) -> ActionUIWinUISize {
        // The find bar while it shows, above the text, which gets the height it leaves.
        var barSize = ActionUIWinUISize(width: 0, height: 0)
        if let bar {
            barSize = actionUIWinUIElementMeasure(bar.panel.pointer, ActionUIWinUISize(width: available.width, height: .infinity))
            if !barShown {
                barSize = ActionUIWinUISize(width: 0, height: 0)
            }
        }
        barHeight = barSize.height
        let around = barSize.height + edges.top + edges.bottom
        let textHeight = available.height.isFinite ? max(0, available.height - around) : available.height
        // The text's size; what holds the view stretches it, if it does.
        let size = actionUIWinUIElementMeasure(block.pointer, ActionUIWinUISize(width: available.width, height: textHeight))
        for shape in shapes {
            _ = actionUIWinUIElementMeasure(shape.pointer, ActionUIWinUISize(width: 0, height: 0))
        }
        return ActionUIWinUISize(width: max(size.width, barSize.width), height: size.height + around)
    }

    /// The find bar at the top while it shows, the text below it, then each shape where its paragraphs are, now that
    /// the text is laid out.
    func arrange(_ size: ActionUIWinUISize) {
        var top = 0.0
        if let bar {
            top = barShown ? barHeight : 0
            _ = actionUIWinUIElementArrange(bar.panel.pointer, ActionUIWinUIRect(x: 0, y: 0, width: size.width, height: top))
        }
        top += edges.top
        _ = actionUIWinUIElementArrange(block.pointer, ActionUIWinUIRect(x: 0, y: top, width: size.width,
                                                                         height: max(0, size.height - top - edges.bottom)))
        // The text is laid out anew: its inline code is measured again.
        inlineLines = [:]
        placeTables(width: size.width)
        // The shapes' frames are in the text's coordinates.
        for (shape, decoration) in zip(shapes, decorations) {
            var frame = frame(of: decoration, width: size.width)
            frame.y += top
            _ = actionUIWinUIElementArrange(shape.pointer, frame)
        }
    }

    /// Places each table's cells at their columns, from where WinUI laid out each cell's text: each column as wide as
    /// its widest cell plus the padding on both sides, each cell at its column's left, center or right. A spacer that
    /// must change is resized, and WinUI lays the text out again; the next arrange checks the result, which settles at
    /// once (each cell's place depends only on fixed widths before it), up to four times per build. A table whose rows
    /// wrap keeps its cells where they are until it fits again.
    private func placeTables(width: Double) {
        guard !tables.isEmpty, tablePlacings < 4, tablesSettledAt != width else { return }
        var moved = false
        var skipped = false
        nextTable: for index in tables.indices {
            var table = tables[index]
            // Each cell's start and width as laid out now: from its inlines' lines.
            var cells: [[(start: Double, width: Double)]] = []
            for row in table.rows {
                var measured: [(start: Double, width: Double)] = []
                // The first rectangle's top and bottom: the row's line.
                var rowLine: (top: Double, bottom: Double)?
                for cell in row.cells {
                    guard let content = cell.content else {
                        // An empty cell starts where its spacer ends: after the space before it, or at the row's start.
                        var before = table.indent
                        if let separator = cell.separator {
                            let rects = lines(of: RichTextInlineKey(paragraph: row.paragraph, inline: separator))
                            guard let last = rects.last else {
                                skipped = true
                                continue nextTable
                            }
                            before = last.x + last.width
                        }
                        measured.append((before + cell.spacerWidth, 0))
                        continue
                    }
                    var left = Double.infinity
                    var right = -Double.infinity
                    for inline in content {
                        for rect in lines(of: RichTextInlineKey(paragraph: row.paragraph, inline: inline)) {
                            // A row that wraps (the view is narrower than the table) is left as it is: its
                            // wrapped lines are no cell widths, and placing by them would widen the columns at
                            // each layout. A rectangle on the row's line overlaps it: an image in a cell is taller
                            // than the text beside it, and starts higher.
                            let line = rowLine ?? (rect.y, rect.y + rect.height)
                            rowLine = line
                            // More than half a point: the next line's top is the row line's bottom, give or take
                            // rounding.
                            let overlap = min(rect.y + rect.height, line.bottom) - max(rect.y, line.top)
                            guard overlap > 0.5 else {
                                skipped = true
                                continue nextTable
                            }
                            left = min(left, rect.x)
                            right = max(right, rect.x + rect.width)
                        }
                    }
                    // Not laid out yet: placed at a later arrange (the other tables are placed now).
                    guard left.isFinite, right.isFinite else {
                        skipped = true
                        continue nextTable
                    }
                    measured.append((left, max(0, right - left)))
                }
                cells.append(measured)
            }
            let columns = table.rows.map(\.cells.count).max() ?? 0
            var widths = [Double](repeating: 0, count: columns)
            for row in cells {
                for (column, cell) in row.enumerated() {
                    widths[column] = max(widths[column], cell.width)
                }
            }
            var edges = [table.indent]
            for width in widths {
                edges.append(edges[edges.count - 1] + table.padding * 2 + width)
            }
            table.edges = edges
            for (rowIndex, row) in table.rows.enumerated() {
                // How far the cells after a resized spacer have moved already.
                var shift = 0.0
                for (column, cell) in row.cells.enumerated() {
                    let measured = cells[rowIndex][column]
                    let room = widths[column] - measured.width
                    let alignment = column < table.alignments.count ? table.alignments[column] : .none
                    let offset = switch alignment {
                    case .right: room
                    case .center: room / 2
                    case .left, .none: 0.0
                    }
                    let wanted = edges[column] + table.padding + offset
                    let delta = wanted - (measured.start + shift)
                    // Half a point: WinUI may round a spacer to whole pixels, which must not count as a move.
                    guard abs(delta) > 0.5 else { continue }
                    let width = max(0, cell.spacerWidth + delta)
                    if actionUIWinUIRichTextBlockSetSpacerWidth(block.pointer, Int32(row.paragraph), Int32(cell.spacer), width) {
                        shift += width - cell.spacerWidth
                        table.rows[rowIndex].cells[column].spacerWidth = width
                        moved = true
                    }
                }
            }
            tables[index] = table
        }
        if !moved, !skipped {
            tablesSettledAt = width
        }
        if moved {
            tablePlacings += 1
            // Laid out again with the new spacers; the inlines move, so their lines are measured again.
            inlineLines = [:]
            _ = actionUIWinUIElementInvalidateMeasure(panel.pointer)
        }
    }

    /// The lines an inline takes, measured at the first ask in an arrange.
    private func lines(of key: RichTextInlineKey) -> [ActionUIWinUIRect] {
        if let known = inlineLines[key] {
            return known
        }
        var rects = [ActionUIWinUIRect](repeating: ActionUIWinUIRect(x: 0, y: 0, width: 0, height: 0), count: 64)
        let count = Int(actionUIWinUIRichTextBlockInlineLineBounds(block.pointer, Int32(key.paragraph), Int32(key.inline),
                                                                  &rects, Int32(rects.count)))
        let measured = Array(rects.prefix(max(0, count)))
        inlineLines[key] = measured
        return measured
    }

    private func bounds(_ paragraph: Int) -> ActionUIWinUIRect? {
        var rect = ActionUIWinUIRect(x: 0, y: 0, width: 0, height: 0)
        return actionUIWinUIRichTextBlockParagraphBounds(block.pointer, Int32(paragraph), &rect) ? rect : nil
    }

    private func frame(of decoration: RichTextDecoration, width: Double) -> ActionUIWinUIRect {
        let none = ActionUIWinUIRect(x: 0, y: 0, width: 0, height: 0)
        switch decoration {
        case .codeCard(let paragraph, let indent):
            guard let text = bounds(paragraph) else { return none }
            // The card around the text with its insets (the paragraph's margins make the room).
            let inset = Self.codeVerticalInset
            return ActionUIWinUIRect(x: indent, y: text.y - inset, width: max(0, width - indent), height: text.height + 2 * inset)
        case .quoteBar(let paragraph, let x):
            guard let text = bounds(paragraph) else { return none }
            return ActionUIWinUIRect(x: x, y: text.y, width: Self.quoteBarWidth, height: text.height)
        case .inlineCode(let paragraph, let inline, let part):
            let rects = lines(of: RichTextInlineKey(paragraph: paragraph, inline: inline))
            let count = rects.count
            let lines: ArraySlice<ActionUIWinUIRect>
            switch part {
            case .first: lines = rects.prefix(1)
            case .middle: lines = count > 2 ? rects[1..<(count - 1)] : []
            case .last: lines = count > 1 ? rects.suffix(1) : []
            }
            guard !lines.isEmpty else { return none }
            let left = lines.map(\.x).min() ?? 0
            let right = lines.map { $0.x + $0.width }.max() ?? 0
            let top = lines.map(\.y).min() ?? 0
            let bottom = lines.map { $0.y + $0.height }.max() ?? 0
            let inset = Self.inlineCodeInset
            return ActionUIWinUIRect(x: left - inset, y: top, width: max(0, right - left + 2 * inset), height: max(0, bottom - top))
        case .rule(let paragraph, let indent):
            guard let line = bounds(paragraph) else { return none }
            return ActionUIWinUIRect(x: indent, y: line.y + line.height / 2, width: max(0, width - indent), height: 1)
        case .tableHeader(let table, let row), .tableColumnLine(let table, let row, _), .tableRowLine(let table, let row, _):
            guard table < tables.count, row < tables[table].rows.count, let left = tables[table].edges.first,
                  let right = tables[table].edges.last, let line = bounds(tables[table].rows[row].paragraph) else {
                return none
            }
            // One-point lines on whole points, as the GTK renderer draws them.
            switch decoration {
            case .tableColumnLine(_, _, let edge):
                let edges = tables[table].edges
                guard edge < edges.count else { return none }
                return ActionUIWinUIRect(x: edges[edge].rounded(), y: line.y, width: 1, height: line.height)
            case .tableRowLine(_, _, let below):
                let y = (below ? line.y + line.height : line.y).rounded()
                return ActionUIWinUIRect(x: left.rounded(), y: y, width: right.rounded() - left.rounded() + 1, height: 1)
            default:
                return ActionUIWinUIRect(x: left, y: line.y, width: right - left, height: line.height)
            }
        }
    }
}

/// The panel callbacks' context: the view, not kept alive by it (what shows the view keeps it).
private let measureRichText: ActionUIWinUIMeasureCallback = { context, _, available in
    let weak = context.map { Unmanaged<WeakRichTextView>.fromOpaque($0).takeUnretainedValue() }
    return MainActor.assumeIsolated {
        guard let size = weak?.view?.measure(available) else { return ActionUIWinUISize(width: 0, height: 0) }
        // WinUI gets no more than it offered.
        return ActionUIWinUISize(width: min(size.width, available.width), height: min(size.height, available.height))
    }
}

private let arrangeRichText: ActionUIWinUIArrangeCallback = { context, _, finalSize in
    let weak = context.map { Unmanaged<WeakRichTextView>.fromOpaque($0).takeUnretainedValue() }
    MainActor.assumeIsolated {
        weak?.view?.arrange(finalSize)
    }
}

/// Walks the model into the block's paragraphs and runs.
@MainActor
struct RichTextWinUIBuilder {
    let block: OpaquePointer
    let theme: RichTextTheme
    let baseSize: Double
    /// What opens the links.
    weak var view: RichTextWinUIView?
    /// Whether links are drawn as plain text in the link color (RichTextWinUIView.setInert).
    let linksOff: Bool
    /// The first shim failure, logged once after the walk.
    private(set) var failure: String?
    /// The shapes to draw behind the text, by paragraph index.
    private(set) var decorations: [RichTextDecoration] = []
    /// The tables, in the order of their decorations' table indices.
    private(set) var tables: [RichTextWinUITable] = []
    /// The images, in the order of the text.
    private(set) var images: [RichTextWinUIImageSlot] = []
    /// The paragraphs added so far: the next one's index.
    private var paragraphCount = 0
    /// The room a code card needs above the first paragraph and below the last one.
    var edges: (top: Double, bottom: Double) {
        func room(_ index: Int) -> Double {
            let isCode = decorations.contains { if case .codeCard(index, _) = $0 { true } else { false } }
            return isCode ? RichTextWinUIView.codeVerticalInset : 0
        }
        return (room(0), room(paragraphCount - 1))
    }
    /// Where the bar of the innermost quote being walked stands; nil outside quotes.
    private var quoteBarX: Double?
    /// Whether the block's theme is dark (the syntax colors' lighter shades): read once per build.
    private lazy var dark: Bool = actionUIWinUIElementIsDark(block)

    init(block: OpaquePointer, theme: RichTextTheme, baseSize: Double, view: RichTextWinUIView?, linksOff: Bool) {
        self.block = block
        self.theme = theme
        self.baseSize = baseSize
        self.view = view
        self.linksOff = linksOff
    }

    private var indentStep: Double { Double(theme.indentStep) }
    private var blockSpacing: Double { Double(theme.blockSpacing) }
    private var listSpacing: Double { Double(theme.listSpacing) }

    mutating func append(_ blocks: [RichTextBlock], indent: Double, secondary: Bool) {
        for block in blocks {
            append(block, indent: indent, secondary: secondary)
        }
    }

    mutating func append(_ block: RichTextBlock, indent: Double, secondary: Bool) {
        switch block {
        case .heading(let level, let inlines):
            let scale = RichTextWinUIView.headingScale[min(max(level, 1), RichTextWinUIView.headingScale.count) - 1]
            paragraph(indent: indent, spaceBefore: blockSpacing * 0.6, spaceAfter: blockSpacing * 0.5)
            append(inlines, style: boldRun, size: baseSize * scale, secondary: secondary)
        case .paragraph(let inlines):
            paragraph(indent: indent, spaceAfter: blockSpacing)
            append(inlines, style: 0, size: 0, secondary: secondary)
        case .codeBlock(let language, let code):
            // In a card: the paragraph's margins leave its insets free.
            let inset = RichTextWinUIView.codeInset
            let vertical = RichTextWinUIView.codeVerticalInset
            decorations.append(.codeCard(paragraph: paragraphCount, indent: indent))
            paragraph(indent: indent + inset, rightIndent: inset, spaceBefore: vertical, spaceAfter: blockSpacing + vertical)
            appendCode(code, language: language, secondary: secondary)
        case .blockQuote(let inner):
            // A bar beside each of its paragraphs, left of the quoted text; a nested quote's paragraphs get only its bar.
            let outer = quoteBarX
            quoteBarX = indent + indentStep - RichTextWinUIView.quoteBarGap
            append(inner, indent: indent + indentStep, secondary: true)
            quoteBarX = outer
        case .list(let ordered, let start, _, let items):
            for (index, item) in items.enumerated() {
                let marker = ordered ? "\(start + index)." : "\u{2022}"
                appendItem(item, marker: marker, indent: indent, secondary: secondary)
            }
        case .thematicBreak:
            // A line through an empty line (a no-break space gives it the text's height, and copies as a space).
            decorations.append(.rule(paragraph: paragraphCount, indent: indent))
            paragraph(indent: indent, spaceBefore: blockSpacing * 0.5, spaceAfter: blockSpacing)
            run("\u{00A0}", style: 0, size: 0, secondary: true)
        case .table(let headers, let alignments, let rows):
            appendTable(headers: headers, alignments: alignments, rows: rows, indent: indent, secondary: secondary)
        }
    }

    /// A table: a paragraph per row (the header row bold), each cell after a spacer that places it at its column once
    /// the text is laid out (RichTextWinUIView.placeTables), a small space between cells for a copy; the
    /// header's fill, the lines at the column edges and between the rows behind it.
    private mutating func appendTable(headers: [[RichTextInline]], alignments: [RichTextColumnAlignment],
                                      rows: [[[RichTextInline]]], indent: Double, secondary: Bool) {
        let columns = max(headers.count, rows.map(\.count).max() ?? 0)
        guard columns > 0 else { return }
        let tableIndex = tables.count
        var table = RichTextWinUITable(indent: indent, padding: Double(theme.cellPadding), alignments: alignments)
        let allRows = [headers] + rows
        for (rowIndex, cells) in allRows.enumerated() {
            let isLast = rowIndex == allRows.count - 1
            var row = RichTextWinUITable.Row(paragraph: paragraphCount)
            paragraph(indent: indent, spaceAfter: isLast ? blockSpacing : 0)
            if rowIndex == 0 {
                decorations.append(.tableHeader(table: tableIndex, row: rowIndex))
            }
            for column in 0..<columns {
                var separator: Int?
                if column > 0 {
                    // A space apart in a copy, a point's size. Not a tab: its width depends on where it starts, so a
                    // resized spacer before it would move the cells after it by more than the spacer changed.
                    run(" ", style: 0, size: 1, secondary: secondary)
                    separator = Int(actionUIWinUIRichTextBlockLastInlineIndex(block))
                }
                check(actionUIWinUIRichTextBlockAddSpacer(block, 0), "a table cell's place")
                let spacer = Int(actionUIWinUIRichTextBlockLastInlineIndex(block))
                append(column < cells.count ? cells[column] : [], style: rowIndex == 0 ? boldRun : 0, size: 0,
                       secondary: secondary)
                let last = Int(actionUIWinUIRichTextBlockLastInlineIndex(block))
                row.cells.append(.init(separator: separator, spacer: spacer, content: last > spacer ? (spacer + 1)...last : nil))
            }
            for edge in 0...columns {
                decorations.append(.tableColumnLine(table: tableIndex, row: rowIndex, edge: edge))
            }
            if rowIndex == 0 {
                decorations.append(.tableRowLine(table: tableIndex, row: rowIndex, below: false))
            }
            decorations.append(.tableRowLine(table: tableIndex, row: rowIndex, below: true))
            table.rows.append(row)
        }
        tables.append(table)
    }

    /// Fenced code, line by line in the monospaced face, its comments, strings, numbers and keywords in the syntax
    /// colors when the theme highlights (RichText's tokenizer, as on Apple and Linux; no language: not highlighted).
    private mutating func appendCode(_ code: String, language: String?, secondary: Bool) {
        let scalars = Array(code.unicodeScalars)
        var end = scalars.count
        if end > 0, scalars[end - 1] == "\n" {
            end -= 1
        }
        // Each scalar's token type, where a token covers it.
        var types = [RichTextSyntaxHighlighter.TokenType?](repeating: nil, count: end)
        if theme.syntaxHighlighting {
            for token in RichTextSyntaxHighlighter.tokenize(code, profile: .profile(for: language)) {
                for index in token.scalarRange where index < end {
                    types[index] = token.type
                }
            }
        }
        let size = baseSize * RichTextWinUIView.codeScale
        var segment = String.UnicodeScalarView()
        var segmentType: RichTextSyntaxHighlighter.TokenType?
        for index in 0..<end {
            let scalar = scalars[index]
            if scalar == "\n" || types[index] != segmentType {
                codeRun(String(segment), type: segmentType, size: size, secondary: secondary)
                segment = String.UnicodeScalarView()
                segmentType = types[index]
            }
            if scalar == "\n" {
                check(actionUIWinUIRichTextBlockAddLineBreak(block), "a line break")
            } else {
                segment.append(scalar)
            }
        }
        codeRun(String(segment), type: segmentType, size: size, secondary: secondary)
    }

    /// A run of code in the syntax color of `type` (none: the text color).
    private mutating func codeRun(_ text: String, type: RichTextSyntaxHighlighter.TokenType?, size: Double, secondary: Bool) {
        guard !text.isEmpty else { return }
        guard let type else {
            run(text, style: monospaceRun, size: size, secondary: secondary)
            return
        }
        var color = RichTextWinUISyntaxColors.color(type, dark: dark)
        check(actionUIWinUIRichTextBlockAddRun(block, text, monospaceRun, size, &color, nil), "a run")
    }

    /// A list item: its first paragraph after the marker on a hanging line, the rest of its blocks one step in.
    private mutating func appendItem(_ item: [RichTextBlock], marker: String, indent: Double, secondary: Bool) {
        let inner = indent + indentStep
        var rest = item[...]
        if case .paragraph(let inlines)? = rest.first {
            rest = rest.dropFirst()
            paragraph(indent: inner, firstLineIndent: -indentStep, spaceAfter: listSpacing)
            run(marker + " ", style: 0, size: 0, secondary: secondary)
            append(inlines, style: 0, size: 0, secondary: secondary)
        } else {
            paragraph(indent: inner, firstLineIndent: -indentStep, spaceAfter: listSpacing)
            run(marker, style: 0, size: 0, secondary: secondary)
        }
        append(Array(rest), indent: inner, secondary: secondary)
    }

    mutating func append(_ inlines: [RichTextInline], style: UInt32, size: Double, secondary: Bool) {
        for inline in inlines {
            switch inline {
            case .text(let text):
                run(text, style: style, size: size, secondary: secondary)
            case .emphasis(let children):
                append(children, style: style | italicRun, size: size, secondary: secondary)
            case .strong(let children):
                append(children, style: style | boldRun, size: size, secondary: secondary)
            case .strikethrough(let children):
                append(children, style: style | strikethroughRun, size: size, secondary: secondary)
            case .code(let text):
                // The body's monospaced size wherever it is, as on Apple platforms and Linux; not bold in a heading.
                run(text, style: (style & ~boldRun) | monospaceRun,
                    size: 0, secondary: secondary)
                // On a light fill, as on Apple and Linux: shapes behind its first line, the lines between and its last.
                let inline = Int(actionUIWinUIRichTextBlockLastInlineIndex(block))
                if inline >= 0, paragraphCount > 0 {
                    for part in [InlineCodePart.first, .middle, .last] {
                        decorations.append(.inlineCode(paragraph: paragraphCount - 1, inline: inline, part: part))
                    }
                }
            case .link(let text, let url):
                link(text.plainText, url: url, style: style, size: size)
            case .image(let alt, let url):
                // A picture at its place in the text, loaded as setRemoteImages allows (RichTextWinUIImages.swift);
                // the alt text in brackets only if it cannot be placed.
                if let image = RichTextWinUIImageSlot(alt: alt, url: URL(string: url)),
                   actionUIWinUIRichTextBlockAddInlineElement(block, image.panel.pointer) {
                    images.append(image)
                } else {
                    run("[" + (alt.isEmpty ? "image" : alt) + "]", style: style | italicRun, size: size,
                        secondary: true)
                }
            case .lineBreak:
                check(actionUIWinUIRichTextBlockAddLineBreak(block), "a line break")
            }
        }
    }

    private mutating func paragraph(indent: Double, rightIndent: Double = 0, firstLineIndent: Double = 0,
                                    spaceBefore: Double = 0, spaceAfter: Double) {
        check(actionUIWinUIRichTextBlockAddParagraph(block, indent, rightIndent, firstLineIndent, spaceBefore, spaceAfter),
              "a paragraph")
        if let quoteBarX {
            decorations.append(.quoteBar(paragraph: paragraphCount, x: quoteBarX))
        }
        paragraphCount += 1
    }

    private mutating func run(_ text: String, style: UInt32, size: Double, secondary: Bool) {
        check(actionUIWinUIRichTextBlockAddRun(block, text, style, size, nil, secondary ? RichTextWinUIView.secondaryBrush : nil),
              "a run")
    }

    /// A link that opens `url` when RichText's policy takes its scheme (http, https, mailto, tel), through
    /// the view's openLink; any other link is plain text, as on Apple and Linux. While
    /// links are off, it is plain text drawn as a link: the link color, underlined.
    private mutating func link(_ text: String, url: String, style: UInt32, size: Double) {
        guard let allowed = RichTextURLPolicy.allowedLink(url) else {
            run(text, style: style, size: size, secondary: false)
            return
        }
        if linksOff {
            let underline = UInt32(truncatingIfNeeded: ActionUIWinUIRunUnderline.rawValue)
            check(actionUIWinUIRichTextBlockAddRun(block, text, style | underline, size, nil, RichTextWinUIView.linkBrush),
                  "a link's text")
            return
        }
        let context = Unmanaged.passRetained(RichTextLinkTarget(url: allowed.absoluteString, view: view)).toOpaque()
        check(actionUIWinUIRichTextBlockAddLink(block, text, style, size, openRichTextLink, context, releaseRichTextLink),
              "a link")
    }

    private mutating func check(_ added: Bool, _ what: String) {
        if !added, failure == nil {
            failure = "adding \(what) failed: \(lastShimError())"
        }
    }
}

/// The syntax colors: the macOS 27 and iOS 27 system purple, red, blue and green (the same on both), in their light and
/// dark shades, so code reads the same as on Apple, Android, Linux and the web.
enum RichTextWinUISyntaxColors {
    static func color(_ type: RichTextSyntaxHighlighter.TokenType, dark: Bool) -> ActionUIWinUIColor {
        switch type {
        case .keyword: return rgb(dark ? 0xDB34F2 : 0xCB30E0)
        case .string: return rgb(dark ? 0xFF4245 : 0xFF383C)
        case .number: return rgb(dark ? 0x0091FF : 0x0088FF)
        case .comment: return rgb(dark ? 0x30D158 : 0x34C759)
        }
    }

    private static func rgb(_ hex: UInt32) -> ActionUIWinUIColor {
        ActionUIWinUIColor(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                           blue: Double(hex & 0xFF) / 255, alpha: 1)
    }
}

/// A link's context: the address and its view, which it does not keep alive.
@MainActor
private final class RichTextLinkTarget {
    let url: String
    weak var view: RichTextWinUIView?

    init(url: String, view: RichTextWinUIView?) {
        self.url = url
        self.view = view
    }
}

private let openRichTextLink: ActionUIWinUICallback = { context in
    let target = context.map { Unmanaged<RichTextLinkTarget>.fromOpaque($0).takeUnretainedValue() }
    MainActor.assumeIsolated {
        guard let target else { return }
        target.view?.openLink?(target.url)
    }
}

private let releaseRichTextLink: ActionUIWinUICallback = { context in
    guard let context else { return }
    Unmanaged<RichTextLinkTarget>.fromOpaque(context).release()
}

/// The theme and layout callbacks' context: the view, not kept alive by it.
@MainActor
private final class WeakRichTextView {
    weak var view: RichTextWinUIView?

    init(_ view: RichTextWinUIView? = nil) {
        self.view = view
    }
}

private let richTextThemeChanged: ActionUIWinUICallback = { context in
    let weak = context.map { Unmanaged<WeakRichTextView>.fromOpaque($0).takeUnretainedValue() }
    MainActor.assumeIsolated {
        weak?.view?.themeChanged()
    }
}

private let richTextKey: ActionUIWinUIKeyEventCallback = { context, event in
    guard let context, let event else { return false }
    let weak = Unmanaged<WeakRichTextView>.fromOpaque(context).takeUnretainedValue()
    // The plain fields, not the event (it holds a pointer to its text, valid during the call only).
    let down = event.pointee.type == ActionUIWinUIKeyDown
    let virtualKey = event.pointee.virtualKey
    let modifiers = event.pointee.modifiers
    return MainActor.assumeIsolated {
        weak.view?.keyPressed(down: down, virtualKey: virtualKey, modifiers: modifiers) ?? false
    }
}

private let releaseWeakRichTextView: ActionUIWinUICallback = { context in
    guard let context else { return }
    Unmanaged<WeakRichTextView>.fromOpaque(context).release()
}

#endif
