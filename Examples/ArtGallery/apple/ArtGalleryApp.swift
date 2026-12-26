// Art Gallery - ActionUI example: the app for iOS, iPadOS and macOS.
//
// The UI is JSON (../shared), and what it does is in ../swift, which the Windows app shares. This file is only the
// SwiftUI app around them.

import SwiftUI
import ActionUI
import ActionUISwiftAdapter

@main
struct ArtGalleryApp: App {
    var body: some Scene {
        WindowGroup { GalleryView() }
            .defaultSize(width: 1280, height: 780)
    }
}

private struct GalleryView: View {
    @State private var content = WindowContent()

    var body: some View {
        content.view
            .task { await content.gallery.load() }
            .onDisappear { content.gallery.stopSlideshow() }
    }
}

/// A window's gallery and the view of its UI. SwiftUI keeps it as long as it keeps the window's state.
@MainActor
private final class WindowContent {
    let gallery = GalleryWindow()
    let view: AnyView

    init() {
        guard let url = Bundle.main.url(forResource: "ArtGallery", withExtension: "json") else {
            view = AnyView(Text("ArtGallery.json is missing from the app"))
            return
        }
        view = AnyView(ActionUISwift.loadView(from: url, windowUUID: gallery.uuid, isContentView: true))
    }

    deinit {
        // The window is gone: forget its UI model too, so a Mac that opens and closes windows keeps none of them.
        Task { @MainActor [uuid = gallery.uuid] in ActionUISwift.removeWindow(windowUUID: uuid) }
    }
}
