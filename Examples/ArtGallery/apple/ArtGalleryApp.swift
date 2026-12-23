// Art Gallery - ActionUI example (iOS, iPadOS and macOS).
//
// The UI is JSON (../shared). ArtGallery.json is the shell, the same at every size: navigation, toolbar, and the
// loading and error states. It has two places for a part that is arranged differently in a wide and in a narrow
// window, and this file picks the part from the window's SIZE, never from the kind of device:
//
//   the wall       WallWide.json      or WallNarrow.json
//   one painting   PaintingWide.json  or PaintingNarrow.json
//
// Both arrangements use the same ids and actions, so nothing below asks which one is showing.

import SwiftUI
import ActionUI
import ActionUISwiftAdapter

/// The ids in ../shared.
private enum ID {
    static let stack = 1, wall = 2, painting = 3, spinner = 5, closed = 6
    static let subtitle = 10, pictures = 11
    static let picture = 20, artist = 21, title = 22, facts = 23, story = 24, strip = 25
    static let slideshow = 32, share = 33
}

@main
struct ArtGalleryApp: App {
    var body: some Scene {
        WindowGroup { GalleryView() }
            .defaultSize(width: 1280, height: 780)
    }
}

private struct GalleryView: View {
    @State private var window = GalleryWindow()

    var body: some View {
        window.view
            .onGeometryChange(for: CGSize.self) { $0.size } action: { window.arrange(for: $0) }
            .task { await window.load() }
            .onDisappear { window.stopSlideshow() }
    }
}

/// One window: its paintings, the one on show, and the slideshow.
@MainActor
private final class GalleryWindow {
    /// Weak: a window's GalleryWindow lives as long as SwiftUI keeps the window's state, and is released with it.
    private static var windows: [String: Weak] = [:]
    private static var actionsRegistered = false
    private struct Weak { weak var window: GalleryWindow? }
    private static let slideshowInterval = Duration.seconds(8)

    private let uuid = UUID().uuidString
    let view: AnyView

    private var paintings: [Painting] = []
    private var current = 0
    private var isLoading = false
    private var slideshow: Task<Void, Never>?
    private var wallName = "", paintingName = ""

    init() {
        guard let url = Bundle.main.url(forResource: "ArtGallery", withExtension: "json") else {
            view = AnyView(Text("ArtGallery.json is missing from the app"))
            return
        }
        Self.registerActions()
        view = AnyView(ActionUISwift.loadView(from: url, windowUUID: uuid, isContentView: true))
        Self.windows[uuid] = Weak(window: self)
    }

    deinit {
        // The window is gone: forget its UI model too, so a Mac that opens and closes windows keeps none of them.
        Task { @MainActor [uuid] in
            GalleryWindow.windows[uuid] = nil
            ActionUISwift.removeWindow(windowUUID: uuid)
        }
    }

    // MARK: Wide or narrow

    func arrange(for size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        // On its side, a window has room for the story beside its picture. An upright one does not, but a large one
        // (a tablet) still shows more of the wall as a row.
        let onItsSide = size.width >= 480 && size.width > size.height
        let wall = onItsSide || size.width >= 600 ? "WallWide.json" : "WallNarrow.json"
        let painting = onItsSide ? "PaintingWide.json" : "PaintingNarrow.json"
        // Each new part reports wall.loaded or painting.loaded, and is filled then.
        if wall != wallName {
            wallName = wall
            set(ID.wall, wall)
        }
        if painting != paintingName {
            paintingName = painting
            set(ID.painting, painting)
        }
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
        // Not filled here: each time the page is opened it is loaded afresh, and filled when it appears.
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

    // MARK: Filling the parts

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
        // Only the wide arrangement has the strip.
        if ActionUISwift.hasElement(windowUUID: uuid, viewID: ID.strip) {
            let rows = stripRange.map { [paintings[$0].thumbnailURL, $0 == current ? "true" : "false"] }
            ActionUISwift.setElementRows(windowUUID: uuid, viewID: ID.strip, rows: rows)
        }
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
