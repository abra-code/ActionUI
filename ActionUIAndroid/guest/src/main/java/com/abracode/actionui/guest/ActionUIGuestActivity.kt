// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

package com.abracode.actionui.guest

import android.content.pm.PackageManager
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.Surface
import androidx.compose.ui.Modifier
import com.abracode.actionui.ActionUI
import com.abracode.actionui.ActionUITheme
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.LoggerLevel

/**
 * The shell for app logic in C or Rust (a guest): an Activity that loads the guest's shared library, calls its
 * start function once, and shows the window the guest presents. The guest uses ActionUI's C interface
 * (ActionUIC.h, ActionUIApp.h) from libactionui.so, the same names as on the other platforms.
 *
 * The app names its guest in the activity's manifest entry:
 * ```
 * <activity android:name="com.abracode.actionui.guest.ActionUIGuestActivity" android:exported="true"
 *     android:theme="@style/Theme.ActionUI" ...>
 *     <meta-data android:name="com.abracode.actionui.guest.library" android:value="shopping_list" />
 *     <meta-data android:name="com.abracode.actionui.guest.start" android:value="shopping_list_start" />
 * </activity>
 * ```
 * `Theme.ActionUI` (from ActionUI's library) gives the window the system's light or dark mode, as the content has.
 * The library is loaded with System.loadLibrary (lib<name>.so in the app's native libraries); the start function,
 * `void name(void)`, defaults to `guest_start`. It is called on the main thread, before the content is set:
 * it registers handlers and presents its window, then returns.
 *
 * The guest hears the lifecycle as on Apple systems: finishing launching once per process, and becoming and
 * resigning active as the activity resumes and pauses. It is never told it terminates: Android ends a process
 * without telling it, and an activity that finishes leaves the process (and the guest) running for the next
 * launch. So a guest saves its state when it resigns active, as on iOS.
 * Subclass it to change the theme or what happens around the content.
 */
open class ActionUIGuestActivity : ComponentActivity() {
    private companion object {
        const val LIBRARY_KEY = "com.abracode.actionui.guest.library"
        const val START_KEY = "com.abracode.actionui.guest.start"
        const val DEFAULT_START = "guest_start"
        // Once per process: an activity made again (a rotation, a return from the background) finds the guest
        // running with its handlers and its window.
        var started = false
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // The status and navigation bars over the content, their icons light or dark with the system's mode.
        enableEdgeToEdge()
        ActionUIGuestApp.attach(this)
        if (!started) {
            started = true
            startGuest()
        }
        setContent {
            ActionUITheme {
                Surface(modifier = Modifier.fillMaxSize()) {
                    ActionUIGuestApp.window?.let { ActionUI.RenderLoaded(it.loaded) }
                }
            }
        }
    }

    private fun startGuest() {
        // libactionui.so first: its JNI_OnLoad finds the bridge class with this app's class loader, and the
        // guest's library needs its symbols. Loaded even with no guest, since the lifecycle events call into it.
        System.loadLibrary("actionui")
        val info = packageManager.getActivityInfo(componentName, PackageManager.GET_META_DATA)
        val library = info.metaData?.getString(LIBRARY_KEY)
        if (library.isNullOrEmpty()) {
            ActionUIModel.logger.log("ActionUIGuestActivity: no '$LIBRARY_KEY' meta-data names the guest's library", LoggerLevel.error)
            return
        }
        val start = info.metaData?.getString(START_KEY)?.takeIf { it.isNotEmpty() } ?: DEFAULT_START
        System.loadLibrary(library)
        // Both launch events after the start function, which registers the handlers that hear them (as the
        // SwiftUI App shell calls the start function from the App's init, before launching finishes).
        if (ActionUIGuestNative.nativeStartGuest(library, start)) {
            ActionUIGuestApp.send(ActionUIGuestApp.Event.WILL_FINISH_LAUNCHING)
            ActionUIGuestApp.send(ActionUIGuestApp.Event.DID_FINISH_LAUNCHING)
        }
    }

    override fun onResume() {
        super.onResume()
        ActionUIGuestApp.send(ActionUIGuestApp.Event.WILL_BECOME_ACTIVE)
        ActionUIGuestApp.send(ActionUIGuestApp.Event.DID_BECOME_ACTIVE)
    }

    override fun onPause() {
        ActionUIGuestApp.send(ActionUIGuestApp.Event.WILL_RESIGN_ACTIVE)
        ActionUIGuestApp.send(ActionUIGuestApp.Event.DID_RESIGN_ACTIVE)
        super.onPause()
    }

}
