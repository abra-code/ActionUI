# ActionUIChat

An optional ActionUI add-on that provides a native **chat** element (`Chat`) - a transcript above a
composer, driven by a pluggable transport. It is the second exercise of ActionUI's public add-on
registration API (after `ActionUIQuickLook`), and follows the same "compile against core, do not link
it; the host links and calls `register()`" pattern.

The element is GENERIC: the same `Chat` backs AI-agent chat and person-to-person chat. The transport
(selected by `protocol`, host-injected at runtime into `states["config"]` - see "What it adds" below) and
the appearance differ, not the view.

## What's implemented

- **The `local` transport** (a scripted echo backend) and a transcript with streaming -
  append, stream deltas, finalize - plus auto-scroll and a config-driven composer submit policy.
- **Streaming Markdown message bodies** (rendered by the sibling `RichText` component) and standalone
  image items (rendered by the sibling `CachedImage` from `AsyncImageCache`).
- **The agentic surfaces.** Transport-agnostic: streamed reasoning folded behind a "Thoughts" disclosure,
  tool-call cards that mutate in place through their pending / in-progress / completed / failed lifecycle,
  and a permission gate that pins an approval card above the composer (each routed by the `surfaces`
  property; the local transport's `"reply": "agentic"` style demos them all with no wire protocol).
- **Session-status surfaces.** The agent's evolving task plan pinned ABOVE the transcript (routed by
  `surfaces.plan`), plus a status line under the composer showing the session's model / mode and
  token / cost usage. The model / mode entries become MENUS when the agent offers choices: selecting
  sends `session/set_config_option` (with the spec's `session/set_mode` / `set_model` as fallbacks) and
  the display updates only on the agent's confirmation, never optimistically.
- **The composer slash-command menu.** When a transport advertises commands (ACP
  `available_commands_update`), typing `/` lists and filters them and a tap fills the draft; the command
  still sends as ordinary prompt text for the agent to interpret.
- **Agent-proposed file diffs**, rendered inside a tool card's detail as a real line diff - hunks,
  old / new line-number gutters, +/- markers - by the standalone **DiffView** package, which these
  tool cards consume (routed by `surfaces.diffs`; `hidden` drops them).
- **The ACP transport** (macOS): the element launches any [Agent Client Protocol](https://agentclientprotocol.com)
  agent as a subprocess (newline-delimited JSON-RPC over stdio), negotiates capabilities (advertising no
  fs / terminal services), opens a session, demuxes the `session/update` stream onto those surfaces,
  wires `session/request_permission` to the approval card, and maps Stop to `session/cancel`. Validated
  against OpenCode (`["opencode", "acp"]`) and claude-code-acp.
- **The openai-sse transport** (all platforms): the `ActionUIChatOpenAI` module streams an
  OpenAI-compatible `/v1/chat/completions` endpoint (llama-server, `mlx_lm.server`, or any compatible
  server), so plain streaming chat needs no agent process. Reasoning (`reasoning_content`) folds into
  thoughts, `tool_calls` render as completed cards plus a "not executed here" notice (the tool loop is
  the agent layer's job), and the final `usage` chunk drives the status-bar token count. `model: "auto"`
  resolves the loaded model from `GET {baseURL}/models`.
- **Session transcript persistence and restore.** The transcript is DATA (a serializable
  `ChatTranscript`): a host persists it incrementally through `entryActionID` (fired per finalized entry)
  and restores a saved session at runtime by injecting it into `states["content"]`. `readOnly` is a pure
  viewer mode (no composer, no transport).

- **Chat between people** (`appearance.alignment` `dual`): messages on two sides with names, avatars, days
  and times, delivery status, reactions, replies, editing and deletion, files and voice messages, member and
  call events, a typing indicator, and paged history. The scripted `local-p2p` transport shows all of it for
  two people or a group.

Still to come: a real transport between people, and the remaining advanced agentic surfaces (terminals,
multi-session).

On the web the element is `ActionUIWeb/add-ons/ActionUIChat`, an adapter for ChatView's web version (`web/chatview`
there), of which it has copies made by `Scripts/sync-web-component.sh`. A page turns it on with one import. The
transports are `local`, `local-p2p`, `openai-sse` and `acp-remote`; `ActionUIWeb/README.md` says what a browser needs
for the last two.

On Android it is `ActionUIAndroid/addon-chat`; see "On Android" below.

## What it adds

A `Chat` element, usable from JSON like any built-in:

```json
{ "type": "Chat", "id": 80,
  "properties": {
    "appearance": { "alignment": "single", "showRoleLabels": true },
    "input": { "placeholder": "Message", "submitOn": "return" },
    "sendActionID": "chat.send",
    "messageActionID": "chat.message" } }
```

The document declares ONLY `properties` (appearance / roles / input / surfaces / action IDs / readOnly) -
there is no element-level config block anymore. The element is built INERT (composer disabled, no
transport) and a HOST injects the non-visual operational settings - `protocol` and `transport` - at
runtime into `states["config"]` via `setElementState`, after the element is built:

```swift
ActionUISwift.setElementState(windowUUID: windowUUID, viewID: 80, key: "config",
                               value: ["protocol": "local", "transport": ["echo": true]])
```

- `states["config"]`: the WHOLE injected object (not split across keys) - `protocol` selects the
  transport, `transport` is its protocol-specific settings. `local` (default) streams a scripted reply
  (`transport.reply`: `echo`, `markdown`, or `agentic`); `local-p2p` plays a conversation between people
  (`transport.scenario`: `people` or `group`); `acp` launches the ACP agent named by
  `transport.command` (macOS); `acp-remote` reaches an ACP agent on another machine over a WebSocket to
  the `chatview-acp-bridge` named by `transport.url` (every platform, and the only protocol that
  produces `resumeCheckpointActionID` cursors); `openai-sse` streams an OpenAI-compatible endpoint named
  by `transport.baseURL`. A protocol whose module the host did not register degrades to `local` with a
  logged reason.
- The transport is built once a viable config arrives in `states["config"]`. A different viable config later
  re-configures the element in place: a turn in flight is closed, the old transport is stopped, and the new
  one goes on with the conversation on screen. An identical config is a no-op.
- `appearance.alignment`: `single` (default - leading / full-width, parties by tint + label) or `dual`
  (incoming leading, outgoing trailing).
- `input.submitOn`: `return` (default), `modifier-return` (multiline; Cmd+Return submits), or
  `shift-return-newline`. This solves the Cmd+Return composer gap inside the element.
- `surfaces`: routing for the agentic items - `toolCalls`, `thoughts`, `plan`, and `diffs` (see the
  schema doc for the accepted values of each).
- Action IDs (`sendActionID`, `stopActionID`, `messageActionID`, `errorActionID`, `approveToolActionID`,
  `attachActionID`, `entryActionID`, `resumeCheckpointActionID`) dispatch host-facing events through
  `ActionUIModel.actionHandler`, exactly like `Button`.
- `readOnly`: read-only viewer mode - hides the composer and menus and starts no transport (`protocol`
  may be omitted). Pair with a runtime `setElementState("content", ...)` to show a saved session.
- `showFindBar` (default true): the find bar over the conversation - Cmd-F opens it, Cmd-G / Shift-Cmd-G
  walk the hits, Escape closes. `false` removes the bar and the shortcut; a runtime
  `setElementState("search", "<term>")` still highlights every hit and scrolls to the first without
  taking the keyboard focus, and `""` dismisses.
- `remoteAvatars` (default `"automatic"`): whether an avatar's picture is fetched from the web; with `"never"` the
  initials show. Avatars do not follow `remoteImages`. A host whose `trust.remoteImagesLimit` is `"never"` gets
  no avatar pictures either.
- `remoteImages` (default `"on-click"`, or what the host's configuration sets as `trust.remoteImages`): when the pictures of the conversation load, from the web or from a
  local file: images in message Markdown and image messages. In JSON the app does not trust, a local
  file also has to be one the trust policy lets it read. So does the local file of a voice message, when the
  reader plays it, whatever `remoteImages` says.
  `"on-click"` shows a placeholder naming the image's host until the reader clicks it; `"never"` does
  not load them. Set one of them for a model or an agent, whose Markdown can use an image URL to send data
  out the moment a message renders. An unrecognized value counts as `"on-click"`. With `"on-click"`, a
  picture from a server the host named in `trust.remoteImageOrigins` loads at once. On the web the page's own server needs no entry there: its pictures load at once too.

The element manages its own transcript model internally (a `ChatStore`), so it exposes no single scalar
`value`; host interaction is via the action IDs. The session transcript is DATA (a serializable
`ChatTranscript`): a host persists it incrementally as it happens through `entryActionID` (fired per
finalized entry), and restores a saved session at runtime by injecting it into `states["content"]` (via
`setElementState` / `setElementStateFromString`, after the interface is built) - the same place Table /
List keep their content, not a document property. `properties.content` pre-populates a transcript for
previews / testing only, not the production restore path.

## Internal architecture

The chat implementation lives in the standalone **ChatView** package (a sibling repo); this add-on is
the thin ActionUI wrapper over it. Inside the component: four layers, transport at the bottom, SwiftUI
at the top, a router in the middle (the key idea):

- `ChatTransport` (ChatView `Sources/ChatView/ChatTransport.swift`) - speaks one wire protocol, emits a
  normalized `ChatEvent` stream, accepts normalized `ChatCommand`s. `LocalChatTransport` (scripted; also
  the `agentic` demo turn) and `LocalP2PTransport` (the scripted person-to-person / group backend behind
  `local-p2p`) are built in. `ACPChatTransport` lives in the component's `ChatViewACP` product (macOS -
  `ACPConnection.swift` is the stdio JSON-RPC framing, `ACPChatTransport.swift` is the ACP method
  vocabulary and the `session/update` demux, kept in one file on purpose). `OpenAIChatTransport`
  (`ChatViewOpenAI`) streams an OpenAI-compatible `/v1/chat/completions` endpoint (SSE line parser; owns
  the conversation array since the wire is stateless). A transport is built by the factory a module
  registers for its protocol name (see below).
- `ChatTransportRegistry` - the `@MainActor` table mapping a protocol name to its factory. `local` is
  reserved; the component resolves its transport here when the chat starts, degrading an unregistered
  name to `local` with a logged reason.
- `ChatStore` - the `@MainActor` source of truth. Its `route(_:)` is the **pre-filter**: chat text ->
  transcript, thoughts and tool-call cards -> transcript items styled per the `surfaces` config, the
  plan -> the pinned panel, permission requests -> the pending-approval queue, system / error -> their
  own items. A non-agentic transport never emits the richer events, so the same code renders a plain
  conversation with no special cases.
- `ChatView` (the component's public SwiftUI entry point) - the pinned plan panel, the transcript
  (`ScrollView` + `LazyVStack`, auto-scroll), and the composer with its slash-command menu and the
  status line (model / mode menus, token / cost usage). Tool-card diffs render through the standalone
  `DiffView` package.

This add-on contributes the element glue only: `Chat` (the `ActionUIViewConstruction` witness) maps the
document's `properties` to the component's typed `ChatConfiguration`, installs the host-event sink that
routes the component's `ChatHostEvent`s to the configured action IDs through `ActionUIModel.actionHandler`,
adapts the logger, and conforms `ViewModel` to the component's `ChatContentSource` so `states["content"]` /
`states["config"]` reach the component.

## Design: compiles against ActionUI, does not link it

Like `ActionUIQuickLook`, these targets are **static libraries** that depend on ActionUI for its Swift
module only (`link: false` in `project.yml`). The **host app links both** ActionUI and this add-on and
calls `register()` once at launch (Apple has no guaranteed pre-`main` hook for a statically linked Swift
type):

```swift
import ActionUIChat

// In your App init / applicationDidFinishLaunching, before building any window:
ActionUIChat.register()
```

A plain C entry point `ActionUIChat_register()` (`@_cdecl`) lets C / C++ / Objective-C hosts (e.g. OMC's
Abracode.framework) register without the Swift runtime; the caller forward-declares it.

## On Linux

The add-on builds on Linux over ChatView's GTK view, `ChatGtkView`. It shows the transcript, with its
end followed, and the composer. Messages, system notices and errors are drawn in full; thoughts and tool calls are
folded under a line of their own, as on Apple platforms. A tool call that changes a file shows the changes, drawn by
DiffView. A picture that is a message of its own shows under its sender, at most 280 points wide, and follows
`remoteImages`; its caption is not drawn. A file shows one short line. A link opens when the trust policy allows it, as in a `Text`.

Return sends, Shift+Return makes a new line, and Escape stops an answer. With `"submitOn": "modifier-return"`
Control+Return sends. With an `attachActionID` there is a button for it beside the field.

An agent's request for a permission shows in a card above the composer, with the options the agent offers. The
tool call it is about unfolds and is shown at length, and the card says so when not all of it is in view. The
options do nothing for a moment after the card has come or the window has got the focus back.

An agent's plan is over the transcript, as `surfaces.plan` says. Its slash commands show over the composer while the text
may become one. The last line has the options of the session, how much of its context is in use, and the cost.

With `"alignment": "dual"` a chat between people shows as bubbles, with days, names, avatars, times, delivery states,
reactions and quotes, and pictures and files have their captions. The menu of a message (a right click, a long press, or the Menu key) has the quick reactions,
Reply, Edit, Copy and Delete, as far as the server can do them. A voice message cannot be played yet.

Control+F opens the find bar over the transcript, and Control+G goes on to the next match.

The modules are the same as on Apple platforms, without `ActionUIChatDocumentation`, and `openai-sse` and
`acp-remote` work. `acp` starts a program and is macOS only. The two network transports use libsoup 3: building them
needs its development package (`libsoup-3.0-dev` on Debian and Ubuntu), and `https` and `wss` need glib-networking
when they run. `ActionUIChatCore` alone needs neither.

It needs ChatView 0.8.10. `libActionUI.so`, for programs in other languages, has the
element with every transport there is on Linux, and registers it by itself.

## On Windows

The add-on draws the element itself with WinUI controls, over ChatView's conversation (`ChatViewWinUI`). It shows the
transcript, with its end followed, and the composer. Messages are drawn as Markdown, and thoughts and tool calls are folded
under a line of their own, as on Apple platforms. A tool call that changes a file shows the changes. A picture that is a
message of its own shows under its sender and follows `remoteImages`. A file shows one short line.

An agent's request for a permission, its plan, its slash commands and the options of the session show as on Linux, and the
keys are the same.

With `"alignment": "dual"` a chat between people shows as bubbles, with everything that it has on Linux, also the menu of a
message. A voice message cannot be played yet.

Control+F opens the find bar over the transcript. Control+G or F3 goes on to the next match, and with Shift to the one
before.

`local`, `local-p2p`, `openai-sse` and `acp-remote` work, and `acp` is macOS only. The network transports use Windows' own
HTTP library, so nothing has to be installed. `ActionUI.dll`, for programs in other languages, has the element with all of
them, and registers it by itself.

## On Android

`ActionUIAndroid/addon-chat` draws the element with ChatView's Compose view. An app links the module, and the element is
there when the app starts, without a call to register it. The build has the module when ChatView, DiffView, RichText and
AsyncImageCache are checked out beside ActionUI and the build names them: `actionui.siblingBuilds=all` in
`ActionUIAndroid/local.properties`, or `-Pactionui.siblingBuilds=all` on the `gradlew` command line.

The transports `local` and `local-p2p` are built in. `acp-remote` is in `ActionUIAndroid/addon-chat-acp`, which an app
links as well if it wants it, as it brings OkHttp. `openai-sse` is in `ActionUIAndroid/addon-chat-openai`, which brings no
library. Both are there when the app starts, like the element. `acp` is macOS only. An app can add a transport of its own
with ChatView's `ChatTransportRegistry`.

Android refuses `http` addresses, also of a server on the device itself, unless the app's network security configuration
allows them.

The element takes the room it is offered and scrolls inside; in a `ScrollView`, which offers no limit, it is 400 dp high
unless it has a `frame`. The app keeps it above the keyboard, for example with `Modifier.imePadding()` around ActionUI's
content.

The conversation lasts as long as the element is on the screen. Android makes an activity anew when the phone is turned,
and the chat then starts again with what `states["content"]` holds. An app avoids that by handling the change itself
(`android:configChanges="orientation|screenSize|smallestScreenSize|screenLayout"` on the activity), or it stores the
entries it gets through `entryActionID` and sets them as `content`.

A `Chat` in less trusted content, such as JSON from a server, takes no `config`, as on the web.

## Consuming it

`Package.swift` makes this a Swift package (macOS / iOS / visionOS). It depends on ActionUI and on the
standalone `ChatView` component package, which itself depends on the sibling `RichText`,
`AsyncImageCache`, and `DiffView` components. Transports are split into modules so a host links only
what it needs:

- `ActionUIChat` - the **umbrella**: the element + every bundled transport, one import, one `register()`.
  This is the default; existing hosts use it unchanged.
- `ActionUIChatCore` - the element + the component (with its built-in `local` / `local-p2p` transports
  and the registry). Link this plus the transport modules you actually want.
- `ActionUIChatACP` - the ACP transport shim. Add on top of Core for `"protocol": "acp"` (macOS - the
  agent is a subprocess) and `"protocol": "acp-remote"` (all platforms - the agent runs on another
  machine behind a `chatview-acp-bridge`, so no subprocess is spawned). `acp-remote` is also the only
  transport that emits resume checkpoints.
- `ActionUIChatOpenAI` - the OpenAI SSE transport shim (all platforms). Add on top of Core for `"protocol": "openai-sse"`.

The batteries-included path (everything the add-on ships) links the umbrella:

```swift
.package(path: "Add-ons/ActionUIChat")
// ...
.product(name: "ActionUIChat", package: "ActionUIChat")   // then ActionUIChat.register()
```

A la carte - Core plus only ACP, for example - links each module and calls each `register()`:

```swift
.product(name: "ActionUIChatCore", package: "ActionUIChat")   // ActionUIChatCore.register()
.product(name: "ActionUIChatACP",  package: "ActionUIChat")   // ActionUIChatACP.register()
```

A host can add its own protocol without touching the component: implement `ChatTransport` and call
`ActionUIChatCore.registerTransport("my-protocol") { config, logger in try MyTransport(config, logger) }`.

The `Apps/ActionUIViewer` aggregator links the umbrella `ActionUIChat` product and registers it, so the
viewer can preview documents that use `Chat`.

## Standalone static-library build (optional)

`project.yml` builds the add-on as a standalone static library with
[xcodegen](https://github.com/yonaskolb/XcodeGen), with ActionUI as a `link: false` (compile-only)
dependency:

```sh
cd Add-ons/ActionUIChat
xcodegen generate
xcodebuild -project ActionUIChat.xcodeproj -scheme ActionUIChat \
    -destination 'generic/platform=macOS' build
```

The `.xcodeproj` is generated from `project.yml` but committed, so it builds without xcodegen;
regenerate with `xcodegen generate` after editing `project.yml`.

## Documentation and verification

The add-on mirrors core ActionUI's documentation layout so the three doc/tooling systems pick it up
automatically:

- `Sources/Core/Chat.swift` opens with a head comment (the `Sample JSON for Chat` block), the same way
  core views are documented.
- `Documentation/Schemas/Chat.md` is the human-readable element doc derived from that comment;
  `Documentation/Elements/Chat.json` is the insert template (most common properties).
- The `ActionUIChatDocumentation` SPM product bundles `Documentation/` as resources, mirroring core
  `ActionUIDocumentation`, so a client that links it gets the docs copied into its app bundle.
- `Schemas/Chat.json` is the **verifier** schema. The ActionUI verifier auto-discovers `Add-ons/*/Schemas`
  (in-repo) and its own `schemas/add-ons/` (when packaged), so a document using the `Chat` element
  validates with no `--schema-dir` flag:

  ```sh
  python3 Tools/verifier/validate_actionui.py Add-ons/ActionUIChat/Examples/Chat.json
  ```

  `Skill/build_skill.py` and OMC's `update_appletbuilder.sh` copy these add-on docs + schemas into their
  packaged outputs.

## Files

- `project.yml` - xcodegen spec (static libs; ActionUI and ChatView as `link: false` package deps).
- `Sources/Umbrella/ActionUIChat.swift` - the umbrella `register()` (element + every bundled transport) +
  plain C `ActionUIChat_register()`; re-exports Core.
- `Sources/Core/ActionUIChatCore.swift` - Core `register()` (element + registry logger wiring),
  `registerTransport(_:factory:)`, the C `ActionUIChatCore_register()`, and the `@_exported import
  ChatView` that keeps the component's transport contract reachable through this module.
- `Sources/Core/Chat.swift` - the `ActionUIViewConstruction` element type (with the documented head
  comment) and `hostEventSink` (the ChatHostEvent -> actionHandler dispatch mapping).
- `Sources/Core/ChatConfig.swift` - action-ID parsing (a value of the wrong type is ignored);
  delegates the visual keys to the component's `ChatConfiguration`. The operational `protocol` +
  `transport` are not document-declared - a host injects them at runtime into `states["config"]`.
- `Sources/Core/ChatActionUIBridge.swift` - the ActionUILogger -> ChatLogger adapter and the `ViewModel`
  conformance to the component's `ChatContentSource`.
- `Sources/ACP/ActionUIChatACP.swift` - the ACP register shim (forwards to `ChatViewACP.register()`) + C entry point.
- `Sources/OpenAI/ActionUIChatOpenAI.swift` - the OpenAI register shim (forwards to
  `ChatViewOpenAI.register()`) + C entry point.

Everything else - the store, views, models, transports, registry, configuration - lives in the ChatView
package (see its own README).
- `Documentation/Schemas/Chat.md` - element schema doc; `Documentation/Elements/Chat.json` - insert template.
- `Documentation/ActionUIChatDocumentation.swift` - `Bundle.module` accessor for the docs product.
- `Schemas/Chat.json` - verifier schema (auto-discovered).
- `Examples/Chat.json` - a sample view using the element; `Examples/ChatAgentic.json` - the scripted
  agentic demo; `Examples/ChatACP.json` - a live ACP session (OpenCode); `Examples/ChatOpenAI.json` - a
  live openai-sse session (local llama-server); `Examples/ChatReadOnly.json` - a `readOnly` viewer over a
  pre-populated transcript; `Examples/ChatPeople.json` and `Examples/ChatGroup.json` - the scripted
  conversations between people.
- `DemoApp/` - a dedicated macOS demo app for the ACP transport (a launcher that resolves an agent
  through the login shell and hosts the session in a `Chat` element).
