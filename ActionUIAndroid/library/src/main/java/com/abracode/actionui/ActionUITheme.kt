package com.abracode.actionui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable

/**
 * Material's standard colors in the system's light or dark mode, changing when the system's mode changes, as an
 * app on Apple systems follows the system's appearance. Put an app's ActionUI content in it:
 * ```
 * setContent { ActionUITheme { Surface(Modifier.fillMaxSize()) { ActionUI.RenderLoaded(loaded) } } }
 * ```
 * The window behind the content follows the mode too when the app's manifest uses the `Theme.ActionUI`
 * style, and the status bar's icons when the activity calls `enableEdgeToEdge()`.
 */
@Composable
fun ActionUITheme(content: @Composable () -> Unit) {
    MaterialTheme(colorScheme = if (isSystemInDarkTheme()) darkColorScheme() else lightColorScheme(), content = content)
}
