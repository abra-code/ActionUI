package com.abracode.actionui.Common

import com.abracode.actionui.Helpers.DescriptionLoad
import com.abracode.actionui.Helpers.collectModalCarriers
import com.abracode.actionui.Helpers.decodeDescription
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * The elements in an AdaptiveView's layouts, through the public model API: the same id in two layouts is one
 * element. What the host and the user changed stays when another layout is shown, and what only the JSON gives
 * follows the layout. Port of `ActionUITests/Core/AdaptiveViewModelTests.swift`.
 */
class AdaptiveViewModelTest {
    private class RecordingLogger : ActionUILogger {
        val errors = mutableListOf<String>()
        val warnings = mutableListOf<String>()
        override fun log(message: String, level: LoggerLevel) {
            if (level == LoggerLevel.error) errors.add(message)
            if (level == LoggerLevel.warning) warnings.add(message)
        }
    }

    private val logger = RecordingLogger()
    private val model = ActionUIModel

    @Before
    fun setUp() {
        model.logger = logger
    }

    @After
    fun tearDown() {
        model.unregisterWindow("")
        model.logger = ConsoleLogger()
    }

    // ---- helpers ----

    private fun element(json: String): ActionUIElement =
        (decodeDescription(json, ActionUIJson, logger) as DescriptionLoad.Loaded).element

    private fun load(json: String) {
        model.loadDescription(element(json), logger = logger)
    }

    /** A stack (1) with an AdaptiveView (2): "wide" from 600 dp, else "narrow". */
    private fun load(wide: String, narrow: String) = load(
        """{"type": "VStack", "id": 1, "children": [{"type": "AdaptiveView", "id": 2, "layouts": [
            {"name": "wide", "when": {"minWidth": 600}, "content": $wide}, {"name": "narrow", "content": $narrow}]}]}""",
    )

    private val windowModel get() = model.windowModels.getValue("")

    private fun viewModel(id: Int) = windowModel.viewModels.getValue(id)

    private fun find(id: Int, element: ActionUIElement? = windowModel.element): ActionUIElement? =
        if (element == null || element.id == id) element else element.subElements().firstNotNullOfOrNull { find(id, it) }

    /** Gives an AdaptiveView a size, as its view does. True when it shows another layout. */
    private fun resize(width: Int, height: Int = 500, element: ActionUIElement = find(2)!!): Boolean {
        val index = AdaptiveLayout.index(element.layouts.orEmpty(), width.toDouble(), height.toDouble())!!
        return windowModel.useLayout(index, element, viewModel(element.id))
    }

    private fun value(id: Int) = model.getElementValueAsString(viewID = id)

    private fun property(id: Int, name: String): String? =
        (viewModel(id).propertyOverrides[name] ?: viewModel(id).authoredProperties?.get(name))?.toString()

    /** The ids of the children an element shows in the layout in use. */
    @Suppress("UNCHECKED_CAST")
    private fun children(id: Int): List<Int> {
        val shown = find(2)!!.layouts!![viewModel(2).layoutInUse!!].content
        val children = viewModel(id).dynamicSubviews["children"] as List<ActionUIElement>? ?: find(id, shown)!!.children
        return children.orEmpty().map { it.id }
    }

    private fun insert(id: Int, position: InsertPosition) =
        model.insertElement(parentID = 10, element = ActionUIElement(id = id, type = "Text"), position = position)

    // ---- the layout in use ----

    @Test
    fun `the value is the name of the layout shown`() {
        load(wide = """{"type": "Text"}""", narrow = """{"type": "Text"}""")
        assertNull("nothing is shown before the first size", model.getElementValue(viewID = 2))
        assertTrue(resize(700))
        assertEquals("wide", value(2))
        assertFalse("the same layout is no change", resize(800))
        assertTrue(resize(300))
        assertEquals("narrow", value(2))
        assertEquals(emptyList<String>(), logger.errors)
    }

    @Test
    fun `the host cannot set the value`() {
        load(wide = """{"type": "Text"}""", narrow = """{"type": "Text"}""")
        resize(700)
        model.setElementValue(viewID = 2, value = "narrow")
        model.setElementValueFromString(viewID = 2, value = "narrow")
        assertFalse(model.appendElementText(viewID = 2, text = "r"))
        assertEquals("wide", value(2))
        assertEquals("${logger.warnings}", 3, logger.warnings.size)
    }

    // ---- one id in two layouts ----

    @Test
    fun `only an id twice in one layout, or outside as well, is an error`() {
        val one = """{"type": "Text", "id": 10}"""
        load(wide = """{"type": "HStack", "children": [$one]}""", narrow = """{"type": "VStack", "children": [$one]}""")
        assertEquals(emptyList<String>(), logger.errors)
        load(wide = """{"type": "HStack", "children": [$one, $one]}""", narrow = """{"type": "Text", "id": 11}""")
        assertEquals(1, logger.errors.size)
        logger.errors.clear()
        load(wide = """{"type": "Text", "id": 1}""", narrow = """{"type": "Text"}""")
        assertEquals(1, logger.errors.size)
    }

    @Test
    fun `types with the same kind of value, or none, share an id and its rows`() {
        for ((wide, narrow) in listOf("LazyHStack" to "LazyVStack", "HStack" to "Grid", "Table" to "List", "List" to "LazyVStack", "TextField" to "TextEditor")) {
            load(wide = """{"type": "$wide", "id": 10}""", narrow = """{"type": "$narrow", "id": 10}""")
            model.setElementRows(viewID = 10, rows = listOf(listOf("a")))
            resize(300)
            assertEquals(narrow, viewModel(10).elementType)
            assertEquals(listOf(listOf("a")), model.getElementRows(viewID = 10))
            assertEquals("$wide, $narrow", emptyList<String>(), logger.errors)
        }
    }

    @Test
    fun `another kind of value is an error, and it works as what the layout shown says`() {
        load(wide = """{"type": "Text", "id": 10}""", narrow = """{"type": "Toggle", "id": 10, "properties": {"isOn": true}}""")
        assertEquals(1, logger.errors.size)
        assertTrue(logger.errors[0].contains("Text"))
        resize(300)
        assertEquals("Toggle", viewModel(10).elementType)
        assertEquals(true, model.getElementValue(viewID = 10))
    }

    private fun loadTexts() = load(
        wide = """{"type": "Text", "id": 10, "properties": {"text": "W"}}""",
        narrow = """{"type": "Text", "id": 10, "properties": {"text": "N"}}""",
    )

    @Test
    fun `a value the host set stays`() {
        loadTexts()
        model.setElementValue(viewID = 10, value = "before the first size")
        resize(300)
        assertEquals("before the first size", value(10))
        resize(700)
        model.setElementValue(viewID = 10, value = "set")
        resize(300)
        assertEquals("set", value(10))
    }

    @Test
    fun `a value from the JSON follows the layout`() {
        loadTexts()
        for ((width, expected) in listOf(300 to "N", 700 to "W", 300 to "N")) {
            resize(width)
            assertEquals(expected, value(10))
        }
    }

    @Test
    fun `properties follow the layout except those the host set`() {
        load(
            wide = """{"type": "Text", "id": 10, "properties": {"text": "x", "font": "title", "opacity": 0.5, "lineLimit": 2}}""",
            narrow = """{"type": "Text", "id": 10, "properties": {"text": "x", "font": "body", "padding": 4}}""",
        )
        resize(700)
        assertEquals("\"title\"", property(10, "font"))
        model.setElementProperty(viewID = 10, propertyName = "opacity", value = 1.0)
        resize(300)
        assertEquals("\"body\"", property(10, "font"))
        assertEquals("4", property(10, "padding"))
        assertNull("only the other layout gives it", property(10, "lineLimit"))
        assertEquals("1.0", property(10, "opacity"))
        resize(700)
        assertEquals("\"title\"", property(10, "font"))
        assertNull(property(10, "padding"))
        assertEquals("1.0", property(10, "opacity"))
    }

    @Test
    fun `an element of the layout not shown can be filled`() {
        load(wide = """{"type": "HStack", "id": 12, "template": {"type": "Text"}}""", narrow = """{"type": "Text"}""")
        resize(300)
        model.setElementRows(viewID = 12, rows = listOf(listOf("a")))
        resize(700)
        assertEquals(listOf(listOf("a")), model.getElementRows(viewID = 12))
        assertEquals(emptyList<String>(), logger.errors + logger.warnings)
    }

    @Test
    fun `only the layout in use brings its sheet`() {
        fun carrier(id: Int) = """{"type": "Button", "id": $id, "sheet": {"type": "Text"}}"""
        load(wide = carrier(10), narrow = """{"type": "VStack", "children": [${carrier(10)}, ${carrier(11)}]}""")
        fun carriers() = collectModalCarriers(windowModel.element!!) { viewModel(it.id).layoutInUse }.map { it.id }
        assertEquals(emptyList<Int>(), carriers())
        resize(700)
        assertEquals(listOf(10), carriers())
        resize(300)
        assertEquals(listOf(10, 11), carriers())
    }

    @Test
    fun `a sheet that only the layout left has closes for good`() {
        fun carrier(id: Int) = """{"type": "Button", "id": $id, "properties": {"sheetOnDismissActionID": "gone"}, "sheet": {"type": "Text"}}"""
        load(wide = """{"type": "HStack", "children": [${carrier(10)}, ${carrier(11)}, ${carrier(12)}]}""", narrow = carrier(11))
        resize(700)
        for (id in listOf(10, 11)) model.setElementState(viewID = id, key = "sheetVisible", value = true)
        model.setElementState(viewID = 10, key = "popoverVisible", value = true)
        val dismissed = mutableListOf<Pair<String, Int>>()
        val adaptive = find(2)!!
        assertTrue(windowModel.useLayout(1, adaptive, viewModel(2)) { actionID, viewID -> dismissed.add(actionID to viewID) })
        assertEquals(listOf("gone" to 10), dismissed)
        assertEquals(listOf(false, true, null), listOf(10, 11, 12).map { viewModel(it).states["sheetVisible"] })
        assertEquals(false, viewModel(10).states["popoverVisible"])
        resize(700)
        assertEquals("it does not open again by itself", false, viewModel(10).states["sheetVisible"])
        assertEquals(true, viewModel(11).states["sheetVisible"])
    }

    // ---- inserting and removing ----

    private fun loadStacks() = load(
        wide = """{"type": "VStack", "id": 10, "children": [{"type": "Text", "id": 11}, {"type": "Text", "id": 12}]}""",
        narrow = """{"type": "ZStack", "children": [{"type": "VStack", "id": 10, "children": [
            {"type": "Text", "id": 12}, {"type": "Text", "id": 13}]}, {"type": "Text", "id": 11}]}""",
    )

    @Test
    fun `an inserted element is in both layouts`() {
        loadStacks()
        resize(700)
        insert(20, InsertPosition.Append)
        insert(21, InsertPosition.Prepend)
        insert(22, InsertPosition.After(11))
        assertEquals(listOf(21, 11, 22, 12, 20), children(10))
        resize(300)
        assertEquals("after a sibling that is not there: at the end", listOf(21, 12, 13, 20, 22), children(10))
        insert(23, InsertPosition.Before(13))
        assertEquals(listOf(21, 12, 23, 13, 20, 22), children(10))
        resize(700)
        assertEquals(listOf(21, 11, 22, 12, 20, 23), children(10))
    }

    /** The host need not know which layout is shown: a sibling of either one will do. */
    @Test
    fun `a sibling of the layout not shown`() {
        loadStacks()
        resize(300)
        insert(20, InsertPosition.Before(11))
        assertEquals(listOf(12, 13, 20), children(10))
        resize(700)
        assertEquals(listOf(20, 11, 12), children(10))
        assertThrows(InsertError::class.java) { insert(21, InsertPosition.Before(99)) }
        assertFalse(windowModel.viewModels.containsKey(21))
    }

    @Test
    fun `a removed element is gone from both layouts, and its id is free`() {
        loadStacks()
        resize(700)
        model.removeElement(viewID = 12)
        assertFalse(windowModel.viewModels.containsKey(12))
        assertEquals(listOf(11), children(10))
        resize(300)
        assertEquals(listOf(13), children(10))
        insert(12, InsertPosition.Append)
        assertEquals(listOf(13, 12), children(10))
        model.removeElement(viewID = 12)
        resize(700)
        assertEquals(listOf(11), children(10))
    }

    /** 11 is in the stack in one layout and beside it in the other: removing the stack leaves it there. */
    @Test
    fun `removing a container keeps what another layout has elsewhere`() {
        load(
            wide = """{"type": "HStack", "id": 9, "children": [{"type": "VStack", "id": 10, "children": [
                {"type": "Text", "id": 11}, {"type": "Text", "id": 12}]}]}""",
            narrow = """{"type": "ZStack", "id": 8, "children": [{"type": "VStack", "id": 10}, {"type": "Text", "id": 11}]}""",
        )
        resize(700)
        model.removeElement(viewID = 10)
        assertEquals(listOf(false, true, false), listOf(10, 11, 12).map { windowModel.viewModels.containsKey(it) })
    }

    @Test
    fun `an element that is a whole layout is not removed`() {
        load(wide = """{"type": "VStack", "id": 10, "children": [{"type": "Text", "id": 11}]}""", narrow = """{"type": "Text", "id": 11}""")
        resize(700)
        assertThrows(InsertError::class.java) { model.removeElement(viewID = 11) }
        assertTrue(windowModel.viewModels.containsKey(11))
        assertEquals(listOf(11), children(10))
    }

    @Test
    fun `rows of a grid are inserted in both layouts`() {
        load(wide = """{"type": "Grid", "id": 10, "rows": [[{"type": "Text", "id": 11}]]}""", narrow = """{"type": "Grid", "id": 10, "rows": []}""")
        resize(700)
        model.insertRow(parentID = 10, cells = listOf(ActionUIElement(id = 20, type = "Text")), position = InsertPosition.At(1))
        resize(300)
        @Suppress("UNCHECKED_CAST")
        val rows = viewModel(10).dynamicSubviews["rows"] as List<List<ActionUIElement>>
        assertEquals(listOf(listOf(20)), rows.map { row -> row.map { it.id } })
    }

    // ---- nesting ----

    private fun inner(text: String) = """{"type": "AdaptiveView", "id": 30, "layouts": [
        {"name": "tall", "when": {"minHeight": 400}, "content": {"type": "Text", "id": 31, "properties": {"text": "$text tall"}}},
        {"name": "flat", "content": {"type": "Text", "id": 31, "properties": {"text": "$text flat"}}}]}"""

    @Test
    fun `an AdaptiveView in both layouts of another goes on with the layout of the same name`() {
        load(wide = inner("wide"), narrow = """{"type": "VStack", "children": [${inner("narrow")}]}""")
        assertEquals(emptyList<String>(), logger.errors)
        resize(700)
        val (wide, narrow) = find(2)!!.layouts!!.map { find(30, it.content)!! }
        resize(700, 500, wide)
        assertEquals("wide tall", value(31))
        resize(700, 100, wide)
        assertEquals("wide flat", value(31))
        resize(300)
        assertEquals("flat", value(30))
        assertEquals("narrow flat", value(31))
        resize(300, 500, narrow)
        assertEquals("narrow tall", value(31))
    }

    @Test
    fun `an inserted AdaptiveView`() {
        loadStacks()
        resize(700)
        val inserted = element(inner("in"))
        model.insertElement(parentID = 10, element = inserted)
        resize(100, 100, inserted)
        assertEquals("in flat", value(31))
        resize(300)
        assertEquals("in flat", value(31))
        resize(100, 500, inserted)
        assertEquals("in tall", value(31))
        model.removeElement(viewID = 30)
        assertFalse(windowModel.viewModels.containsKey(31))
    }

    /** Two without an id in one window: each has its own layout in use (their ids are made up, and negative). */
    @Test
    fun `an AdaptiveView without an id shares its layouts' ids too`() {
        load("""{"type": "VStack", "children": [{"type": "AdaptiveView", "layouts": [
            {"name": "wide", "when": {"minWidth": 600}, "content": {"type": "Text", "id": 10, "properties": {"text": "W"}}},
            {"name": "narrow", "content": {"type": "Text", "id": 10, "properties": {"text": "N"}}}]}]}""")
        assertEquals(emptyList<String>(), logger.errors)
        val adaptive = windowModel.element!!.children!![0]
        resize(300, element = adaptive)
        assertEquals("N", value(10))
        resize(700, element = adaptive)
        assertEquals("W", value(10))
    }
}
