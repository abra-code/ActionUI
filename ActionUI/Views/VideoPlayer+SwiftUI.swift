// SwiftUI rendering of VideoPlayer; its portable part is in Core/Elements/VideoPlayer.swift.

import SwiftUI
import AVKit

extension VideoPlayer: ActionUISwiftUIRenderer {
    static func buildView(_ element: any ActionUIElementBase, _ model: ViewModel, _ windowUUID: String, _ properties: [String: Any], _ logger: any ActionUILogger) -> any SwiftUI.View {
        #if canImport(AVKit)
        let props = Props(properties)
        // Use viewModel.value if set, otherwise use initialValue
        let urlString = Self.initialValue(model) as? String ?? ""
        if let url = URL(string: urlString) {
            // The JSON names the address: a file: one must be a regular file, not a device or a
            // named pipe, which AVFoundation would read without end or wait on for good, as on Linux
            // and Android. A missing file goes on to AVFoundation, which reports it.
            if url.isFileURL, FileManager.default.fileExists(atPath: url.path),
               ActionUIContentLoader.regularFilePath(url) == nil {
                logger.log("VideoPlayer not playing '\(url.absoluteString)': \(url.path) is not a regular file", .error)
                return SwiftUI.Label("Not a regular file", systemImage: "exclamationmark.triangle")
            }
            // A file the element may not read (its content is less trusted) is not played. In a
            // template row the container asks (the row has no view model).
            if url.isFileURL, !ActionUIModel.shared.readsLocalFile(url.path, windowUUID: windowUUID, viewID: model.templateContext?.parentID ?? element.id) {
                return SwiftUI.Label("Not allowed", systemImage: "exclamationmark.triangle")
            }
            // Nor an address the trust policy does not let it play (less-trusted content: only web
            // addresses). Asked in the same way, by the template row's container in a row.
            if !url.isFileURL, !ActionUIModel.shared.allowsLoggingOnce(.playMedia(url), what: "playing \(url.absoluteString)",
                                                                       windowUUID: windowUUID, viewID: element.id, model: model) {
                return SwiftUI.Label("Not allowed", systemImage: "exclamationmark.triangle")
            }
            // A view of its own builds the AVKit player and keeps it between renders (VideoPlayerContent).
            return VideoPlayerContent(url: url, autoplay: props.autoplay)
        } else {
            logger.log("VideoPlayer missing or invalid URL, displaying error Label", .error)
            return SwiftUI.Label("Missing or invalid URL", systemImage: "exclamationmark.triangle")
        }
        #else
        logger.log("VideoPlayer requires AVKit, displaying error Label", .error)
        return SwiftUI.Label("VideoPlayer not supported on this platform", systemImage: "exclamationmark.triangle")
        #endif
    }
}

#if canImport(AVKit)
// SwiftUI view that constructs and owns the AVKit VideoPlayer.
//
// The AVPlayer is held in @State so it is created once and survives re-renders rather than being rebuilt.
//
// Because @State keeps its first value, a new URL written to the element's value would otherwise rebuild
// this struct around the old player and keep playing the first file. The URL is watched instead: a new one
// pauses the player and replaces its item, so the source changes while the player itself, and the volume,
// rate and AirPlay route chosen on it, stay.
private struct VideoPlayerContent: SwiftUI.View {
    let url: URL
    let autoplay: Bool?
    @State private var player: AVPlayer

    init(url: URL, autoplay: Bool?) {
        self.url = url
        self.autoplay = autoplay
        _player = State(initialValue: AVPlayer(url: url))
    }

    var body: some SwiftUI.View {
        AVKit.VideoPlayer(player: player)
            .onChange(of: url) { _, newURL in
                player.pause()
                player.replaceCurrentItem(with: AVPlayerItem(url: newURL))
            }
            .onAppear {
                guard let autoplay else { return }
                // Delay to allow the view to settle, matching the original timing.
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 100_000_000) // 0.1 seconds
                    if autoplay {
                        player.play()
                    } else {
                        player.pause()
                    }
                }
            }
    }
}
#endif
