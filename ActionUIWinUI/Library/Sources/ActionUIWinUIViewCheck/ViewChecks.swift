// ActionUIWinUI/Library/Sources/ActionUIWinUIViewCheck/ViewChecks.swift
// Runs the groups of checks one after the other on WinUI's thread, which is the main actor's.

import CWinUI
import Dispatch
import WinUISupport

@MainActor
final class ViewChecks {
    typealias Group = @MainActor (ViewChecks) async -> Void

    let resultsFolder: String
    private let groups: [(name: String, run: Group)]
    private(set) var count = 0
    private(set) var failures = 0
    /// Whether every group has run.
    private(set) var isDone = false
    private var window: ShimObject?
    /// What the window shows, while it is open.
    private var content: ShimObject?

    init(resultsFolder: String, groups: [(name: String, run: Group)]) {
        self.resultsFolder = resultsFolder
        self.groups = groups
    }

    /// Main-actor work goes to libdispatch's main queue, which nothing runs while WinUI has the thread.
    private func runMainQueue() -> Bool {
        guard let handle = _dispatch_get_main_queue_handle_4CF() else {
            return false
        }
        return actionUIWinUIWatchHandle(handle, { _ in _dispatch_main_queue_callback_4CF(nil) }, nil)
    }

    func launched() {
        guard runMainQueue() else {
            print("check: running main-actor work failed: \(lastShimError())")
            actionUIWinUIQuit()
            return
        }
        Task { @MainActor in
            for group in groups {
                let before = failures
                await group.run(self)
                closeWindow()
                print("check: \(group.name): \(failures == before ? "passed" : "FAILED")")
            }
            isDone = true
            actionUIWinUIQuit()
        }
    }

    // MARK: - For the groups

    func check(_ holds: Bool, _ what: String, line: Int = #line) {
        count += 1
        if !holds {
            failures += 1
            print("check: line \(line): not so: \(what)")
        }
    }

    /// Waits until `condition` holds, for ten seconds at most, and checks that it did. It has to come true without help. Then the
    /// window's content is laid out, for what is read next.
    func wait(_ what: String, line: Int = #line, until condition: @MainActor () -> Bool) async {
        for _ in 0..<500 where !condition() {
            await sleep(20)
        }
        check(condition(), what, line: line)
        layOut()
    }

    /// Waits, and then has the window's content laid out.
    func pause(_ milliseconds: Int) async {
        await sleep(milliseconds)
        layOut()
    }

    /// A slow machine may not have drawn a frame since a view was added, and the view has no size until then.
    private func layOut() {
        if let content {
            _ = actionUIWinUIElementUpdateLayout(content.pointer)
        }
    }

    private func sleep(_ milliseconds: Int) async {
        await withCheckedContinuation { done in
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(milliseconds)) { done.resume() }
        }
    }

    /// Shows `content` in a new window past the edge of every screen, in place of the one before.
    func show(_ content: OpaquePointer, width: Double = 480, height: Double = 400) async {
        closeWindow()
        guard let window = ShimObject(adopting: actionUIWinUIWindowCreate()),
              actionUIWinUIWindowPlaceOffscreen(window.pointer),
              actionUIWinUIWindowSetContentSize(window.pointer, width, height),
              actionUIWinUIWindowSetContent(window.pointer, content),
              actionUIWinUIWindowShowInactive(window.pointer) else {
            check(false, "the window shows: \(lastShimError())")
            return
        }
        self.window = window
        self.content = ShimObject(adopting: actionUIWinUIRetain(content))
        await wait("the view is laid out") { actionUIWinUIElementLayoutFrame(content).width > 0 }
    }

    /// Takes `content` out of the window and puts it back in the same turn, as a host does that adds its views again.
    func putBack(_ content: OpaquePointer) {
        guard let window else {
            return
        }
        _ = actionUIWinUIWindowSetContent(window.pointer, nil)
        check(actionUIWinUIWindowSetContent(window.pointer, content), "the content is put back: \(lastShimError())")
    }

    func closeWindow() {
        if let window {
            _ = actionUIWinUIWindowSetContent(window.pointer, nil)
            _ = actionUIWinUIWindowClose(window.pointer)
        }
        window = nil
        content = nil
    }

    /// Takes a picture of `element`, for a person to look at.
    func render(_ element: OpaquePointer, _ name: String) async {
        let path = "\(resultsFolder)\\view-check-\(name).png"
        let succeeded = await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
            let context = Unmanaged.passRetained(Waiting(done)).toOpaque()
            let started = actionUIWinUIRenderToPNG(element, path, { context, succeeded in
                Unmanaged<Waiting>.fromOpaque(context!).takeRetainedValue().done.resume(returning: succeeded)
            }, context)
            if !started {
                Unmanaged<Waiting>.fromOpaque(context).takeRetainedValue().done.resume(returning: false)
            }
        }
        check(succeeded, "the picture \(name) is taken: \(succeeded ? "" : lastShimError())")
    }

    private final class Waiting: Sendable {
        let done: CheckedContinuation<Bool, Never>
        init(_ done: CheckedContinuation<Bool, Never>) { self.done = done }
    }
}
