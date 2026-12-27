// Add-ons/ActionUIChat/ChatViewWinUI/ChatWinUIBubble.swift
/*
 What somebody has sent in a chat between people: a bubble with a message, a picture or a file, what the user has sent at the
 trailing edge in the color of their role, and what others have sent at the leading one. The name is over the first of a
 run, the picture of the sender beside its last, and the time and the state of the delivery under it. A picture with no
 caption is without a bubble.
*/

#if os(Windows)

import AsyncImageCache
import CWinUI
import Dispatch
import FoundationEssentials
import RichText
import WinSDK
import WinUISupport
@_spi(ChatViewHost) import ChatView

@MainActor
final class ChatWinUIBubble {
    var object: ShimObject { column.object }
    /// All that somebody has sent is in it.
    let box: ShimObject
    /// The text of a message, or the caption of a picture or a file.
    private(set) var markdown: ChatWinUIMarkdown?
    let picture: ChatWinUIPicture?
    let file: ChatWinUIFileCard?
    private(set) var name: ShimObject?
    private(set) var avatar: ChatWinUIAvatar?
    private(set) var time: ShimObject?
    /// A text, or a button when the message has failed.
    private(set) var delivery: ShimObject?
    private(set) var deleted: ShimObject?

    /// Gets the id of a message or a file that is to be sent again.
    var onResend: @MainActor (String) -> Void = { _ in }
    /// Gets the id of a file whose transfer is to end.
    var onCancel: @MainActor (String) -> Void = { _ in }
    /// Takes the keyboard from a part that goes.
    var parkFocus: @MainActor () -> Void = {} {
        didSet {
            picture?.parkFocus = parkFocus
            file?.parkFocus = parkFocus
        }
    }

    private let look: ChatWinUIRowLook
    private let context: ChatWinUIContext
    private let isSelf: Bool
    private let role: ChatRole
    private let column: ChatWinUIColumn
    private let layout: Layout
    private let line: ShimObject
    /// The text is in it. None for a picture without a caption.
    private let texts: ChatWinUIColumn?
    /// The time and the state.
    private let under: ChatWinUIFlow
    private var id = ""
    private var shownStatus: MessageStatus?

    static let avatarSize = 28.0
    /// From the edge of the row to a bubble beside an avatar.
    static let gutter = avatarSize + 6
    /// What a bubble leaves free at the other side, however narrow the row is.
    static let otherSide = 46.0

    init(_ item: ChatItem, place: ChatWinUIPlace, look: ChatWinUIRowLook, context: ChatWinUIContext) throws(ChatWinUIFailure) {
        self.look = look
        self.context = context
        isSelf = place.isSelf
        role = Self.role(of: item)
        column = try ChatWinUIColumn(spacing: 2)
        under = try ChatWinUIFlow(spacing: 4)
        if case .image(let image) = item {
            picture = try ChatWinUIPicture(image.image, policy: look.pictures, context: context)
        } else {
            picture = nil
        }
        if case .file = item {
            file = try ChatWinUIFileCard(context: context)
        } else {
            file = nil
        }
        let hasRoom = !isSelf && look.showsAvatars
        if let picture, Self.caption(of: item) == nil {
            texts = nil
            box = picture.object
            layout = Layout(box, isSelf: isSelf, hasAvatarRoom: hasRoom, most: .infinity)
        } else {
            let inner = try ChatWinUIColumn(spacing: 4, padding: 10, top: 7, bottom: 8, minWidth: file == nil ? 0 : 180)
            texts = inner
            var content = inner
            if let picture {
                // From edge to edge, with the caption under it.
                picture.hasRoundCorners = false
                content = try ChatWinUIColumn()
                content.append(picture.object, .start)
                content.append(inner.object)
            }
            if let file {
                inner.append(file.object)
            }
            box = try made(actionUIWinUIRoundedBoxCreate(content.object.pointer), "a bubble")
            _ = actionUIWinUIRoundedBoxSetCornerRadius(box.pointer, ChatWinUIStyle.cornerRadius)
            if isSelf {
                // A message has the color of its own role, all else the color of the user's.
                var tint = ChatRole.local
                if case .message = item {
                    tint = role
                }
                ChatWinUIStyle.paint(box, tint: look.tints[tint] ?? "", opacity: 0.22)
            } else {
                ChatWinUIStyle.paint(box, tint: "primary", opacity: 0.08)
            }
            // A caption is no wider than a picture.
            layout = Layout(box, isSelf: isSelf, hasAvatarRoom: hasRoom, most: picture == nil ? .infinity : ChatWinUIPicture.maxWidth)
        }
        guard let line = makePanel(layout) else {
            throw ChatWinUIFailure(description: "making a bubble's place failed: \(lastShimError())")
        }
        self.line = line
        _ = actionUIWinUIPanelInsertChild(line.pointer, 0, box.pointer)
        column.append(line)
        column.append(under.object, isSelf ? .end(inset: 4) : .indented(indent + 4))
        file?.onRetry = { [weak self] in
            if let self {
                onResend(id)
            }
        }
        file?.onCancel = { [weak self] in
            if let self {
                onCancel(id)
            }
        }
        _ = update(item, place: place)
    }

    private static func caption(of item: ChatItem) -> String? {
        let caption: String? = switch item {
        case .image(let image): image.caption
        case .file(let file): file.caption
        default: nil
        }
        return caption?.isEmpty == false ? caption : nil
    }

    private static func role(of item: ChatItem) -> ChatRole {
        switch item {
        case .message(let message): message.role
        case .image(let image): image.role
        case .file(let file): file.role
        default: .system
        }
    }

    /// Takes the item, and says no when it needs another bubble.
    func update(_ item: ChatItem, place: ChatWinUIPlace) -> Bool {
        guard place.isSelf == isSelf, Self.role(of: item) == role else {
            return false
        }
        var status: MessageStatus?
        switch item {
        case .message(let message) where picture == nil && file == nil:
            show(message, from: place.sender)
            // The status of the last message says nothing about one before it that has failed.
            if isSelf, look.showsDelivery, place.isLastInRun || message.status == .failed {
                status = message.status
            }
        case .image(let image) where picture?.image == image.image && (Self.caption(of: item) == nil) == (texts == nil):
            showCaption(Self.caption(of: item), from: place.sender)
        case .file(let new) where file != nil:
            file?.show(new)
            showCaption(Self.caption(of: item), from: place.sender)
        default:
            return false
        }
        id = item.id
        showSender(place)
        showAvatar(place)
        showUnder(time: place.time, status)
        return true
    }

    // MARK: - The bubble

    private func show(_ message: ChatMessage, from sender: String?) {
        guard message.deleted != true else {
            removeText()
            if deleted == nil, let texts, let label = try? ChatWinUIStyle.caption(ChatDualText.deleted) {
                texts.append(label)
                deleted = label
            }
            return
        }
        if let deleted {
            texts?.remove(deleted)
            self.deleted = nil
        }
        text(from: sender)?.show(message)
    }

    private func showCaption(_ caption: String?, from sender: String?) {
        if let caption {
            text(from: sender)?.show(caption)
        } else {
            removeText()
        }
    }

    private func text(from sender: String?) -> ChatWinUIMarkdown? {
        if markdown == nil, let texts {
            let made = ChatWinUIMarkdown(in: texts, pictures: look.pictures, context: context)
            made.hint = sender
            markdown = made
        }
        return markdown
    }

    private func removeText() {
        // It can be selected, and so have the keyboard.
        if let body = markdown?.body, actionUIWinUIElementContainsFocus(body.object) {
            parkFocus()
        }
        markdown?.remove()
        markdown = nil
    }

    // MARK: - Around it

    private var indent: Double { !isSelf && look.showsAvatars ? Self.gutter : 0 }

    private func showSender(_ place: ChatWinUIPlace) {
        guard place.showsSender, let sender = place.sender else {
            if let name {
                column.remove(name)
                self.name = nil
            }
            return
        }
        if let name {
            _ = actionUIWinUITextBlockSetText(name.pointer, ChatWinUIStyle.line(sender))
        } else if let label = try? ChatWinUIStyle.oneLine(sender) {
            column.insert(label, at: 0, .indented(indent + 4))
            name = label
        }
    }

    /// Beside the last of a run. The others keep the room for it.
    private func showAvatar(_ place: ChatWinUIPlace) {
        guard !isSelf, look.showsAvatars else {
            return
        }
        let wanted = place.isLastInRun ? ChatWinUIAvatar.Subject(name: place.sender, url: place.avatarURL) : nil
        guard avatar?.subject != wanted else {
            return
        }
        if avatar != nil {
            _ = actionUIWinUIPanelRemoveChild(line.pointer, 1)
            layout.avatar = nil
            avatar = nil
        }
        if let wanted {
            do throws(ChatWinUIFailure) {
                let made = try ChatWinUIAvatar(wanted, size: Self.avatarSize, policy: look.pictures)
                _ = actionUIWinUIPanelInsertChild(line.pointer, 1, made.object.pointer)
                layout.avatar = made.object
                avatar = made
            } catch {
                context.log("Chat: \(error)", .error)
            }
        }
    }

    private func showUnder(time text: String?, _ status: MessageStatus?) {
        if let text {
            if let time {
                _ = actionUIWinUITextBlockSetText(time.pointer, text)
            } else {
                time = try? ChatWinUIStyle.caption(text)
            }
        } else {
            time = nil
        }
        if status != shownStatus {
            if let delivery, actionUIWinUIElementContainsFocus(delivery.pointer) {
                parkFocus()
            }
            shownStatus = status
            do throws(ChatWinUIFailure) {
                delivery = try status.map { status throws(ChatWinUIFailure) in try self.delivery(status) }
            } catch {
                delivery = nil
                context.log("Chat: \(error)", .error)
            }
        }
        under.show([time, delivery].compactMap { $0 })
    }

    private func delivery(_ status: MessageStatus) throws(ChatWinUIFailure) -> ShimObject {
        let text = ChatDualText.delivery(status, action: "click")
        guard status == .failed else {
            return try ChatWinUIStyle.caption(text, brush: status == .read ? "AccentTextFillColorPrimaryBrush" : ChatWinUIStyle.secondary)
        }
        return try ChatWinUIRetry.button(text) { [weak self] in
            if let self {
                onResend(id)
            }
        }
    }

    // MARK: - Layout

    /// The bubble at its side of the row, as wide as its content and no wider than three quarters of the row, and the avatar
    /// before it, at the lower edge. Where the language is written from right to left WinUI mirrors it all.
    private final class Layout: WinUIPanelLayout {
        private let box: ShimObject
        var avatar: ShimObject?
        private let isSelf: Bool
        private let gutter: Double
        private let most: Double
        private var size = ActionUIWinUISize(width: 0, height: 0)

        init(_ box: ShimObject, isSelf: Bool, hasAvatarRoom: Bool, most: Double) {
            self.box = box
            self.isSelf = isSelf
            gutter = hasAvatarRoom ? ChatWinUIBubble.gutter : 0
            self.most = most
        }

        func measure(_ available: ActionUIWinUISize) -> ActionUIWinUISize {
            let room = min(max(120, available.width * 3 / 4), available.width - gutter - ChatWinUIBubble.otherSide)
            size = actionUIWinUIElementMeasure(box.pointer, ActionUIWinUISize(width: max(min(room, most), 0), height: .infinity))
            if let avatar {
                _ = actionUIWinUIElementMeasure(avatar.pointer, ActionUIWinUISize(width: .infinity, height: .infinity))
            }
            return ActionUIWinUISize(width: available.width.isFinite ? available.width : size.width + gutter,
                                     height: max(size.height, avatar == nil ? 0 : ChatWinUIBubble.avatarSize))
        }

        func arrange(_ all: ActionUIWinUISize) {
            let x = isSelf ? max(all.width - size.width, 0) : gutter
            _ = actionUIWinUIElementArrange(box.pointer, ActionUIWinUIRect(x: x, y: max(all.height - size.height, 0), width: size.width,
                                                                           height: size.height))
            if let avatar {
                let side = ChatWinUIBubble.avatarSize
                let y = max(all.height - side, 0)
                _ = actionUIWinUIElementArrange(avatar.pointer, ActionUIWinUIRect(x: 0, y: y, width: side, height: side))
            }
        }
    }
}

/// What failed, as a button that tries it again.
@MainActor
enum ChatWinUIRetry {
    static func button(_ text: String, _ action: @escaping @MainActor () -> Void) throws(ChatWinUIFailure) -> ShimObject {
        let label = try ChatWinUIStyle.caption(text, brush: ChatWinUIStyle.error)
        let icon = ChatWinUIStyle.symbol("exclamationmark.circle", size: 12, brush: ChatWinUIStyle.error)
        let content = try ChatWinUILine.make(icon.map { [$0] } ?? [], label, spacing: 4)
        let button = try made(actionUIWinUIButtonCreate(), "a button")
        _ = actionUIWinUIButtonSetStyle(button.pointer, ActionUIWinUIButtonStylePlain)
        _ = actionUIWinUIButtonSetContent(button.pointer, content.pointer)
        _ = actionUIWinUIElementSetFocusOnClick(button.pointer, false)
        _ = actionUIWinUIElementSetAccessibleName(button.pointer, text)
        button.on(actionUIWinUIButtonOnClick, action)
        return button
    }
}

/// The picture of a sender, or the initials while there is none. It shows only where pictures load at once: nobody would
/// click on so small a thing.
@MainActor
final class ChatWinUIAvatar {
    struct Subject: Equatable {
        var name: String?
        var url: String?
    }

    let object: ShimObject
    let subject: Subject
    private(set) var showsPicture = false
    private let layout: Layout

    init(_ subject: Subject, size: Double, policy: ChatPicturePolicy) throws(ChatWinUIFailure) {
        self.subject = subject
        let initials = try ChatWinUIStyle.caption(ChatDualText.initials(subject.name), brush: ChatWinUIStyle.primary)
        _ = actionUIWinUITextBlockSetWraps(initials.pointer, false)
        _ = actionUIWinUIElementSetFont(initials.pointer, nil, 11, 600)
        layout = Layout(initials, size)
        guard let panel = makePanel(layout) else {
            throw ChatWinUIFailure(description: "making an avatar's place failed: \(lastShimError())")
        }
        _ = actionUIWinUIPanelInsertChild(panel.pointer, 0, initials.pointer)
        object = try made(actionUIWinUIRoundedBoxCreate(panel.pointer), "an avatar")
        _ = actionUIWinUIRoundedBoxSetCornerRadius(object.pointer, size / 2)
        ChatWinUIStyle.paint(object, tint: ChatDualText.discTint(subject.name), opacity: 0.25)
        // The bubble says who it is.
        _ = actionUIWinUIElementSetAccessibilityHidden(object.pointer, true)
        self.panel = panel
        guard let url = subject.url.flatMap({ URL(string: $0) }), RichTextURLPolicy.allowsImage(url), policy.showsAtOnce(url) else {
            return
        }
        let request = ImageRequest(url: url, targetWidth: size * 3)
        if let cached = ImageStore.shared.cachedImage(for: request) {
            show(cached)
            return
        }
        ImageStore.shared.load(request) { [weak self] loaded in
            // On the main thread, always after this call.
            MainActor.assumeIsolated {
                if let loaded {
                    self?.show(loaded)
                }
            }
        }
    }

    private let panel: ShimObject

    private func show(_ loaded: PlatformImage) {
        guard let source = loaded.imageSource, let picture = ShimObject(adopting: actionUIWinUIImageCreate()) else {
            return
        }
        _ = actionUIWinUIImageSetSource(picture.pointer, source)
        // The layout gives it its own shape, larger than the disc, which cuts it.
        _ = actionUIWinUIImageSetStretch(picture.pointer, ActionUIWinUIImageStretchFill)
        _ = actionUIWinUIPanelRemoveChild(panel.pointer, 0)
        _ = actionUIWinUIPanelInsertChild(panel.pointer, 0, picture.pointer)
        layout.picture = picture
        layout.aspect = loaded.pixelHeight > 0 && loaded.pixelWidth > 0 ? Double(loaded.pixelWidth) / Double(loaded.pixelHeight) : 1
        _ = actionUIWinUIElementInvalidateMeasure(panel.pointer)
        showsPicture = true
    }

    private final class Layout: WinUIPanelLayout {
        private let initials: ShimObject
        var picture: ShimObject?
        /// The picture's width to its height.
        var aspect = 1.0
        private let side: Double
        private var size = ActionUIWinUISize(width: 0, height: 0)

        init(_ initials: ShimObject, _ side: Double) {
            self.initials = initials
            self.side = side
        }

        func measure(_ available: ActionUIWinUISize) -> ActionUIWinUISize {
            let all = ActionUIWinUISize(width: side, height: side)
            size = picture == nil ? all : ActionUIWinUISize(width: side * max(aspect, 1), height: side / min(aspect, 1))
            let wanted = actionUIWinUIElementMeasure((picture ?? initials).pointer, size)
            if picture == nil {
                size = wanted
            }
            return all
        }

        func arrange(_ all: ActionUIWinUISize) {
            _ = actionUIWinUIElementArrange((picture ?? initials).pointer, ActionUIWinUIRect(
                x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }
    }
}

/// Somebody is typing: a bubble with three dots that light up in turn, and who it is.
@MainActor
final class ChatWinUITypingRow {
    var object: ShimObject { column.object }
    let label: ShimObject
    private let column: ChatWinUIColumn
    private var dots: [ShimObject] = []
    private var lit = 0

    init() throws(ChatWinUIFailure) {
        label = try ChatWinUIStyle.caption("")
        for _ in 0..<3 {
            let dot = try made(actionUIWinUIShapeCreate(ActionUIWinUIShapeCircle), "a dot")
            _ = actionUIWinUIElementSetBrush(dot.pointer, ActionUIWinUIBrushFill, nil, ChatWinUIStyle.secondary)
            dots.append(dot)
        }
        guard let row = makePanel(Dots(dots)) else {
            throw ChatWinUIFailure(description: "making the dots' place failed: \(lastShimError())")
        }
        for (index, dot) in dots.enumerated() {
            _ = actionUIWinUIPanelInsertChild(row.pointer, Int32(index), dot.pointer)
        }
        let inner = try ChatWinUIColumn(padding: 12, top: 11, bottom: 11)
        inner.append(row, .start)
        let bubble = try made(actionUIWinUIRoundedBoxCreate(inner.object.pointer), "a bubble")
        _ = actionUIWinUIRoundedBoxSetCornerRadius(bubble.pointer, ChatWinUIStyle.cornerRadius)
        ChatWinUIStyle.paint(bubble, tint: "primary", opacity: 0.08)
        column = try ChatWinUIColumn(top: 8)
        column.append(try ChatWinUILine.make([bubble], label))
        light()
    }

    func show(_ names: [String?]) {
        let text = ChatDualText.typing(names)
        _ = actionUIWinUITextBlockSetText(label.pointer, text ?? "")
        _ = actionUIWinUIElementSetAccessibleName(label.pointer, text ?? "Somebody is typing")
    }

    /// One dot after the other, while the row is there. They stay as they are where Windows' animations are off.
    private func light() {
        for (index, dot) in dots.enumerated() {
            _ = actionUIWinUIElementSetOpacity(dot.pointer, index == lit ? 1 : 0.4)
        }
        var isAnimated: WindowsBool = true
        _ = SystemParametersInfoW(UINT(SPI_GETCLIENTAREAANIMATION), 0, &isAnimated, 0)
        guard isAnimated.boolValue else {
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(350)) { [weak self] in
            MainActor.assumeIsolated {
                if let self {
                    self.lit = (self.lit + 1) % self.dots.count
                    self.light()
                }
            }
        }
    }

    /// They have no size of their own.
    private final class Dots: WinUIPanelLayout {
        private let dots: [ShimObject]
        private static let (side, spacing) = (6.0, 4.0)

        init(_ dots: [ShimObject]) {
            self.dots = dots
        }

        func measure(_ available: ActionUIWinUISize) -> ActionUIWinUISize {
            let size = ActionUIWinUISize(width: Self.side, height: Self.side)
            for dot in dots {
                _ = actionUIWinUIElementMeasure(dot.pointer, size)
            }
            return ActionUIWinUISize(width: Double(dots.count) * (Self.side + Self.spacing) - Self.spacing, height: Self.side)
        }

        func arrange(_ size: ActionUIWinUISize) {
            for (index, dot) in dots.enumerated() {
                _ = actionUIWinUIElementArrange(dot.pointer, ActionUIWinUIRect(x: Double(index) * (Self.side + Self.spacing), y: 0,
                                                                               width: Self.side, height: Self.side))
            }
        }
    }
}

#endif
