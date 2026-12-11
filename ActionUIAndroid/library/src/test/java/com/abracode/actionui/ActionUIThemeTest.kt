package com.abracode.actionui

import androidx.compose.material3.surfaceColorAtElevation
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Unit tests for [ActionUINeutralLightColors] and [ActionUINeutralDarkColors]. */
class ActionUIThemeTest {

    @Test
    fun `tonal elevation leaves a light surface white`() {
        // A popover (3 dp) or the color picker's dialog (6 dp) stays white, as on iOS, not gray.
        assertEquals(Color.White, ActionUINeutralLightColors.surfaceColorAtElevation(3.dp))
        assertEquals(Color.White, ActionUINeutralLightColors.surfaceColorAtElevation(6.dp))
    }

    @Test
    fun `tonal elevation lifts a dark surface to an untinted gray`() {
        val raised = ActionUINeutralDarkColors.surfaceColorAtElevation(3.dp)
        assertTrue("a raised surface stands out from the black background", raised.red > 0.05f)
        assertEquals(raised.red, raised.green, 0.001f)
        assertEquals(raised.red, raised.blue, 0.001f)
    }
}
