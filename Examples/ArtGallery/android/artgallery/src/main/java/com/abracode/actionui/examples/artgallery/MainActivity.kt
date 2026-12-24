// Art Gallery - ActionUI example: the app for Android. It shows ArtGallery.json, from ../../shared, and leaves the rest
// to GalleryWindow.kt. The JSON files are packaged as the app's assets by artgallery/build.gradle.kts.

package com.abracode.actionui.examples.artgallery

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.Surface
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Modifier
import androidx.lifecycle.lifecycleScope
import com.abracode.actionui.ActionUI
import com.abracode.actionui.ActionUITheme

class MainActivity : ComponentActivity() {
    private lateinit var gallery: GalleryWindow

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // The name the app gives in its requests, for the list of paintings and for the pictures. Android's own, the same
        // for every app, is refused by the museum, which asks apps to say who they are.
        System.setProperty("http.agent", "ArtGallery/1.0 (ActionUI example)")
        gallery = GalleryWindow(lifecycleScope)
        enableEdgeToEdge()
        setContent {
            ActionUITheme {
                Surface(Modifier.fillMaxSize()) {
                    ActionUI.RenderAsset("ArtGallery.json", Modifier.fillMaxSize(), windowUUID = gallery.uuid)
                }
            }
            // After the first composition, which makes the window: a load that fails at once has a window to show it in.
            LaunchedEffect(Unit) { gallery.load() }
        }
    }

    override fun onStop() {
        super.onStop()
        gallery.stopSlideshow()
    }
}
