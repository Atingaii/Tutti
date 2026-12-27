package cn.sparkon.tutti.ui.terminal

import android.graphics.Paint
import android.graphics.Path
import android.graphics.Typeface
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.res.ResourcesCompat
import androidx.core.graphics.withSave
import cn.sparkon.tutti.R
import sh.kettu.kit.terminal.TerminalCell
import sh.kettu.kit.terminal.TerminalCursorStyle
import sh.kettu.kit.terminal.TerminalEmulator
import sh.kettu.kit.terminal.TerminalRenderSnapshot
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min

// ============================================================================
// 原生 Canvas 单元格网格终端渲染器（像素对齐、CJK/符号防溢格、框线矢量绘制）
// ============================================================================

/** 终端视口计算出的逻辑行列尺寸。 */
data class TerminalGridSize(
    val cols: Int,
    val rows: Int,
)

/** 终端视口度量计算工具（纯函数，支持 JVM 单元测试）。 */
object TerminalGridMetrics {
    /**
     * 依据容器像素宽高、内边距与单字符单元格尺寸，计算精确可容纳的 `(cols, rows)` 并约束在合法范围内。
     */
    fun calculateGridSize(
        widthPx: Float,
        heightPx: Float,
        padHorizontalPx: Float,
        padVerticalPx: Float,
        cellWidthPx: Float,
        cellHeightPx: Float,
    ): TerminalGridSize {
        if (cellWidthPx <= 0f || cellHeightPx <= 0f) {
            return TerminalGridSize(TerminalEmulator.DEFAULT_COLS, TerminalEmulator.DEFAULT_ROWS)
        }
        val availWidth = (widthPx - padHorizontalPx * 2f).coerceAtLeast(0f)
        val availHeight = (heightPx - padVerticalPx * 2f).coerceAtLeast(0f)
        if (availWidth <= 0f || availHeight <= 0f) {
            return TerminalGridSize(TerminalEmulator.DEFAULT_COLS, TerminalEmulator.DEFAULT_ROWS)
        }
        val rawCols = floor(availWidth / cellWidthPx).toInt()
        val rawRows = floor(availHeight / cellHeightPx).toInt()
        return TerminalGridSize(
            cols = TerminalEmulator.clampCols(rawCols),
            rows = TerminalEmulator.clampRows(rawRows),
        )
    }

    /** 判断某 Unicode 码点是否由内置矢量引擎绘制（框线字符与块元素，避免精简字体缺字或错位）。 */
    fun isVectorBoxOrBlock(codePoint: Int): Boolean {
        if (codePoint in 0x2580..0x259F) return true
        return when (codePoint) {
            0x2500, 0x2501, 0x2502, 0x2503,
            0x2504, 0x2505, 0x2506, 0x2507,
            0x2508, 0x2509, 0x250A, 0x250B,
            0x250C, 0x250F, 0x2510, 0x2513,
            0x2514, 0x2517, 0x2518, 0x251B,
            0x251C, 0x2523, 0x2524, 0x252B,
            0x252C, 0x2533, 0x2534, 0x253B,
            0x253C, 0x254B,
            0x2550, 0x2551, 0x2554, 0x2557,
            0x255A, 0x255D, 0x2560, 0x2563,
            0x2566, 0x2569, 0x256C,
            0x256D, 0x256E, 0x256F, 0x2570,
            0x2574, 0x2575, 0x2576, 0x2577,
            0x2578, 0x2579, 0x257A, 0x257B,
            -> true
            else -> false
        }
    }
}

/** Font selection result for drawing a single terminal cell. */
internal enum class TerminalGlyphFont {
    PRIMARY,
    NERD_FONT_ICON,
    NERD_FONT_POWERLINE,
}

/**
 * Codepoint classification and fallback selection for bundled Symbols Nerd Font Mono (v3.5.1).
 *
 * Pure JVM helper so fallback routing is verified without Android instrumentation.
 */
internal object TerminalNerdFontFallback {
    /** Returns true for Private Use Area codepoints covered by Symbols Nerd Font Mono v3.5.1. */
    fun isNerdFontPuaCodePoint(codePoint: Int): Boolean = when (codePoint) {
        in 0xE000..0xE00A, // Pomicons
        in 0xE0A0..0xE0A3, // Powerline symbols
        in 0xE0B0..0xE0C8, // Powerline & Powerline Extra dividers
        0xE0CA,
        in 0xE0CC..0xE0D2,
        0xE0D4,
        in 0xE0D6..0xE0D7,
        in 0xE200..0xE2A9, // Font Awesome Extension
        in 0xE300..0xE3E3, // Weather Icons
        in 0xE5FA..0xE6BB, // Seti-UI + Custom
        in 0xE700..0xE958, // Devicons
        in 0xEA60..0xEA88, // Codicons
        in 0xEA8A..0xEA8C,
        in 0xEA8F..0xEAC7,
        0xEAC9,
        in 0xEACC..0xEB09,
        in 0xEB0B..0xEB4E,
        in 0xEB50..0xEC5E,
        in 0xEC60..0xEC84,
        in 0xED00..0xEFCF, // Font Awesome
        in 0xF000..0xF385, // Font Awesome + Font Logos
        in 0xF400..0xF533, // Octicons
        in 0xF0001..0xF1AF0, // Material Design Icons (Supplementary PUA-A)
        -> true
        else -> false
    }

    /** Returns true for full-height Powerline divider glyphs that should span the entire cell. */
    fun isPowerlineSeparatorCodePoint(codePoint: Int): Boolean = when (codePoint) {
        in 0xE0B0..0xE0C8,
        0xE0CA,
        in 0xE0CC..0xE0D2,
        0xE0D4,
        in 0xE0D6..0xE0D7,
        -> true
        else -> false
    }

    /**
     * Non-PUA symbol codepoints bundled in Symbols Nerd Font Mono (IEC Power Symbols and
     * Powerline angle ornaments) used only when the primary font chain lacks a glyph.
     */
    fun isNerdFontSupplementalSymbol(codePoint: Int): Boolean = when (codePoint) {
        in 0x23FB..0x23FE, // IEC Power Symbols
        0x2B58, // Heavy Circle
        in 0x276C..0x2771, // Angle bracket ornaments
        -> true
        else -> false
    }

    /**
     * Selects whether a cell's text should be drawn with the primary monospace paint or the
     * bundled Symbols Nerd Font Mono fallback paint.
     *
     * When using the default bundled monospace font (`primaryHasCustomTypeface == false`),
     * Nerd Font PUA codepoints route directly to the fallback font without probing system fonts.
     * When a custom theme font is active, `primaryHasGlyph` is consulted first so a user-provided
     * patched Nerd Font keeps its own glyphs.
     */
    fun resolveGlyphFont(
        text: String,
        hasNerdFont: Boolean,
        primaryHasCustomTypeface: Boolean,
        primaryHasGlyph: () -> Boolean,
    ): TerminalGlyphFont {
        if (!hasNerdFont || text.isEmpty()) return TerminalGlyphFont.PRIMARY
        val cp = Character.codePointAt(text, 0)
        val charCount = Character.charCount(cp)
        if (text.length != charCount &&
            !(text.length == charCount + 1 && text[charCount].code == 0xFE0E)
        ) {
            return TerminalGlyphFont.PRIMARY
        }
        if (isNerdFontPuaCodePoint(cp)) {
            if (primaryHasCustomTypeface && primaryHasGlyph()) {
                return TerminalGlyphFont.PRIMARY
            }
            return if (isPowerlineSeparatorCodePoint(cp)) {
                TerminalGlyphFont.NERD_FONT_POWERLINE
            } else {
                TerminalGlyphFont.NERD_FONT_ICON
            }
        }
        if (isNerdFontSupplementalSymbol(cp) && !primaryHasGlyph()) {
            return TerminalGlyphFont.NERD_FONT_ICON
        }
        return TerminalGlyphFont.PRIMARY
    }
}

private const val CARET_BG_ARGB: Int = 0xFFF2581B.toInt()
private const val CARET_FG_ARGB: Int = 0xFFFFFFFF.toInt()

/**
 * 基于 Jetpack Compose `Canvas` 的高性能终端屏幕视图。
 *
 * 特点：
 * - 按 `col * cellWidth` 严格锚定每个 1 列/2 列单元格，彻底杜绝混排字体度量漂移与软折行错位；
 * - 对 CJK、Emoji 与系统 fallback 符号在超出单元格宽度时自动水平适配缩放，防止横向叠字；
 * - 对框线字符（`╭─╮│╰╯` 等）与块元素（`█▀▄▌▐▛▜▘▝░▒▓` 等）执行矢量无缝绘制，彻底规避字体子集缺字；
 * - 自动根据容器像素尺寸与字号回调 `onGridSizeChanged(cols, rows)` 驱动远端 PTY resize；
 * - 支持竖直拖拽浏览历史 scrollback 以及长按复制当前可视屏幕文本。
 */
@Composable
internal fun TerminalCanvasView(
    snapshot: TerminalRenderSnapshot,
    fontSizeSp: Int,
    defaultBg: Color,
    defaultFg: Color,
    scrollOffset: Int,
    onScrollOffsetChange: (Int) -> Unit,
    onGridSizeChanged: (cols: Int, rows: Int) -> Unit,
    onCopyVisibleText: (String) -> Unit,
    modifier: Modifier = Modifier,
    onTap: (() -> Unit)? = null,
    caretBg: Color? = null,
    ansiRemap: Map<Int, Int> = emptyMap(),
    customTypeface: Typeface? = null,
) {
    val context = LocalContext.current
    val density = LocalDensity.current
    val padHorizontalPx = with(density) { 8.dp.toPx() }
    val padVerticalPx = with(density) { 6.dp.toPx() }
    val fontSizePx = with(density) { fontSizeSp.sp.toPx() }

    val monoTypeface = remember(context, customTypeface) {
        customTypeface
            ?: runCatching { ResourcesCompat.getFont(context, R.font.jetbrains_mono) }.getOrNull()
            ?: Typeface.MONOSPACE
    }
    val nerdFontTypeface = remember(context) {
        runCatching { ResourcesCompat.getFont(context, R.font.symbols_nerd_font_mono) }.getOrNull()
    }

    val metrics = remember(monoTypeface, fontSizePx) {
        measureTerminalFontMetrics(monoTypeface, fontSizePx)
    }

    val bgPaint = remember {
        Paint().apply {
            style = Paint.Style.FILL
            isAntiAlias = false
        }
    }
    val textPaint = remember(monoTypeface, fontSizePx) {
        Paint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG).apply {
            typeface = monoTypeface
            textSize = fontSizePx
            style = Paint.Style.FILL
        }
    }
    val nerdFontPaint = remember(nerdFontTypeface, fontSizePx) {
        nerdFontTypeface?.let { tf ->
            Paint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG).apply {
                typeface = tf
                textSize = fontSizePx
                style = Paint.Style.FILL
            }
        }
    }
    val nerdFontMetrics = remember(nerdFontPaint) {
        nerdFontPaint?.fontMetrics
    }
    val primaryGlyphCache = remember(monoTypeface) { HashMap<Int, Boolean>() }
    val strokePaint = remember {
        Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeCap = Paint.Cap.BUTT
            strokeJoin = Paint.Join.MITER
        }
    }
    val arcPath = remember { Path() }

    var containerSize by remember { mutableStateOf(IntSize.Zero) }
    var dragRemainderPx by remember { mutableFloatStateOf(0f) }

    val latestSnapshot by rememberUpdatedState(snapshot)
    val latestScrollOffset by rememberUpdatedState(scrollOffset)
    val latestOnScrollChange by rememberUpdatedState(onScrollOffsetChange)
    val latestOnGridChanged by rememberUpdatedState(onGridSizeChanged)
    val latestOnCopy by rememberUpdatedState(onCopyVisibleText)
    val latestOnTap by rememberUpdatedState(onTap)

    // 容器宽高或字号变化时重新计算精确 (cols, rows) 并上报
    LaunchedEffect(containerSize, metrics) {
        if (containerSize.width > 0 && containerSize.height > 0) {
            val size = TerminalGridMetrics.calculateGridSize(
                widthPx = containerSize.width.toFloat(),
                heightPx = containerSize.height.toFloat(),
                padHorizontalPx = padHorizontalPx,
                padVerticalPx = padVerticalPx,
                cellWidthPx = metrics.cellWidthPx,
                cellHeightPx = metrics.cellHeightPx,
            )
            latestOnGridChanged(size.cols, size.rows)
        }
    }

    val defaultBgArgb = defaultBg.toArgb()
    val defaultFgArgb = defaultFg.toArgb()
    val caretBgArgb = caretBg?.toArgb() ?: CARET_BG_ARGB

    Box(
        modifier = modifier
            .fillMaxSize()
            .onSizeChanged { containerSize = it }
            .pointerInput(metrics.cellHeightPx) {
                detectVerticalDragGestures(
                    onDragStart = { dragRemainderPx = 0f },
                    onDragEnd = { dragRemainderPx = 0f },
                    onDragCancel = { dragRemainderPx = 0f },
                ) { _, dragAmount ->
                    val snap = latestSnapshot
                    if (snap.usingAltScreen || snap.scrollbackSize <= 0) return@detectVerticalDragGestures
                    // 向下滑动（dragAmount > 0）拉出更早的历史行；向上滑动回到底部实时画面
                    dragRemainderPx += dragAmount
                    val step = metrics.cellHeightPx.coerceAtLeast(1f)
                    val deltaLines = (dragRemainderPx / step).toInt()
                    if (deltaLines != 0) {
                        dragRemainderPx -= deltaLines * step
                        val nextOffset = (latestScrollOffset + deltaLines).coerceIn(0, snap.scrollbackSize)
                        if (nextOffset != latestScrollOffset) {
                            latestOnScrollChange(nextOffset)
                        }
                    }
                }
            }
            .pointerInput(Unit) {
                detectTapGestures(
                    onTap = { latestOnTap?.invoke() },
                    onLongPress = {
                        val plain = latestSnapshot.toPlainText()
                        if (plain.isNotBlank()) {
                            latestOnCopy(plain)
                        }
                    },
                )
            },
    ) {
        Canvas(modifier = Modifier.fillMaxSize()) {
            drawIntoCanvas { composeCanvas ->
                val canvas = composeCanvas.nativeCanvas
                val viewW = size.width
                val viewH = size.height

                // 1. 填充终端底色
                bgPaint.color = defaultBgArgb
                canvas.drawRect(0f, 0f, viewW, viewH, bgPaint)

                val availW = (viewW - padHorizontalPx * 2f).coerceAtLeast(1f)
                val requiredW = snapshot.cols * metrics.cellWidthPx
                // 正常宽度下 1:1 使用原始字宽；极端窄屏或 resize 切换瞬间等比压缩以防裁掉右侧文字
                val drawCellW = if (requiredW > availW && snapshot.cols > 0) {
                    availW / snapshot.cols
                } else {
                    metrics.cellWidthPx
                }
                val isCompressedWidth = drawCellW < metrics.cellWidthPx - 0.05f
                val cellH = metrics.cellHeightPx
                val baselineDelta = metrics.baselineOffsetPx
                val thinStroke = max(1f, density.density * 1.1f)
                val thickStroke = max(2f, density.density * 2.1f)

                val showCaret = snapshot.scrollOffset == 0 &&
                    snapshot.cursorVisible &&
                    snapshot.cursorRow in 0 until snapshot.rows &&
                    snapshot.cursorCol in 0 until snapshot.cols

                val asciiRun = StringBuilder()

                for (r in 0 until snapshot.rows) {
                    val rowCells = snapshot.lines.getOrNull(r) ?: continue
                    val topY = padVerticalPx + r * cellH
                    if (topY > viewH) break
                    val bottomY = topY + cellH
                    val baselineY = topY + baselineDelta

                    // 2. 背景层：合并同色连续背景格减少 drawRect 调用，消除单元格缝隙
                    var bgRunStart = -1
                    var bgRunColor = defaultBgArgb
                    val colCount = min(rowCells.size, snapshot.cols)
                    for (c in 0 until colCount) {
                        val cell = rowCells[c]
                        val isCaretBlock = showCaret &&
                            snapshot.cursorStyle == TerminalCursorStyle.BLOCK &&
                            r == snapshot.cursorRow &&
                            (c == snapshot.cursorCol || (c == snapshot.cursorCol + 1 && cell.isContinuation))
                        val resolvedBg = if (isCaretBlock) {
                            caretBgArgb
                        } else {
                            resolveCellBg(cell, defaultFgArgb, defaultBgArgb, ansiRemap)
                        }
                        if (resolvedBg != bgRunColor) {
                            if (bgRunStart >= 0 && bgRunColor != defaultBgArgb) {
                                bgPaint.color = bgRunColor
                                canvas.drawRect(
                                    padHorizontalPx + bgRunStart * drawCellW,
                                    topY,
                                    ceil(padHorizontalPx + c * drawCellW),
                                    ceil(bottomY),
                                    bgPaint,
                                )
                            }
                            bgRunStart = if (resolvedBg != defaultBgArgb) c else -1
                            bgRunColor = resolvedBg
                        }
                    }
                    if (bgRunStart >= 0 && bgRunColor != defaultBgArgb) {
                        bgPaint.color = bgRunColor
                        canvas.drawRect(
                            padHorizontalPx + bgRunStart * drawCellW,
                            topY,
                            ceil(padHorizontalPx + colCount * drawCellW),
                            ceil(bottomY),
                            bgPaint,
                        )
                    }

                    // 3. 文本与矢量框线层
                    var c = 0
                    while (c < colCount) {
                        val cell = rowCells[c]
                        if (cell.isContinuation) {
                            c++
                            continue
                        }

                        val isCaretBlock = showCaret &&
                            snapshot.cursorStyle == TerminalCursorStyle.BLOCK &&
                            r == snapshot.cursorRow &&
                            (c == snapshot.cursorCol || (c == snapshot.cursorCol + 1 && cell.isContinuation))
                        val resolvedFg = if (isCaretBlock) {
                            CARET_FG_ARGB
                        } else {
                            resolveCellFg(cell, defaultFgArgb, defaultBgArgb, ansiRemap)
                        }
                        val cellX = padHorizontalPx + c * drawCellW
                        val spanW = drawCellW * cell.width.coerceAtLeast(1)

                        // 下划线与删除线独立绘制，确保空格带下划线也能正确显示
                        if (cell.underline && !cell.hidden) {
                            strokePaint.color = resolvedFg
                            strokePaint.strokeWidth = thinStroke
                            val uy = bottomY - max(1f, cellH * 0.1f)
                            canvas.drawLine(cellX, uy, cellX + spanW, uy, strokePaint)
                        }
                        if (cell.strike && !cell.hidden) {
                            strokePaint.color = resolvedFg
                            strokePaint.strokeWidth = thinStroke
                            val sy = topY + cellH * 0.52f
                            canvas.drawLine(cellX, sy, cellX + spanW, sy, strokePaint)
                        }

                        if (cell.hidden || cell.text.isEmpty() || cell.text == " ") {
                            c++
                            continue
                        }

                        // 矢量绘制框线与块元素
                        if (cell.text.length == 1 && TerminalGridMetrics.isVectorBoxOrBlock(cell.text[0].code)) {
                            drawVectorBoxOrBlock(
                                canvas = canvas,
                                codePoint = cell.text[0].code,
                                left = cellX,
                                top = topY,
                                width = spanW,
                                height = cellH,
                                colorArgb = resolvedFg,
                                thinStroke = thinStroke,
                                thickStroke = thickStroke,
                                fillPaint = bgPaint,
                                strokePaint = strokePaint,
                                path = arcPath,
                            )
                            c++
                            continue
                        }

                        // ASCII 快路径：连续同样式可打印 ASCII 一次性批绘制
                        if (!isCompressedWidth && !isCaretBlock && isFastAsciiCell(cell)) {
                            asciiRun.setLength(0)
                            val runStartCol = c
                            val runFlags = cell.flags and STYLE_TEXT_MASK
                            val runFg = resolvedFg
                            while (c < colCount) {
                                val cur = rowCells[c]
                                val curCaretBlock = showCaret &&
                                    snapshot.cursorStyle == TerminalCursorStyle.BLOCK &&
                                    r == snapshot.cursorRow &&
                                    c == snapshot.cursorCol
                                if (curCaretBlock || !isFastAsciiCell(cur)) break
                                if ((cur.flags and STYLE_TEXT_MASK) != runFlags) break
                                if (resolveCellFg(cur, defaultFgArgb, defaultBgArgb, ansiRemap) != runFg) break
                                // 若中间单元格带下划线或删除线，在此先补画装饰线
                                if (c > runStartCol) {
                                    val curX = padHorizontalPx + c * drawCellW
                                    if (cur.underline) {
                                        strokePaint.color = runFg
                                        strokePaint.strokeWidth = thinStroke
                                        val uy = bottomY - max(1f, cellH * 0.1f)
                                        canvas.drawLine(curX, uy, curX + drawCellW, uy, strokePaint)
                                    }
                                    if (cur.strike) {
                                        strokePaint.color = runFg
                                        strokePaint.strokeWidth = thinStroke
                                        val sy = topY + cellH * 0.52f
                                        canvas.drawLine(curX, sy, curX + drawCellW, sy, strokePaint)
                                    }
                                }
                                asciiRun.append(cur.text[0])
                                c++
                            }
                            applyTextPaintStyle(textPaint, runFg, cell.bold, cell.italic)
                            canvas.drawText(
                                asciiRun,
                                0,
                                asciiRun.length,
                                padHorizontalPx + runStartCol * drawCellW,
                                baselineY,
                                textPaint,
                            )
                            continue
                        }

                        // Built-in Symbols Nerd Font Mono fallback for PUA/Powerline icons
                        val glyphFont = TerminalNerdFontFallback.resolveGlyphFont(
                            text = cell.text,
                            hasNerdFont = nerdFontPaint != null && nerdFontMetrics != null,
                            primaryHasCustomTypeface = customTypeface != null,
                            primaryHasGlyph = {
                                val cp = Character.codePointAt(cell.text, 0)
                                primaryGlyphCache.getOrPut(cp) { textPaint.hasGlyph(cell.text) }
                            },
                        )
                        if (glyphFont != TerminalGlyphFont.PRIMARY && nerdFontPaint != null && nerdFontMetrics != null) {
                            nerdFontPaint.color = resolvedFg
                            val cp = Character.codePointAt(cell.text, 0)
                            val drawLen = Character.charCount(cp)
                            val measuredW = nerdFontPaint.measureText(cell.text, 0, drawLen)
                            val nerdTextH = (nerdFontMetrics.descent - nerdFontMetrics.ascent).coerceAtLeast(1f)
                            if (glyphFont == TerminalGlyphFont.NERD_FONT_POWERLINE) {
                                val scaleX = if (measuredW > 0f) spanW / measuredW else 1f
                                val scaleY = cellH / nerdTextH
                                canvas.withSave {
                                    translate(cellX, topY)
                                    scale(scaleX, scaleY)
                                    drawText(cell.text, 0, drawLen, 0f, -nerdFontMetrics.ascent, nerdFontPaint)
                                }
                            } else {
                                val uniformScale = if (measuredW > 0f) {
                                    min(1f, min(spanW / measuredW, cellH / nerdTextH))
                                } else {
                                    1f
                                }
                                val drawX = cellX + ((spanW - measuredW * uniformScale) / 2f).coerceAtLeast(0f)
                                val nerdMidY = (nerdFontMetrics.ascent + nerdFontMetrics.descent) * 0.5f
                                canvas.withSave {
                                    translate(drawX, topY + cellH * 0.5f)
                                    scale(uniformScale, uniformScale)
                                    drawText(cell.text, 0, drawLen, 0f, -nerdMidY, nerdFontPaint)
                                }
                            }
                            c += cell.width.coerceAtLeast(1)
                            continue
                        }

                        // 非 ASCII / CJK / Emoji / 特殊符号 / 压缩宽度：按单元格精确锚定并防溢格缩放
                        applyTextPaintStyle(textPaint, resolvedFg, cell.bold, cell.italic)
                        val measuredW = textPaint.measureText(cell.text)
                        if (measuredW > spanW * 1.02f && measuredW > 0f) {
                            val scaleX = spanW / measuredW
                            canvas.withSave {
                                translate(cellX, baselineY)
                                scale(scaleX, 1f)
                                drawText(cell.text, 0f, 0f, textPaint)
                            }
                        } else {
                            val dx = ((spanW - measuredW) / 2f).coerceAtLeast(0f)
                            canvas.drawText(cell.text, cellX + dx, baselineY, textPaint)
                        }
                        c += cell.width.coerceAtLeast(1)
                    }
                }

                // 4. 非实心块样式光标（下划线 / 竖线）
                if (showCaret && snapshot.cursorStyle != TerminalCursorStyle.BLOCK) {
                    val cx = padHorizontalPx + snapshot.cursorCol * drawCellW
                    val cy = padVerticalPx + snapshot.cursorRow * cellH
                    bgPaint.color = caretBgArgb
                    when (snapshot.cursorStyle) {
                        TerminalCursorStyle.UNDERLINE -> {
                            val barH = max(2f, density.density * 2f)
                            canvas.drawRect(cx, cy + cellH - barH, cx + drawCellW, cy + cellH, bgPaint)
                        }
                        TerminalCursorStyle.BAR -> {
                            val barW = max(2f, density.density * 2f)
                            canvas.drawRect(cx, cy, cx + barW, cy + cellH, bgPaint)
                        }
                        TerminalCursorStyle.BLOCK -> Unit
                    }
                }

                // 5. 历史回看滚动条指示器（仅在向上翻看 scrollback 时轻提示）
                if (!snapshot.usingAltScreen && snapshot.scrollbackSize > 0 && snapshot.scrollOffset > 0) {
                    val totalLines = snapshot.scrollbackSize + snapshot.rows
                    val trackH = (viewH - padVerticalPx * 2f).coerceAtLeast(1f)
                    val thumbH = max(24f, trackH * (snapshot.rows.toFloat() / totalLines.toFloat()))
                    val ratioFromTop = 1f - (snapshot.scrollOffset.toFloat() / snapshot.scrollbackSize.toFloat())
                    val thumbTop = padVerticalPx + (trackH - thumbH) * ratioFromTop
                    val barW = max(2.5f, density.density * 2.5f)
                    bgPaint.color = 0x66E6EAF0
                    canvas.drawRoundRect(
                        viewW - barW - 3f,
                        thumbTop,
                        viewW - 3f,
                        thumbTop + thumbH,
                        barW / 2f,
                        barW / 2f,
                        bgPaint,
                    )
                }
            }
        }
    }
}

private const val STYLE_TEXT_MASK: Int =
    TerminalCell.FLAG_BOLD or TerminalCell.FLAG_DIM or TerminalCell.FLAG_ITALIC or TerminalCell.FLAG_INVERSE

private data class TerminalFontMetrics(
    val cellWidthPx: Float,
    val cellHeightPx: Float,
    val baselineOffsetPx: Float,
)

private fun measureTerminalFontMetrics(typeface: Typeface, fontSizePx: Float): TerminalFontMetrics {
    val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG).apply {
        this.typeface = typeface
        this.textSize = fontSizePx
    }
    // 使用 10 个等宽参考字符取平均以减小亚像素舍入误差
    val cellW = max(4f, paint.measureText("MMMMMMMMMM") / 10f)
    val fm = paint.fontMetrics
    val textH = fm.descent - fm.ascent
    val rawLineH = textH + fm.leading
    val cellH = max(ceil(cellW * 1.45f), ceil(rawLineH * 1.16f))
    val baselineOffset = (cellH - textH) / 2f - fm.ascent
    return TerminalFontMetrics(
        cellWidthPx = cellW,
        cellHeightPx = cellH,
        baselineOffsetPx = baselineOffset,
    )
}

private fun isFastAsciiCell(cell: TerminalCell): Boolean {
    if (cell.width != 1 || cell.hidden || cell.text.length != 1) return false
    val code = cell.text[0].code
    return code in 0x21..0x7E
}

private fun remapAnsi(argb: Int, ansiRemap: Map<Int, Int>): Int =
    if (ansiRemap.isEmpty()) argb else ansiRemap[argb] ?: argb

private fun resolveCellFg(
    cell: TerminalCell,
    defaultFg: Int,
    defaultBg: Int,
    ansiRemap: Map<Int, Int> = emptyMap(),
): Int {
    val base = if (cell.inverse) {
        if (cell.bg == TerminalCell.DEFAULT_COLOR) defaultBg else remapAnsi(cell.bg, ansiRemap)
    } else {
        if (cell.fg == TerminalCell.DEFAULT_COLOR) defaultFg else remapAnsi(cell.fg, ansiRemap)
    }
    return if (cell.dim) multiplyAlpha(base, 0.58f) else base
}

private fun resolveCellBg(
    cell: TerminalCell,
    defaultFg: Int,
    defaultBg: Int,
    ansiRemap: Map<Int, Int> = emptyMap(),
): Int =
    if (cell.inverse) {
        if (cell.fg == TerminalCell.DEFAULT_COLOR) defaultFg else remapAnsi(cell.fg, ansiRemap)
    } else {
        if (cell.bg == TerminalCell.DEFAULT_COLOR) defaultBg else remapAnsi(cell.bg, ansiRemap)
    }

private fun multiplyAlpha(argb: Int, factor: Float): Int {
    val a = ((argb ushr 24) and 0xFF)
    val nextA = (a * factor).toInt().coerceIn(0, 255)
    return (nextA shl 24) or (argb and 0x00FFFFFF)
}

private fun applyTextPaintStyle(paint: Paint, fgArgb: Int, bold: Boolean, italic: Boolean) {
    paint.color = fgArgb
    paint.isFakeBoldText = bold
    paint.textSkewX = if (italic) -0.2f else 0f
}

/**
 * 矢量绘制常用 Box Drawing 与 Block Elements 字符，确保边框与 Claude Code 块元素 Logo
 * 横竖无缝对接、绝不因精简字体缺字或系统字体回退而错位变形。
 */
private fun drawVectorBoxOrBlock(
    canvas: android.graphics.Canvas,
    codePoint: Int,
    left: Float,
    top: Float,
    width: Float,
    height: Float,
    colorArgb: Int,
    thinStroke: Float,
    thickStroke: Float,
    fillPaint: Paint,
    strokePaint: Paint,
    path: Path,
) {
    val right = left + width
    val bottom = top + height
    val cx = left + width * 0.5f
    val cy = top + height * 0.5f

    // 1. 块元素（U+2580..U+259F，全 32 码点覆盖）
    if (codePoint in 0x2580..0x259F) {
        fillPaint.color = colorArgb
        when (codePoint) {
            0x2580 -> canvas.drawRect(left, top, ceil(right), ceil(cy), fillPaint) // ▀
            in 0x2581..0x2588 -> { // ▁..█ 下 1/8..8/8
                val frac = (codePoint - 0x2580) / 8f
                canvas.drawRect(left, bottom - height * frac, ceil(right), ceil(bottom), fillPaint)
            }
            in 0x2589..0x258F -> { // ▉..▏ 左 7/8..1/8
                val frac = (0x2590 - codePoint) / 8f
                canvas.drawRect(left, top, ceil(left + width * frac), ceil(bottom), fillPaint)
            }
            0x2590 -> canvas.drawRect(cx, top, ceil(right), ceil(bottom), fillPaint) // ▐
            0x2591 -> { // ░ 25% 阴影
                fillPaint.color = multiplyAlpha(colorArgb, 0.25f)
                canvas.drawRect(left, top, ceil(right), ceil(bottom), fillPaint)
            }
            0x2592 -> { // ▒ 50% 阴影
                fillPaint.color = multiplyAlpha(colorArgb, 0.50f)
                canvas.drawRect(left, top, ceil(right), ceil(bottom), fillPaint)
            }
            0x2593 -> { // ▓ 75% 阴影
                fillPaint.color = multiplyAlpha(colorArgb, 0.75f)
                canvas.drawRect(left, top, ceil(right), ceil(bottom), fillPaint)
            }
            0x2594 -> canvas.drawRect(left, top, ceil(right), ceil(top + height / 8f), fillPaint) // ▔
            0x2595 -> canvas.drawRect(right - width / 8f, top, ceil(right), ceil(bottom), fillPaint) // ▕
            in 0x2596..0x259F -> { // 四象限块 ▖▗▘▙▚▛▜▝▞▟（位掩码：TL=1, TR=2, BL=4, BR=8）
                val mask = QUADRANT_MASKS[codePoint - 0x2596]
                if ((mask and 1) != 0) canvas.drawRect(left, top, ceil(cx), ceil(cy), fillPaint)
                if ((mask and 2) != 0) canvas.drawRect(cx, top, ceil(right), ceil(cy), fillPaint)
                if ((mask and 4) != 0) canvas.drawRect(left, cy, ceil(cx), ceil(bottom), fillPaint)
                if ((mask and 8) != 0) canvas.drawRect(cx, cy, ceil(right), ceil(bottom), fillPaint)
            }
        }
        return
    }

    strokePaint.color = colorArgb

    // 2. 圆角框线（╭ ╮ ╯ ╰）
    if (codePoint in 0x256D..0x2570) {
        strokePaint.strokeWidth = thinStroke
        path.reset()
        when (codePoint) {
            0x256D -> { // ╭
                path.moveTo(cx, bottom)
                path.quadTo(cx, cy, right, cy)
            }
            0x256E -> { // ╮
                path.moveTo(left, cy)
                path.quadTo(cx, cy, cx, bottom)
            }
            0x256F -> { // ╯
                path.moveTo(left, cy)
                path.quadTo(cx, cy, cx, top)
            }
            0x2570 -> { // ╰
                path.moveTo(cx, top)
                path.quadTo(cx, cy, right, cy)
            }
        }
        canvas.drawPath(path, strokePaint)
        return
    }

    // 3. 虚线横竖（┄ ┅ ┆ ┇ ┈ ┉ ┊ ┋）
    if (codePoint in 0x2504..0x250B) {
        val heavy = (codePoint and 1) == 1
        strokePaint.strokeWidth = if (heavy) thickStroke else thinStroke
        val horizontal = codePoint == 0x2504 || codePoint == 0x2505 || codePoint == 0x2508 || codePoint == 0x2509
        val segments = if (codePoint <= 0x2507) 3 else 4
        if (horizontal) {
            val step = width / segments
            for (s in 0 until segments) {
                val x0 = left + s * step
                canvas.drawLine(x0, cy, x0 + step * 0.62f, cy, strokePaint)
            }
        } else {
            val step = height / segments
            for (s in 0 until segments) {
                val y0 = top + s * step
                canvas.drawLine(cx, y0, cx, y0 + step * 0.62f, strokePaint)
            }
        }
        return
    }

    // 4. 双线框（═ ║ ╔ ╗ ╚ ╝ ╠ ╣ ╦ ╩ ╬）
    if (codePoint in 0x2550..0x256C) {
        strokePaint.strokeWidth = thinStroke
        val gap = max(thinStroke * 1.4f, min(width, height) * 0.14f)
        val xL = cx - gap * 0.5f
        val xR = cx + gap * 0.5f
        val yT = cy - gap * 0.5f
        val yB = cy + gap * 0.5f
        when (codePoint) {
            0x2550 -> { // ═
                canvas.drawLine(left, yT, right, yT, strokePaint)
                canvas.drawLine(left, yB, right, yB, strokePaint)
            }
            0x2551 -> { // ║
                canvas.drawLine(xL, top, xL, bottom, strokePaint)
                canvas.drawLine(xR, top, xR, bottom, strokePaint)
            }
            0x2554 -> { // ╔
                canvas.drawLine(xL, yT, right, yT, strokePaint)
                canvas.drawLine(xL, yT, xL, bottom, strokePaint)
                canvas.drawLine(xR, yB, right, yB, strokePaint)
                canvas.drawLine(xR, yB, xR, bottom, strokePaint)
            }
            0x2557 -> { // ╗
                canvas.drawLine(left, yT, xR, yT, strokePaint)
                canvas.drawLine(xR, yT, xR, bottom, strokePaint)
                canvas.drawLine(left, yB, xL, yB, strokePaint)
                canvas.drawLine(xL, yB, xL, bottom, strokePaint)
            }
            0x255A -> { // ╚
                canvas.drawLine(xL, top, xL, yB, strokePaint)
                canvas.drawLine(xL, yB, right, yB, strokePaint)
                canvas.drawLine(xR, top, xR, yT, strokePaint)
                canvas.drawLine(xR, yT, right, yT, strokePaint)
            }
            0x255D -> { // ╝
                canvas.drawLine(xR, top, xR, yB, strokePaint)
                canvas.drawLine(left, yB, xR, yB, strokePaint)
                canvas.drawLine(xL, top, xL, yT, strokePaint)
                canvas.drawLine(left, yT, xL, yT, strokePaint)
            }
            0x2560 -> { // ╠
                canvas.drawLine(xL, top, xL, bottom, strokePaint)
                canvas.drawLine(xR, top, xR, yT, strokePaint)
                canvas.drawLine(xR, yT, right, yT, strokePaint)
                canvas.drawLine(xR, yB, right, yB, strokePaint)
                canvas.drawLine(xR, yB, xR, bottom, strokePaint)
            }
            0x2563 -> { // ╣
                canvas.drawLine(xR, top, xR, bottom, strokePaint)
                canvas.drawLine(xL, top, xL, yT, strokePaint)
                canvas.drawLine(left, yT, xL, yT, strokePaint)
                canvas.drawLine(left, yB, xL, yB, strokePaint)
                canvas.drawLine(xL, yB, xL, bottom, strokePaint)
            }
            0x2566 -> { // ╦
                canvas.drawLine(left, yT, right, yT, strokePaint)
                canvas.drawLine(left, yB, xL, yB, strokePaint)
                canvas.drawLine(xL, yB, xL, bottom, strokePaint)
                canvas.drawLine(xR, yB, right, yB, strokePaint)
                canvas.drawLine(xR, yB, xR, bottom, strokePaint)
            }
            0x2569 -> { // ╩
                canvas.drawLine(left, yB, right, yB, strokePaint)
                canvas.drawLine(left, yT, xL, yT, strokePaint)
                canvas.drawLine(xL, top, xL, yT, strokePaint)
                canvas.drawLine(xR, yT, right, yT, strokePaint)
                canvas.drawLine(xR, top, xR, yT, strokePaint)
            }
            0x256C -> { // ╬
                canvas.drawLine(left, yT, xL, yT, strokePaint)
                canvas.drawLine(xL, top, xL, yT, strokePaint)
                canvas.drawLine(xR, top, xR, yT, strokePaint)
                canvas.drawLine(xR, yT, right, yT, strokePaint)
                canvas.drawLine(left, yB, xL, yB, strokePaint)
                canvas.drawLine(xL, yB, xL, bottom, strokePaint)
                canvas.drawLine(xR, yB, xR, bottom, strokePaint)
                canvas.drawLine(xR, yB, right, yB, strokePaint)
            }
        }
        return
    }

    // 5. 单细线与粗线（按方向位掩码绘制：左=1, 右=2, 上=4, 下=8, 粗线=16）
    val spec = SINGLE_BOX_SPEC[codePoint] ?: return
    val heavy = (spec and 16) != 0
    val sw = if (heavy) thickStroke else thinStroke
    strokePaint.strokeWidth = sw
    val half = sw * 0.5f
    val hasLeft = (spec and 1) != 0
    val hasRight = (spec and 2) != 0
    val hasUp = (spec and 4) != 0
    val hasDown = (spec and 8) != 0

    if (hasLeft && hasRight) {
        canvas.drawLine(left, cy, right, cy, strokePaint)
    } else if (hasLeft) {
        canvas.drawLine(left, cy, cx + half, cy, strokePaint)
    } else if (hasRight) {
        canvas.drawLine(cx - half, cy, right, cy, strokePaint)
    }

    if (hasUp && hasDown) {
        canvas.drawLine(cx, top, cx, bottom, strokePaint)
    } else if (hasUp) {
        canvas.drawLine(cx, top, cx, cy + half, strokePaint)
    } else if (hasDown) {
        canvas.drawLine(cx, cy - half, cx, bottom, strokePaint)
    }
}

/** 四象限块（U+2596..U+259F）对应的象限位掩码（TL=1, TR=2, BL=4, BR=8）。 */
private val QUADRANT_MASKS = intArrayOf(
    4,          // 2596 ▖ BL
    8,          // 2597 ▗ BR
    1,          // 2598 ▘ TL
    1 or 4 or 8,// 2599 ▙ TL+BL+BR
    1 or 8,     // 259A ▚ TL+BR
    1 or 2 or 4,// 259B ▛ TL+TR+BL
    1 or 2 or 8,// 259C ▜ TL+TR+BR
    2,          // 259D ▝ TR
    2 or 4,     // 259E ▞ TR+BL
    2 or 4 or 8,// 259F ▟ TR+BL+BR
)

/** 单细线/粗线框字符方向掩码表（L=1, R=2, U=4, D=8, HEAVY=16）。 */
private val SINGLE_BOX_SPEC: Map<Int, Int> = mapOf(
    0x2500 to (1 or 2),                 // ─
    0x2501 to (1 or 2 or 16),           // ━
    0x2502 to (4 or 8),                 // │
    0x2503 to (4 or 8 or 16),           // ┃
    0x250C to (2 or 8),                 // ┌
    0x250F to (2 or 8 or 16),           // ┏
    0x2510 to (1 or 8),                 // ┐
    0x2513 to (1 or 8 or 16),           // ┓
    0x2514 to (2 or 4),                 // └
    0x2517 to (2 or 4 or 16),           // ┗
    0x2518 to (1 or 4),                 // ┘
    0x251B to (1 or 4 or 16),           // ┛
    0x251C to (2 or 4 or 8),            // ├
    0x2523 to (2 or 4 or 8 or 16),      // ┣
    0x2524 to (1 or 4 or 8),            // ┤
    0x252B to (1 or 4 or 8 or 16),      // ┫
    0x252C to (1 or 2 or 8),            // ┬
    0x2533 to (1 or 2 or 8 or 16),      // ┳
    0x2534 to (1 or 2 or 4),            // ┴
    0x253B to (1 or 2 or 4 or 16),      // ┻
    0x253C to (1 or 2 or 4 or 8),       // ┼
    0x254B to (1 or 2 or 4 or 8 or 16), // ╋
    0x2574 to 1,                        // ╴
    0x2575 to 4,                        // ╵
    0x2576 to 2,                        // ╶
    0x2577 to 8,                        // ╷
    0x2578 to (1 or 16),                // ╸
    0x2579 to (4 or 16),                // ╹
    0x257A to (2 or 16),                // ╺
    0x257B to (8 or 16),                // ╻
)
