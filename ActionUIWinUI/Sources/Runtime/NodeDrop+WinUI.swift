// Sources/Runtime/NodeDrop+WinUI.swift
/*
 onDropActionID on WinUI: the element's frame takes drops of the kinds its onDropTypes name (Apple's
 uniform type identifiers), as SwiftUI's onDrop(of:isTargeted:perform:) does and NodeDrop does on
 Linux. A drag from Explorer, another app or the app itself is accepted as a copy when it offers one
 of them; Windows shows any other drag refused.

 - Text types (public.text, public.plain-text, public.utf8-plain-text, public.utf16-plain-text)
   take dropped text; file types (public.file-url, public.folder, public.directory) take dropped
   files and folders, reported by their paths, as the SwiftUI renderer reads a provider (text, else
   a file URL's path). public.url takes files by their paths and a web link (a browser's address or
   link) as its URL; public.item takes all of these. Other types are logged once and take nothing.
 - Files are read before a link, a link before text: a file drag from Explorer also offers its paths
   as one text, which would otherwise give one item for all the files.
 - A drop fires onDropActionID with {"items": [String], "location": {"x", "y"}}, the point in the
   element's frame, as SwiftUI reports it.
 - A drag of a kind the element takes entering the frame fires onDropTargetedActionID with
   {"isTargeted": true}, leaving it (or dropping) with false, as SwiftUI's isTargeted binding
   changes.
 - As on Apple (a Task), the actions fire on the main queue's next turn; a drop's after its data has
   been read.
 - The frame is the box's group, as for onHover (NodeHover): exactly the frame, all of it. Its empty
   part takes drops through a clear background the group has only while a drag is in the window
   (actionUIWinUIElementOnDragInWindow), so a click there reaches what is behind it, as on macOS
   (measured on macOS 27). The element's overlay view takes drops too, as SwiftUI's onDrop covers it,
   with its points reported in the frame; a drag moving between them changes no targeted state.

 Only an element declaring onDropActionID and onDropTypes when its node is made takes drops; the
 kinds are the ones it declared then. The action ids are read at the drop.
*/

import CWinUI
import Dispatch

@MainActor
enum NodeDrop {
    private static var reportedTypes: Set<String> = []

    /// The kinds of drop (ActionUIWinUIDropKinds) Apple's type identifier `type` names on Windows, 0
    /// for one Windows does not take yet.
    static func kinds(_ type: String) -> Int32 {
        let text = Int32(ActionUIWinUIDropText.rawValue)
        let files = Int32(ActionUIWinUIDropFiles.rawValue)
        let links = Int32(ActionUIWinUIDropLinks.rawValue)
        switch type {
        case "public.text", "public.plain-text", "public.utf8-plain-text", "public.utf16-plain-text":
            return text
        case "public.file-url", "public.folder", "public.directory":
            return files
        case "public.url":
            return files | links
        case "public.item":
            return files | links | text
        default:
            return 0
        }
    }

    /// Makes `node`'s frame and its overlay view take drops when its element declares a drop. Called
    /// while the node is made, which may be in its parent's sync: the read is untracked.
    static func watch(_ node: RenderNode) {
        guard let drop = UntrackedReads.perform({ BaseModifiers(node.properties).drop }) else { return }
        var kinds: Int32 = 0
        for type in drop.types {
            let taken = Self.kinds(type)
            if taken == 0, reportedTypes.insert(type).inserted {
                ActionUIModel.shared.logger.log("onDrop: \(type) is not taken on Windows yet", .warning)
            }
            kinds |= taken
        }
        guard kinds != 0 else { return }
        var areas: [WinUIObject] = []
        if let box = node.box {
            // The group's empty part takes drops only while a drag is in the window: weakly, the
            // group's own watch holds this closure.
            WinUIEvents.connect(box.group.object, actionUIWinUIElementOnDragInWindow, "a drop's drag in the window") {
                [weak box] dragging in
                box?.keepsGroupDropArea = dragging
            }
            areas.append(box.group.object)
            if let overlay = box.overlayObject {
                areas.append(overlay)
            }
        } else if let view = node.view {
            areas.append(view)
        }
        guard let frame = areas.first else { return }
        let presence = AreaPresence { [weak node] targeted in
            guard let node, node.isAttached,
                  let actionID = UntrackedReads.perform({ BaseModifiers(node.properties).drop?.targetedActionID }),
                  !actionID.isEmpty else { return }
            fire(node, actionID, ["isTargeted": targeted])
        }
        for (index, area) in areas.enumerated() {
            let box = DropBox { [weak node] kind, x, y, items in
                switch kind {
                case ActionUIWinUIDropEventEntered:
                    presence.entered(index)
                case ActionUIWinUIDropEventLeft:
                    presence.left(index)
                default:
                    guard let node, node.isAttached,
                          let actionID = UntrackedReads.perform({ BaseModifiers(node.properties).drop?.actionID }),
                          !actionID.isEmpty else { return }
                    // The shim reported the drop once its data was read; the action on the next turn,
                    // as SwiftUI's Task.
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            guard node.isAttached else { return }
                            fire(node, actionID, ["items": items, "location": ["x": x, "y": y]])
                        }
                    }
                }
            }
            let context = Unmanaged.passRetained(box).toOpaque()
            // Points in the frame, the overlay's too. On failure the shim has already released the box.
            if !actionUIWinUIElementSetDropTarget(area.pointer, frame.pointer, kinds, fireDrop, context, releaseDrop) {
                ActionUIModel.shared.logger.log("onDrop: \(WinUIError.last("making the element a drop target"))", .error)
            }
        }
    }

    private static func fire(_ node: RenderNode, _ actionID: String, _ context: [String: Any]) {
        ActionUIModel.shared.actionHandler(actionID, windowUUID: node.windowModel.windowUUID, viewID: node.element.id,
                                           viewPartID: 0, context: context, origin: LinkTrust.origin(node))
    }
}

/// A drop target's handler (actionUIWinUIElementSetDropTarget), held by the shim as WinUIEvents' handlers
/// are: the event's kind and point, and its items copied out of the shim's strings.
@MainActor private final class DropBox {
    let action: @MainActor (ActionUIWinUIDropEventKind, Double, Double, [String]) -> Void

    init(_ action: @escaping @MainActor (ActionUIWinUIDropEventKind, Double, Double, [String]) -> Void) {
        self.action = action
    }
}

private let fireDrop: ActionUIWinUIDropCallback = { context, event in
    guard let context, let event else { return }
    let box = Unmanaged<DropBox>.fromOpaque(context).takeUnretainedValue()
    let kind = event.pointee.kind
    let x = event.pointee.x
    let y = event.pointee.y
    // Copied now: the strings are the shim's during the call only.
    var items: [String] = []
    if let pointers = event.pointee.items {
        for index in 0..<Int(max(event.pointee.count, 0)) {
            if let item = pointers[index] {
                items.append(String(cString: item))
            }
        }
    }
    MainActor.assumeIsolated {
        box.action(kind, x, y, items)
    }
}

private let releaseDrop: ActionUIWinUICallback = { context in
    guard let context else { return }
    Unmanaged<DropBox>.fromOpaque(context).release()
}
