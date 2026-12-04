package com.abracode.actionui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text as M3Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import java.io.IOException
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIImageRegistry
import com.abracode.actionui.Common.ActionUIJson
import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUIRegistry
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.ConsoleLogger
import com.abracode.actionui.Common.JSONContentOrigin
import com.abracode.actionui.Common.LocalJSONContentOrigin
import com.abracode.actionui.Common.resolvedOrigin
import com.abracode.actionui.Common.uriHandlerFor
import com.abracode.actionui.Common.LocalActionUIImageRegistry
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LocalWindowModel
import com.abracode.actionui.Common.LoggerLevel
import com.abracode.actionui.Common.ActionUIConfiguration
import com.abracode.actionui.Helpers.BuildViewWithModifiers
import com.abracode.actionui.Helpers.RootPlacement
import com.abracode.actionui.Helpers.rootSafeAreaModifier
import com.abracode.actionui.Helpers.DescriptionLoad
import com.abracode.actionui.Helpers.ElementModalsHost
import com.abracode.actionui.Helpers.LoadableSource
import com.abracode.actionui.Helpers.ProvideTextStyleEnvironment
import com.abracode.actionui.Helpers.ToolbarHost
import com.abracode.actionui.Helpers.WindowDialogHost
import com.abracode.actionui.Helpers.WindowModalHost
import com.abracode.actionui.Helpers.WindowToastHost
import com.abracode.actionui.Helpers.classifyLoadableSource
import com.abracode.actionui.Helpers.decodeDescription
import com.abracode.actionui.Helpers.hasRootToolbarChrome
import com.abracode.actionui.Helpers.loadLocalDescription
import com.abracode.actionui.Helpers.loadRemoteDescription
import com.abracode.actionui.Helpers.remoteOrigin
import com.abracode.actionui.Helpers.numberProperty
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject

object ActionUI {

    // The shared JSON decoder (Foundation-leniency parity; see ActionUIJson).
    private val json: Json = ActionUIJson

    /**
     * Default logger used when callers don't supply one: warnings and errors in a
     * release build of the library, every level in a debug build
     * ([ConsoleLogger.defaultMaxLevel]). Swap globally for tests by assigning a
     * different [ActionUILogger]; per-call overrides are preferred for non-default
     * behavior.
     */
    var defaultLogger: ActionUILogger = ConsoleLogger(ConsoleLogger.defaultMaxLevel)

    /**
     * Default image registry used when callers don't pass `images` - the asset
     * counterpart of [defaultLogger], for hosts with many render call sites.
     * `null` (the default) means asset-named images (`assetName` /
     * `assetImage` / `imageName`) warn-and-skip. See
     * [com.abracode.actionui.Common.ActionUIImageRegistry].
     */
    var defaultImageRegistry: ActionUIImageRegistry? = null

    /**
     * Renders [jsonString] for the window identified by [windowUUID].
     *
     * A [com.abracode.actionui.Common.WindowModel] is built once per window's ActionUI JSON
     * (remembered, keyed by [windowUUID] + [jsonString]) and registered with
     * [ActionUIModel] for the lifetime of this composition, so host code can read
     * and write control values via `ActionUIModel.getElementValue(...)` /
     * `setElementValue(...)`. The model is exposed to the element tree through
     * [LocalWindowModel] so value-bearing controls bind to their
     * [com.abracode.actionui.Common.ViewModel].
     *
     * [windowUUID] defaults to the empty string: Android is single-window today,
     * and the value/state API uses the same default, so a single rendered
     * window needs no explicit id.
     *
     * Text that does not parse or decode shows "Failed to load view: ..." and is
     * logged as an error, as [RenderSource] does; it no longer throws during
     * composition, which stopped the app.
     */
    @Composable
    fun Render(
        jsonString: String,
        modifier: Modifier = Modifier,
        logger: ActionUILogger = defaultLogger,
        windowUUID: String = "",
        images: ActionUIImageRegistry? = defaultImageRegistry,
    ) {
        // Decoded once per text (the shared loader catches parse and decode
        // failures), and the window model keyed on the text too: a decoded element
        // is a fresh instance, not a stable remember key.
        // The configuration is fixed before anything reads its limits (ActionUIConfiguration).
        ActionUIConfiguration.fix()
        val loaded = remember(jsonString, logger) { decodeDescription(jsonString, json, logger) }
        when (loaded) {
            is DescriptionLoad.Loaded ->
                RenderWindow(loaded.element, windowKey = jsonString, modifier, logger, windowUUID, images)
            is DescriptionLoad.Failed -> SourceError("Failed to load view: ${loaded.message}", modifier)
            // decodeDescription answers only Loaded or Failed.
            else -> SourceError("Failed to load view", modifier)
        }
    }

    /**
     * Renders the JSON file at [assetPath] in the app's assets, as [Render] does.
     * A missing or unreadable asset shows "Failed to load view: ..." and is logged
     * as an error instead of throwing during composition.
     */
    @Composable
    fun RenderAsset(
        assetPath: String,
        modifier: Modifier = Modifier,
        logger: ActionUILogger = defaultLogger,
        windowUUID: String = "",
        images: ActionUIImageRegistry? = defaultImageRegistry,
    ) {
        val assets = LocalContext.current.assets
        val jsonString = remember(assetPath) {
            try {
                assets.open(assetPath).bufferedReader().use { it.readText() }
            } catch (e: IOException) {
                logger.log("ActionUI.RenderAsset: cannot read asset '$assetPath': ${e.message}", LoggerLevel.error)
                null
            }
        }
        if (jsonString == null) {
            SourceError("Failed to load view: Resource '$assetPath' not found", modifier)
            return
        }
        Render(jsonString, modifier, logger, windowUUID, images)
    }

    /**
     * Loads a JSON UI description from a `url` / `filePath` / bundle `name` [source]
     * and renders it as this window's **root** - the Android counterpart of Apple's
     * scene-level `LoadableWindowGroup` (`ActionUI/Scenes/LoadableWindowGroup.swift`)
     * and the `isContentView == true` branch of `FileLoadableView` /
     * `RemoteLoadableView`.
     *
     * Unlike the embedded [com.abracode.actionui.Views.LoadableView] element (which
     * *merges* its loaded tree into the current window as a sub-view), this builds a
     * **fresh** [com.abracode.actionui.Common.WindowModel] whose root *is* the loaded
     * element ([ActionUIModel.loadDescription]) - true root replacement, so the
     * loaded JSON owns the window and the value/state API addresses it directly.
     *
     * The source is classified by Apple's heuristics ([classifyLoadableSource]): a
     * `url` ([LoadableSource.Remote]) loads **asynchronously** off the main thread
     * (a [CircularProgressIndicator] shows while in flight, an error message on
     * failure; requires the `INTERNET` permission); a bundle `name` or `filePath`
     * loads synchronously. The read + decode is shared with the embedded element via
     * [DescriptionLoad].
     *
     * Like every window root here, [RenderWindow] attaches the window-level modal /
     * dialog chrome (the Android counterpart of Apple's `WindowModalView`) and the
     * element-level modal host.
     */
    @Composable
    fun RenderSource(
        source: String,
        modifier: Modifier = Modifier,
        logger: ActionUILogger = defaultLogger,
        windowUUID: String = "",
        images: ActionUIImageRegistry? = defaultImageRegistry,
    ) {
        // The configuration is fixed before anything reads its limits or trusted origins.
        ActionUIConfiguration.fix()
        val assets = LocalContext.current.assets
        val classified = remember(source) { classifyLoadableSource(source) }
        // The window's own ActionUI JSON is classified as a LoadableView's is: an asset, a file
        // in the resource folder or JSON from a trusted origin is trusted; a file elsewhere or
        // another remote address is not. A remote one is classified once loaded, by the address
        // it finally came from (remoteOrigin).
        val origin = remember(classified) { resolvedOrigin(classified, null, null) }

        // Remote loads async (spinner -> root/error); local loads synchronously.
        // `null` is the in-flight state. Nothing is registered until a Loaded result
        // is handed to RenderWindow (which owns the fresh window model).
        val loaded: DescriptionLoad? = if (classified is LoadableSource.Remote) {
            produceState<DescriptionLoad?>(null, classified) {
                value = null
                val fetched = loadRemoteDescription(classified, json, logger)
                value = if (fetched is DescriptionLoad.Loaded) {
                    fetched.copy(origin = remoteOrigin(classified, fetched.finalURL, null, null))
                } else fetched
            }.value
        } else {
            remember(classified) { loadLocalDescription(classified, assets, json, logger) }
        }

        when (loaded) {
            null -> Box(
                modifier.fillMaxWidth().padding(16.dp),
                contentAlignment = Alignment.Center,
            ) { CircularProgressIndicator() }

            is DescriptionLoad.Loaded ->
                RenderWindow(loaded.element, windowKey = loaded.element, modifier, logger, windowUUID, images, loaded.origin ?: origin)

            is DescriptionLoad.Failed -> SourceError("Failed to load view: ${loaded.message}", modifier)
            is DescriptionLoad.NoSource -> SourceError("No valid source provided", modifier)
            is DescriptionLoad.Deferred -> M3Text(
                loaded.message,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = modifier.padding(16.dp),
            )
        }
    }

    /**
     * Builds + registers a window model for [element] and renders its root. The
     * model is built once per [windowKey] (the caller supplies a stable key - the
     * source text for [Render], the loaded element instance for [RenderSource] -
     * since [element] itself may be a fresh instance each recomposition).
     * Registration in [ActionUIModel.loadDescription] makes the model resolvable
     * synchronously (before effects run); the [DisposableEffect] tears it down when
     * the window leaves the composition. The `expected` guard means a swap of the window's JSON
     * that already re-registered a new model under the same id is not evicted by the
     * old window's disposal.
     */
    @Composable
    private fun RenderWindow(
        element: ActionUIElement,
        windowKey: Any?,
        modifier: Modifier,
        logger: ActionUILogger,
        windowUUID: String,
        images: ActionUIImageRegistry?,
        origin: JSONContentOrigin? = null,
    ) {
        val windowModel = remember(windowUUID, windowKey) {
            ActionUIModel.loadDescription(element, windowUUID, logger, origin)
        }
        DisposableEffect(windowModel) {
            onDispose { ActionUIModel.unregisterWindow(windowUUID, expected = windowModel) }
        }

        val builder = ActionUIRegistry.lookup(element.type) ?: return
        val shownOrigin = origin ?: JSONContentOrigin.HOST
        // Links in Markdown text open through LocalUriHandler, which asks the trust policy for
        // a less-trusted window JSON.
        val inheritedLinks = LocalUriHandler.current
        val links = remember(inheritedLinks, shownOrigin, logger) { uriHandlerFor(shownOrigin, inheritedLinks, logger) }
        CompositionLocalProvider(
            LocalActionUILogger provides logger,
            LocalWindowModel provides windowModel,
            LocalActionUIImageRegistry provides images,
            LocalJSONContentOrigin provides shownOrigin,
            LocalUriHandler provides links,
        ) {
            RenderRoot(element, builder, modifier, logger)
            // Window-level overlays (the Android counterpart of Apple wrapping a
            // content-view root in WindowModalView). All render nothing until
            // presented: a dialog (alert / confirmationDialog), a host-presented
            // modal (presentModal), or an element-level `sheet` / `fullScreenCover`
            // subview whose carrier's visible state flips true.
            // The dialogs, modals and toasts the host presents are the host's own content, also
            // over a less-trusted window JSON (as on Apple); the JSON's own sheets ask.
            CompositionLocalProvider(LocalJSONContentOrigin provides JSONContentOrigin.HOST, LocalUriHandler provides inheritedLinks) {
                WindowDialogHost(windowModel)
                WindowModalHost(windowModel)
                WindowToastHost(windowModel)
            }
            ElementModalsHost(element)
        }
    }

    @Composable
    private fun SourceError(message: String, modifier: Modifier) {
        M3Text(message, color = MaterialTheme.colorScheme.error, modifier = modifier.padding(16.dp))
    }

    /**
     * Renders the JSON's root [element]. When the root declares a `toolbar` or
     * a `navigationTitle` (see [hasRootToolbarChrome]) it is wrapped in a
     * [ToolbarHost] - a `Scaffold` + `TopAppBar` / `BottomAppBar` - so a top-level
     * `VStack` / `List` / etc. carries the native navigation chrome the same way a
     * `NavigationStack` screen does (Android Porting Notes 29/32). A
     * `NavigationStack` root is excluded (it owns a host per navigation screen).
     *
     * The root `Scaffold` self-bounds like every viewport element here
     * ([[android-bounded-height-scroll]]): an explicit `frame.height` bounds it,
     * else [DEFAULT_ROOT_SCREEN_EXTENT] keeps a scrolling host from leaving it
     * unbounded. The element's common properties decorate the body (as on a
     * navigation screen), so `frame.height` also flows to the content; the modifier
     * here only supplies the Scaffold's finite height.
     */
    @Composable
    private fun RenderRoot(
        element: ActionUIElement,
        builder: ActionUIViewConstruction,
        modifier: Modifier,
        logger: ActionUILogger,
    ) {
        if (!hasRootToolbarChrome(element)) {
            // A chrome-less root has no Scaffold to inset the system bars, and Android
            // is edge-to-edge, so by default inset the root by the safe area - matching
            // SwiftUI, which insets the root content automatically (rootSafeAreaModifier
            // is a no-op when the root manages its own insets via ignoresSafeArea /
            // safeAreaInset).
            // Offered the window's room and centered in it, as SwiftUI places a window's content.
            RootPlacement(element, modifier.then(rootSafeAreaModifier(element))) {
                ProvideTextStyleEnvironment(element.properties, logger) {
                    builder.BuildViewWithModifiers(element, Modifier)
                }
            }
            return
        }

        val frameHeight = (element.properties?.get("frame") as? JsonObject)
            ?.numberProperty("height")?.toFloat()?.dp
        val hostModifier = modifier.height(frameHeight ?: DEFAULT_ROOT_SCREEN_EXTENT)

        ToolbarHost(element, logger, modifier = hostModifier) { inner ->
            Box(Modifier.padding(inner)) {
                ProvideTextStyleEnvironment(element.properties, logger) {
                    builder.BuildViewWithModifiers(element, Modifier)
                }
            }
        }
    }

    /** Scaffold height for a root toolbar screen with no explicit `frame.height`. */
    private val DEFAULT_ROOT_SCREEN_EXTENT: Dp = 560.dp
}
