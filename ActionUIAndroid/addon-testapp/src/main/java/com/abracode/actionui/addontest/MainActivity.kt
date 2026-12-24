package com.abracode.actionui.addontest

import android.os.Bundle
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.abracode.actionui.ActionUI
import com.abracode.actionui.ActionUITheme
import com.abracode.actionui.Common.ActionUIModel
import java.io.File

/**
 * ActionUI Add-On Test App - the Android counterpart of Apple's `ActionUIAddOnTestApp`. A minimal selector +
 * detail app (using the core [ActionUI.RenderAsset] entry point) that renders the bundled add-on example
 * JSON files in `assets/`. Its whole reason to exist is to keep the core `:demoApp` free of any add-on /
 * AsyncImageCache dependency; add-on elements self-register via their ContentProviders once this app links them.
 *
 * Host action handlers for the CachedImage, Diff and Chat examples are registered here (the same split the core demo uses
 * for its own elements).
 */
class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        registerCachedImageHandlers()
        registerDiffHandlers()
        registerChatHandlers()
        HostSurfaceDemoClient.install()
        HostSurfaceCDemo.install()
        HostSurfaceRustDemo.install()
        enableEdgeToEdge()
        setContent { AddOnTestApp() }
    }

    /**
     * CachedImage.json (id 80): the String value bridge. "cachedimage.read" reads the current image URL;
     * "cachedimage.swap" cycles through DISTINCT seed URLs so every tap visibly swaps - writing the same URL
     * twice is a no-op (the wrapped view keys its load on the URL, SwiftUI parity; the ViewModel value is a
     * structural-equality mutableState, so an identical write triggers no recomposition).
     */
    private fun registerCachedImageHandlers() {
        ActionUIModel.registerActionHandler("cachedimage.read") { _, windowUUID, _, _, _ ->
            val url = ActionUIModel.getElementValueAsString(windowUUID = windowUUID, viewID = 80)
            Toast.makeText(this, "CachedImage URL: $url", Toast.LENGTH_SHORT).show()
        }
        ActionUIModel.registerActionHandler("cachedimage.swap") { _, windowUUID, _, _, _ ->
            val current = ActionUIModel.getElementValueAsString(windowUUID = windowUUID, viewID = 80)
            val seeds = listOf("swapped", "mountains", "forest", "harbor")
            val next = seeds[(seeds.indexOfFirst { current?.contains("/seed/$it/") == true } + 1) % seeds.size]
            ActionUIModel.setElementValueFromString(
                windowUUID = windowUUID, viewID = 80,
                value = "https://picsum.photos/seed/$next/1024/768",
            )
        }
    }

    /**
     * Diff.json: properties set at run time. "diff.text" and "diff.context" change the diff of two texts (id 80).
     * "diff.files" writes two files and names them in the other diff (id 81); each further tap adds a line to the
     * new file and sets the same path again, which reads the file again.
     */
    private fun registerDiffHandlers() {
        ActionUIModel.registerActionHandler("diff.text") { _, windowUUID, _, _, _ ->
            val current = ActionUIModel.getElementProperty(windowUUID, 80, "newText") as? String ?: ""
            val next = if ("Welcome back" in current) {
                current.replace("Welcome back", "Good morning")
            } else {
                current.replace("Good morning", "Welcome back")
            }
            ActionUIModel.setElementProperty(windowUUID, 80, "newText", next)
        }
        ActionUIModel.registerActionHandler("diff.context") { _, windowUUID, _, _, _ ->
            val current = (ActionUIModel.getElementProperty(windowUUID, 80, "contextLines") as? Number)?.toInt()
            ActionUIModel.setElementProperty(windowUUID, 80, "contextLines", if (current == 0) 2 else 0)
        }
        ActionUIModel.registerActionHandler("diff.files") { _, windowUUID, _, _, _ ->
            val oldFile = File(filesDir, "diff-old.txt")
            val newFile = File(filesDir, "diff-new.txt")
            if (ActionUIModel.getElementProperty(windowUUID, 81, "oldFile") == oldFile.path) {
                newFile.appendText("another line\n")
            } else {
                oldFile.writeText("milk\nbread\n")
                newFile.writeText("milk\nrye bread\n")
                ActionUIModel.setElementProperty(windowUUID, 81, "oldFile", oldFile.path)
            }
            ActionUIModel.setElementProperty(windowUUID, 81, "newFile", newFile.path)
        }
    }

    /**
     * ChatAgent.json and ChatPeople.json: a chat is inert until the host says which transport it has. These two are built
     * in and play a script.
     */
    private fun registerChatHandlers() {
        fun setsTransport(actionID: String, protocol: String, settings: Map<String, String>) {
            ActionUIModel.registerActionHandler(actionID) { _, windowUUID, viewID, _, _ ->
                ActionUIModel.setElementState(windowUUID, viewID, "config", mapOf("protocol" to protocol, "transport" to settings))
            }
        }
        setsTransport("chat.agent.appear", "local", mapOf("reply" to "agentic"))
        setsTransport("chat.people.appear", "local-p2p", mapOf("scenario" to "group"))
        ActionUIModel.registerActionHandler("chat.approval") { _, _, _, _, _ ->
            Toast.makeText(this, "The agent asks for permission", Toast.LENGTH_SHORT).show()
        }
        ActionUIModel.registerActionHandler("chat.attach") { _, _, _, _, _ ->
            Toast.makeText(this, "A real app shows a file picker here", Toast.LENGTH_SHORT).show()
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun AddOnTestApp() {
    ActionUITheme {
        Surface(modifier = Modifier.fillMaxSize()) {
            val context = LocalContext.current
            val jsonNames = remember {
                (context.assets.list("") ?: emptyArray())
                    .filter { it.endsWith(".json", ignoreCase = true) }
                    .sorted()
            }
            var selected by remember { mutableStateOf<String?>(null) }

            when (val current = selected) {
                null -> Scaffold(topBar = { TopAppBar(title = { Text("ActionUI Add-On Test") }) }) { pad ->
                    if (jsonNames.isEmpty()) {
                        Text("No add-on JSON files in assets.", modifier = Modifier.padding(pad).padding(16.dp))
                    } else {
                        LazyColumn(modifier = Modifier.padding(pad).fillMaxSize()) {
                            items(jsonNames) { name ->
                                ListItem(
                                    headlineContent = { Text(name.removeSuffix(".json")) },
                                    modifier = Modifier.clickable { selected = name },
                                )
                                HorizontalDivider()
                            }
                        }
                    }
                }

                else -> {
                    BackHandler { selected = null }
                    Scaffold(
                        topBar = {
                            TopAppBar(
                                title = { Text(current.removeSuffix(".json")) },
                                navigationIcon = {
                                    IconButton(onClick = { selected = null }) {
                                        Text("<", style = MaterialTheme.typography.headlineSmall)
                                    }
                                },
                            )
                        },
                    ) { pad ->
                        // The shell scrolls tall content. A chat scrolls itself, and stays above the keyboard.
                        val room = Modifier.padding(pad).consumeWindowInsets(pad).imePadding().fillMaxSize()
                        Column(
                            modifier = if (current.startsWith("Chat")) room else room.verticalScroll(rememberScrollState()),
                        ) {
                            ActionUI.RenderAsset(assetPath = current, modifier = Modifier.fillMaxWidth())
                        }
                    }
                }
            }
        }
    }
}
