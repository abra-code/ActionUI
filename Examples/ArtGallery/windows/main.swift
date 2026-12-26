// Art Gallery - ActionUI example: the app for Windows.
//
// The UI is JSON (../shared), and what it does is in ../swift, which the Apple app shares. This file is only the
// application around them: one window, opened at the size the Mac app opens at.

import Foundation
import ActionUIWinUIApplication

// Before anything loads a DLL by name: a file named like one in the current folder is never loaded.
WinUIApplication.removeCurrentFolderFromDLLSearch()

let app = WinUIApplication.shared
app.name = "Art Gallery"
app.applicationID = "com.abracode.actionui.examples.ArtGallery"

let gallery = GalleryWindow()
app.handlers.didFinishLaunching = { Task { await gallery.load() } }
app.handlers.windowWillClose = { _ in gallery.stopSlideshow() }

// The JSON is in the Resources folder beside the program (build.py puts it there). When it is missing or damaged, the
// window says that its UI could not be loaded.
let folder = app.resourceFolders.first ?? "."
let json = FileManager.default.contents(atPath: folder + "\\ArtGallery.json") ?? Data()
app.presentWindow(prepared: app.prepareWindow(json: json, windowUUID: gallery.uuid), title: nil,
                  options: .init(contentSize: (width: 1280, height: 780)))
// Returns when the window is closed.
exit(app.run() ? 0 : 1)
