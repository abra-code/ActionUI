// Sources/Elements/Button+WinUI.swift
/*
 Button on WinUI: a Button whose content follows the properties as SwiftUI's label does, as on Linux:
 the title alone as text; an image alone (assetImage, else systemImage) as an icon; both side by side,
 8 apart (IconTitleLayout). The symbol is the one Image shows for the name (ImageLayout.symbolSide: the
 font size times 1.18, imageScale's 0.8 and 1.28), and it takes the button's text color, which follows
 the button's state. An assetImage is the asset's image file in the app's Assets folder (AppFolders), shown
 in the symbol's square, fit to it, in its own colors; an asset with no file there, or one the trust
 policy keeps the content from reading, falls back to the systemImage. A click (pointer, keyboard, or an accessibility tool's invoke) runs Core's
 Button.userTapped (popover, sheet, cover, actionID), as a tap does on Apple and a click on Linux; an
 update never fires it (WinUI's Click comes from the user only).

 buttonStyle, the element's own or its nearest ancestor's (as SwiftUI's environment passes it down;
 automatic keeps an ancestor's): bordered and automatic are WinUI's standard button; borderedProminent
 its accent button (filled with the accent color); borderless no background or border at rest or
 disabled, the standard fill when the
 pointer is over it or it is pressed (Windows' subtle button); plain as borderless with no padding,
 no minimum size and no fill at all, as large as its content, as SwiftUI's plain button is. As on
 Linux.

 controlSize, the element's own or its nearest ancestor's: the label's font when it has none, its
 icon with it, and the box unless the button is plain (ControlSizing).

 tint, the element's own or its nearest ancestor's: a borderedProminent button is filled with it (RenderNode's
 accent); bordered, automatic and borderless draw their title and symbol in it, as macOS draws a tinted bordered
 button; plain keeps its text color, as SwiftUI's plain style does. A tint that changes after the button is
 shown reaches its text when pointed at and pressed, not at rest (WinUI reads the text color when it styles
 the button).

 Not yet: an
 accessible name for a button showing only a symbol (Apple names it after the symbol); role (a
 destructive button is drawn as any other); buttonStyle on ShareLink's button; a plain
 or borderless button whose style changes after it was first shown may keep the hover or disabled fill
 of its first style.
*/

import CWinUI

/// What a Button shows, kept in its node's state.
@MainActor final class ButtonContent {
    /// An icon: a symbol's name, or the path of an asset's image file.
    enum Icon: Equatable {
        case symbol(String)
        case asset(String)
    }

    enum Kind: Equatable {
        case title(String)
        case icon(Icon)
        case iconAndTitle(Icon)
    }

    var kind: Kind?
    /// The tint last given to the button's text; nil: none.
    var textTint: ActionUIWinUIColor?
    /// The style last given to the button; nil before the first.
    var style: ActionUIWinUIButtonStyle?
    /// The label's appearance and the control size's box last applied (nil: the button's own).
    var appearance: TextAppearance?
    var box: ControlSizing.Box?
    /// The symbol shown alone, and the side it was sized to.
    var icon: WinUIObject?
    var iconSide = -1.0
    /// The icon and the title side by side.
    var layout: IconTitleLayout?
}

extension Button: ActionUIWinUIRenderer {
    /// Draws the text of a bordered, automatic or borderless button in the tint, its own or an ancestor's, as
    /// macOS draws a tinted bordered button's title (and a borderless one's). A plain button keeps its text
    /// color, as SwiftUI's plain style does (measured on macOS 27); a borderedProminent one is filled with the
    /// tint (RenderNode's accent) and keeps the text drawn on it. A semantic tint (a theme brush) is not
    /// applied to the text, as RenderNode's accent takes only a color.
    private static func updateTextTint(_ view: WinUIObject, _ node: RenderNode, _ content: ButtonContent,
                                       style: ActionUIWinUIButtonStyle) {
        var tint: ActionUIWinUIColor?
        if style == ActionUIWinUIButtonStyleStandard || style == ActionUIWinUIButtonStyleBorderless {
            tint = Paint.color(of: Paint.parse(node.textAppearance.tint, role: .foreground), in: view.pointer)
        }
        let same: Bool
        switch (tint, content.textTint) {
        case (nil, nil): same = true
        case let (a?, b?): same = a.red == b.red && a.green == b.green && a.blue == b.blue && a.alpha == b.alpha
        default: same = false
        }
        guard !same else { return }
        let set = withUnsafePointer(to: tint ?? ActionUIWinUIColor()) { pointer in
            actionUIWinUIButtonSetTextTint(view.pointer, tint == nil ? nil : pointer)
        }
        if set {
            content.textTint = tint
        } else {
            ActionUIModel.shared.logger.log("Button: \(WinUIError.last("tinting a Button's text"))", .error)
        }
    }

    static func makeView(_ node: RenderNode) throws(WinUIError) -> WinUIObject {
        guard let button = WinUIObject(adopting: actionUIWinUIButtonCreate()) else {
            throw WinUIError.last("creating a Button")
        }
        WinUIEvents.connect(button, actionUIWinUIButtonOnClick, "a Button's click") { [weak node] in
            guard let node, node.isAttached else { return }
            Button.userTapped(element: node.effectiveElement, model: node.model, windowUUID: node.windowModel.windowUUID,
                              props: Props(node.properties))
        }
        node.state = ButtonContent()
        return button
    }

    static func update(_ view: WinUIObject, _ node: RenderNode) {
        guard let content = node.state as? ButtonContent else { return }
        let appearance = ControlSizing.appearance(node)
        if appearance != content.appearance {
            content.appearance = appearance
            appearance.apply(to: view, what: "a Button")
        }
        let style = windowsStyle(node.buttonStyle)
        if style != content.style {
            content.style = style
            if !actionUIWinUIButtonSetStyle(view.pointer, style) {
                ActionUIModel.shared.logger.log("Button: \(WinUIError.last("styling a Button"))", .error)
            }
            // The style sets the button's padding and minimum size again.
            content.box = nil
        }
        updateTextTint(view, node, content, style: style)
        // A plain button is its label alone: the size changes only its font.
        let box = style == ActionUIWinUIButtonStylePlain ? nil : ControlSizing.box(ControlSizing.button, node, appearance: appearance)
        if box != content.box {
            content.box = box
            ControlSizing.apply(box, to: view, what: "a Button")
        }
        let props = Props(node.properties)
        let side = ImageLayout.symbolSide(node, scale: props.imageScale?.rawValue, appearance: appearance)
        let kind: ButtonContent.Kind
        // An empty name is no image, as on Apple and Linux.
        if let icon = icon(props, node) {
            kind = props.title.isEmpty ? .icon(icon) : .iconAndTitle(icon)
        } else {
            kind = .title(props.title)
        }
        if kind != content.kind {
            show(kind, in: view, content: content)
        }
        if case .iconAndTitle = kind {
            content.layout?.setTitle(props.title)
            content.layout?.setIconSide(side)
        }
        // The content's own objects: hiding the button from accessibility tools does not hide them.
        if let icon = content.icon {
            node.applyAccessibilityHidden(to: icon)
        }
        if let layout = content.layout {
            node.applyAccessibilityHidden(to: layout.title)
            if let icon = layout.icon {
                node.applyAccessibilityHidden(to: icon)
            }
        }
        if case .icon = kind, let icon = content.icon, side != content.iconSide {
            content.iconSide = side
            if !actionUIWinUISymbolSetSize(icon.pointer, side) {
                ActionUIModel.shared.logger.log("Button: \(WinUIError.last("sizing a symbol"))", .error)
            }
        }
    }

    /// The button's icon: the assetImage's file when the app's Assets folder has one the content may read,
    /// by Image's rules (a regular file within the decode cap), else the systemImage; nil when neither is
    /// given (an empty name is none).
    static func icon(_ props: Props, _ node: RenderNode) -> ButtonContent.Icon? {
        if let asset = props.assetImage, !asset.isEmpty,
           case .file(let path) = Image.content(.assetName(asset), readsFile: { LinkTrust.readsLocalFile($0, node) }) {
            return .asset(path)
        }
        if let symbol = props.systemImage, !symbol.isEmpty {
            return .symbol(symbol)
        }
        return nil
    }

    /// The object showing `icon`: a symbol, or an image of the asset's file fit to the symbol's square. `what`
    /// names the element in the log line when it cannot be made.
    static func makeIcon(_ icon: ButtonContent.Icon, what: String = "Button") -> WinUIObject? {
        switch icon {
        case .symbol(let name):
            return ImageLayout.makeSymbol(name)
        case .asset(let path):
            guard let image = WinUIObject(adopting: actionUIWinUIImageCreate()),
                  actionUIWinUIImageSetFile(image.pointer, path),
                  actionUIWinUIImageSetStretch(image.pointer, ActionUIWinUIImageStretchFit) else {
                ActionUIModel.shared.logger.log("\(what): \(WinUIError.last("showing the asset image \(path)"))", .error)
                return nil
            }
            return image
        }
    }

    /// WinUI's style for SwiftUI's buttonStyle.
    static func windowsStyle(_ style: BaseModifiers.ButtonStyleName?) -> ActionUIWinUIButtonStyle {
        switch style {
        case .borderedProminent?: return ActionUIWinUIButtonStyleAccent
        case .borderless?: return ActionUIWinUIButtonStyleBorderless
        case .plain?: return ActionUIWinUIButtonStylePlain
        case .bordered?, .automatic?, nil: return ActionUIWinUIButtonStyleStandard
        }
    }

    /// Makes the button's content for `kind`.
    private static func show(_ kind: ButtonContent.Kind, in view: WinUIObject, content: ButtonContent) {
        content.kind = kind
        content.icon = nil
        content.iconSide = -1
        var shown = true
        switch kind {
        case .title(let title):
            content.layout = nil
            shown = actionUIWinUIButtonSetTitle(view.pointer, title)
        case .icon(let icon):
            content.layout = nil
            content.icon = makeIcon(icon)
            shown = actionUIWinUIButtonSetContent(view.pointer, content.icon?.pointer)
        case .iconAndTitle(let icon):
            do {
                let layout = try IconTitleLayout()
                layout.setIcon(makeIcon(icon))
                content.layout = layout
                shown = actionUIWinUIButtonSetContent(view.pointer, layout.panel.object.pointer)
            } catch {
                ActionUIModel.shared.logger.log("Button: \(error)", .error)
                content.layout = nil
                // Not remembered, so the next update tries again.
                content.kind = nil
            }
        }
        if !shown {
            ActionUIModel.shared.logger.log("Button: \(WinUIError.last("setting a Button's content"))", .error)
            // Not remembered, so the next update tries again (the button still shows what it showed).
            content.kind = nil
        }
    }
}
