// Sources/Runtime/NodeContent.swift
/*
 ActionUI content that an add-on's element shows in its own object: a description like the JSON's, which
 the element makes itself. QuickLook shows a file with the element that draws its type (Image,
 WebView, Table) this way. It is loaded into the window as a LoadableView's content is, with the
 element's own origin, so the trust policy gives it no more than the element has. As on Linux
 (ActionUIAdwaita/Sources/Runtime/NodeContent.swift); here the node keeps the layout of the content.
*/

import CWinUI

extension RenderNode {
    /// An empty object to show content in (showContent), to be the element's object or somewhere inside it, for `makeView`:
    /// a reference of the caller's own, as the shim's create functions return. It takes the size of its content, and grows
    /// when the content does. An element has one; a second call makes it anew. Nil when it could not be made (the shim's
    /// last error says why).
    public func makeContentView() -> OpaquePointer? {
        guard let stack = try? ZStackLayout() else { return nil }
        contentStack = stack
        return actionUIWinUIRetain(stack.panel.object.pointer)
    }

    /// Shows the content that `description` gives in the element's content object (makeContentView), in place of what it
    /// showed; nil shows nothing. For an add-on's `update`, when what the element shows has changed: the content's elements
    /// update themselves, so there is no need to call it again for the same content. An element shows one content at a
    /// time, and none beside children of its own from the JSON.
    ///
    /// The description has the keys of an element's JSON ("type", "properties", "children" and so on). It gives no ids, so
    /// it cannot meet those of the window, and its file paths are absolute.
    ///
    /// - Parameters:
    ///   - rows: the rows of a Table or a List at the root, which take them as state and not as a property.
    ///   - file: the path of the one file that a WebView at the root shows. The element has asked `readsLocalFile` about it.
    ///     Content that may read a file may not always open it in a WebView, and for this one the policy is asked again
    ///     about the read. The file can come from anywhere, so the WebView reaches no network, in trusted content too. A page
    ///     runs its scripts and has the files of its folder and of the folders in it, but no others. A web or mail link opens
    ///     in the user's browser or mail app when it is clicked.
    /// - Throws: ActionUIError for a description that is no element. The element then shows nothing.
    public func showContent(_ description: [String: Any]?, rows: [[String]]? = nil, file: String? = nil) throws {
        guard let description else {
            windowModel.removeSubViewModels(of: contentID)
            _ = syncChildren([])
            return
        }
        let element: ActionUIElement
        do {
            element = try windowModel.loadMadeSubView(from: description, rows: rows, file: file, parentID: contentID,
                                                      origin: LinkTrust.origin(self))
        } catch {
            _ = syncChildren([])
            throw error
        }
        _ = syncChildren([element])
    }

    /// Puts the content's node, or none, in the content object: after each of the element's updates, as its size limits and
    /// how it grows may have changed (the node is synced again then).
    func placeContent() {
        contentStack?.setItems(orderedChildren.compactMap { child in
            guard !child.takesNoPlace, let view = child.outerView else { return nil }
            return ZStackLayout.Item(view: view, expansion: child.expansion, cap: child.caps)
        })
    }

    /// The id the window keeps this node's content by.
    private var contentID: Int {
        guard model.templateContext != nil else { return element.id }
        let id = rowContentID ?? ActionUIElement.generateNegativeID()
        rowContentID = id
        return id
    }
}
