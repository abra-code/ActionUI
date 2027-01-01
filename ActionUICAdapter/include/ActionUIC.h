// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

//
//  ActionUIC.h
//  ActionUICAdapter
//
//  C interface for ActionUI, enabling integration with C-based languages.
//  Part of the ActionUI project - provides a dynamic framework for C bindings.
//
//  The types (enums, callback typedefs) and a prototype for every function, so plain C
//  clients can call ActionUI. The Swift compiler also declares the @c functions, in
//  ActionUICAdapter-Swift.h. The two declarations must agree: HeaderCheck/ActionUICHeaderCheck.c
//  includes both, so a differing type fails the build, and Scripts/check-c-prototypes.sh
//  checks that every function has a prototype here.
//
//  Bool types: the functions use Swift's CBool (= C stdbool.h bool) for all boolean
//  parameters and return values; the generated header emits `bool`.
//
//  Threads: the functions may be called from any thread. Off the main thread, a call that
//  reads or changes the UI and returns a value waits until the main thread has run it, as do
//  actionUIRemoveWindow, actionUISetTrustPolicy and, in ActionUIApp.h, opening a window (and
//  closing one under the SwiftUI App shell); most calls that return nothing are queued and
//  return at once. So the main thread must never wait for a thread that calls these functions:
//  both would wait forever.
//

#ifndef ActionUIC_h
#define ActionUIC_h

#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

// MARK: - Logging

/// Log levels matching ActionUI.LoggerLevel
typedef enum {
    ActionUILogLevelError   = 1,
    ActionUILogLevelWarning = 2,
    ActionUILogLevelInfo    = 3,
    ActionUILogLevelDebug   = 4,
    ActionUILogLevelVerbose = 5
} ActionUILogLevel;

/// Logger callback function type.
/// Parameters: message (null-terminated UTF-8 C string), level
/// ActionUI calls it on the main thread only. A message logged on another thread (the remote
/// server logs from its own) is passed to the main thread first, so it arrives later than
/// the messages the main thread logs in the meantime. The message is valid during the call.
typedef void (*ActionUILoggerCallback)(const char* message, ActionUILogLevel level);

// MARK: - Action Handling

/// Action handler callback function type.
/// Parameters: actionID, windowUUID, viewID, viewPartID, contextJSON (nullable)
typedef void (*ActionUIActionHandler)(const char* actionID,
                                      const char* windowUUID,
                                      int64_t     viewID,
                                      int64_t     viewPartID,
                                      const char* contextJSON);

// MARK: - Modal Presentation

/// Modal presentation style.
typedef enum {
    ActionUIModalStyleSheet           = 0,
    ActionUIModalStyleFullScreenCover = 1
} ActionUIModalStyle;

/// Button role for dialog buttons.
typedef enum {
    ActionUIButtonRoleDefault     = 0,  ///< Normal prominence (no special role)
    ActionUIButtonRoleCancel      = 1,  ///< Cancel action
    ActionUIButtonRoleDestructive = 2   ///< Destructive action (red tint)
} ActionUIButtonRole;

// MARK: - Runtime Structural Mutations

/// Insert position for actionUIInsertElement / actionUIInsertRow.
/// Pass positionParam = 0 for Append and Prepend.
/// For At, positionParam is the target index.
/// For Before/After, positionParam is the sibling's viewID.
/// Before and After are invalid for row containers — use Append, Prepend, or At.
typedef enum {
    ActionUIInsertPositionAppend  = 0,  ///< Append to the end of the container
    ActionUIInsertPositionPrepend = 1,  ///< Prepend to the beginning of the container
    ActionUIInsertPositionAt      = 2,  ///< Insert at positionParam index
    ActionUIInsertPositionBefore  = 3,  ///< Insert before the sibling with positionParam id (flat containers only)
    ActionUIInsertPositionAfter   = 4   ///< Insert after the sibling with positionParam id (flat containers only)
} ActionUIInsertPosition;

// MARK: - Origins and Trust

/// How far content is trusted. ActionUI JSON the host passes in, or a file in the app's resources, is
/// trusted; one a LoadableView loads from a server or from a file elsewhere is less trusted, as is
/// anything inside it.
typedef enum {
    ActionUITrustLessTrusted = 0,
    ActionUITrustTrusted     = 1
} ActionUITrust;

/// Trust callback: the trust of content a LoadableView loads from `sourceJSON` (an origin's
/// "source" with its "path" or "url", such as {"source":"remote","url":"https://example.com/v.json"})
/// inside content of origin `parentOriginJSON` (NULL only for a window's root; a LoadableView whose
/// surroundings cannot be told gets a less-trusted parent, so its content is less trusted by
/// default), given ActionUI's own decision `byDefault`. Return byDefault to keep it; any value other than ActionUITrustTrusted
/// means less trusted.
typedef ActionUITrust (*ActionUITrustCallback)(const char* sourceJSON,
                                              const char* parentOriginJSON,
                                              ActionUITrust byDefault);

/// Capability callback: whether content of origin `originJSON` may do `capabilityJSON`, given
/// ActionUI's own decision `byDefault`. The capability is {"capability": kind} plus, by kind:
/// "load" {"source": {...}}, "openLink" {"url"}, "webView" {"url"} (null for inline html),
/// "webViewBaseURL" {"url"}, "webViewUserScripts", "webViewPersistentData",
/// "webViewScriptFile" {"path"}, "readLocalFile" {"path"}, "playMedia" {"url"}, "windowTitle", "presentModal",
/// "menuCommands", "action" {"actionID"}, "hostSurface" {"surfaceName"}.
typedef bool (*ActionUICapabilityCallback)(const char* capabilityJSON,
                                           const char* originJSON,
                                           bool byDefault);

// MARK: - WebView Downloads

/// Download callback: a WebView's page asks to save a file. `downloadJSON` is {"url": where it comes
/// from (a data: address without its data, at most 2048 characters), "suggestedFilename": the
/// page's or server's name made safe as one file name, "mimeType" and "expectedLength" in bytes
/// (each null when the server gave none), "windowUUID", "viewID", "trust": "trusted" for the app's
/// own content or "lessTrusted"}. Answer once with actionUIAnswerWebViewDownload(requestID, ...),
/// inside the callback or later; the download waits. A page can start a download without a click.
typedef void (*ActionUIWebViewDownloadCallback)(const char* downloadJSON, uint64_t requestID);

/// Ended callback: a download that was given a path ended. `error` is NULL when the file is
/// complete at `path`; else it says why it failed, and the file may be missing or partial.
typedef void (*ActionUIWebViewDownloadEndedCallback)(const char* downloadJSON, const char* path,
                                                     const char* error);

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
// actionUIFreeString. NULL is allowed only where a parameter is marked "may be NULL"; a NULL
// return means failure or nothing found, and actionUIGetLastError says which.

// Library, errors and logging
char *actionUIGetVersion(void) ACTIONUI_NOEXCEPT;  // ActionUI's version, such as "0.9.0"
char *actionUIGetLastError(void) ACTIONUI_NOEXCEPT;
void actionUIClearError(void) ACTIONUI_NOEXCEPT;
void actionUIFreeString(char *str) ACTIONUI_NOEXCEPT;
void actionUISetLogger(ActionUILoggerCallback callback) ACTIONUI_NOEXCEPT;  // callback may be NULL
void actionUILog(const char *message, ActionUILogLevel level) ACTIONUI_NOEXCEPT;

// Action handlers
bool actionUIRegisterActionHandler(const char *actionID, ActionUIActionHandler handler) ACTIONUI_NOEXCEPT;
bool actionUIUnregisterActionHandler(const char *actionID) ACTIONUI_NOEXCEPT;
void actionUISetDefaultActionHandler(ActionUIActionHandler handler) ACTIONUI_NOEXCEPT;  // handler may be NULL
void actionUIRemoveDefaultActionHandler(void) ACTIONUI_NOEXCEPT;

// Element values
bool actionUISetElementValueJSON(const char *windowUUID, int64_t viewID, int64_t viewPartID, const char *valueJSON) ACTIONUI_NOEXCEPT;
char *actionUIGetElementValueJSON(const char *windowUUID, int64_t viewID, int64_t viewPartID) ACTIONUI_NOEXCEPT;
bool actionUISetElementValueString(const char *windowUUID, int64_t viewID, int64_t viewPartID, const char *valueString, const char *contentType) ACTIONUI_NOEXCEPT;  // contentType may be NULL
char *actionUIGetElementValueString(const char *windowUUID, int64_t viewID, int64_t viewPartID, const char *contentType) ACTIONUI_NOEXCEPT;  // contentType may be NULL
bool actionUIAppendElementText(const char *windowUUID, int64_t viewID, const char *text) ACTIONUI_NOEXCEPT;  // appends to a String value (TextEditor, TextField)
bool actionUISetIntValue(const char *windowUUID, int64_t viewID, int64_t viewPartID, int64_t value) ACTIONUI_NOEXCEPT;
bool actionUIGetIntValue(const char *windowUUID, int64_t viewID, int64_t viewPartID, int64_t *outValue) ACTIONUI_NOEXCEPT;
bool actionUISetDoubleValue(const char *windowUUID, int64_t viewID, int64_t viewPartID, double value) ACTIONUI_NOEXCEPT;
bool actionUIGetDoubleValue(const char *windowUUID, int64_t viewID, int64_t viewPartID, double *outValue) ACTIONUI_NOEXCEPT;
bool actionUISetBoolValue(const char *windowUUID, int64_t viewID, int64_t viewPartID, bool value) ACTIONUI_NOEXCEPT;
bool actionUIGetBoolValue(const char *windowUUID, int64_t viewID, int64_t viewPartID, bool *outValue) ACTIONUI_NOEXCEPT;
bool actionUISetStringValue(const char *windowUUID, int64_t viewID, int64_t viewPartID, const char *value) ACTIONUI_NOEXCEPT;
char *actionUIGetStringValue(const char *windowUUID, int64_t viewID, int64_t viewPartID) ACTIONUI_NOEXCEPT;

// Properties, states and element info
bool actionUISetElementPropertyJSON(const char *windowUUID, int64_t viewID, const char *propertyName, const char *valueJSON) ACTIONUI_NOEXCEPT;
char *actionUIGetElementPropertyJSON(const char *windowUUID, int64_t viewID, const char *propertyName) ACTIONUI_NOEXCEPT;
bool actionUISetElementStateJSON(const char *windowUUID, int64_t viewID, const char *key, const char *valueJSON) ACTIONUI_NOEXCEPT;
char *actionUIGetElementStateJSON(const char *windowUUID, int64_t viewID, const char *key) ACTIONUI_NOEXCEPT;
bool actionUISetElementStateFromString(const char *windowUUID, int64_t viewID, const char *key, const char *value) ACTIONUI_NOEXCEPT;
char *actionUIGetElementStateString(const char *windowUUID, int64_t viewID, const char *key) ACTIONUI_NOEXCEPT;
char *actionUIGetElementInfoJSON(const char *windowUUID) ACTIONUI_NOEXCEPT;

// Windows
void actionUIRemoveWindow(const char *windowUUID) ACTIONUI_NOEXCEPT;  // forgets a closed window's model
bool actionUIGetContentSizeLimits(const char *windowUUID, double *outMinWidth, double *outMinHeight, double *outMaxWidth, double *outMaxHeight) ACTIONUI_NOEXCEPT;  // macOS, Linux and Windows; any out pointer may be NULL

// Rows and selection (Table, List)
bool actionUISetElementRowsJSON(const char *windowUUID, int64_t viewID, const char *rowsJSON) ACTIONUI_NOEXCEPT;
bool actionUIAppendElementRowsJSON(const char *windowUUID, int64_t viewID, const char *rowsJSON) ACTIONUI_NOEXCEPT;
char *actionUIGetElementRowsJSON(const char *windowUUID, int64_t viewID) ACTIONUI_NOEXCEPT;
void actionUIClearElementRows(const char *windowUUID, int64_t viewID) ACTIONUI_NOEXCEPT;
int64_t actionUIGetElementColumnCount(const char *windowUUID, int64_t viewID) ACTIONUI_NOEXCEPT;
bool actionUISelectElementRowByIndex(const char *windowUUID, int64_t viewID, int64_t index) ACTIONUI_NOEXCEPT;
int64_t actionUISelectElementRowWithContent(const char *windowUUID, int64_t viewID, const char *text, int64_t column) ACTIONUI_NOEXCEPT;
void actionUIClearElementSelection(const char *windowUUID, int64_t viewID) ACTIONUI_NOEXCEPT;

// Structural mutations
int64_t actionUIInsertElement(const char *windowUUID, int64_t parentID, const char *json, const char *container, ActionUIInsertPosition position, int64_t positionParam) ACTIONUI_NOEXCEPT;  // container may be NULL; returns -1 on failure
char *actionUIInsertRow(const char *windowUUID, int64_t parentID, const char *json, const char *container, ActionUIInsertPosition position, int64_t positionParam) ACTIONUI_NOEXCEPT;  // container may be NULL
bool actionUIRemoveElement(const char *windowUUID, int64_t viewID) ACTIONUI_NOEXCEPT;

// Modals, dialogs and toasts
bool actionUIPresentModal(const char *windowUUID, const char *jsonString, const char *format, ActionUIModalStyle style, const char *onDismissActionID) ACTIONUI_NOEXCEPT;  // onDismissActionID may be NULL
void actionUIDismissModal(const char *windowUUID) ACTIONUI_NOEXCEPT;
bool actionUIPresentAlert(const char *windowUUID, const char *title, const char *message, const char *buttonsJSON) ACTIONUI_NOEXCEPT;  // message and buttonsJSON may be NULL
bool actionUIPresentConfirmationDialog(const char *windowUUID, const char *title, const char *message, const char *buttonsJSON) ACTIONUI_NOEXCEPT;  // message may be NULL
void actionUIDismissDialog(const char *windowUUID) ACTIONUI_NOEXCEPT;
bool actionUIPresentToast(const char *windowUUID, const char *message, double duration, const char *actionTitle, const char *actionID) ACTIONUI_NOEXCEPT;  // actionTitle and actionID may be NULL
void actionUIDismissToast(const char *windowUUID) ACTIONUI_NOEXCEPT;

// Origins and trust policy
// - the origin of element viewID's content as JSON: "source" ("host", "resource" or "file" with "path",
//   "remote" with "url"), "trust" ("trusted" or "lessTrusted"), and "parentID", the LoadableView it was
//   loaded into (left out for a window's root); NULL (error set) when the window has no such element;
char *actionUIGetElementOrigin(const char *windowUUID, int64_t viewID) ACTIONUI_NOEXCEPT;
// - the host's trust policy, for all windows: either callback may be NULL to keep ActionUI's own decisions
//   for it, both NULL restore ActionUI's own policy; set it before loading content. The callbacks are
//   called on the main thread, often (as elements draw), and should return quickly.
void actionUISetTrustPolicy(ActionUITrustCallback trust, ActionUICapabilityCallback allows) ACTIONUI_NOEXCEPT;

// WebView downloads
// - the host's say over the files WebViews save, for all windows. With no handler, which is the default,
//   no WebView saves a file. decide NULL removes the handler (ended is then not kept either), and setting or removing one cancels
//   the downloads still waiting for an answer; ended may be
//   NULL. Both are called on the main thread;
void actionUISetWebViewDownloadHandler(ActionUIWebViewDownloadCallback decide, ActionUIWebViewDownloadEndedCallback ended) ACTIONUI_NOEXCEPT;
// - the answer to one download callback: an absolute path to save the file at, or NULL to save nothing. The
//   path's folder must exist and nothing may be at the path yet (a host that replaces a file removes the old
//   one first); a path that breaks either rule saves nothing. Any thread. False (error set) for a requestID
//   that is unknown or already answered;
bool actionUIAnswerWebViewDownload(uint64_t requestID, const char *destinationPath) ACTIONUI_NOEXCEPT;  // destinationPath may be NULL

// Configuration, for all windows, as JSON: "limits" ("maximumJSONSize" in bytes, "loadBudget" with "loads"
// and "seconds", "maximumNestingDepth", "maximumDownloadTime" in seconds or null), "trust" ("trustedOrigins": https origins whose ActionUI JSON is
// trusted, inside trusted content and by the address it finally came from; "remoteImages": when web images
// in Markdown load where the ActionUI JSON does not say, "automatic", "on-click" (the default) or "never";
// "remoteImagesLimit": the most an element may ask for, "automatic" by default; "remoteImageOrigins": https
// origins whose images load at once where others wait for a click, none by default), "resourceFolder" (a path or
// null), "addOns" (a section per add-on name). Set it before the first window loads; it is fixed after that.
// Both calls may be made from any thread.
// - changes the keys configurationJSON names and keeps the rest; false (error set, nothing changed) for
//   JSON that is not valid, an unknown key, a wrong value, an origin that is not https, or once fixed;
bool actionUISetConfigurationJSON(const char *configurationJSON) ACTIONUI_NOEXCEPT;
// - the configuration in effect, as JSON with every key;
char *actionUIGetConfigurationJSON(void) ACTIONUI_NOEXCEPT;

// Main thread, for a binding's own threading (a language runtime's work handed to the main thread, its
// main-thread-only calls):
// - runs callback(context) on the main thread, after the work queued before it (ActionUI's own included),
//   once the main loop runs: actionUIAppRun's, or a host's own (on Linux once actionUIInstallMainLoopBridge
//   was called or a host window was filled). Never at once, also when called on the main thread. Any
//   thread; callback NULL does nothing;
typedef void (*ActionUIMainThreadCallback)(void *context);
void actionUIRunOnMainThread(ActionUIMainThreadCallback callback, void *context) ACTIONUI_NOEXCEPT;
// - whether the calling thread is the one ActionUI takes for the main thread (the one its main queue runs
//   on: on Linux and Windows the thread that loaded the library).
bool actionUIIsMainThread(void) ACTIONUI_NOEXCEPT;

// Apple only (ActionUIC+Apple.swift): a build for another platform has no such functions.
#if defined(__APPLE__)
void *actionUILoadHostingControllerFromURL(const char *urlString, const char *windowUUID, bool isContentView) ACTIONUI_NOEXCEPT;  // NSHostingController on macOS, UIView on iOS; retained
#endif
// Linux only (ActionUIC+Linux.swift), the counterpart of the hosting controller for a host that runs its own
// GtkApplication: fills gtkWindow (an AdwApplicationWindow or AdwWindow the host made, not presented yet) with
// the ActionUI JSON as ActionUI fills its own windows (header bar with the toolbar items and the primary menu,
// toasts, scrolling, the JSON's modals and alerts) and sets its default size; subtitle may be NULL. The
// host presents and closes the window; closing it keeps the model, which actionUIRemoveWindow removes. The
// JSON is the window's content (not a WindowGroup).
// false (error set) when the JSON cannot be loaded (the window shows why) or the window cannot be filled.
#if defined(__linux__)
bool actionUILoadIntoHostWindowFromURL(void *gtkWindow, const char *urlString, const char *windowUUID, const char *subtitle) ACTIONUI_NOEXCEPT;  // a path or file URL
bool actionUILoadIntoHostWindowFromJSON(void *gtkWindow, const char *jsonString, const char *windowUUID, const char *subtitle) ACTIONUI_NOEXCEPT;
// For a host that runs its own GtkApplication (ActionUI's own application does these itself):
// - starts running main-actor work (C calls from other threads, the remote bridge's answers) under the GLib
//   main loop now, rather than when the first window is filled; main thread only, later calls do nothing;
void actionUIInstallMainLoopBridge(void) ACTIONUI_NOEXCEPT;
// - adds menu commands (a JSON array of CommandMenu and CommandGroup elements, macOS menu bar JSON) to
//   the primary menu of every window's header bar, as actions of the default GApplication that fire their
//   actionID for the active window; successive calls add; false (error set) for JSON that is not an array;
bool actionUILoadMenuBarJSON(const char *json) ACTIONUI_NOEXCEPT;
// - loads such commands under key, in place of the ones loaded under that key before and where they were
//   (at the end the first time); an empty array removes them: for a part a host keeps current (Open Recent);
//   false (error set, menu unchanged) for a missing key or JSON that is not an array;
bool actionUIReplaceMenuBarJSON(const char *key, const char *json) ACTIONUI_NOEXCEPT;
// - the height of the bars ActionUI put above the content of the window showing windowUUID (header bar,
//   subtitle line; not a bottom toolbar), a host's window or ActionUI's own, to add to a size below the bars
//   for the window's size; -1 (error set) for no such window.
double actionUIGetWindowBarsHeight(const char *windowUUID) ACTIONUI_NOEXCEPT;
#endif
// Windows only (ActionUIC+Windows.swift), the same for a host that runs its own WinUI application: fills
// xamlWindow (a Microsoft.UI.Xaml.Window the host made, its IInspectable pointer, winrt::get_abi(window))
// with the ActionUI JSON's UI as its content and sets its size from it; subtitle is accepted, not shown
// yet. The host shows and closes the window; closing it keeps the model, which actionUIRemoveWindow removes.
// false (error set) when the JSON cannot be loaded (the window shows why) or xamlWindow is no WinUI window. The host's
// Application is set up as a XAML app's is (XamlControlsResources merged into its resources, IXamlMetadataProvider
// forwarding to the controls' provider): ActionUI's controls take their styles from it. While it runs,
// actionUIAppRun is refused (a process has one WinUI Application).
// actionUIInstallMainLoopBridge: main-actor work runs under the host's loop from now on (filling a window
// installs it too); UI thread only, while the host's application runs; later calls do nothing.
// (actionUIRunOnMainThread and actionUIIsMainThread, which bindings use on Windows too, are declared above
// for every platform.)
#if defined(_WIN32)
bool actionUILoadIntoHostWindowFromURL(void *xamlWindow, const char *urlString, const char *windowUUID, const char *subtitle) ACTIONUI_NOEXCEPT;  // a path or file URL
bool actionUILoadIntoHostWindowFromJSON(void *xamlWindow, const char *jsonString, const char *windowUUID, const char *subtitle) ACTIONUI_NOEXCEPT;
void actionUIInstallMainLoopBridge(void) ACTIONUI_NOEXCEPT;
#endif

#ifdef __cplusplus
}
#endif

#endif /* ActionUIC_h */
