// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

//
//  ActionUIApp.h
//  ActionUIAppKitApplication
//
//  C types for the AppKit application lifecycle adapter.
//
//  The types and a prototype for every function, so plain C clients can call it. The Swift
//  compiler also declares the @c functions, in ActionUIAppKitApplication-Swift.h (on Linux,
//  ActionUIAdwaitaApplication-Swift.h). The two declarations must agree:
//  HeaderCheck/ActionUIAppHeaderCheck.c includes both, so a differing type fails the build, and
//  Scripts/check-c-prototypes.sh checks the two lists of names agree.
//
//  Bool: all the functions use Swift's CBool (= stdbool.h bool).
//

#ifndef ActionUIApp_h
#define ActionUIApp_h

#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

// MARK: - App lifecycle callbacks

/// No-argument void callback used for all simple lifecycle events.
typedef void (*ActionUIAppLifecycleHandler)(void);

/// Return true to allow termination, false to cancel.
typedef bool (*ActionUIAppShouldTerminateHandler)(void);

// MARK: - Window callbacks

/// Fired when a tracked window is about to close.
/// windowUUID - the UUID that was passed to actionUIAppLoadAndPresentWindow.
typedef void (*ActionUIAppWindowHandler)(const char* windowUUID);

// The Swift-generated declarations are noexcept in C++, so these are too: a C++ or
// Objective-C++ client that includes both would otherwise see conflicting declarations.
#ifndef ACTIONUI_NOEXCEPT
#  if defined(__cplusplus) && __cplusplus >= 201103L
#    define ACTIONUI_NOEXCEPT noexcept
#  else
#    define ACTIONUI_NOEXCEPT
#  endif
#endif

// MARK: - Functions
//
// Strings are null-terminated UTF-8. A returned `char *` is the caller's: free it with
// actionUIFreeString (ActionUIC.h). A returned `const char *` belongs to the library. Handlers
// may be NULL, which removes the handler.

// Lifecycle handlers
void actionUIAppSetWillFinishLaunchingHandler(ActionUIAppLifecycleHandler handler) ACTIONUI_NOEXCEPT;
void actionUIAppSetDidFinishLaunchingHandler(ActionUIAppLifecycleHandler handler) ACTIONUI_NOEXCEPT;
void actionUIAppSetWillBecomeActiveHandler(ActionUIAppLifecycleHandler handler) ACTIONUI_NOEXCEPT;
void actionUIAppSetDidBecomeActiveHandler(ActionUIAppLifecycleHandler handler) ACTIONUI_NOEXCEPT;
void actionUIAppSetWillResignActiveHandler(ActionUIAppLifecycleHandler handler) ACTIONUI_NOEXCEPT;
void actionUIAppSetDidResignActiveHandler(ActionUIAppLifecycleHandler handler) ACTIONUI_NOEXCEPT;
void actionUIAppSetWillTerminateHandler(ActionUIAppLifecycleHandler handler) ACTIONUI_NOEXCEPT;
void actionUIAppSetShouldTerminateHandler(ActionUIAppShouldTerminateHandler handler) ACTIONUI_NOEXCEPT;
void actionUIAppSetWindowWillCloseHandler(ActionUIAppWindowHandler handler) ACTIONUI_NOEXCEPT;  // read the window's values here: its model is removed after the handler returns
void actionUIAppSetWindowWillPresentHandler(ActionUIAppWindowHandler handler) ACTIONUI_NOEXCEPT;

// The application
void actionUIAppSetName(const char *name) ACTIONUI_NOEXCEPT;
void actionUIAppSetApplicationID(const char *applicationID) ACTIONUI_NOEXCEPT;  // reverse DNS; needed on Linux, the AppUserModelID on Windows, nothing on Apple (the bundle identifier)
void actionUIAppSetIcon(const char *path) ACTIONUI_NOEXCEPT;
void actionUIAppSetResourceFolder(const char *path) ACTIONUI_NOEXCEPT;  // the folder of the app's resources, looked up first (Apple: then the main bundle; Linux: else the program's folder, or Contents/Resources for a program in Contents/Linux); an interpreted host passes its script's; NULL: the platform's own place only
void actionUIAppRun(void) ACTIONUI_NOEXCEPT;
void actionUIAppTerminate(void) ACTIONUI_NOEXCEPT;
void actionUIAppLoadMenuBar(const char *jsonString) ACTIONUI_NOEXCEPT;  // jsonString may be NULL; Linux: the commands go in each window's primary menu (GNOME has no menu bar)

// Preferences and folders, for app logic in another language (a guest of the SwiftUI App shell, a Rust program). Any
// thread. On Linux and Windows the preferences are preferences.json (one JSON object of strings) in $XDG_CONFIG_HOME/<name>
// (~/.config/<name>) or %LOCALAPPDATA%\<name>, and the data folder is $XDG_DATA_HOME/<name> (~/.local/share/<name>) or
// %LOCALAPPDATA%\<name>; <name> is the application ID (actionUIAppSetApplicationID), else the program's name.
char *actionUIAppGetPreference(const char *key) ACTIONUI_NOEXCEPT;  // a string by key (Apple: UserDefaults.standard, shared with the app's Swift code); a number stored by other code reads as its text, other values as NULL; NULL when there is none or the key is NULL or empty
bool actionUIAppSetPreference(const char *key, const char *value) ACTIONUI_NOEXCEPT;  // value NULL removes it; false for a NULL or empty key (on Linux and Windows also when the file cannot be saved)
char *actionUIAppGetResourceFolder(void) ACTIONUI_NOEXCEPT;  // the folder actionUIAppSetResourceFolder set, else the app bundle's resources (Linux: the program's folder, or Contents/Resources for a program in Contents/Linux; Windows: its Resources folder when it has one, else its folder); NULL when there is none
char *actionUIAppGetDataFolder(void) ACTIONUI_NOEXCEPT;  // a folder for the app's own files, made if needed: Application Support (on macOS outside an app sandbox, a folder in it named after the bundle identifier, else the program); NULL when it cannot be made
char *actionUIAppReadResource(const char *name, ptrdiff_t *outLength) ACTIONUI_NOEXCEPT;  // the bytes of a file among the app's resources, by its name with its extension ("stations.txt"; a name with "/" is refused, and on Windows also one with "\" or ":" or a device's name): on Apple systems the resource folder, then the bundle; on Linux the resource folder (the host's, else the program's, as above); on Windows the host's resource folder alone, else the program's Resources folder, then the program's folder; on Android the resource folder when one is set, then the app's assets/ folder (Android's place for bundled files; images found by assetName are drawables, not these). A NUL follows the bytes, so actionUIFreeString frees them; *outLength (may be NULL) is their count without it. NULL (and *outLength 0) when there is no such file or it cannot be read. Any thread

// Windows
void actionUIAppLoadAndPresentWindow(const char *urlString, const char *windowUUID, const char *title) ACTIONUI_NOEXCEPT;  // a URL, an absolute path, or the name of a file among the app's resources: on Apple systems the resource folder, then the bundle; on Linux the resource folder, then the program's (its folder, or Contents/Resources for a program in Contents/Linux); on Windows the resource folder, then the program's Resources folder and its folder; on Android the app's assets; title may be NULL
void actionUIAppLoadAndPresentWindowFromJSON(const char *jsonString, const char *windowUUID, const char *title) ACTIONUI_NOEXCEPT;  // title may be NULL
void actionUIAppCloseWindow(const char *windowUUID) ACTIONUI_NOEXCEPT;

// Alerts and file panels (configJSON may be NULL)
char *actionUIAppRunAlert(const char *configJSON) ACTIONUI_NOEXCEPT;
char *actionUIAppRunOpenPanel(const char *configJSON) ACTIONUI_NOEXCEPT;
char *actionUIAppRunSavePanel(const char *configJSON) ACTIONUI_NOEXCEPT;

// The remote server (socketPath may be NULL for the default)
bool actionUIAppStartRemoteServer(const char *socketPath) ACTIONUI_NOEXCEPT;
void actionUIAppStopRemoteServer(void) ACTIONUI_NOEXCEPT;
const char *actionUIAppRemoteServerToken(void) ACTIONUI_NOEXCEPT;
bool actionUIAppRemoteCopyServerToken(char *outToken, ptrdiff_t outTokenSize) ACTIONUI_NOEXCEPT;  // false if outToken is NULL or too small; ptrdiff_t is Swift Int on every platform
const char *actionUIAppRemoteServerEndpoint(void) ACTIONUI_NOEXCEPT;
bool actionUIAppRemoteEnablePerformAction(void) ACTIONUI_NOEXCEPT;  // turns on actionui.performAction for a test harness; false if no server runs
bool actionUIAppRemoteUnexportToken(void) ACTIONUI_NOEXCEPT;  // removes ACTIONUI_REMOTE_TOKEN from this process's environment; the token stays valid
bool actionUIAppRemoteMintToken(const char *label, char *outToken, ptrdiff_t outTokenSize) ACTIONUI_NOEXCEPT;  // a new token under label, for one child; 128 bytes is enough
void actionUIAppRemoteRevokeTokensWithLabel(const char *label) ACTIONUI_NOEXCEPT;  // withdraws every token minted under label

#ifdef __cplusplus
}
#endif

#endif /* ActionUIApp_h */
