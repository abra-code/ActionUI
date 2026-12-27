// Add-ons/ActionUIRichText/RichTextWinUI/RichTextWinUIImages.swift
/*
 One image in the view's text, as RichTextGtkImageSlot is in the RichText package's GTK view:
 a panel at the image's place in its paragraph (an inline element of the RichTextBlock), showing a placeholder (a
 rounded box with the alt text, or for a held remote image the host a click would contact) until the image loads
 through AsyncImageCache, then the image at its own size (a point a pixel), scaled down only when its paragraph is
 narrower, never up, as on Apple platforms and Linux.

 - Loading follows the view's setRemoteImages: an http or https image loads at once (.automatic), on a click on its
   placeholder (.onClick), or never (.never); a local file: image as the view's localImages
   says (at once without it); a file: image on another computer as the stricter of the two says; data: images always
   load; and an image whose scheme is not allowed (javascript:, a relative path) never does (RichTextURLPolicy).
 - The placeholder's text is the package's (RichTextImagePlaceholder), the same on every renderer. While it waits for
   a click it also takes keyboard focus (Tab, with the system's focus rectangle), and Enter or Space loads it as a click
   does; the GTK view's placeholder takes no keys. In an inert view it looks the same and takes no
   click, key or focus, as GTK's insensitive placeholder and SwiftUI's disabled one. Not yet: the placeholder is the
   shim's panel, which has no UI Automation peer, so a screen reader reads its text but may announce nothing while the
   panel itself has focus.
 - An image copies as nothing, as an inline element of the text.
*/

#if os(Windows)

import AsyncImageCache
import CWinUI
import FoundationEssentials
import RichText
import WinUISupport

@MainActor
final class RichTextWinUIImageSlot {
    /// The widest an image is decoded, in pixels: a memory guard, not a display size (as RichTextImageLoading
    /// on Apple platforms and RichTextGtkImageSlot on Linux). The image shows at its own size, scaled down only
    /// to its paragraph's width (measure).
    static let decodeMaxWidth = 4096.0
    static let placeholderSize = ActionUIWinUISize(width: 240, height: 120)
    static let placeholderCornerRadius = 6.0
    static let placeholderInset = 8.0

    /// The panel placed in the text, holding the placeholder or the image.
    let panel: ShimObject
    let alt: String
    let url: URL?
    private(set) var hold: RichTextImageHold = .none
    private(set) var failed = false
    private(set) var loaded: PlatformImage?
    private var approved = false
    private var loading = false
    /// A file that may not load: by the host's rule for local images, or on another computer with remote images off.
    private var isRefused = false
    /// Whether the view takes no input: a held image's placeholder looks the same and takes no click,
    /// key or focus, as in SwiftUI's disabled view.
    var inert = false {
        didSet {
            if inert != oldValue {
                refresh()
            }
        }
    }
    /// The size the panel takes: the placeholder's, then the image's.
    private var size = RichTextWinUIImageSlot.placeholderSize
    /// What the panel shows: the placeholder's box and text, or the image.
    private var box: ShimObject?
    private var label: ShimObject?
    private var picture: ShimObject?
    /// Runs when the user has clicked the placeholder and the image may load.
    var clicked: (() -> Void)?
    /// Runs when the slot's size changes (its image arrived): the view lays its text out again.
    var sizeChanged: (() -> Void)?

    init?(alt: String, url: URL?) {
        self.alt = alt
        self.url = url
        let context = Unmanaged.passRetained(WeakImageSlot()).toOpaque()
        guard let panel = ShimObject(adopting: actionUIWinUIPanelCreate(measureImageSlot, arrangeImageSlot, context,
                                                                        releaseWeakImageSlot)) else {
            return nil
        }
        self.panel = panel
        Unmanaged<WeakImageSlot>.fromOpaque(context).takeUnretainedValue().slot = self
        addPlaceholder()
        let tapContext = Unmanaged.passRetained(WeakImageSlot(self)).toOpaque()
        _ = actionUIWinUIElementOnTapped(panel.pointer, imageSlotTapped, tapContext, releaseWeakImageSlot)
        // The keyboard's click: focusable only while it waits for one (refresh).
        let keyContext = Unmanaged.passRetained(WeakImageSlot(self)).toOpaque()
        _ = actionUIWinUIElementOnKeyEvents(panel.pointer, imageSlotKey, keyContext, releaseWeakImageSlot)
        _ = actionUIWinUIElementSetSystemFocusVisuals(panel.pointer, true)
        refresh()
    }

    private func addPlaceholder() {
        if let box = ShimObject(adopting: actionUIWinUIShapeCreate(ActionUIWinUIShapeRoundedRectangle)) {
            _ = actionUIWinUIElementSetBrush(box.pointer, ActionUIWinUIBrushFill, nil, RichTextWinUIView.codeFillBrush)
            _ = actionUIWinUIShapeSetCornerRadius(box.pointer, Self.placeholderCornerRadius)
            _ = actionUIWinUIPanelInsertChild(panel.pointer, 0, box.pointer)
            self.box = box
        }
        if let label = ShimObject(adopting: actionUIWinUITextBlockCreate()) {
            // Wrapped, never trimmed: the box grows to the whole text (measure). Trimmed, a long alt text would push
            // out the last line, the host a click contacts, and could show a host of its own in its place.
            _ = actionUIWinUITextBlockSetWraps(label.pointer, true)
            _ = actionUIWinUITextBlockSetAlignment(label.pointer, ActionUIWinUITextCenter)
            _ = actionUIWinUIElementSetBrush(label.pointer, ActionUIWinUIBrushForeground, nil, RichTextWinUIView.secondaryBrush)
            _ = actionUIWinUIPanelInsertChild(panel.pointer, Int32(actionUIWinUIPanelChildCount(panel.pointer)), label.pointer)
            self.label = label
        }
    }

    /// The request every lookup and load of this image uses, so they share one cache variant.
    var request: ImageRequest? {
        url.map { ImageRequest(url: $0, targetWidth: Self.decodeMaxWidth) }
    }

    /// Shows the image if it is cached, else loads it or holds it as `policy` says, which the view has for this
    /// image. Called again when the view's rules change. A refused file does not show from the cache either.
    func start(policy: RichTextRemoteImages) {
        isRefused = policy == .never && url?.scheme?.lowercased() == "file"
        if isRefused {
            hide()
            return
        }
        guard loaded == nil, !loading else { return }
        guard let url, let request, RichTextURLPolicy.allowsImage(url) else {
            // Not an allowed scheme (javascript:, a relative path, a malformed or refused address): never read.
            failed = true
            refresh()
            return
        }
        // The cache reads the date of a file, which connects to its computer. So it is not asked before the click.
        if policy == .onClick, !approved, Self.isOnAnotherComputer(url) {
            setHold(.awaitingClick)
            return
        }
        if let cached = ImageStore.shared.cachedImage(for: request) {
            show(cached)
            return
        }
        // A click approves the image under .onClick only; it does not outlive a switch to .never, as on Apple
        // platforms and Linux.
        switch policy {
        case .never:
            setHold(.off)
            return
        case .onClick:
            if !approved {
                setHold(.awaitingClick)
                return
            }
        case .automatic:
            break
        }
        setHold(.none)
        loading = true
        ImageStore.shared.load(request) { [weak self] image in
            // Completions run on the main dispatch queue, which the WinUI program drains on its UI thread.
            MainActor.assumeIsolated {
                guard let self else { return }
                self.loading = false
                guard !self.isRefused else { return }
                if let image {
                    self.show(image)
                } else {
                    self.failed = true
                    self.refresh()
                }
            }
        }
    }

    /// Whether the address is of a file on another computer (file://server/share/a.png). RichText counts it as remote.
    static func isOnAnotherComputer(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "file" && RichTextURLPolicy.isRemoteImage(url)
    }

    /// The placeholder's text now.
    var placeholderText: String {
        RichTextImagePlaceholder.label(alt: alt, url: url, failed: failed, hold: hold, action: "Click")
    }

    /// A click (a tap) on the placeholder: loads a held image under .onClick. True when it did.
    @discardableResult
    func placeholderClicked() -> Bool {
        guard hold == .awaitingClick, !inert else { return false }
        approved = true
        clicked?()
        start(policy: .automatic)
        return true
    }

    /// A key while the placeholder has focus (`down`, its virtual-key code, whether it repeats, the modifiers held):
    /// Enter or Space, with no modifier, clicks it.
    fileprivate func keyPressed(down: Bool, virtualKey: Int32, repeats: Bool, modifiers: UInt32) -> Bool {
        // VK_RETURN, VK_SPACE. Caps Lock on is no modifier held.
        let held = modifiers & ~UInt32(ActionUIWinUIModifierCapsLock)
        guard down, !repeats, held == 0, virtualKey == 0x0D || virtualKey == 0x20 else {
            return false
        }
        return placeholderClicked()
    }

    private func setHold(_ newHold: RichTextImageHold) {
        hold = newHold
        refresh()
    }

    private func refresh() {
        guard loaded == nil else { return }
        if let label {
            _ = actionUIWinUITextBlockSetText(label.pointer, placeholderText)
        }
        let clickable = hold == .awaitingClick && !inert
        _ = actionUIWinUIPanelSetCursor(panel.pointer, clickable ? ActionUIWinUICursorHand : ActionUIWinUICursorDefault)
        // One that no longer waits for a click does nothing with a key: the focus moves on, as Tab would move it.
        if !clickable, actionUIWinUIElementHasFocus(panel.pointer) {
            _ = actionUIWinUIElementGiveUpFocus(panel.pointer)
        }
        _ = actionUIWinUIElementSetFocusable(panel.pointer, clickable)
        _ = actionUIWinUIElementInvalidateMeasure(panel.pointer)
    }

    // The image in place of the placeholder, at its own size, a point a pixel (the store decodes it at most
    // decodeMaxWidth pixels wide), as on Apple platforms and Linux; measure scales it down to a narrower paragraph.
    private func show(_ image: PlatformImage) {
        guard loaded == nil else { return }
        // No WinUI source (or no Image): shown as an image that cannot load, not as one still loading.
        guard let source = image.imageSource, let picture = ShimObject(adopting: actionUIWinUIImageCreate()) else {
            failed = true
            refresh()
            return
        }
        loaded = image
        hold = .none
        failed = false
        _ = actionUIWinUIImageSetSource(picture.pointer, source)
        _ = actionUIWinUIImageSetStretch(picture.pointer, ActionUIWinUIImageStretchFill)
        if !alt.isEmpty {
            _ = actionUIWinUIElementSetAccessibleName(picture.pointer, alt)
        }
        while actionUIWinUIPanelChildCount(panel.pointer) > 0 {
            guard actionUIWinUIPanelRemoveChild(panel.pointer, 0) else { break }
        }
        box = nil
        label = nil
        _ = actionUIWinUIPanelInsertChild(panel.pointer, 0, picture.pointer)
        self.picture = picture
        _ = actionUIWinUIPanelSetCursor(panel.pointer, ActionUIWinUICursorDefault)
        // The image takes no keys: the focus a key gave the placeholder moves on, as Tab would move it.
        if actionUIWinUIElementHasFocus(panel.pointer) {
            _ = actionUIWinUIElementGiveUpFocus(panel.pointer)
        }
        _ = actionUIWinUIElementSetFocusable(panel.pointer, false)
        size = ActionUIWinUISize(width: Double(image.pixelWidth), height: Double(image.pixelHeight))
        _ = actionUIWinUIElementInvalidateMeasure(panel.pointer)
        sizeChanged?()
    }

    /// The placeholder in place of the image, which the host refuses now.
    private func hide() {
        if picture != nil {
            while actionUIWinUIPanelChildCount(panel.pointer) > 0 {
                guard actionUIWinUIPanelRemoveChild(panel.pointer, 0) else { break }
            }
            picture = nil
            loaded = nil
            size = Self.placeholderSize
            addPlaceholder()
            sizeChanged?()
        }
        setHold(.off)
    }

    // MARK: - Layout

    fileprivate func measure(_ available: ActionUIWinUISize) -> ActionUIWinUISize {
        var size = self.size
        // A paragraph narrower than the image: the image scales down to its width, keeping its shape, and the
        // placeholder narrows, as on Apple platforms (WinUI offers an inline element its paragraph's width).
        if available.width.isFinite, available.width > 0, available.width < size.width {
            if picture != nil {
                size.height = (size.height * available.width / size.width).rounded()
            }
            size.width = available.width.rounded(.down)
        }
        if let label {
            // The placeholder is as tall as its whole text needs, at least its own height.
            let inset = Self.placeholderInset
            let wanted = actionUIWinUIElementMeasure(label.pointer, ActionUIWinUISize(width: max(0, size.width - 2 * inset),
                                                                                      height: .infinity))
            size.height = max(size.height, (wanted.height + 2 * inset).rounded(.up))
        }
        if let picture {
            _ = actionUIWinUIElementMeasure(picture.pointer, size)
        }
        if let box {
            _ = actionUIWinUIElementMeasure(box.pointer, size)
        }
        return size
    }

    fileprivate func arrange(_ final: ActionUIWinUISize) {
        let whole = ActionUIWinUIRect(x: 0, y: 0, width: final.width, height: final.height)
        if let picture {
            _ = actionUIWinUIElementArrange(picture.pointer, whole)
        }
        if let box {
            _ = actionUIWinUIElementArrange(box.pointer, whole)
        }
        if let label {
            // The text in the middle of the box.
            let inset = Self.placeholderInset
            let width = max(0, final.width - 2 * inset)
            let wanted = actionUIWinUIElementMeasure(label.pointer, ActionUIWinUISize(width: width, height: .infinity))
            let height = min(wanted.height, max(0, final.height - 2 * inset))
            _ = actionUIWinUIElementArrange(label.pointer, ActionUIWinUIRect(x: inset, y: ((final.height - height) / 2).rounded(),
                                                                             width: width, height: height))
        }
    }
}

/// The panel callbacks' context: the slot, not kept alive by it (the view keeps the slots).
@MainActor
private final class WeakImageSlot {
    weak var slot: RichTextWinUIImageSlot?

    init(_ slot: RichTextWinUIImageSlot? = nil) {
        self.slot = slot
    }
}

private let measureImageSlot: ActionUIWinUIMeasureCallback = { context, _, available in
    let weak = context.map { Unmanaged<WeakImageSlot>.fromOpaque($0).takeUnretainedValue() }
    return MainActor.assumeIsolated {
        weak?.slot?.measure(available) ?? ActionUIWinUISize(width: 0, height: 0)
    }
}

private let arrangeImageSlot: ActionUIWinUIArrangeCallback = { context, _, finalSize in
    let weak = context.map { Unmanaged<WeakImageSlot>.fromOpaque($0).takeUnretainedValue() }
    MainActor.assumeIsolated {
        weak?.slot?.arrange(finalSize)
    }
}

private let imageSlotTapped: ActionUIWinUICallback = { context in
    let weak = context.map { Unmanaged<WeakImageSlot>.fromOpaque($0).takeUnretainedValue() }
    MainActor.assumeIsolated {
        _ = weak?.slot?.placeholderClicked()
    }
}

private let imageSlotKey: ActionUIWinUIKeyEventCallback = { context, event in
    guard let context, let event else { return false }
    let weak = Unmanaged<WeakImageSlot>.fromOpaque(context).takeUnretainedValue()
    // The plain fields, not the event (it holds a pointer to its text, valid during the call only).
    let down = event.pointee.type == ActionUIWinUIKeyDown
    let virtualKey = event.pointee.virtualKey
    let repeats = event.pointee.repeat
    let modifiers = event.pointee.modifiers
    return MainActor.assumeIsolated {
        weak.slot?.keyPressed(down: down, virtualKey: virtualKey, repeats: repeats, modifiers: modifiers) ?? false
    }
}

private let releaseWeakImageSlot: ActionUIWinUICallback = { context in
    guard let context else { return }
    Unmanaged<WeakImageSlot>.fromOpaque(context).release()
}

#endif
