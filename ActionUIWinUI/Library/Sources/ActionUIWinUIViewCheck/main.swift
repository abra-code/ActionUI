// ActionUIWinUI/Library/Sources/ActionUIWinUIViewCheck/main.swift - ActionUIWinUIViewCheck: checks of the add-ons' views
// for WinUI (DiffViewWinUI, RichTextWinUI, ChatViewWinUI) without ActionUI, as another view or a program uses them. Each group shows a
// view in a window the user does not see and looks at what it does. The previews (ActionUIWinUIAddOnPreview) show how the
// elements over these views look.
//
// Usage: ActionUIWinUIViewCheck RESULTS_FOLDER
// Prints a "check:" line for each check that fails and one for each group. Exit status 0 when all passed. The pictures it
// takes go to RESULTS_FOLDER. Built and run by Scripts/ci-windows.py winui.

import CWinUI
import WinUISupport
import ucrt

setvbuf(__acrt_iob_func(1), nil, _IONBF, 0)  // stdout, unbuffered: the lines must survive a crash

// Before anything loads a DLL by name: a file named like one in the current folder is never loaded.
_ = actionUIWinUIRemoveCurrentFolderFromDLLSearch()
guard CommandLine.arguments.count == 2 else {
    print("usage: ActionUIWinUIViewCheck RESULTS_FOLDER")
    exit(64)
}
let checks = ViewChecks(resultsFolder: CommandLine.arguments[1], groups: [
    ("RichText images on another computer", checkServerImages),
    ("RichText local images", checkLocalImages),
    ("RichText rule for single images", checkImageRule),
    ("RichText code cards", checkCodeCards),
    ("Chat rows", checkChatRows),
    ("Chat following", checkChatFollowing),
    ("Chat unfolding", checkChatUnfolding),
    ("Chat composer", checkChatComposer),
    ("Chat tool calls", checkChatToolCalls),
    ("Chat permission", checkChatPermission),
    ("Chat pictures", checkChatPictures),
    ("Chat rule for single pictures", checkChatPictureRule),
    ("Chat avatars", checkChatAvatars),
    ("Chat waiting", checkChatWaiting),
    ("Chat session", checkChatSession),
    ("Chat between people", checkChatPeople),
    ("Chat answers", checkChatAnswers),
    ("Chat message menu", checkChatMenu),
    ("Chat find", checkChatFind),
    ("Chat find bar", checkChatFindBar),
    ("Chat release", checkChatRelease),
])
guard actionUIWinUIInitialize() else {
    print("check: starting the Windows App SDK runtime failed: \(lastShimError())")
    exit(1)
}
let ran = actionUIWinUIRun({ context in
    let checks = Unmanaged<ViewChecks>.fromOpaque(context!).takeUnretainedValue()
    MainActor.assumeIsolated { checks.launched() }
}, Unmanaged.passUnretained(checks).toOpaque())
if !ran {
    print("check: running WinUI failed: \(lastShimError())")
}
actionUIWinUIShutdown()
print("check: \(checks.count) checks, \(checks.failures) failed")
exit(ran && checks.isDone && checks.failures == 0 ? 0 : 1)
