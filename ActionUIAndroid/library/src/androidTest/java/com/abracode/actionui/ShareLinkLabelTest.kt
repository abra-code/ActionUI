package com.abracode.actionui

import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Views.SHARE_LINK_TITLE
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A ShareLink is a button titled "Share" and an ellipsis, after the share icon, as SwiftUI shows it on
 * iOS and the Linux renderer shows it (Views/ShareLink.kt).
 */
@RunWith(AndroidJUnit4::class)
class ShareLinkLabelTest {
    @get:Rule
    val rule = createComposeRule()

    @Test
    fun aShareLinkIsAButtonTitledShare() {
        rule.setContent {
            ActionUI.Render("""{"type": "ShareLink", "id": 1, "properties": {"item": "https://example.com"}}""",
                            windowUUID = "share-link-label")
        }
        rule.waitForIdle()
        rule.onNode(hasClickAction() and hasText(SHARE_LINK_TITLE)).assertExists()
    }
}
