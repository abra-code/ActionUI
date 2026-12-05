//
//  ActionUIWindowSize.swift
//  ActionUI
//
//  The size a macOS window opens at for ActionUI content. The hosts that make windows use it: the AppKit
//  host (ActionUIAppKitApplication) and the SwiftUI App shell (ActionUISwiftUIApplication), so a window
//  opens at the same size under both.
//

#if os(macOS)
import AppKit
import SwiftUI

@MainActor
public enum ActionUIWindowSize {
    /// The widest a window opens unless its content needs more: SwiftUI's WindowGroup opens 900
    /// points wide on macOS 27 whatever its content (measured), so a long line of text wraps
    /// instead of opening a window as wide as the line.
    public static let openingWidth: CGFloat = 900

    /// The size a window opens at when its content loads after the window opens (from an http or https
    /// address): SwiftUI WindowGroup's own default on macOS 27 (measured). Measuring such content would
    /// measure its loading view, a 32-point spinner, and open the window that small.
    public static let unmeasuredSize = NSSize(width: 900, height: 418)

    /// The layout size (the content area, without the titlebar) a window opens at for `view`: the
    /// content's fitting size, which a frame's ideal width and height set. Content wider than
    /// `openingWidth` opens at that width instead (`cappedSize`). Content that reports no size yet opens
    /// at 480 x 320.
    ///
    /// `controller` is the hosting controller that will show `view`, when the host made it already (the
    /// AppKit host measures the controller it puts in the window); else one is made to measure in.
    public static func openingSize(of view: AnyView, in controller: NSHostingController<AnyView>? = nil) -> NSSize {
        let controller = controller ?? NSHostingController(rootView: view)
        let fittingSize = controller.view.fittingSize
        if fittingSize.width > openingWidth {
            return cappedSize(of: view, in: controller)
        }
        return (fittingSize.width >= 10 && fittingSize.height >= 10)
            ? fittingSize
            : NSSize(width: 480, height: 320)
    }

    /// Sizes `window`, which already shows its content, so that its content area below the titlebar is
    /// `layoutSize`.
    ///
    /// The window's content view spans the titlebar (`.fullSizeContentView`: the AppKit host sets it, and
    /// a SwiftUI WindowGroup window always has it), so the titlebar's height is added. It can only be
    /// measured once the content is in the window: a layout pass makes sure a SwiftUI toolbar, which
    /// makes the titlebar taller, is in place first. It is measured in a window taller than any
    /// titlebar: contentLayoutRect's height stops at 0, so a window shorter than its own titlebar reports
    /// only part of it. `layoutSize` can be that short (a fitting size is accepted from 10 points up), and
    /// the window would then come out smaller than the layout it has to hold.
    public static func setOpeningSize(_ layoutSize: NSSize, of window: NSWindow) {
        window.setContentSize(NSSize(width: layoutSize.width, height: max(layoutSize.height, 200)))
        window.layoutIfNeeded()
        let titlebarHeight = max(0, window.frame.height - window.contentLayoutRect.height)
        window.setContentSize(NSSize(width: layoutSize.width, height: layoutSize.height + titlebarHeight))
    }

    /// The size a window opens at when its content is wider than openingWidth: that width, or the
    /// content's minimum when that is wider (offered openingWidth, the content reports the width it
    /// takes), and the content's ideal height at that width, so a long text wraps; both within the
    /// screen. The height is measured in a hosting view of its own, which is never shown: an
    /// unbounded height offered to the window's controller would make filling content (a Color) as
    /// tall as the offer, and a width constraint does not wrap text. A ScrollView's ideal height is
    /// its whole content's, hence the screen's limit.
    private static func cappedSize(of view: AnyView, in controller: NSHostingController<AnyView>) -> NSSize {
        let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        let minimum = controller.sizeThatFits(in: NSSize(width: openingWidth, height: 0)).width
        let width = min(max(openingWidth, minimum), screen.width)
        let measure = NSHostingView(rootView: view.fixedSize(horizontal: false, vertical: true).frame(width: width))
        return NSSize(width: width, height: min(measure.fittingSize.height, screen.height))
    }
}
#endif
