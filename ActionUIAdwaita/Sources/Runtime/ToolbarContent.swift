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
*/

import CAdwaita

@MainActor
enum ToolbarContent {
    /// Makes `content` the content of `toolbar`, an AdwToolbarView, clipped there; the content it
    /// replaces clips no more. Nil empties the toolbar view.
    static func set(_ toolbar: OpaquePointer, _ content: WidgetPointer?) {
        let current = adw_toolbar_view_get_content(toolbar)
        guard current != content else { return }
        if let current {
            gtk_widget_set_overflow(current, GTK_OVERFLOW_VISIBLE)
        }
        if let content {
            gtk_widget_set_overflow(content, GTK_OVERFLOW_HIDDEN)
        }
        adw_toolbar_view_set_content(toolbar, content)
    }
}
