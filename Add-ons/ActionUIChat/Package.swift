// swift-tools-version: 6.0
//
// ActionUIChat - an optional ActionUI add-on, packaged as a Swift package.
//
// The products are static libraries that compile against ActionUI's public API. They do NOT
// embed ActionUI: SPM builds ActionUI once and the host app links it, so the add-on only
// references ActionUI's symbols (resolved at the host's final link) - the same "compile
// against, do not link" relationship the standalone xcodegen project expresses with
// link: false.
//
// The chat implementation itself lives in the standalone ChatView package (a sibling repo):
// the component owns the transcript, store, transports, and views. This add-on is the thin
// ActionUI wrapper: the `Chat` element (JSON properties -> ChatConfiguration, action-ID
// callbacks via the component's host-event sink, states["content"] / states["config"]
// exposure through ChatContentSource) plus per-transport register shims that preserve the
// established module split:
//   - ActionUIChatCore  - the `Chat` element glue; re-exports ChatView (the component).
//   - ActionUIChatACP   - registers the component's ACP transports: `"protocol": "acp"` (macOS, the
//                         agent is a subprocess) and `"protocol": "acp-remote"` (every platform, the
//                         agent lives on another machine behind a chatview-acp-bridge).
//   - ActionUIChatOpenAI - registers the OpenAI SSE transport: `"protocol": "openai-sse"`.
//   - ActionUIChat      - the umbrella: depends on Core + every bundled transport shim; its
//                         register() wires them all, preserving the single-import experience.
// A host links a transport module and calls its register() to make that protocol available;
// the strong reference from register() is what pulls the module's archive in at link time.
//
// On Linux the package has the same modules: the GTK element (Chat+Adwaita.swift) over the same ChatView package, whose
// GTK view draws the conversation, and the transports without "acp", which starts a program. The two that use the
// network need libsoup 3; a host that links ActionUIChatCore alone does not. It links ActionUI's ActionUIStatic product:
// one process has one Swift runtime. It has no Documentation target there: Bundle.module needs full Foundation, and with
// it ICU's data, which the Linux build leaves out.
//
// On Windows it is as on Linux: the WinUI element (Chat+WinUI.swift) over a view of its own target (ChatViewWinUI), drawn
// through the shim's C functions (ActionUI's CWinUI product) from the ChatView package's store. The view does not use
// ActionUI. The network transports use Windows' own HTTP library. ActionUI.dll links the add-on (ActionUIWinUI/Library),
// and the view's checks are there too (ActionUIWinUIViewCheck).

import PackageDescription

#if os(Linux)
let package = Package(
    name: "ActionUIChat",
    products: [
        .library(name: "ActionUIChat", targets: ["ActionUIChat"]),
        .library(name: "ActionUIChatCore", targets: ["ActionUIChatCore"]),
        .library(name: "ActionUIChatACP", targets: ["ActionUIChatACP"]),
        .library(name: "ActionUIChatOpenAI", targets: ["ActionUIChatOpenAI"]),
    ],
    dependencies: [
        .package(path: "../.."),   // the ActionUI package at the repo root
        // 0.8.11 gives the demo chats new IDs after a restored chat.
        // 0.8.10 lets the host open a link its own way. 0.8.9 has the avatars' own setting and the rule for single web
        // pictures, and requires RichText 0.7.7.
        // 0.8.8 keeps the rows in their place while the list changes. 0.8.7 requires RichText 0.7.1. 0.8.5 draws a chat
        // between people on Linux, and has a find bar there.
        // 0.8.4 does without the full Foundation on Linux, whose Unicode data would add 30 MB to a program, and draws
        // pictures and the changes of a file. 0.8.3 requires RichText 0.6.6.
        .package(url: "https://github.com/abra-code/ChatView", from: "0.8.11"),
    ],
    targets: [
        .target(
            name: "ActionUIChatCore",
            dependencies: [
                .product(name: "ActionUIStatic", package: "ActionUI"),
                .product(name: "CAdwaita", package: "ActionUI"),
                .product(name: "ChatView", package: "ChatView"),
            ],
            path: "Sources/Core",
            exclude: ["Chat.swift"]   // the SwiftUI element
        ),
        .target(
            name: "ActionUIChatACP",
            dependencies: ["ActionUIChatCore", .product(name: "ChatViewACP", package: "ChatView")],
            path: "Sources/ACP"
        ),
        .target(
            name: "ActionUIChatOpenAI",
            dependencies: ["ActionUIChatCore", .product(name: "ChatViewOpenAI", package: "ChatView")],
            path: "Sources/OpenAI"
        ),
        .target(
            name: "ActionUIChat",
            dependencies: ["ActionUIChatCore", "ActionUIChatACP", "ActionUIChatOpenAI"],
            path: "Sources/Umbrella"
        ),
        .testTarget(
            name: "ActionUIChatTests",
            dependencies: [
                "ActionUIChat",
                "ActionUIChatCore",
                .product(name: "ActionUIStatic", package: "ActionUI"),
                .product(name: "ActionUIAdwaitaApplication", package: "ActionUI"),
                .product(name: "CAdwaita", package: "ActionUI"),
                .product(name: "ChatView", package: "ChatView"),
            ],
            path: "Tests"
        ),
    ]
)
#elseif os(Windows)
let package = Package(
    name: "ActionUIChat",
    products: [
        .library(name: "ActionUIChat", targets: ["ActionUIChat"]),
        .library(name: "ActionUIChatCore", targets: ["ActionUIChatCore"]),
        .library(name: "ActionUIChatACP", targets: ["ActionUIChatACP"]),
        .library(name: "ActionUIChatOpenAI", targets: ["ActionUIChatOpenAI"]),
        // The view alone, for a program without ActionUI's elements.
        .library(name: "ChatViewWinUI", targets: ["ChatViewWinUI"]),
    ],
    dependencies: [
        .package(path: "../.."),   // the ActionUI package at the repo root
        .package(path: "../ActionUIRichText"),   // its view for WinUI draws the Markdown
        .package(path: "../ActionUIDiff"),   // and this one's the changes of a tool call
        // 0.8.6 has the interface for a view outside the package, and the network transports on Windows. 0.8.7 does not ask
        // the image cache about a file on another computer before the click. 0.8.8 is the same here.
        .package(url: "https://github.com/abra-code/ChatView", from: "0.8.11"),
        // The versions are ChatView's to say.
        .package(url: "https://github.com/abra-code/RichText", from: "0.7.7"),
        .package(url: "https://github.com/abra-code/DiffView", from: "0.5.0"),
        .package(url: "https://github.com/abra-code/AsyncImageCache", from: "0.2.8"),
    ],
    targets: [
        // ChatView's view for WinUI, without ActionUI: it must not depend on ActionUIStatic.
        .target(
            name: "ChatViewWinUI",
            dependencies: [
                .product(name: "CWinUI", package: "ActionUI"),
                .product(name: "WinUISupport", package: "ActionUI"),
                .product(name: "RichTextWinUI", package: "ActionUIRichText"),
                .product(name: "ChatView", package: "ChatView"),
                .product(name: "RichText", package: "RichText"),
                .product(name: "DiffViewWinUI", package: "ActionUIDiff"),
                .product(name: "DiffView", package: "DiffView"),
                .product(name: "AsyncImageCache", package: "AsyncImageCache"),
            ],
            path: "ChatViewWinUI"
        ),
        .target(
            name: "ActionUIChatCore",
            dependencies: [
                "ChatViewWinUI",
                .product(name: "ActionUIStatic", package: "ActionUI"),
                .product(name: "CWinUI", package: "ActionUI"),
                .product(name: "ChatView", package: "ChatView"),
            ],
            path: "Sources/Core",
            exclude: ["Chat.swift"]   // the SwiftUI element
        ),
        .target(
            name: "ActionUIChatACP",
            dependencies: ["ActionUIChatCore", .product(name: "ChatViewACP", package: "ChatView")],
            path: "Sources/ACP"
        ),
        .target(
            name: "ActionUIChatOpenAI",
            dependencies: ["ActionUIChatCore", .product(name: "ChatViewOpenAI", package: "ChatView")],
            path: "Sources/OpenAI"
        ),
        .target(
            name: "ActionUIChat",
            dependencies: ["ActionUIChatCore", "ActionUIChatACP", "ActionUIChatOpenAI"],
            path: "Sources/Umbrella"
        ),
    ]
)
#else
let package = Package(
    name: "ActionUIChat",
    platforms: [
        .macOS("14.6"),
        .iOS("17.6"),
        .visionOS("2.6"),
    ],
    products: [
        // The umbrella: element + every bundled transport, one import, one register(). The
        // default product for a host that just wants "everything the add-on ships".
        .library(name: "ActionUIChat", targets: ["ActionUIChat"]),
        // Core only: the element + the component (with its built-in `local` / `local-p2p`
        // transports and the registry). A host links this plus the transport modules it wants.
        .library(name: "ActionUIChatCore", targets: ["ActionUIChatCore"]),
        // The ACP transport shim (add on top of Core for `"protocol": "acp"` / `"acp-remote"`).
        .library(name: "ActionUIChatACP", targets: ["ActionUIChatACP"]),
        // The OpenAI SSE transport shim (add on top of Core for `"protocol": "openai-sse"`).
        .library(name: "ActionUIChatOpenAI", targets: ["ActionUIChatOpenAI"]),
        // Resource-only docs product, mirroring core ActionUIDocumentation. A client that links
        // this gets the add-on's schema doc + insert template copied into its bundle.
        .library(name: "ActionUIChatDocumentation", targets: ["ActionUIChatDocumentation"]),
    ],
    dependencies: [
        .package(path: "../.."),                // the ActionUI package at the repo root
        // The standalone chat component in its own repo (github.com/abra-code), which itself
        // depends on RichText, AsyncImageCache, and DiffView. Consumed as a versioned release.
        // 0.2.6 WAS the floor (see 0.4.0 below, which supersedes it), and it was a hard one: it was
        // the actual fix for the AppKit layout-loop crash that kills the host app mid-answer, after
        // three releases that were not. The cause is a scroller-width loop - a legacy
        // (non-overlay) vertical scroller takes 17pt from the content, so when the transcript's
        // height lands within a line of the viewport's, showing the scroller rewraps the rows enough
        // to make it unnecessary and hiding it makes it necessary again, forever. 0.2.6 reserves the
        // scroller so the content width cannot change. Note that 0.2.1, 0.2.3 and 0.2.5 were each
        // committed as the fix for this same crash and none of them were: they all addressed who
        // issues the scroll, and the loop runs with no scroll in flight at all.
        // Also carries 0.2.4 (the transcript no longer scrolls the reader back) and 0.2.2 (the
        // composer grows with its content under both submit policies).
        //
        // 0.4.5 is now the floor, and 0.4.0 is where the reason for it starts. 0.4.0 is hard for the
        // same reason 0.2.6 was - it undoes a
        // regression 0.2.6 itself introduced. That release replaced the transcript's scroll-to-bottom
        // maximum with `constrainBoundsRect(y: .greatestFiniteMagnitude)`, which does not clamp: it
        // returns the proposed size with the origin zeroed, so the maximum came back 0.0 on every
        // sample and the follow became a no-op that still reported success - suppressing the
        // ScrollViewProxy fallback. Every build from 0.2.6 through 0.3.0 leaves the transcript frozen
        // at the top of a streaming answer. Do not lower this floor to pick up an older fix.
        //
        // 0.4.5 adds the Kotlin/Android side of `acp-remote` plus two Swift fixes in the component's
        // ACP sources, both internal (so the bump is API-compatible with 0.4.0) and both worth having
        // in any host that registers `acp-remote`: the remote socket now installs a delegate that
        // refuses redirects on the WebSocket upgrade - the bridge token rides in the `initialize`
        // params, where no header-stripping rule protects it, so a followed 3xx hands a
        // code-execution credential to the redirect target, in cleartext if it says `ws://` - and the
        // reconnect loop now checks and clears its latch under one lock acquisition, closing a gap
        // where a socket dropping between the two saw the task still latched, declined to schedule a
        // new loop, and left the transport reconnecting forever with nothing running to reconnect it.
        //
        // 0.5.4 is now the floor, for the context indicator rather than for a crash. The append
        // channel decided whether the agent's context had gone stale by comparing the WHOLE
        // transcript against a snapshot that only advances at a prime, a restore and the END of a
        // turn - so mid-turn that snapshot is stale by construction (it does not hold the optimistic
        // message send() just appended) and ANY item appended while a turn was in flight read as a
        // divergence. A host appending a session marker as the first answer streamed therefore lit
        // "Context on next message" in a brand-new chat, and the state stuck: trackContextAfterTurn
        // nils the snapshot at that turn's end, so the next send re-primed the whole conversation
        // for nothing. Any host that uses states["append"] at all wants this - a host that appends
        // only between turns is unaffected either way.
        //
        // 0.5.5 raises the floor again, for states["lead"] - a channel that HOLDS items until the
        // user sends and then places them in front of that message. A host cannot arrange that with
        // states["append"]: it learns a message exists when the entry finalizes, by which time the
        // message has been on screen since the user pressed Return, so a marker naming the model it
        // was sent INTO lands underneath it. Appending EARLY, when the conversation was displayed,
        // is the other half of the trap - it announces a resume in every conversation the user only
        // reads. A host that never sets states["lead"] is unaffected; one that does needs 0.5.5,
        // where an older component would simply ignore the key and show nothing at all.
        //
        // 0.6 adds find in conversation: the "showFindBar" property (the transcript bar), states["search"]
        // (a host's term, lit in the conversation), and ChatSearch for a host that searches saved
        // transcripts it never renders. A host below it has none of the three, and the element ignores
        // the "showFindBar" key and the "search" state without complaint.
        //
        // 0.6.3 adds the "remoteImages" property (when images in message Markdown are fetched). Below it
        // the key would be ignored and every image fetched, so the floor is a security floor.
        //
        // 0.6.4 adds the "acp" transport's "sessionConfig" (options set right after session/new, and a
        // value the agent does not take fails the start). Below it the key would be ignored and the agent
        // would start in its default permission mode, so this floor is one too.
        //
        // 0.6.5 requires AsyncImageCache 0.2.3, which refuses an image that declares too large a size, and
        // RichText 0.4.0.
        //
        // 0.7.0 requires RichText 0.6.3. The one before required 0.6.2.
        //
        // 0.8.2 adds allowsLocalImage: the element asks the trust policy before a picture from a local file shows.
        //
        // 0.8.3 adds allowsLocalAudio, the same for the local file of a voice message, and requires RichText 0.6.6,
        // with which a refused picture does not show from the image cache either.
        //
        // 0.8.11 refuses redirects of the openai-sse service, which would send the conversation to another server, and
        // does not freeze on iOS under a large title.
        // 0.8.4 to 0.8.8 are for Linux, Windows and Android and the same as 0.8.3 here.
        .package(url: "https://github.com/abra-code/ChatView", from: "0.8.11"),
        // DO NOT COMMIT: local path dependency so an unreleased ChatView can be built
        // .package(path: "../../../ChatView"),
    ],
    targets: [
        // Core: the `Chat` element glue over the ChatView component.
        .target(
            name: "ActionUIChatCore",
            dependencies: [
                .product(name: "ActionUI", package: "ActionUI"),
                .product(name: "ChatView", package: "ChatView"),
            ],
            path: "Sources/Core"
        ),
        // The ACP register shim: forwards to the component's ChatViewACP.register(), which registers
        // `acp` (macOS only, the agent is a subprocess) and `acp-remote` (every platform).
        .target(
            name: "ActionUIChatACP",
            dependencies: [
                "ActionUIChatCore",
                .product(name: "ChatViewACP", package: "ChatView"),
            ],
            path: "Sources/ACP"
        ),
        // The OpenAI SSE register shim: forwards to ChatViewOpenAI.register().
        .target(
            name: "ActionUIChatOpenAI",
            dependencies: [
                "ActionUIChatCore",
                .product(name: "ChatViewOpenAI", package: "ChatView"),
            ],
            path: "Sources/OpenAI"
        ),
        // The umbrella: depends on Core + every bundled transport shim, re-exports Core, and
        // its register() wires them all. Existing hosts link this product unchanged.
        .target(
            name: "ActionUIChat",
            dependencies: [
                "ActionUIChatCore",
                "ActionUIChatACP",
                "ActionUIChatOpenAI",
            ],
            path: "Sources/Umbrella"
        ),
        // Bundles this add-on's Documentation/ (the per-element .md schema doc and .json insert
        // template) as SPM resources, the same way the core ActionUIDocumentation target bundles
        // Documentation/Schemas + Documentation/Elements. Not linked into the add-on libraries.
        .target(
            name: "ActionUIChatDocumentation",
            path: "Documentation",
            sources: ["ActionUIChatDocumentation.swift"],
            resources: [
                .copy("Schemas"),
                .copy("Elements"),
            ]
        ),
        // Add-on tests: the umbrella wiring (element + every bundled transport registered),
        // the ChatConfig action-ID parsing / validate witness, and the host-event ->
        // actionHandler dispatch mapping. The component's own suites live in the ChatView repo.
        .testTarget(
            name: "ActionUIChatTests",
            dependencies: [
                "ActionUIChat",
                "ActionUIChatCore",
                .product(name: "ActionUI", package: "ActionUI"),
                .product(name: "ChatView", package: "ChatView"),
            ],
            path: "Tests"
        ),
    ]
)
#endif
