package com.abracode.actionui.Views

import androidx.compose.foundation.layout.Spacer as LayoutSpacer
import androidx.compose.runtime.Composable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.fillOfferedOrIdeal
import com.abracode.actionui.Common.spacerMinLength

/**
 * Renders flexible empty space that pushes sibling elements apart.
 *
 * Mirror of the Apple `Spacer` element (`ActionUI/Views/Spacer.swift`), which
 * wraps `SwiftUI.Spacer()`. SwiftUI's spacer expands to consume all available
 * space along its stack's main axis by default. Compose's
 * [androidx.compose.foundation.layout.Spacer] has no intrinsic flex - it only
 * fills space when given `Modifier.weight(...)`, which is a `RowScope` /
 * `ColumnScope` member and therefore can only be applied **by the parent
 * container**.
 *
 * Consequently the flex is wired in [VStack] / [HStack] (Common/StackLayout.kt): a
 * Spacer child is flexible along the stack, at least its `minLength` long (8 when not
 * given, as SwiftUI's), and it is placed after the other children, which share the
 * stack first (SwiftUI gives a Spacer the lowest layout priority); a stack given no
 * spacing puts none next to it. This builder just renders the space with whatever
 * modifier it receives. In a ZStack holding only Spacers it fills what it is offered both
 * ways ([LocalSpacerFillsZStack]); outside a stack otherwise it takes no room here.
 *
 * Sample JSON: `{ "type": "Spacer" }`
 */
object Spacer : ActionUIViewConstruction {
    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        // Innermost, so the Spacer's own frame sizes it first (measured on macOS: framed 40 by 40 it keeps
        // that size, framed maxWidth 50 it is 50 wide); offered no limit it is its minLength long (in a
        // vertical ScrollView 8 tall).
        val fills = LocalSpacerFillsZStack.current
        LayoutSpacer(modifier = if (fills) modifier.fillOfferedOrIdeal(spacerMinLength(element).dp) else modifier)
    }
}

/**
 * True inside a ZStack whose layers are all Spacers (Views/ZStack.kt): its Spacers fill it both ways, as
 * SwiftUI's do (measured on iOS and macOS: spacer-in-zstack-fills, zstack-spacer-decorated). A ZStack
 * holding another view sets it false: its Spacers take no room there.
 */
internal val LocalSpacerFillsZStack = staticCompositionLocalOf { false }
