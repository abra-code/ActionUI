'use strict';
/**
 * actionui — high-level JavaScript API for ActionUI.
 *
 * Mirrors the structure of actionui.py (Python adapter).
 * All heavy lifting (type conversion, JSON serialisation) is done in the
 * native layer (actionui_node.c).  This file provides a JS-idiomatic wrapper.
 */

const _actionui = require('node-gyp-build')(__dirname);
const { randomUUID } = require('crypto');
const path = require('path');
const { pathToFileURL } = require('url');
const fs = require('fs');

// The file:// URL of a filesystem path, made absolute and percent-encoded. Joined as text, a '#' or
// '?' in a file name would end the path and '%41' would be decoded, so the file loaded would not be
// the file named.
function fileURL(filePath) {
    return pathToFileURL(path.resolve(filePath)).href;
}

// What loadAndPresentWindow passes on for `url`. A URL with a scheme stays as it is. A path that is
// absolute, or that names a file or folder in the current folder, becomes its file:// URL. Anything
// else, a bare name such as "Root.json", stays as it is, and the app layer looks it up among the
// app's resources: the resource folder, then the app bundle (Apple) or the program's folder (Linux,
// Windows).
function windowURL(url) {
    if (url.startsWith('file://') || url.startsWith('http://') || url.startsWith('https://')) {
        return url;
    }
    if (path.isAbsolute(url) || fs.existsSync(url)) {
        return fileURL(url);
    }
    return url;
}

// ---------------------------------------------------------------------------
// Constants
// ---------------------------------------------------------------------------

const LogLevel = Object.freeze({
    ERROR:   _actionui.LOG_ERROR,
    WARNING: _actionui.LOG_WARNING,
    INFO:    _actionui.LOG_INFO,
    DEBUG:   _actionui.LOG_DEBUG,
    VERBOSE: _actionui.LOG_VERBOSE,
});

const ModalStyle = Object.freeze({
    SHEET:              'sheet',
    FULL_SCREEN_COVER:  'fullScreenCover',
});

const ButtonRole = Object.freeze({
    DEFAULT:     'default',
    CANCEL:      'cancel',
    DESTRUCTIVE: 'destructive',
});

const InsertPosition = Object.freeze({
    APPEND:  0,   // Add after the last existing child
    PREPEND: 1,   // Add before the first existing child
    AT:      2,   // Insert at a specific index      (positionParam = index)
    BEFORE:  3,   // Insert before a sibling         (positionParam = sibling viewID; flat containers only)
    AFTER:   4,   // Insert after a sibling          (positionParam = sibling viewID; flat containers only)
});

// ---------------------------------------------------------------------------
// ActionContext — passed to action handlers
// ---------------------------------------------------------------------------

class ActionContext {
    constructor(actionId, windowUuid, viewId, viewPartId, contextJSON) {
        this.actionId    = actionId;
        this.windowUuid  = windowUuid;
        this.viewId      = viewId;
        this.viewPartId  = viewPartId;
        this.context     = null;
        if (contextJSON != null) {
            try { this.context = JSON.parse(contextJSON); }
            catch { this.context = contextJSON; }
        }
    }
}

// ---------------------------------------------------------------------------
// Window
// ---------------------------------------------------------------------------

// The setters take (viewId, value) for part 0, as documented, or (viewId, partId, value). Reading a
// two-argument call as (viewId, partId) would send no value at all.
function partAndValue(rest) {
    return rest.length >= 2 ? [rest[0] ?? 0, rest[1]] : [0, rest[0]];
}

class Window {
    constructor(uuid) {
        this.uuid = uuid || randomUUID();
        this._viewPtr = null;
    }

    static fromFile(filePath, uuid, isContentView = true) {
        const win = new Window(uuid);
        let url = filePath;
        if (!url.startsWith('file://')) {
            url = fileURL(filePath);
        }
        try {
            win._viewPtr = _actionui.loadHostingController(url, win.uuid, isContentView);
        } catch (e) {
            win._viewPtr = null;
        }
        return win;
    }

    static fromURL(url, uuid, isContentView = true) {
        const win = new Window(uuid);
        try {
            win._viewPtr = _actionui.loadHostingController(url, win.uuid, isContentView);
        } catch (e) {
            win._viewPtr = null;
        }
        return win;
    }

    // Content size limits of the loaded root element:
    // { minWidth, minHeight, maxWidth, maxHeight }. The minimum is what the
    // SwiftUI content reports for a zero size proposal, the maximum for an
    // infinite one; flexible axes report a very large maximum, and a fixed
    // root frame reports min == max (make the hosting window
    // non-user-resizable in that case). Measured on the bare root element,
    // bypassing the window-level modal/toast wrapper. On Linux, GTK measures a
    // window on screen and gives its own minimum.
    // Returns null if the window has no loaded description, or on Linux is not
    // on screen.
    contentSizeLimits() {
        try {
            return _actionui.getContentSizeLimits(this.uuid);
        } catch (e) {
            return null;
        }
    }

    // Type-specific setters: (viewId, value) sets part 0, (viewId, partId, value) a given part.
    setInt(viewId, ...rest)    { const [partId, value] = partAndValue(rest); _actionui.setIntValue(this.uuid, viewId, partId, value); }
    setDouble(viewId, ...rest) { const [partId, value] = partAndValue(rest); _actionui.setDoubleValue(this.uuid, viewId, partId, value); }
    setBool(viewId, ...rest)   { const [partId, value] = partAndValue(rest); _actionui.setBoolValue(this.uuid, viewId, partId, value); }
    setString(viewId, ...rest) { const [partId, value] = partAndValue(rest); _actionui.setStringValue(this.uuid, viewId, partId, value); }

    // Type-specific getters
    getInt(viewId, partId = 0)    { return _actionui.getIntValue(this.uuid, viewId, partId); }
    getDouble(viewId, partId = 0) { return _actionui.getDoubleValue(this.uuid, viewId, partId); }
    getBool(viewId, partId = 0)   { return _actionui.getBoolValue(this.uuid, viewId, partId); }
    getString(viewId, partId = 0) { return _actionui.getStringValue(this.uuid, viewId, partId); }

    // Generic value access (JSON round-trip): (viewId, value) or (viewId, partId, value)
    setValue(viewId, ...rest) {
        const [partId, value] = partAndValue(rest);
        if (typeof value === 'boolean') {
            _actionui.setBoolValue(this.uuid, viewId, partId, value);
        } else if (typeof value === 'number') {
            if (Number.isInteger(value)) {
                _actionui.setIntValue(this.uuid, viewId, partId, value);
            } else {
                _actionui.setDoubleValue(this.uuid, viewId, partId, value);
            }
        } else if (typeof value === 'string') {
            _actionui.setStringValue(this.uuid, viewId, partId, value);
        } else {
            _actionui.setValueFromJSON(this.uuid, viewId, partId, JSON.stringify(value));
        }
    }

    getValue(viewId, partId = 0) {
        const raw = _actionui.getValueAsJSON(this.uuid, viewId, partId);
        if (raw == null) return null;
        try { return JSON.parse(raw); } catch { return raw; }
    }

    // String value access with optional content-type
    // contentType: "plain" (default), "markdown", "html", "rtf", or "json"
    setValueFromString(viewId, partId = 0, value, contentType = null) {
        return _actionui.setValueFromString(this.uuid, viewId, partId, value, contentType);
    }

    getValueAsString(viewId, partId = 0, contentType = null) {
        return _actionui.getValueAsString(this.uuid, viewId, partId, contentType);
    }

    // Element column count
    getColumnCount(viewId) { return _actionui.getElementColumnCount(this.uuid, viewId); }

    // Element rows
    getRows(viewId) {
        const raw = _actionui.getElementRowsJSON(this.uuid, viewId);
        return raw != null ? JSON.parse(raw) : null;
    }
    setRows(viewId, rows)    { _actionui.setElementRowsJSON(this.uuid, viewId, JSON.stringify(rows)); }
    appendRows(viewId, rows) { _actionui.appendElementRowsJSON(this.uuid, viewId, JSON.stringify(rows)); }
    appendText(viewId, text) { _actionui.appendElementText(this.uuid, viewId, text); }
    clearRows(viewId)        { _actionui.clearElementRows(this.uuid, viewId); }

    // Element selection (Table / List) — programmatic, fires no actionID
    // selectRow: 0-based index; out-of-range clears the selection. Returns true if a row was selected.
    selectRow(viewId, index) { return _actionui.selectElementRowByIndex(this.uuid, viewId, index); }
    // selectRowWithContent: select the first row whose column equals text (exact). column is 0-based;
    // pass null/undefined or a negative value to match any column. Returns the 0-based index, or -1.
    selectRowWithContent(viewId, text, column = -1) {
        return _actionui.selectElementRowWithContent(this.uuid, viewId, text, column == null ? -1 : column);
    }
    clearSelection(viewId)   { _actionui.clearElementSelection(this.uuid, viewId); }

    // Element properties
    getProperty(viewId, name) {
        const raw = _actionui.getElementPropertyJSON(this.uuid, viewId, name);
        return raw != null ? JSON.parse(raw) : null;
    }
    setProperty(viewId, name, value) {
        _actionui.setElementPropertyJSON(this.uuid, viewId, name, JSON.stringify(value));
    }

    // Element state
    getState(viewId, key) {
        const raw = _actionui.getElementStateJSON(this.uuid, viewId, key);
        return raw != null ? JSON.parse(raw) : null;
    }
    getStateString(viewId, key) { return _actionui.getElementStateString(this.uuid, viewId, key); }
    setState(viewId, key, value) {
        _actionui.setElementStateJSON(this.uuid, viewId, key, JSON.stringify(value));
    }
    setStateFromString(viewId, key, value) {
        _actionui.setElementStateFromString(this.uuid, viewId, key, value);
    }

    // Element info: { [viewId]: typeName }
    getElementInfo() {
        const raw = _actionui.getElementInfoJSON(this.uuid);
        if (raw == null) return {};
        const parsed = JSON.parse(raw);
        const result = {};
        for (const [k, v] of Object.entries(parsed)) result[Number(k)] = v;
        return result;
    }

    // Where element viewId's content came from, such as
    // { source: 'remote', url: 'https://example.com/v.json', trust: 'lessTrusted', parentID: 3 }.
    // source is 'host' (JSON the host passed in), 'resource' or 'file' (with path), or 'remote'
    // (with url); parentID, the LoadableView the content was loaded into, is left out for the
    // window's root. null when the window has no such element. An action handler can ask this
    // before acting on what less-trusted content sent.
    getElementOrigin(viewId) {
        const raw = _actionui.getElementOriginJSON(this.uuid, viewId);
        return raw == null ? null : JSON.parse(raw);
    }

    // Forget this window's model (its loaded description and every element's
    // value and state) once the host is done with the window, so a long-running
    // host does not keep every window it ever showed. Afterwards the window is
    // unknown, as if never loaded: getElementInfo() is empty and values read
    // null. Loading a description for the same UUID starts a new model. Windows
    // that Application presents have their model removed by it after they close
    // (after onWindowWillClose); Application is ActionUI's own application
    // (ActionUIAppKitApplication on macOS, AdwaitaApplication on Linux). A program
    // that shows windows through an application of its own calls this when it is
    // done with each window.
    removeWindow() {
        _actionui.removeWindow(this.uuid);
    }

    // Runtime structural mutations

    /**
     * Insert a new element into a flat container at runtime.
     * @param {number} parentId - View ID of the container.
     * @param {object|string} element - View descriptor dict or JSON string.
     * @param {string|null} container - Container name, or null to auto-derive.
     * @param {number} position - 0=append, 1=prepend, 2=at, 3=before, 4=after. Use InsertPosition enum
     * @param {number} positionParam - Index or sibling viewID for positions 2–4.
     * @returns {number} Newly assigned view ID, or -1 on failure.
     */
    insertElement(parentId, element, container = null, position = InsertPosition.APPEND, positionParam = 0) {
        const json = typeof element === 'string' ? element : JSON.stringify(element);
        return _actionui.insertElement(this.uuid, parentId, json, container, position, positionParam);
    }

    /**
     * Insert a new row of cells into a Grid rows container at runtime.
     * @param {number} parentId - View ID of the Grid container.
     * @param {Array<object>|string} cells - Array of cell dicts or JSON string.
     * @param {string|null} container - Container name, or null to auto-derive.
     * @param {number} position - 0=append, 1=prepend, 2=at. Use InsertPosition enum
     * @param {number} positionIndex - Row index for position 2 (at).
     * @returns {number[]|null} Array of newly assigned cell view IDs, or null on failure.
     */
    insertRow(parentId, cells, container = null, position = InsertPosition.APPEND, positionIndex = 0) {
        const json = typeof cells === 'string' ? cells : JSON.stringify(cells);
        return _actionui.insertRow(this.uuid, parentId, json, container, position, positionIndex);
    }

    /**
     * Remove a view (and all descendants) from its parent container at runtime.
     * @param {number} viewId - ID of the view to remove.
     * @returns {boolean} true on success.
     */
    removeElement(viewId) {
        return _actionui.removeElement(this.uuid, viewId);
    }

    // Modal presentation
    presentModal(jsonString, format = 'json', style = ModalStyle.SHEET, onDismissActionId = null) {
        _actionui.presentModal(this.uuid, jsonString, format, style, onDismissActionId);
    }
    dismissModal() { _actionui.dismissModal(this.uuid); }

    presentAlert(title, message = null, buttons = null) {
        const buttonsJSON = buttons != null ? JSON.stringify(buttons.map(_buttonToDict)) : null;
        _actionui.presentAlert(this.uuid, title, message, buttonsJSON);
    }

    presentConfirmationDialog(title, message = null, buttons = null) {
        const buttonsJSON = buttons != null ? JSON.stringify(buttons.map(_buttonToDict)) : '[]';
        _actionui.presentConfirmationDialog(this.uuid, title, message, buttonsJSON);
    }

    dismissDialog() { _actionui.dismissDialog(this.uuid); }

    /**
     * Present a transient, auto-dismissing toast (snackbar) pinned above the
     * window content. If a toast is already visible the new one is queued and
     * shown after the current dismisses.
     * @param {string} message - The toast text.
     * @param {number} [duration=4.0] - Seconds before auto-dismiss.
     * @param {string|null} [actionTitle=null] - Optional inline action button title (e.g. "Undo"); pass together with actionId.
     * @param {string|null} [actionId=null] - Optional actionID fired when the inline action button is tapped.
     */
    presentToast(message, duration = 4.0, actionTitle = null, actionId = null) {
        _actionui.presentToast(this.uuid, message, duration, actionTitle, actionId);
    }

    /** Dismiss the current toast, showing the next queued one if any. */
    dismissToast() { _actionui.dismissToast(this.uuid); }

    get viewPtr() { return this._viewPtr; }
}

function _buttonToDict(btn) {
    const d = { title: btn.title };
    if (btn.role && btn.role !== ButtonRole.DEFAULT) d.role = btn.role;
    if (btn.actionId) d.actionID = btn.actionId;
    return d;
}

// ---------------------------------------------------------------------------
// Application
// ---------------------------------------------------------------------------

let _appInstance = null;

class Application {
    constructor({ name, icon, resourceFolder, applicationID } = {}) {
        if (_appInstance != null) throw new Error('Only one Application instance can exist');
        // Checked before the instance is taken, so a bad call can be retried.
        if (applicationID != null && typeof applicationID !== 'string') {
            throw new TypeError('Application: applicationID must be a string');
        }
        _appInstance = this;

        this._actionHandlers = new Map();
        this._defaultHandler = null;
        this._windows        = new Map();   // uuid → Window
        this._remoteServerExitHooked = false;

        if (name != null) {
        	_actionui.appSetName(name);
		}
        // The reverse-DNS ID Linux matches the app's windows to its <applicationID>.desktop entry
        // by; unset, the resource folder's Info.plist gives it, else one is made from the name.
        // Nothing on macOS, where the bundle identifier serves.
        // On Windows it is the AppUserModelID the taskbar groups the windows by, under their icon.
        if (applicationID != null) _actionui.appSetApplicationID(applicationID);

        if (icon != null) {
            _actionui.appSetIcon(path.resolve(icon));
        } else if (process.platform === 'darwin') {
            // GTK cannot show an .icns; on Linux the bundle's Info.plist can name the icon.
            const defaultIcon = path.join(__dirname, 'actionui-app-icon.icns');
            if (fs.existsSync(defaultIcon)) _actionui.appSetIcon(defaultIcon);
        }

        // The folder of the app's resources: LoadableView names, Image resourceName and WebView
        // script resources are looked up there before the main bundle (which is node's). By
        // default the main script's folder, when there is one.
        const folder = resourceFolder ?? (require.main?.filename ? path.dirname(require.main.filename) : null);
        if (folder != null) _actionui.appSetResourceFolder(path.resolve(folder));

        // Route all actions through a single default bridge; per-action
        // registration still calls actionUIRegisterActionHandler so ActionUI's
        // internal routing knows which IDs are claimed.
        _actionui.setDefaultActionHandler(this._actionBridge.bind(this));
        // The HostSurface element, before the first ActionUI JSON loads (libActionUI.so on Linux and ActionUI.dll on
        // Windows have it already; registering again does nothing).
        _actionui.hostSurfaceRegister();
    }

    static instance() { return _appInstance; }

    // Internal action bridge — receives raw params from the native layer
    _actionBridge(actionId, windowUuid, viewId, viewPartId, contextJSON) {
        const ctx = new ActionContext(actionId, windowUuid, viewId, viewPartId, contextJSON);
        const handler = this._actionHandlers.get(actionId) ?? this._defaultHandler;
        if (handler) {
            try { handler(ctx); }
            catch (e) { console.error(`Error in action handler '${actionId}':`, e); }
        } else {
            console.warn(`No handler registered for action: ${actionId}`);
        }
    }

    // Register action handler (chainable decorator-style: app.action('id', fn))
    action(actionId, fn) {
        this.registerHandler(actionId, fn);
        return this;
    }

    registerHandler(actionId, fn) {
        this._actionHandlers.set(actionId, fn);
        _actionui.registerActionHandler(actionId, this._actionBridge.bind(this));
    }

    unregisterHandler(actionId) {
        this._actionHandlers.delete(actionId);
        _actionui.unregisterActionHandler(actionId);
    }

    setDefaultHandler(fn) {
        this._defaultHandler = fn;
    }

    // App lifecycle
    onWillFinishLaunching(fn) { _actionui.appSetWillFinishLaunching(fn); return this; }
    onDidFinishLaunching(fn)  { _actionui.appSetDidFinishLaunching(fn);  return this; }
    onWillBecomeActive(fn)    { _actionui.appSetWillBecomeActive(fn);    return this; }
    onDidBecomeActive(fn)     { _actionui.appSetDidBecomeActive(fn);     return this; }
    onWillResignActive(fn)    { _actionui.appSetWillResignActive(fn);    return this; }
    onDidResignActive(fn)     { _actionui.appSetDidResignActive(fn);     return this; }
    onWillTerminate(fn)       { _actionui.appSetWillTerminate(fn);       return this; }
    onShouldTerminate(fn)     { _actionui.appSetShouldTerminate(fn);     return this; }

    onWindowWillClose(fn) {
        _actionui.appSetWindowWillClose((uuid) => {
            const window = this._windows.get(uuid) ?? new Window(uuid);
            this._windows.delete(uuid);
            try { fn(window); } catch (e) { console.error('Error in windowWillClose:', e); }
        });
        return this;
    }

    onWindowWillPresent(fn) {
        _actionui.appSetWindowWillPresent((uuid) => {
            const window = this._windows.get(uuid) ?? new Window(uuid);
            try { fn(window); } catch (e) { console.error('Error in windowWillPresent:', e); }
        });
        return this;
    }

    // App control
    run() { _actionui.appRun(); }
    terminate() { _actionui.appTerminate(); }

    // Remote bridge: out-of-process access to this app's windows.
    //
    // A child process reaches the windows with the actionui_remote Python module or with
    // `python3 -m actionui_remote`; the wire contract is ActionUIRemote/PROTOCOL.md. Every
    // request runs on the main thread against the same model the UI uses.
    //
    // Which window a child should drive is this app's to communicate: put ACTIONUI_WINDOW_UUID
    // in its environment, or pass the UUID on its command line.
    //
    //   const endpoint = app.startRemoteServer();
    //   spawn('python3', ['worker.py'],
    //         { env: { ...process.env, ACTIONUI_WINDOW_UUID: window.uuid } });
    //
    // Returns the socket path, which is also exported as ACTIONUI_REMOTE_ENDPOINT so processes
    // spawned afterwards inherit it. Throws if a server is already running or the socket could
    // not be created. A socket of this user's already at the path (left by a server that did
    // not stop) is replaced; anything else there makes the start fail and is left alone.
    //
    // A server started this way always requires a token - there is no way through this addon to
    // turn that off - and it is exported the same way, as ACTIONUI_REMOTE_TOKEN.
    // Both variables must be mirrored into process.env by hand: the
    // framework publishes them with setenv, and process.env is a snapshot taken at startup that
    // a later setenv never reaches - so the documented { ...process.env } spawn above would
    // otherwise hand a child neither, and the child would be refused with 1006.
    //
    // A child's environment is not private: `ps` shows it to any process of the same user,
    // because node and python3 do not carry CS_RESTRICT and cannot be made to. See PROTOCOL.md
    // section 10 for what the token is and is not worth, and for the descriptor form a host that
    // needs the token off `ps` must use instead.
    //
    // Stopped and removed when the application terminates, and on process exit for a script
    // that never started the run loop. (app.run() never returns: AppKit ends the process in
    // exit(), which emits no 'exit' event.)
    //
    // On Windows the server listens on a named pipe (path is a pipe name, \\.\pipe\...; the default
    // is new for each start) and exports nothing, so process.env is left alone: give a child the
    // endpoint and a token of its own (mintRemoteToken), PROTOCOL.md section 12.
    startRemoteServer(path) {
        const endpoint = _actionui.appStartRemoteServer(path ?? null);
        if (!this._remoteServerExitHooked) {
            process.on('exit', () => this.stopRemoteServer());
            this._remoteServerExitHooked = true;
        }
        if (process.platform === 'win32') return endpoint;   // nothing exported, nothing to mirror
        // The framework called setenv, which process.env does not see; keep the two in step.
        process.env.ACTIONUI_REMOTE_ENDPOINT = endpoint;
        // Same for the token, when the framework minted one. Deleting it otherwise is not
        // housekeeping: an app that is itself a remote child inherited its parent's token, the
        // framework has already replaced or cleared the real variable, and leaving the stale one
        // in process.env would hand every child a credential for a host it is not talking to.
        const token = _actionui.appRemoteServerToken();
        if (token === null) {
            delete process.env.ACTIONUI_REMOTE_TOKEN;
        } else {
            process.env.ACTIONUI_REMOTE_TOKEN = token;
        }
        return endpoint;
    }

    /** Stop the remote bridge and remove its socket. Does nothing if it is not running. */
    stopRemoteServer() {
        const wasRunning = _actionui.appRemoteServerEndpoint() !== null;
        _actionui.appStopRemoteServer();
        if (wasRunning && process.platform !== 'win32') {   // Windows exported nothing
            // Only when it was ours: an app that is itself a remote child inherited this
            // variable from its parent and must keep it.
            delete process.env.ACTIONUI_REMOTE_ENDPOINT;
            // The framework unsets the real one on stop, so this only keeps the snapshot honest.
            delete process.env.ACTIONUI_REMOTE_TOKEN;
        }
    }

    /** The running server's socket path, or null when it is not running. */
    get remoteServerEndpoint() { return _actionui.appRemoteServerEndpoint(); }

    /**
     * The token the running server requires, or null when it requires none or is not running.
     *
     * Children spawned after startRemoteServer() inherit it in ACTIONUI_REMOTE_TOKEN and their
     * clients send it unasked, so a host normally never needs this. It is here for a host that
     * hands the token to a child some other way - on an inherited descriptor, which keeps it out
     * of `ps`; see PROTOCOL.md section 10.
     */
    get remoteServerToken() { return _actionui.appRemoteServerToken(); }

    /**
     * Removes the server's token from this process's environment, so children spawned from now on
     * do not inherit it in ACTIONUI_REMOTE_TOKEN; the token itself stays valid. For a host that
     * hands each child a token of its own on a descriptor instead (mintRemoteToken), which keeps
     * it out of `ps`; see PROTOCOL.md section 10. Returns false when there was nothing to remove.
     *
     *     app.startRemoteServer();
     *     app.unexportRemoteToken();
     *     const token = app.mintRemoteToken('job-1');
     *     const child = spawn('node', ['worker.js'], {
     *         stdio: ['inherit', 'inherit', 'inherit', 'pipe'],
     *         env: { ...process.env, ACTIONUI_REMOTE_TOKEN_FD: '3' },
     *     });
     *     child.stdio[3].end(token + '\n');
     *     child.on('exit', () => app.revokeRemoteTokens('job-1'));
     */
    unexportRemoteToken() {
        const removed = _actionui.appRemoteUnexportToken();
        delete process.env.ACTIONUI_REMOTE_TOKEN;   // keep the snapshot in step with unsetenv
        return removed;
    }

    /**
     * A new token for the running server, under `label` (a job or child id), for one child. Hand
     * it over on a descriptor named by ACTIONUI_REMOTE_TOKEN_FD (see unexportRemoteToken) and
     * withdraw it with revokeRemoteTokens when that work ends. Throws when the server is not
     * running or the label is empty, and with a TypeError when it is not a string.
     */
    mintRemoteToken(label) {
        const token = _actionui.appRemoteMintToken(label);
        if (token === null) {
            throw new Error('cannot mint a token: the remote server is not running, or the label is empty');
        }
        return token;
    }

    /**
     * Withdraws every token minted under `label`. A connection that presented one is refused from
     * its next request on. Does nothing when no token carries the label.
     */
    revokeRemoteTokens(label) {
        _actionui.appRemoteRevokeTokens(label);
    }

    /**
     * Turns on the running server's actionui.performAction, which fires an element's action as a
     * click would, so a test harness can check the wiring from a control's actionID to its
     * handler. Off until this is called; it ends with the server. Throws when the server is not
     * running.
     */
    enableRemotePerformAction() {
        if (!_actionui.appRemoteEnablePerformAction()) {
            throw new Error('the remote server is not running');
        }
    }

    loadAndPresentWindow(url, uuid, title) {
        if (uuid == null) uuid = randomUUID();
        url = windowURL(url);
        const window = new Window(uuid);
        this._windows.set(uuid, window);
        _actionui.appLoadAndPresentWindow(url, uuid, title ?? null);
        return window;
    }

    closeWindow(uuid) { _actionui.appCloseWindow(uuid); }

    /** Binds a HostSurface delegate; see setSurfaceDelegate (the module function). */
    setSurfaceDelegate(surfaceName, delegate) { setSurfaceDelegate(surfaceName, delegate); }

    /** Unbinds the HostSurface delegate of `surfaceName`; see removeSurfaceDelegate. */
    removeSurfaceDelegate(surfaceName) { removeSurfaceDelegate(surfaceName); }

    loadMenuBar(source) {
        if (source == null) { _actionui.appLoadMenuBar(); return; }
        let json = source;
        if (!source.trimStart().startsWith('[')) {
            const fullPath = path.resolve(source);
            if (fs.existsSync(fullPath)) json = fs.readFileSync(fullPath, 'utf8');
        }
        _actionui.appLoadMenuBar(json);
    }

    openPanel({
        title, prompt, message, identifier,
        allowedTypes, allowsMultiple = false,
        canChooseFiles = true, canChooseDirectories = false,
        directory, showsHiddenFiles = false,
        treatsFilePackagesAsDirectories = false,
        canCreateDirectories = true, allowsOtherFileTypes = false,
    } = {}) {
        const cfg = _buildPanelConfig({ title, prompt, message, identifier, allowedTypes,
            directory, showsHiddenFiles, treatsFilePackagesAsDirectories,
            canCreateDirectories, allowsOtherFileTypes });
        if (allowsMultiple)       cfg.allowsMultipleSelection = true;
        if (!canChooseFiles)      cfg.canChooseFiles = false;
        if (canChooseDirectories) cfg.canChooseDirectories = true;
        const raw = _actionui.appRunOpenPanel(Object.keys(cfg).length ? JSON.stringify(cfg) : null);
        return raw != null ? JSON.parse(raw) : null;
    }

    savePanel({
        title, prompt, message, identifier,
        allowedTypes, filename, directory,
        showsHiddenFiles = false, treatsFilePackagesAsDirectories = false,
        canCreateDirectories = true, allowsOtherFileTypes = false,
    } = {}) {
        const cfg = _buildPanelConfig({ title, prompt, message, identifier, allowedTypes,
            directory, showsHiddenFiles, treatsFilePackagesAsDirectories,
            canCreateDirectories, allowsOtherFileTypes });
        if (filename != null) cfg.nameFieldStringValue = filename;
        return _actionui.appRunSavePanel(Object.keys(cfg).length ? JSON.stringify(cfg) : null);
    }

    alert({ title, message, style = 'informational', buttons } = {}) {
        const cfg = {};
        if (title   != null) cfg.title   = title;
        if (message != null) cfg.message = message;
        if (style   !== 'informational') cfg.style = style;
        if (buttons != null) cfg.buttons = buttons;
        return _actionui.appRunAlert(Object.keys(cfg).length ? JSON.stringify(cfg) : null);
    }
}

function _buildPanelConfig({ title, prompt, message, identifier, allowedTypes,
    directory, showsHiddenFiles, treatsFilePackagesAsDirectories,
    canCreateDirectories, allowsOtherFileTypes }) {
    const cfg = {};
    if (title      != null) cfg.title      = title;
    if (prompt     != null) cfg.prompt     = prompt;
    if (message    != null) cfg.message    = message;
    if (identifier != null) cfg.identifier = identifier;
    if (allowedTypes != null) cfg.allowedContentTypes = allowedTypes;
    if (directory  != null) cfg.directoryURL = directory;
    if (showsHiddenFiles) cfg.showsHiddenFiles = true;
    if (treatsFilePackagesAsDirectories) cfg.treatsFilePackagesAsDirectories = true;
    if (!canCreateDirectories) cfg.canCreateDirectories = false;
    if (allowsOtherFileTypes) cfg.allowsOtherFileTypes = true;
    return cfg;
}

// ---------------------------------------------------------------------------
// HostSurface
// ---------------------------------------------------------------------------

/** What a HostSurface is (info.kind). */
const SurfaceKind = Object.freeze({
    METAL_LAYER: _actionui.HOST_SURFACE_METAL_LAYER,      // macOS: info.handle is a CAMetalLayer pointer (BigInt)
    NATIVE_WINDOW: _actionui.HOST_SURFACE_NATIVE_WINDOW,  // Android (not this adapter)
    GL_AREA: _actionui.HOST_SURFACE_GL_AREA,              // Linux "kind": "gl": draw in render()
    FRAME_SINK: _actionui.HOST_SURFACE_FRAME_SINK,        // Linux: present frames with presentPixels()
});

/** The layout of the pixels given to presentPixels: 4 bytes per pixel, in this order. */
const PixelFormat = Object.freeze({
    BGRA8_PREMULTIPLIED: _actionui.PIXEL_BGRA8_PREMULTIPLIED,
    RGBA8_PREMULTIPLIED: _actionui.PIXEL_RGBA8_PREMULTIPLIED,
    BGRX8: _actionui.PIXEL_BGRX8,   // opaque
    RGBX8: _actionui.PIXEL_RGBX8,   // opaque
});

/** The cursor over a surface, for setCursor. */
const Cursor = Object.freeze({
    ARROW: 0, I_BEAM: 1, CROSSHAIR: 2, POINTING_HAND: 3, OPEN_HAND: 4, CLOSED_HAND: 5,
    RESIZE_LEFT_RIGHT: 6, RESIZE_UP_DOWN: 7, NOT_ALLOWED: 8, HIDDEN: 9,
});

/** The kind of an input event. */
const InputKind = Object.freeze({
    POINTER_DOWN: 1, POINTER_UP: 2, POINTER_MOVE: 3, POINTER_DRAG: 4, POINTER_ENTER: 5, POINTER_EXIT: 6,
    POINTER_CANCEL: 7, SCROLL: 8, MAGNIFY: 9, ROTATE: 10, KEY_DOWN: 11, KEY_UP: 12, FOCUS_IN: 13, FOCUS_OUT: 14,
});

/** event.pointerType, event.scrollUnit and event.scrollPhase. */
const PointerType = Object.freeze({ MOUSE: 0, TOUCH: 1, PEN: 2 });
const ScrollUnit = Object.freeze({ POINTS: 0, STEPS: 1 });
const ScrollPhase = Object.freeze({ NONE: 0, BEGAN: 1, CHANGED: 2, ENDED: 3, MOMENTUM: 4, MOMENTUM_ENDED: 5 });

/** Bits of event.modifiers. */
const Modifiers = Object.freeze({ SHIFT: 1, CONTROL: 2, ALT: 4, META: 8, CAPS_LOCK: 16 });

const INPUT_FIELDS = ['kind', 'pointerType', 'button', 'pointerId', 'modifiers', 'clickCount', 'x', 'y',
    'deltaX', 'deltaY', 'scrollUnit', 'scrollPhase', 'pressure', 'tiltX', 'tiltY', 'keyCode', 'code', 'text',
    'timestamp'];

/** The function the native module calls for one binding: dispatches to the delegate's methods. */
function surfaceBridge(delegate) {
    return (kind, surfaceId, windowUuid, viewId, payload) => {
        try {
            if (kind === 'frame') {
                delegate.frame?.(surfaceId, payload);
            } else if (kind === 'input') {
                const event = {};
                INPUT_FIELDS.forEach((name, index) => { event[name] = payload[index]; });
                delegate.input?.(surfaceId, Object.freeze(event));
            } else if (kind === 'render') {
                delegate.render?.(surfaceId);
            } else {
                const [surfaceKind, handle, widthPoints, heightPoints, scale, widthPixels, heightPixels] = payload;
                delegate[kind]?.(Object.freeze({
                    surfaceId, windowUuid, viewId, kind: surfaceKind, handle,
                    widthPoints, heightPoints, scale, widthPixels, heightPixels,
                }));
            }
        } catch (error) {
            console.error('actionui: a HostSurface delegate threw:', error);
        }
    };
}

/**
 * Binds `delegate` to every HostSurface element whose surfaceName is `surfaceName`, in every window, now and
 * later. The delegate is any object with some of: created(info), changed(info), suspended(info),
 * resumed(info), destroyed(info), frame(surfaceId, timestamp), input(surfaceId, event), render(surfaceId).
 * Live surfaces are announced to it at once; a delegate it replaces gets destroyed first. Called inside a
 * delegate method, the change takes effect when the outermost callback returns. Main thread only.
 */
function setSurfaceDelegate(surfaceName, delegate) {
    if (delegate == null || typeof delegate !== 'object') {
        throw new TypeError('delegate must be an object; use removeSurfaceDelegate to unbind');
    }
    _actionui.hostSurfaceSetDelegate(surfaceName, surfaceBridge(delegate));
}

/** Unbinds the delegate of `surfaceName`; it gets destroyed for its surfaces first. Main thread only. */
function removeSurfaceDelegate(surfaceName) {
    _actionui.hostSurfaceSetDelegate(surfaceName, null);
}

/** One frame callback at the next display refresh. Any thread (a worker too); never waits. */
function requestFrame(surfaceId) { _actionui.hostSurfaceRequestFrame(surfaceId); }

/** Frame callbacks at every display refresh on or off, until the element's "continuous" changes. Any thread. */
function setContinuous(surfaceId, continuous) { _actionui.hostSurfaceSetContinuous(surfaceId, !!continuous); }

/** The cursor over the surface (a Cursor value). Main thread only. */
function setCursor(surfaceId, cursor) { return _actionui.hostSurfaceSetCursor(surfaceId, cursor); }

/**
 * Shows one finished frame on a frame-sink surface ("kind": "sink"): `height` rows of `width` pixels, 4 bytes each in
 * `format`, `stride` bytes apart (default width * 4). `pixels` is a Buffer, a typed array (Uint8Array,
 * Uint8ClampedArray, an ImageData's data, ...), a DataView or an ArrayBuffer. The pixels are copied before it
 * returns; frames that come faster than the display are merged. Render at the pixel size of the last created
 * or changed. Any thread (a worker too); never waits for the main thread. Returns false when the surface is
 * not a live frame sink (a Metal layer, and after destroyed).
 */
function presentPixels(surfaceId, pixels, width, height,
    { stride = width * 4, format = PixelFormat.RGBA8_PREMULTIPLIED } = {}) {
    return _actionui.hostSurfacePresentPixels(surfaceId, pixels, width, height, stride, format);
}

// ---------------------------------------------------------------------------
// Module-level convenience functions
// ---------------------------------------------------------------------------

// ---------------------------------------------------------------------------
// Trust policy
// ---------------------------------------------------------------------------

// How far content is trusted. ActionUI JSON the host passes in, or a file in the app's resources, is
// trusted; one a LoadableView loads from a server or from a file elsewhere is less trusted, as is
// anything inside it.
const Trust = Object.freeze({ TRUSTED: 'trusted', LESS_TRUSTED: 'lessTrusted' });

// Sets the host's trust policy, for all windows; call it before loading content, on the main
// thread. Each callback receives ActionUI's own decision and returns the one to use, so one that
// returns byDefault keeps it. A callback left out keeps ActionUI's own decisions for that part;
// setTrustPolicy() restores ActionUI's own policy.
//
//   trust(source, parent, byDefault) -> Trust: the trust of content a LoadableView loads from
//     source ({ source, path or url }) inside content of origin parent (null only for a window's
//     root; a LoadableView whose surroundings cannot be told gets a less-trusted parent), as
//     Window.getElementOrigin returns it.
//   allows(capability, origin, byDefault) -> boolean: whether content of origin may do
//     capability, { capability: kind } with, by kind: 'load' { source }, 'openLink' { url },
//     'webView' { url } (null for inline html), 'webViewBaseURL' { url }, 'webViewUserScripts',
//     'webViewPersistentData', 'webViewScriptFile' { path }, 'readLocalFile' { path }, 'playMedia' { url },
//     'windowTitle', 'presentModal', 'menuCommands', 'action' { actionID },
//     'hostSurface' { surfaceName }.
//
// The callbacks are called on the main thread, often (as elements draw), and should return
// quickly. One that throws is reported and counts as less trusted, or as a refusal.
function setTrustPolicy(options = {}) {
    if (options === null || typeof options !== 'object') {
        throw new TypeError('setTrustPolicy takes an options object: { trust, allows }');
    }
    const { trust = null, allows = null } = options;
    if (trust != null && typeof trust !== 'function') throw new TypeError('trust must be a function or null');
    if (allows != null && typeof allows !== 'function') throw new TypeError('allows must be a function or null');
    const trustBridge = trust == null ? null : (sourceJSON, parentJSON, byDefault) => {
        const parent = parentJSON == null ? null : JSON.parse(parentJSON);
        const result = trust(JSON.parse(sourceJSON), parent, byDefault === 1 ? Trust.TRUSTED : Trust.LESS_TRUSTED);
        return result === Trust.TRUSTED ? 1 : 0;
    };
    const allowsBridge = allows == null ? null : (capabilityJSON, originJSON, byDefault) =>
        allows(JSON.parse(capabilityJSON), JSON.parse(originJSON), byDefault) === true;
    _actionui.setTrustPolicy(trustBridge, allowsBridge);
}

// ---------------------------------------------------------------------------
// Configuration
// ---------------------------------------------------------------------------

// Changes ActionUI's configuration, for every window. Call it before the first window loads its
// ActionUI JSON (after creating the Application is fine); it is fixed after that. Only the keys
// given change; the rest keep their values:
//
//   actionui.configure({
//       limits: { maximumJSONSize: 32 * 1024 * 1024,         // bytes (16 MB by default)
//                 loadBudget: { loads: 256, seconds: 60 },   // LoadableView loads per window
//                 maximumNestingDepth: 16,                   // LoadableViews inside LoadableViews
//                 maximumDownloadTime: 600 },                // seconds per http(s) load (120 by default; null: no limit)
//       trust: { trustedOrigins: ['https://ui.example.com'] },  // servers whose JSON is trusted
//       resourceFolder: '/path/to/resources',                // new Application({ resourceFolder }) sets this
//       addOns: { SomeAddOn: {} },                            // a section per add-on
//   });
//
// ActionUI JSON from a trusted origin (https, exact scheme, host and port) is trusted as the app's
// own, but only where the content around it is trusted, and only by the address it finally came
// from: a redirect from the trusted server to another one gives less-trusted content. Throws,
// changing nothing, for an unknown key, a wrong value, an origin that is not https, or a
// configuration already fixed.
function configure(settings) {
    if (settings === null || typeof settings !== 'object' || Array.isArray(settings)) {
        throw new TypeError('configure takes an object of settings');
    }
    _actionui.setConfigurationJSON(JSON.stringify(settings));
}

// The configuration in effect, with every key (see configure).
function getConfiguration() { return JSON.parse(_actionui.getConfigurationJSON()); }

function getVersion()   { return _actionui.getVersion() ?? 'unknown'; }
function getLastError() { return _actionui.getLastError(); }
function clearError()   { _actionui.clearError(); }

// ---------------------------------------------------------------------------
// Exports
// ---------------------------------------------------------------------------

module.exports = {
    Application,
    Window,
    ActionContext,
    LogLevel,
    ModalStyle,
    ButtonRole,
    InsertPosition,
    Trust,
    setTrustPolicy,
    configure,
    getConfiguration,
    getVersion,
    getLastError,
    clearError,
    SurfaceKind,
    PixelFormat,
    Cursor,
    InputKind,
    Modifiers,
    PointerType,
    ScrollUnit,
    ScrollPhase,
    setSurfaceDelegate,
    removeSurfaceDelegate,
    requestFrame,
    setContinuous,
    setCursor,
    presentPixels,
    // Expose raw native module for advanced use
    _native: _actionui,
    // The path-to-URL conversion of Window.fromFile, and loadAndPresentWindow's, for the tests
    _fileURL: fileURL,
    _windowURL: windowURL,
};
