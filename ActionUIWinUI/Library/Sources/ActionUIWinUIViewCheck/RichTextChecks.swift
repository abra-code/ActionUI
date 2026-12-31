// ActionUIWinUI/Library/Sources/ActionUIWinUIViewCheck/RichTextChecks.swift

import CWinUI
import FoundationEssentials
import RichText
@testable import RichTextWinUI

/// Two GIF images of 3 by 2 pixels, as files of their own, so nothing else has them in the cache.
@MainActor
func imageFiles(_ checks: ViewChecks) -> [URL] {
    let gif = Data(base64Encoded: "R0lGODlhAwACAIAAAP8AAAAAACwAAAAAAwACAAACAoRRADs=")!
    return ["one", "two"].compactMap { name in
        let url = URL(fileURLWithPath: checks.resultsFolder).appendingPathComponent("view-check-\(UUID().uuidString)-\(name).gif")
        do {
            try gif.write(to: url)
            return url
        } catch {
            checks.check(false, "an image file is written: \(error)")
            return nil
        }
    }
}

/// RichTextWinUIView.localImages, the rule RichTextGtkView has too.
@MainActor
func checkLocalImages(_ checks: ViewChecks) async {
    let files = imageFiles(checks)
    guard files.count == 2 else { return }
    defer {
        for file in files {
            try? FileManager.default.removeItem(at: file)
        }
    }
    func makeDocument(_ files: [URL]) -> RichTextDocument {
        RichTextDocument(markdown: files.map { "![A picture](\($0.absoluteString))" }.joined(separator: "\n\n"))
    }
    let document = makeDocument(files)
    func makeView() -> RichTextWinUIView? {
        let view = RichTextWinUIView { message, _ in checks.check(false, "no problem: \(message)") }
        checks.check(view != nil, "the view is made")
        return view
    }

    // The rule before the first show: one refused, one held for a click.
    guard let ruled = makeView() else { return }
    var asked: [String] = []
    ruled.localImages = { url in
        asked.append(url.lastPathComponent)
        return url.lastPathComponent == files[0].lastPathComponent ? .never : .onClick
    }
    ruled.show(document)
    await checks.show(ruled.object)
    checks.check(Set(asked) == Set(files.map(\.lastPathComponent)), "each local image is asked about: \(asked)")
    checks.check(ruled.images.count == 2, "the text has two images")
    guard ruled.images.count == 2 else { return }
    let (refused, held) = (ruled.images[0], ruled.images[1])
    checks.check(refused.placeholderText == "A picture\nNot loaded: a local file", "a refused image says so: \(refused.placeholderText)")
    checks.check(!refused.placeholderClicked(), "a click does not load a refused image")
    checks.check(held.placeholderText == "A picture\nClick to load the local file", "a held image waits: \(held.placeholderText)")
    checks.check(held.placeholderClicked(), "a click loads a held image")
    await checks.wait("the held image has loaded") { held.loaded != nil }
    checks.check(refused.loaded == nil, "the refused image has not")

    // The rule changes: what is refused now goes, though it is in the cache, and what is allowed now comes.
    ruled.localImages = { $0.lastPathComponent == files[0].lastPathComponent ? .automatic : .never }
    checks.check(held.loaded == nil, "an image refused later goes")
    checks.check(held.placeholderText == "A picture\nNot loaded: a local file", "its placeholder says so: \(held.placeholderText)")
    await checks.wait("an image allowed later loads") { refused.loaded != nil }
    await checks.render(ruled.object, "rich-text-local-images")
    // It has its place again, not the small picture's.
    await checks.wait("the placeholder has its size") { actionUIWinUIElementLayoutFrame(held.panel.pointer).height >= 120 }

    // Refused from the start, though in the cache now.
    guard let cached = makeView() else { return }
    cached.localImages = { _ in .never }
    cached.show(document)
    checks.check(cached.images.count == 2 && cached.images.allSatisfy { $0.loaded == nil },
                 "a refused image does not show from the cache")

    // Refused while it loads: images of their own, not in the cache yet, so the load is still running. The other one
    // loads meanwhile, and by the time it has, the refused one has arrived too.
    let fresh = imageFiles(checks)
    defer {
        for file in fresh {
            try? FileManager.default.removeItem(at: file)
        }
    }
    guard fresh.count == 2, let loading = makeView() else { return }
    loading.localImages = { _ in .automatic }
    loading.show(makeDocument(fresh))
    loading.localImages = { $0.lastPathComponent == fresh[0].lastPathComponent ? .never : .automatic }
    await checks.show(loading.object)
    await checks.wait("the image still allowed loads") { loading.images.count == 2 && loading.images[1].loaded != nil }
    await checks.pause(300)
    checks.check(loading.images.first?.loaded == nil, "an image refused while it loads does not show")

    // Without a rule local images load at once, whatever the rule for remote ones.
    guard let free = makeView() else { return }
    free.setRemoteImages(.never)
    free.show(document)
    await checks.show(free.object)
    await checks.wait("local images load without a rule") { free.images.count == 2 && free.images.allSatisfy { $0.loaded != nil } }
}

/// A file on another computer: nothing may ask for it before the click. The files are of this computer, by a path of the
/// kind that can name another one, so the checks connect to none.
@MainActor
func checkServerImages(_ checks: ViewChecks) async {
    let files = imageFiles(checks)
    defer {
        for file in files {
            try? FileManager.default.removeItem(at: file)
        }
    }
    let document = RichTextDocument(markdown: files.map {
        "![A picture](\($0.absoluteString.replacing("file:///", with: "file:////./")))"
    }.joined(separator: "\n\n"))
    func makeView() -> RichTextWinUIView? {
        let view = RichTextWinUIView { message, _ in checks.check(false, "no problem: \(message)") }
        checks.check(view != nil, "the view is made")
        return view
    }

    // Everything that keeps such a file from being fetched rests on this.
    checks.check(RichTextURLPolicy.isRemoteImage(URL(string: "file://server/share/a.png")!), "a file on another computer counts as remote")

    // By itself nothing is held. The images are in the cache then.
    guard files.count == 2, let free = makeView() else { return }
    free.show(document)
    await checks.show(free.object)
    await checks.wait("they load at once without a rule") { free.images.count == 2 && free.images.allSatisfy { $0.loaded != nil } }

    guard let held = makeView() else { return }
    // A host that lets an image from the web load at once has not said so of a file.
    var asked: [URL] = []
    held.setRemoteImageRule({ url in
        asked.append(url)
        return .automatic
    }, key: "all")
    held.setRemoteImages(.onClick)
    held.show(document)
    await checks.show(held.object)
    checks.check(asked.isEmpty, "the rule for images from the web is not asked about them: \(asked)")
    guard held.images.count == 2 else {
        checks.check(false, "the text has two images: \(held.images.count)")
        return
    }
    checks.check(held.images.allSatisfy { $0.loaded == nil }, "the cache is not asked before the click")
    checks.check(held.images[0].placeholderText == "A picture\nClick to load from another computer", "it says so: \(held.images[0].placeholderText)")
    checks.check(held.images[0].placeholderClicked(), "a click loads it")
    await checks.wait("it has loaded") { held.images[0].loaded != nil }
    held.setInert(true)
    held.setInert(false)
    await checks.wait("it stays when the text is built again") { held.images.count == 2 && held.images[0].loaded != nil }
    checks.check(held.images[1].loaded == nil, "and the other one still waits")

    // The host's rule holds for them too, and the stricter of the two.
    guard let refused = makeView() else { return }
    refused.localImages = { _ in .never }
    refused.show(document)
    checks.check(refused.images.count == 2 && refused.images.allSatisfy { $0.loaded == nil }, "a host can refuse them")
    checks.check(refused.images.first?.placeholderText == "A picture\nNot loaded: a file on another computer",
                 "it says so: \(refused.images.first?.placeholderText ?? "")")
    refused.setRemoteImages(.never)
    refused.localImages = { _ in .automatic }
    checks.check(refused.images.allSatisfy { $0.loaded == nil }, "and the rule for remote images holds beside it")
}

/// Addresses at which nothing listens: a picture that may load fails, one that is held waits, and no other computer is asked.
func imageAddress(_ name: String) -> String {
    "http://127.0.0.1:9/\(name).png"
}

/// RichTextWinUIView.setRemoteImageRule: the host's answer for single images from the web.
@MainActor
func checkImageRule(_ checks: ViewChecks) async {
    let document = RichTextDocument(markdown: ["named", "other"].map { "![A picture](\(imageAddress($0)))" }.joined(separator: "\n\n"))
    var asked: [String] = []
    /// Answers for one image, and leaves the other to the view's setting.
    func rule(_ name: String, _ answer: RichTextRemoteImages) -> @MainActor (URL) -> RichTextRemoteImages? {
        { url in
            asked.append(url.lastPathComponent)
            return url.lastPathComponent == "\(name).png" ? answer : nil
        }
    }
    func makeView() -> RichTextWinUIView? {
        let view = RichTextWinUIView { message, _ in checks.check(false, "no problem: \(message)") }
        checks.check(view != nil, "the view is made")
        return view
    }

    // One loads where the others wait for a click.
    guard let view = makeView() else { return }
    view.setRemoteImageRule(rule("named", .automatic), key: "named")
    view.setRemoteImages(.onClick)
    view.show(document)
    await checks.show(view.object)
    guard view.images.count == 2 else {
        checks.check(false, "the text has two images: \(view.images.count)")
        return
    }
    checks.check(Set(asked) == ["named.png", "other.png"], "each is asked about: \(asked)")
    await checks.wait("the named one is fetched without a click") { view.images[0].failed }
    checks.check(view.images[1].hold == .awaitingClick && !view.images[1].failed, "the other one waits: \(view.images[1].placeholderText)")
    checks.check(view.images[1].placeholderText == "A picture\nClick to load from 127.0.0.1", "it says where from: \(view.images[1].placeholderText)")

    // The key says whether a rule is another one.
    asked = []
    view.setRemoteImageRule(rule("other", .automatic), key: "named")
    checks.check(asked.isEmpty && view.images[1].hold == .awaitingClick, "a rule with the same key is not taken: \(asked)")
    view.setRemoteImageRule(rule("other", .automatic), key: "other")
    await checks.wait("one with another key is, and counts at once") { view.images[1].failed }

    // It can be stricter than the setting too, and without it the setting holds again.
    guard let strict = makeView() else { return }
    strict.setRemoteImageRule(rule("named", .never), key: "named")
    strict.setRemoteImages(.automatic)
    strict.show(document)
    await checks.show(strict.object)
    await checks.wait("the other one is fetched") { strict.images.count == 2 && strict.images[1].failed }
    checks.check(strict.images.first?.hold == .off && strict.images.first?.failed == false, "the named one is not")
    strict.setRemoteImageRule(nil, key: "")
    await checks.wait("without the rule it is") { strict.images.first?.failed == true }
}

/// A code block's card is in the view also where the text begins or ends with it.
@MainActor
func checkCodeCards(_ checks: ViewChecks) async {
    guard let view = RichTextWinUIView(log: { message, _ in checks.check(false, "no problem: \(message)") }) else {
        checks.check(false, "the view is made")
        return
    }
    await checks.show(view.object)
    for (text, cards) in [("```\nlet a = 1\n```", 1), ("```\nlet a = 1\n```\n\nText\n\n> ```\n> let b = 2\n> ```", 2)] {
        view.show(RichTextDocument(markdown: text))
        await checks.pause(200)
        let height = actionUIWinUIElementLayoutFrame(view.object).height
        let frames = view.shapes.map { actionUIWinUIElementLayoutFrame($0.pointer) }.filter { $0.width > 100 }
        checks.check(frames.count == cards, "\(cards) with a card: \(frames.count)")
        checks.check(frames.allSatisfy { $0.height > 20 && $0.y >= 0 && $0.y + $0.height <= height + 0.5 }, "in the view: \(frames), \(height)")
        let wanted = actionUIWinUIElementMeasure(view.object, ActionUIWinUISize(width: 400, height: .infinity)).height
        let end = frames.map { $0.y + $0.height }.max() ?? 0
        checks.check(abs(wanted - end) < 1, "and the view ends with the last one: \(wanted), \(end)")
    }
    await checks.render(view.object, "rich-text-code-cards")
}
