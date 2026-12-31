// Sources/Runtime/ToolbarContent.swift
/*
 The content of an AdwToolbarView ActionUI makes (a dialog's, a NavigationStack page's, a
 NavigationSplitView column's) is clipped to the space between the bars. libadwaita draws a toolbar
 view's bars after its content and without a background of their own, so a shadow on a view
 touching the header bar showed over the bar and its title. macOS draws the content under its
 title bar (measured on macOS 27: a shadow stops at the bar, a trace of one or two gray levels
 showing through its glass). A window's content is clipped already: it lies in a toast overlay,
 which clips (WindowAssembly).

 The clip is the content's own overflow, which takes in what the content draws itself (a
 ModifierBox draws its shadow in its snapshot, inside the clip; GTK 4.18 gtkwidget.c). The content
 is an element's outer box, allocated the whole space between the bars, whose overflow nothing else
 sets. It is clipped only while it is the toolbar view's content: a view that leaves (a
 NavigationStack's root screen, a column's view) clips no more, and draws its shadow in its next
 place.

 In a window whose content needs more height than the screen has (RenderNode.scrollsUnderHeaderBars),
 the content lies in a scrolled window, which clips it, and scrolls up and down between the bars.
*/

import CAdwaita

@MainActor
enum ToolbarContent {
    /// Marks the scrolled windows made here, and names what they scroll.
    @MainActor
    private final class Scrolled {
        let content: OwnedObject

        init(_ content: WidgetPointer) {
            self.content = OwnedObject(retaining: UnsafeMutableRawPointer(content))
        }
    }

    private static let scrolledKey = AttachKey<Scrolled>("actionui-toolbar-content")

    /// The content given to `toolbar`, also when it lies in a scrolled window.
    static func content(of toolbar: OpaquePointer) -> WidgetPointer? {
        guard let child = adw_toolbar_view_get_content(toolbar) else { return nil }
        return attached(on: child, key: scrolledKey)?.content.widget ?? child
    }

    /// Makes `content` the content of `toolbar`, an AdwToolbarView, clipped there, and with `scrolls`
    /// scrolled up and down when it does not fit; the content it replaces clips no more. Nil empties
    /// the toolbar view.
    static func set(_ toolbar: OpaquePointer, _ content: WidgetPointer?, scrolls: Bool = false) {
        let child = adw_toolbar_view_get_content(toolbar)
        let isScrolled = child.map { attached(on: $0, key: scrolledKey) != nil } ?? false
        let current = Self.content(of: toolbar)
        guard current != content || (content != nil && isScrolled != scrolls) else { return }
        // The content may move between the toolbar view and a scrolled window: kept meanwhile.
        let kept = content.map { OwnedObject(retaining: UnsafeMutableRawPointer($0)) }
        if let current {
            gtk_widget_set_overflow(current, GTK_OVERFLOW_VISIBLE)
        }
        if isScrolled, let child {
            gtk_scrolled_window_set_child(OpaquePointer(child), nil)
        }
        adw_toolbar_view_set_content(toolbar, nil)
        guard let kept else { return }
        gtk_widget_set_overflow(kept.widget, GTK_OVERFLOW_HIDDEN)
        guard scrolls else {
            adw_toolbar_view_set_content(toolbar, kept.widget)
            return
        }
        let scroller = gtk_scrolled_window_new()!
        gtk_scrolled_window_set_policy(OpaquePointer(scroller), GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC)
        gtk_scrolled_window_set_child(OpaquePointer(scroller), kept.widget)
        ViewportFocus.follow(scroller)
        attach(Scrolled(kept.widget), to: scroller, key: scrolledKey)
        adw_toolbar_view_set_content(toolbar, scroller)
    }
}
