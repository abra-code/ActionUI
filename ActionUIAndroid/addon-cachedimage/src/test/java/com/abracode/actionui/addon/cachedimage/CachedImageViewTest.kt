package com.abracode.actionui.addon.cachedimage

import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUIRegistry
import com.abracode.actionui.Common.ActionUIValueType
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Plain-JVM tests for the `CachedImage` element: registration (the ContentProvider lifecycle does not run in
 * unit tests, so `register()` is called directly, as `map-osm`'s test does) and the pure property resolver.
 */
class CachedImageViewTest {

    private fun props(json: String): JsonObject = Json.parseToJsonElement(json).jsonObject

    @Test fun registrationBindsCachedImageType() {
        CachedImageView.register()
        assertSame(CachedImageView, ActionUIRegistry.lookup("CachedImage"))
        assertEquals(ActionUIValueType.STRING, CachedImageView.valueType)
    }

    @Test fun initialValueSeedsFromUrlProperty() {
        val element = ActionUIElement(
            id = 1, type = "CachedImage",
            properties = props("""{ "url": "https://example.com/a.png" }"""),
        )
        assertEquals("https://example.com/a.png", CachedImageView.initialValue(element))
    }

    @Test fun initialValueIsNullWithoutUrl() {
        val element = ActionUIElement(id = 1, type = "CachedImage", properties = props("""{ "contentMode": "fit" }"""))
        assertNull(CachedImageView.initialValue(element))
    }

    @Test fun resolvesAllProperties() {
        val config = resolveCachedImageConfig(
            props(
                """
                {
                  "url": "https://example.com/photo.jpg",
                  "intrinsicSize": { "width": 1024, "height": 768 },
                  "contentMode": "fit",
                  "maxPixelWidth": 840,
                  "cornerRadius": 12
                }
                """.trimIndent(),
            ),
            logger = null,
        )
        assertEquals("https://example.com/photo.jpg", config.url)
        assertEquals(1024f, config.intrinsicSize?.width)
        assertEquals(768f, config.intrinsicSize?.height)
        assertFalse(config.contentModeFill)      // "fit"
        assertEquals(840f, config.maxPixelWidth)
        assertEquals(12f, config.cornerRadius)
    }

    @Test fun defaultsWhenPropertiesOmitted() {
        val config = resolveCachedImageConfig(props("""{ "url": "x" }"""), logger = null)
        assertNull(config.intrinsicSize)
        assertTrue(config.contentModeFill)       // default fill
        assertNull(config.maxPixelWidth)
        assertEquals(0f, config.cornerRadius)
    }

    @Test fun invalidContentModeFallsBackToFill() {
        val config = resolveCachedImageConfig(props("""{ "contentMode": "bogus" }"""), logger = null)
        assertTrue(config.contentModeFill)
    }

    @Test fun intrinsicSizeRejectsNonPositiveOrMalformed() {
        assertNull(resolveCachedImageConfig(props("""{ "intrinsicSize": { "width": 0, "height": 10 } }"""), null).intrinsicSize)
        assertNull(resolveCachedImageConfig(props("""{ "intrinsicSize": { "width": 10 } }"""), null).intrinsicSize)
        assertNull(resolveCachedImageConfig(props("""{ "intrinsicSize": "nope" }"""), null).intrinsicSize)
    }

    @Test fun rejectsWronglyTypedScalars() {
        // A non-string url and a string maxPixelWidth are ignored (warn-and-skip), not coerced.
        val config = resolveCachedImageConfig(props("""{ "url": 42, "maxPixelWidth": "wide" }"""), null)
        assertNull(config.url)
        assertNull(config.maxPixelWidth)
    }

    @Test
    fun `less-trusted content shows web, data and readable file addresses only`() {
        val remote = com.abracode.actionui.Common.JSONContentOrigin(
            com.abracode.actionui.Common.JSONContentOrigin.Source.Remote("https://example.com/v.json"),
            com.abracode.actionui.Common.JSONContentOrigin.Trust.LESS_TRUSTED, 3)
        val host = com.abracode.actionui.Common.JSONContentOrigin.HOST
        val logger = com.abracode.actionui.Common.ConsoleLogger()
        org.junit.Assert.assertTrue(shows("https://example.com/a.png", remote, logger))
        org.junit.Assert.assertTrue(shows("data:image/png;base64,AAAA", remote, logger))
        org.junit.Assert.assertFalse(shows("file:///sdcard/DCIM/photo.jpg", remote, logger))
        org.junit.Assert.assertFalse(shows("content://media/external/images/1", remote, logger))
        org.junit.Assert.assertTrue(shows("file:///sdcard/DCIM/photo.jpg", host, logger))
        org.junit.Assert.assertTrue(shows("content://media/external/images/1", host, logger))
    }

    @Test
    fun aContentAddressIsShownOnlyWhenTheHostWroteIt() {
        val remote = com.abracode.actionui.Common.JSONContentOrigin(
            com.abracode.actionui.Common.JSONContentOrigin.Source.Remote("https://example.com/ui.json"),
            com.abracode.actionui.Common.JSONContentOrigin.Trust.LESS_TRUSTED, 3)
        val host = com.abracode.actionui.Common.JSONContentOrigin.HOST
        val logger = com.abracode.actionui.Common.ConsoleLogger()
        val picked = "content://media/external/images/1"
        org.junit.Assert.assertFalse("the JSON's own url", shows(picked, host, logger, isFromJSON = true))
        org.junit.Assert.assertFalse(shows("CONTENT://media/external/images/1", host, logger, isFromJSON = true))
        org.junit.Assert.assertTrue("the host's write", shows(picked, host, logger, isFromJSON = false))
        org.junit.Assert.assertFalse("less-trusted content, as before", shows(picked, remote, logger, isFromJSON = false))
        // The other addresses do not depend on who named them.
        org.junit.Assert.assertTrue(shows("https://example.com/a.png", host, logger, isFromJSON = true))
        org.junit.Assert.assertTrue(shows("file:///sdcard/DCIM/photo.jpg", host, logger, isFromJSON = true))
        org.junit.Assert.assertTrue(shows("data:image/png;base64,AAAA", remote, logger, isFromJSON = true))
    }

    /** The view model that elements with id 1 share: the one of the last of [elements]. */
    private fun sharedModel(vararg elements: ActionUIElement): com.abracode.actionui.Common.ViewModel {
        CachedImageView.register()
        val window = com.abracode.actionui.Common.WindowModel("w", com.abracode.actionui.Common.ConsoleLogger())
        window.loadDescription(ActionUIElement(id = 9, type = "VStack", children = elements.toList()))
        return window.viewModels.getValue(1)
    }

    private fun image(url: String) =
        ActionUIElement(id = 1, type = "CachedImage", properties = props("""{ "url": "$url" }"""))

    @Test
    fun onlyAValueTheJSONDidNotGiveIsTheHosts() {
        val web = "https://example.com/a.png"
        val picked = "content://media/external/images/1"
        val model = sharedModel(image(web))
        assertTrue("no value", comesFromJSON(null, web, model))
        assertTrue("the seeded value", comesFromJSON(model.value as String, web, model))
        model.value = picked
        assertFalse("the host's write", comesFromJSON(model.value as String, web, model))
    }

    @Test
    fun aValueSeededByAnotherElementWithTheSameIdIsTheJSONs() {
        val web = "https://example.com/a.png"
        val picked = "content://media/external/images/1"
        val shared = sharedModel(image(web), image(picked))
        assertEquals("the second element's url", picked, shared.value)
        assertTrue(comesFromJSON(shared.value as String, web, shared))

        val text = sharedModel(image(web), ActionUIElement(id = 1, type = "Text", properties = props("""{ "text": "$picked" }""")))
        assertEquals("the Text's text", picked, text.value)
        assertTrue(comesFromJSON(text.value as String, web, text))
    }
}
