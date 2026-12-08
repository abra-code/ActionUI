// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

//! Raw declarations of the ActionUI C functions, and the link setup for what implements
//! them: the static frameworks on macOS, `libActionUI.so` from the ActionUI library
//! package on Linux. A guest (iOS, or the `guest` feature) links nothing: the app that starts it links
//! ActionUI. No logic lives here; use the `actionui` crate.
//!
//! The declarations are written by hand, so a build needs no C header parser (bindgen
//! and libclang). `tests/declarations.rs` compares this file with the frameworks'
//! generated headers on macOS, and with the package's C headers on Linux, and fails on
//! any difference. Declarations Linux lacks are in blocks marked Apple only (macOS and iOS).
//!
//! Rules that hold for every function, unless its comment says otherwise:
//! - Strings are null-terminated UTF-8.
//! - A returned `*mut c_char` is owned by the caller and released with
//!   [`actionUIFreeString`]. A returned `*const c_char` is owned by ActionUI.
//! - Functions may be called from any thread; they move to the main thread themselves.
//!   Setters do so asynchronously, getters wait for the result.
//! - Callbacks are invoked on the main thread.

// On Android as a HostSurface client only the HostSurface declarations are used (libactionui_hostsurface.so);
// the C interface's are declared but never called, so nothing links them. A guest links libactionui.so.
#![cfg(any(target_os = "macos", target_os = "ios", target_os = "linux", target_os = "windows", all(target_os = "android", any(feature = "guest", feature = "host-surface"))))]
#![allow(non_snake_case)]

/// The HostSurface add-on: an element the program draws into with its own renderer.
#[cfg(all(feature = "host-surface", any(target_os = "macos", target_os = "ios", target_os = "linux", target_os = "windows", target_os = "android")))]
pub mod host_surface;

use std::ffi::{c_char, c_int, c_void};

// MARK: - Types (ActionUIC.h)

/// One of the `ACTIONUI_LOG_LEVEL_*` values.
pub type ActionUILogLevel = c_int;
pub const ACTIONUI_LOG_LEVEL_ERROR: ActionUILogLevel = 1;
pub const ACTIONUI_LOG_LEVEL_WARNING: ActionUILogLevel = 2;
pub const ACTIONUI_LOG_LEVEL_INFO: ActionUILogLevel = 3;
pub const ACTIONUI_LOG_LEVEL_DEBUG: ActionUILogLevel = 4;
pub const ACTIONUI_LOG_LEVEL_VERBOSE: ActionUILogLevel = 5;

/// One of the `ACTIONUI_MODAL_STYLE_*` values.
pub type ActionUIModalStyle = c_int;
pub const ACTIONUI_MODAL_STYLE_SHEET: ActionUIModalStyle = 0;
pub const ACTIONUI_MODAL_STYLE_FULL_SCREEN_COVER: ActionUIModalStyle = 1;

/// One of the `ACTIONUI_BUTTON_ROLE_*` values. Used inside the buttons JSON, as a number.
pub type ActionUIButtonRole = c_int;
pub const ACTIONUI_BUTTON_ROLE_DEFAULT: ActionUIButtonRole = 0;
pub const ACTIONUI_BUTTON_ROLE_CANCEL: ActionUIButtonRole = 1;
pub const ACTIONUI_BUTTON_ROLE_DESTRUCTIVE: ActionUIButtonRole = 2;

/// One of the `ACTIONUI_INSERT_POSITION_*` values.
pub type ActionUIInsertPosition = c_int;
pub const ACTIONUI_INSERT_POSITION_APPEND: ActionUIInsertPosition = 0;
pub const ACTIONUI_INSERT_POSITION_PREPEND: ActionUIInsertPosition = 1;
/// `positionParam` is the target index.
pub const ACTIONUI_INSERT_POSITION_AT: ActionUIInsertPosition = 2;
/// `positionParam` is the sibling's view ID. Flat containers only.
pub const ACTIONUI_INSERT_POSITION_BEFORE: ActionUIInsertPosition = 3;
/// `positionParam` is the sibling's view ID. Flat containers only.
pub const ACTIONUI_INSERT_POSITION_AFTER: ActionUIInsertPosition = 4;

/// Receives every log message: `(message, level)`.
pub type ActionUILoggerCallback = Option<unsafe extern "C" fn(*const c_char, ActionUILogLevel)>;

/// Receives an action: `(actionID, windowUUID, viewID, viewPartID, contextJSON)`.
/// `contextJSON` is null when the action carries no context. The strings are valid
/// only for the duration of the call.
pub type ActionUIActionHandler =
    Option<unsafe extern "C" fn(*const c_char, *const c_char, i64, i64, *const c_char)>;

/// One of the `ACTIONUI_TRUST_*` values: how far content is trusted.
pub type ActionUITrust = c_int;
pub const ACTIONUI_TRUST_LESS_TRUSTED: ActionUITrust = 0;
pub const ACTIONUI_TRUST_TRUSTED: ActionUITrust = 1;

/// The trust of content a LoadableView loads: `(sourceJSON, parentOriginJSON, byDefault)`,
/// returning the trust to use. `parentOriginJSON` is null only for a window's root; a
/// LoadableView whose surroundings cannot be told gets a less-trusted parent. Only
/// [`ACTIONUI_TRUST_TRUSTED`] means trusted. The strings are valid only for the call.
pub type ActionUITrustCallback = Option<unsafe extern "C" fn(*const c_char, *const c_char, ActionUITrust) -> ActionUITrust>;

/// Whether content may do something: `(capabilityJSON, originJSON, byDefault)`, returning
/// the decision to use. The strings are valid only for the call.
pub type ActionUICapabilityCallback = Option<unsafe extern "C" fn(*const c_char, *const c_char, bool) -> bool>;

/// Work for the main thread: `(context)` (actionUIRunOnMainThread).
pub type ActionUIMainThreadCallback = Option<unsafe extern "C" fn(*mut c_void)>;

// MARK: - Types (ActionUIApp.h)

pub type ActionUIAppLifecycleHandler = Option<unsafe extern "C" fn()>;

/// Returns true to allow termination, false to cancel it.
pub type ActionUIAppShouldTerminateHandler = Option<unsafe extern "C" fn() -> bool>;

/// Receives the UUID of the window the event is about.
pub type ActionUIAppWindowHandler = Option<unsafe extern "C" fn(*const c_char)>;

// MARK: - ActionUICAdapter

#[rustfmt::skip] // tests/declarations.rs reads one declaration per line
unsafe extern "C" {
    pub fn actionUIGetVersion() -> *mut c_char;
    pub fn actionUIFreeString(str: *mut c_char);

    pub fn actionUISetLogger(callback: ActionUILoggerCallback);
    pub fn actionUILog(message: *const c_char, level: ActionUILogLevel);

    pub fn actionUIGetLastError() -> *mut c_char;
    pub fn actionUIClearError();

    pub fn actionUIRegisterActionHandler(actionID: *const c_char, handler: ActionUIActionHandler) -> bool;
    pub fn actionUIUnregisterActionHandler(actionID: *const c_char) -> bool;
    pub fn actionUISetDefaultActionHandler(handler: ActionUIActionHandler);
    pub fn actionUIRemoveDefaultActionHandler();

    pub fn actionUISetElementValueJSON(windowUUID: *const c_char, viewID: i64, viewPartID: i64, valueJSON: *const c_char) -> bool;
    pub fn actionUIGetElementValueJSON(windowUUID: *const c_char, viewID: i64, viewPartID: i64) -> *mut c_char;
    pub fn actionUISetElementValueString(windowUUID: *const c_char, viewID: i64, viewPartID: i64, valueString: *const c_char, contentType: *const c_char) -> bool;
    pub fn actionUIGetElementValueString(windowUUID: *const c_char, viewID: i64, viewPartID: i64, contentType: *const c_char) -> *mut c_char;

    pub fn actionUISetIntValue(windowUUID: *const c_char, viewID: i64, viewPartID: i64, value: i64) -> bool;
    pub fn actionUISetDoubleValue(windowUUID: *const c_char, viewID: i64, viewPartID: i64, value: f64) -> bool;
    pub fn actionUISetBoolValue(windowUUID: *const c_char, viewID: i64, viewPartID: i64, value: bool) -> bool;
    pub fn actionUISetStringValue(windowUUID: *const c_char, viewID: i64, viewPartID: i64, value: *const c_char) -> bool;
    pub fn actionUIGetIntValue(windowUUID: *const c_char, viewID: i64, viewPartID: i64, outValue: *mut i64) -> bool;
    pub fn actionUIGetDoubleValue(windowUUID: *const c_char, viewID: i64, viewPartID: i64, outValue: *mut f64) -> bool;
    pub fn actionUIGetBoolValue(windowUUID: *const c_char, viewID: i64, viewPartID: i64, outValue: *mut bool) -> bool;
    pub fn actionUIGetStringValue(windowUUID: *const c_char, viewID: i64, viewPartID: i64) -> *mut c_char;

    pub fn actionUIGetElementColumnCount(windowUUID: *const c_char, viewID: i64) -> i64;
    pub fn actionUIGetElementRowsJSON(windowUUID: *const c_char, viewID: i64) -> *mut c_char;
    pub fn actionUIClearElementRows(windowUUID: *const c_char, viewID: i64);
    pub fn actionUISetElementRowsJSON(windowUUID: *const c_char, viewID: i64, rowsJSON: *const c_char) -> bool;
    pub fn actionUIAppendElementRowsJSON(windowUUID: *const c_char, viewID: i64, rowsJSON: *const c_char) -> bool;
    pub fn actionUIAppendElementText(windowUUID: *const c_char, viewID: i64, text: *const c_char) -> bool;

    pub fn actionUISelectElementRowByIndex(windowUUID: *const c_char, viewID: i64, index: i64) -> bool;
    pub fn actionUISelectElementRowWithContent(windowUUID: *const c_char, viewID: i64, text: *const c_char, column: i64) -> i64;
    pub fn actionUIClearElementSelection(windowUUID: *const c_char, viewID: i64);

    pub fn actionUIGetElementPropertyJSON(windowUUID: *const c_char, viewID: i64, propertyName: *const c_char) -> *mut c_char;
    pub fn actionUISetElementPropertyJSON(windowUUID: *const c_char, viewID: i64, propertyName: *const c_char, valueJSON: *const c_char) -> bool;

    pub fn actionUIGetElementStateJSON(windowUUID: *const c_char, viewID: i64, key: *const c_char) -> *mut c_char;
    pub fn actionUIGetElementStateString(windowUUID: *const c_char, viewID: i64, key: *const c_char) -> *mut c_char;
    pub fn actionUISetElementStateJSON(windowUUID: *const c_char, viewID: i64, key: *const c_char, valueJSON: *const c_char) -> bool;
    pub fn actionUISetElementStateFromString(windowUUID: *const c_char, viewID: i64, key: *const c_char, value: *const c_char) -> bool;

    pub fn actionUIGetElementInfoJSON(windowUUID: *const c_char) -> *mut c_char;

    /// The origin of an element's content as JSON; null (error set) for no such element.
    pub fn actionUIGetElementOrigin(windowUUID: *const c_char, viewID: i64) -> *mut c_char;
    /// The host's trust policy, for all windows; either callback may be None to keep
    /// ActionUI's own decisions for it. The callbacks run on the main thread.
    pub fn actionUISetTrustPolicy(trust: ActionUITrustCallback, allows: ActionUICapabilityCallback);

    /// Changes the keys the JSON names in ActionUI's configuration; false (error set,
    /// nothing changed) when refused. Before the first window loads; fixed after that.
    pub fn actionUISetConfigurationJSON(configurationJSON: *const c_char) -> bool;
    /// The configuration in effect, as JSON with every key.
    pub fn actionUIGetConfigurationJSON() -> *mut c_char;

    /// Runs `callback(context)` on the main thread, later, after the work ActionUI queued
    /// before it; any thread.
    pub fn actionUIRunOnMainThread(callback: ActionUIMainThreadCallback, context: *mut c_void);
    /// Whether the calling thread is the one ActionUI takes for the main thread.
    pub fn actionUIIsMainThread() -> bool;

    /// Forgets a window's model once the host is done with it. An unknown window is ignored.
    pub fn actionUIRemoveWindow(windowUUID: *const c_char);
    pub fn actionUIGetContentSizeLimits(windowUUID: *const c_char, outMinWidth: *mut f64, outMinHeight: *mut f64, outMaxWidth: *mut f64, outMaxHeight: *mut f64) -> bool;

    pub fn actionUIInsertElement(windowUUID: *const c_char, parentID: i64, json: *const c_char, container: *const c_char, position: ActionUIInsertPosition, positionParam: i64) -> i64;
    pub fn actionUIInsertRow(windowUUID: *const c_char, parentID: i64, json: *const c_char, container: *const c_char, position: ActionUIInsertPosition, positionParam: i64) -> *mut c_char;
    pub fn actionUIRemoveElement(windowUUID: *const c_char, viewID: i64) -> bool;

    pub fn actionUIPresentModal(windowUUID: *const c_char, jsonString: *const c_char, format: *const c_char, style: ActionUIModalStyle, onDismissActionID: *const c_char) -> bool;
    pub fn actionUIDismissModal(windowUUID: *const c_char);
    pub fn actionUIPresentAlert(windowUUID: *const c_char, title: *const c_char, message: *const c_char, buttonsJSON: *const c_char) -> bool;
    pub fn actionUIPresentConfirmationDialog(windowUUID: *const c_char, title: *const c_char, message: *const c_char, buttonsJSON: *const c_char) -> bool;
    pub fn actionUIDismissDialog(windowUUID: *const c_char);
    pub fn actionUIPresentToast(windowUUID: *const c_char, message: *const c_char, duration: f64, actionTitle: *const c_char, actionID: *const c_char) -> bool;
    pub fn actionUIDismissToast(windowUUID: *const c_char);
}

// MARK: - ActionUICAdapter, Apple only

#[cfg(any(target_os = "macos", target_os = "ios"))]
#[rustfmt::skip] // tests/declarations.rs reads one declaration per line
unsafe extern "C" {
    /// Returns a retained `NSHostingController` on macOS, a retained `UIView` (the hosting controller's view)
    /// on iOS; the caller owns it. For hosts that create their own windows. Main thread only.
    pub fn actionUILoadHostingControllerFromURL(urlString: *const c_char, windowUUID: *const c_char, isContentView: bool) -> *mut c_void;
}

// MARK: - ActionUICAdapter, Linux only

#[cfg(target_os = "linux")]
#[rustfmt::skip] // tests/declarations.rs reads one declaration per line
unsafe extern "C" {
    /// Fills `gtkWindow` (a GtkWindow pointer) with the document; for a host that runs its own
    /// GtkApplication.
    pub fn actionUILoadIntoHostWindowFromURL(gtkWindow: *mut c_void, urlString: *const c_char, windowUUID: *const c_char, subtitle: *const c_char) -> bool;
    pub fn actionUILoadIntoHostWindowFromJSON(gtkWindow: *mut c_void, jsonString: *const c_char, windowUUID: *const c_char, subtitle: *const c_char) -> bool;
    /// Runs main-actor work under the GLib main loop from now on; main thread only.
    pub fn actionUIInstallMainLoopBridge();
    /// Adds menu commands (a JSON array of CommandMenu and CommandGroup elements) to every window's
    /// header bar menu; false for JSON that is not an array.
    pub fn actionUILoadMenuBarJSON(json: *const c_char) -> bool;
    /// Loads such commands under `key`, in place of the ones loaded under it before.
    pub fn actionUIReplaceMenuBarJSON(key: *const c_char, json: *const c_char) -> bool;
    /// The height of the bars above the content of the window showing `windowUUID`; -1 for none.
    pub fn actionUIGetWindowBarsHeight(windowUUID: *const c_char) -> f64;
}

// MARK: - ActionUICAdapter, Windows only

#[cfg(target_os = "windows")]
#[rustfmt::skip]
unsafe extern "C" {
    /// Fills `xamlWindow` (a Microsoft.UI.Xaml.Window's IInspectable pointer) with the document; for a
    /// host that runs its own WinUI application.
    pub fn actionUILoadIntoHostWindowFromURL(xamlWindow: *mut c_void, urlString: *const c_char, windowUUID: *const c_char, subtitle: *const c_char) -> bool;
    pub fn actionUILoadIntoHostWindowFromJSON(xamlWindow: *mut c_void, jsonString: *const c_char, windowUUID: *const c_char, subtitle: *const c_char) -> bool;
    pub fn actionUIInstallMainLoopBridge();
}

// MARK: - ActionUIAppKitApplication

#[rustfmt::skip] // tests/declarations.rs reads one declaration per line
unsafe extern "C" {
    pub fn actionUIAppSetWillFinishLaunchingHandler(handler: ActionUIAppLifecycleHandler);
    pub fn actionUIAppSetDidFinishLaunchingHandler(handler: ActionUIAppLifecycleHandler);
    pub fn actionUIAppSetWillBecomeActiveHandler(handler: ActionUIAppLifecycleHandler);
    pub fn actionUIAppSetDidBecomeActiveHandler(handler: ActionUIAppLifecycleHandler);
    pub fn actionUIAppSetWillResignActiveHandler(handler: ActionUIAppLifecycleHandler);
    pub fn actionUIAppSetDidResignActiveHandler(handler: ActionUIAppLifecycleHandler);
    pub fn actionUIAppSetWillTerminateHandler(handler: ActionUIAppLifecycleHandler);
    pub fn actionUIAppSetShouldTerminateHandler(handler: ActionUIAppShouldTerminateHandler);
    pub fn actionUIAppSetWindowWillCloseHandler(handler: ActionUIAppWindowHandler);
    pub fn actionUIAppSetWindowWillPresentHandler(handler: ActionUIAppWindowHandler);

    pub fn actionUIAppSetName(name: *const c_char);
    pub fn actionUIAppSetApplicationID(applicationID: *const c_char);
    pub fn actionUIAppSetIcon(path: *const c_char);
    pub fn actionUIAppSetResourceFolder(path: *const c_char);

    /// Runs the application until it terminates. Main thread only.
    pub fn actionUIAppRun();
    pub fn actionUIAppTerminate();

    pub fn actionUIAppLoadAndPresentWindow(urlString: *const c_char, windowUUID: *const c_char, title: *const c_char);
    /// Like `actionUIAppLoadAndPresentWindow`, for a JSON definition held in memory. A null
    /// title gives the window the application's name.
    pub fn actionUIAppLoadAndPresentWindowFromJSON(jsonString: *const c_char, windowUUID: *const c_char, title: *const c_char);
    pub fn actionUIAppCloseWindow(windowUUID: *const c_char);

    pub fn actionUIAppRunAlert(configJSON: *const c_char) -> *mut c_char;
    pub fn actionUIAppRunOpenPanel(configJSON: *const c_char) -> *mut c_char;
    pub fn actionUIAppRunSavePanel(configJSON: *const c_char) -> *mut c_char;

    pub fn actionUIAppLoadMenuBar(jsonString: *const c_char);

    /// The app's preferences and folders. Any thread; a returned string is freed with actionUIFreeString.
    /// A preference by key (UserDefaults on Apple systems, preferences.json on Linux and Windows); NULL when
    /// there is none or the key is empty.
    pub fn actionUIAppGetPreference(key: *const c_char) -> *mut c_char;
    /// Sets a preference, or removes it when `value` is NULL; false for a NULL or empty key (on Linux and
    /// Windows also when the file cannot be saved).
    pub fn actionUIAppSetPreference(key: *const c_char, value: *const c_char) -> bool;
    /// The folder actionUIAppSetResourceFolder set, else the app bundle's resources.
    pub fn actionUIAppGetResourceFolder() -> *mut c_char;
    /// A folder for the app's own files, made if needed; NULL when it cannot be made.
    pub fn actionUIAppGetDataFolder() -> *mut c_char;
    /// The bytes of a file among the app's resources, by its name with its extension, with a NUL after them
    /// (freed with actionUIFreeString); `outLength` gets their count. NULL when there is none. Apple systems and
    /// Android only for now.
    pub fn actionUIAppReadResource(name: *const c_char, outLength: *mut isize) -> *mut c_char;

    pub fn actionUIAppStartRemoteServer(socketPath: *const c_char) -> bool;
    pub fn actionUIAppStopRemoteServer();
    pub fn actionUIAppRemoteServerToken() -> *const c_char;
    pub fn actionUIAppRemoteCopyServerToken(outToken: *mut c_char, outTokenSize: isize) -> bool;
    pub fn actionUIAppRemoteServerEndpoint() -> *const c_char;
    pub fn actionUIAppRemoteEnablePerformAction() -> bool;
    pub fn actionUIAppRemoteUnexportToken() -> bool;
    pub fn actionUIAppRemoteMintToken(label: *const c_char, outToken: *mut c_char, outTokenSize: isize) -> bool;
    pub fn actionUIAppRemoteRevokeTokensWithLabel(label: *const c_char);
}

// MARK: - ActionUIRemote (ActionUIRemote-Swift.h)

#[rustfmt::skip] // tests/declarations.rs reads one declaration per line
unsafe extern "C" {
    pub fn actionUIRemoteStartServer(socketPath: *const c_char, hostName: *const c_char, hostVersion: *const c_char) -> bool;
    pub fn actionUIRemoteStopServer();
    pub fn actionUIRemoteServerIsRunning() -> bool;
    pub fn actionUIRemoteServerEndpoint() -> *const c_char;
    pub fn actionUIRemoteServerToken() -> *const c_char;
    pub fn actionUIRemoteCopyServerToken(outToken: *mut c_char, outTokenSize: isize) -> bool;
    pub fn actionUIRemoteMintToken(label: *const c_char, outToken: *mut c_char, outTokenSize: isize) -> bool;
    pub fn actionUIRemoteAddToken(token: *const c_char, label: *const c_char) -> bool;
    pub fn actionUIRemoteRevokeTokensWithLabel(label: *const c_char);
    pub fn actionUIRemoteSetLimits(connections: isize, authenticationTimeoutSeconds: f64, unauthenticatedLargeLines: isize) -> bool;
    pub fn actionUIRemoteMintScopedToken(label: *const c_char, windowsJSON: *const c_char, valuesOnly: bool, outToken: *mut c_char, outTokenSize: isize) -> bool;
    pub fn actionUIRemoteSetMethodPolicy(callback: Option<unsafe extern "C" fn(*mut c_void, *const c_char, *const c_char, *const c_char) -> bool>, context: *mut c_void) -> bool;
    pub fn actionUIRemoteSetMethodPolicyValuesOnly() -> bool;
    pub fn actionUIRemoteIsValuesOnlyMethod(method: *const c_char) -> bool;
    pub fn actionUIRemoteSetRequiresToken(required: bool) -> bool;
    pub fn actionUIRemoteUnexportToken() -> bool;
    pub fn actionUIRemoteRegisterMethod(method: *const c_char, callback: Option<unsafe extern "C" fn(*mut c_void, *const c_char, *const c_char) -> *mut c_char>, context: *mut c_void) -> bool;
    pub fn actionUIRemoteUnregisterMethod(method: *const c_char) -> bool;
    pub fn actionUIRemoteEnablePerformAction() -> bool;
}
