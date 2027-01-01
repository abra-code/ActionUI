package com.abracode.actionui.Views

import android.annotation.SuppressLint
import android.graphics.Bitmap
import android.content.ActivityNotFoundException
import android.content.Intent
import android.webkit.URLUtil
import android.webkit.WebResourceRequest
import android.webkit.WebChromeClient
import android.webkit.WebViewClient
import android.webkit.WebView as AndroidWebView
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.viewinterop.AndroidView
import com.abracode.actionui.Helpers.ActionDispatch
import com.abracode.actionui.Helpers.rememberActionDispatch
import com.abracode.actionui.Common.ActionUICapability
import com.abracode.actionui.Common.JSONContentOrigin
import com.abracode.actionui.Common.LocalJSONContentOrigin
import com.abracode.actionui.Helpers.WebViewTrust
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUIValueType
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.ActionUIWebViewDownload
import com.abracode.actionui.Common.ActionUIWebViewDownloads
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LocalWindowModel
import com.abracode.actionui.Common.LoggerLevel
import com.abracode.actionui.Common.ViewModel
import com.abracode.actionui.Helpers.booleanProperty
import com.abracode.actionui.Helpers.readRegularFileText
import com.abracode.actionui.Helpers.stringProperty
import java.io.InputStream
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import com.abracode.actionui.Helpers.LocalActionUIInputEnabled
import androidx.compose.foundation.layout.Box

/**
 * Embedded web content. Mirror of the Apple `WebView` element
 * (`ActionUI/Views/WebView.swift`, SwiftUI `WebKit.WebView` / `WebPage`),
 * rendered as the real native [android.webkit.WebView] through Compose's
 * [AndroidView] interop - the renderer's first classic-View element, chosen
 * over any wrapper dependency because the platform WebView *is* the native
 * web element on Android.
 *
 * Sample JSON:
 * ```
 * {
 *   "type": "WebView",
 *   "id": 1,                                  // Positive id for the value/state bridge
 *   "properties": {
 *     "url": "https://www.swift.org",         // Optional: initial URL; wins over html
 *     "html": "<h1>Hello</h1>",               // Optional: inline HTML when url is absent
 *     "baseURL": "https://example.com",       // Optional: base for relative links in html
 *     "customUserAgent": "MyApp/1.0",         // Optional: user agent override
 *     "magnificationGestures": true,          // Optional: pinch-to-zoom; default true
 *     "userScripts": [                        // Optional: JS injected on each page load
 *       { "injectionTime": "documentStart",   //   "documentStart" | "documentEnd"
 *         "source": "window.myFlag = true;" } //   or "filePath" / "resourceName" (assets)
 *     ],
 *     "valueChangeActionID": "onURLChange",   // Optional: fired when the page URL changes
 *     "navigationActionID": "onNavigation",   // Optional: fired when loading starts/finishes
 *     "frame": { "height": 320 }              // A self-scrolling element: bound its height
 *   }
 * }
 * ```
 *
 * **Observable contract** (Apple's, key for key). `value` is the current page
 * URL; the host writes a URL string to navigate, or one of the commands
 * `#goBack` / `#goForward` / `#reload` / `#stop`. `states`: `title` (set after
 * the first load completes), `isLoading`, `estimatedProgress` (0.0..1.0),
 * `canGoBack`, `canGoForward`. Command strings never linger as the value - it
 * is reset to the current URL after the command runs, like the Apple side.
 *
 * **User scripts.** `source` (inline JS) / `filePath` (from the JSON's folder when relative) /
 * `resourceName` (an asset name - the Android analog of Apple's main-bundle
 * lookup). Divergences, both inherent to the platform `WebView`:
 * `documentStart` is approximated by `evaluateJavascript` from
 * `WebViewClient.onPageStarted` - early in a remote load, but a fast inline
 * `html` page can finish parsing first (true pre-parse injection needs
 * androidx.webkit's `addDocumentStartJavaScript`, a dependency this element
 * deliberately avoids); and scripts run in the main frame only, so
 * `forMainFrameOnly: false` is accepted but cannot widen the scope.
 *
 * **Apple-only toggles** - accepted and silently ignored (documented here, the
 * `imageScale` precedent): `backForwardNavigationGestures` (Android navigates
 * back via the system back affordance, not an in-view swipe), `linkPreviews`
 * (no long-press preview), `limitsNavigationsToAppBoundDomains` and
 * `upgradeKnownHostsToHTTPS` (WebKit policies with no WebView equivalent).
 *
 * **Sizing.** Like every self-scrolling element here
 * ([[android-bounded-height-scroll]]), it needs a bounded height (an explicit
 * `frame`) when hosted in an unbounded scroll column.
 *
 * **Downloads.** A file the page asks to save (a link with a download attribute, a
 * reply sent as an attachment or of a type the view cannot show) is not fetched:
 * the platform `WebView` fetches none, and neither does this element. The host's
 * [ActionUIModel.webViewDownloadHandler] is told of it, with the address, a safe
 * file name, the type, the user agent, the window and element, and whether the
 * content is trusted; the host fetches the file or does nothing. With no handler
 * there is only a warning in the log. Unlike the other platforms the handler gives no path and hears
 * nothing of how a download ended.
 *
 * JavaScript is enabled, matching WebKit's default on the Apple side. Remote
 * URLs need the `INTERNET` permission (already required by `LoadableView`).
 */
object WebView : ActionUIViewConstruction {
    override val valueType = ActionUIValueType.STRING

    override fun initialValue(element: ActionUIElement): Any? =
        element.properties?.stringProperty("url") ?: ""

    override fun initialStates(element: ActionUIElement): Map<String, Any> = mapOf(
        "isLoading" to false,
        "estimatedProgress" to 0.0,
        "canGoBack" to false,
        "canGoForward" to false,
    )

    @SuppressLint("SetJavaScriptEnabled")
    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        val props = element.properties
        val logger = LocalActionUILogger.current
        val windowModel = LocalWindowModel.current
        val viewModel = windowModel?.viewModels?.get(element.id)
        val windowUUID = windowModel?.windowUUID.orEmpty()
        val dispatch = rememberActionDispatch()
        val config = remember(props) { resolveWebViewConfig(props, logger) }

        // The classic-View handle, for the host-command effect below.
        var webView by remember { mutableStateOf<AndroidWebView?>(null) }
        // The last URL this element reported into the model itself, so a host
        // write can be told apart from our own report-back (Apple's
        // lastTrackedURL). Starts as the seeded value: the initial load is done
        // by the factory, not the command bridge.
        val lastTrackedURL = remember { mutableStateOf((viewModel?.value as? String).orEmpty()) }

        // A hidden web view must not stay an input surface, for the same reason the
        // VideoPlayer does not: the platform WebView handles its OWN touch inside the
        // interop node, where no Compose modifier reaches it, so an invisible page would
        // go on scrolling under the finger and following links - eating gestures meant
        // for whatever is behind it. Render the reserved box only, the stance ListView /
        // ScrollView / the Lazy containers already take when hidden.
        if (!LocalActionUIInputEnabled.current) {
            Box(modifier = modifier)
            return
        }

        // Where this WebView's content came from. The view is made again for content of another
        // origin (a LoadableView loading other content), so its user scripts and navigation rule
        // are always those of the content it shows.
        val origin = LocalJSONContentOrigin.current
        val lessTrusted = origin.trust != JSONContentOrigin.Trust.TRUSTED
        val readsScript = { path: String ->
            ActionUIModel.allows(ActionUICapability.WebViewScriptFile(path), origin).also { allowed ->
                if (!allowed) logger.log("WebView userScript: not reading $path: the trust policy refuses it", LoggerLevel.warning)
            }
        }
        key(origin) { AndroidView(
            modifier = modifier,
            factory = { context ->
                AndroidWebView(context).apply {
                    settings.javaScriptEnabled = true
                    config.customUserAgent?.let { settings.userAgentString = it }
                    settings.setSupportZoom(config.magnificationGestures)
                    settings.builtInZoomControls = config.magnificationGestures
                    settings.displayZoomControls = false
                    if (lessTrusted) {
                        // Its page reads no local files, whatever it links to. Trusted content
                        // keeps Android's default (off, the app's own assets and resources aside).
                        settings.allowFileAccess = false
                    }
                    // No page reads content providers (content:, as other apps share their data)
                    // through a link, a frame or a redirect; Android allows that by default. It is
                    // on only while the view shows a content: address that trusted content gave
                    // itself (below, and LOAD_URL), and off again once the page goes elsewhere
                    // (endContentAccess). #goBack and #goForward do not turn it on again: the
                    // history also holds the addresses a page went to by itself. The host sets
                    // the address as the value to show it again.
                    settings.allowContentAccess = false

                    // A file the page asks to save. This WebView fetches none; the host is told
                    // and fetches it or not (ActionUIWebViewDownloadHandler).
                    setDownloadListener { url, userAgent, contentDisposition, mimeType, contentLength ->
                        val address = ActionUIWebViewDownloads.reportedAddress(url)
                        val type = mimeType?.takeIf { it.isNotEmpty() }
                        // guessFileName makes the extension fit the type. A type that only says
                        // "some bytes" must not turn "report.pdf" into "report.pdf.bin".
                        val typeForName = type?.takeUnless { it.equals("application/octet-stream", ignoreCase = true) }
                        ActionUIWebViewDownloads.report(
                            ActionUIWebViewDownload(
                                address = address,
                                suggestedFilename = ActionUIWebViewDownloads.safeFilename(
                                    URLUtil.guessFileName(address, contentDisposition, typeForName)
                                ),
                                mimeType = type,
                                // 0 also stands for a length the server did not announce.
                                expectedLength = contentLength.takeIf { it > 0 },
                                userAgent = userAgent?.takeIf { it.isNotEmpty() },
                                windowUUID = windowUUID,
                                viewID = element.id,
                                origin = origin,
                            ),
                            logger,
                        )
                    }

                    // Content the trust policy does not let run its user scripts runs none
                    // (asked once per view). Script sources resolve once per view instance
                    // (assets need the Context); failures warn and drop the script, like the
                    // Apple bundle lookup.
                    val runsScripts = config.userScripts.isEmpty() ||
                        ActionUIModel.allows(ActionUICapability.WebViewUserScripts, origin).also { allowed ->
                            if (!allowed) logger.log("WebView not running its ${config.userScripts.size} user script(s): the trust policy refuses them", LoggerLevel.warning)
                        }
                    val userScripts = if (runsScripts) config.userScripts else emptyList()
                    val startScripts = userScripts
                        .filter { it.injectionTime == WebViewInjectionTime.DOCUMENT_START }
                        .mapNotNull { resolveScriptSource(it, context.assets::open, logger, readsScript) }
                    val endScripts = userScripts
                        .filter { it.injectionTime == WebViewInjectionTime.DOCUMENT_END }
                        .mapNotNull { resolveScriptSource(it, context.assets::open, logger, readsScript) }

                    webViewClient = object : WebViewClient() {
                        // Less-trusted content's page goes only where the trust policy allows
                        // (WebViewTrust.navigation); trusted content's goes anywhere, as before.
                        override fun shouldOverrideUrlLoading(view: AndroidWebView, request: WebResourceRequest): Boolean {
                            val url = request.url.toString()
                            if (!lessTrusted) {
                                // Before the page loads: a content: page's link to the web.
                                if (request.isForMainFrame) endContentAccess(view, url, origin)
                                return false
                            }
                            return when (WebViewTrust.navigation(url, request.isForMainFrame, origin, logger)) {
                                WebViewTrust.Navigation.LOAD -> false
                                WebViewTrust.Navigation.REFUSE -> true
                                WebViewTrust.Navigation.OPEN -> {
                                    try {
                                        view.context.startActivity(Intent(Intent.ACTION_VIEW, request.url))
                                    } catch (e: ActivityNotFoundException) {
                                        logger.log("No activity found to open URL '$url'", LoggerLevel.warning)
                                    } catch (e: RuntimeException) {
                                        logger.log("Could not open URL '$url': ${e.javaClass.simpleName}", LoggerLevel.warning)
                                    }
                                    true
                                }
                            }
                        }

                        override fun onPageStarted(view: AndroidWebView, url: String?, favicon: Bitmap?) {
                            // The ways to a page that shouldOverrideUrlLoading is not asked about
                            // (a form's POST, the page's own history.back()).
                            endContentAccess(view, url, origin)
                            viewModel?.states?.set("isLoading", true)
                            startScripts.forEach { view.evaluateJavascript(it, null) }
                            fireNavigationAction(config, element, dispatch)
                        }

                        override fun onPageFinished(view: AndroidWebView, url: String?) {
                            viewModel?.states?.let { states ->
                                states["isLoading"] = false
                                states["canGoBack"] = view.canGoBack()
                                states["canGoForward"] = view.canGoForward()
                                view.title?.let { states["title"] = it }
                            }
                            endScripts.forEach { view.evaluateJavascript(it, null) }
                            fireNavigationAction(config, element, dispatch)
                            reportURL(url, view, viewModel, lastTrackedURL, config, element, dispatch)
                        }

                        override fun doUpdateVisitedHistory(view: AndroidWebView, url: String?, isReload: Boolean) {
                            viewModel?.states?.let { states ->
                                states["canGoBack"] = view.canGoBack()
                                states["canGoForward"] = view.canGoForward()
                            }
                            reportURL(url, view, viewModel, lastTrackedURL, config, element, dispatch)
                        }
                    }

                    webChromeClient = object : WebChromeClient() {
                        override fun onProgressChanged(view: AndroidWebView, newProgress: Int) {
                            viewModel?.states?.set("estimatedProgress", newProgress / 100.0)
                        }

                        override fun onReceivedTitle(view: AndroidWebView, title: String?) {
                            title?.let { viewModel?.states?.set("title", it) }
                        }
                    }

                    // Initial content: the seeded value (the `url` property, or a
                    // URL persisted across a JSON swap) wins over inline html,
                    // Apple's precedence. Neither -> the page stays blank.
                    val startURL = (viewModel?.value as? String)?.takeIf { it.isNotEmpty() } ?: config.url
                    // An address or html the trust policy refuses shows the "Blocked" page.
                    when {
                        !startURL.isNullOrEmpty() ->
                            if (WebViewTrust.showsAddress(startURL, origin, logger)) {
                                settings.allowContentAccess = WebViewTrust.readsContentProviders(startURL, origin)
                                loadUrl(startURL)
                            } else {
                                loadDataWithBaseURL(null, WebViewTrust.blockedPage(startURL), "text/html", "utf-8", null)
                            }
                        config.html != null ->
                            if (WebViewTrust.showsHTML(origin, logger)) {
                                loadDataWithBaseURL(
                                    WebViewTrust.base(config.baseURL, origin, logger), config.html, "text/html", "utf-8", null
                                )
                            } else {
                                loadDataWithBaseURL(null, WebViewTrust.blockedPage("inline html"), "text/html", "utf-8", null)
                            }
                    }
                }.also { webView = it }
            },
            onRelease = {
                if (webView === it) webView = null
                it.destroy()
            },
        ) }

        // Host-command bridge: a value written through setElementValue lands
        // here. Skips our own report-backs (value == lastTrackedURL).
        val command = viewModel?.value as? String
        LaunchedEffect(command) {
            val view = webView ?: return@LaunchedEffect
            if (viewModel == null || command.isNullOrEmpty() || command == lastTrackedURL.value) {
                return@LaunchedEffect
            }
            when (parseWebViewCommand(command)) {
                WebViewCommand.GO_BACK ->
                    if (view.canGoBack()) {
                        endContentAccessForHistory(view, -1, origin)
                        view.goBack()
                    } else {
                        logger.log("WebView goBack: no back item available", LoggerLevel.warning)
                        resetValueToCurrentURL(view, viewModel, lastTrackedURL)
                    }

                WebViewCommand.GO_FORWARD ->
                    if (view.canGoForward()) {
                        endContentAccessForHistory(view, 1, origin)
                        view.goForward()
                    } else {
                        logger.log("WebView goForward: no forward item available", LoggerLevel.warning)
                        resetValueToCurrentURL(view, viewModel, lastTrackedURL)
                    }

                WebViewCommand.RELOAD -> {
                    view.reload()
                    resetValueToCurrentURL(view, viewModel, lastTrackedURL)
                }

                WebViewCommand.STOP -> {
                    view.stopLoading()
                    resetValueToCurrentURL(view, viewModel, lastTrackedURL)
                }

                WebViewCommand.LOAD_URL ->
                    if (!WebViewTrust.showsAddress(command, origin, logger)) {
                        // The value goes back to what is shown, so the refused address is not tried again.
                        view.loadDataWithBaseURL(null, WebViewTrust.blockedPage(command), "text/html", "utf-8", null)
                        resetValueToCurrentURL(view, viewModel, lastTrackedURL)
                    } else if (URLUtil.isValidUrl(command)) {
                        // The value is reported back by doUpdateVisitedHistory
                        // when the navigation lands.
                        view.settings.allowContentAccess = WebViewTrust.readsContentProviders(command, origin)
                        view.loadUrl(command)
                    } else {
                        logger.log(
                            "WebView: unrecognized command or invalid URL '$command'; ignoring",
                            LoggerLevel.warning
                        )
                        resetValueToCurrentURL(view, viewModel, lastTrackedURL)
                    }
            }
        }
    }

    /**
     * Ends the access to content providers when the page goes from a content: address to [url], any
     * other. It never starts it: a page's own way to a content: address gives no access.
     */
    private fun endContentAccess(view: AndroidWebView, url: String?, origin: JSONContentOrigin) {
        if (!WebViewTrust.readsContentProviders(url.orEmpty(), origin)) view.settings.allowContentAccess = false
    }

    /**
     * Ends the access to content providers before the host goes to the history entry [step] from the
     * current one, unless that entry is a content: address too.
     */
    private fun endContentAccessForHistory(view: AndroidWebView, step: Int, origin: JSONContentOrigin) {
        val history = view.copyBackForwardList()
        val index = history.currentIndex + step
        val url = if (index in 0 until history.size) history.getItemAtIndex(index).url else null
        endContentAccess(view, url, origin)
    }

    /** Pushes a navigated-to URL into the model and fires `valueChangeActionID`. */
    private fun reportURL(
        url: String?,
        view: AndroidWebView,
        viewModel: ViewModel?,
        lastTrackedURL: MutableState<String>,
        config: WebViewConfig,
        element: ActionUIElement,
        dispatch: ActionDispatch,
    ) {
        val urlString = url ?: view.url ?: ""
        if (urlString == lastTrackedURL.value) return
        lastTrackedURL.value = urlString
        viewModel?.value = urlString
        if (config.valueChangeActionID != null && urlString.isNotEmpty()) {
            dispatch.fire(config.valueChangeActionID, viewID = element.id, viewPartID = 0)
        }
    }

    /** Resets the model value to the page URL so commands don't linger as the value. */
    private fun resetValueToCurrentURL(
        view: AndroidWebView,
        viewModel: ViewModel,
        lastTrackedURL: MutableState<String>,
    ) {
        val urlString = view.url ?: ""
        lastTrackedURL.value = urlString
        viewModel.value = urlString
    }

    private fun fireNavigationAction(config: WebViewConfig, element: ActionUIElement, dispatch: ActionDispatch) {
        if (config.navigationActionID != null) {
            dispatch.fire(config.navigationActionID, viewID = element.id, viewPartID = 0)
        }
    }
}

// ---------------------------------------------------------------------------
// Pure configuration / command parsing (internal so unit tests can reach them;
// nothing below touches android.webkit, so the tests stay plain JVM).
// ---------------------------------------------------------------------------

/** When a user script is injected relative to the page load. */
internal enum class WebViewInjectionTime { DOCUMENT_START, DOCUMENT_END }

/** One validated `userScripts` entry; exactly one source field is non-null. */
internal data class WebViewUserScript(
    val injectionTime: WebViewInjectionTime,
    val source: String? = null,
    val filePath: String? = null,
    val resourceName: String? = null,
)

/** The element's validated properties, resolved once per `properties` change. */
internal data class WebViewConfig(
    val url: String? = null,
    val html: String? = null,
    val baseURL: String? = null,
    val customUserAgent: String? = null,
    val magnificationGestures: Boolean = true,
    val navigationActionID: String? = null,
    val valueChangeActionID: String? = null,
    val userScripts: List<WebViewUserScript> = emptyList(),
)

/** The host-command vocabulary written to `value`; anything else is a URL. */
internal enum class WebViewCommand { GO_BACK, GO_FORWARD, RELOAD, STOP, LOAD_URL }

internal fun parseWebViewCommand(raw: String): WebViewCommand = when (raw) {
    "#goBack" -> WebViewCommand.GO_BACK
    "#goForward" -> WebViewCommand.GO_FORWARD
    "#reload" -> WebViewCommand.RELOAD
    "#stop" -> WebViewCommand.STOP
    else -> WebViewCommand.LOAD_URL
}

/**
 * Validates the WebView properties, warn-and-skip with Apple's messages
 * (`WebView.swift` `validateProperties`). The Apple-only toggles are not read
 * at all (silently ignored - see the header).
 */
internal fun resolveWebViewConfig(props: JsonObject?, logger: ActionUILogger?): WebViewConfig {
    if (props == null) return WebViewConfig()

    fun string(key: String): String? {
        val raw = props[key] ?: return null
        if ((raw as? JsonPrimitive)?.isString != true) {
            logger?.log("WebView $key must be a String; ignoring", LoggerLevel.warning)
            return null
        }
        return raw.content
    }

    val magnification = props["magnificationGestures"]?.let { raw ->
        val value = (raw as? JsonPrimitive)?.let { props.booleanProperty("magnificationGestures") }
        if (value == null) {
            logger?.log("WebView magnificationGestures must be a Bool; ignoring", LoggerLevel.warning)
        }
        value
    } ?: true

    return WebViewConfig(
        url = string("url"),
        html = string("html"),
        baseURL = string("baseURL"),
        customUserAgent = string("customUserAgent"),
        magnificationGestures = magnification,
        navigationActionID = string("navigationActionID"),
        valueChangeActionID = string("valueChangeActionID"),
        userScripts = parseUserScripts(props["userScripts"], logger),
    )
}

/**
 * Parses the `userScripts` array: each entry needs one of `source` /
 * `filePath` / `resourceName` (else skipped with a warning); an invalid
 * `injectionTime` warns and defaults to `documentEnd`, the Apple validator's
 * behavior.
 */
internal fun parseUserScripts(raw: JsonElement?, logger: ActionUILogger?): List<WebViewUserScript> {
    if (raw == null) return emptyList()
    val array = raw as? JsonArray
    if (array == null) {
        logger?.log("WebView userScripts must be an array of dictionaries; ignoring", LoggerLevel.warning)
        return emptyList()
    }
    return array.mapIndexedNotNull { i, entry ->
        val script = entry as? JsonObject
        if (script == null) {
            logger?.log("WebView userScripts[$i] must be a dictionary; skipping", LoggerLevel.warning)
            return@mapIndexedNotNull null
        }
        val source = script.stringProperty("source")
        val filePath = script.stringProperty("filePath")
        val resourceName = script.stringProperty("resourceName")
        if (source == null && filePath == null && resourceName == null) {
            logger?.log(
                "WebView userScripts[$i] missing 'source', 'filePath', or 'resourceName'; skipping",
                LoggerLevel.warning
            )
            return@mapIndexedNotNull null
        }
        val time = when (val name = script.stringProperty("injectionTime")) {
            "documentStart" -> WebViewInjectionTime.DOCUMENT_START
            "documentEnd", null -> WebViewInjectionTime.DOCUMENT_END
            else -> {
                logger?.log(
                    "WebView userScripts[$i] injectionTime '$name' invalid; defaulting to 'documentEnd'",
                    LoggerLevel.warning
                )
                WebViewInjectionTime.DOCUMENT_END
            }
        }
        WebViewUserScript(time, source, filePath, resourceName)
    }
}

/**
 * Resolves a script descriptor to its JS text: inline `source` wins, then
 * `filePath` (absolute path), then `resourceName` opened through [openAsset]
 * (the Android analog of Apple's main-bundle lookup; tried as given, then with
 * `.js` appended). Read failures warn and drop the script; so does a `filePath`
 * [readsFile] refuses (it logs).
 */
internal fun resolveScriptSource(
    script: WebViewUserScript,
    openAsset: (String) -> InputStream,
    logger: ActionUILogger?,
    readsFile: (String) -> Boolean,
): String? {
    script.source?.let { return it }

    script.filePath?.let { path ->
        // The trust policy first (less-trusted content reads only the app's resource folders).
        if (!readsFile(path)) return null
        return try {
            // Only a regular file: a device or a named pipe would block the reading thread.
            readRegularFileText(path)
        } catch (e: Exception) {
            logger?.log(
                "WebView userScript: failed to read file at '$path': ${e.message}",
                LoggerLevel.warning
            )
            null
        }
    }

    script.resourceName?.let { name ->
        val candidates = if (name.lowercase().endsWith(".js")) listOf(name) else listOf(name, "$name.js")
        for (candidate in candidates) {
            try {
                return openAsset(candidate).bufferedReader().use { it.readText() }
            } catch (_: Exception) {
                // Try the next candidate; warn below if none resolve.
            }
        }
        logger?.log("WebView userScript: asset '$name' not found", LoggerLevel.warning)
        return null
    }

    return null
}
