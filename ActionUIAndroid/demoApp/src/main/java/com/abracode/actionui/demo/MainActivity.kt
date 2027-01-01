package com.abracode.actionui.demo

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import androidx.navigation.navArgument
import com.abracode.actionui.ActionUI
import com.abracode.actionui.Common.ActionUIImageRegistry
import com.abracode.actionui.Common.ActionUIModel
import com.abracode.actionui.Common.DialogButton
import com.abracode.actionui.Common.DialogButtonRole
import com.abracode.actionui.Common.DiscoveringImageRegistry
import com.abracode.actionui.Common.InsertPosition
import com.abracode.actionui.Common.ModalStyle
import com.abracode.actionui.Common.imageRegistryOf
import com.abracode.actionui.demo.ui.theme.ActionUIAndroidTheme

/**
 * Bundled modal JSON presented by [presentModal] in Modal.json's handlers
 * (see [MainActivity.loadAssetText]). Uses ids (100+) that don't collide with the
 * host JSON, and a Close button that routes "modal.close" back to
 * [ActionUIModel.dismissModal]. Mirrors the Swift test app's `Sheet.modal.json`.
 */
private const val MODAL_CONTENT_ASSET = "Modal.content.json"

class MainActivity : ComponentActivity() {

    /** Reads a bundled `assets/` JSON file to a String, or null if it can't be read. */
    private fun loadAssetText(path: String): String? =
        runCatching { assets.open(path).bufferedReader().use { it.readText() } }.getOrNull()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        // Demonstrate client-side action registration, mirroring how an Apple
        // host wires up ActionUIModel.shared handlers. The specific handler
        // fires for "button.tap"; everything else (e.g. "button.delete") falls
        // through to the default handler. Exercised by Button.json.
        ActionUIModel.registerActionHandler("button.tap") { actionID, _, viewID, _, _ ->
            Toast.makeText(this, "Handled '$actionID' (viewID=$viewID)", Toast.LENGTH_SHORT).show()
        }

        // contextMenu demo (View.contextMenu.json): the menu items are real Buttons, so
        // each fires its OWN actionID; the toast echoes which action ran.
        mapOf(
            "context.demo.rename" to "Rename", "context.demo.share" to "Share",
            "context.demo.delete" to "Delete", "context.demo.open" to "Open",
        ).forEach { (actionID, label) ->
            ActionUIModel.registerActionHandler(actionID) { _, _, _, _, _ ->
                Toast.makeText(this, "Chose \"$label\"", Toast.LENGTH_SHORT).show()
            }
        }

        // swipeActions demo (View.swipeActions.json): each swipe Button fires its OWN
        // actionID; the toast echoes which action ran (a real app would delete/flag/archive the row).
        mapOf(
            "swipe.demo.flag" to "Flag", "swipe.demo.delete" to "Delete",
            "swipe.demo.pin" to "Pin", "swipe.demo.archive" to "Archive",
            "swipe.demo.read" to "Mark Read",
        ).forEach { (actionID, label) ->
            ActionUIModel.registerActionHandler(actionID) { _, _, _, _, _ ->
                Toast.makeText(this, "Swiped \"$label\"", Toast.LENGTH_SHORT).show()
            }
        }

        // Demonstrate the host-side value bridge (View.stateBinding.json). "field.echo"
        // reads the TextField (viewID 1) out-of-band; "field.fill" writes it, and
        // because the value is the element's ViewModel state the field recomposes.
        // The windowUUID forwarded to the handler is the one the button fired from.
        ActionUIModel.registerActionHandler("field.echo") { _, windowUUID, _, _, _ ->
            val value = ActionUIModel.getElementValueAsString(windowUUID = windowUUID, viewID = 1)
            Toast.makeText(this, "Field value: \"$value\"", Toast.LENGTH_SHORT).show()
        }
        ActionUIModel.registerActionHandler("field.fill") { _, windowUUID, _, _, _ ->
            ActionUIModel.setElementValueFromString(windowUUID = windowUUID, viewID = 1, value = "Filled by host")
        }

        // Toggle.json dispatches "toggle.changed" on every flip, passing the new
        // Boolean as the action context - shows a value-bearing control routing
        // its value through the action layer.
        ActionUIModel.registerActionHandler("toggle.changed") { _, _, viewID, _, context ->
            Toast.makeText(this, "Toggle $viewID is now $context", Toast.LENGTH_SHORT).show()
        }

        // Slider.json: read the live Double position on demand, and write it from
        // the host - the slider snaps to the new value because it is ViewModel state.
        ActionUIModel.registerActionHandler("slider.read") { _, windowUUID, _, _, _ ->
            val value = ActionUIModel.getElementValueAsString(windowUUID = windowUUID, viewID = 1)
            Toast.makeText(this, "Slider value: $value", Toast.LENGTH_SHORT).show()
        }
        ActionUIModel.registerActionHandler("slider.set") { _, windowUUID, _, _, _ ->
            ActionUIModel.setElementValueFromString(windowUUID = windowUUID, viewID = 1, value = "75")
        }

        // Chart.selection.json and Chart.scroll.json: each chart's selection is its value, a JSON
        // string ("" when nothing is selected); the latest one shows in the status line (id 99).
        ActionUIModel.registerActionHandler("chart.selection.changed") { _, windowUUID, viewID, _, _ ->
            val selection = ActionUIModel.getElementValueAsString(windowUUID = windowUUID, viewID = viewID).orEmpty()
            val text = if (selection.isEmpty()) "Chart $viewID: nothing selected" else "Chart $viewID: $selection"
            ActionUIModel.setElementValueFromString(windowUUID = windowUUID, viewID = 99, value = text)
        }
        // Chart.dynamic.json: the host replaces the chart description (lines or bars) and streams
        // rows (chart 10). A description without "data" keeps the rows, so switching forms keeps
        // the weeks that were added.
        fun chartDescription(mark: String): Map<String, Any> = mapOf(
            "columns" to listOf(mapOf("name" to "week", "type" to "date"), "platform", mapOf("name" to "users", "type" to "number")),
            "content" to listOf(mapOf("type" to "ForEach", "content" to listOf(mapOf(
                "type" to mark,
                "x" to mapOf("label" to "Week", "value" to "\$week", "unit" to "weekOfYear"),
                "y" to mapOf("label" to "Users", "value" to "\$users"),
                "foregroundStyle" to mapOf("by" to mapOf("label" to "Platform", "value" to "\$platform")),
            )))),
            "chartLegend" to mapOf("position" to "bottom"),
        )
        var chartWeeks = 0
        fun chartWeekRows(week: Int): List<List<String>> {
            val key = java.time.LocalDate.of(2026, 8, 3).plusDays(7L * week).toString()
            return listOf(listOf(key, "iOS", (1100 + 60 * week + (week % 3) * 40).toString()),
                          listOf(key, "macOS", (760 + 35 * week - (week % 2) * 30).toString()))
        }
        fun chartResetRows(windowUUID: String) {
            chartWeeks = 6
            ActionUIModel.setElementRows(windowUUID = windowUUID, viewID = 10, rows = (0 until chartWeeks).flatMap(::chartWeekRows))
        }
        for ((actionID, mark) in listOf("chart.demo.lines" to "LineMark", "chart.demo.bars" to "BarMark")) {
            ActionUIModel.registerActionHandler(actionID) { _, windowUUID, _, _, _ ->
                ActionUIModel.setElementProperty(windowUUID = windowUUID, viewID = 10, propertyName = "chart", value = chartDescription(mark))
                if (chartWeeks == 0) chartResetRows(windowUUID)
            }
        }
        ActionUIModel.registerActionHandler("chart.demo.append") { _, windowUUID, _, _, _ ->
            ActionUIModel.appendElementRows(windowUUID = windowUUID, viewID = 10, rows = chartWeekRows(chartWeeks))
            chartWeeks += 1
        }
        ActionUIModel.registerActionHandler("chart.demo.reset") { _, windowUUID, _, _, _ ->
            chartResetRows(windowUUID)
        }

        // Picker.json: each picker passes its selected tag as the action context;
        // "picker.read" reads the menu picker's (id 1) current tag on demand.
        ActionUIModel.registerActionHandler("picker.changed") { _, _, viewID, _, context ->
            Toast.makeText(this, "Picker $viewID selected '$context'", Toast.LENGTH_SHORT).show()
        }
        ActionUIModel.registerActionHandler("picker.read") { _, windowUUID, _, _, _ ->
            val tag = ActionUIModel.getElementValueAsString(windowUUID = windowUUID, viewID = 1)
            Toast.makeText(this, "Language tag: '$tag'", Toast.LENGTH_SHORT).show()
        }

        // ColorPicker.json: the picker passes the newly chosen color (hex) as the
        // action context on every change - preset taps and free-form HSV drags alike.
        ActionUIModel.registerActionHandler("color.changed") { _, _, viewID, _, context ->
            Toast.makeText(this, "Color $viewID is now $context", Toast.LENGTH_SHORT).show()
        }

        // List.selection.json - mirrors the Swift test app's List demo. Load/Append/
        // Clear drive the rows API on the List (viewID 1); tapping a row fires the
        // selection handler, which toasts the selected item. (The Android demo
        // surfaces value feedback with toasts, as the Slider/Picker demos do; the
        // Swift app updates an in-window label instead, which needs a value-bound
        // Text - not yet ported.)
        val listExtraItems = listOf("Haskell", "Elixir", "Julia", "Zig", "Dart")
        var listAppendIndex = 0
        ActionUIModel.registerActionHandler("list.demo.load") { _, windowUUID, _, _, _ ->
            ActionUIModel.setElementRows(
                windowUUID = windowUUID, viewID = 1,
                rows = listOf(
                    listOf("Swift"), listOf("Python"), listOf("Kotlin"),
                    listOf("TypeScript"), listOf("Rust"), listOf("Go"),
                ),
            )
            ActionUIModel.setElementValue(windowUUID = windowUUID, viewID = 1, value = emptyList<String>())
        }
        // Pull-to-refresh (the List's onRefreshActionID fires this on a pull). Simulate an
        // async fetch: the indicator stays until we deliver rows, since setElementRows
        // targeting the refreshing list ends the refresh (no explicit "done" call needed).
        // Mirrors the Swift test app's list.demo.refresh handler.
        ActionUIModel.registerActionHandler("list.demo.refresh") { _, windowUUID, viewID, _, _ ->
            Handler(Looper.getMainLooper()).postDelayed({
                val stamp = java.text.SimpleDateFormat("HH:mm:ss", java.util.Locale.US)
                    .format(java.util.Date())
                ActionUIModel.setElementRows(
                    windowUUID = windowUUID, viewID = viewID,
                    rows = listOf(
                        listOf("Refreshed at $stamp"), listOf("Swift"), listOf("Python"),
                        listOf("Kotlin"), listOf("TypeScript"), listOf("Rust"), listOf("Go"),
                    ),
                )
                ActionUIModel.setElementValue(windowUUID = windowUUID, viewID = viewID, value = emptyList<String>())
            }, 1200)
        }
        ActionUIModel.registerActionHandler("list.demo.append") { _, windowUUID, _, _, _ ->
            val item = listExtraItems[listAppendIndex % listExtraItems.size]
            listAppendIndex += 1
            ActionUIModel.appendElementRows(windowUUID = windowUUID, viewID = 1, rows = listOf(listOf(item)))
        }
        ActionUIModel.registerActionHandler("list.demo.clear") { _, windowUUID, _, _, _ ->
            ActionUIModel.clearElementRows(windowUUID = windowUUID, viewID = 1)
            ActionUIModel.setElementValue(windowUUID = windowUUID, viewID = 1, value = emptyList<String>())
        }
        ActionUIModel.registerActionHandler("list.demo.selection.changed") { _, windowUUID, _, _, _ ->
            val selected = ActionUIModel.getElementValueAsString(windowUUID = windowUUID, viewID = 1)
            val label = if (selected.isNullOrEmpty()) "(none)" else selected
            Toast.makeText(this, "Selected: $label", Toast.LENGTH_SHORT).show()
        }
        // Programmatic selection (List.selection.json, second button row). Selecting in
        // code does not fire list.demo.selection.changed, so each handler toasts the
        // result itself. The loaded rows are Swift/Python/Kotlin/TypeScript/Rust/Go, so
        // index 3 is TypeScript and "Rust" is row 5. Mirrors the Swift test app.
        ActionUIModel.registerActionHandler("list.demo.select.index") { _, windowUUID, _, _, _ ->
            val row = ActionUIModel.selectElementRow(windowUUID = windowUUID, viewID = 1, index = 3)
            val msg = if (row != null) "Selected row #4 by index: ${row.joinToString()}"
                      else "Row #4 unavailable - load items first."
            Toast.makeText(this, msg, Toast.LENGTH_SHORT).show()
        }
        ActionUIModel.registerActionHandler("list.demo.select.content") { _, windowUUID, _, _, _ ->
            val index = ActionUIModel.selectElementRow(windowUUID = windowUUID, viewID = 1, text = "Rust")
            val msg = if (index != null) "Matched \"Rust\" at row #${index + 1}."
                      else "\"Rust\" not in the list."
            Toast.makeText(this, msg, Toast.LENGTH_SHORT).show()
        }
        ActionUIModel.registerActionHandler("list.demo.deselect") { _, windowUUID, _, _, _ ->
            ActionUIModel.clearElementSelection(windowUUID = windowUUID, viewID = 1)
            Toast.makeText(this, "Selection cleared.", Toast.LENGTH_SHORT).show()
        }

        // Table.json - a Table shows its first column as a list, as on an iPhone; the row
        // and selection APIs drive it, and each handler
        // reports its result with a toast. Mirrors the Swift test app's Table demo;
        // the loaded data matches it (Role column holds "Engineer" for rows 1 and 5).
        val tableExtraRows = listOf(
            listOf("Frank Chen", "Director", "Operations"),
            listOf("Grace Kim", "Lead", "Platform"),
            listOf("Henry Wu", "Intern", "Data"),
        )
        var tableAppendIndex = 0
        ActionUIModel.registerActionHandler("table.demo.load") { _, windowUUID, _, _, _ ->
            ActionUIModel.setElementRows(
                windowUUID = windowUUID, viewID = 1,
                rows = listOf(
                    listOf("Alice Johnson", "Engineer", "Platform"),
                    listOf("Bob Smith", "Designer", "Product"),
                    listOf("Carol White", "Manager", "Engineering"),
                    listOf("David Lee", "Analyst", "Data"),
                    listOf("Eva Martinez", "Engineer", "Platform"),
                ),
            )
            ActionUIModel.setElementValue(windowUUID = windowUUID, viewID = 1, value = emptyList<String>())
        }
        ActionUIModel.registerActionHandler("table.demo.append") { _, windowUUID, _, _, _ ->
            val row = tableExtraRows[tableAppendIndex % tableExtraRows.size]
            tableAppendIndex += 1
            ActionUIModel.appendElementRows(windowUUID = windowUUID, viewID = 1, rows = listOf(row))
        }
        ActionUIModel.registerActionHandler("table.demo.clear") { _, windowUUID, _, _, _ ->
            ActionUIModel.clearElementRows(windowUUID = windowUUID, viewID = 1)
            ActionUIModel.setElementValue(windowUUID = windowUUID, viewID = 1, value = emptyList<String>())
        }
        ActionUIModel.registerActionHandler("table.demo.selection.changed") { _, windowUUID, _, _, _ ->
            val selected = ActionUIModel.getElementValueAsString(windowUUID = windowUUID, viewID = 1)
            val label = if (selected.isNullOrEmpty()) "(none)" else selected
            Toast.makeText(this, "Selected: $label", Toast.LENGTH_SHORT).show()
        }
        ActionUIModel.registerActionHandler("table.demo.select.index") { _, windowUUID, _, _, _ ->
            val row = ActionUIModel.selectElementRow(windowUUID = windowUUID, viewID = 1, index = 2)
            val msg = if (row != null) "Selected row #3 by index: ${row.joinToString(" / ")}"
                      else "Row #3 unavailable - load the data first."
            Toast.makeText(this, msg, Toast.LENGTH_SHORT).show()
        }
        ActionUIModel.registerActionHandler("table.demo.select.content") { _, windowUUID, _, _, _ ->
            val index = ActionUIModel.selectElementRow(windowUUID = windowUUID, viewID = 1, text = "Engineer", column = 1)
            val msg = if (index != null) "Matched \"Engineer\" in Role at row #${index + 1}."
                      else "No row with \"Engineer\" in the Role column."
            Toast.makeText(this, msg, Toast.LENGTH_SHORT).show()
        }
        ActionUIModel.registerActionHandler("table.demo.deselect") { _, windowUUID, _, _, _ ->
            ActionUIModel.clearElementSelection(windowUUID = windowUUID, viewID = 1)
            Toast.makeText(this, "Selection cleared.", Toast.LENGTH_SHORT).show()
        }

        // View.template.json - the data-driven template containers. Load/Append/
        // Clear drive the rows API on three template hosts at once (VStack 10,
        // LazyVGrid 40, LazyHStack 30); tapping a templated Button dispatches with
        // viewID = owning container, viewPartID = row index, which the select/chip
        // handlers toast.
        val templateDemoRows = listOf(
            listOf("star.fill", "Favorites"),
            listOf("heart.fill", "Liked"),
            listOf("clock", "Recent"),
            listOf("bookmark.fill", "Saved"),
            listOf("bell.fill", "Notifications"),
            listOf("folder.fill", "Folders"),
        )
        val templateDemoExtraRows = listOf(
            listOf("archivebox.fill", "Archive"),
            listOf("trash.fill", "Trash"),
            listOf("paperplane.fill", "Sent"),
        )
        val templateDemoIDs = listOf(10, 40, 30)
        var templateDemoAppendIndex = 0
        ActionUIModel.registerActionHandler("template.demo.load") { _, windowUUID, _, _, _ ->
            templateDemoIDs.forEach { id ->
                ActionUIModel.setElementRows(windowUUID = windowUUID, viewID = id, rows = templateDemoRows)
            }
        }
        ActionUIModel.registerActionHandler("template.demo.append") { _, windowUUID, _, _, _ ->
            val row = templateDemoExtraRows[templateDemoAppendIndex % templateDemoExtraRows.size]
            templateDemoAppendIndex += 1
            templateDemoIDs.forEach { id ->
                ActionUIModel.appendElementRows(windowUUID = windowUUID, viewID = id, rows = listOf(row))
            }
        }
        ActionUIModel.registerActionHandler("template.demo.clear") { _, windowUUID, _, _, _ ->
            templateDemoIDs.forEach { id ->
                ActionUIModel.clearElementRows(windowUUID = windowUUID, viewID = id)
            }
        }
        ActionUIModel.registerActionHandler("template.demo.select") { _, windowUUID, viewID, viewPartID, _ ->
            val row = ActionUIModel.getElementRows(windowUUID = windowUUID, viewID = viewID).getOrNull(viewPartID)
            Toast.makeText(this, "Cell tapped: ${row?.lastOrNull() ?: "?"} (row $viewPartID)", Toast.LENGTH_SHORT).show()
        }
        ActionUIModel.registerActionHandler("template.demo.chip") { _, windowUUID, viewID, viewPartID, _ ->
            val row = ActionUIModel.getElementRows(windowUUID = windowUUID, viewID = viewID).getOrNull(viewPartID)
            Toast.makeText(this, "Chip tapped: ${row?.lastOrNull() ?: "?"} (row $viewPartID)", Toast.LENGTH_SHORT).show()
        }

        // Popover.templateRows.json - popovers in template rows, as in the Swift test app (DemoHandlers.swift).
        // IDs: 10 = VStack, 20 = List, 30 = LazyVGrid, 99 = status line. Columns: name, description, price,
        // favorite ("true" or "false"; the List popover's Toggle writes it into its row). A popover's
        // popoverActionID fires with viewID = the container's id and viewPartID = the row index.
        val popoverRowsContainers = mapOf(10 to "VStack", 20 to "List", 30 to "LazyVGrid")
        val popoverRows = listOf(
            listOf("Apples", "Crisp red apples from the orchard.", "1.20", "false"),
            listOf("Bread", "A whole-wheat loaf, baked this morning.", "3.50", "true"),
            listOf("Cheese", "Aged cheddar, 200 g.", "4.75", "false"),
        )
        val popoverExtraRows = listOf(
            listOf("Dates", "Medjool dates, a small box.", "5.10", "false"),
            listOf("Eggs", "A dozen free-range eggs.", "2.90", "false"),
            listOf("Figs", "Four fresh figs.", "3.80", "true"),
        )
        var popoverAppendIndex = 0
        fun popoverRowName(windowUUID: String, viewID: Int, row: Int): String =
            ActionUIModel.getElementRows(windowUUID = windowUUID, viewID = viewID).getOrNull(row)?.firstOrNull() ?: "?"
        ActionUIModel.registerActionHandler("popover.rows.demo.load") { _, windowUUID, _, _, _ ->
            popoverRowsContainers.keys.forEach { id ->
                ActionUIModel.setElementRows(windowUUID = windowUUID, viewID = id, rows = popoverRows)
            }
            ActionUIModel.setElementValueFromString(windowUUID = windowUUID, viewID = 99, value = "Open a popover.")
        }
        ActionUIModel.registerActionHandler("popover.rows.demo.append") { _, windowUUID, _, _, _ ->
            val row = popoverExtraRows[popoverAppendIndex % popoverExtraRows.size]
            popoverAppendIndex += 1
            popoverRowsContainers.keys.forEach { id ->
                ActionUIModel.appendElementRows(windowUUID = windowUUID, viewID = id, rows = listOf(row))
            }
        }
        ActionUIModel.registerActionHandler("popover.rows.demo.clear") { _, windowUUID, _, _, _ ->
            popoverRowsContainers.keys.forEach { id ->
                ActionUIModel.clearElementRows(windowUUID = windowUUID, viewID = id)
            }
            ActionUIModel.setElementValueFromString(windowUUID = windowUUID, viewID = 99, value = "Press Load, then open a popover.")
        }
        ActionUIModel.registerActionHandler("popover.rows.demo.shown") { _, windowUUID, viewID, viewPartID, _ ->
            val container = popoverRowsContainers[viewID] ?: "container"
            ActionUIModel.setElementValueFromString(
                windowUUID = windowUUID, viewID = 99,
                value = "Shown: ${popoverRowName(windowUUID, viewID, viewPartID)} ($container $viewID, row $viewPartID)",
            )
        }
        ActionUIModel.registerActionHandler("popover.rows.demo.favorite") { _, windowUUID, viewID, viewPartID, context ->
            val state = if (context as? Boolean == true) "on" else "off"
            ActionUIModel.setElementValueFromString(
                windowUUID = windowUUID, viewID = 99,
                value = "Favorite $state: ${popoverRowName(windowUUID, viewID, viewPartID)} (List, row $viewPartID)",
            )
        }

        // VStack.containerAction.json - whole-cell tap dispatch.
        // The log APPENDS rather than replaces, because the question this fixture answers is
        // not "what fired last" but "did anything ELSE also fire": a Button inside a tappable
        // cell must be the only dispatch, and a replace-style status would hide the second
        // one behind the first.
        var cellTapLog = ""
        ActionUIModel.registerActionHandler("celltap.load") { _, windowUUID, _, _, _ ->
            cellTapLog = ""
            ActionUIModel.setElementRows(
                windowUUID = windowUUID, viewID = 900,
                rows = listOf(
                    listOf("tray.fill", "Inbox"),
                    listOf("archivebox.fill", "Archive"),
                    listOf("trash.fill", "Trash"),
                ),
            )
            ActionUIModel.setElementValueFromString(windowUUID = windowUUID, viewID = 910, value = "Log: ")
        }
        ActionUIModel.registerActionHandler("celltap.cell") { _, windowUUID, viewID, viewPartID, _ ->
            cellTapLog += "C$viewID-$viewPartID;"
            ActionUIModel.setElementValueFromString(windowUUID = windowUUID, viewID = 910, value = "Log: $cellTapLog")
        }
        ActionUIModel.registerActionHandler("celltap.button") { _, windowUUID, viewID, viewPartID, _ ->
            cellTapLog += "B$viewID-$viewPartID;"
            ActionUIModel.setElementValueFromString(windowUUID = windowUUID, viewID = 910, value = "Log: $cellTapLog")
        }

        // View.animation.json - the animation modifier driven by the property
        // API. Each handler mutates one property through setElementProperty;
        // whether (and how) the transition animates is decided entirely by the
        // element's "animation" declaration in the JSON. toggleProperty flips a
        // numeric property between its authored value and a target, reading the
        // current value back through getElementProperty.
        fun toggleProperty(windowUUID: String, viewID: Int, name: String, authored: Double, target: Double) {
            val current = ActionUIModel.getElementProperty(
                windowUUID = windowUUID, viewID = viewID, propertyName = name
            ) as? Double ?: authored
            val next = if (current == authored) target else authored
            ActionUIModel.setElementProperty(
                windowUUID = windowUUID, viewID = viewID, propertyName = name, value = next
            )
        }
        ActionUIModel.registerActionHandler("anim.demo.101.opacity") { _, windowUUID, _, _, _ ->
            toggleProperty(windowUUID, 101, "opacity", 1.0, 0.2)
        }
        ActionUIModel.registerActionHandler("anim.demo.101.scale") { _, windowUUID, _, _, _ ->
            toggleProperty(windowUUID, 101, "scaleEffect", 1.0, 1.5)
        }
        ActionUIModel.registerActionHandler("anim.demo.102.opacity") { _, windowUUID, _, _, _ ->
            toggleProperty(windowUUID, 102, "opacity", 1.0, 0.2)
        }
        ActionUIModel.registerActionHandler("anim.demo.102.scale") { _, windowUUID, _, _, _ ->
            toggleProperty(windowUUID, 102, "scaleEffect", 1.0, 1.5)
        }
        ActionUIModel.registerActionHandler("anim.demo.103.scale") { _, windowUUID, _, _, _ ->
            toggleProperty(windowUUID, 103, "scaleEffect", 1.0, 1.4)
        }
        ActionUIModel.registerActionHandler("anim.demo.104.color") { _, windowUUID, _, _, _ ->
            val current = ActionUIModel.getElementProperty(
                windowUUID = windowUUID, viewID = 104, propertyName = "background"
            ) as? String
            val next = if (current == "purple") "teal" else "purple"
            ActionUIModel.setElementProperty(
                windowUUID = windowUUID, viewID = 104, propertyName = "background", value = next
            )
        }
        ActionUIModel.registerActionHandler("anim.demo.105.rotate") { _, windowUUID, _, _, _ ->
            val current = ActionUIModel.getElementProperty(
                windowUUID = windowUUID, viewID = 105, propertyName = "rotationEffect"
            ) as? Double ?: 0.0
            ActionUIModel.setElementProperty(
                windowUUID = windowUUID, viewID = 105, propertyName = "rotationEffect", value = current + 90.0
            )
        }
        ActionUIModel.registerActionHandler("anim.demo.106.offset") { _, windowUUID, _, _, _ ->
            val current = ActionUIModel.getElementProperty(
                windowUUID = windowUUID, viewID = 106, propertyName = "offset"
            ) as? Map<*, *>
            val x = if ((current?.get("x") as? Double ?: 0.0) == 0.0) 80.0 else 0.0
            ActionUIModel.setElementProperty(
                windowUUID = windowUUID, viewID = 106, propertyName = "offset",
                value = mapOf("x" to x, "y" to 0.0)
            )
        }
        ActionUIModel.registerActionHandler("anim.demo.107.width") { _, windowUUID, _, _, _ ->
            val current = ActionUIModel.getElementProperty(
                windowUUID = windowUUID, viewID = 107, propertyName = "frame"
            ) as? Map<*, *>
            val width = if ((current?.get("width") as? Double ?: 70.0) == 70.0) 150.0 else 70.0
            ActionUIModel.setElementProperty(
                windowUUID = windowUUID, viewID = 107, propertyName = "frame",
                value = mapOf("width" to width, "height" to 70.0)
            )
        }

        // View.actionHooks.json - the lifecycle action hooks. The JSON root
        // and a lazy-list row carry onAppearActionID / onDisappearActionID
        // (composition entry/exit toasts); the badge Text carries
        // openURLActionID, receiving deep links the Activity forwards through
        // ActionUIModel.onOpenURL (see onNewIntent) - the handler writes the
        // URL into the badge through the property API.
        ActionUIModel.registerActionHandler("hooks.demo.appeared") { _, _, _, _, _ ->
            Toast.makeText(this, "Screen appeared", Toast.LENGTH_SHORT).show()
        }
        ActionUIModel.registerActionHandler("hooks.demo.disappeared") { _, _, _, _, _ ->
            Toast.makeText(this, "Screen disappeared", Toast.LENGTH_SHORT).show()
        }
        ActionUIModel.registerActionHandler("hooks.demo.row.appeared") { _, _, viewID, _, _ ->
            Toast.makeText(this, "Row $viewID appeared", Toast.LENGTH_SHORT).show()
        }
        ActionUIModel.registerActionHandler("hooks.demo.row.disappeared") { _, _, viewID, _, _ ->
            Toast.makeText(this, "Row $viewID disappeared", Toast.LENGTH_SHORT).show()
        }
        ActionUIModel.registerActionHandler("hooks.demo.url") { _, windowUUID, viewID, _, context ->
            ActionUIModel.setElementProperty(
                windowUUID = windowUUID, viewID = viewID,
                propertyName = "text", value = "Received: $context",
            )
            Toast.makeText(this, "openURL: $context", Toast.LENGTH_SHORT).show()
        }

        // ScrollViewReader.scrollTo.json - host-driven scroll-to. Each button
        // rewrites the reader's "scrollTo" property; the reader's
        // LaunchedEffect (keyed on the element's mutationToken, so re-sending
        // the same id re-scrolls) dispatches to the enrolled scrollable.
        fun scrollReaderTo(windowUUID: String, readerID: Int, targetID: Int) {
            ActionUIModel.setElementProperty(
                windowUUID = windowUUID, viewID = readerID,
                propertyName = "scrollTo", value = targetID,
            )
            Toast.makeText(this, "scrollTo $targetID (reader $readerID)", Toast.LENGTH_SHORT).show()
        }
        ActionUIModel.registerActionHandler("svr.demo.plain.deep") { _, windowUUID, _, _, _ ->
            scrollReaderTo(windowUUID, readerID = 1, targetID = 118)
        }
        ActionUIModel.registerActionHandler("svr.demo.plain.first") { _, windowUUID, _, _, _ ->
            scrollReaderTo(windowUUID, readerID = 1, targetID = 101)
        }
        ActionUIModel.registerActionHandler("svr.demo.lazy.deep") { _, windowUUID, _, _, _ ->
            scrollReaderTo(windowUUID, readerID = 2, targetID = 238)
        }
        ActionUIModel.registerActionHandler("svr.demo.lazy.first") { _, windowUUID, _, _, _ ->
            scrollReaderTo(windowUUID, readerID = 2, targetID = 201)
        }

        // NavigationSplitView.perPaneToolbars.json - each pane owns its top bar.
        // The sidebar's Compose action and each detail destination's Reply / Delete
        // actions fire here (the per-pane chrome is otherwise purely visual); the
        // sidebar selection reports the chosen destination id as its context.
        ActionUIModel.registerActionHandler("split.ppt.selection") { _, _, _, _, context ->
            Toast.makeText(this, "Mailbox selected: $context", Toast.LENGTH_SHORT).show()
        }
        ActionUIModel.registerActionHandler("split.toolbar.compose") { _, _, _, _, _ ->
            Toast.makeText(this, "Compose (sidebar toolbar)", Toast.LENGTH_SHORT).show()
        }
        ActionUIModel.registerActionHandler("split.toolbar.reply") { _, _, _, _, _ ->
            Toast.makeText(this, "Reply (detail toolbar)", Toast.LENGTH_SHORT).show()
        }
        ActionUIModel.registerActionHandler("split.toolbar.delete") { _, _, _, _, _ ->
            Toast.makeText(this, "Delete (detail overflow)", Toast.LENGTH_SHORT).show()
        }

        // GeometryReader.json: read the reader's observable states["size"]
        // ([width, height] in dp) on demand - the Android demo surfaces it with
        // a toast where the Swift app leaves the state for the host to poll.
        ActionUIModel.registerActionHandler("geometry.read") { _, windowUUID, _, _, _ ->
            val size = ActionUIModel.getElementState(windowUUID = windowUUID, viewID = 1, key = "size")
            Toast.makeText(this, "GeometryReader size: $size", Toast.LENGTH_SHORT).show()
        }

        // Map.json: the COORDINATE value bridge. "map.read" reads the map's
        // center as the canonical {"latitude":..,"longitude":..} JSON string
        // (updated as the user pans); "map.london" writes a coordinate, panning
        // the map from the host side.
        ActionUIModel.registerActionHandler("map.read") { _, windowUUID, _, _, _ ->
            val center = ActionUIModel.getElementValueAsString(windowUUID = windowUUID, viewID = 1)
            Toast.makeText(this, "Map center: $center", Toast.LENGTH_SHORT).show()
        }
        ActionUIModel.registerActionHandler("map.london") { _, windowUUID, _, _, _ ->
            ActionUIModel.setElementValueFromString(
                windowUUID = windowUUID, viewID = 1,
                value = "{\"latitude\": 51.5074, \"longitude\": -0.1278}",
            )
        }

        // VideoPlayer.json: the String value bridge. "video.read" reads the
        // current source URL; "video.swap" writes a different URL, swapping the
        // video from the host side.
        ActionUIModel.registerActionHandler("video.read") { _, windowUUID, _, _, _ ->
            val url = ActionUIModel.getElementValueAsString(windowUUID = windowUUID, viewID = 1)
            Toast.makeText(this, "VideoPlayer URL: $url", Toast.LENGTH_SHORT).show()
        }
        ActionUIModel.registerActionHandler("video.swap") { _, windowUUID, _, _, _ ->
            ActionUIModel.setElementValueFromString(
                windowUUID = windowUUID, viewID = 1,
                value = "https://www.w3schools.com/html/mov_bbb.mp4",
            )
        }

        // TabView.json: each tab switch passes the new 0-based index as context.
        ActionUIModel.registerActionHandler("tab.changed") { _, _, viewID, _, context ->
            Toast.makeText(this, "TabView $viewID selected tab $context", Toast.LENGTH_SHORT).show()
        }

        // View.searchable.json: the search query arrives as the action context on
        // each change (the List declares searchable -> a field above it). Echo it
        // into viewID 99's text. Apple updates that Text via setElementValue; on
        // Android a Text renders its "text" property (it has no value binding), so
        // the host echoes through setElementProperty instead.
        ActionUIModel.registerActionHandler("demo.search") { _, windowUUID, _, _, context ->
            val query = context as? String ?: ""
            val echo = if (query.isEmpty()) "Query cleared." else "Query: \"$query\""
            ActionUIModel.setElementProperty(windowUUID = windowUUID, viewID = 99, propertyName = "text", value = echo)
        }

        // Dialog.json: window-level dialogs presented by the host. "dialog.alert"
        // raises a destructive alert; "dialog.confirm" raises a multi-option
        // confirmation dialog. The dialog buttons' own actionIDs (dialog.deleted /
        // dialog.optionA / ...) route back through the action layer and land on the
        // default handler's toast - showing a dialog button is just another action
        // source. The windowUUID forwarded here targets the window the button fired
        // from, so the dialog attaches to the right window.
        ActionUIModel.registerActionHandler("dialog.alert") { _, windowUUID, _, _, _ ->
            ActionUIModel.presentAlert(
                windowUUID = windowUUID,
                title = "Delete file?",
                message = "This cannot be undone.",
                buttons = listOf(
                    DialogButton("Delete", DialogButtonRole.DESTRUCTIVE, actionID = "dialog.deleted"),
                    DialogButton("Cancel", DialogButtonRole.CANCEL),
                ),
            )
        }
        ActionUIModel.registerActionHandler("dialog.confirm") { _, windowUUID, _, _, _ ->
            ActionUIModel.presentConfirmationDialog(
                windowUUID = windowUUID,
                title = "Choose an option",
                buttons = listOf(
                    DialogButton("Option A", actionID = "dialog.optionA"),
                    DialogButton("Option B", actionID = "dialog.optionB"),
                    DialogButton("Cancel", DialogButtonRole.CANCEL),
                ),
            )
        }

        // Toast.json: window-level toasts presented by the host via presentToast.
        // "toast.show" posts a plain message; "toast.undo.show" adds an inline Undo
        // action whose actionID ("toast.undo") routes back through the action layer and
        // updates the in-window result text (viewID 99); "toast.queue" posts three in
        // quick succession to show they queue and play one at a time. On Android these
        // render as native bottom Material snackbars (see WindowToastHost).
        ActionUIModel.registerActionHandler("toast.show") { _, windowUUID, _, _, _ ->
            ActionUIModel.presentToast(windowUUID = windowUUID, message = "All done for the day")
        }
        ActionUIModel.registerActionHandler("toast.undo.show") { _, windowUUID, _, _, _ ->
            ActionUIModel.presentToast(
                windowUUID = windowUUID,
                message = "Completed evening chores",
                actionTitle = "Undo",
                actionID = "toast.undo",
            )
        }
        ActionUIModel.registerActionHandler("toast.queue") { _, windowUUID, _, _, _ ->
            ActionUIModel.presentToast(windowUUID = windowUUID, message = "Morning tasks complete", duration = 2.0)
            ActionUIModel.presentToast(windowUUID = windowUUID, message = "Afternoon tasks complete", duration = 2.0)
            ActionUIModel.presentToast(windowUUID = windowUUID, message = "Evening tasks complete", duration = 2.0)
        }
        ActionUIModel.registerActionHandler("toast.undo") { _, windowUUID, _, _, _ ->
            ActionUIModel.setElementValue(windowUUID = windowUUID, viewID = 99, value = "Undo tapped - entry restored.")
        }

        // Modal.json: window-level modals load nested JSON from assets
        // (MODAL_CONTENT_ASSET) and present it as a bottom sheet or full-screen cover.
        // The modal's Close button fires "modal.close" -> dismissModal. The cover also
        // carries an onDismissActionID ("modal.dismissed") that fires on close (back
        // press or Close), landing on the default handler's toast. Reading the JSON
        // from the bundle mirrors the Swift handler that loads Sheet.modal.json.
        ActionUIModel.registerActionHandler("modal.sheet") { _, windowUUID, _, _, _ ->
            val json = loadAssetText(MODAL_CONTENT_ASSET) ?: return@registerActionHandler
            ActionUIModel.presentModal(
                windowUUID = windowUUID,
                jsonString = json,
                style = ModalStyle.SHEET,
            )
        }
        ActionUIModel.registerActionHandler("modal.cover") { _, windowUUID, _, _, _ ->
            val json = loadAssetText(MODAL_CONTENT_ASSET) ?: return@registerActionHandler
            ActionUIModel.presentModal(
                windowUUID = windowUUID,
                jsonString = json,
                style = ModalStyle.FULL_SCREEN_COVER,
                onDismissActionID = "modal.dismissed",
            )
        }
        ActionUIModel.registerActionHandler("modal.close") { _, windowUUID, _, _, _ ->
            ActionUIModel.dismissModal(windowUUID)
        }

        // View.insertion.json - the runtime structural-mutation API (insertElement /
        // insertRow / removeElement). Each button mints a fresh positive id (host ids
        // start at 900, so they never collide with the authored JSON) and mutates
        // a container by id; the declaring view recomposes with no rebuild. Inserted
        // VStack-children ids are tracked so "Remove last" can pop them. The mutations
        // throw InsertError on a bad request, so each is wrapped to toast the failure
        // rather than crash the demo. The same handlers drive a flat container
        // (VStack 1), a rows container (Grid 2), and an exotic one (TabView 3) -
        // proof the merge reaches every container shape uniformly.
        var insertSeq = 900
        val insertedStackIds = ArrayDeque<Int>()
        fun tryMutate(label: String, block: () -> Unit) {
            runCatching(block).onFailure {
                Toast.makeText(this, "$label failed: ${it.message}", Toast.LENGTH_LONG).show()
            }
        }
        ActionUIModel.registerActionHandler("insert.append") { _, windowUUID, _, _, _ ->
            val id = insertSeq++
            tryMutate("Append") {
                ActionUIModel.insertElement(
                    windowUUID = windowUUID, parentID = 1,
                    jsonString = """{"type":"Label","id":$id,"properties":{"title":"Inserted $id","systemImage":"sparkles","transition":["opacity",{"type":"move","edge":"leading"}]}}""",
                )
                insertedStackIds.addLast(id)
            }
        }
        ActionUIModel.registerActionHandler("insert.prepend") { _, windowUUID, _, _, _ ->
            val id = insertSeq++
            tryMutate("Prepend") {
                ActionUIModel.insertElement(
                    windowUUID = windowUUID, parentID = 1,
                    jsonString = """{"type":"Label","id":$id,"properties":{"title":"Inserted $id","systemImage":"arrow.up","transition":["opacity",{"type":"move","edge":"leading"}]}}""",
                    position = InsertPosition.Prepend,
                )
                insertedStackIds.addLast(id)
            }
        }
        ActionUIModel.registerActionHandler("insert.removeLast") { _, windowUUID, _, _, _ ->
            val id = insertedStackIds.removeLastOrNull()
            if (id == null) {
                Toast.makeText(this, "Nothing inserted to remove (seed rows stay)", Toast.LENGTH_SHORT).show()
            } else {
                tryMutate("Remove") { ActionUIModel.removeElement(windowUUID = windowUUID, viewID = id) }
            }
        }
        ActionUIModel.registerActionHandler("insert.addRow") { _, windowUUID, _, _, _ ->
            val id = insertSeq++
            tryMutate("Add row") {
                ActionUIModel.insertRow(
                    windowUUID = windowUUID, parentID = 2,
                    jsonString = """[{"type":"Text","id":$id,"properties":{"text":"Row $id"}},{"type":"Text","properties":{"text":"added at runtime","foregroundStyle":"secondary"}}]""",
                )
            }
        }
        ActionUIModel.registerActionHandler("insert.addTab") { _, windowUUID, _, _, _ ->
            val id = insertSeq++
            tryMutate("Add tab") {
                ActionUIModel.insertElement(
                    windowUUID = windowUUID, parentID = 3,
                    jsonString = """{"type":"Tab","id":$id,"properties":{"title":"Tab $id","systemImage":"star"},"content":{"type":"Text","properties":{"text":"Inserted tab $id"}}}""",
                )
            }
        }

        // List.nestedFillScroll.json (#34) - a template List with maxHeight:infinity nested in
        // fixed-height fill ZStacks. onAppear loads 30 rows so the list overflows its viewport;
        // the test is whether an upward swipe scrolls it.
        ActionUIModel.registerActionHandler("repro.nested.load") { _, windowUUID, _, _, _ ->
            val rows = (1..30).map { listOf("Row $it", "detail $it") }
            ActionUIModel.setElementRows(windowUUID = windowUUID, viewID = 320, rows = rows)
        }

        // List.overlaidHiddenScroll.json (#34) - a section-switcher shape: a visible
        // template List (320) with a HIDDEN sibling List (420) overlaid on top of it in the same
        // ZStack. Both get 30 rows; the test is whether a swipe scrolls the VISIBLE list (it must,
        // once a hidden subtree stops intercepting touch).
        ActionUIModel.registerActionHandler("repro.overlaid.load") { _, windowUUID, _, _, _ ->
            val rows = (1..30).map { listOf("Row $it", "detail $it") }
            ActionUIModel.setElementRows(windowUUID = windowUUID, viewID = 320, rows = rows)
            ActionUIModel.setElementRows(windowUUID = windowUUID, viewID = 420, rows = rows)
        }

        // View.disabledReactive.json (#33) - runtime disabled reactivity. Save (viewID 10) is
        // authored disabled:true; Enable/Disable Save write its `disabled` property so a re-enabled
        // Save fires. The container (viewID 20) is authored disabled:true with a child Button
        // (viewID 21); "Toggle container" flips the container's disabled so the child follows
        // SwiftUI's AND-down narrowing (a disabled ancestor keeps the child disabled).
        ActionUIModel.registerActionHandler("reactive.save") { _, _, _, _, _ ->
            Toast.makeText(this, "Save fired!", Toast.LENGTH_SHORT).show()
        }
        ActionUIModel.registerActionHandler("reactive.child") { _, _, _, _, _ ->
            Toast.makeText(this, "Child fired!", Toast.LENGTH_SHORT).show()
        }
        ActionUIModel.registerActionHandler("reactive.enable") { _, windowUUID, _, _, _ ->
            ActionUIModel.setElementProperty(windowUUID = windowUUID, viewID = 10, propertyName = "disabled", value = false)
        }
        ActionUIModel.registerActionHandler("reactive.disable") { _, windowUUID, _, _, _ ->
            ActionUIModel.setElementProperty(windowUUID = windowUUID, viewID = 10, propertyName = "disabled", value = true)
        }
        ActionUIModel.registerActionHandler("reactive.toggleAncestor") { _, windowUUID, _, _, _ ->
            val current = ActionUIModel.getElementProperty(
                windowUUID = windowUUID, viewID = 20, propertyName = "disabled"
            ) as? Boolean ?: true
            ActionUIModel.setElementProperty(windowUUID = windowUUID, viewID = 20, propertyName = "disabled", value = !current)
        }

        ActionUIModel.setDefaultActionHandler { actionID, _, viewID, _, _ ->
            Toast.makeText(this, "Default handler: '$actionID' (viewID=$viewID)", Toast.LENGTH_SHORT).show()
        }

        // Image.assetName.json - the host image registry that resolves Apple
        // asset-catalog names (assetName / assetImage / imageName) to
        // res/drawable, composing both mechanisms: the explicit map first
        // ("ActionUI Logo" is a free-form name an Android resource cannot
        // carry), then the aui_* discovery convention ("Star Badge" ->
        // aui_star_badge, kept through shrinking by the library's keep rule).
        val explicitImages = imageRegistryOf("ActionUI Logo" to R.drawable.actionui_logo)
        val discoveredImages = DiscoveringImageRegistry(this)
        ActionUI.defaultImageRegistry = ActionUIImageRegistry { name ->
            explicitImages.drawableFor(name) ?: discoveredImages.drawableFor(name)
        }

        enableEdgeToEdge()
        setContent {
            ActionUIAndroidTheme {
                DemoApp()
            }
        }
    }

    /**
     * Forwards an incoming deep link (the `actionui` scheme declared in the
     * manifest) to every composed element carrying `openURLActionID` - the
     * Android analog of the system invoking SwiftUI's `.onOpenURL`. The
     * activity is `singleTop`, so a link tapped while the demo is frontmost
     * lands here rather than relaunching it (View.actionHooks.json).
     */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        // The address is input from outside the app (another app, a web page): only the one
        // the manifest's filter names is passed on, checked here too in case the filter grows.
        val link = intent.data ?: return
        if (link.scheme == "actionui" && link.host == "hooks") {
            ActionUIModel.onOpenURL(link.toString())
        }
    }
}

/**
 * Top-level demo shell: a native JSON picker (start screen) that lists the
 * bundled `.json` examples in `assets/` and renders the selected one. Mirrors the
 * Swift test app's selector-then-view flow; see [JsonSelectorScreen].
 *
 * The picker -> detail routing is a real Navigation Compose [NavHost], not a
 * `selected`-state swap, so that a `NavigationStack` (or `NavigationSplitView`)
 * *inside* the rendered JSON nests correctly under the system back button.
 * Nested NavHosts coordinate through the shared `OnBackPressedDispatcher`: the
 * inner (JSON) stack - composed deeper - takes back priority and pops its own
 * push levels first, and this host only returns to the picker once that inner
 * stack is at its root. A `BackHandler` placed above the JSON would instead
 * shadow it (it registers in a `DisposableEffect`, after the inner NavHost
 * registers during composition), jumping straight to the picker from any depth -
 * the bug this structure fixes. See [ExampleDetailScreen].
 */
@Composable
fun DemoApp() {
    val context = LocalContext.current
    // The synthetic RenderSource + SafeArea-fullscreen entries lead; the bundled assets follow (sorted).
    // The full-bleed SafeArea JSON is reached only via its fullscreen entry and hidden from the normal
    // (Scaffold-framed) list, where an edge-to-edge content cannot show its safe-area behavior.
    val files = remember {
        listOf(RENDER_SOURCE_DEMO_LABEL, SAFE_AREA_FULLSCREEN_LABEL) +
            listJsonAssets(context).filterNot { it.equals(SAFE_AREA_FULLSCREEN_ASSET, ignoreCase = true) }
    }
    val navController = rememberNavController()

    NavHost(navController = navController, startDestination = DEMO_PICKER_ROUTE) {
        composable(DEMO_PICKER_ROUTE) {
            JsonSelectorScreen(
                files = files,
                onSelect = {
                    if (it == SAFE_AREA_FULLSCREEN_LABEL) navController.navigate(DEMO_FULLSCREEN_ROUTE)
                    else navController.navigate(DEMO_DETAIL_ROUTE_PREFIX + Uri.encode(it))
                },
                modifier = Modifier.fillMaxSize(),
            )
        }
        composable(
            route = DEMO_DETAIL_ROUTE_PREFIX + "{$DEMO_ASSET_ARG}",
            arguments = listOf(navArgument(DEMO_ASSET_ARG) { type = NavType.StringType }),
        ) { entry ->
            ExampleDetailScreen(
                assetPath = entry.arguments?.getString(DEMO_ASSET_ARG).orEmpty(),
                onBack = { navController.popBackStack() },
                modifier = Modifier.fillMaxSize(),
            )
        }
        // Fullscreen route: renders ActionUI JSON edge-to-edge with NO Scaffold / top bar / outer scroll, so
        // its ignoresSafeArea / safeAreaInset reach the real screen edges (status bar / cutout / gesture nav).
        composable(DEMO_FULLSCREEN_ROUTE) {
            ExampleFullscreenScreen(
                assetPath = SAFE_AREA_FULLSCREEN_ASSET,
                onBack = { navController.popBackStack() },
            )
        }
    }
}

private const val DEMO_PICKER_ROUTE = "demo/picker"
private const val DEMO_DETAIL_ROUTE_PREFIX = "demo/detail/"
private const val DEMO_FULLSCREEN_ROUTE = "demo/fullscreen"
private const val DEMO_ASSET_ARG = "asset"
const val SAFE_AREA_FULLSCREEN_LABEL: String = "SafeArea (fullscreen)"
private const val SAFE_AREA_FULLSCREEN_ASSET: String = "SafeArea.fullscreen.json"
