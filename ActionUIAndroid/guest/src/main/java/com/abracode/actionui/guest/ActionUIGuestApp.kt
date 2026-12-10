// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

package com.abracode.actionui.guest

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.abracode.actionui.ActionUI
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.LoggerLevel

/**
 * The guest app's state, for [ActionUIGuestActivity] and the C interface (ActionUIGuestNative): the one window the
 * guest presented, the lifecycle events it hears, and the app's preferences and data folder. Main thread only.
 */
object ActionUIGuestApp {
    /** The lifecycle events, numbered as libactionui.so's handler table (actionui_guest_jni.c). */
    enum class Event(val rawValue: Int) {
        WILL_FINISH_LAUNCHING(0),
        DID_FINISH_LAUNCHING(1),
        WILL_BECOME_ACTIVE(2),
        DID_BECOME_ACTIVE(3),
        WILL_RESIGN_ACTIVE(4),
        DID_RESIGN_ACTIVE(5),
        // Numbered for the C table; Android never sends it (ActionUIGuestActivity).
        WILL_TERMINATE(6),
    }

    /**
     * A window the guest presented, its JSON loaded and its model registered at once (ActionUI.loadWindow), so
     * the guest can set its values right after presenting it, as on Apple systems.
     */
    class Window(val uuid: String, val title: String?, internal val loaded: ActionUI.LoadedWindow)

    /** The window shown; null before the guest presents one and after it closes it. */
    var window by mutableStateOf<Window?>(null)
        private set

    private var context: Context? = null

    internal fun attach(context: Context) {
        this.context = context.applicationContext
    }

    internal fun isPresented(windowUUID: String): Boolean = window?.uuid == windowUUID

    /**
     * Shows the guest's window. A phone shows one window: a second one is refused with a warning, as on
     * iPhone (present a sheet instead). Presenting the shown window again replaces its content.
     */
    internal fun present(windowUUID: String, source: String?, json: String?, title: String?): Boolean {
        val shown = window
        if (shown != null && shown.uuid != windowUUID) {
            ActionUIModel.logger.log(
                "actionUIAppLoadAndPresentWindow: this device shows one window; '$windowUUID' is not shown (present a sheet with actionUIPresentModal instead)",
                LoggerLevel.warning)
            return false
        }
        val assets = context?.assets ?: run {
            ActionUIModel.logger.log("actionUIAppLoadAndPresentWindow: called before the activity started", LoggerLevel.error)
            return false
        }
        ActionUIGuestNative.nativeWindowEvent(0, windowUUID)
        // Presenting the shown window again replaces its content and its values.
        shown?.loaded?.close()
        window = Window(windowUUID, title, ActionUI.loadWindow(source, json, assets, windowUUID))
        return true
    }

    internal fun close(windowUUID: String) {
        if (window?.uuid != windowUUID) {
            return
        }
        ActionUIGuestNative.nativeWindowEvent(1, windowUUID)
        window?.loaded?.close()
        window = null
    }

    internal fun send(event: Event) {
        ActionUIGuestNative.nativeLifecycle(event.rawValue)
    }

    // MARK: - Preferences and the data folder

    // The app's default preferences file (the one PreferenceManager names), so the app's own Kotlin code shares
    // them, as UserDefaults.standard is shared on Apple systems.
    private fun preferences() =
        context?.let { it.getSharedPreferences("${it.packageName}_preferences", Context.MODE_PRIVATE) }

    /** A string preference; a value of another type (an Int, a set) reads as its text. */
    internal fun getPreference(key: String): String? {
        val value = preferences()?.all?.get(key) ?: return null
        return value as? String ?: (if (value is Set<*>) null else value.toString())
    }

    internal fun setPreference(key: String, value: String?): Boolean {
        val preferences = preferences() ?: return false
        val editor = preferences.edit()
        if (value == null) editor.remove(key) else editor.putString(key, value)
        editor.apply()
        return true
    }

    internal fun dataFolder(): String? = context?.filesDir?.absolutePath

    // MARK: - Resource files

    /**
     * The bytes of the resource file [name]: the one in [folder] (the resource folder the app set, if any) when it
     * has a file of that name, else the one in the app's assets/ folder. Null before the activity starts.
     * Throws [java.io.FileNotFoundException] when neither has it, another [java.io.IOException] when it cannot be read.
     */
    internal fun readResource(name: String, folder: String?): ByteArray? {
        if (folder != null) {
            val file = java.io.File(folder, name)
            if (file.isFile) {
                // There but not readable (no permission): not "no such resource".
                return try {
                    file.readBytes()
                } catch (e: java.io.FileNotFoundException) {
                    throw java.io.IOException(e.message, e)
                }
            }
        }
        val assets = context?.assets ?: return null
        return assets.open(name).use { it.readBytes() }
    }
}
