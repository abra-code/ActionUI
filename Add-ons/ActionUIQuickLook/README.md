# ActionUIQuickLook

An optional ActionUI add-on that provides a native, in-process **Quick Look** preview element
(`QuickLook`), built as a separately-linkable add-on instead of a core element.

It is the first exercise of ActionUI's public add-on registration API
(`ActionUIRegistry.register(_:as:)`), mirroring the ActionUIAndroid `map-google` / `map-osm`
provider pattern.

## What it adds

A `QuickLook` element, usable from JSON like any built-in:

```json
{ "type": "QuickLook", "id": 70, "properties": {
    "filePath": "/path/to/file.pdf",
    "previewStyle": "normal",
    "valueChangeActionID": "ql.changed" } }
```

- macOS: `QLPreviewView` (NSViewRepresentable).
- iOS / visionOS: `QLPreviewController` (UIViewControllerRepresentable, inline child).
- tvOS / watchOS: a graceful "not available" label.
- Linux, Windows: ActionUI's own elements, see "On Linux and Windows".

The element value is the source file path, so the host drives it with the existing
`setElementValue` path; `valueChangeActionID` fires after the previewed item reloads. (Quick Look
previews local files only, so there is no remote `url` property - just `filePath` / the value.)

## Design: compiles against ActionUI, does not link it

This target is a **static library** that depends on ActionUI for its Swift module only
(`link: false` in `project.yml`). It does not embed ActionUI's object code - a static library
never embeds its dependencies, and `link: false` makes that explicit. The **host app links both**
ActionUI and this add-on.

Apple has no guaranteed pre-`main` hook for a statically linked Swift type, so registration is one
explicit call at launch (not automatic on link, unlike Android's manifest ContentProvider):

```swift
import ActionUIQuickLook

// In your App init / applicationDidFinishLaunching, before building any window:
ActionUIQuickLook.register()
```

## Consuming it

`Package.swift` makes this a Swift package (macOS / iOS / visionOS) - the primary way to consume
the add-on. A host adds it as a package dependency and links the `ActionUIQuickLook` product
alongside ActionUI:

```swift
.package(path: "Add-ons/ActionUIQuickLook")
// ...
.product(name: "ActionUIQuickLook", package: "ActionUIQuickLook")
```

SPM builds ActionUI once and the host links it; this product only references ActionUI's symbols,
so the add-on never embeds ActionUI. See `Add-ons/ActionUIAddOnTestApp` for a host that links it.

## On Linux and Windows

They have no Quick Look that a program can put in its window, so the element shows the file with ActionUI's own elements:

| File | Shown with |
| --- | --- |
| Picture | `Image` |
| Sound, video | `VideoPlayer` |
| HTML, PDF | `WebView`, which on Linux needs WebKitGTK (package `libwebkitgtk-6.0-4`) |
| Markdown | `RichText`, when the app has registered that add-on; else its text |
| CSV, TSV | `Table` |
| Other text | `TextEditor`, read-only |

Any other file, an Office or RTF document too, has its icon, name, kind and size, and a button that opens it in its own app.
Without WebKitGTK, a page or a PDF is such a file too, and the element names the missing package. `FilePreviews` (below)
decides by the type and the content of the file. "showsChrome" shows a header with the name and "Open"; "previewStyle" is
ignored.

On Linux such a file has a second button, "Preview", when Sushi, GNOME's previewer, is installed (Files starts it for the space
bar; package `gnome-sushi`). It shows the file in Sushi's own window. That brings previews of fonts, of Office and RTF documents
when LibreOffice is installed too, and of the types that the user's own Sushi viewers know. A web page never has the button,
as Sushi gives a page the network. For the other types the rules of Sushi and LibreOffice apply in that window, not those
below. When Sushi ends without showing the file, the element says so.

On Windows such a file has the "Preview" button when Windows has a preview handler for its type: what a program installs for the
preview pane of File Explorer (Office for its documents, Windows itself for fonts and RTF). The file shows in a window of its
own, which Escape closes, and the handler runs in another process. A web page never has the button, a saved one (`.mhtml`)
neither. For the other types the rules of the handler apply in that window, not those below. As in File Explorer, Windows
allows no preview of a file from the internet until the user selects "Unblock" in the file's properties, and the element says
so. A font in `C:\Windows\Fonts` has none.

- The pictures of a Markdown file from the web wait for a click, so a preview tells no server that the file was opened.
- An HTML file runs its scripts, as many pages are drawn by them, but the page is kept apart: it reaches no network, and it has
  the files of its folder and of the folders in it, but no others. So a page that takes its scripts, styles or pictures from the
  web or from the folder above looks different here than in a browser. A PDF reaches no network either.
- A web or mail link in a page or a PDF opens in the browser or the mail app when the user clicks it.
- A page saves no file, and the viewer for PDF has no command to save. What the user types into a PDF's form is not written
  to the file.
- As on Apple, the trust policy is asked whether the JSON may read the file.

A Swift program links `ActionUIQuickLook` and calls `ActionUIQuickLook.register()`, as on Apple. `libActionUI.so`, the viewer
and the demo have the element there, `ActionUI.dll` and the demo on Windows. The tests on Linux are in `Tests/QuickLookTests`;
the one with a window needs a graphical session. On Windows `Scripts/ci-windows.py` renders
`ActionUIWinUI/Apps/Preview/TestFiles/AddOns/QuickLook.json`, tries the "Preview" button with an RTF file, and looks for the
buttons with a trust policy that refuses links to files and with the header turned off.

On Windows a file that would run when opened (a program, a script, an installer, a shortcut) has no "Open" button. Windows
has no complete list of such types, so a type that a program installed by the user runs can be missing.

A host that shows files which others name, an agent for example, can leave "Open" out on macOS, Linux and Windows: it sets
`ActionUIQuickLook.offersOpen = false` before its first window. `actionui-mcp` does. On every platform it can also leave
the whole header out, whatever "showsChrome" says, with `ActionUIQuickLook.offersHeader = false`.

"Open" is a link to the file, and the trust policy is asked about it as about any link (`openLink`). By default less-trusted
content opens web and mail addresses only, so its QuickLook shows the file without "Open". On Linux the app for the file is
started as the app for a link is (`LinkOpener` in `ActionUIAdwaita/README.md`).

## FilePreviews: how a file is shown

The package has a second product, `FilePreviews`: plain Swift without ActionUI, for macOS, Linux and Windows. It says what a
preview of a file shows (a picture, sound or video, a page, a PDF, Markdown, a table, text, or none of these and why), and returns
the text or the table that it has read. It reads only regular files, and never more than a limit. `actionui-mcp` uses it for
its file windows. Its tests run with `swift test --filter FilePreviewsTests` in this folder.

## Standalone static-library build (optional)

`project.yml` builds the add-on as a standalone static library with [xcodegen](https://github.com/yonaskolb/XcodeGen),
with ActionUI as a `link: false` (compile-only) dependency - the same "compile against, do not
link" relationship the package expresses, useful for inspecting the produced `.a`:

```sh
cd Add-ons/ActionUIQuickLook
xcodegen generate
xcodebuild -project ActionUIQuickLook.xcodeproj -scheme ActionUIQuickLook \
    -destination 'generic/platform=macOS' build
```

The `.xcodeproj` is generated from `project.yml` but committed, so it builds without xcodegen;
regenerate with `xcodegen generate` after editing `project.yml`.

## Documentation and verification

The add-on mirrors core ActionUI's documentation layout so the three doc/tooling systems pick it up
automatically:

- `Sources/QuickLook.swift` opens with a head comment (the `Sample JSON for QuickLook` block), the
  same way core views are documented.
- `Documentation/Schemas/QuickLook.md` is the human-readable element doc derived from that comment;
  `Documentation/Elements/QuickLook.json` is the insert template (most common properties).
- The `ActionUIQuickLookDocumentation` SPM product bundles `Documentation/` as resources, mirroring
  core `ActionUIDocumentation`, so a client that links it gets the docs copied into its app bundle.
- `Schemas/QuickLook.json` is the **verifier** schema. The ActionUI verifier auto-discovers
  `Add-ons/*/Schemas` (in-repo) and its own `schemas/add-ons/` (when packaged), so a document using
  the `QuickLook` element validates with no `--schema-dir` flag:

  ```sh
  python3 Tools/verifier/validate_actionui.py Add-ons/ActionUIQuickLook/Examples/QuickLook.json
  ```

  `Skill/build_skill.py` and OMC's `update_appletbuilder.sh` copy these add-on docs + schemas into
  their packaged outputs.

## Files

- `project.yml` - xcodegen spec (static lib, ActionUI as `link: false` package dep).
- `Sources/ActionUIQuickLook.swift` - Swift `register()` entry point + plain C `ActionUIQuickLook_register()` (for ObjC/C++ hosts).
- `Sources/QuickLook.swift` - the `ActionUIViewConstruction` element type (with the documented head comment).
- `Sources/QuickLookRepresentable.swift` - the macOS / iOS native backings + coordinator.
- `Sources/QuickLook+Adwaita.swift` - the element on Linux; `Sources/QuickLook+WinUI.swift` - on Windows;
  `Sources/DesktopPreviewer.swift` - Sushi's window on Linux; `Sources/DesktopPreviewer+WinUI.swift` - the preview window on
  Windows (the window itself is in `ActionUIWinUI/Shim/src/Previewer.cpp`);
  `Sources/QuickLookContent.swift` - which ActionUI element shows a file on both.
- `Documentation/Schemas/QuickLook.md` - element schema doc; `Documentation/Elements/QuickLook.json` - insert template.
- `Documentation/ActionUIQuickLookDocumentation.swift` - `Bundle.module` accessor for the docs product.
- `Schemas/QuickLook.json` - verifier schema (auto-discovered).
- `Examples/QuickLook.json` - a sample window using the element.
