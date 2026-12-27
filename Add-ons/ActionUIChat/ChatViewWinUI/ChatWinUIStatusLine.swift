// Add-ons/ActionUIChat/ChatViewWinUI/ChatWinUIStatusLine.swift
/*
 The line under the composer: the options of the session, such as the model and the mode, how much of the context is used and
 what it cost, and whether the agent knows the conversation shown.
*/

#if os(Windows)

import CWinUI
import WinUISupport
@_spi(ChatViewHost) import ChatView

@MainActor
final class ChatWinUIStatusLine {
    /// What it shows of the store.
    struct State: Equatable {
        var options: [SessionConfigOption] = []
        var usage: UsageInfo?
        /// None without a session.
        var context: ChatContextState?

        init() {}

        @MainActor
        init(_ store: ChatStore, _ configuration: ChatConfiguration) {
            options = store.configOptions
            usage = store.usage
            context = !configuration.readOnly && store.isConfigured ? store.contextState : nil
        }

        var isEmpty: Bool {
            options.isEmpty && usage == nil && (context ?? .synced) == .synced
        }
    }

    let object: ShimObject
    private(set) var options: [ChatWinUISessionOption] = []
    let usageLabel: ShimObject
    let contextLabel: ShimObject

    /// Gets the id of an option and the value the user has chosen for it.
    var onChoose: @MainActor (String, String) -> Void = { _, _ in }
    /// Takes the keyboard from an option that goes.
    var parkFocus: @MainActor () -> Void = {}

    private var state = State()
    private let flow: ChatWinUIFlow
    private let context: ChatWinUIContext

    init(context: ChatWinUIContext) throws(ChatWinUIFailure) {
        self.context = context
        usageLabel = try ChatWinUIStyle.oneLine("")
        contextLabel = try ChatWinUIStyle.oneLine("")
        flow = try ChatWinUIFlow(spacing: 12)
        let column = try ChatWinUIColumn(padding: ChatWinUIStyle.padding, top: 0)
        column.append(flow.object)
        object = column.object
        _ = actionUIWinUIElementSetCollapsed(object.pointer, true)
    }

    func show(_ new: State) {
        guard new != state else {
            return
        }
        let old = state
        state = new
        _ = actionUIWinUITextBlockSetText(usageLabel.pointer, new.usage.map(ChatStatusText.usage) ?? "")
        if let shown = new.context {
            _ = actionUIWinUITextBlockSetText(contextLabel.pointer, ChatStatusText.context(shown))
            _ = actionUIWinUIElementSetToolTip(contextLabel.pointer, ChatStatusText.contextHelp(shown))
            _ = actionUIWinUIElementSetAccessibilityHint(contextLabel.pointer, ChatStatusText.contextHelp(shown))
        }
        if new.options != old.options || (new.usage == nil) != (old.usage == nil) || (new.context == nil) != (old.context == nil) {
            showParts()
        }
        _ = actionUIWinUIElementSetCollapsed(object.pointer, new.isEmpty)
    }

    /// An option that is there still keeps its control, and with it the keyboard and its open menu.
    private func showParts() {
        var left = options
        var now: [ChatWinUISessionOption] = []
        do throws(ChatWinUIFailure) {
            for option in state.options {
                let index = left.firstIndex { $0.id == option.id && $0.isMenu == ChatWinUISessionOption.isMenu(option) }
                let control: ChatWinUISessionOption
                if let index {
                    control = left.remove(at: index)
                } else {
                    control = try ChatWinUISessionOption(option)
                }
                control.onChoose = { [weak self] in self?.onChoose($0, $1) }
                control.show(option)
                now.append(control)
            }
        } catch {
            context.log("Chat: \(error)", .error)
        }
        if left.contains(where: { actionUIWinUIElementContainsFocus($0.object.pointer) }) {
            parkFocus()
        }
        options = now
        let ends = (state.usage == nil ? [] : [usageLabel]) + (state.context == nil ? [] : [contextLabel])
        flow.show(now.map(\.object) + ends, atEnd: ends.count)
    }
}

/// An option of the session with its choices in a menu, or as a text where there is no other. What it shows is what the agent
/// has confirmed, so a choice that the agent refuses is not shown as made.
@MainActor
final class ChatWinUISessionOption {
    let id: String
    let object: ShimObject
    let isMenu: Bool
    var onChoose: @MainActor (String, String) -> Void = { _, _ in }

    private let label: ShimObject
    private let menu: ShimObject?
    private(set) var items: [(value: String, object: ShimObject)] = []
    private var shown: SessionConfigOption?

    static func isMenu(_ option: SessionConfigOption) -> Bool {
        option.options.count > 1
    }

    init(_ option: SessionConfigOption) throws(ChatWinUIFailure) {
        id = option.id
        isMenu = Self.isMenu(option)
        label = try ChatWinUIStyle.oneLine("")
        guard isMenu else {
            (object, menu) = (label, nil)
            return
        }
        object = try made(actionUIWinUIMenuButtonCreate(), "a menu's button")
        menu = try made(actionUIWinUIMenuButtonCopyMenu(object.pointer), "a menu")
        _ = actionUIWinUIButtonSetContent(object.pointer, label.pointer)
        _ = actionUIWinUIControlSetBox(object.pointer, 24, 8, 2, 8, 2)
        _ = actionUIWinUIElementSetFocusOnClick(object.pointer, false)
    }

    func show(_ new: SessionConfigOption) {
        let old = shown
        shown = new
        let text = ChatWinUIStyle.line(ChatStatusText.option(new))
        _ = actionUIWinUITextBlockSetText(label.pointer, text)
        // It is cut where there is no room.
        _ = actionUIWinUIElementSetToolTip(object.pointer, text)
        _ = actionUIWinUIElementSetAccessibleName(object.pointer, text)
        guard let menu else {
            return
        }
        if new.options != old?.options {
            // Another choice must not come under the pointer in an open menu.
            _ = actionUIWinUIFlyoutHide(menu.pointer)
            _ = actionUIWinUIMenuClear(menu.pointer)
            items = []
            for choice in new.options {
                let title = ChatWinUIStyle.line(choice.name)
                guard let item = ShimObject(adopting: actionUIWinUIMenuAppend(menu.pointer, ActionUIWinUIMenuItemToggle, title, true,
                                                                              false, nil)) else {
                    continue
                }
                item.on(actionUIWinUIMenuItemOnClick) { [weak self] in self?.chosen(choice.value) }
                items.append((choice.value, item))
            }
        }
        mark()
    }

    private func chosen(_ value: String) {
        // WinUI has marked it already.
        mark()
        if value != shown?.currentValue {
            onChoose(id, value)
        }
    }

    private func mark() {
        for item in items {
            _ = actionUIWinUIMenuItemSetChecked(item.object.pointer, item.value == shown?.currentValue)
        }
    }
}

#endif
