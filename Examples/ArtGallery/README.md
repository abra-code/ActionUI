# Art Gallery (ActionUI Example)

A wall of framed paintings from the Art Institute of Chicago. Open one and the room goes dark: the picture, its story, the next and previous painting, and a slideshow. It runs on iPhone, iPad, Mac, Android, Windows, Linux and in a browser, and follows the size of its window.

## The one idea: two layouts, one app

Most of the UI is the same at every size. Only the arrangement of the two screens differs:

| | wide | narrow |
|---|---|---|
| the wall, `Wall.json` | a row | a column |
| one painting, `Painting.json` | the story beside the picture, and a strip of its neighbors | the story below |

Each screen is an `AdaptiveView` with both layouts, and it picks one from the **size** it is given, never from the kind of device. A phone on its side, a folding phone, a tablet and a small Mac window all get the layout that fits, and turning the phone or resizing the window changes it.

Both layouts use the same ids. The same id in two layouts is one element, so the app fills in the picture, the title and the rows once, and never asks which layout is showing.

`ArtGallery.json` is the shell around them: navigation, toolbar, wall color, loading and error states. It has a `LoadableView` for each screen.

## What is shared

| folder | what | used by |
|---|---|---|
| `shared/` | the UI: three JSON files | every app, unchanged |
| `swift/` | `Gallery.swift` gets the paintings, `GalleryWindow.swift` handles the actions and fills in the elements | iPhone, iPad, Mac, Windows and Linux, unchanged |
| `apple/` | the SwiftUI app around them | iPhone, iPad, Mac |
| `windows/` | the WinUI app around them, and its build script | Windows |
| `linux/` | the GNOME app around them, and its build script | Linux |
| `android/` | the Android app, with the same two parts in Kotlin: `Gallery.kt` and `GalleryWindow.kt` | Android |
| `web/` | the page, and the same two parts in JavaScript: `gallery.js` and `app.js` | browsers |
| `Package.swift` | the Swift package that builds the Windows and the Linux app | Windows, Linux |

The shared Swift code reaches the UI only through `ActionUISwift`, by id, so it does not know which system draws it.

A key that ends in a platform's name applies only there. The JSON has four: `navigationTitle:macos` titles the Mac's window, and `title:android`, `title:windows` and `title:linux` empty three toolbar titles, because these systems show a toolbar button's title beside its symbol and a narrow window has no room for four of them. Their `accessibilityLabel` still names them for a screen reader.

## Ids

| id | element | the app |
|---|---|---|
| 1 | NavigationStack | sets `navigationPath` to `[3]` to open a painting |
| 2, 3 | LoadableView: the wall, one painting | |
| 5, 6 | ProgressView, the "closed" message | shows one of them while there are no paintings |
| 10 | Text under the title | sets it |
| 11 | the pictures (LazyHStack or LazyVStack) | sets the rows: picture address, artist, title, date |
| 20 - 24 | picture, artist, title, date and medium, story | sets them |
| 25 | the strip (in the wide layout only) | sets the rows: thumbnail address, whether it is the current one |
| 30 - 33 | toolbar: previous, next, slideshow, share | changes the slideshow's symbol and the shared address |

## Actions

| action | when |
|---|---|
| `gallery.load` | Try Again |
| `wall.loaded`, `painting.loaded` | the screen has been loaded and can be filled |
| `painting.open`, `strip.open` | a picture is tapped; the row index says which |
| `painting.previous`, `painting.next`, `painting.slideshow` | the toolbar; also the arrow keys and the space bar, except on Android |

## The paintings

They come from the [Art Institute of Chicago's public API](https://api.artic.edu/docs), which needs no key. The app asks only for paintings the museum marks as in the public domain, and for text that is free to use (CC0). No pictures are included with the example, so it needs a network connection.

## Run on iPhone, iPad and Mac

Open `apple/ArtGallery.xcodeproj` and pick the `ArtGallery_iOS` or `ArtGallery_macOS` scheme. The iOS scheme's tests walk through the gallery in a simulator, upright and on its side.

## Run on Android

Open `android/` in Android Studio, or install the app on a connected device or a running emulator from the command line:

```sh
cd Examples/ArtGallery/android
./gradlew :artgallery:installDebug
```

It needs the Android SDK, and builds ActionUI's Android library from the repository. The app gives its own name in its requests (`http.agent` in `MainActivity.kt`), because the museum's server refuses Android's anonymous one.

## Run on Windows

It needs Windows 11, and to build it the tools that [ActionUI on Windows](../../ActionUIWinUI/README.md#requirements) lists: Swift, Visual Studio's C++ tools and Python 3. From the repository root:

```bat
python Examples\ArtGallery\windows\build.py --install-runtime --run
```

The script builds `Package.swift` in this folder, which takes ActionUI from the repository root. SwiftPM names a local package after its folder, so the repository's folder must be named `ActionUI`, as a clone of it is unless you name it otherwise.

`--install-runtime` is needed once: it installs Microsoft's Windows App SDK runtime for the current user. The first build also builds ActionUI's Windows library, which takes several minutes. The app is then in `Examples\ArtGallery\out\ArtGallery`: the program, the DLLs it loads and its JSON files. It uses the Swift runtime that the Swift installer put on the machine; to give the app to others, add what [What a program ships](../../ActionUIWinUI/README.md#what-a-program-ships) lists.

## Run on Linux

It needs what [ActionUI on Linux](../../ActionUIAdwaita/README.md#requirements) lists: GNOME 48 or later, Swift 6.3 or later, the development files of GTK 4, libadwaita and libsoup 3, and pkg-config; and Python 3 for the build script. The paintings come over https, which needs glib-networking (GNOME installs it). From the repository root:

```sh
python3 Examples/ArtGallery/linux/build.py --run
```

Here too the repository's folder must be named `ActionUI`. The first build makes ActionUI's symbol icons, for which it downloads two fonts, and builds ActionUI's Linux library, which takes several minutes. The app is then in `Examples/ArtGallery/out/ArtGallery.app`: the program and its JSON files. It uses the Swift runtime of the toolchain that built it; [ActionUI on Linux](../../ActionUIAdwaita/README.md) says how to make an app that goes to other machines and shows in the desktop's list of apps.

## Run in a browser

There is nothing to build. `web/` has links to ActionUI's web library and to the JSON files in `shared/`; `./package_web_app.sh` makes a folder without links, `out/ArtGallery-web`, which any web server can serve.

The paintings show on a page that comes from a web site. **The museum's server refuses a page that comes from `localhost`**, so on a page served from your own computer the gallery says that it is closed.
