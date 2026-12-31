// Add-ons/ActionUIChat/ChatViewWinUI/ChatWinUIMarkdown.swift
/*
 Markdown in a row, drawn by RichText's view for WinUI. It can grow while it is shown. A streamed text is drawn anew at each
 piece, and drawing a long one takes a while, so the pieces are drawn at a pace that leaves the thread three quarters of
 its time.
*/

#if os(Windows)

import CWinUI
import Dispatch
import RichText
import RichTextWinUI
import WinSDK
import WinUISupport
@_spi(ChatViewHost) import ChatView

/// What the rows need of the view around them.
@MainActor
struct ChatWinUIContext {
    let log: WinUIProblemLog
    /// Opens a clicked link.
    let openLink: @MainActor (String) -> Void
}

@MainActor
final class ChatWinUIMarkdown {
    private let column: ChatWinUIColumn
    private let pictures: ChatPicturePolicy
    private let context: ChatWinUIContext
    /// The text, once there is some.
    private(set) var body: RichTextWinUIView?
    private var bodyObject: ShimObject?
    /// Stands for a text of which nothing has come yet, so its place has a height.
    private(set) var ellipsis: ShimObject?
    private(set) var shownText: String?
    /// What a screen reader says after the text: who speaks, where no label shows it.
    var hint: String?
    /// What a search has found in the text.
    var found: ChatWinUIFound? {
        didSet { body?.mark(found) }
    }
    private let pace = ChatWinUIPace()

    /// Puts what it shows into `column`.
    init(in column: ChatWinUIColumn, pictures: ChatPicturePolicy, context: ChatWinUIContext) {
        self.column = column
        self.pictures = pictures
        self.context = context
    }

    func show(_ message: ChatMessage) {
        if message.text.isEmpty, message.isStreaming {
            // The first text after the dots does not wait.
            pace.reset()
            showEllipsis()
        } else if message.text == shownText {
            pace.cancel()
        } else if message.isStreaming {
            pace.run { [weak self] in self?.showText(message.text) }
        } else {
            // The last text of an answer never waits.
            pace.cancel()
            showText(message.text)
        }
    }

    /// In place of the text's own menu. For what is made after this.
    var menu: ShimObject?

    func show(_ text: String) {
        if text != shownText {
            showText(text)
        }
    }

    /// Takes the text out of its place.
    func remove() {
        pace.cancel()
        for part in [ellipsis, bodyObject].compactMap({ $0 }) {
            column.remove(part)
        }
        (ellipsis, body, bodyObject, shownText) = (nil, nil, nil, nil)
    }

    private func showEllipsis() {
        // A restore can bring the message back with no text yet.
        if let bodyObject {
            column.remove(bodyObject)
            (body, self.bodyObject, shownText) = (nil, nil, nil)
        }
        guard ellipsis == nil, let label = try? ChatWinUIStyle.caption("\u{2026}") else {
            return
        }
        column.append(label)
        ellipsis = label
    }

    private func showText(_ markdown: String) {
        shownText = markdown
        if let ellipsis {
            column.remove(ellipsis)
            self.ellipsis = nil
        }
        let document = RichTextDocument(markdown: markdown)
        if let body {
            body.show(document)
            body.mark(found)
            return
        }
        // It has logged what went wrong.
        guard let made = RichTextWinUIView(log: context.log), let object = ShimObject(adopting: actionUIWinUIRetain(made.object)) else {
            return
        }
        made.setRemoteImageRule({ [pictures] in pictures.remoteMode(for: $0) }, key: "chat")
        made.setRemoteImages(pictures.remoteImages.richText)
        made.localImages = { [pictures] in pictures.mode(for: $0) }
        made.openLink = context.openLink
        made.show(document)
        made.mark(found)
        if let hint {
            _ = actionUIWinUIElementSetAccessibilityHint(made.accessibleObject, hint)
        }
        if let menu {
            _ = actionUIWinUIElementSetContextMenu(made.accessibleObject, menu.pointer, false)
        }
        column.append(object)
        (body, bodyObject) = (made, object)
    }
}

/// Runs what takes long at a pace: after each run a pause of three times the time this thread has worked since.
@MainActor
final class ChatWinUIPace {
    private var latest: (@MainActor () -> Void)?
    private var isWaiting = false
    /// Told apart from a pause that was canceled.
    private var turn = 0
    /// The clocks at the start of the last run, in milliseconds.
    private var last: (time: Int, work: Int)?

    /// However busy the thread is with other things, a run waits no longer than this.
    private static let longest = 1000

    /// Runs `work` now, or when the pause is over. Then only the latest of those that came meanwhile runs.
    func run(_ work: @escaping @MainActor () -> Void) {
        latest = work
        if !isWaiting {
            runOrWait()
        }
    }

    /// Drops what waits.
    func cancel() {
        latest = nil
        isWaiting = false
        turn += 1
    }

    /// Drops what waits, and lets the next one run at once.
    func reset() {
        cancel()
        last = nil
    }

    private func runOrWait() {
        guard let work = latest else {
            return
        }
        let now = Int(GetTickCount64())
        if let last {
            let pauseEnd = last.time + min(3 * (Self.workTime() - last.work), Self.longest)
            if now < pauseEnd {
                isWaiting = true
                let turn = turn
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(pauseEnd - now + 1)) { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.turn == turn else {
                            return
                        }
                        self.isWaiting = false
                        self.runOrWait()
                    }
                }
                return
            }
        }
        latest = nil
        last = (now, Self.workTime())
        work()
    }

    /// The processor time of this thread. Windows counts it in steps of about 16 ms.
    private static func workTime() -> Int {
        var (created, ended, kernel, user) = (FILETIME(), FILETIME(), FILETIME(), FILETIME())
        guard GetThreadTimes(GetCurrentThread(), &created, &ended, &kernel, &user) else {
            return 0
        }
        func milliseconds(_ time: FILETIME) -> Int {
            Int((UInt64(time.dwHighDateTime) << 32 | UInt64(time.dwLowDateTime)) / 10_000)
        }
        return milliseconds(kernel) + milliseconds(user)
    }
}

#endif
