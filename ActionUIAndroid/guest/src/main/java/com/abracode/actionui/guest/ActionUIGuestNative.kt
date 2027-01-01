// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

package com.abracode.actionui.guest

import android.os.Handler
import android.os.Looper
import com.abracode.actionui.ActionUI
import com.abracode.actionui.Common.ActionUIConfiguration
import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUIConfiguration.ConfigurationException
import com.abracode.actionui.Common.DialogButton
import com.abracode.actionui.Common.DialogButtonRole
import com.abracode.actionui.Common.LoggerLevel
import com.abracode.actionui.Common.ModalStyle
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import java.util.concurrent.CountDownLatch

/**
 * The Kotlin side of libactionui.so (src/main/cpp/actionui_guest_jni.c): the C interface of ActionUIC.h and
 * ActionUIApp.h over [ActionUIModel], for app logic in C or Rust (a guest of [ActionUIGuestActivity]).
 *
 * The C library calls the `@JvmStatic` methods (looked up by name in JNI_OnLoad, kept by consumer-rules.pro);
 * the `external` functions call back into it. ActionUIModel is main-thread only, so:
 * - a setter called on another thread is posted to the main thread and reports success at once, as on the
 *   other platforms (a setter is applied later; a failure is logged);
 * - a getter called on another thread waits for the main thread.
 * A failed call records its message for the calling thread; the C library takes it with [takeError] and
 * keeps it as that thread's last error (actionUIGetLastError).
 */
internal object ActionUIGuestNative {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val error = ThreadLocal<String?>()

    // MARK: - Threads and errors

    private fun isMain(): Boolean = Looper.myLooper() == Looper.getMainLooper()

    /** Runs [block] on the main thread and returns its result, waiting when called on another thread. The
     *  error [block] records moves to the calling thread. */
    private fun <T> onMain(block: () -> T): T {
        if (isMain()) {
            error.set(null)
            return block()
        }
        val latch = CountDownLatch(1)
        var result: Result<T>? = null
        var recorded: String? = null
        val posted = mainHandler.post {
            error.set(null)
            result = runCatching(block)
            recorded = error.get()
            // The error belongs to the calling thread: left here, a later main-thread call would report it.
            error.set(null)
            latch.countDown()
        }
        // A main Looper that is quitting refuses the post, and nothing would count the latch down.
        check(posted) { "the main thread is not running" }
        latch.await()
        error.set(recorded)
        return result!!.getOrThrow()
    }

    /** A setter: at once on the main thread (its result), else posted (true; a failure is logged). */
    private fun later(block: () -> Boolean): Boolean {
        if (isMain()) {
            error.set(null)
            return block()
        }
        error.set(null)
        val posted = mainHandler.post {
            error.set(null)
            val succeeded = block()
            val message = error.get()
            // No caller takes this error: left here, a later main-thread call would report it.
            error.set(null)
            if (!succeeded) {
                ActionUIModel.logger.log(message ?: "a call from another thread failed", LoggerLevel.warning)
            }
        }
        return posted || fail("the main thread is not running")
    }

    private fun fail(message: String): Boolean {
        error.set(message)
        return false
    }

    private fun <T> failNull(message: String): T? {
        error.set(message)
        return null
    }

    @JvmStatic
    fun takeError(): String? {
        val message = error.get()
        error.set(null)
        return message
    }

    // An id from C is int64; ActionUI's ids on Android are Int.
    private fun id(value: Long): Int? = if (value in Int.MIN_VALUE..Int.MAX_VALUE) value.toInt() else null

    private fun exists(windowUUID: String, viewID: Long): Boolean {
        val id = id(viewID) ?: return fail("view ID $viewID is out of range")
        return ActionUIModel.origin(windowUUID, id) != null ||
            fail("no element with ID $viewID in window '$windowUUID'")
    }

    private fun windowExists(windowUUID: String): Boolean =
        ActionUIGuestApp.isPresented(windowUUID) || fail("no window '$windowUUID'")

    // MARK: - JSON

    private fun parse(json: String, what: String): JsonElement? =
        try {
            Json.parseToJsonElement(json)
        } catch (e: Exception) {
            failNull("$what is not valid JSON: ${e.message}")
        }

    private fun toKotlin(element: JsonElement): Any? = when (element) {
        is JsonNull -> null
        is JsonPrimitive -> if (element.isString) element.content
            else element.booleanOrNull ?: element.longOrNull ?: element.doubleOrNull ?: element.content
        is JsonArray -> element.map { toKotlin(it) }
        is JsonObject -> element.mapValues { (_, value) -> toKotlin(value) }
    }

    private fun toJSON(value: Any?): JsonElement = when (value) {
        null -> JsonNull
        is JsonElement -> value
        is Boolean -> JsonPrimitive(value)
        is Int -> JsonPrimitive(value)
        is Long -> JsonPrimitive(value)
        is Float -> JsonPrimitive(value)
        is Double -> JsonPrimitive(value)
        is Number -> JsonPrimitive(value.toDouble())
        is String -> JsonPrimitive(value)
        is List<*> -> JsonArray(value.map { toJSON(it) })
        is Map<*, *> -> JsonObject(value.entries.associate { (key, item) -> key.toString() to toJSON(item) })
        else -> JsonPrimitive(value.toString())
    }

    /** Rows as a list of string lists: each cell a string, a number or a boolean as its text. */
    private fun rows(json: String): List<List<String>>? {
        val parsed = parse(json, "rowsJSON") ?: return null
        val outer = parsed as? JsonArray ?: return failNull("rowsJSON is not an array of rows")
        return outer.map { row ->
            val cells = row as? JsonArray ?: return failNull("each row of rowsJSON must be an array")
            cells.map { cell ->
                val primitive = cell as? JsonPrimitive ?: return failNull("a cell of rowsJSON is not a string or number")
                primitive.content
            }
        }
    }

    // MARK: - Version and logging

    @JvmStatic
    fun version(): String = BuildConfig.ACTIONUI_VERSION

    @JvmStatic
    fun log(message: String, level: Int) {
        val logLevel = LoggerLevel.entries.firstOrNull { it.rawValue == level } ?: LoggerLevel.info
        ActionUIModel.logger.log(message, logLevel)
    }

    private var savedLoggers: Pair<ActionUILogger, ActionUILogger>? = null

    /** Sends ActionUI's log to the C logger (nativeLog) when [forward], else back to the loggers it had. */
    @JvmStatic
    fun forwardLog(forward: Boolean) = onMain {
        if (forward) {
            if (savedLoggers == null) {
                savedLoggers = ActionUIModel.logger to ActionUI.defaultLogger
            }
            val native = object : ActionUILogger {
                // The C logger is called on the main thread only (ActionUIC.h): a message logged on
                // another thread is posted there.
                override fun log(message: String, level: LoggerLevel) {
                    if (isMain()) {
                        nativeLog(message, level.rawValue)
                    } else {
                        mainHandler.post { nativeLog(message, level.rawValue) }
                    }
                }
            }
            ActionUIModel.logger = native
            ActionUI.defaultLogger = native
        } else {
            savedLoggers?.let { (model, default) ->
                ActionUIModel.logger = model
                ActionUI.defaultLogger = default
            }
            savedLoggers = null
        }
    }

    // MARK: - Action handlers

    private val forwarding: (String, String, Int, Int, Any?) -> Unit = { actionID, windowUUID, viewID, viewPartID, context ->
        val contextJSON = if (context == null) null else toJSON(context).toString()
        nativeAction(actionID, windowUUID, viewID.toLong(), viewPartID.toLong(), contextJSON)
    }

    @JvmStatic
    fun registerAction(actionID: String): Boolean = later {
        ActionUIModel.registerActionHandler(actionID, forwarding)
        true
    }

    @JvmStatic
    fun unregisterAction(actionID: String): Boolean = later {
        ActionUIModel.unregisterActionHandler(actionID)
        true
    }

    @JvmStatic
    fun setDefaultAction(enabled: Boolean): Boolean = later {
        if (enabled) ActionUIModel.setDefaultActionHandler(forwarding) else ActionUIModel.removeDefaultActionHandler()
        true
    }

    // MARK: - Values

    @JvmStatic
    fun setValueString(windowUUID: String, viewID: Long, viewPartID: Long, value: String): Boolean = later {
        exists(windowUUID, viewID) && run {
            ActionUIModel.setElementValueFromString(windowUUID, viewID.toInt(), viewPartID.toInt(), value)
            true
        }
    }

    @JvmStatic
    fun getValueString(windowUUID: String, viewID: Long, viewPartID: Long): String? = onMain {
        if (!exists(windowUUID, viewID)) null
        else ActionUIModel.getElementValueAsString(windowUUID, viewID.toInt(), viewPartID.toInt())
    }

    @JvmStatic
    fun setValueJSON(windowUUID: String, viewID: Long, viewPartID: Long, json: String): Boolean = later {
        val parsed = parse(json, "valueJSON") ?: return@later false
        exists(windowUUID, viewID) && run {
            when (parsed) {
                is JsonPrimitive -> ActionUIModel.setElementValueFromString(windowUUID, viewID.toInt(), viewPartID.toInt(), parsed.content)
                is JsonNull -> return@later fail("a value cannot be null")
                else -> ActionUIModel.setElementValue(windowUUID, viewID.toInt(), viewPartID.toInt(), toKotlin(parsed)!!)
            }
            true
        }
    }

    @JvmStatic
    fun getValueJSON(windowUUID: String, viewID: Long, viewPartID: Long): String? = onMain {
        if (!exists(windowUUID, viewID)) return@onMain null
        when (val value = ActionUIModel.getElementValue(windowUUID, viewID.toInt(), viewPartID.toInt())) {
            null -> null
            is Boolean, is Number, is String, is List<*>, is Map<*, *> -> toJSON(value).toString()
            // Dates, colors and the like: their text, as getElementValueAsString formats it.
            else -> ActionUIModel.getElementValueAsString(windowUUID, viewID.toInt(), viewPartID.toInt())
                ?.let { JsonPrimitive(it).toString() }
        }
    }

    @JvmStatic
    fun appendText(windowUUID: String, viewID: Long, text: String): Boolean = later {
        exists(windowUUID, viewID) &&
            (ActionUIModel.appendElementText(windowUUID, viewID.toInt(), text) || fail("element $viewID has no text value"))
    }

    // MARK: - Properties and state

    @JvmStatic
    fun setPropertyJSON(windowUUID: String, viewID: Long, name: String, json: String): Boolean = later {
        val parsed = parse(json, "valueJSON") ?: return@later false
        exists(windowUUID, viewID) && run {
            ActionUIModel.setElementProperty(windowUUID, viewID.toInt(), name, parsed)
            true
        }
    }

    @JvmStatic
    fun getPropertyJSON(windowUUID: String, viewID: Long, name: String): String? = onMain {
        if (!exists(windowUUID, viewID)) null
        else ActionUIModel.getElementProperty(windowUUID, viewID.toInt(), name)?.let { toJSON(it).toString() }
    }

    @JvmStatic
    fun setStateJSON(windowUUID: String, viewID: Long, key: String, json: String): Boolean = later {
        val parsed = parse(json, "valueJSON") ?: return@later false
        val value = toKotlin(parsed) ?: return@later fail("a state value cannot be null")
        exists(windowUUID, viewID) && run {
            ActionUIModel.setElementState(windowUUID, viewID.toInt(), key, value)
            true
        }
    }

    @JvmStatic
    fun getStateJSON(windowUUID: String, viewID: Long, key: String): String? = onMain {
        if (!exists(windowUUID, viewID)) null
        else ActionUIModel.getElementState(windowUUID, viewID.toInt(), key)?.let { toJSON(it).toString() }
    }

    @JvmStatic
    fun setStateString(windowUUID: String, viewID: Long, key: String, value: String): Boolean = later {
        exists(windowUUID, viewID) && run {
            ActionUIModel.setElementStateFromString(windowUUID, viewID.toInt(), key, value)
            true
        }
    }

    @JvmStatic
    fun getStateString(windowUUID: String, viewID: Long, key: String): String? = onMain {
        if (!exists(windowUUID, viewID)) null else ActionUIModel.getElementStateAsString(windowUUID, viewID.toInt(), key)
    }

    // MARK: - Rows and selection

    @JvmStatic
    fun setRowsJSON(windowUUID: String, viewID: Long, json: String, append: Boolean): Boolean = later {
        val parsed = rows(json) ?: return@later false
        exists(windowUUID, viewID) && run {
            if (append) ActionUIModel.appendElementRows(windowUUID, viewID.toInt(), parsed)
            else ActionUIModel.setElementRows(windowUUID, viewID.toInt(), parsed)
            true
        }
    }

    @JvmStatic
    fun getRowsJSON(windowUUID: String, viewID: Long): String? = onMain {
        if (!exists(windowUUID, viewID)) null else toJSON(ActionUIModel.getElementRows(windowUUID, viewID.toInt())).toString()
    }

    @JvmStatic
    fun clearRows(windowUUID: String, viewID: Long): Boolean = later {
        exists(windowUUID, viewID) && run {
            ActionUIModel.clearElementRows(windowUUID, viewID.toInt())
            true
        }
    }

    @JvmStatic
    fun columnCount(windowUUID: String, viewID: Long): Long = onMain {
        if (!exists(windowUUID, viewID)) -1L else ActionUIModel.getElementColumnCount(windowUUID, viewID.toInt()).toLong()
    }

    @JvmStatic
    fun selectRowByIndex(windowUUID: String, viewID: Long, index: Long): Boolean = onMain {
        val row = id(index) ?: return@onMain fail("row index $index is out of range")
        exists(windowUUID, viewID) &&
            (ActionUIModel.selectElementRow(windowUUID, viewID.toInt(), row) != null || fail("no row $index"))
    }

    @JvmStatic
    fun selectRowWithContent(windowUUID: String, viewID: Long, text: String, column: Long): Long = onMain {
        if (!exists(windowUUID, viewID)) return@onMain -1L
        val inColumn = if (column < 0) null else id(column)
        ActionUIModel.selectElementRow(windowUUID, viewID.toInt(), text, inColumn)?.toLong() ?: -1L
    }

    @JvmStatic
    fun clearSelection(windowUUID: String, viewID: Long): Boolean = later {
        exists(windowUUID, viewID) && run {
            ActionUIModel.clearElementSelection(windowUUID, viewID.toInt())
            true
        }
    }

    // MARK: - Modals, dialogs and toasts

    @JvmStatic
    fun presentModal(windowUUID: String, json: String, style: Int, onDismissActionID: String?): Boolean = later {
        windowExists(windowUUID) && run {
            val modalStyle = if (style == 1) ModalStyle.FULL_SCREEN_COVER else ModalStyle.SHEET
            ActionUIModel.presentModal(windowUUID, json, modalStyle, onDismissActionID)
            true
        }
    }

    @JvmStatic
    fun dismissModal(windowUUID: String): Boolean = later {
        ActionUIModel.dismissModal(windowUUID)
        true
    }

    private fun buttons(json: String?): List<DialogButton>? {
        if (json == null) return emptyList()
        val parsed = parse(json, "buttonsJSON") ?: return null
        val array = parsed as? JsonArray ?: return failNull("buttonsJSON is not an array")
        return array.mapNotNull { item ->
            val button = item as? JsonObject ?: return@mapNotNull null
            val title = (button["title"] as? JsonPrimitive)?.takeIf { it.isString }?.content ?: return@mapNotNull null
            val role = when ((button["role"] as? JsonPrimitive)?.content) {
                "cancel" -> DialogButtonRole.CANCEL
                "destructive" -> DialogButtonRole.DESTRUCTIVE
                else -> DialogButtonRole.DEFAULT
            }
            val actionID = (button["actionID"] as? JsonPrimitive)?.takeIf { it.isString }?.content
            DialogButton(title, role, actionID)
        }
    }

    @JvmStatic
    fun presentAlert(windowUUID: String, title: String, message: String?, buttonsJSON: String?, confirmation: Boolean): Boolean = later {
        val list = buttons(buttonsJSON) ?: return@later false
        windowExists(windowUUID) && run {
            if (confirmation) {
                if (list.isEmpty()) return@later fail("a confirmation dialog needs buttons")
                ActionUIModel.presentConfirmationDialog(windowUUID, title, message, list)
            } else if (list.isEmpty()) {
                ActionUIModel.presentAlert(windowUUID, title, message)
            } else {
                ActionUIModel.presentAlert(windowUUID, title, message, list)
            }
            true
        }
    }

    @JvmStatic
    fun dismissDialog(windowUUID: String): Boolean = later {
        ActionUIModel.dismissDialog(windowUUID)
        true
    }

    @JvmStatic
    fun presentToast(windowUUID: String, message: String, duration: Double, actionTitle: String?, actionID: String?): Boolean = later {
        windowExists(windowUUID) && run {
            ActionUIModel.presentToast(windowUUID, message, duration, actionTitle, actionID)
            true
        }
    }

    @JvmStatic
    fun dismissToast(windowUUID: String): Boolean = later {
        ActionUIModel.dismissToast(windowUUID)
        true
    }

    // MARK: - Configuration

    @JvmStatic
    fun setConfigurationJSON(json: String): Boolean =
        try {
            ActionUIConfiguration.setJSON(json)
            true
        } catch (e: ConfigurationException) {
            fail("the configuration was not changed: ${e.message}")
        }

    @JvmStatic
    fun configurationJSON(): String = ActionUIConfiguration.current.json

    // MARK: - Main thread

    @JvmStatic
    fun runOnMain(callback: Long, context: Long) {
        mainHandler.post { nativeRunCallback(callback, context) }
    }

    // MARK: - The app (ActionUIApp.h)

    @JvmStatic
    fun presentWindow(windowUUID: String, source: String?, json: String?, title: String?): Boolean = later {
        ActionUIGuestApp.present(windowUUID, source, json, title)
    }

    @JvmStatic
    fun closeWindow(windowUUID: String): Boolean = later {
        ActionUIGuestApp.close(windowUUID)
        true
    }

    @JvmStatic
    fun setResourceFolder(path: String?): Boolean =
        try {
            ActionUIConfiguration.update { it.copy(resourceFolder = path) }
            true
        } catch (e: ConfigurationException) {
            fail("the resource folder was not changed: ${e.message}")
        }

    @JvmStatic
    fun resourceFolder(): String? =
        ActionUIConfiguration.current.resourceFolder
            ?: failNull("the app's resources are its assets, which are not a folder; read a file with actionUIAppReadResource")

    @JvmStatic
    fun dataFolder(): String? =
        ActionUIGuestApp.dataFolder() ?: failNull("the app's data folder is not available before the activity starts")

    @JvmStatic
    fun readResource(name: String): ByteArray? {
        // A name, not a path, as on Apple systems: a lookup stays in the resource folder and the assets.
        if (name.isEmpty() || name.contains('/')) {
            return failNull("'$name' is not a resource name: a file name with its extension, without folders")
        }
        return try {
            ActionUIGuestApp.readResource(name, ActionUIConfiguration.current.resourceFolder)
                ?: failNull("the app's resources are not available before the activity starts")
        } catch (e: java.io.FileNotFoundException) {
            failNull("there is no resource '$name' (looked up in the resource folder, then the app's assets)")
        } catch (e: java.io.IOException) {
            failNull("the resource '$name' could not be read: ${e.message}")
        }
    }

    @JvmStatic
    fun getPreference(key: String): String? = ActionUIGuestApp.getPreference(key)

    @JvmStatic
    fun setPreference(key: String, value: String?): Boolean =
        ActionUIGuestApp.setPreference(key, value) || fail("preferences are not available before the activity starts")

    // MARK: - Into the C library

    @JvmStatic external fun nativeAction(actionID: String, windowUUID: String, viewID: Long, viewPartID: Long, contextJSON: String?)
    @JvmStatic external fun nativeLog(message: String, level: Int)
    @JvmStatic external fun nativeRunCallback(callback: Long, context: Long)
    /** A lifecycle event (ActionUIGuestApp.Event's raw value), to the guest's handler for it. */
    @JvmStatic external fun nativeLifecycle(event: Int)
    /** A window event: 0 will present, 1 will close. */
    @JvmStatic external fun nativeWindowEvent(event: Int, windowUUID: String)
    /** Calls the guest library's start function [symbol]; false (logged) when it is not found. */
    @JvmStatic external fun nativeStartGuest(library: String, symbol: String): Boolean
}
