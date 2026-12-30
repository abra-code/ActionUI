// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

// Tools.swift - the canned tools: ask_user (blocking), notify, show and close_window. Definitions
// and handlers side by side (the tools for agent-written ActionUI JSON, live windows and panels are
// in ToolsUI.swift); handlers parse arguments off the main actor and hop to it for anything
// that touches a window.

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import MCPStdio

/// Seconds a dialog waits by default before answering "timeout", and the most a call may ask for.
let defaultDialogTimeout = 3600.0
let maxDialogTimeout = 86400.0

func makeTools(host: WindowHost, label: String?) -> [MCPTool] {
    [askUserTool(host: host, label: label), pickPathTool(host: host, label: label),
     showTool(host: host, label: label), notifyTool(host: host, label: label), showUITool(host: host, label: label), validateUITool(host: host),
     waitTool(host: host), updateWindowTool(host: host), getValuesTool(host: host), screenshotTool(host: host),
     closeWindowTool(host: host), docsTool()]
}

/// "Requested by <client> - <label>": who asked for a window, not settable by a tool. It leads every
/// window's title (windowTitle) and shows with a panel's message and in a notice.
func provenance(clientName: String?, label: String?) -> String {
    var text = provenancePrefix + (clientName.map { oneLine($0, limit: maxClientNameLength) } ?? "an AI agent")
    if let label, !label.isEmpty { text += " - " + oneLine(label, limit: maxClientNameLength) }
    return text
}

private let provenancePrefix = "Requested by "

/// A window's title as the system shows it: who asked, then the agent's title ("claude-code: Report"),
/// or who asked alone when the agent gave no title. Window switchers, the Dock and the taskbar show
/// only a window's title, and cut a long one at its end: who asked comes first so it always shows,
/// and an agent's title cannot pass for another application's window. Who asked is shortened to
/// maxTitleClientLength characters there (provenance()'s line keeps the full name), and a kept
/// window's `sessionEnded` follows it. `provenance` is provenance()'s line.
func windowTitle(_ title: String, provenance: String, sessionEnded: Bool = false) -> String {
    let full = provenance.hasPrefix(provenancePrefix) ? String(provenance.dropFirst(provenancePrefix.count)) : provenance
    let who = oneLine(full, limit: maxTitleClientLength) + (sessionEnded ? KeptWindowSupport.subtitleSuffix : "")
    return title.isEmpty ? who : who + ": " + title
}

/// The longest who-asked part of a window's title ("claude-code", "claude-code - nightly"): a
/// title bar or a window switcher has room for it and the start of the agent's title.
let maxTitleClientLength = 24

/// The longest window or panel title an agent may set, and the longest client name or label in the
/// provenance line: a window's title and a panel's heading carry both, who asked first.
let maxAgentTitleLength = 80
let maxClientNameLength = 60

/// `text` on one line (newlines, tabs and other control characters become spaces, runs of spaces
/// one) and at most `limit` characters, the last three "..." when it was cut.
func oneLine(_ text: String, limit: Int) -> String {
    var line = ""
    var lastWasSpace = false
    for character in text {
        // Bidirectional embeddings, overrides and isolates (U+202A-202E, U+2066-2069) become spaces
        // too: where pieces are joined into one string, one would reverse the text after it.
        let isSpace = character.isWhitespace || character.unicodeScalars.contains {
            $0.properties.generalCategory == .control || (0x202A...0x202E).contains($0.value) || (0x2066...0x2069).contains($0.value)
        }
        if isSpace {
            if !lastWasSpace && !line.isEmpty { line.append(" ") }
            lastWasSpace = true
        } else {
            line.append(character)
            lastWasSpace = false
        }
    }
    while line.last == " " { line.removeLast() }
    guard line.count > limit else { return line }
    return String(line.prefix(max(0, limit - 3))) + "..."
}

/// The optional `keep` argument of show and show_ui.
func keepArgument(_ arguments: [String: JSONValue]) throws -> Bool {
    guard let value = arguments["keep"], value != .null else { return false }
    guard let keep = value.bool else { throw MCPToolError("'keep' must be a boolean") }
    if keep && !HostPlatform.keepsWindows {
        throw MCPToolError("'keep' is not available on \(HostPlatform.systemName) yet; a window closes when the session ends")
    }
    return keep
}

func requireGraphicalSession(_ host: WindowHost) async throws {
    guard await host.hasGraphicalSession else {
        throw MCPToolError("no graphical session: windows cannot be shown on this machine right now (remote or SSH session?)")
    }
}

// MARK: - ask_user

private func askUserTool(host: WindowHost, label: String?) -> MCPTool {
    let kinds = JSONValue.array(FieldKind.allCases.map { .string($0.rawValue) })
    let field: JSONValue = [
        "type": "object",
        "properties": [
            "key": ["type": "string", "description": "Name of this answer in the returned values."],
            "label": ["type": "string", "description": "Label shown to the user; defaults to key."],
            "kind": ["type": "string", "enum": kinds,
                     "description": "text (one line), multiline, number, integer, toggle (true/false), choice (one of options), multichoice (any number of options, as checkboxes; returns an array of option values), slider (number in min...max), date (YYYY-MM-DD). Default text."],
            "default": ["description": "Initial value: string, number, or boolean matching kind; for multichoice an array of option values."],
            "required": ["type": "boolean", "description": "The user cannot accept while this is empty (for multichoice: while nothing is checked)."],
            "placeholder": ["type": "string", "description": "Hint text for text, multiline, number, integer."],
            "options": ["type": "array", "description": "For choice and multichoice: strings, or {value, label} objects. multichoice: at most 50, values unique.",
                        "items": ["anyOf": [["type": "string"],
                                            ["type": "object",
                                             "properties": ["value": ["type": "string"], "label": ["type": "string"]],
                                             "required": ["value"], "additionalProperties": false]]]],
            "min": ["type": "number", "description": "For slider."],
            "max": ["type": "number", "description": "For slider."],
            "step": ["type": "number", "description": "For slider."],
        ],
        "required": ["key"],
        "additionalProperties": false,
    ]
    let input: JSONValue = [
        "type": "object",
        "properties": [
            "title": ["type": "string", "description": "Window title: what is being asked, in a few words."],
            "message": ["type": "string", "description": "Question or explanation shown above the fields, in Markdown: headings, lists, quotes, code blocks and tables are drawn as well as bold, italic, code and links. Remote (http and https) images in it are not loaded."],
            "fields": ["type": "array", "items": field, "description": "Input fields, top to bottom, at most 30. Omit for a plain confirmation."],
            "buttons": ["type": "array", "items": ["type": "string"],
                        "description": "Button titles, left to right. The last one is the default (Return). A button titled \"Cancel\" is bound to Escape and answers action \"cancel\". Default [\"Cancel\", \"OK\"]."],
            "width": ["type": "number", "description": "Dialog width in points, 320 to 1000. Default 460."],
            "timeout_s": ["type": "number", "description": "Seconds to wait before answering action \"timeout\". Default 3600."],
        ],
        "required": ["title"],
        "additionalProperties": false,
    ]
    let output: JSONValue = [
        "type": "object",
        "properties": [
            "action": ["type": "string", "enum": ["accept", "cancel", "timeout"]],
            "button": ["type": ["string", "null"], "description": "Title of the button pressed; null when the window was closed or timed out."],
            "values": ["type": "object", "description": "Present only for accept: field key to value."],
        ],
        "required": ["action", "button"],
    ]
    return MCPTool(
        name: "ask_user",
        title: "Ask the user",
        description: """
            Show a native \(HostPlatform.systemName) dialog with a message, optional input fields, and buttons, and wait \
            until the user answers. Returns {action, button, values}: action "accept" with the pressed \
            button and every field's value; "cancel" when the user pressed Cancel or closed the window; \
            "timeout". Use for questions that need the user's input or approval before you continue. \
            Blocks until the user answers; some clients move a long-running call to the background and \
            deliver the answer later. Do not ask for passwords or other secrets: answers are sent to you.
            """,
        inputSchema: input,
        outputSchema: output,
        annotations: ["readOnlyHint": true, "openWorldHint": false],
        heartbeatInterval: 15,
        takesTurns: true
    ) { arguments, context in
        let spec = try DialogSpec(arguments: arguments)
        let timeout = min(max(arguments["timeout_s"]?.double ?? defaultDialogTimeout, 1), maxDialogTimeout)
        try await requireGraphicalSession(host)
        let subtitle = provenance(clientName: context.clientName, label: label)
        // A call cancelled while it was being parsed must not flash a dialog on screen.
        try Task.checkCancellation()
        let windowID = try await host.beginDialog(spec: spec, subtitle: subtitle, timeout: timeout)
        context.endTurn()
        return .structured(await host.result(of: windowID))
    }
}

// MARK: - show

private func showTool(host: WindowHost, label: String?) -> MCPTool {
    let kinds = JSONValue.array(ContentKind.allCases.map { .string($0.rawValue) })
    #if os(Linux) || os(Windows)
    let kindText = "markdown (text; base for its relative image paths), text (plain monospaced text), file (path; shown by its type: Markdown formatted, CSV or TSV as a table, an image, audio or video, HTML or SVG as a web page, a .webloc or .url link file as the http(s) page it names, a PDF in a PDF viewer, other UTF-8 text as monospaced text, and any other file, RTF and Office documents among them, only by its icon, name, kind and size, with a button for the desktop's previewer where it has one), pdf (path), image (path or url), video (path or url), web (url, or HTML in text), diff (old_text or old_path against new_text or new_path), table (columns and rows), chart (chart)."
    let shows = "a markdown report, plain text, a file shown by its type, an image, a PDF, a video, a web page, a diff of two texts or files, a table, or a chart"
    let otherViews = "quicklook (a PDF), or information (only the file's icon, name, kind and size)"
    #else
    let kindText = "markdown (text; base for its relative image paths), text (plain monospaced text), file (path; shown by its type: Markdown formatted, CSV or TSV as a table, an image, audio or video, HTML or SVG as a web page, a .webloc or .url link file as the http(s) page it names, other UTF-8 text as monospaced text, anything else, PDF among them, with Quick Look), pdf (path; Quick Look), image (path or url), video (path or url), web (url, or HTML in text), diff (old_text or old_path against new_text or new_path), table (columns and rows), chart (chart)."
    let shows = "a markdown report, plain text, a file shown by its type (Quick Look for what has no better view), an image, a PDF, a video, a web page, a diff of two texts or files, a table, or a chart"
    let otherViews = "or quicklook"
    #endif
    #if os(Linux)
    let focus = "It takes the keyboard focus, as every new window does on \(HostPlatform.systemName)."
    #else
    let focus = "It does not take keyboard focus."
    #endif
    let properties: [String: JSONValue] = [
        "title": ["type": "string", "description": "Window title."],
        "kind": ["type": "string", "enum": kinds,
                 "description": .string(kindText)],
        "text": ["type": "string", "description": "Content for markdown (Markdown only: HTML tags such as <img> show as plain text), text, and web (HTML)."],
        "path": ["type": "string", "description": "Absolute path of a local file for image, pdf, file, video."],
        "url": ["type": "string", "description": "http(s) URL for image, video, web."],
        "base": ["type": "string", "description": "For markdown: absolute path of the folder that relative image paths in text resolve against (or of a file in it), such as the folder where you wrote the images the report shows."],
        "old_text": ["type": "string", "description": "For diff: the old (left) text."],
        "new_text": ["type": "string", "description": "For diff: the new (right) text."],
        "old_path": ["type": "string", "description": "For diff: absolute path of the old file, instead of old_text."],
        "new_path": ["type": "string", "description": "For diff: absolute path of the new file, instead of new_text."],
        "columns": ["type": "array", "items": ["type": "string"], "description": "For table: column headers."],
        "rows": ["type": "array", "description": "For table: rows, each an array of cells (strings or numbers), at most one per column.",
                 "items": ["type": "array", "items": ["type": ["string", "number", "boolean", "null"]]]],
        "chart": ["type": "object", "description": "For chart: the Chart element's description, {\"columns\", \"data\", \"content\", ...} (actionui_docs topic element, type Chart, or resource actionui://docs/elements/Chart). It gets the checks of show_ui. The window's Chart has id 1: replace the description with update_window properties {\"1\": {\"chart\": {...}}}, and replace or stream its data with update_window rows or append_rows {\"1\": [[...]]}, cells in column order."],
        "width": ["type": "number", "description": "Content width in points. Default 800."],
        "height": ["type": "number", "description": "Content height in points. Default 600."],
        "keep": ["type": "boolean", "description": "Keep the window open after this session ends (default false). Use it for content the user will want to read after you are done. The kept window is a copy that no longer reports to you."],
    ]
    let input: JSONValue = [
        "type": "object",
        "properties": .object(properties),
        "required": ["title", "kind"],
        "additionalProperties": false,
    ]
    let output: JSONValue = [
        "type": "object",
        "properties": ["window": ["type": "string", "description": "Window id for close_window."],
                       "warnings": ["type": "array", "items": ["type": "string"], "description": "For chart: problems in the description that did not stop it from showing."],
                       "shown_as": ["type": "string", "description": .string("For file: the view it is shown with: markdown, table, image, video, web, text, \(otherViews).")]],
        "required": ["window"],
    ]
    return MCPTool(
        name: "show",
        title: "Show content in a window",
        description: """
            Open a native \(HostPlatform.systemName) window that presents content to the user: \(shows). Returns \
            {window, warnings?} at once without waiting; the window stays open until the user closes it, you call \
            close_window, or this session ends (with keep: true, until the user closes it). \(focus) For a report \
            with images, write the images to a folder, pass it as base with markdown text, and put each image in \
            the text as ![alt](name.png): markdown shows HTML tags such as <img> as plain text, so to change an \
            image's size, resize the image file. For an HTML page with images or other files, write the page and \
            its files into one folder and show the page with kind file: it loads files beside and below it, not \
            from parent folders. HTML passed in text can use no local files.
            """,
        inputSchema: input,
        outputSchema: output,
        annotations: ["readOnlyHint": true, "openWorldHint": true],
        takesTurns: true
    ) { arguments, context in
        let spec = try ViewerSpec(arguments: arguments)
        let shownAs = spec.shownAs
        let keep = try keepArgument(arguments)
        try await requireGraphicalSession(host)
        let subtitle = provenance(clientName: context.clientName, label: label)
        let opened = try await host.openViewer(spec: spec, subtitle: subtitle, keep: keep)
        var result: [String: JSONValue] = ["window": .string(opened.id)]
        if !opened.warnings.isEmpty { result["warnings"] = .array(opened.warnings.map(JSONValue.string)) }
        if let shownAs { result["shown_as"] = .string(shownAs.rawValue) }
        return .structured(.object(result))
    }
}

// MARK: - notify

/// Seconds a notice stays by default, and the range a call may ask for.
let defaultNoticeDuration = 6.0
let noticeDurationRange = 2.0...60.0

private func notifyTool(host: WindowHost, label: String?) -> MCPTool {
    let input: JSONValue = [
        "type": "object",
        "properties": [
            "message": ["type": "string", "description": "The notice, one or two sentences. Markdown allowed. At most 1000 characters."],
            "title": ["type": "string", "description": "Optional bold first line. At most 1000 characters."],
            "duration_s": ["type": "number", "description": "Seconds on screen, 2 to 60. Default 6."],
        ],
        "required": ["message"],
        "additionalProperties": false,
    ]
    return MCPTool(
        name: "notify",
        title: "Show a short notice",
        description: HostPlatform.noticeDescription + """
             For anything the user must read carefully use show; for anything that needs an answer \
            use ask_user.
            """,
        inputSchema: input,
        outputSchema: ["type": "object", "properties": ["shown": ["type": "boolean"]], "required": ["shown"]],
        annotations: ["readOnlyHint": true, "openWorldHint": false]
    ) { arguments, context in
        guard let message = arguments["message"]?.string,
              !message.trimmed.isEmpty else {
            throw MCPToolError("'message' is required and must be a non-empty string")
        }
        guard message.count <= WindowHost.maxNoticeLength else {
            throw MCPToolError("'message' is longer than \(WindowHost.maxNoticeLength) characters; use show for long content")
        }
        if let title = arguments["title"], title != .null, title.string == nil {
            throw MCPToolError("'title' must be a string")
        }
        // The title wraps in the notice too; unbounded, it would push the notice off the screen.
        guard (arguments["title"]?.string?.count ?? 0) <= WindowHost.maxNoticeLength else {
            throw MCPToolError("'title' is longer than \(WindowHost.maxNoticeLength) characters")
        }
        let duration = min(max(arguments["duration_s"]?.double ?? defaultNoticeDuration, noticeDurationRange.lowerBound),
                           noticeDurationRange.upperBound)
        try await requireGraphicalSession(host)
        let subtitle = provenance(clientName: context.clientName, label: label)
        try await host.showNotice(title: arguments["title"]?.string, message: message, subtitle: subtitle, duration: duration)
        return .structured(["shown": true])
    }
}

// MARK: - close_window

private func closeWindowTool(host: WindowHost) -> MCPTool {
    let input: JSONValue = [
        "type": "object",
        "properties": ["window": ["type": "string", "description": "Window id returned by show."]],
        "required": ["window"],
        "additionalProperties": false,
    ]
    return MCPTool(
        name: "close_window",
        title: "Close a window",
        description: "Close a window opened by show. Returns {closed}: false when the user already closed it. Closing a waiting ask_user dialog answers it with action \"cancel\".",
        inputSchema: input,
        outputSchema: ["type": "object", "properties": ["closed": ["type": "boolean"]], "required": ["closed"]],
        annotations: ["readOnlyHint": false, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false]
    ) { arguments, _ in
        guard let windowID = arguments["window"]?.string else { throw MCPToolError("'window' is required") }
        let closed = await host.closeWindow(windowID)
        return .structured(["closed": .bool(closed)])
    }
}
