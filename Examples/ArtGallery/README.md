# Art Gallery (ActionUI Example)

A wall of framed paintings from the Art Institute of Chicago. Open one and the room goes dark: the picture, its story, the next and previous painting, and a slideshow. It runs on iPhone, iPad and Mac, and follows the size of its window.

## The one idea: one shell, two arrangements

Most of the UI is the same at every size. Only the arrangement of the two screens differs, so only that has two files:

| | always | wide window | narrow window |
|---|---|---|---|
| navigation, toolbar, wall color, loading and error states | `ArtGallery.json` | | |
| the wall | | `WallWide.json`: a row | `WallNarrow.json`: a column |
| one painting | | `PaintingWide.json`: the story beside the picture, and a strip of its neighbors | `PaintingNarrow.json`: the story below |

The shell has a `LoadableView` for each screen. The app sets its value to the wide or the narrow file from the window's **size**, never from the kind of device. A phone on its side, a folding phone, a tablet and a small Mac window all get the arrangement that fits.

Both arrangements use the same ids and action IDs, so the app fills them with the same code. When a new arrangement has loaded it fires `wall.loaded` or `painting.loaded`, and the app fills it again. A screen that comes back into view (the painting page opened again, the wall after going back) is loaded afresh, which empties it, so each arrangement also fires its action when it appears.

## Ids

| id | element | the app |
|---|---|---|
| 1 | NavigationStack | sets `navigationPath` to `[3]` to open a painting |
| 2, 3 | LoadableView: the wall, one painting | sets the file to show |
| 5, 6 | ProgressView, the "closed" message | shows one of them while there are no paintings |
| 10 | Text under the title | sets it |
| 11 | the pictures (LazyHStack or LazyVStack) | sets the rows: picture address, artist, title, date |
| 20 - 24 | picture, artist, title, date and medium, story | sets them |
| 25 | the strip (wide only) | sets the rows: thumbnail address, whether it is the current one |
| 30 - 33 | toolbar: previous, next, slideshow, share | changes the slideshow's symbol and the shared address |

## Actions

| action | when |
|---|---|
| `gallery.load` | Try Again |
| `wall.loaded`, `painting.loaded` | a new arrangement is ready to be filled, or the wall or the painting page is shown again |
| `painting.open`, `strip.open` | a picture is tapped; the row index says which |
| `painting.previous`, `painting.next`, `painting.slideshow` | the toolbar; also the arrow keys and the space bar |

## The paintings

They come from the [Art Institute of Chicago's public API](https://api.artic.edu/docs), which needs no key. The app asks only for paintings the museum marks as in the public domain, and for text that is free to use (CC0). No pictures are included with the example, so it needs a network connection.

## Run

Open `apple/ArtGallery.xcodeproj` and pick the `ArtGallery_iOS` or `ArtGallery_macOS` scheme. The iOS scheme's tests walk through the gallery in a simulator, upright and on its side.
