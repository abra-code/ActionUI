package com.abracode.actionui

import android.content.Intent
import android.net.Uri
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.abracode.actionui.Views.linkIntent
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The intent a Link and a WebView's link that leaves the view open an address with: a view intent
 * with the browsable category.
 */
@RunWith(AndroidJUnit4::class)
class LinkIntentTest {
    @Test
    fun aLinkIsAViewIntentWithTheBrowsableCategory() {
        val uri = Uri.parse("https://example.com/page?x=1")
        val intent = linkIntent(uri)
        assertEquals(Intent.ACTION_VIEW, intent.action)
        assertEquals(uri, intent.data)
        assertEquals(setOf(Intent.CATEGORY_BROWSABLE), intent.categories)
    }
}
