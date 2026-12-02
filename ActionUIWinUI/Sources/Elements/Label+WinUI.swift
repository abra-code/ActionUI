// Sources/Elements/Label+WinUI.swift
/*
 Label on WinUI: its icon and its title side by side, 8 apart, each at its own size (IconTitleLayout),
 as SwiftUI's Label on macOS and the Linux renderer lay them out.

 - The title is the value, else the title property (Label.initialValue).
 - The icon is the symbol Image shows for systemImage (ImageLayout.symbolSide), in the label's text
   color; else imageName's image, an asset in the app's Assets folder read by Image's rules (the trust
   policy, the decode cap), fit to the symbol's square, as a Button's assetImage shows one (Linux finds
   it as an icon theme name, its Assets folder being on the icon search path); without either, or with an
   asset that has no file, the title alone (Linux likely shows GTK's missing-image icon there).
*/

import CWinUI

extension Label: ActionUIWinUIRenderer {
    /// The icon: systemImage, else imageName's file when the app's Assets folder has one the content may
    /// read within the decode cap (Image's rules), as on Linux; nil when neither is given (an empty name is
    /// none) or the asset has no such file.
    static func icon(_ props: Props, _ node: RenderNode) -> ButtonContent.Icon? {
        if let symbol = props.systemImage, !symbol.isEmpty {
            return .symbol(symbol)
        }
        if let asset = props.imageName, !asset.isEmpty,
           case .file(let path) = Image.content(.assetName(asset), readsFile: { LinkTrust.readsLocalFile($0, node) }) {
            return .asset(path)
        }
        return nil
    }

    static func makeView(_ node: RenderNode) throws(WinUIError) -> WinUIObject {
        let layout = try IconTitleLayout()
        node.state = LabelState(layout: layout)
        return layout.panel.object
    }

    static func update(_ view: WinUIObject, _ node: RenderNode) {
        guard let state = node.state as? LabelState else { return }
        let layout = state.layout
        let props = Props(node.properties)
        layout.setTitle(node.model.value as? String ?? props.title)
        node.applyTextAppearance(to: layout.title, what: "a Label")
        let icon = Label.icon(props, node)
        if icon != state.icon {
            state.icon = icon
            layout.setIcon(icon.flatMap { Button.makeIcon($0, what: "Label") })
        }
        // A symbol takes the text color; an asset's image keeps its own.
        if case .symbol? = state.icon, let icon = layout.icon {
            Paint.apply(Paint.parse(node.textAppearance.foreground, role: .foreground, tint: node.textAppearance.tint), ActionUIWinUIBrushForeground,
                        to: icon, what: "a Label's symbol")
        }
        layout.setIconSide(ImageLayout.symbolSide(node, scale: nil))
        node.applyAccessibilityHidden(to: layout.title)
        if let icon = layout.icon {
            node.applyAccessibilityHidden(to: icon)
        }
    }
}

/// A Label's layout and the icon it shows.
@MainActor final class LabelState {
    let layout: IconTitleLayout
    var icon: ButtonContent.Icon?

    init(layout: IconTitleLayout) {
        self.layout = layout
    }
}
