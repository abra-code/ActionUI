package com.abracode.actionui.Helpers.Chart

/*
 Rows parsed once per (column, type) pair: the port of ActionUI/Core/Helpers/Chart/
 ChartTypedColumns.swift. A null cell is missing or did not parse. The raw rows are kept for text
 with "$N" references.
*/

internal class ChartTypedColumns(val rows: List<List<String>>, refs: List<ChartColumnRef>) {
    private val cells: Map<ChartColumnRef, List<ChartScalar?>> = refs.associateWith { ref ->
        rows.map { row -> if (ref.index < row.size) parse(row[ref.index], ref.type) else null }
    }

    val rowCount: Int get() = rows.size

    fun scalar(row: Int, ref: ChartColumnRef): ChartScalar? = cells[ref]?.getOrNull(row)

    companion object {
        fun parse(cell: String, type: ChartColumnType): ChartScalar? = when (type) {
            ChartColumnType.string -> ChartScalar.string(cell)
            ChartColumnType.number -> ChartText.parseDouble(ChartText.trimmedSpaces(cell))?.let { ChartScalar.number(it) }
            ChartColumnType.integer -> ChartText.parseInt(ChartText.trimmedSpaces(cell))?.let { ChartScalar.integer(it) }
            ChartColumnType.date -> ChartDates8601.parseDate(cell)?.let { ChartScalar.date(it) }
        }
    }
}
