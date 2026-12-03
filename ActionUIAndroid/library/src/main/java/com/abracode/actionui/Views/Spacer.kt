package com.abracode.actionui.Views

import androidx.compose.foundation.layout.Spacer as LayoutSpacer
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIViewConstruction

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
 * modifier it receives. Outside a stack it takes no room here; what SwiftUI does there is not
 * measured yet (the Linux renderer expands it both ways).
 *
 * Sample JSON: `{ "type": "Spacer" }`
 */
object Spacer : ActionUIViewConstruction {
    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        LayoutSpacer(modifier = modifier)
    }
}
