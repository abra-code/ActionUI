package com.abracode.actionui.Views

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material3.Checkbox
import androidx.compose.material3.Switch
import androidx.compose.material3.Text as M3Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.abracode.actionui.Common.ActionUIElement
import com.abracode.actionui.Common.ActionUILogger
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.ActionUIValueType
import com.abracode.actionui.Common.ActionUIViewConstruction
import com.abracode.actionui.Common.LocalActionUILogger
import com.abracode.actionui.Common.LocalWindowModel
import com.abracode.actionui.Common.LoggerLevel
import com.abracode.actionui.Common.ViewModel
import com.abracode.actionui.Helpers.LocalActionUIEnabled
import com.abracode.actionui.Helpers.LocalActionUIInputEnabled
import com.abracode.actionui.Helpers.RefreshableScrollContainer
import com.abracode.actionui.Helpers.TemplateHelper
import com.abracode.actionui.Helpers.applyScrollContentBackground
import com.abracode.actionui.Helpers.boundHeightIfUnbounded
import com.abracode.actionui.Helpers.rememberActionDispatch
import com.abracode.actionui.Helpers.stringProperty
import com.abracode.actionui.Helpers.templateRows
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.put

/**
 * Multi-column data table. Mirror of the Apple `Table` element (`ActionUI/Views/Table+SwiftUI.swift`),
 * which wraps `SwiftUI.Table`. A phone draws SwiftUI's Table in a compact width, where it shows only its
 * first column, as a plain list with no headers (measured on iOS 27.2), so this draws the first column of
 * each row as a list row: a Material list item, as a [ListView] row is (56 dp, 16 dp in, no dividers).
 *
 * Like a List it takes all the room it is offered and needs a bounded height (an inherited
 * `frame.height` wins, else it fills the height it is offered, [DEFAULT_MAIN_EXTENT] under an unbounded
 * one). The rows are `states[`[ActionUIModel.ROWS_STATE_KEY]`]`, set through the rows API.
 *
 * **Selection.** As on Apple, the selected row is the element's [ActionUIValueType.STRING_LIST] `value`
 * (the row's columns, empty when nothing is selected). A tap selects a row and fires the table's
 * `actionID` with `viewPartID` 0 and no context, as on Apple; a Button or Toggle cell takes its own tap. `doubleClickActionID`
 * is macOS's, as on iOS.
 *
 * **The first column's cell** follows its `columnTypes` entry: `Text` (the default); `Button` (tinted
 * text, or an image when it has a `dataInterpretation`) firing its `actionID` with the table's id,
 * column 0 as `viewPartID` and its `actionContext`; `Image` and `AsyncImage`; and `Toggle`, whose user
 * toggle writes the cell and then fires its `actionID` with column 0 as `viewPartID` and the row index
 * as context, its `disabledColumn` read from the row. `columnHeadersVisibility`, `widths` and
 * `minWidths` are for the columns this does not show; they are accepted and ignored.
 */
object Table : ActionUIViewConstruction {

    /** The selected row, as the Apple-parity `[String]` selection value. */
    override val valueType = ActionUIValueType.STRING_LIST

    /** Nothing selected initially (matches Apple's empty `[String]` default). */
    override fun initialValue(element: ActionUIElement): Any? = emptyList<String>()

    override fun initialStates(element: ActionUIElement): Map<String, Any> =
        mapOf(ActionUIModel.ROWS_STATE_KEY to emptyList<List<String>>())

    @Composable
    override fun BuildView(element: ActionUIElement, modifier: Modifier) {
        val logger = LocalActionUILogger.current
        val props = element.properties
        val hasExplicitHeight = (props?.get("frame") as? JsonObject)?.get("height") != null
        val tableModifier = (if (hasExplicitHeight) modifier
            else modifier.boundHeightIfUnbounded(DEFAULT_MAIN_EXTENT).fillMaxHeight())
            .fillMaxWidth()
            .applyScrollContentBackground(props, logger)

        // A hidden Table takes its room but no touch, as a hidden List (List.kt).
        if (!LocalActionUIInputEnabled.current) {
            Box(tableModifier)
            return
        }

        val viewModel = LocalWindowModel.current?.viewModels?.get(element.id)
        val actionID = props?.stringProperty("actionID")
        val dispatch = rememberActionDispatch()
        @Suppress("UNCHECKED_CAST")
        val selection: List<String> = (viewModel?.value as? List<String>) ?: emptyList()
        // viewPartID 0 and no context, as on Apple (RowSelection.commitRowSelection), Web and Windows: the
        // handler reads the selected row from the value.
        val onSelect: (List<String>) -> Unit = { row ->
            if (selection != row) {
                viewModel?.value = row
                actionID?.let { dispatch.fire(it, viewID = element.id, viewPartID = 0) }
            }
        }
        val cell = resolveFirstColumn(props, logger)
        val rows = templateRows(element.id)

        RefreshableScrollContainer(element) {
            LazyColumn(modifier = tableModifier) {
                itemsIndexed(rows) { index, row ->
                    SelectableRow(true, selected = selection == row, onClick = { onSelect(row) }) {
                        FormRow(null) {
                            FirstColumnCell(cell, row, index, element.id, viewModel)
                        }
                    }
                }
            }
        }
    }

    /** Default scroll-viewport height under an unbounded height when JSON supplies no `frame.height`. */
    private val DEFAULT_MAIN_EXTENT = 320.dp
}

/** The first column's `columnTypes` entry, resolved. */
internal data class TableCellType(
    val viewType: String,
    val actionID: String?,
    val actionContext: String,
    val dataInterpretation: String?,
    val style: String?,
    val disabledColumn: Int?,
)

/**
 * Resolves the `columnTypes` entry of the first column: `Text` when there is none, and for an unknown
 * `viewType` (with a warning, as Swift's validator gives). Pure (logging aside) so it is unit-testable.
 */
internal fun resolveFirstColumn(props: JsonObject?, logger: ActionUILogger): TableCellType {
    val entry = (props?.get("columnTypes") as? JsonArray)?.firstOrNull() as? JsonObject
    val viewType = when (val raw = entry?.stringProperty("viewType") ?: "Text") {
        "Text", "Button", "Image", "AsyncImage", "Toggle" -> raw
        else -> {
            logger.log("Table columnTypes viewType '$raw' invalid; defaulting to Text", LoggerLevel.warning)
            "Text"
        }
    }
    val actionContext = when (val raw = entry?.stringProperty("actionContext")) {
        null -> "title"
        "title", "rowIndex", "columnIndex", "rowColumnIndex" -> raw
        else -> {
            logger.log("Table columnTypes actionContext '$raw' invalid; defaulting to title", LoggerLevel.warning)
            "title"
        }
    }
    return TableCellType(
        viewType = viewType,
        actionID = entry?.stringProperty("actionID"),
        actionContext = actionContext,
        // An unknown one is none, as on Apple (Table.Props.ColumnType): a Button keeps its text label.
        dataInterpretation = entry?.stringProperty("dataInterpretation")
            ?.takeIf { it in setOf("path", "systemName", "assetName", "resourceName", "mixed") },
        style = entry?.stringProperty("style"),
        disabledColumn = (entry?.get("disabledColumn") as? JsonPrimitive)?.intOrNull?.takeIf { it >= 1 },
    )
}

/**
 * The properties of an image built from cell text, read as [interpretation] says, as Apple's
 * `ImageHelper.image(from:interpretation:)` does (`systemName` when there is none).
 */
internal fun tableImageProperties(value: String, interpretation: String?): JsonObject = when (interpretation) {
    "path" -> buildJsonObject { put("filePath", value) }
    "assetName" -> buildJsonObject { put("assetName", value) }
    "resourceName" -> buildJsonObject { put("resourceName", value) }
    "mixed" -> mixedImageSourceProperties(value)
    else -> buildJsonObject { put("systemName", value) }
}

/** The context a Button cell's action takes, by its `actionContext` (Table+SwiftUI.swift). */
internal fun tableButtonContext(actionContext: String, value: String, rowIndex: Int, column: Int): Any = when (actionContext) {
    "rowIndex" -> rowIndex
    "columnIndex" -> column
    "rowColumnIndex" -> mapOf("row" to rowIndex, "column" to column)
    else -> value
}

/**
 * The properties of an image cell's template: [tableImageProperties] (or an AsyncImage's `url`) with the
 * cell text as the column reference `$1`, built against the one-cell row of that text. Put in literally,
 * text with a column reference in it (`a$2.png`) would be substituted from the row.
 */
internal fun tableImageTemplateProperties(value: String, viewType: String, interpretation: String?): JsonObject {
    val source = if (viewType == "AsyncImage") buildJsonObject { put("url", value) }
        else tableImageProperties(value, interpretation)
    return JsonObject(source.mapValues { JsonPrimitive("\$1") })
}

@Composable
private fun FirstColumnCell(cell: TableCellType, row: List<String>, rowIndex: Int, tableID: Int, viewModel: ViewModel?) {
    val value = row.firstOrNull().orEmpty()
    val dispatch = rememberActionDispatch()
    // An image or a link in a cell loads with the trust of the content the Table is in: it is built as a
    // template row of the Table (TemplateHelper), as a List's rows are.
    // An empty text shows no image, and is no mistake to log.
    val image: @Composable () -> Unit = {
        if (value.isNotEmpty() || cell.viewType == "AsyncImage") {
            val properties = tableImageTemplateProperties(value, cell.viewType, cell.dataInterpretation)
            TemplateHelper.BuildTemplateRow(
                template = ActionUIElement(type = if (cell.viewType == "AsyncImage") "AsyncImage" else "Image", properties = properties),
                row = listOf(value), parentID = tableID, rowIndex = rowIndex,
            )
        }
    }
    when (cell.viewType) {
        "Button" -> TextButton(onClick = {
            cell.actionID?.let {
                dispatch.fire(it, viewID = tableID, viewPartID = 0, context = tableButtonContext(cell.actionContext, value, rowIndex, 0))
            }
        }) {
            if (cell.dataInterpretation != null) image() else M3Text(text = value)
        }
        "Image", "AsyncImage" -> image()
        "Toggle" -> {
            val checked = TemplateHelper.rowBool(value) ?: false
            val disabled = cell.disabledColumn?.let { TemplateHelper.rowBool(row.getOrNull(it - 1).orEmpty()) } ?: false
            val enabled = LocalActionUIEnabled.current && !disabled
            val onChange: (Boolean) -> Unit = { isOn ->
                val written = viewModel?.let {
                    TemplateHelper.writeRowCell(it, row, rowIndex, 0, TemplateHelper.rowBoolText(isOn))
                }
                if (written != null) cell.actionID?.let { dispatch.fire(it, viewID = tableID, viewPartID = 0, context = written) }
            }
            // "checkbox" is the default, as on Apple; Android draws it as its own Toggle does (Toggle.kt).
            if (cell.style == "switch" || cell.style == "button") {
                Switch(checked = checked, onCheckedChange = onChange, enabled = enabled)
            } else {
                Checkbox(checked = checked, onCheckedChange = onChange, enabled = enabled)
            }
        }
        else -> M3Text(text = value)
    }
}
