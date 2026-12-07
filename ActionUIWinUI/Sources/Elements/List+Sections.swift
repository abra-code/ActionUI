// Sources/Elements/List+Sections.swift
/*
 A Section or a Group among a List's children on WinUI: its children are the List's own rows, as SwiftUI
 makes them (measured on macOS 27 for the Linux renderer, List+Sections.swift there): each child is a row
 of its own, at the row's leading edge and selectable by its id, and a Section's header is a line of text
 above its first row. A Group adds its rows with nothing between them.

 - The Section (or Group) keeps its children's nodes but leaves their boxes out of its own column: it
   lists them here (ListSectionRow) and the List puts each in a row (List.placeRows), after the Section
   has synced (a new child syncs after its parent) and whenever its content changes. A Group's rows are
   the boxes it puts around its children, with the Group's modifiers, as in a stack.
 - A Section's header is the Section's own box, holding only its header text, in a row of its own that
   takes no pointer input and no keyboard focus (actionUIWinUIListAppendHeader), so it is not chosen; a
   selection the keyboard still moves onto it goes back to the row selected before. WinUI's ListView has
   no header of a row, as GTK's list box has.
 - A template Section's rows all have the template's element id, so a value naming that id selects the
   first of them.

 Not yet: the header looks like a row's text (macOS draws it smaller, bold, in the secondary color), and a
 row background (listRowBackground) and row insets reach it as they reach the rows; the box of a Group, or
 of a Section with no header, is not shown, so its own onAppearActionID and onDisappearActionID do not
 fire; accessibility tools do not read the header row as a heading (a heading level on the row's
 container does not reach the row they read); a Section's modifiers reach none of its rows (as in a
 stack: Section+WinUI.swift, Not yet); a Section or Group inside a Section or Group of the List is laid
 out as in a stack, in one row.
*/

import CWinUI

/// A row a Section or a Group among a List's children gives the List: a child's node and the box shown.
@MainActor struct ListSectionRow {
    weak var node: RenderNode?
    let view: WinUIObject
}

@MainActor
enum ListSections {
    /// True when `node` is a Section or a Group whose children are a List's rows: one of the children of a
    /// List in the children form, not a background or overlay view nor a toolbar item's content.
    static func makesRows(_ node: RenderNode) -> Bool {
        guard node.state is SectionState || node.state is GroupState, !node.isDecoration,
              let parent = node.parent, (parent.state as? ListState)?.mode == .children else { return false }
        return parent.orderedChildren.contains { $0 === node }
    }

    /// What `node` (a Section or Group that makesRows) shows as the List's rows: the header row (a Section's
    /// box, when it shows a header) and the child rows, in order.
    static func rows(of node: RenderNode) -> (header: WinUIObject?, rows: [ListSectionRow]) {
        if let section = node.state as? SectionState {
            let header = (section.shownHeader ?? "").isEmpty ? nil : node.outerView
            return (header, section.listRows)
        }
        if let group = node.state as? GroupState {
            return (nil, group.listRows)
        }
        return (nil, [])
    }

    /// Has the List that `node` (a Section or Group that makesRows) is in place its rows again. Untracked:
    /// what placeRows reads is the List's (its children, its value), and the List's own sync tracks it;
    /// tracked here, every selection change would sync each Section of the List again.
    static func placeRows(of node: RenderNode) {
        guard let list = node.parent else { return }
        UntrackedReads.perform { List.placeRows(list) }
    }
}
