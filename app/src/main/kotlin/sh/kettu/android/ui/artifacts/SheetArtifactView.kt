package cn.sparkon.tutti.ui.artifacts

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import sh.kettu.kit.model.KettuLink
import sh.kettu.kit.model.SheetAddress
import sh.kettu.kit.model.SheetCellStyle
import sh.kettu.kit.model.Workbook
import sh.kettu.kit.model.WorkbookSheet
import kotlin.math.max

/** Parses `#RGB`, `#RRGGBB`, or `#AARRGGBB` hex colors safely; returns null for unknown values. */
internal fun parseArtifactHexColor(raw: String?): Color? {
    val clean = raw?.trim()?.removePrefix("#") ?: return null
    if (clean.isEmpty()) return null
    val hex = when (clean.length) {
        3 -> buildString {
            append("FF")
            for (c in clean) {
                append(c)
                append(c)
            }
        }
        6 -> "FF$clean"
        8 -> clean
        else -> return null
    }
    val argb = hex.toLongOrNull(16) ?: return null
    return Color(argb)
}

/**
 * Native Compose spreadsheet viewer for `sheet` (`workbook.json`) artifacts.
 * Renders a scrollable column/row grid with headers, styles, merges, formula bar, and sheet tabs.
 */
@Composable
internal fun SheetArtifactView(
    workbook: Workbook,
    initialRange: KettuLink.Artifact.Place.Range? = null,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    if (workbook.sheets.isEmpty()) {
        Box(modifier.background(colors.app), contentAlignment = Alignment.Center) {
            Text(
                text = KettuStrings.t("Empty workbook"),
                style = KettuType.body,
                color = colors.ink3,
            )
        }
        return
    }

    val initialSheetIdx = remember(workbook, initialRange) {
        val target = initialRange?.sheet?.trim()
        if (!target.isNullOrEmpty()) {
            val idx = workbook.sheets.indexOfFirst { it.name.equals(target, ignoreCase = true) }
            if (idx >= 0) idx else 0
        } else {
            0
        }
    }
    var selectedSheetIdx by remember(workbook, initialRange) { mutableIntStateOf(initialSheetIdx) }
    val activeSheet = workbook.sheets[selectedSheetIdx.coerceIn(0, workbook.sheets.lastIndex)]

    val initialSelectedCell = remember(activeSheet, initialRange) {
        val parsed = initialRange?.range?.let { Workbook.parseRange(it) }
        if (parsed != null) SheetAddress(parsed.startRow, parsed.startCol) else null
    }
    var selectedCell by remember(selectedSheetIdx, initialRange) { mutableStateOf(initialSelectedCell) }

    val (rowCount, colCount) = remember(activeSheet) {
        val (r, c) = activeSheet.gridSize(minRows = 12, minCols = 6)
        r.coerceAtMost(500) to c.coerceAtMost(64)
    }
    val colWidths = remember(activeSheet, colCount) {
        List(colCount) { col ->
            val letter = Workbook.columnName(col)
            val explicit = activeSheet.columns[letter]
            ((explicit ?: 112).coerceIn(56, 260)).dp
        }
    }
    val (mergeOrigins, mergeCovered) = remember(activeSheet) { activeSheet.buildMergeIndex() }
    val hScroll = rememberScrollState()
    val gutterWidth = 44.dp

    Column(modifier = modifier.background(colors.app)) {
        // Formula / value inspection bar
        SheetFormulaBar(
            sheet = activeSheet,
            selected = selectedCell,
        )
        HorizontalDivider(color = colors.line, thickness = 0.5.dp)

        // Sticky column header strip synchronized with horizontal grid scroll
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(30.dp)
                .background(colors.subtle),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(
                modifier = Modifier
                    .width(gutterWidth)
                    .fillMaxHeight()
                    .drawBehind {
                        drawLine(colors.line, Offset(size.width, 0f), Offset(size.width, size.height), 1f)
                    },
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(icon = KettuIcon.Table, size = 12.dp, tint = colors.faint)
            }
            Row(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxHeight()
                    .horizontalScroll(hScroll),
            ) {
                for (col in 0 until colCount) {
                    val isSelectedCol = selectedCell?.col == col
                    Box(
                        modifier = Modifier
                            .width(colWidths[col])
                            .fillMaxHeight()
                            .background(if (isSelectedCol) colors.primaryBg else Color.Transparent)
                            .drawBehind {
                                drawLine(colors.line, Offset(size.width, 0f), Offset(size.width, size.height), 1f)
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            text = Workbook.columnName(col),
                            style = KettuType.tag.copy(
                                fontSize = 11.5.sp,
                                fontWeight = FontWeight.SemiBold,
                            ),
                            color = if (isSelectedCol) colors.primaryInk else colors.ink3,
                            maxLines = 1,
                        )
                    }
                }
            }
        }
        HorizontalDivider(color = colors.line, thickness = 0.5.dp)

        // Scrollable spreadsheet rows
        LazyColumn(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth(),
        ) {
            items(count = rowCount, key = { it }) { rowIdx ->
                val rowHeight = remember(activeSheet, rowIdx) {
                    val explicit = activeSheet.rows[(rowIdx + 1).toString()]
                    ((explicit ?: 32).coerceIn(26, 140)).dp
                }
                val isSelectedRow = selectedCell?.row == rowIdx
                val freezeRow = (activeSheet.freeze?.rows ?: 0) > 0 && rowIdx + 1 == activeSheet.freeze?.rows
                val bottomDividerColor = if (freezeRow) colors.lineStrong else colors.lineSubtle

                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(rowHeight)
                        .drawBehind {
                            drawLine(
                                color = bottomDividerColor,
                                start = Offset(0f, size.height),
                                end = Offset(size.width, size.height),
                                strokeWidth = if (freezeRow) 2f else 1f,
                            )
                        },
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    // Row number gutter
                    Box(
                        modifier = Modifier
                            .width(gutterWidth)
                            .fillMaxHeight()
                            .background(if (isSelectedRow) colors.primaryBg else colors.subtle)
                            .drawBehind {
                                drawLine(colors.line, Offset(size.width, 0f), Offset(size.width, size.height), 1f)
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            text = "${rowIdx + 1}",
                            style = KettuType.tag.tabular.copy(fontSize = 11.sp),
                            color = if (isSelectedRow) colors.primaryInk else colors.ink3,
                            maxLines = 1,
                        )
                    }

                    // Data cells scrolling horizontally in lockstep with column headers
                    Row(
                        modifier = Modifier
                            .weight(1f)
                            .fillMaxHeight()
                            .horizontalScroll(hScroll),
                    ) {
                        var col = 0
                        while (col < colCount) {
                            val addr = SheetAddress(rowIdx, col)
                            val merge = mergeOrigins[addr]
                            if (addr in mergeCovered) {
                                // Covered by a vertical merge from an earlier row: keep horizontal alignment intact.
                                val parentMerge = activeSheet.parsedMerges.firstOrNull { addr in it }
                                val coverOriginStyle = parentMerge?.let {
                                    activeSheet.resolveCellStyle(it.startRow, it.startCol, workbook.styles)
                                }
                                val spanCols = if (parentMerge != null && col == parentMerge.startCol) {
                                    (parentMerge.endCol - col + 1).coerceAtMost(colCount - col)
                                } else {
                                    1
                                }
                                val spanWidth = sumWidths(colWidths, col, spanCols)
                                val fillColor = parseArtifactHexColor(coverOriginStyle?.fill) ?: Color.Transparent
                                Box(
                                    modifier = Modifier
                                        .width(spanWidth)
                                        .fillMaxHeight()
                                        .background(fillColor)
                                        .drawBehind {
                                            drawLine(
                                                colors.lineSubtle,
                                                Offset(size.width, 0f),
                                                Offset(size.width, size.height),
                                                1f,
                                            )
                                        }
                                        .clickable {
                                            if (parentMerge != null) {
                                                selectedCell = SheetAddress(parentMerge.startRow, parentMerge.startCol)
                                            }
                                        },
                                )
                                col += spanCols
                                continue
                            }

                            val spanCols = if (merge != null) {
                                (merge.endCol - col + 1).coerceAtMost(colCount - col)
                            } else {
                                1
                            }
                            val cellWidth = sumWidths(colWidths, col, spanCols)
                            val cell = activeSheet.cells[addr.a1()]
                            val style = activeSheet.resolveCellStyle(rowIdx, col, workbook.styles)
                            val isSelected = selectedCell == addr

                            SheetGridCell(
                                text = cell?.displayText().orEmpty(),
                                isNumeric = cell?.isNumeric() == true,
                                style = style,
                                isSelected = isSelected,
                                width = cellWidth,
                                onClick = { selectedCell = addr },
                            )
                            col += spanCols
                        }
                    }
                }
            }
        }

        // Bottom sheet tab strip + optional charts indicator
        HorizontalDivider(color = colors.line, thickness = 0.5.dp)
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(colors.subtle)
                .horizontalScroll(rememberScrollState())
                .padding(horizontal = 10.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            workbook.sheets.forEachIndexed { idx, sheet ->
                val active = idx == selectedSheetIdx
                val shape = RoundedCornerShape(8.dp)
                Box(
                    modifier = Modifier
                        .clip(shape)
                        .background(if (active) colors.card else Color.Transparent)
                        .border(
                            width = if (active) 0.75.dp else 0.dp,
                            color = if (active) colors.lineStrong else Color.Transparent,
                            shape = shape,
                        )
                        .clickable { selectedSheetIdx = idx }
                        .padding(horizontal = 12.dp, vertical = 6.dp),
                ) {
                    Text(
                        text = sheet.name,
                        style = KettuType.facts.copy(
                            fontSize = 13.sp,
                            fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                        ),
                        color = if (active) colors.ink else colors.ink3,
                        maxLines = 1,
                    )
                }
            }
            if (activeSheet.charts.isNotEmpty()) {
                Spacer(Modifier.width(4.dp))
                Row(
                    modifier = Modifier
                        .clip(RoundedCornerShape(999.dp))
                        .background(colors.card)
                        .border(0.5.dp, colors.line, RoundedCornerShape(999.dp))
                        .padding(horizontal = 8.dp, vertical = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Chart, size = 12.dp, tint = colors.ink3)
                    Text(
                        text = KettuStrings.tf("%lld charts", activeSheet.charts.size),
                        style = KettuType.tag,
                        color = colors.ink3,
                    )
                }
            }
        }
    }
}

@Composable
private fun SheetFormulaBar(
    sheet: WorkbookSheet,
    selected: SheetAddress?,
) {
    val colors = Palette.colors
    val addrLabel = selected?.a1() ?: "—"
    val cell = selected?.let { sheet.cells[it.a1()] }
    val display = cell?.displayText().orEmpty()
    val formula = cell?.formula?.takeIf { it.isNotBlank() }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(colors.card)
            .padding(horizontal = 12.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Box(
            modifier = Modifier
                .clip(RoundedCornerShape(6.dp))
                .background(colors.subtle)
                .border(0.5.dp, colors.line, RoundedCornerShape(6.dp))
                .padding(horizontal = 8.dp, vertical = 3.dp),
        ) {
            Text(
                text = addrLabel,
                style = KettuType.code.copy(fontSize = 12.sp, fontWeight = FontWeight.SemiBold),
                color = if (selected != null) colors.ink else colors.ink3,
                maxLines = 1,
            )
        }
        SelectionContainer(modifier = Modifier.weight(1f)) {
            Column(verticalArrangement = Arrangement.spacedBy(1.dp)) {
                if (formula != null) {
                    Text(
                        text = formula,
                        style = KettuType.code.copy(fontSize = 12.sp),
                        color = colors.control,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                Text(
                    text = when {
                        selected == null -> KettuStrings.t("Tap a cell to inspect its value or formula")
                        display.isEmpty() -> KettuStrings.t("Empty cell")
                        else -> display
                    },
                    style = KettuType.facts.copy(fontSize = 13.sp),
                    color = if (selected == null || display.isEmpty()) colors.ink3 else colors.ink,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

@Composable
private fun SheetGridCell(
    text: String,
    isNumeric: Boolean,
    style: SheetCellStyle?,
    isSelected: Boolean,
    width: Dp,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val fillColor = parseArtifactHexColor(style?.fill)
        ?: if (isSelected) colors.primaryBg.copy(alpha = 0.35f) else Color.Transparent
    val textColor = parseArtifactHexColor(style?.color) ?: colors.ink
    val textAlign = when (style?.align?.lowercase()) {
        "center" -> TextAlign.Center
        "right" -> TextAlign.End
        "left" -> TextAlign.Start
        else -> if (isNumeric) TextAlign.End else TextAlign.Start
    }
    val boxAlign = when (style?.valign?.lowercase()) {
        "top" -> when (textAlign) {
            TextAlign.End -> Alignment.TopEnd
            TextAlign.Center -> Alignment.TopCenter
            else -> Alignment.TopStart
        }
        "bottom" -> when (textAlign) {
            TextAlign.End -> Alignment.BottomEnd
            TextAlign.Center -> Alignment.BottomCenter
            else -> Alignment.BottomStart
        }
        else -> when (textAlign) {
            TextAlign.End -> Alignment.CenterEnd
            TextAlign.Center -> Alignment.Center
            else -> Alignment.CenterStart
        }
    }
    val decoration = when {
        style?.underline == true && style.strike == true -> TextDecoration.combine(
            listOf(TextDecoration.Underline, TextDecoration.LineThrough),
        )
        style?.underline == true -> TextDecoration.Underline
        style?.strike == true -> TextDecoration.LineThrough
        else -> TextDecoration.None
    }
    val fontSizeSp = (style?.size?.toFloat()?.coerceIn(9f, 22f) ?: 12.5f).sp
    val baseBorderColor = colors.lineSubtle
    val borderTop = style?.borderTop?.let { parseArtifactHexColor(it.color) ?: colors.lineStrong }
    val borderRight = style?.borderRight?.let { parseArtifactHexColor(it.color) ?: colors.lineStrong }
    val borderBottom = style?.borderBottom?.let { parseArtifactHexColor(it.color) ?: colors.lineStrong }
    val borderLeft = style?.borderLeft?.let { parseArtifactHexColor(it.color) ?: colors.lineStrong }

    Box(
        modifier = Modifier
            .width(width)
            .fillMaxHeight()
            .background(fillColor)
            .drawBehind {
                drawLine(borderRight ?: baseBorderColor, Offset(size.width, 0f), Offset(size.width, size.height), if (borderRight != null) 2f else 1f)
                if (borderTop != null) drawLine(borderTop, Offset(0f, 0f), Offset(size.width, 0f), 2f)
                if (borderBottom != null) drawLine(borderBottom, Offset(0f, size.height), Offset(size.width, size.height), 2f)
                if (borderLeft != null) drawLine(borderLeft, Offset(0f, 0f), Offset(0f, size.height), 2f)
            }
            .then(if (isSelected) Modifier.border(1.5.dp, colors.control) else Modifier)
            .clickable(onClick = onClick)
            .padding(horizontal = 7.dp, vertical = 3.dp),
        contentAlignment = boxAlign,
    ) {
        if (text.isNotEmpty()) {
            Text(
                text = text,
                style = KettuType.facts.tabular.copy(
                    fontSize = fontSizeSp,
                    fontWeight = if (style?.bold == true) FontWeight.SemiBold else FontWeight.Normal,
                    fontStyle = if (style?.italic == true) FontStyle.Italic else FontStyle.Normal,
                    textDecoration = decoration,
                    lineHeight = (fontSizeSp.value * 1.28f).sp,
                ),
                color = textColor,
                textAlign = textAlign,
                maxLines = if (style?.wrap == true) 6 else 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}

private fun sumWidths(colWidths: List<Dp>, startCol: Int, count: Int): Dp {
    var total = 0.dp
    val end = max(startCol, (startCol + count).coerceAtMost(colWidths.size))
    for (c in startCol until end) {
        total += colWidths[c]
    }
    return total
}
