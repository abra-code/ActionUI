// Add-ons/ActionUIChat/ChatViewWinUI/ChatWinUIPermissionCard.swift
/*
 The question of an agent that waits for a permission, between the transcript and the composer: the oldest request, with a
 button for each option the agent offers.

 The card is made not to be answered by accident, or without knowing what it is about:
   - It says so when what would be allowed is not all to be seen: cut, folded, scrolled away, or not there at all.
   - The options do nothing in the first moment, nor when the call has just changed, nor while another window has the
     keyboard or the card is hidden and just after. One that is pressed in that time does nothing when it is let go either.
     A double click would allow the next request too, and one meant for something else would land on a card that has just
     come in under the pointer.
   - The keyboard never comes to an option by itself: the card of the next request is another one.
*/

#if os(Windows)

import CWinUI
import Dispatch
import WinUISupport
@_spi(ChatViewHost) import ChatView

@MainActor
final class ChatWinUIPermissionCard {
    /// What the user is asked about. Output that streams is no part of it.
    struct Asked: Equatable {
        let request: PermissionRequest
        let title, contentText, rawInput: String?
        let kind: ToolCallModel.Kind?
        let diff: ToolCallDiff?

        init(_ request: PermissionRequest, _ call: ToolCallModel?) {
            self.request = request
            title = call?.title
            contentText = call.map(ToolDetailText.body)
            rawInput = call?.rawInput
            kind = call?.kind
            diff = call?.diff
        }
    }

    let object: ShimObject
    private(set) var asked: Asked
    private(set) var options: [ShimObject] = []
    let noticeLabel: ShimObject
    let showButton: ShimObject
    let question: ChatWinUIBoundedHeight
    let choices: ChatWinUIBoundedHeight
    private let notice: ShimObject
    private let title: ShimObject
    private let flow: ChatWinUIFlow
    private let context: ChatWinUIContext

    /// Told when a part of the card is cut or no longer is.
    var onChange: @MainActor () -> Void = {}
    var onShow: @MainActor () -> Void = {}
    /// Gets the id of the option, none for "Dismiss", and what was asked when it was on screen.
    var onAnswer: @MainActor (String?, Asked) -> Void = { _, _ in }
    /// Takes the keyboard from the card.
    var parkFocus: @MainActor () -> Void = {}

    /// How long the options do nothing, in milliseconds.
    static let settling = 600
    private(set) var isSettled = false
    /// Tells a wait from one that began later.
    private var wait = 0
    private var wasReady = false
    private var windowWatch: UInt64 = 0

    /// Whether the window of an object has the keyboard. The checks, whose windows never have it, say that it has.
    static var isWindowActive: @MainActor (ShimObject) -> Bool = {
        actionUIWinUIElementIsWindowActive($0.pointer) && actionUIWinUIElementIsHostVisible($0.pointer)
    }

    /// Whether an option is held down. The checks have no pointer to press one.
    static var isPressed: @MainActor (ShimObject) -> Bool = { actionUIWinUIButtonIsPressed($0.pointer) }

    /// Somebody can see the card, and its window has the keyboard.
    private var isReady: Bool {
        actionUIWinUIElementIsShown(object.pointer) && Self.isWindowActive(object)
    }

    init(_ asked: Asked, context: ChatWinUIContext) throws(ChatWinUIFailure) {
        self.asked = asked
        self.context = context
        title = try ChatWinUIStyle.caption("", brush: ChatWinUIStyle.primary)
        _ = actionUIWinUIElementSetFont(title.pointer, nil, 14, 600)
        let icon = ChatWinUIStyle.symbol("lock.shield", size: 16)
        let line = try ChatWinUILine.make(icon.map { [$0] } ?? [], title)
        question = try ChatWinUIBoundedHeight(line, name: "Question")

        noticeLabel = try ChatWinUIStyle.caption("")
        showButton = try made(actionUIWinUIButtonCreate(), "a button")
        _ = actionUIWinUIButtonSetTitle(showButton.pointer, "Show")
        _ = actionUIWinUIElementSetFocusOnClick(showButton.pointer, false)
        notice = try ChatWinUILine.make([], noticeLabel, trail: showButton, spacing: 8)

        flow = try ChatWinUIFlow(spacing: 8)
        choices = try ChatWinUIBoundedHeight(flow.object, name: "Options")

        let column = try ChatWinUIColumn(spacing: 8, padding: ChatWinUIStyle.padding)
        for part in [question.object, notice, choices.object] {
            column.append(part)
        }
        object = try made(actionUIWinUIRoundedBoxCreate(column.object.pointer), "the permission card")
        _ = actionUIWinUIRoundedBoxSetCornerRadius(object.pointer, 0)
        ChatWinUIStyle.paint(object, tint: "secondary", opacity: 0.08)
        _ = actionUIWinUIElementSetAccessibleName(object.pointer, "Permission")

        for part in [question, choices] {
            part.onChange = { [weak self] in self?.onChange() }
        }
        showButton.on(actionUIWinUIButtonOnClick) { [weak self] in self?.onShow() }
        object.on(actionUIWinUIElementOnLoaded) { [weak self] in self?.cameIn() }
        object.on(actionUIWinUIElementOnUnloaded) { [weak self] in self?.wentOut() }
        // A host can hide the chat with what it is in. Only the layout tells.
        object.on(actionUIWinUIElementOnLayoutUpdated) { [weak self] in self?.readinessChanged() }
        try fill()
    }

    isolated deinit {
        stopWatching()
    }

    // MARK: - What it shows

    /// Takes what is asked now, for the same request. A change starts the wait anew.
    func update(_ new: Asked) {
        guard new != asked else {
            return
        }
        let hasOtherRequest = new.request != asked.request
        asked = new
        settle()
        if hasOtherRequest {
            do throws(ChatWinUIFailure) {
                try fill()
            } catch {
                context.log("Chat: \(error)", .error)
            }
        }
    }

    private struct Choice {
        let id: String?
        let name, effect: String
        let allows: Bool
    }

    private func fill() throws(ChatWinUIFailure) {
        let request = asked.request
        _ = actionUIWinUITextBlockSetText(title.pointer, ChatVisibleText.visible(request.title))
        var choices = zip(request.options, ChatPermissionText.labels(of: request.options)).map { option, name in
            Choice(id: option.id, name: name, effect: option.kind.effect, allows: option.kind.allows)
        }
        if choices.isEmpty {
            // The agent waits all the same.
            choices = [Choice(id: nil, name: "Dismiss", effect: "Gives no answer", allows: false)]
        }
        keepFocus()
        var made: [ShimObject] = []
        for choice in choices {
            made.append(try makeButton(choice))
        }
        options = made
        flow.show(made)
    }

    private func makeButton(_ choice: Choice) throws(ChatWinUIFailure) -> ShimObject {
        let button = try made(actionUIWinUIButtonCreate(), "a button")
        if choice.allows {
            _ = actionUIWinUIButtonSetStyle(button.pointer, ActionUIWinUIButtonStyleAccent)
        }
        // A text that wraps, in the button's own color.
        let label = try made(actionUIWinUITextBlockCreate(), "a text")
        _ = actionUIWinUITextBlockSetWraps(label.pointer, true)
        _ = actionUIWinUITextBlockSetText(label.pointer, choice.name)
        _ = actionUIWinUIButtonSetContent(button.pointer, label.pointer)
        _ = actionUIWinUIElementSetAccessibleName(button.pointer, choice.name)
        _ = actionUIWinUIElementSetAccessibilityHint(button.pointer, choice.effect)
        _ = actionUIWinUIElementSetToolTip(button.pointer, choice.effect)
        _ = actionUIWinUIElementSetFocusOnClick(button.pointer, false)
        button.on(actionUIWinUIButtonOnClick) { [weak self] in
            if let self, isSettled, isReady {
                onAnswer(choice.id, asked)
            }
        }
        return button
    }

    /// Gives the keyboard away, before the card or a part of it goes.
    func keepFocus() {
        if actionUIWinUIElementContainsFocus(object.pointer) {
            parkFocus()
        }
    }

    /// The limit has been set once the card was laid out.
    private var hasLimit = false

    /// `limit` is the height the question and the options may take, each.
    func show(_ call: ChatPermissionText.Call?, limit: Double) {
        // In a view as high as its content the notice makes the view higher, and with it the limit. That must not take the
        // notice away. Until the card has been laid out the limit is taken as it is: the view may have had no height yet.
        if !hasLimit || limit < question.limit || limit >= question.limit + 40 {
            question.limit = limit
            choices.limit = limit
        }
        hasLimit = actionUIWinUIElementLayoutFrame(object.pointer).height > 0
        let text = ChatPermissionText.notice(isQuestionCut: question.isCut, areOptionsCut: choices.isCut, call: call)
        _ = actionUIWinUITextBlockSetText(noticeLabel.pointer, text)
        _ = actionUIWinUIElementSetCollapsed(notice.pointer, text.isEmpty)
        if call?.canBeShown != true, actionUIWinUIElementHasFocus(showButton.pointer) {
            keepFocus()
        }
        _ = actionUIWinUIElementSetCollapsed(showButton.pointer, call?.canBeShown != true)
    }

    // MARK: - The wait

    private func cameIn() {
        _ = actionUIWinUIElementAnnounce(object.pointer, ChatVisibleText.visible(asked.request.title))
        watch()
    }

    /// WinUI tells of a removal after it. A card that moves in the window is in it again by then, its Loaded before or after.
    private func wentOut() {
        if actionUIWinUIElementIsInWindow(object.pointer) {
            watch()
        } else {
            stopWatching()
        }
    }

    /// Watches the window the card is in now, and begins the wait.
    private func watch() {
        stopWatching()
        windowWatch = object.watchWindow { [weak self] in self?.readinessChanged() }
        if windowWatch == 0 {
            context.log("Chat: the window of a permission request is not watched: \(lastShimError())", .error)
        }
        wasReady = isReady
        settle()
    }

    private func readinessChanged() {
        let isReady = isReady
        if isReady != wasReady {
            wasReady = isReady
            settle()
        }
    }

    private func stopWatching() {
        if windowWatch != 0 {
            actionUIWinUIXamlRootChangedRemove(windowWatch)
            windowWatch = 0
        }
        // Out of the window nobody can answer.
        wait += 1
        isSettled = false
    }

    /// Begins the wait, or only ends it where nobody can see the card or another window has the keyboard.
    private func settle() {
        wait += 1
        isSettled = false
        guard isReady else {
            return
        }
        let wait = wait
        // The first step comes when the program has time for it: a busy one draws the card later.
        onNextTurn { [weak self] in self?.waitOn(wait) }
    }

    private func waitOn(_ wait: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(Self.settling)) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.wait == wait else {
                    return
                }
                // An option that was pressed during the wait does nothing when it is let go of either.
                if self.options.contains(where: Self.isPressed) {
                    self.waitOn(wait)
                } else {
                    self.isSettled = true
                }
            }
        }
    }
}

/// As high as its content and no higher than `limit`: then the content scrolls.
@MainActor
final class ChatWinUIBoundedHeight {
    /// The scrolling.
    let scroll: ShimObject
    let object: ShimObject
    private let layout: Layout
    var isCut: Bool { layout.isCut }
    var onChange: @MainActor () -> Void = {} {
        didSet { layout.onChange = onChange }
    }

    var limit: Double {
        get { layout.limit }
        set {
            if newValue != layout.limit {
                layout.limit = newValue
                _ = actionUIWinUIElementInvalidateMeasure(object.pointer)
            }
        }
    }

    init(_ content: ShimObject, name: String) throws(ChatWinUIFailure) {
        scroll = try made(actionUIWinUIScrollViewerCreate(), "the scrolling")
        _ = actionUIWinUIScrollViewerSetAxes(scroll.pointer, false, true, true)
        _ = actionUIWinUIScrollViewerSetContent(scroll.pointer, content.pointer)
        _ = actionUIWinUIElementSetAccessibleName(scroll.pointer, name)
        layout = Layout(scroll)
        guard let panel = makePanel(layout) else {
            throw ChatWinUIFailure(description: "making a part of the card failed: \(lastShimError())")
        }
        _ = actionUIWinUIPanelInsertChild(panel.pointer, 0, scroll.pointer)
        object = panel
    }

    private final class Layout: WinUIPanelLayout {
        private let scroll: ShimObject
        var limit = 60.0
        private(set) var isCut = false
        var onChange: @MainActor () -> Void = {}

        init(_ scroll: ShimObject) {
            self.scroll = scroll
        }

        func measure(_ available: ActionUIWinUISize) -> ActionUIWinUISize {
            var size = actionUIWinUIElementMeasure(scroll.pointer, ActionUIWinUISize(width: available.width, height: .infinity))
            let cut = size.height > limit + 0.5
            if cut {
                size = actionUIWinUIElementMeasure(scroll.pointer, ActionUIWinUISize(width: available.width, height: limit))
            }
            if cut != isCut {
                isCut = cut
                // The keyboard can scroll it then. Not inside the layout, which this changes.
                onNextTurn { [weak self] in
                    guard let self else {
                        return
                    }
                    _ = actionUIWinUIElementSetFocusable(scroll.pointer, isCut)
                    onChange()
                }
            }
            return ActionUIWinUISize(width: size.width, height: min(size.height, limit))
        }

        func arrange(_ size: ActionUIWinUISize) {
            _ = actionUIWinUIElementArrange(scroll.pointer, ActionUIWinUIRect(x: 0, y: 0, width: size.width, height: size.height))
        }
    }
}

/// Parts side by side, in as many lines as they need. The last ones can be at the other end, when one line is enough.
@MainActor
final class ChatWinUIFlow {
    let object: ShimObject
    private let layout: Layout

    init(spacing: Double) throws(ChatWinUIFailure) {
        layout = Layout(spacing: spacing)
        guard let panel = makePanel(layout) else {
            throw ChatWinUIFailure(description: "making a line of buttons failed: \(lastShimError())")
        }
        object = panel
    }

    /// Shows these in place of those before. A part that stays is not taken out, so it keeps the keyboard and its open menu.
    func show(_ parts: [ShimObject], atEnd: Int = 0) {
        layout.atEnd = atEnd
        for index in layout.parts.indices.reversed() where !parts.contains(where: { $0 === layout.parts[index] }) {
            _ = actionUIWinUIPanelRemoveChild(object.pointer, Int32(index))
            layout.parts.remove(at: index)
        }
        for (index, part) in parts.enumerated() {
            if index < layout.parts.count, layout.parts[index] === part {
                continue
            }
            if let old = layout.parts.firstIndex(where: { $0 === part }) {
                _ = actionUIWinUIPanelRemoveChild(object.pointer, Int32(old))
                layout.parts.remove(at: old)
            }
            _ = actionUIWinUIPanelInsertChild(object.pointer, Int32(index), part.pointer)
            layout.parts.insert(part, at: index)
        }
        // The number at the other end can change alone.
        _ = actionUIWinUIElementInvalidateMeasure(object.pointer)
    }

    private final class Layout: WinUIPanelLayout {
        var parts: [ShimObject] = []
        /// How many of them are at the other end.
        var atEnd = 0
        private let spacing: Double
        private var sizes: [ActionUIWinUISize] = []

        init(spacing: Double) {
            self.spacing = spacing
        }

        func measure(_ available: ActionUIWinUISize) -> ActionUIWinUISize {
            let offered = ActionUIWinUISize(width: available.width, height: .infinity)
            sizes = parts.map { actionUIWinUIElementMeasure($0.pointer, offered) }
            let frames = frames(in: available.width)
            return ActionUIWinUISize(width: frames.map { $0.x + $0.width }.max() ?? 0, height: frames.map { $0.y + $0.height }.max() ?? 0)
        }

        func arrange(_ size: ActionUIWinUISize) {
            guard sizes.count == parts.count else { return }
            let frames = frames(in: size.width)
            // All in one line: what is left of it goes before the last ones.
            let rest = lines(in: size.width).count == 1 ? max(size.width - (frames.last.map { $0.x + $0.width } ?? 0), 0) : 0
            for (index, part) in parts.enumerated() {
                var frame = frames[index]
                frame.x += index >= parts.count - atEnd ? rest : 0
                _ = actionUIWinUIElementArrange(part.pointer, frame)
            }
        }

        /// The lines that the parts take, each with the numbers of its parts, and as high as its highest one.
        private func lines(in width: Double) -> [(parts: Range<Int>, height: Double)] {
            var lines: [(parts: Range<Int>, height: Double)] = []
            var x = 0.0
            for (index, size) in sizes.enumerated() {
                if let last = lines.last, x + size.width <= width + 0.5 {
                    lines[lines.count - 1] = (last.parts.lowerBound..<index + 1, max(last.height, size.height))
                } else {
                    lines.append((index..<index + 1, size.height))
                    x = 0
                }
                x += size.width + spacing
            }
            return lines
        }

        /// Each part in the middle of its line's height: a text and a button side by side have one middle.
        private func frames(in width: Double) -> [ActionUIWinUIRect] {
            var frames: [ActionUIWinUIRect] = []
            var y = 0.0
            for line in lines(in: width) {
                var x = 0.0
                for size in sizes[line.parts] {
                    let top = y + ((line.height - size.height) / 2).rounded(.down)
                    frames.append(ActionUIWinUIRect(x: x, y: top, width: size.width, height: size.height))
                    x += size.width + spacing
                }
                y += line.height + spacing
            }
            return frames
        }
    }
}

#endif
