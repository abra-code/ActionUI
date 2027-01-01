// ActionUIWinUI/Library/Sources/ActionUIWinUIAddOnPreview/main.swift - ActionUIWinUIAddOnPreview: the preview tool
// (ActionUI's ActionUIWinUIPreviewSupport) with the add-ons ActionUI.dll links, which ActionUI registers through
// ActionUILinkedAddOns_register before the UI description loads. Scripts/ci-windows.py renders the test files in
// ActionUIWinUI/Apps/Preview/TestFiles/AddOns with it.
//
// Its own option: --no-quicklook-header, a host that turns QuickLook's header off (ActionUIQuickLook.offersHeader).

import ActionUIQuickLook
import ActionUIWinUIPreviewSupport

runActionUIWinUIPreview(programOptions: ["--no-quicklook-header": { ActionUIQuickLook.offersHeader = false }]) {}
