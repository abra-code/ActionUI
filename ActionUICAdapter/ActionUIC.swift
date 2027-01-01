// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

//
//  ActionUIC.swift
//  ActionUICAdapter
//
//  Swift implementation of C interface for ActionUI.
//
//  NOTE: C types (ActionUILogLevel, ActionUILoggerCallback, ActionUIActionHandler)
//  are exposed via the framework's umbrella header (ActionUICAdapter.h -> ActionUIC.h).
//  The @c functions are declared in the generated ActionUICAdapter-Swift.h header too,
//  for plain C as for Objective-C; HeaderCheck/ActionUICHeaderCheck.c checks that those
//  declarations agree with ActionUIC.h.
//

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import Dispatch
import ActionUI

// The C library (free), which FoundationEssentials does not re-export. The parts that differ on
// Windows (strdup, the per-thread last error) are in ActionUIC+POSIX.swift.
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(ucrt)
import ucrt
#endif

#if SWIFT_PACKAGE
import ActionUICAdapterHeaders
#endif

// MARK: - Concurrency Helpers

// The main queue carries this key, and the main thread runs with the main queue as its current
// queue except inside another queue's work, so the key is present on the main thread and absent on
// any other. (Foundation's Thread is not in FoundationEssentials.) The one difference from
// Thread.isMainThread: a call made inside a block the main thread runs for another queue
// (DispatchQueue.global().sync from the main thread) counts as off the main thread; C, Python,
// Node.js and Rust callers never do that. A host must also not call dispatch_main(), which runs
// main-queue work on other threads; GTK and AppKit hosts run their own main loop instead.
private let mainQueueKey: DispatchSpecificKey<Bool> = {
    let key = DispatchSpecificKey<Bool>()
    DispatchQueue.main.setSpecific(key: key, value: true)
    return key
}()

// Internal, not private: ActionUIC+Linux.swift asks it too
var isMainThread: Bool {
    DispatchQueue.getSpecific(key: mainQueueKey) == true
}

/// Execute operation on main actor asynchronously (fire-and-forget)
/// Safe to call from any thread
@inline(__always)
func runOnMainActorAsync(_ operation: @escaping @MainActor () -> Void) {
    if isMainThread {
        // Already on main thread - execute directly
        MainActor.assumeIsolated {
            operation()
        }
    } else {
        // On background thread - dispatch asynchronously
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                // The caller has returned and cannot read an error recorded now (setError has
                // logged it), so the main thread's own last error is left as it was.
                let mainThreadError = lastError
                operation()
                lastError = mainThreadError
            }
        }
    }
}

/// Execute operation on main actor synchronously, returning result
/// Safe to call from any thread (deadlock-protected)
@inline(__always)
func runOnMainActorSync<T>(_ operation: @MainActor () -> T) -> T {
    // The result may be a non-Sendable bridging value (Any?, a SwiftUI view, a C pointer, ...), so it
    // cannot cross the main-actor boundary directly under Swift 6. Move it back through a
    // nonisolated(unsafe) box: this is sound because both paths are fully synchronous (direct execution
    // or DispatchQueue.main.sync), so there is never concurrent access to `result`.
    nonisolated(unsafe) var result: T!
    if isMainThread {
        // Already on main thread - execute directly (zero overhead)
        MainActor.assumeIsolated {
            result = operation()
        }
    } else {
        // On background thread - must block and wait.
        // The operation runs on the main thread on behalf of the calling thread: an error it
        // records is carried back to the caller, and the main thread's own last error is left
        // as it was. nonisolated(unsafe) for the same reason as `result`.
        nonisolated(unsafe) var operationError: String? = nil
        DispatchQueue.main.sync {
            MainActor.assumeIsolated {
                let mainThreadError = lastError
                lastError = nil
                result = operation()
                operationError = lastError
                lastError = mainThreadError
            }
        }
        if let operationError {
            lastError = operationError
        }
    }
    return result
}

// MARK: - String Helpers

// actionStrdup, the heap copy every string result is (ActionUIC+POSIX.swift).

// MARK: - Version Info

/// ActionUI's version (ActionUIVersion.string), such as "0.9.0". Free with actionUIFreeString.
@c
public func actionUIGetVersion() -> UnsafeMutablePointer<CChar>? {
    return actionStrdup(ActionUIVersion.string)
}

// MARK: - Logging

// nonisolated(unsafe): C bridging state set/read across the @c entry points. This retains the
// adapter's existing single-threaded-caller assumption (no new locking is introduced).
private nonisolated(unsafe) var cLoggerCallback: ActionUILoggerCallback? = nil

// The callback always runs on the main thread, as ActionUIC.h promises. ActionUI itself logs there,
// but the logger object is also handed to code with threads of its own (the remote server logs from
// its connection queues), and a host's callback may enter a runtime that has one thread only (V8
// in Node.js). A message logged on another thread is passed to the main queue, so it arrives after
// the messages the main thread logs in the meantime.
private final class CLoggerBridge: ActionUILogger {
    func log(_ message: String, _ level: ActionUI.LoggerLevel) {
        if isMainThread {
            deliver(message, level)
        } else {
            DispatchQueue.main.async {
                self.deliver(message, level)
            }
        }
    }

    // On the main thread. Reads the callback at the time of the call, so a message that waited in
    // the main queue does not reach a logger that was replaced or cleared in the meantime.
    private func deliver(_ message: String, _ level: ActionUI.LoggerLevel) {
        guard let callback = cLoggerCallback else { return }
        
        let cLevel: ActionUILogLevel = switch level {
        case .error: ActionUILogLevelError      // 1
        case .warning: ActionUILogLevelWarning  // 2
        case .info: ActionUILogLevelInfo        // 3
        case .debug: ActionUILogLevelDebug      // 4
        case .verbose: ActionUILogLevelVerbose  // 5
        @unknown default: ActionUILogLevelInfo  // for Swift 6
        }
        
        message.withCString { cString in
            callback(cString, cLevel)
        }
    }
}

@c
public func actionUISetLogger(_ callback: ActionUILoggerCallback?) {
    cLoggerCallback = callback
    if callback != nil {
        runOnMainActorAsync {
            ActionUIModel.shared.logger = CLoggerBridge()
        }
    }
}

@c
public func actionUILog(_ message: UnsafePointer<CChar>, _ level: ActionUILogLevel) {
    let swiftMessage = String(cString: message)
    let swiftLevel: ActionUI.LoggerLevel = switch level {
    case ActionUILogLevelError: .error       // 1
    case ActionUILogLevelWarning: .warning   // 2
    case ActionUILogLevelInfo: .info         // 3
    case ActionUILogLevelDebug: .debug       // 4
    case ActionUILogLevelVerbose: .verbose   // 5
    default: .info
    }
    
    runOnMainActorAsync {
        ActionUIModel.shared.logger.log(swiftMessage, swiftLevel)
    }
}

// MARK: - Action Handling

// nonisolated(unsafe): see cLoggerCallback. Registered from the @c entry points, read from the
// bridged action handler (invoked on the main actor).
private nonisolated(unsafe) var actionHandlers: [String: ActionUIActionHandler] = [:]
private nonisolated(unsafe) var defaultActionHandler: ActionUIActionHandler? = nil

private func bridgeActionHandler(actionID: String, windowUUID: String, viewID: Int, viewPartID: Int, context: Any?) {
    let handler = actionHandlers[actionID] ?? defaultActionHandler
    guard let handler = handler else {
        runOnMainActorAsync {
            ActionUIModel.shared.logger.log("No handler registered for action: \(actionID)", .warning)
        }
        return
    }
    
    var contextJSON: String? = nil
    if let context = context {
        contextJSON = safeJSONString(from: context)
    }
    
    actionID.withCString { actionCStr in
        windowUUID.withCString { windowCStr in
            if let contextJSON = contextJSON {
                contextJSON.withCString { contextCStr in
                    handler(actionCStr, windowCStr, Int64(viewID), Int64(viewPartID), contextCStr)
                }
            } else {
                handler(actionCStr, windowCStr, Int64(viewID), Int64(viewPartID), nil)
            }
        }
    }
}

@c
public func actionUIRegisterActionHandler(_ actionID: UnsafePointer<CChar>, _ handler: @escaping ActionUIActionHandler) -> CBool {
    let swiftActionID = String(cString: actionID)
    actionHandlers[swiftActionID] = handler
    
    runOnMainActorAsync {
        ActionUIModel.shared.registerActionHandler(for: swiftActionID) { actionID, windowUUID, viewID, viewPartID, context in
            bridgeActionHandler(actionID: actionID, windowUUID: windowUUID, viewID: viewID, viewPartID: viewPartID, context: context)
        }
    }
    
    return true
}

@c
public func actionUIUnregisterActionHandler(_ actionID: UnsafePointer<CChar>) -> CBool {
    let swiftActionID = String(cString: actionID)
    actionHandlers.removeValue(forKey: swiftActionID)
    
    runOnMainActorAsync {
        ActionUIModel.shared.unregisterActionHandler(for: swiftActionID)
    }
    
    return true
}

@c
public func actionUISetDefaultActionHandler(_ handler: ActionUIActionHandler?) {
    defaultActionHandler = handler
    
    if handler != nil {
        runOnMainActorAsync {
            ActionUIModel.shared.setDefaultActionHandler { actionID, windowUUID, viewID, viewPartID, context in
                bridgeActionHandler(actionID: actionID, windowUUID: windowUUID, viewID: viewID, viewPartID: viewPartID, context: context)
            }
        }
    } else {
        runOnMainActorAsync {
            ActionUIModel.shared.removeDefaultActionHandler()
        }
    }
}

@c
public func actionUIRemoveDefaultActionHandler() {
    defaultActionHandler = nil
    runOnMainActorAsync {
        ActionUIModel.shared.removeDefaultActionHandler()
    }
}

// MARK: - Error Handling

// The last error belongs to the calling thread: every entry point clears it, a failing one sets
// it, and the caller reads it right after its own call. A single slot shared by all threads would
// be written concurrently by callers on different threads (a data race on the String) and would
// let one thread read another's error.
// Each thread's slot holds a retained LastError, released when the error is replaced or cleared,
// or by the key's destructor when the thread ends.
private final class LastError {
    let message: String
    init(_ message: String) { self.message = message }
}

// Internal, not private: the per-thread slot's destructor (ActionUIC+POSIX.swift) calls it.
func releaseLastError(_ slot: UnsafeMutableRawPointer?) {
    guard let slot else { return }
    Unmanaged<LastError>.fromOpaque(slot).release()
}

private var lastError: String? {
    get {
        guard let slot = lastErrorSlot() else { return nil }
        return Unmanaged<LastError>.fromOpaque(slot).takeUnretainedValue().message
    }
    set {
        let old = lastErrorSlot()
        let new = newValue.map { Unmanaged.passRetained(LastError($0)).toOpaque() }
        // Fails only when the C library cannot allocate the thread's slot; the old value stays.
        guard setLastErrorSlot(new) else {
            releaseLastError(new)
            return
        }
        releaseLastError(old)
    }
}

func setError(_ message: String) {
    lastError = message
    runOnMainActorAsync {
        ActionUIModel.shared.logger.log("Error: \(message)", .error)
    }
}

func clearError() {
    lastError = nil
}

/// The error recorded by the calling thread's most recent call into this adapter, or NULL when
/// that call succeeded. Each thread has its own last error.
@c
public func actionUIGetLastError() -> UnsafeMutablePointer<CChar>? {
    guard let error = lastError else { return nil }
    return actionStrdup(error)
}

@c
public func actionUIClearError() {
    clearError()
}

// MARK: - JSON Conversion Helpers

// The conversion itself lives in ActionUI core (ActionUIJSON) so that every adapter encodes and
// decodes identically. These wrappers keep the C adapter's contract: nil on failure, with the
// failure text available through actionUIGetLastError().

/// Convert any value to a JSON string safely (see ActionUIJSON.string(from:)). A Foundation
/// object a Swift host stored (an NSNumber, say) is made Swift-native first (hostNative, in
/// ActionUIC+Apple.swift; Linux has no Foundation objects).
/// Returns nil and records the error when the value has no JSON representation.
private func safeJSONString(from value: Any) -> String? {
    do {
        return try ActionUIJSON.string(from: hostNative(value))
    } catch {
        setError(jsonErrorMessage(error))
        return nil
    }
}

private func valueToJSON(_ value: Any) -> String? {
    return safeJSONString(from: value)
}

/// Parse a JSON string, fragments allowed (see ActionUIJSON.value(from:)), into Swift-native
/// values: Bool, Int, Double, String, ActionUIJSONNull, containers.
/// Returns nil and records the error when the string is not JSON.
private func jsonToValue(_ json: String) -> Any? {
    do {
        return try ActionUIJSON.value(from: json)
    } catch {
        setError(jsonErrorMessage(error))
        return nil
    }
}

private func jsonErrorMessage(_ error: Error) -> String {
    if let jsonError = error as? ActionUIJSONError {
        return jsonError.message
    }
    return "\(error)"
}

// MARK: - Element Value Management (JSON)

@c
public func actionUISetElementValueJSON(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID: Int64,
    _ viewPartID: Int64,
    _ valueJSON: UnsafePointer<CChar>
) -> CBool {
    clearError()
    
    let swiftWindowUUID = String(cString: windowUUID)
    let swiftValueJSON = String(cString: valueJSON)
    
    guard let value = jsonToValue(swiftValueJSON) else {
        return false
    }
    
    runOnMainActorAsync {
        ActionUIModel.shared.setElementValue(
            windowUUID: swiftWindowUUID,
            viewID: Int(viewID),
            viewPartID: Int(viewPartID),
            value: value
        )
    }
    
    return true
}

@c
public func actionUIGetElementValueJSON(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID: Int64,
    _ viewPartID: Int64
) -> UnsafeMutablePointer<CChar>? {
    clearError()
    
    let swiftWindowUUID = String(cString: windowUUID)
    
    let result = runOnMainActorSync {
        ActionUIModel.shared.getElementValue(
            windowUUID: swiftWindowUUID,
            viewID: Int(viewID),
            viewPartID: Int(viewPartID)
        )
    }
    
    guard let value = result else {
        return nil
    }
    
    guard let json = valueToJSON(value) else {
        return nil
    }

    return actionStrdup(json)
}

// MARK: - Element Value Management (String)

@c
public func actionUISetElementValueString(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID: Int64,
    _ viewPartID: Int64,
    _ valueString: UnsafePointer<CChar>,
    _ contentType: UnsafePointer<CChar>?
) -> CBool {
    clearError()
    
    let swiftWindowUUID = String(cString: windowUUID)
    let swiftValueString = String(cString: valueString)
    let swiftContentType = contentType.map { String(cString: $0) }
    
    runOnMainActorAsync {
        ActionUIModel.shared.setElementValueFromString(
            windowUUID: swiftWindowUUID,
            viewID: Int(viewID),
            viewPartID: Int(viewPartID),
            value: swiftValueString,
            contentType: swiftContentType
        )
    }
    
    return true
}

/// Appends text to the value of an element whose value is a String (TextEditor, TextField,
/// SecureField), as ActionUIModel.appendElementText does: a TextEditor drawn natively
/// ("implementation": "native") lays out only the new text, so output that arrives in pieces
/// costs each piece. A view that is not found, or whose value is not text, logs a warning.
@c
public func actionUIAppendElementText(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID: Int64,
    _ text: UnsafePointer<CChar>
) -> CBool {
    clearError()

    let swiftWindowUUID = String(cString: windowUUID)
    let swiftText = String(cString: text)

    runOnMainActorAsync {
        ActionUIModel.shared.appendElementText(windowUUID: swiftWindowUUID, viewID: Int(viewID), text: swiftText)
    }

    return true
}

@c
public func actionUIGetElementValueString(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID: Int64,
    _ viewPartID: Int64,
    _ contentType: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>? {
    clearError()
    
    let swiftWindowUUID = String(cString: windowUUID)
    let swiftContentType = contentType.map { String(cString: $0) }

    let result = runOnMainActorSync {
        ActionUIModel.shared.getElementValueAsString(
            windowUUID: swiftWindowUUID,
            viewID: Int(viewID),
            viewPartID: Int(viewPartID),
            contentType: swiftContentType
        )
    }
    
    guard let value = result else {
        return nil
    }

    return actionStrdup(value)
}

// MARK: - Element Column Count

/// Returns the number of data columns for a table/list view element.
/// Reports the maximum column count across all content rows, including hidden columns
/// beyond the visible ones defined in the JSON layout.
/// Returns 0 for non-table elements or if the view is not found.
@c
public func actionUIGetElementColumnCount(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID: Int64
) -> Int64 {
    clearError()

    let swiftWindowUUID = String(cString: windowUUID)

    let count = runOnMainActorSync {
        ActionUIModel.shared.getElementColumnCount(windowUUID: swiftWindowUUID, viewID: Int(viewID))
    }

    return Int64(count)
}

// MARK: - Element Rows

/// Returns a JSON string representing all content rows for a table/list view element.
/// Caller must free the returned string with actionUIFreeString.
/// Returns NULL if the view is not a table, not found, or has no rows.
/// JSON format: [["cell1","cell2"],["cell3","cell4"],...]
@c
public func actionUIGetElementRowsJSON(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID: Int64
) -> UnsafeMutablePointer<CChar>? {
    clearError()

    let swiftWindowUUID = String(cString: windowUUID)

    let rows = runOnMainActorSync {
        ActionUIModel.shared.getElementRows(windowUUID: swiftWindowUUID, viewID: Int(viewID))
    }

    guard let rows = rows else {
        return nil
    }

    guard let json = valueToJSON(rows) else {
        return nil
    }

    return actionStrdup(json)
}

/// Clears all content rows from a table/list view element, preserving column definitions.
@c
public func actionUIClearElementRows(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID: Int64
) {
    let swiftWindowUUID = String(cString: windowUUID)

    runOnMainActorAsync {
        ActionUIModel.shared.clearElementRows(windowUUID: swiftWindowUUID, viewID: Int(viewID))
    }
}

/// Replaces all content rows for a table/list view element from a JSON string.
/// Clears the current selection if the selected row is no longer present.
/// JSON format: [["cell1","cell2"],["cell3","cell4"],...]
@c
public func actionUISetElementRowsJSON(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID: Int64,
    _ rowsJSON: UnsafePointer<CChar>
) -> CBool {
    clearError()

    let swiftWindowUUID = String(cString: windowUUID)
    let swiftRowsJSON = String(cString: rowsJSON)

    guard let value = jsonToValue(swiftRowsJSON), let rows = value as? [[String]] else {
        setError("Invalid rows JSON: expected array of string arrays")
        return false
    }

    runOnMainActorAsync {
        ActionUIModel.shared.setElementRows(windowUUID: swiftWindowUUID, viewID: Int(viewID), rows: rows)
    }

    return true
}

/// Appends rows to a table/list view element's existing content from a JSON string.
/// JSON format: [["cell1","cell2"],["cell3","cell4"],...]
@c
public func actionUIAppendElementRowsJSON(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID: Int64,
    _ rowsJSON: UnsafePointer<CChar>
) -> CBool {
    clearError()

    let swiftWindowUUID = String(cString: windowUUID)
    let swiftRowsJSON = String(cString: rowsJSON)

    guard let value = jsonToValue(swiftRowsJSON), let rows = value as? [[String]] else {
        setError("Invalid rows JSON: expected array of string arrays")
        return false
    }

    runOnMainActorAsync {
        ActionUIModel.shared.appendElementRows(windowUUID: swiftWindowUUID, viewID: Int(viewID), rows: rows)
    }

    return true
}

// MARK: - Element Selection

/// Selects a row by its 0-based index in a Table/List view element.
/// An index outside 0..<rowCount clears the selection. Does not fire the element's actionID.
/// Returns true if a row was selected, false if the index was out of range (selection cleared)
/// or the view is not a Table/List.
@c
public func actionUISelectElementRowByIndex(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID: Int64,
    _ index: Int64
) -> CBool {
    clearError()

    let swiftWindowUUID = String(cString: windowUUID)

    let selected = runOnMainActorSync {
        ActionUIModel.shared.selectElementRow(windowUUID: swiftWindowUUID, viewID: Int(viewID), index: Int(index))
    }

    return selected != nil
}

/// Selects the first row whose column value matches `text` (exact, case-sensitive).
/// A negative `column` matches any column; otherwise matches the given 0-based column only.
/// Does not fire the element's actionID.
/// Returns the 0-based index of the selected row, or -1 if no row matched.
@c
public func actionUISelectElementRowWithContent(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID: Int64,
    _ text: UnsafePointer<CChar>,
    _ column: Int64
) -> Int64 {
    clearError()

    let swiftWindowUUID = String(cString: windowUUID)
    let swiftText = String(cString: text)
    let col: Int? = (column >= 0) ? Int(column) : nil

    let idx = runOnMainActorSync {
        ActionUIModel.shared.selectElementRow(windowUUID: swiftWindowUUID, viewID: Int(viewID), matching: swiftText, column: col)
    }

    return Int64(idx ?? -1)
}

/// Clears the current selection of a Table/List view element.
@c
public func actionUIClearElementSelection(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID: Int64
) {
    let swiftWindowUUID = String(cString: windowUUID)

    runOnMainActorAsync {
        ActionUIModel.shared.clearElementSelection(windowUUID: swiftWindowUUID, viewID: Int(viewID))
    }
}

// MARK: - Element Properties

/// Gets a structural property value for a view element, returned as a JSON string.
/// Caller must free the returned string with actionUIFreeString.
/// Returns NULL if not found.
@c
public func actionUIGetElementPropertyJSON(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID: Int64,
    _ propertyName: UnsafePointer<CChar>
) -> UnsafeMutablePointer<CChar>? {
    clearError()

    let swiftWindowUUID = String(cString: windowUUID)
    let swiftPropertyName = String(cString: propertyName)

    let value = runOnMainActorSync {
        ActionUIModel.shared.getElementProperty(windowUUID: swiftWindowUUID, viewID: Int(viewID), propertyName: swiftPropertyName)
    }

    guard let value = value else {
        return nil
    }

    guard let json = valueToJSON(value) else {
        return nil
    }

    return actionStrdup(json)
}

/// Sets a structural property value for a view element from a JSON string.
/// The value is stored as given; the element ignores a value of the wrong type, as it does in ActionUI JSON.
@c
public func actionUISetElementPropertyJSON(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID: Int64,
    _ propertyName: UnsafePointer<CChar>,
    _ valueJSON: UnsafePointer<CChar>
) -> CBool {
    clearError()

    let swiftWindowUUID = String(cString: windowUUID)
    let swiftPropertyName = String(cString: propertyName)
    let swiftValueJSON = String(cString: valueJSON)

    guard let value = jsonToValue(swiftValueJSON) else {
        return false
    }

    runOnMainActorAsync {
        ActionUIModel.shared.setElementProperty(windowUUID: swiftWindowUUID, viewID: Int(viewID), propertyName: swiftPropertyName, value: value)
    }

    return true
}

// MARK: - Element State Management

/// Returns the current value for a single state key of a view element, as a JSON string.
/// Caller must free the returned string with actionUIFreeString.
/// Returns NULL if the view or key is not found.
@c
public func actionUIGetElementStateJSON(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID: Int64,
    _ key: UnsafePointer<CChar>
) -> UnsafeMutablePointer<CChar>? {
    clearError()

    let swiftWindowUUID = String(cString: windowUUID)
    let swiftKey = String(cString: key)

    let value = runOnMainActorSync {
        ActionUIModel.shared.getElementState(windowUUID: swiftWindowUUID, viewID: Int(viewID), key: swiftKey)
    }

    guard let value = value else {
        return nil
    }

    guard let json = valueToJSON(value) else {
        return nil
    }

    return actionStrdup(json)
}

/// Returns the string representation of a single state value for a view element.
/// Caller must free the returned string with actionUIFreeString.
/// Returns NULL if the view or key is not found.
@c
public func actionUIGetElementStateString(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID: Int64,
    _ key: UnsafePointer<CChar>
) -> UnsafeMutablePointer<CChar>? {
    clearError()

    let swiftWindowUUID = String(cString: windowUUID)
    let swiftKey = String(cString: key)

    let result = runOnMainActorSync {
        ActionUIModel.shared.getElementStateAsString(windowUUID: swiftWindowUUID, viewID: Int(viewID), key: swiftKey)
    }

    guard let value = result else {
        return nil
    }

    return actionStrdup(value)
}

/// Sets a single state key to a new value parsed from a JSON string.
/// Rejects the update (with an error log) if the new value's type differs from the existing value's type.
@c
public func actionUISetElementStateJSON(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID: Int64,
    _ key: UnsafePointer<CChar>,
    _ valueJSON: UnsafePointer<CChar>
) -> CBool {
    clearError()

    let swiftWindowUUID = String(cString: windowUUID)
    let swiftKey = String(cString: key)
    let swiftValueJSON = String(cString: valueJSON)

    guard let value = jsonToValue(swiftValueJSON) else {
        return false
    }

    runOnMainActorAsync {
        ActionUIModel.shared.setElementState(windowUUID: swiftWindowUUID, viewID: Int(viewID), key: swiftKey, value: value)
    }

    return true
}

/// Sets a single state key by parsing a string into the type of the existing value.
/// If the key does not yet exist the string is stored as-is.
@c
public func actionUISetElementStateFromString(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID: Int64,
    _ key: UnsafePointer<CChar>,
    _ value: UnsafePointer<CChar>
) -> CBool {
    clearError()

    let swiftWindowUUID = String(cString: windowUUID)
    let swiftKey = String(cString: key)
    let swiftValue = String(cString: value)

    runOnMainActorAsync {
        ActionUIModel.shared.setElementStateFromString(windowUUID: swiftWindowUUID, viewID: Int(viewID), key: swiftKey, value: swiftValue)
    }

    return true
}

// MARK: - Element Info

/// Returns a JSON string mapping positive view IDs to their view type strings.
/// Caller must free the returned string with actionUIFreeString.
/// Returns NULL if no window found or no elements with positive IDs.
/// JSON format: {"2":"TextField","3":"SecureField","4":"Picker",...}
@c
public func actionUIGetElementInfoJSON(
    _ windowUUID: UnsafePointer<CChar>
) -> UnsafeMutablePointer<CChar>? {
    clearError()

    let swiftWindowUUID = String(cString: windowUUID)

    let info = runOnMainActorSync {
        ActionUIModel.shared.getElementInfo(windowUUID: swiftWindowUUID)
    }

    if info.isEmpty {
        return nil
    }

    // Convert [Int: String] to [String: String] for JSON serialization
    let stringKeyedInfo = Dictionary(uniqueKeysWithValues: info.map { (String($0.key), $0.value) })
    guard let json = valueToJSON(stringKeyedInfo) else {
        return nil
    }

    return actionStrdup(json)
}

// MARK: - Windows

/// Forgets a window's model (its description, values and states) once the host is done with the
/// window, so a long-running host does not keep every window it ever showed. Afterwards the window
/// is unknown, as one never loaded. An unknown UUID is ignored. Returns when the model is gone.
@c
public func actionUIRemoveWindow(_ windowUUID: UnsafePointer<CChar>) {
    let swiftWindowUUID = String(cString: windowUUID)
    runOnMainActorSync {
        ActionUIModel.shared.removeWindow(swiftWindowUUID)
    }
}

/// The size limits of a window's root element content, macOS and Linux: the maximum is the
/// content's size for an infinite proposal, a very large number on an axis nothing bounds; the
/// minimum is its size for a zero proposal on macOS and GTK's minimum on Linux. Content with a
/// fixed root frame reports min == max, which lets a client make its window non-user-resizable.
/// Measures the bare root element, without the window-level modal and toast wrapper, which
/// always expands to fill. macOS measures a loaded window (after
/// actionUILoadHostingControllerFromURL or a presented window); Linux measures a window on screen,
/// where GTK sizes the widgets (ActionUIAdwaita/Sources/Runtime/ContentSizeLimits+Adwaita.swift).
/// Out parameters may be NULL to skip a component. Returns false (with an error set) when the
/// window is unknown, not on screen on Linux, or on other platforms.
@c
public func actionUIGetContentSizeLimits(
    _ windowUUID: UnsafePointer<CChar>,
    _ outMinWidth: UnsafeMutablePointer<Double>?,
    _ outMinHeight: UnsafeMutablePointer<Double>?,
    _ outMaxWidth: UnsafeMutablePointer<Double>?,
    _ outMaxHeight: UnsafeMutablePointer<Double>?
) -> CBool {
    clearError()

    #if canImport(AppKit) || os(Linux) || os(Windows)
    let swiftWindowUUID = String(cString: windowUUID)

    let limits = runOnMainActorSync {
        ActionUIModel.shared.contentSizeLimits(windowUUID: swiftWindowUUID)
    }
    guard let limits else {
        #if os(Linux) || os(Windows)
        setError("Unknown windowUUID, or the window is not on screen: \(swiftWindowUUID)")
        #else
        setError("Unknown windowUUID or no root element loaded: \(swiftWindowUUID)")
        #endif
        return false
    }
    outMinWidth?.pointee = Double(limits.minSize.width)
    outMinHeight?.pointee = Double(limits.minSize.height)
    outMaxWidth?.pointee = Double(limits.maxSize.width)
    outMaxHeight?.pointee = Double(limits.maxSize.height)
    return true
    #else
    // An unknown window is reported as everywhere; a known one has no limits on Windows yet.
    let swiftWindowUUID = String(cString: windowUUID)
    let known = runOnMainActorSync { ActionUIModel.shared.hasWindow(swiftWindowUUID) }
    if !known {
        setError("Unknown windowUUID: \(swiftWindowUUID)")
    } else {
        setError("Content size limits are only available on macOS, Linux and Windows")
    }
    return false
    #endif
}

// MARK: - Type-specific Setters

@c
public func actionUISetIntValue(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID: Int64,
    _ viewPartID: Int64,
    _ value: Int64
) -> CBool {
    clearError()
    
    let swiftWindowUUID = String(cString: windowUUID)
    runOnMainActorAsync {
        ActionUIModel.shared.setElementValue(
            windowUUID: swiftWindowUUID,
            viewID: Int(viewID),
            viewPartID: Int(viewPartID),
            value: Int(value)
        )
    }
    return true
}

@c
public func actionUISetDoubleValue(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID: Int64,
    _ viewPartID: Int64,
    _ value: Double
) -> CBool {
    clearError()
    
    let swiftWindowUUID = String(cString: windowUUID)
    runOnMainActorAsync {
        ActionUIModel.shared.setElementValue(
            windowUUID: swiftWindowUUID,
            viewID: Int(viewID),
            viewPartID: Int(viewPartID),
            value: value
        )
    }
    return true
}

@c
public func actionUISetBoolValue(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID: Int64,
    _ viewPartID: Int64,
    _ value: CBool,
) -> CBool {
    clearError()

    let swiftWindowUUID = String(cString: windowUUID)
    runOnMainActorAsync {
        ActionUIModel.shared.setElementValue(
            windowUUID: swiftWindowUUID,
            viewID: Int(viewID),
            viewPartID: Int(viewPartID),
            value: value
        )
    }
    return true
}

@c
public func actionUISetStringValue(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID: Int64,
    _ viewPartID: Int64,
    _ value: UnsafePointer<CChar>
) -> CBool {
    clearError()
    
    let swiftWindowUUID = String(cString: windowUUID)
    let swiftValue = String(cString: value)
    runOnMainActorAsync {
        ActionUIModel.shared.setElementValue(
            windowUUID: swiftWindowUUID,
            viewID: Int(viewID),
            viewPartID: Int(viewPartID),
            value: swiftValue
        )
    }
    return true
}

// MARK: - Type-specific Getters

@c
public func actionUIGetIntValue(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID: Int64,
    _ viewPartID: Int64,
    _ outValue: UnsafeMutablePointer<Int64>
) -> CBool {
    clearError()
    
    let swiftWindowUUID = String(cString: windowUUID)
    
    let result = runOnMainActorSync {
        ActionUIModel.shared.getElementValue(
            windowUUID: swiftWindowUUID,
            viewID: Int(viewID),
            viewPartID: Int(viewPartID)
        )
    }
    
    guard let value = result else {
        return false
    }
    
    if let intValue = value as? Int {
        outValue.pointee = Int64(intValue)
        return true
    } else if let doubleValue = value as? Double {
        // Truncates toward zero. Int64(doubleValue) would trap on NaN, an infinity, or a value
        // outside the Int64 range.
        guard let truncated = Int64(exactly: doubleValue.rounded(.towardZero)) else {
            setError("Value \(doubleValue) cannot be represented as an integer")
            return false
        }
        outValue.pointee = truncated
        return true
    }
    
    setError("Value is not an integer")
    return false
}

@c
public func actionUIGetDoubleValue(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID: Int64,
    _ viewPartID: Int64,
    _ outValue: UnsafeMutablePointer<Double>
) -> CBool {
    clearError()
    
    let swiftWindowUUID = String(cString: windowUUID)
    
    let result = runOnMainActorSync {
        ActionUIModel.shared.getElementValue(
            windowUUID: swiftWindowUUID,
            viewID: Int(viewID),
            viewPartID: Int(viewPartID)
        )
    }
    
    guard let value = result else {
        return false
    }
    
    if let doubleValue = value as? Double {
        outValue.pointee = doubleValue
        return true
    } else if let intValue = value as? Int {
        outValue.pointee = Double(intValue)
        return true
    }
    
    setError("Value is not a number")
    return false
}

@c
public func actionUIGetBoolValue(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID: Int64,
    _ viewPartID: Int64,
    _ outValue: UnsafeMutablePointer<CBool>
) -> CBool {
    clearError()
    
    let swiftWindowUUID = String(cString: windowUUID)
    
    let result = runOnMainActorSync {
        ActionUIModel.shared.getElementValue(
            windowUUID: swiftWindowUUID,
            viewID: Int(viewID),
            viewPartID: Int(viewPartID)
        )
    }
    
    guard let value = result else {
        return false
    }
    
    if let boolValue = value as? Bool {
        outValue.pointee = boolValue
        return true
    }
    
    setError("Value is not a boolean")
    return false
}

@c
public func actionUIGetStringValue(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID: Int64,
    _ viewPartID: Int64
) -> UnsafeMutablePointer<CChar>? {
    clearError()
    
    let swiftWindowUUID = String(cString: windowUUID)
    
    let result = runOnMainActorSync {
        ActionUIModel.shared.getElementValue(
            windowUUID: swiftWindowUUID,
            viewID: Int(viewID),
            viewPartID: Int(viewPartID)
        )
    }
    
    guard let value = result else {
        return nil
    }
    
    if let stringValue = value as? String {
        return actionStrdup(stringValue)
    }
    
    setError("Value is not a string")
    return nil
}

// MARK: - Runtime Structural Mutations

/// Converts a C ActionUIInsertPosition + param to Swift ActionUI.InsertPosition.
@inline(__always)
private func swiftInsertPosition(_ position: ActionUIInsertPosition, param: Int) -> ActionUI.InsertPosition {
    switch position {
    case ActionUIInsertPositionPrepend: return .prepend
    case ActionUIInsertPositionAt:      return .at(param)
    case ActionUIInsertPositionBefore:  return .before(siblingID: param)
    case ActionUIInsertPositionAfter:   return .after(siblingID: param)
    default:                            return .append
    }
}

/// Inserts a new element into a flat container identified by parentID.
/// - Parameters:
///   - windowUUID: Null-terminated UTF-8 window identifier.
///   - parentID: The id of the container element that accepts insertions.
///   - json: Null-terminated UTF-8 JSON string encoding one element object
///     (e.g. `{"id":5,"type":"Text","properties":{"text":"hello"}}`).
///   - container: Optional null-terminated UTF-8 container name (e.g. `"children"`). Pass NULL to
///     auto-derive when the container has exactly one flat container.
///   - position: Insert position type (`ActionUIInsertPosition`).
///   - positionParam: Index for `ActionUIInsertPositionAt`; siblingID for
///     `ActionUIInsertPositionBefore`/`After`; ignored for Append/Prepend.
/// - Returns: The inserted element's id on success; `-1` on failure.
///   Call `actionUIGetLastError()` for details on failure.
///   An element without an "id" gets an auto-assigned negative id, which is a
///   success: auto-assigned ids start at -2, so only exactly `-1` means failure.
@c
public func actionUIInsertElement(
    _ windowUUID:     UnsafePointer<CChar>,
    _ parentID:       Int64,
    _ json:           UnsafePointer<CChar>,
    _ container:           UnsafePointer<CChar>?,
    _ position:       ActionUIInsertPosition,
    _ positionParam:  Int64
) -> Int64 {
    clearError()
    let swiftWindowUUID = String(cString: windowUUID)
    let swiftJSON       = String(cString: json)
    let swiftContainer       = container.map { String(cString: $0) }
    let swiftPosition   = swiftInsertPosition(position, param: Int(positionParam))

    return runOnMainActorSync {
        do {
            let id = try ActionUIModel.shared.insertElement(
                windowUUID: swiftWindowUUID,
                parentID: Int(parentID),
                json: swiftJSON,
                container: swiftContainer,
                position: swiftPosition
            )
            return Int64(id)
        } catch {
            setError("actionUIInsertElement: \(error)")
            return -1
        }
    }
}

/// Inserts a new row of cells into a Grid-style `rows` container identified by parentID.
/// Rows have no addressable identity — position must be Append, Prepend, or At;
/// Before/After will fail and return NULL.
/// - Parameters:
///   - windowUUID: Null-terminated UTF-8 window identifier.
///   - parentID: The id of the Grid element.
///   - json: Null-terminated UTF-8 JSON string encoding an array of cell objects
///     (e.g. `[{"id":5,"type":"Text","properties":{"text":"R0C0"}},...]`).
///   - container: Optional null-terminated UTF-8 container name. Pass NULL to auto-derive.
///   - position: Insert position type. Before/After are invalid for row containers.
///   - positionParam: Row index for `ActionUIInsertPositionAt`; ignored otherwise.
/// - Returns: Heap-allocated null-terminated JSON array of inserted cell ids (e.g. `[5,6]`).
///   Caller must free with `actionUIFreeString`. Returns NULL on failure.
@c
public func actionUIInsertRow(
    _ windowUUID:     UnsafePointer<CChar>,
    _ parentID:       Int64,
    _ json:           UnsafePointer<CChar>,
    _ container:           UnsafePointer<CChar>?,
    _ position:       ActionUIInsertPosition,
    _ positionParam:  Int64
) -> UnsafeMutablePointer<CChar>? {
    clearError()
    let swiftWindowUUID = String(cString: windowUUID)
    let swiftJSON       = String(cString: json)
    let swiftContainer       = container.map { String(cString: $0) }
    let swiftPosition   = swiftInsertPosition(position, param: Int(positionParam))

    return runOnMainActorSync {
        do {
            let ids = try ActionUIModel.shared.insertRow(
                windowUUID: swiftWindowUUID,
                parentID: Int(parentID),
                json: swiftJSON,
                container: swiftContainer,
                position: swiftPosition
            )
            guard let str = try? ActionUIJSON.string(from: ids) else {
                setError("actionUIInsertRow: failed to serialize inserted ids")
                return nil
            }
            return actionStrdup(str)
        } catch {
            setError("actionUIInsertRow: \(error)")
            return nil
        }
    }
}

/// Removes the element with viewID from its parent container.
/// Refuses to remove the window's root element. Cascade-removes ViewModels for all descendants.
///
/// Note on Grid rows: only individual cells (which carry ids) are addressable.
/// A whole row has no synthetic id — remove each cell individually, or rebuild the parent.
/// - Parameters:
///   - windowUUID: Null-terminated UTF-8 window identifier.
///   - viewID: The id of the element to remove.
/// - Returns: `true` on success; `false` on failure. Call `actionUIGetLastError()` for details.
@c
public func actionUIRemoveElement(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID:     Int64
) -> CBool {
    clearError()
    let swiftWindowUUID = String(cString: windowUUID)

    return runOnMainActorSync {
        do {
            try ActionUIModel.shared.removeElement(windowUUID: swiftWindowUUID, viewID: Int(viewID))
            return true
        } catch {
            setError("actionUIRemoveElement: \(error)")
            return false
        }
    }
}

// MARK: - Modal Presentation

/// Parse a JSON array of button descriptors into [DialogButton].
/// Expected JSON format: [{"title":"Delete","role":"destructive","actionID":"delete.confirmed"},...]
/// "role" values: omit or "default" -> nil, "cancel" -> .cancel, "destructive" -> .destructive
/// "actionID" is optional; omit or null for dismiss-only buttons.
/// Shared with the other adapters through ActionUIJSON.dialogButtons(from:).
private func parseDialogButtons(_ buttonsJSON: String?) -> [ActionUI.DialogButton]? {
    return ActionUIJSON.dialogButtons(from: buttonsJSON)
}

/// Presents a window-level modal sheet or full-screen cover loaded from a JSON/plist string.
/// - Parameters:
///   - windowUUID: Null-terminated UTF-8 window identifier.
///   - jsonString: Null-terminated UTF-8 string containing the JSON or plist UI description.
///   - format: Null-terminated UTF-8 format string: "json" or "plist".
///   - style: `ActionUIModalStyleSheet` (0) or `ActionUIModalStyleFullScreenCover` (1).
///   - onDismissActionID: Optional null-terminated UTF-8 actionID fired on dismiss; pass NULL for none.
/// - Returns: `true` on success; `false` on failure — call `actionUIGetLastError()` for details.
@c
public func actionUIPresentModal(
    _ windowUUID: UnsafePointer<CChar>,
    _ jsonString: UnsafePointer<CChar>,
    _ format: UnsafePointer<CChar>,
    _ style: ActionUIModalStyle,
    _ onDismissActionID: UnsafePointer<CChar>?
) -> CBool {
    clearError()

    let swiftWindowUUID   = String(cString: windowUUID)
    let swiftJSONString   = String(cString: jsonString)
    let swiftFormat       = String(cString: format)
    let swiftDismissID    = onDismissActionID.map { String(cString: $0) }
    let modalStyle: ActionUI.ModalStyle = style == ActionUIModalStyleFullScreenCover ? .fullScreenCover : .sheet

    guard let data = swiftJSONString.data(using: .utf8) else {
        setError("actionUIPresentModal: invalid UTF-8 in JSON string")
        return false
    }

    let success = runOnMainActorSync {
        do {
            try ActionUIModel.shared.presentModal(
                windowUUID: swiftWindowUUID,
                data: data,
                format: swiftFormat,
                style: modalStyle,
                onDismissActionID: swiftDismissID
            )
            return true
        } catch {
            setError("actionUIPresentModal: \(error)")
            return false
        }
    }
    return success
}

/// Dismisses the active window-level modal for the given window.
/// Also fires the `onDismissActionID` if one was registered on present.
/// - Parameter windowUUID: Null-terminated UTF-8 window identifier.
@c
public func actionUIDismissModal(_ windowUUID: UnsafePointer<CChar>) {
    let swiftWindowUUID = String(cString: windowUUID)
    runOnMainActorAsync {
        ActionUIModel.shared.dismissModal(windowUUID: swiftWindowUUID)
    }
}

/// Presents a window-level alert dialog.
/// - Parameters:
///   - windowUUID: Null-terminated UTF-8 window identifier.
///   - title: Null-terminated UTF-8 alert title.
///   - message: Optional null-terminated UTF-8 alert message; pass NULL to omit.
///   - buttonsJSON: Optional null-terminated UTF-8 JSON array of button descriptors; pass NULL for a single default OK button.
///     Format: `[{"title":"Delete","role":"destructive","actionID":"delete.confirmed"},{"title":"Cancel","role":"cancel"}]`
/// - Returns: `true` on success.
@c
public func actionUIPresentAlert(
    _ windowUUID: UnsafePointer<CChar>,
    _ title: UnsafePointer<CChar>,
    _ message: UnsafePointer<CChar>?,
    _ buttonsJSON: UnsafePointer<CChar>?
) -> CBool {
    clearError()

    let swiftWindowUUID = String(cString: windowUUID)
    let swiftTitle      = String(cString: title)
    let swiftMessage    = message.map { String(cString: $0) }
    let swiftButtons    = parseDialogButtons(buttonsJSON.map { String(cString: $0) })

    runOnMainActorAsync {
        if let swiftButtons {
            ActionUIModel.shared.presentAlert(windowUUID: swiftWindowUUID, title: swiftTitle, message: swiftMessage, buttons: swiftButtons)
        } else {
            ActionUIModel.shared.presentAlert(windowUUID: swiftWindowUUID, title: swiftTitle, message: swiftMessage)
        }
    }
    return true
}

/// Presents a window-level confirmation dialog (action sheet style on iOS).
/// - Parameters:
///   - windowUUID: Null-terminated UTF-8 window identifier.
///   - title: Null-terminated UTF-8 dialog title.
///   - message: Optional null-terminated UTF-8 dialog message; pass NULL to omit.
///   - buttonsJSON: Null-terminated UTF-8 JSON array of button descriptors.
///     Format: `[{"title":"Save","actionID":"doc.save"},{"title":"Don't Save","role":"destructive","actionID":"doc.discard"},{"title":"Cancel","role":"cancel"}]`
/// - Returns: `true` on success.
@c
public func actionUIPresentConfirmationDialog(
    _ windowUUID: UnsafePointer<CChar>,
    _ title: UnsafePointer<CChar>,
    _ message: UnsafePointer<CChar>?,
    _ buttonsJSON: UnsafePointer<CChar>
) -> CBool {
    clearError()

    let swiftWindowUUID = String(cString: windowUUID)
    let swiftTitle      = String(cString: title)
    let swiftMessage    = message.map { String(cString: $0) }
    let swiftButtons    = parseDialogButtons(String(cString: buttonsJSON)) ?? []

    runOnMainActorAsync {
        ActionUIModel.shared.presentConfirmationDialog(windowUUID: swiftWindowUUID, title: swiftTitle, message: swiftMessage, buttons: swiftButtons)
    }
    return true
}

/// Dismisses the active window-level alert or confirmation dialog for the given window.
/// Normally SwiftUI dismisses dialogs automatically when a button is tapped.
/// - Parameter windowUUID: Null-terminated UTF-8 window identifier.
@c
public func actionUIDismissDialog(_ windowUUID: UnsafePointer<CChar>) {
    let swiftWindowUUID = String(cString: windowUUID)
    runOnMainActorAsync {
        ActionUIModel.shared.dismissDialog(windowUUID: swiftWindowUUID)
    }
}

/// Presents a transient, auto-dismissing toast (snackbar) pinned above the window content.
/// If a toast is already visible the new one is queued and shown after it dismisses.
/// - Parameters:
///   - windowUUID: Null-terminated UTF-8 window identifier.
///   - message: Null-terminated UTF-8 toast text.
///   - duration: Seconds before auto-dismiss; pass 4.0 for the default.
///   - actionTitle: Optional null-terminated UTF-8 inline action button title (e.g. "Undo"); pass NULL to omit. Supply together with actionID.
///   - actionID: Optional null-terminated UTF-8 actionID fired when the inline action button is tapped; pass NULL to omit.
/// - Returns: `true` on success.
@c
public func actionUIPresentToast(
    _ windowUUID: UnsafePointer<CChar>,
    _ message: UnsafePointer<CChar>,
    _ duration: Double,
    _ actionTitle: UnsafePointer<CChar>?,
    _ actionID: UnsafePointer<CChar>?
) -> CBool {
    clearError()

    let swiftWindowUUID  = String(cString: windowUUID)
    let swiftMessage     = String(cString: message)
    let swiftActionTitle = actionTitle.map { String(cString: $0) }
    let swiftActionID    = actionID.map { String(cString: $0) }

    runOnMainActorAsync {
        ActionUIModel.shared.presentToast(windowUUID: swiftWindowUUID, message: swiftMessage, duration: duration, actionTitle: swiftActionTitle, actionID: swiftActionID)
    }
    return true
}

/// Dismisses the current toast for the given window, showing the next queued toast if any.
/// The auto-dismiss timer and the inline action button call this for you.
/// - Parameter windowUUID: Null-terminated UTF-8 window identifier.
@c
public func actionUIDismissToast(_ windowUUID: UnsafePointer<CChar>) {
    let swiftWindowUUID = String(cString: windowUUID)
    runOnMainActorAsync {
        ActionUIModel.shared.dismissToast(windowUUID: swiftWindowUUID)
    }
}

// MARK: - Origins and Trust Policy

/// The JSON object of an origin's source: "source", with "path" or "url" where it has one.
private func sourceObject(_ source: JSONContentOrigin.Source) -> [String: Any] {
    switch source {
    case .host: return ["source": "host"]
    case .resource(let path): return ["source": "resource", "path": path]
    case .file(let path): return ["source": "file", "path": path]
    case .remote(let url): return ["source": "remote", "url": url.absoluteString]
    @unknown default: return ["source": "unknown"]  // for a library built with evolution
    }
}

/// The JSON object of an origin: its source's keys, "trust", and "parentID" when it has one.
private func originObject(_ origin: JSONContentOrigin) -> [String: Any] {
    var object = sourceObject(origin.source)
    object["trust"] = origin.trust == .trusted ? "trusted" : "lessTrusted"
    if let parentID = origin.parentID {
        object["parentID"] = parentID
    }
    return object
}

/// The JSON object of a capability: "capability", its kind, with the kind's own keys.
private func capabilityObject(_ capability: ActionUICapability) -> [String: Any] {
    switch capability {
    case .load(let source): return ["capability": "load", "source": sourceObject(source)]
    case .openLink(let url): return ["capability": "openLink", "url": url.absoluteString]
    case .webView(let url): return ["capability": "webView", "url": url.map { $0.absoluteString as Any } ?? ActionUIJSONNull()]
    case .webViewBaseURL(let url): return ["capability": "webViewBaseURL", "url": url.absoluteString]
    case .webViewUserScripts: return ["capability": "webViewUserScripts"]
    case .webViewPersistentData: return ["capability": "webViewPersistentData"]
    case .webViewScriptFile(let path): return ["capability": "webViewScriptFile", "path": path]
    case .readLocalFile(let path): return ["capability": "readLocalFile", "path": path]
    case .playMedia(let url): return ["capability": "playMedia", "url": url.absoluteString]
    case .windowTitle: return ["capability": "windowTitle"]
    case .presentModal: return ["capability": "presentModal"]
    case .menuCommands: return ["capability": "menuCommands"]
    case .action(let actionID): return ["capability": "action", "actionID": actionID]
    case .hostSurface(let name): return ["capability": "hostSurface", "surfaceName": name]
    @unknown default: return ["capability": "unknown"]  // for a library built with evolution
    }
}

/// The trust policy of actionUISetTrustPolicy: each decision ActionUI's own policy makes, passed to
/// the host's callback (when it gave one) to keep or change. @unchecked Sendable: two C function
/// pointers, set once, called on the main thread only.
private final class CTrustPolicy: ActionUITrustPolicy, @unchecked Sendable {
    private let trustCallback: ActionUITrustCallback?
    private let capabilityCallback: ActionUICapabilityCallback?

    init(trust: ActionUITrustCallback?, allows: ActionUICapabilityCallback?) {
        trustCallback = trust
        capabilityCallback = allows
    }

    @MainActor func trust(for source: JSONContentOrigin.Source, inside parent: JSONContentOrigin?,
                          byDefault: JSONContentOrigin.Trust) -> JSONContentOrigin.Trust {
        guard let trustCallback, let sourceJSON = valueToJSON(sourceObject(source)) else { return byDefault }
        let parentJSON = parent.flatMap { valueToJSON(originObject($0)) }
        // NULL means a window's root: a parent that cannot be written out is less trusted instead.
        if parent != nil, parentJSON == nil { return .lessTrusted }
        let cDefault = byDefault == .trusted ? ActionUITrustTrusted : ActionUITrustLessTrusted
        let result = sourceJSON.withCString { cSource in
            withOptionalCString(parentJSON) { cParent in trustCallback(cSource, cParent, cDefault) }
        }
        // Only the one value means trusted: anything else a callback returns is less trusted.
        return result == ActionUITrustTrusted ? .trusted : .lessTrusted
    }

    @MainActor func allows(_ capability: ActionUICapability, for origin: JSONContentOrigin) -> Bool {
        let byDefault = DefaultTrustPolicy.allowsByDefault(capability, for: origin)
        guard let capabilityCallback,
              let capabilityJSON = valueToJSON(capabilityObject(capability)),
              let originJSON = valueToJSON(originObject(origin)) else { return byDefault }
        return capabilityJSON.withCString { cCapability in
            originJSON.withCString { cOrigin in capabilityCallback(cCapability, cOrigin, byDefault) }
        }
    }
}

/// Calls `body` with `string` as a C string, or with NULL when it is nil.
private func withOptionalCString<T>(_ string: String?, _ body: (UnsafePointer<CChar>?) -> T) -> T {
    guard let string else { return body(nil) }
    return string.withCString { body($0) }
}

/// The origin of element viewID's content in the window, as JSON (see ActionUIC.h). Free with
/// actionUIFreeString. NULL, with the error set, when the window has no such element.
@c
public func actionUIGetElementOrigin(
    _ windowUUID: UnsafePointer<CChar>,
    _ viewID: Int64
) -> UnsafeMutablePointer<CChar>? {
    clearError()
    let swiftWindowUUID = String(cString: windowUUID)
    guard let id = Int(exactly: viewID) else {
        setError("No element \(viewID) in window \(swiftWindowUUID)")
        return nil
    }
    let origin = runOnMainActorSync {
        ActionUIModel.shared.origin(windowUUID: swiftWindowUUID, viewID: id)
    }
    guard let origin else {
        setError("No element \(viewID) in window \(swiftWindowUUID)")
        return nil
    }
    guard let json = valueToJSON(originObject(origin)) else { return nil }
    return actionStrdup(json)
}

/// Sets the host's trust policy (see ActionUIC.h): each callback may be NULL to keep ActionUI's own
/// decisions for it; both NULL restore ActionUI's own policy.
@c
public func actionUISetTrustPolicy(_ trust: ActionUITrustCallback?, _ allows: ActionUICapabilityCallback?) {
    runOnMainActorSync {
        ActionUIModel.shared.trustPolicy = (trust == nil && allows == nil)
            ? DefaultTrustPolicy()
            : CTrustPolicy(trust: trust, allows: allows)
    }
}

// MARK: - WebView Downloads

/// The download handler of actionUISetWebViewDownloadHandler: each download is passed to the host's
/// callback with a request number, and waits for actionUIAnswerWebViewDownload with that number.
/// @unchecked Sendable: two C function pointers set once, and state used on the main thread only.
private final class CWebViewDownloadHandler: ActionUIWebViewDownloadHandler, @unchecked Sendable {
    private let decideCallback: ActionUIWebViewDownloadCallback
    private let endedCallback: ActionUIWebViewDownloadEndedCallback?
    @MainActor private var waiting: [UInt64: @MainActor (ActionUIWebViewDownloadDecision) -> Void] = [:]
    /// Request numbers are never reused, across handlers too, so an answer meant for a handler that
    /// was replaced cannot reach a download of the new one.
    @MainActor private static var lastRequestID: UInt64 = 0

    init(decide: ActionUIWebViewDownloadCallback, ended: ActionUIWebViewDownloadEndedCallback?) {
        decideCallback = decide
        endedCallback = ended
    }

    private func json(_ download: ActionUIWebViewDownload) -> String? {
        valueToJSON([
            "url": download.address,
            "suggestedFilename": download.suggestedFilename,
            "mimeType": download.mimeType.map { $0 as Any } ?? ActionUIJSONNull(),
            "expectedLength": download.expectedLength.map { $0 as Any } ?? ActionUIJSONNull(),
            "windowUUID": download.windowUUID,
            "viewID": download.viewID,
            "trust": download.isTrusted ? "trusted" : "lessTrusted",
        ] as [String: Any])
    }

    @MainActor func webViewDownload(_ download: ActionUIWebViewDownload,
                                    decide: @escaping @MainActor (ActionUIWebViewDownloadDecision) -> Void) {
        // A download that cannot be described to the host is not saved.
        guard let json = json(download) else { return decide(.cancel) }
        Self.lastRequestID += 1
        let requestID = Self.lastRequestID
        waiting[requestID] = decide
        json.withCString { decideCallback($0, requestID) }
    }

    @MainActor func webViewDownloadEnded(_ download: ActionUIWebViewDownload, path: String, error: String?) {
        guard let endedCallback, let json = json(download) else { return }
        json.withCString { cJSON in
            path.withCString { cPath in
                withOptionalCString(error) { cError in endedCallback(cJSON, cPath, cError) }
            }
        }
    }

    /// Passes the host's answer to the download waiting under `requestID`; false when none is.
    @MainActor func answer(_ requestID: UInt64, _ decision: ActionUIWebViewDownloadDecision) -> Bool {
        guard let decide = waiting.removeValue(forKey: requestID) else { return false }
        decide(decision)
        return true
    }
}

/// Sets the host's WebView download handler (see ActionUIC.h): decide NULL removes it.
@c
public func actionUISetWebViewDownloadHandler(_ decide: ActionUIWebViewDownloadCallback?,
                                              _ ended: ActionUIWebViewDownloadEndedCallback?) {
    runOnMainActorSync {
        ActionUIModel.shared.webViewDownloadHandler = decide.map { CWebViewDownloadHandler(decide: $0, ended: ended) }
    }
}

/// Answers one download callback (see ActionUIC.h): a path to save at, or NULL to save nothing.
@c
public func actionUIAnswerWebViewDownload(_ requestID: UInt64, _ destinationPath: UnsafePointer<CChar>?) -> Bool {
    clearError()
    let decision: ActionUIWebViewDownloadDecision = destinationPath.map { .save(toPath: String(cString: $0)) } ?? .cancel
    let answered = runOnMainActorSync {
        (ActionUIModel.shared.webViewDownloadHandler as? CWebViewDownloadHandler)?.answer(requestID, decision) ?? false
    }
    if !answered {
        setError("No WebView download is waiting for an answer under request \(requestID)")
    }
    return answered
}

// MARK: - Configuration

/// Changes the keys `configurationJSON` names in ActionUI's configuration (ActionUIConfiguration; see
/// ActionUIC.h). False, with the error set and nothing changed, for JSON that is not valid, an unknown
/// key, a wrong value, or a configuration fixed by a window's load.
@c
public func actionUISetConfigurationJSON(_ configurationJSON: UnsafePointer<CChar>) -> Bool {
    clearError()
    do {
        try ActionUIConfiguration.set(json: String(cString: configurationJSON))
        return true
    } catch {
        setError("The configuration was not changed: \(error)")
        return false
    }
}

/// The configuration in effect, as JSON with every key (see ActionUIC.h). Free with actionUIFreeString.
@c
public func actionUIGetConfigurationJSON() -> UnsafeMutablePointer<CChar>? {
    clearError()
    return actionStrdup(ActionUIConfiguration.current.json)
}

// MARK: - Main Thread

/// The bindings' way to hand the main thread work (Rust's main_thread::dispatch, the HostSurface clean-ups):
/// ActionUI's main queue, so the work runs after what ActionUI queued before it. NULL does nothing.
/// Neither function sets or clears the last error.
@c
public func actionUIRunOnMainThread(_ callback: ActionUIMainThreadCallback?, _ context: UnsafeMutableRawPointer?) {
    guard let callback else { return }
    // The pointer crosses as a number; the C function is the host's, safe to call from the main thread.
    nonisolated(unsafe) let call = callback
    let address = UInt(bitPattern: context)
    DispatchQueue.main.async {
        call(UnsafeMutableRawPointer(bitPattern: address))
    }
}

/// Whether the calling thread is the one ActionUI takes for the main thread (its main queue's), for a
/// binding's own checks: the same test every function here uses (isMainThread).
@c
public func actionUIIsMainThread() -> CBool {
    isMainThread
}

// MARK: - Memory Management

@c
public func actionUIFreeString(_ str: UnsafeMutablePointer<CChar>) {
    free(str)
}
