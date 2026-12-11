package com.abracode.actionui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color

/**
 * Neutral colors in the system's light or dark mode, changing when the system's mode changes, as an app on Apple
 * systems follows the system's appearance. Put an app's ActionUI content in it:
 * ```
 * setContent { ActionUITheme { Surface(Modifier.fillMaxSize()) { ActionUI.RenderLoaded(loaded) } } }
 * ```
 * The backgrounds are white in light mode and black in dark mode, as on iOS, and the surfaces, outlines and
 * selection are grays with no tint ([ActionUINeutralLightColors], [ActionUINeutralDarkColors]). Material's
 * standard scheme tints them all purple (a light background of #FEF7FF). The accent (primary) is SwiftUI's
 * system blue, as on iOS; error stays Material's red, and the tertiary container (the time picker's selected
 * AM or PM) is gray like the selection. The window behind the content has the same
 * background when the app's manifest uses the `Theme.ActionUI` style, and the status bar's icons follow the mode
 * when the activity calls `enableEdgeToEdge()`.
 */
@Composable
fun ActionUITheme(content: @Composable () -> Unit) {
    MaterialTheme(colorScheme = if (isSystemInDarkTheme()) ActionUINeutralDarkColors else ActionUINeutralLightColors, content = content)
}

// Material's tones of a gray with no hue (the tone is the color's lightness, 0 black to 100 white).
private val Gray10 = Color(0xFF1B1B1B)
private val Gray12 = Color(0xFF1F1F1F)
private val Gray17 = Color(0xFF2A2A2A)
private val Gray20 = Color(0xFF303030)
private val Gray22 = Color(0xFF353535)
private val Gray24 = Color(0xFF393939)
private val Gray30 = Color(0xFF474747)
private val Gray40 = Color(0xFF5E5E5E)
private val Gray50 = Color(0xFF777777)
private val Gray60 = Color(0xFF919191)
private val Gray80 = Color(0xFFC6C6C6)
private val Gray87 = Color(0xFFDADADA)
private val Gray90 = Color(0xFFE2E2E2)
private val Gray92 = Color(0xFFE8E8E8)
private val Gray94 = Color(0xFFEEEEEE)
private val Gray95 = Color(0xFFF1F1F1)
private val Gray96 = Color(0xFFF3F3F3)

// SwiftUI's system blue, light and dark (the "blue" of ColorHelper's SwiftUI hues), and Material's tones of
// its hue for the accent's containers.
private val BlueLight = Color(0xFF0088FF)
private val BlueDark = Color(0xFF0091FF)
private val Blue10 = Color(0xFF001B3D)
private val Blue30 = Color(0xFF004786)
private val Blue80 = Color(0xFFA9C7FF)
private val Blue90 = Color(0xFFD6E3FF)

/**
 * [ActionUITheme]'s light colors: Material's standard light scheme with its tinted neutral roles replaced by grays,
 * at the tones Material gives each role, a white background, and SwiftUI's blue as the accent. `surfaceTint` is white,
 * not the primary color: Material lays it over `surface` at 5-15% for a Surface with tonal elevation (a popover, the
 * color picker's dialog), which leaves white unchanged here and lifts black to a dark gray in dark mode, as iOS lightens
 * its raised surfaces. A transparent tint would be black at that alpha: gray popovers in light mode, black in dark.
 */
val ActionUINeutralLightColors: ColorScheme = lightColorScheme(
    primary = BlueLight,
    onPrimary = Color.White,
    primaryContainer = Blue90,
    onPrimaryContainer = Blue10,
    inversePrimary = Blue80,
    background = Color.White,
    onBackground = Gray10,
    surface = Color.White,
    onSurface = Gray10,
    surfaceVariant = Gray90,
    onSurfaceVariant = Gray30,
    surfaceTint = Color.White,
    inverseSurface = Gray20,
    inverseOnSurface = Gray95,
    outline = Gray50,
    outlineVariant = Gray80,
    surfaceBright = Color.White,
    surfaceDim = Gray87,
    surfaceContainerLowest = Color.White,
    surfaceContainerLow = Gray96,
    surfaceContainer = Gray94,
    surfaceContainerHigh = Gray92,
    surfaceContainerHighest = Gray90,
    secondary = Gray40,
    onSecondary = Color.White,
    secondaryContainer = Gray90,
    onSecondaryContainer = Gray10,
    tertiaryContainer = Gray90,
    onTertiaryContainer = Gray10,
)

/** [ActionUITheme]'s dark colors: as [ActionUINeutralLightColors], with a black background and SwiftUI's dark-mode blue. */
val ActionUINeutralDarkColors: ColorScheme = darkColorScheme(
    primary = BlueDark,
    onPrimary = Color.White,
    primaryContainer = Blue30,
    onPrimaryContainer = Blue90,
    inversePrimary = BlueLight,
    background = Color.Black,
    onBackground = Gray90,
    surface = Color.Black,
    onSurface = Gray90,
    surfaceVariant = Gray30,
    onSurfaceVariant = Gray80,
    surfaceTint = Color.White,
    inverseSurface = Gray90,
    inverseOnSurface = Gray20,
    outline = Gray60,
    outlineVariant = Gray30,
    surfaceBright = Gray24,
    surfaceDim = Color.Black,
    surfaceContainerLowest = Color.Black,
    surfaceContainerLow = Gray10,
    surfaceContainer = Gray12,
    surfaceContainerHigh = Gray17,
    surfaceContainerHighest = Gray22,
    secondary = Gray80,
    onSecondary = Gray20,
    secondaryContainer = Gray30,
    onSecondaryContainer = Gray90,
    tertiaryContainer = Gray30,
    onTertiaryContainer = Gray90,
)
