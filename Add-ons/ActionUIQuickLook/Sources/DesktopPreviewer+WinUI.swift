// Add-ons/ActionUIQuickLook/Sources/DesktopPreviewer+WinUI.swift
/*
 The previews that Windows has for File Explorer's preview pane, the counterpart of DesktopPreviewer.swift: a program that is
 installed for a type of file can bring one (Office for its documents, Windows itself for fonts and RTF). Windows has no
 previewer that shows them in a window, so the shim opens one (Previewer.cpp). The program's part runs in another process.

 It has no part in a file that is a web page: a page would get the network there, which the element does not give it.
*/

#if os(Windows)

import CWinUI

@MainActor
enum DesktopPreviewer {
    enum Outcome {
        case shown
        /// Windows allows no preview of this file, which is from the internet or another computer.
        case blocked
        case failed
    }

    /// Whether Windows has a preview for the type of the file at `path`, by its name.
    static func shows(_ path: String) -> Bool {
        actionUIWinUIPreviewerShows(path)
    }

    /// Shows the file at `path` in a preview window, in place of the one there is. `finished` runs once at most, with a detail for
    /// the log: not when the user closes the window before the preview is there.
    static func show(_ path: String, _ isDark: Bool, _ finished: @escaping @MainActor (Outcome, String) -> Void) {
        let started = actionUIWinUIPreviewerShow(path, isDark, { context, outcome, detail in
            let call = context.map { Unmanaged<Call>.fromOpaque($0).takeUnretainedValue() }
            let detail = detail.map { String(cString: $0) } ?? ""
            let result: Outcome = outcome == ActionUIWinUIPreviewShown ? .shown : outcome == ActionUIWinUIPreviewBlocked ? .blocked : .failed
            MainActor.assumeIsolated { call?.finished(result, detail) }
        }, Unmanaged.passRetained(Call(finished)).toOpaque(), { context in
            context.map { Unmanaged<Call>.fromOpaque($0).release() }
        })
        if !started {
            var error = [CChar](repeating: 0, count: 512)
            _ = actionUIWinUICopyLastError(&error, error.count)
            finished(.failed, String(decoding: error.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
        }
    }

    private final class Call {
        let finished: @MainActor (Outcome, String) -> Void
        init(_ finished: @escaping @MainActor (Outcome, String) -> Void) { self.finished = finished }
    }
}

#endif
