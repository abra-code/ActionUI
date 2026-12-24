# Art Gallery (ActionUI Example)

A wall of framed paintings from the Art Institute of Chicago. Open one and the room goes dark: the picture, its story, the next and previous painting, and a slideshow. It runs on iPhone, iPad and Mac, and follows the size of its window.

## The one idea: two layouts, one app

Most of the UI is the same at every size. Only the arrangement of the two screens differs:

| | wide | narrow |
|---|---|---|
| the wall, `Wall.json` | a row | a column |
| one painting, `Painting.json` | the story beside the picture, and a strip of its neighbors | the story below |

Each screen is an `AdaptiveView` with both layouts, and it picks one from the **size** it is given, never from the kind of device. A phone on its side, a folding phone, a tablet and a small Mac window all get the layout that fits, and turning the phone or resizing the window changes it.

Both layouts use the same ids. The same id in two layouts is one element, so the app fills in the picture, the title and the rows once, and never asks which layout is showing.

`ArtGallery.json` is the shell around them: navigation, toolbar, wall color, loading and error states. It has a `LoadableView` for each screen.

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
| `painting.previous`, `painting.next`, `painting.slideshow` | the toolbar; also the arrow keys and the space bar |

## The paintings

They come from the [Art Institute of Chicago's public API](https://api.artic.edu/docs), which needs no key. The app asks only for paintings the museum marks as in the public domain, and for text that is free to use (CC0). No pictures are included with the example, so it needs a network connection.

## Run

Open `apple/ArtGallery.xcodeproj` and pick the `ArtGallery_iOS` or `ArtGallery_macOS` scheme. The iOS scheme's tests walk through the gallery in a simulator, upright and on its side.
