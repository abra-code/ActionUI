// One window of the gallery: what its actions do and what its elements show. The same file is in every app written in
// Swift, whatever the system: it reaches the UI only through ActionUISwift, by the ids in ../shared. The host (../apple,
// ../windows, ../linux) makes the window and loads ArtGallery.json into it.
//
// ArtGallery.json is the shell (navigation, toolbar, loading and error states), and it loads Wall.json and
// Painting.json, the two screens. Each screen has a wide and a narrow arrangement and picks one by its own size, so
// nothing below knows about sizes, devices or arrangements.

import Foundation
import ActionUISwiftAdapter

/// The ids in ../shared.
private enum ID {
    static let stack = 1, painting = 3, spinner = 5, closed = 6
    static let subtitle = 10, pictures = 11
    static let picture = 20, artist = 21, title = 22, facts = 23, story = 24, strip = 25
    static let slideshow = 32, share = 33
}

/// One window: its paintings, the one on show, and the slideshow.
@MainActor
final class GalleryWindow {
    /// Weak: the host keeps a window's GalleryWindow, and lets go of it with the window.
    private static var windows: [String: Weak] = [:]
    private static var actionsRegistered = false
    private struct Weak { weak var window: GalleryWindow? }
    private static let slideshowInterval = Duration.seconds(8)

    /// The name ActionUI knows the window by. The host loads ArtGallery.json into its window under this name.
    let uuid = UUID().uuidString

    private var paintings: [Painting] = []
    private var current = 0
    private var isLoading = false
    private var slideshow: Task<Void, Never>?

    init() {
        Self.registerActions()
        Self.windows[uuid] = Weak(window: self)
    }

    deinit {
        Task { @MainActor [uuid] in GalleryWindow.windows[uuid] = nil }
    }

    // MARK: Actions

    private static func registerActions() {
        guard !actionsRegistered else { return }
        actionsRegistered = true
        on("gallery.load") { window, _ in Task { await window.load() } }
        on("wall.loaded") { window, _ in window.fillWall() }
        on("painting.loaded") { window, _ in window.fillPainting() }
        on("painting.open") { window, row in window.open(row) }
        on("strip.open") { window, row in window.show(window.stripRange.lowerBound + row) }
        on("painting.previous") { window, _ in window.show(window.current - 1) }
        on("painting.next") { window, _ in window.show(window.current + 1) }
        on("painting.slideshow") { window, _ in window.toggleSlideshow() }
    }

    /// `row` is the index of the row for an action from a template row.
    private static func on(_ action: String, _ handler: @escaping @MainActor (GalleryWindow, Int) -> Void) {
        ActionUISwift.registerActionHandler(actionID: action) { _, uuid, _, row, _ in
            MainActor.assumeIsolated {
                if let window = windows[uuid]?.window { handler(window, row) }
            }
        }
    }

    func load() async {
        guard paintings.isEmpty, !isLoading else { return }
        isLoading = true
        setHidden(ID.closed, true)
        setHidden(ID.spinner, false)
        paintings = (try? await Gallery.load()) ?? []
        isLoading = false
        setHidden(ID.spinner, true)
        setHidden(ID.closed, !paintings.isEmpty)
        fillWall()
    }

    private func open(_ index: Int) {
        guard paintings.indices.contains(index) else { return }
        current = index
        // The first time, the page is not loaded yet: it is filled when it reports painting.loaded.
        if ActionUISwift.hasElement(windowUUID: uuid, viewID: ID.picture) { fillPainting() }
        ActionUISwift.setElementState(windowUUID: uuid, viewID: ID.stack, key: "navigationPath", value: [ID.painting])
    }

    /// Shows another painting, going around at both ends. By hand, it ends the slideshow.
    private func show(_ index: Int, bySlideshow: Bool = false) {
        guard !paintings.isEmpty else { return }
        if !bySlideshow { stopSlideshow() }
        current = (index + paintings.count) % paintings.count
        fillPainting()
    }

    // MARK: Slideshow

    private func toggleSlideshow() {
        if slideshow != nil {
            stopSlideshow()
            return
        }
        setProperty(ID.slideshow, "systemImage", "pause.fill")
        slideshow = Task { [weak self] in
            while true {
                try? await Task.sleep(for: Self.slideshowInterval)
                guard !Task.isCancelled, let self else { return }
                // Going back to the wall ends it.
                let path = ActionUISwift.getElementState(windowUUID: uuid, viewID: ID.stack, key: "navigationPath")
                guard let path = path as? [Int], !path.isEmpty else {
                    stopSlideshow()
                    return
                }
                show(current + 1, bySlideshow: true)
            }
        }
    }

    func stopSlideshow() {
        guard slideshow != nil else { return }
        slideshow?.cancel()
        slideshow = nil
        setProperty(ID.slideshow, "systemImage", "play.fill")
    }

    // MARK: Filling the screens

    private func fillWall() {
        guard !paintings.isEmpty else { return }
        set(ID.subtitle, "\(paintings.count) paintings from the Art Institute of Chicago")
        ActionUISwift.setElementRows(windowUUID: uuid, viewID: ID.pictures, rows: paintings.map {
            [$0.pictureURL, $0.artist, $0.title, $0.date]
        })
    }

    private func fillPainting() {
        guard paintings.indices.contains(current) else { return }
        let painting = paintings[current]
        set(ID.picture, painting.pictureURL)
        set(ID.artist, painting.artist.uppercased())
        set(ID.title, painting.title)
        set(ID.facts, [painting.date, painting.medium].filter { !$0.isEmpty }.joined(separator: "  -  "))
        set(ID.story, painting.story)
        setProperty(ID.share, "item", painting.pageURL)
        // Only the wide arrangement shows the strip, but it can be filled at any time.
        ActionUISwift.setElementRows(windowUUID: uuid, viewID: ID.strip, rows: stripRange.map {
            [paintings[$0].thumbnailURL, $0 == current ? "true" : "false"]
        })
    }

    /// The paintings in the strip: the current one and its neighbors.
    private var stripRange: Range<Int> {
        let count = min(9, paintings.count)
        let first = min(max(current - count / 2, 0), paintings.count - count)
        return first..<(first + count)
    }

    private func set(_ id: Int, _ value: String) {
        ActionUISwift.setElementValue(windowUUID: uuid, viewID: id, value: value)
    }

    private func setHidden(_ id: Int, _ hidden: Bool) {
        setProperty(id, "hidden", hidden)
    }

    private func setProperty(_ id: Int, _ name: String, _ value: Any) {
        ActionUISwift.setElementProperty(windowUUID: uuid, viewID: id, propertyName: name, value: value)
    }
}
