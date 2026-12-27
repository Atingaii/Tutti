package sh.kettu.kit.model

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.longOrNull
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.double
import sh.kettu.kit.core.int
import sh.kettu.kit.core.str
import kotlin.math.floor
import kotlin.math.max

/**
 * Native workbook model for `sheet` artifacts (`workbook.json`, format 1).
 * Supports named and inline styles, range formats, scalar and rich cells, merges, freeze panes,
 * column/row sizing, filters, and chart metadata.
 */
sealed class SheetCellValue {
    data class Text(val value: String) : SheetCellValue()
    data class Number(val value: Double) : SheetCellValue()
    data class Bool(val value: Boolean) : SheetCellValue()
    data object Empty : SheetCellValue()

    fun formatPlain(): String = when (this) {
        is Text -> value
        is Number -> {
            if (value.isFinite() && floor(value) == value && value >= Long.MIN_VALUE && value <= Long.MAX_VALUE) {
                value.toLong().toString()
            } else {
                value.toString()
            }
        }
        is Bool -> if (value) "TRUE" else "FALSE"
        Empty -> ""
    }
}

data class SheetBorderSide(
    val style: String,
    val color: String? = null,
)

data class SheetCellStyle(
    val bold: Boolean? = null,
    val italic: Boolean? = null,
    val underline: Boolean? = null,
    val strike: Boolean? = null,
    val color: String? = null,
    val fill: String? = null,
    val size: Double? = null,
    val font: String? = null,
    val align: String? = null,
    val valign: String? = null,
    val wrap: Boolean? = null,
    val format: String? = null,
    val borderTop: SheetBorderSide? = null,
    val borderRight: SheetBorderSide? = null,
    val borderBottom: SheetBorderSide? = null,
    val borderLeft: SheetBorderSide? = null,
) {
    fun mergedWith(overlay: SheetCellStyle): SheetCellStyle = SheetCellStyle(
        bold = overlay.bold ?: bold,
        italic = overlay.italic ?: italic,
        underline = overlay.underline ?: underline,
        strike = overlay.strike ?: strike,
        color = overlay.color ?: color,
        fill = overlay.fill ?: fill,
        size = overlay.size ?: size,
        font = overlay.font ?: font,
        align = overlay.align ?: align,
        valign = overlay.valign ?: valign,
        wrap = overlay.wrap ?: wrap,
        format = overlay.format ?: format,
        borderTop = overlay.borderTop ?: borderTop,
        borderRight = overlay.borderRight ?: borderRight,
        borderBottom = overlay.borderBottom ?: borderBottom,
        borderLeft = overlay.borderLeft ?: borderLeft,
    )
}

data class SheetCell(
    val value: SheetCellValue = SheetCellValue.Empty,
    val formula: String? = null,
    val styleName: String? = null,
    val inlineStyle: SheetCellStyle? = null,
) {
    fun displayText(): String {
        val plain = value.formatPlain()
        return if (plain.isNotEmpty() || formula == null) plain else formula
    }

    fun isNumeric(): Boolean = value is SheetCellValue.Number
}

data class SheetFormat(
    val range: String,
    val parsedRange: SheetRange?,
    val styleName: String? = null,
    val inlineStyle: SheetCellStyle? = null,
)

data class SheetFreeze(
    val rows: Int = 0,
    val columns: Int = 0,
)

data class SheetFilterRule(
    val op: String,
    val value: String,
)

sealed class SheetFilterColumn {
    data class Values(val values: List<String>, val blank: Boolean = false) : SheetFilterColumn()
    data class Rules(val rules: List<SheetFilterRule>, val and: Boolean = false) : SheetFilterColumn()
}

data class SheetFilter(
    val range: String,
    val columns: Map<String, SheetFilterColumn> = emptyMap(),
)

data class SheetChart(
    val type: String,
    val data: String,
    val by: String = "columns",
    val title: String? = null,
    val at: String,
    val width: Int? = null,
    val height: Int? = null,
    val legend: Boolean? = null,
)

/** 0-based row and column coordinate. */
data class SheetAddress(val row: Int, val col: Int) {
    fun a1(): String = "${Workbook.columnName(col)}${row + 1}"
}

/** Inclusive 0-based rectangular cell range. */
data class SheetRange(
    val startRow: Int,
    val startCol: Int,
    val endRow: Int,
    val endCol: Int,
) {
    val rowSpan: Int get() = endRow - startRow + 1
    val colSpan: Int get() = endCol - startCol + 1

    operator fun contains(addr: SheetAddress): Boolean =
        addr.row in startRow..endRow && addr.col in startCol..endCol
}

data class WorkbookSheet(
    val name: String,
    val cells: Map<String, SheetCell> = emptyMap(),
    val columns: Map<String, Int> = emptyMap(),
    val rows: Map<String, Int> = emptyMap(),
    val merges: List<String> = emptyList(),
    val freeze: SheetFreeze? = null,
    val formats: List<SheetFormat> = emptyList(),
    val filter: SheetFilter? = null,
    val charts: List<SheetChart> = emptyList(),
) {
    val parsedMerges: List<SheetRange> = merges.mapNotNull { Workbook.parseRange(it) }

    /** Computes grid row and column counts covering all cells, merges, and explicit sizes. */
    fun gridSize(minRows: Int = 1, minCols: Int = 1): Pair<Int, Int> {
        var maxRow = minRows - 1
        var maxCol = minCols - 1
        for (ref in cells.keys) {
            val addr = Workbook.parseCellAddress(ref) ?: continue
            if (addr.row > maxRow) maxRow = addr.row
            if (addr.col > maxCol) maxCol = addr.col
        }
        for (m in parsedMerges) {
            if (m.endRow > maxRow) maxRow = m.endRow
            if (m.endCol > maxCol) maxCol = m.endCol
        }
        for (colKey in columns.keys) {
            val idx = Workbook.columnIndex(colKey)
            if (idx != null && idx > maxCol) maxCol = idx
        }
        for (rowKey in rows.keys) {
            val rowNum = rowKey.toIntOrNull()
            if (rowNum != null && rowNum - 1 > maxRow) maxRow = rowNum - 1
        }
        return (max(maxRow + 1, minRows)) to (max(maxCol + 1, minCols))
    }

    /** Resolves effective cell style by layering matching range formats under the cell's own style. */
    fun resolveCellStyle(row: Int, col: Int, namedStyles: Map<String, SheetCellStyle>): SheetCellStyle? {
        val addr = SheetAddress(row, col)
        var acc: SheetCellStyle? = null
        for (fmt in formats) {
            val r = fmt.parsedRange ?: continue
            if (addr in r) {
                val resolved = fmt.styleName?.let { namedStyles[it] } ?: fmt.inlineStyle
                if (resolved != null) {
                    acc = acc?.mergedWith(resolved) ?: resolved
                }
            }
        }
        val cell = cells[addr.a1()]
        if (cell != null) {
            val resolved = cell.styleName?.let { namedStyles[it] } ?: cell.inlineStyle
            if (resolved != null) {
                acc = acc?.mergedWith(resolved) ?: resolved
            }
        }
        return acc
    }

    /** Returns merge origin map (top-left -> range) and the set of non-origin covered addresses. */
    fun buildMergeIndex(): Pair<Map<SheetAddress, SheetRange>, Set<SheetAddress>> {
        val origins = LinkedHashMap<SheetAddress, SheetRange>(parsedMerges.size)
        val covered = HashSet<SheetAddress>()
        for (m in parsedMerges) {
            val origin = SheetAddress(m.startRow, m.startCol)
            origins[origin] = m
            for (r in m.startRow..m.endRow) {
                for (c in m.startCol..m.endCol) {
                    if (r != m.startRow || c != m.startCol) {
                        covered.add(SheetAddress(r, c))
                    }
                }
            }
        }
        return origins to covered
    }
}

data class Workbook(
    val title: String? = null,
    val styles: Map<String, SheetCellStyle> = emptyMap(),
    val sheets: List<WorkbookSheet> = emptyList(),
) {
    companion object {
        private val CELL_REF_RE = Regex("^([A-Za-z]{1,3})(\\d+)$")
        private val COL_LETTERS_RE = Regex("^[A-Za-z]{1,3}$")

        /** Converts a 0-based column index into A1 column letters (`0 -> "A"`, `26 -> "AA"`). */
        fun columnName(index: Int): String {
            if (index < 0) return ""
            var n = index + 1
            val sb = StringBuilder()
            while (n > 0) {
                val rem = (n - 1) % 26
                sb.append(('A'.code + rem).toChar())
                n = (n - 1) / 26
            }
            return sb.reverse().toString()
        }

        /** Converts A1 column letters into a 0-based column index (`"A" -> 0`, `"AA" -> 26`). */
        fun columnIndex(letters: String): Int? {
            val trimmed = letters.trim()
            if (!COL_LETTERS_RE.matches(trimmed)) return null
            var result = 0
            for (ch in trimmed.uppercase()) {
                result = result * 26 + (ch.code - 'A'.code + 1)
            }
            return result - 1
        }

        /** Parses an A1 cell address (e.g. `"B12"`) into a 0-based [SheetAddress]. */
        fun parseCellAddress(ref: String): SheetAddress? {
            val m = CELL_REF_RE.matchEntire(ref.trim()) ?: return null
            val col = columnIndex(m.groupValues[1]) ?: return null
            val rowNum = m.groupValues[2].toIntOrNull() ?: return null
            if (rowNum < 1) return null
            return SheetAddress(row = rowNum - 1, col = col)
        }

        /** Parses an A1 range (e.g. `"A1:C5"` or `"B2"`) into a normalized [SheetRange]. */
        fun parseRange(range: String): SheetRange? {
            val parts = range.trim().split(':')
            if (parts.isEmpty() || parts.size > 2) return null
            val start = parseCellAddress(parts[0]) ?: return null
            val end = if (parts.size == 2) parseCellAddress(parts[1]) ?: return null else start
            return SheetRange(
                startRow = minOf(start.row, end.row),
                startCol = minOf(start.col, end.col),
                endRow = maxOf(start.row, end.row),
                endCol = maxOf(start.col, end.col),
            )
        }

        /** Parses a `workbook.json` string into a [Workbook]. Throws on malformed root JSON. */
        fun parse(jsonText: String): Workbook {
            val root = ModelJson.parseToJsonElement(jsonText) as? JsonObject
                ?: throw IllegalArgumentException("Workbook JSON must be an object")
            val title = root.str("title")
            val styles = parseStylesMap(root["styles"] as? JsonObject)
            val sheetsArr = root["sheets"] as? JsonArray
                ?: throw IllegalArgumentException("Workbook JSON missing sheets array")
            val sheets = sheetsArr.mapNotNull { el ->
                (el as? JsonObject)?.let(::parseSheet)
            }
            return Workbook(title = title, styles = styles, sheets = sheets)
        }

        private fun parseStylesMap(obj: JsonObject?): Map<String, SheetCellStyle> {
            if (obj == null) return emptyMap()
            val out = LinkedHashMap<String, SheetCellStyle>(obj.size)
            for ((k, v) in obj) {
                val styleObj = v as? JsonObject ?: continue
                out[k] = parseStyle(styleObj)
            }
            return out
        }

        private fun parseBorderSide(el: JsonElement?): SheetBorderSide? {
            val obj = el as? JsonObject ?: return null
            val style = obj.str("style") ?: return null
            return SheetBorderSide(style = style, color = obj.str("color"))
        }

        private fun parseStyle(obj: JsonObject): SheetCellStyle {
            val border = obj["border"] as? JsonObject
            return SheetCellStyle(
                bold = obj.bool("bold"),
                italic = obj.bool("italic"),
                underline = obj.bool("underline"),
                strike = obj.bool("strike"),
                color = obj.str("color"),
                fill = obj.str("fill"),
                size = obj.double("size"),
                font = obj.str("font"),
                align = obj.str("align"),
                valign = obj.str("valign"),
                wrap = obj.bool("wrap"),
                format = obj.str("format"),
                borderTop = parseBorderSide(border?.get("top")),
                borderRight = parseBorderSide(border?.get("right")),
                borderBottom = parseBorderSide(border?.get("bottom")),
                borderLeft = parseBorderSide(border?.get("left")),
            )
        }

        private fun parseCellValue(el: JsonElement?): SheetCellValue {
            if (el == null || el is JsonNull) return SheetCellValue.Empty
            val prim = el as? JsonPrimitive ?: return SheetCellValue.Empty
            if (prim.isString) return SheetCellValue.Text(prim.content)
            prim.booleanOrNull?.let { return SheetCellValue.Bool(it) }
            prim.doubleOrNull?.let { return SheetCellValue.Number(it) }
            prim.longOrNull?.let { return SheetCellValue.Number(it.toDouble()) }
            return SheetCellValue.Text(prim.content)
        }

        private fun parseCellInput(el: JsonElement): SheetCell? {
            if (el is JsonNull) return null
            if (el is JsonPrimitive) {
                if (el.isString && el.content.startsWith("=")) {
                    return SheetCell(value = SheetCellValue.Empty, formula = el.content)
                }
                return SheetCell(value = parseCellValue(el))
            }
            val obj = el as? JsonObject ?: return null
            val formula = obj.str("f")
            val value = parseCellValue(obj["v"])
            val sEl = obj["s"]
            val styleName = (sEl as? JsonPrimitive)?.takeIf { it.isString }?.content
            val inlineStyle = (sEl as? JsonObject)?.let(::parseStyle)
            return SheetCell(
                value = value,
                formula = formula,
                styleName = styleName,
                inlineStyle = inlineStyle,
            )
        }

        private fun parseSheet(obj: JsonObject): WorkbookSheet {
            val name = obj.str("name").orEmpty().ifBlank { "Sheet" }
            val rawCells = obj["cells"] as? JsonObject
            val cells = LinkedHashMap<String, SheetCell>(rawCells?.size ?: 0)
            if (rawCells != null) {
                for ((k, v) in rawCells) {
                    val normalizedKey = k.trim().uppercase()
                    parseCellInput(v)?.let { cells[normalizedKey] = it }
                }
            }
            val columns = LinkedHashMap<String, Int>()
            (obj["columns"] as? JsonObject)?.forEach { (k, v) ->
                val width = (v as? JsonPrimitive)?.doubleOrNull?.toInt()
                if (width != null && width > 0) columns[k.trim().uppercase()] = width
            }
            val rows = LinkedHashMap<String, Int>()
            (obj["rows"] as? JsonObject)?.forEach { (k, v) ->
                val height = (v as? JsonPrimitive)?.doubleOrNull?.toInt()
                if (height != null && height > 0) rows[k.trim()] = height
            }
            val merges = (obj["merges"] as? JsonArray)?.mapNotNull { el ->
                (el as? JsonPrimitive)?.takeIf { it.isString }?.content?.takeIf { it.isNotBlank() }
            }.orEmpty()
            val freezeObj = obj["freeze"] as? JsonObject
            val freeze = freezeObj?.let {
                SheetFreeze(
                    rows = (it.int("rows") ?: 0).coerceAtLeast(0),
                    columns = (it.int("columns") ?: 0).coerceAtLeast(0),
                )
            }
            val formats = (obj["formats"] as? JsonArray)?.mapNotNull { el ->
                val fo = el as? JsonObject ?: return@mapNotNull null
                val range = fo.str("range") ?: return@mapNotNull null
                val sEl = fo["style"]
                val styleName = (sEl as? JsonPrimitive)?.takeIf { it.isString }?.content
                val inlineStyle = (sEl as? JsonObject)?.let(::parseStyle)
                SheetFormat(
                    range = range,
                    parsedRange = parseRange(range),
                    styleName = styleName,
                    inlineStyle = inlineStyle,
                )
            }.orEmpty()
            val filter = (obj["filter"] as? JsonObject)?.let(::parseFilter)
            val charts = (obj["charts"] as? JsonArray)?.mapNotNull { el ->
                val co = el as? JsonObject ?: return@mapNotNull null
                val type = co.str("type") ?: return@mapNotNull null
                val data = co.str("data") ?: return@mapNotNull null
                val at = co.str("at") ?: return@mapNotNull null
                SheetChart(
                    type = type,
                    data = data,
                    by = co.str("by") ?: "columns",
                    title = co.str("title"),
                    at = at,
                    width = co.int("width"),
                    height = co.int("height"),
                    legend = co.bool("legend"),
                )
            }.orEmpty()
            return WorkbookSheet(
                name = name,
                cells = cells,
                columns = columns,
                rows = rows,
                merges = merges,
                freeze = freeze,
                formats = formats,
                filter = filter,
                charts = charts,
            )
        }

        private fun parseFilter(obj: JsonObject): SheetFilter? {
            val range = obj.str("range") ?: return null
            val cols = LinkedHashMap<String, SheetFilterColumn>()
            (obj["columns"] as? JsonObject)?.forEach { (colKey, colEl) ->
                val colObj = colEl as? JsonObject ?: return@forEach
                val valuesArr = colObj["values"] as? JsonArray
                if (valuesArr != null) {
                    val values = valuesArr.mapNotNull { (it as? JsonPrimitive)?.content }
                    cols[colKey.uppercase()] = SheetFilterColumn.Values(
                        values = values,
                        blank = colObj.bool("blank") == true,
                    )
                } else {
                    val rulesArr = colObj["rules"] as? JsonArray ?: return@forEach
                    val rules = rulesArr.mapNotNull { ruleEl ->
                        val ro = ruleEl as? JsonObject ?: return@mapNotNull null
                        val op = ro.str("op") ?: return@mapNotNull null
                        val value = (ro["value"] as? JsonPrimitive)?.content ?: return@mapNotNull null
                        SheetFilterRule(op = op, value = value)
                    }
                    cols[colKey.uppercase()] = SheetFilterColumn.Rules(
                        rules = rules,
                        and = colObj.bool("and") == true,
                    )
                }
            }
            return SheetFilter(range = range, columns = cols)
        }
    }
}
