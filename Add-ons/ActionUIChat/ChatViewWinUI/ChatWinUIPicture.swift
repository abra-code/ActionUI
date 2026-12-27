// Add-ons/ActionUIChat/ChatViewWinUI/ChatWinUIPicture.swift
/*
 A picture that is a message of its own, over AsyncImageCache's store. It has its place before it has loaded, and when it may
 not load by itself it says what RichText says for a picture in Markdown.
*/

#if os(Windows)

import AsyncImageCache
import CWinUI
import FoundationEssentials
import RichText
import WinUISupport
@_spi(ChatViewHost) import ChatView

@MainActor
final class ChatWinUIPicture {
    /// The picture, as wide as it is but no wider than `maxWidth`, narrower where there is less room.
    let object: ShimObject
    let image: ChatImage

    enum State: Equatable {
        case loading, shown, failed
        /// Its text says why it is not shown.
        case held(RichTextImageHold)
    }
    private(set) var state = State.loading
    /// The button that loads a held picture.
    private(set) var button: ShimObject?
    /// What is said in the picture's place, a line each.
    private(set) var noteLines: [String] = []
    /// Takes the keyboard from the button when it goes.
    var parkFocus: @MainActor () -> Void = {}

    /// Not in a bubble, which cuts it.
    var hasRoundCorners: Bool {
        get { layout.radius > 0 }
        set { layout.radius = newValue ? ChatWinUIStyle.cornerRadius : 0 }
    }

    static let maxWidth = 280.0
    /// For a screen with three pixels to a point, as on Apple platforms.
    private static let decodedWidth = maxWidth * 3
    private static let leastHeldHeight = 100.0

    private let layout: Layout
    private let context: ChatWinUIContext
    /// The size the sender gave.
    private let hint: (width: Double, height: Double)?

    init(_ image: ChatImage, policy: ChatPicturePolicy, context: ChatWinUIContext) throws(ChatWinUIFailure) {
        self.image = image
        self.context = context
        hint = image.pixelSize.flatMap { Self.usable($0.width, $0.height) }
        layout = Layout()
        guard let panel = makePanel(layout) else {
            throw ChatWinUIFailure(description: "making a picture's place failed: \(lastShimError())")
        }
        object = panel
        guard RichTextURLPolicy.allowsImage(image.url) else {
            fail()   // an address of another kind is never read
            return
        }
        if policy.showsAtOnce(image.url) {
            load()
        } else {
            hold(policy.mode(for: image.url) == .onClick ? .awaitingClick : .off)
        }
    }

    private var name: String {
        image.alt.isEmpty ? "Image" : ChatVisibleText.visible(image.alt)
    }

    /// The size a sender gives can be anything. One of a shape that hardly is a picture's would take up the transcript.
    private static func usable(_ width: Double, _ height: Double) -> (width: Double, height: Double)? {
        guard width >= 1, height >= 1, width.isFinite, height.isFinite, (0.05...20).contains(width / height) else {
            return nil
        }
        return (width, height)
    }

    /// The size on screen of a picture with that many pixels, in whole points. The place it has before it loads is the
    /// place it has after.
    private static func size(_ pixels: (width: Double, height: Double)) -> ActionUIWinUISize {
        let width = max(1, min(pixels.width, maxWidth).rounded())
        return ActionUIWinUISize(width: width, height: max(1, (width * pixels.height / pixels.width).rounded()))
    }

    // MARK: - Loading

    private func load() {
        state = .loading
        removeNote()
        let store = ImageStore.shared
        let request = ImageRequest(url: image.url, targetWidth: Self.decodedWidth)
        if let cached = store.cachedImage(for: request) {
            show(cached)
            return
        }
        let known = hint ?? store.cachedPixelSize(for: image.url).flatMap { Self.usable($0.width, $0.height) }
        reserve(Self.size(known ?? (Self.maxWidth, Self.maxWidth * 3 / 4)))
        store.load(request) { [weak self] loaded in
            // On the main thread, always after this call.
            MainActor.assumeIsolated {
                if let self {
                    if let loaded {
                        self.show(loaded)
                    } else {
                        self.fail()
                    }
                }
            }
        }
    }

    private func show(_ loaded: PlatformImage) {
        guard let source = loaded.imageSource, let picture = ShimObject(adopting: actionUIWinUIImageCreate()) else {
            fail()
            return
        }
        state = .shown
        removeNote()
        _ = actionUIWinUIImageSetSource(picture.pointer, source)
        // The place it had stays. A picture of another shape covers it, as on Apple platforms.
        _ = actionUIWinUIImageSetStretch(picture.pointer, ActionUIWinUIImageStretchFill)
        _ = actionUIWinUIElementSetAccessibleName(picture.pointer, name)
        setBack(picture, size: Self.size(hint ?? (Double(loaded.pixelWidth), Double(loaded.pixelHeight))))
    }

    /// An empty place.
    private func reserve(_ size: ActionUIWinUISize) {
        guard let box = ShimObject(adopting: actionUIWinUIShapeCreate(ActionUIWinUIShapeRoundedRectangle)) else {
            return
        }
        _ = actionUIWinUIElementSetBrush(box.pointer, ActionUIWinUIBrushFill, nil, "\(ChatWinUIStyle.secondary)@0.12")
        _ = actionUIWinUIShapeSetCornerRadius(box.pointer, ChatWinUIStyle.cornerRadius)
        setBack(box, size: size)
    }

    private func setBack(_ back: ShimObject, size: ActionUIWinUISize) {
        if layout.back != nil {
            _ = actionUIWinUIPanelRemoveChild(object.pointer, 0)
        }
        _ = actionUIWinUIPanelInsertChild(object.pointer, 0, back.pointer)
        layout.back = back
        layout.size = size
        _ = actionUIWinUIElementInvalidateMeasure(object.pointer)
    }

    // MARK: - No picture

    private func hold(_ hold: RichTextImageHold) {
        state = .held(hold)
        reserveHeld()
        guard hold == .awaitingClick else {
            setNote(hold: hold, failed: false)
            return
        }
        do throws(ChatWinUIFailure) {
            let button = try made(actionUIWinUIButtonCreate(), "a button")
            _ = actionUIWinUIButtonSetStyle(button.pointer, ActionUIWinUIButtonStylePlain)
            button.on(actionUIWinUIButtonOnClick) { [weak self] in self?.load() }
            setNote(hold: hold, failed: false, in: button)
            _ = actionUIWinUIElementSetAccessibleName(button.pointer, noteLines.joined(separator: ", "))
            self.button = button
        } catch {
            context.log("Chat: \(error)", .error)
        }
    }

    private func fail() {
        state = .failed
        reserveHeld()
        setNote(hold: .none, failed: true)
    }

    /// No wider or narrower than others that are held: a small picture has no room for the text.
    private func reserveHeld() {
        reserve(ActionUIWinUISize(width: Self.maxWidth, height: max(Self.leastHeldHeight, hint.map { Self.size($0).height } ?? 0)))
    }

    /// The name of the picture over what is to be said of it. The name is the sender's and is cut when it is long. The rest
    /// says which server a click asks, and is never cut.
    private func setNote(hold: RichTextImageHold, failed: Bool, in button: ShimObject? = nil) {
        removeNote()
        let name = ChatVisibleText.visible(image.alt).split(whereSeparator: \.isNewline).joined(separator: " ")
        let text = RichTextImagePlaceholder.label(alt: name, url: image.url, failed: failed, hold: hold, action: "Click")
        noteLines = text.split(separator: "\n").map(String.init)
        do throws(ChatWinUIFailure) {
            let column = try ChatWinUIColumn(spacing: 2)
            for (index, line) in noteLines.enumerated() {
                let label = try ChatWinUIStyle.caption(line, isCentered: true)
                if index == 0 {
                    _ = actionUIWinUITextBlockSetMaxLines(label.pointer, 2)
                    _ = actionUIWinUITextBlockSetTrimmed(label.pointer, true)
                }
                column.append(label)
            }
            if let button {
                _ = actionUIWinUIButtonSetContent(button.pointer, column.object.pointer)
            }
            let note = button ?? column.object
            _ = actionUIWinUIPanelInsertChild(object.pointer, layout.back == nil ? 0 : 1, note.pointer)
            layout.note = note
            _ = actionUIWinUIElementInvalidateMeasure(object.pointer)
        } catch {
            context.log("Chat: \(error)", .error)
        }
    }

    private func removeNote() {
        noteLines = []
        guard let note = layout.note else {
            return
        }
        if actionUIWinUIElementContainsFocus(note.pointer) {
            parkFocus()
        }
        _ = actionUIWinUIPanelRemoveChild(object.pointer, layout.back == nil ? 0 : 1)
        layout.note = nil
        button = nil
    }

    // MARK: - Layout

    /// The picture in its size, or as wide as there is room, and the note in the middle of it. The place grows for a long note.
    private final class Layout: WinUIPanelLayout {
        /// The picture or the empty place.
        var back: ShimObject?
        var note: ShimObject?
        var size = ActionUIWinUISize(width: 0, height: 0)
        private var noteSize = ActionUIWinUISize(width: 0, height: 0)
        var radius = ChatWinUIStyle.cornerRadius
        private static let inset = 8.0

        func measure(_ available: ActionUIWinUISize) -> ActionUIWinUISize {
            let width = min(size.width, available.width)
            var height = size.width > 0 ? (size.height * width / size.width).rounded() : 0
            if let note {
                let room = ActionUIWinUISize(width: max(width - 2 * Self.inset, 0), height: .infinity)
                noteSize = actionUIWinUIElementMeasure(note.pointer, room)
                height = max(height, noteSize.height + 2 * Self.inset)
            }
            if let back {
                _ = actionUIWinUIElementMeasure(back.pointer, ActionUIWinUISize(width: width, height: height))
            }
            return ActionUIWinUISize(width: width, height: height)
        }

        func arrange(_ size: ActionUIWinUISize) {
            if let back {
                _ = actionUIWinUIElementArrange(back.pointer, ActionUIWinUIRect(x: 0, y: 0, width: size.width, height: size.height))
                _ = actionUIWinUIElementSetClipShape(back.pointer, ActionUIWinUIClipShapeRoundedRectangle, size.width, size.height,
                                                     radius, radius)
            }
            if let note {
                let y = max((size.height - noteSize.height) / 2, 0).rounded()
                _ = actionUIWinUIElementArrange(note.pointer, ActionUIWinUIRect(x: ((size.width - noteSize.width) / 2).rounded(), y: y,
                                                                                width: noteSize.width, height: noteSize.height))
            }
        }
    }
}

/// The row of a picture: its role, when labels are shown, over the picture.
@MainActor
final class ChatWinUIPictureRow {
    let object: ShimObject
    let picture: ChatWinUIPicture
    private let role: ChatRole

    init(_ item: ChatImageItem, look: ChatWinUIRowLook, context: ChatWinUIContext) throws(ChatWinUIFailure) {
        role = item.role
        let column = try ChatWinUIColumn(spacing: 6)
        object = column.object
        let label = look.labels[item.role] ?? ""
        if look.showsRoleLabels, !label.isEmpty {
            column.append(try ChatWinUIStyle.caption(label))
        }
        picture = try ChatWinUIPicture(item.image, policy: look.pictures, context: context)
        column.append(picture.object, .start)
    }

    /// Takes the item, and says no when it has another picture or is another role's.
    func update(_ item: ChatImageItem) -> Bool {
        item.role == role && item.image == picture.image
    }
}

/// The row that says an answer is awaited: the agent's label and card, with a ring that turns.
@MainActor
final class ChatWinUIWaitingRow {
    let object: ShimObject

    init(look: ChatWinUIRowLook) throws(ChatWinUIFailure) {
        // In a chat between people the rows have no spacing between them.
        let column = try ChatWinUIColumn(spacing: 6, top: look.isDual ? 8 : nil)
        object = column.object
        let label = look.labels[.agent] ?? ""
        if look.showsRoleLabels, !label.isEmpty {
            column.append(try ChatWinUIStyle.caption(label))
        }
        let ring = try made(actionUIWinUIProgressCreate(ActionUIWinUIProgressRing), "a ring")
        _ = actionUIWinUIProgressSetRingSize(ring.pointer, 16)
        _ = actionUIWinUIElementSetAccessibleName(ring.pointer, "Waiting for an answer")
        let inner = try ChatWinUIColumn(padding: ChatWinUIStyle.padding)
        inner.append(ring)
        let card = try made(actionUIWinUIRoundedBoxCreate(inner.object.pointer), "a card")
        _ = actionUIWinUIRoundedBoxSetCornerRadius(card.pointer, ChatWinUIStyle.cornerRadius)
        ChatWinUIStyle.paint(card, tint: look.tints[.agent] ?? "")
        column.append(card, .start)
    }
}

#endif
