package sh.kettu.kit.terminal

import sh.kettu.kit.model.TerminalFlow

// ============================================================================
// 完整 VT100 / VT220 / xterm-256color / Windows ConPTY 终端仿真引擎
// ============================================================================

/** 终端光标形状（对应 DECSCUSR `CSI n SP q`）。 */
enum class TerminalCursorStyle {
    BLOCK,
    UNDERLINE,
    BAR,
}

/**
 * 终端网格中的单个不可变单元格。
 *
 * - `width == 1`：普通单宽字符；
 * - `width == 2`：双宽字符（CJK/全角/Emoji）的左半主格；
 * - `width == 0`：双宽字符的右半续格占位（渲染时跳过，不重复绘制）。
 * - `fg` / `bg` 为 ARGB 颜色值，`DEFAULT_COLOR (0)` 表示使用终端默认前景/背景色。
 */
data class TerminalCell(
    val text: String = " ",
    val width: Int = 1,
    val fg: Int = DEFAULT_COLOR,
    val bg: Int = DEFAULT_COLOR,
    val flags: Int = 0,
) {
    val bold: Boolean get() = (flags and FLAG_BOLD) != 0
    val dim: Boolean get() = (flags and FLAG_DIM) != 0
    val italic: Boolean get() = (flags and FLAG_ITALIC) != 0
    val underline: Boolean get() = (flags and FLAG_UNDERLINE) != 0
    val inverse: Boolean get() = (flags and FLAG_INVERSE) != 0
    val hidden: Boolean get() = (flags and FLAG_HIDDEN) != 0
    val strike: Boolean get() = (flags and FLAG_STRIKE) != 0

    val isContinuation: Boolean get() = width == 0

    companion object {
        /** 未显式指定颜色（使用终端默认前景或背景色）。 */
        const val DEFAULT_COLOR: Int = 0

        const val FLAG_BOLD: Int = 1 shl 0
        const val FLAG_DIM: Int = 1 shl 1
        const val FLAG_ITALIC: Int = 1 shl 2
        const val FLAG_UNDERLINE: Int = 1 shl 3
        const val FLAG_INVERSE: Int = 1 shl 4
        const val FLAG_HIDDEN: Int = 1 shl 5
        const val FLAG_STRIKE: Int = 1 shl 6

        /** 共享默认空白单元格，减少高频擦除时的对象分配。 */
        val EMPTY = TerminalCell(text = " ", width = 1, fg = DEFAULT_COLOR, bg = DEFAULT_COLOR, flags = 0)

        /** 共享默认宽字符续格占位。 */
        val CONTINUATION = TerminalCell(text = "", width = 0, fg = DEFAULT_COLOR, bg = DEFAULT_COLOR, flags = 0)
    }
}

/**
 * 供 UI 渲染层无锁读取的终端视口不可变快照。
 */
data class TerminalRenderSnapshot(
    val cols: Int,
    val rows: Int,
    val lines: List<Array<TerminalCell>>,
    val cursorRow: Int,
    val cursorCol: Int,
    val cursorVisible: Boolean,
    val cursorStyle: TerminalCursorStyle,
    val usingAltScreen: Boolean,
    val applicationCursorKeys: Boolean,
    val bracketedPasteMode: Boolean,
    val synchronizedOutput: Boolean,
    val scrollbackSize: Int,
    val scrollOffset: Int,
    val hasReceivedOutput: Boolean,
    val revision: Long,
) {
    /** 将当前视口可见内容拼接为纯文本（去掉每行尾部空白与末尾多余空行，用于复制或单测）。 */
    fun toPlainText(): String {
        val raw = lines.map { row ->
            val sb = StringBuilder(row.size)
            for (cell in row) {
                if (!cell.isContinuation) {
                    sb.append(cell.text)
                }
            }
            sb.toString().trimEnd()
        }
        var lastNonEmpty = raw.lastIndex
        while (lastNonEmpty >= 0 && raw[lastNonEmpty].isEmpty()) {
            lastNonEmpty--
        }
        return if (lastNonEmpty < 0) "" else raw.subList(0, lastNonEmpty + 1).joinToString("\n")
    }
}

/**
 * 线程安全的 VT100 / xterm-256color 终端仿真器。
 *
 * 完整支持 Windows ConPTY、Claude Code（Ink/React TUI）、vim、htop 等交互式终端程序：
 * - 真实二维 `cols × rows` 屏幕缓冲区、主/备双屏（`?47`/`?1047`/`?1049`）与最多 10,000 行 Scrollback；
 * - 完整 VT500 转义状态机（ESC / `ESC ( X` 字符集 / CSI 私有与中间字节分离 / OSC / DCS / APC / PM / SOS）；
 * - 完整光标定位（CUP/HVP/CUU/CUD/CUF/CUB/CNL/CPL/CHA/VPA/IND/NEL/RI/DECSC/DECRC）与编辑（ED/EL/ECH/ICH/DCH/IL/DL/SU/SD/REP/DECSTBM）；
 * - 行末延迟换行（pendingWrap）、宽字符（CJK/全角/Emoji）双格占位与碰撞清理、组合字符/VS16/ZWJ 聚合；
 * - 跨分片 UTF-16 代理对保护与 UTF-8 字节流解码入口；
 * - `DEC 2026` 同步输出状态跟踪（防止 TUI 帧撕裂）与 `DECCKM` 应用光标键状态暴露。
 */
class TerminalEmulator(
    initialCols: Int = DEFAULT_COLS,
    initialRows: Int = DEFAULT_ROWS,
    private val maxScrollback: Int = TerminalFlow.SCROLLBACK,
) {
    private enum class ParserState {
        GROUND,
        ESC,
        ESC_INTERMEDIATE,
        CSI,
        OSC,
        OSC_ESC,
        STRING_IGNORE,
        STRING_IGNORE_ESC,
    }

    private enum class Charset {
        ASCII,
        DEC_SPECIAL_GRAPHICS,
    }

    private class ScreenLine(
        var cells: Array<TerminalCell>,
        var wrapped: Boolean = false,
    )

    private data class SavedCursorState(
        val row: Int,
        val col: Int,
        val pendingWrap: Boolean,
        val fg: Int,
        val bg: Int,
        val flags: Int,
        val originMode: Boolean,
        val autoWrapMode: Boolean,
        val g0Charset: Charset,
        val g1Charset: Charset,
        val activeG1: Boolean,
    )

    var cols: Int = clampCols(initialCols)
        private set
    var rows: Int = clampRows(initialRows)
        private set

    var cursorRow: Int = 0
        private set
    var cursorCol: Int = 0
        private set
    var cursorVisible: Boolean = true
        private set
    var cursorStyle: TerminalCursorStyle = TerminalCursorStyle.BLOCK
        private set
    var applicationCursorKeys: Boolean = false
        private set
    var bracketedPasteMode: Boolean = false
        private set
    var usingAltScreen: Boolean = false
        private set
    var isSynchronizedOutput: Boolean = false
        private set
    var syncBlockGeneration: Long = 0L
        private set
    var windowTitle: String = ""
        private set
    var hasReceivedOutput: Boolean = false
        private set

    private var revision: Long = 0L

    private var grid: ArrayList<ScreenLine> = createBlankGrid(cols, rows)
    private val scrollback: ArrayDeque<ScreenLine> = ArrayDeque()
    private var savedMainGrid: ArrayList<ScreenLine>? = null
    private var savedMainCursor: SavedCursorState? = null
    private var savedMainScrollTop: Int = 0
    private var savedMainScrollBottom: Int = rows - 1

    private var savedCursor: SavedCursorState? = null
    private var scrollTop: Int = 0
    private var scrollBottom: Int = rows - 1
    private var tabStops: BooleanArray = createDefaultTabStops(cols)

    // 终端运行模式
    private var originMode: Boolean = false
    private var autoWrapMode: Boolean = true
    private var insertMode: Boolean = false
    private var lineFeedNewLineMode: Boolean = false
    private var pendingWrap: Boolean = false

    // 字符集状态（G0 / G1，支持 ESC ( 0 / ESC ( B / SO / SI）
    private var g0Charset: Charset = Charset.ASCII
    private var g1Charset: Charset = Charset.ASCII
    private var activeG1: Boolean = false

    // 当前 SGR 笔刷属性
    private var curFg: Int = TerminalCell.DEFAULT_COLOR
    private var curBg: Int = TerminalCell.DEFAULT_COLOR
    private var curFlags: Int = 0

    // 供 REP（CSI n b）和组合字符/VS16/ZWJ 附加使用的最近写入单元状态
    private var lastPrintedText: String? = null
    private var lastPrintedWidth: Int = 0
    private var lastCellRow: Int = -1
    private var lastCellCol: Int = -1
    private var lastCellBaseCodePoint: Int = -1
    private var pendingZwj: Boolean = false

    // 跨分片转义解析状态
    private var parserState: ParserState = ParserState.GROUND
    private var escIntermediate: Char = '\u0000'
    private val csiBuf = StringBuilder()
    private val oscBuf = StringBuilder()
    private var stringIgnoreLen: Int = 0
    private var pendingHighSurrogate: Char? = null
    private val utf8Decoder = Utf8StreamDecoder()

    /** 当前回滚缓冲区行数。 */
    @get:Synchronized
    val scrollbackSize: Int
        get() = scrollback.size

    /** 当前内部状态递增版本号。 */
    @get:Synchronized
    val currentRevision: Long
        get() = revision

    /** 完整硬件复位（保留当前行列尺寸，用于 `attach` 回放、`terminal.replay` 或 `ESC c`）。 */
    @Synchronized
    fun reset() {
        grid = createBlankGrid(cols, rows)
        scrollback.clear()
        savedMainGrid = null
        savedMainCursor = null
        savedMainScrollTop = 0
        savedMainScrollBottom = rows - 1
        savedCursor = null
        usingAltScreen = false
        cursorRow = 0
        cursorCol = 0
        cursorVisible = true
        cursorStyle = TerminalCursorStyle.BLOCK
        applicationCursorKeys = false
        bracketedPasteMode = false
        isSynchronizedOutput = false
        syncBlockGeneration = 0L
        windowTitle = ""
        hasReceivedOutput = false
        scrollTop = 0
        scrollBottom = rows - 1
        tabStops = createDefaultTabStops(cols)
        originMode = false
        autoWrapMode = true
        insertMode = false
        lineFeedNewLineMode = false
        pendingWrap = false
        g0Charset = Charset.ASCII
        g1Charset = Charset.ASCII
        activeG1 = false
        resetSgr()
        clearLastPrinted()
        parserState = ParserState.GROUND
        escIntermediate = '\u0000'
        csiBuf.clear()
        oscBuf.clear()
        stringIgnoreLen = 0
        pendingHighSurrogate = null
        utf8Decoder.reset()
        revision++
    }

    /** 清空当前可视屏幕与历史回滚（保留当前尺寸与终端运行模式，供工具栏清空按钮调用）。 */
    @Synchronized
    fun clearDisplay() {
        for (r in 0 until rows) {
            grid[r] = ScreenLine(makeBlankRow(cols))
        }
        scrollback.clear()
        cursorRow = 0
        cursorCol = 0
        pendingWrap = false
        clearLastPrinted()
        revision++
    }

    /** 调整终端网格行列尺寸，保留屏幕内容并清理因收缩被劈开的宽字符。 */
    @Synchronized
    fun resize(nextCols: Int, nextRows: Int) {
        val newCols = clampCols(nextCols)
        val newRows = clampRows(nextRows)
        if (newCols == cols && newRows == rows) return

        val oldRows = rows
        // 若主屏高度变矮且当前光标位于新高度下方，把顶部行推进 scrollback 以保持当前命令行可见
        if (!usingAltScreen && newRows < oldRows && cursorRow >= newRows) {
            val shift = (cursorRow - (newRows - 1)).coerceAtMost(grid.size)
            for (i in 0 until shift) {
                pushScrollback(grid.removeAt(0))
            }
            cursorRow = (cursorRow - shift).coerceAtLeast(0)
        }

        grid = resizeGridBuffer(grid, newCols, newRows)
        // 若当前正处于备用屏，同时把挂起的主屏网格同步适配到新尺寸，切回时不会错位或越界
        savedMainGrid?.let { main ->
            savedMainGrid = resizeGridBuffer(main, newCols, newRows)
            savedMainScrollTop = 0
            savedMainScrollBottom = newRows - 1
            savedMainCursor = savedMainCursor?.let { saved ->
                saved.copy(
                    row = saved.row.coerceIn(0, newRows - 1),
                    col = saved.col.coerceIn(0, newCols - 1),
                    pendingWrap = false,
                )
            }
        }

        cols = newCols
        rows = newRows
        scrollTop = 0
        scrollBottom = newRows - 1
        tabStops = createDefaultTabStops(newCols)
        cursorRow = cursorRow.coerceIn(0, newRows - 1)
        cursorCol = cursorCol.coerceIn(0, newCols - 1)
        pendingWrap = false
        clearLastPrinted()
        revision++
    }

    /** 喂入 UTF-8 原始字节分片（跨分片多字节字符安全拼接）。 */
    @Synchronized
    fun feedUtf8(bytes: ByteArray, offset: Int = 0, length: Int = bytes.size - offset) {
        val text = utf8Decoder.decode(bytes, offset, length)
        if (text.isNotEmpty()) {
            feed(text)
        }
    }

    /** 喂入主机推送的终端字符流分片（跨分片转义序列与 UTF-16 代理对安全拼接）。 */
    @Synchronized
    fun feed(chunk: String) {
        if (chunk.isEmpty()) return
        hasReceivedOutput = true

        var i = 0
        val len = chunk.length
        while (i < len) {
            val ch = chunk[i++]
            val codePoint: Int

            val prevHigh = pendingHighSurrogate
            if (prevHigh != null) {
                pendingHighSurrogate = null
                if (Character.isLowSurrogate(ch)) {
                    codePoint = Character.toCodePoint(prevHigh, ch)
                } else {
                    // 上一个分片末尾是孤立高代理，先输出替换字符，再继续处理当前字符
                    processCodePoint(0xFFFD)
                    i--
                    continue
                }
            } else if (Character.isHighSurrogate(ch)) {
                if (i < len) {
                    val next = chunk[i]
                    if (Character.isLowSurrogate(next)) {
                        i++
                        codePoint = Character.toCodePoint(ch, next)
                    } else {
                        codePoint = 0xFFFD
                    }
                } else {
                    // 高代理恰好落在分片末尾，暂存等待下一分片的低代理
                    pendingHighSurrogate = ch
                    break
                }
            } else if (Character.isLowSurrogate(ch)) {
                codePoint = 0xFFFD
            } else {
                codePoint = ch.code
            }

            processCodePoint(codePoint)
        }
        revision++
    }

    /** 生成供渲染线程无锁绘制的视口快照。 */
    @Synchronized
    fun snapshot(scrollOffsetFromBottom: Int = 0): TerminalRenderSnapshot {
        val maxOffset = if (usingAltScreen) 0 else scrollback.size
        val clampedOffset = scrollOffsetFromBottom.coerceIn(0, maxOffset)
        val out = ArrayList<Array<TerminalCell>>(rows)
        val sbSize = scrollback.size
        for (r in 0 until rows) {
            val line = if (clampedOffset == 0 || usingAltScreen) {
                grid[r]
            } else {
                val combinedIdx = sbSize - clampedOffset + r
                when {
                    combinedIdx < 0 -> null
                    combinedIdx < sbSize -> scrollback[combinedIdx]
                    else -> grid.getOrNull(combinedIdx - sbSize)
                }
            }
            out.add(line?.cells?.copyOf() ?: makeBlankRow(cols))
        }
        return TerminalRenderSnapshot(
            cols = cols,
            rows = rows,
            lines = out,
            cursorRow = cursorRow,
            cursorCol = cursorCol,
            cursorVisible = cursorVisible,
            cursorStyle = cursorStyle,
            usingAltScreen = usingAltScreen,
            applicationCursorKeys = applicationCursorKeys,
            bracketedPasteMode = bracketedPasteMode,
            synchronizedOutput = isSynchronizedOutput,
            scrollbackSize = if (usingAltScreen) 0 else sbSize,
            scrollOffset = clampedOffset,
            hasReceivedOutput = hasReceivedOutput,
            revision = revision,
        )
    }

    /** 返回当前可视屏幕各行纯文本（每行去尾空格，方便测试与调试断言）。 */
    @Synchronized
    fun plainLines(): List<String> {
        val out = ArrayList<String>(rows)
        for (r in 0 until rows) {
            val cells = grid[r].cells
            val sb = StringBuilder(cols)
            for (c in 0 until cols) {
                val cell = cells[c]
                if (!cell.isContinuation) {
                    sb.append(cell.text)
                }
            }
            out.add(sb.toString().trimEnd())
        }
        return out
    }

    /** 导出当前可视屏幕文本（含换行，去掉末尾多余空行，用于复制）。 */
    @Synchronized
    fun visiblePlainText(scrollOffsetFromBottom: Int = 0): String =
        snapshot(scrollOffsetFromBottom).toPlainText()

    // =========================================================================
    // VT500 状态机主分发
    // =========================================================================

    private fun processCodePoint(cp: Int) {
        // CAN (0x18) / SUB (0x1A) 立即中止任意进行中的转义序列
        if ((cp == 0x18 || cp == 0x1A) && parserState != ParserState.GROUND) {
            parserState = ParserState.GROUND
            csiBuf.clear()
            oscBuf.clear()
            stringIgnoreLen = 0
            return
        }

        when (parserState) {
            ParserState.GROUND -> processGround(cp)
            ParserState.ESC -> processEsc(cp)
            ParserState.ESC_INTERMEDIATE -> processEscIntermediate(cp)
            ParserState.CSI -> processCsiChar(cp)
            ParserState.OSC -> processOscChar(cp)
            ParserState.OSC_ESC -> processOscEsc(cp)
            ParserState.STRING_IGNORE -> processStringIgnore(cp)
            ParserState.STRING_IGNORE_ESC -> processStringIgnoreEsc(cp)
        }
    }

    private fun processGround(cp: Int) {
        when (cp) {
            0x1B -> {
                parserState = ParserState.ESC
                escIntermediate = '\u0000'
            }
            0x07 -> Unit // BEL 静默忽略
            0x08 -> backspace()
            0x09 -> horizontalTab()
            0x0A, 0x0B, 0x0C -> {
                clearLastPrinted()
                if (lineFeedNewLineMode) {
                    cursorCol = 0
                }
                pendingWrap = false
                lineFeed()
            }
            0x0D -> {
                clearLastPrinted()
                cursorCol = 0
                pendingWrap = false
            }
            0x0E -> {
                clearLastPrinted()
                activeG1 = true
            }
            0x0F -> {
                clearLastPrinted()
                activeG1 = false
            }
            else -> {
                if (cp >= 0x20 && cp != 0x7F && cp !in 0x80..0x9F) {
                    putCodePoint(cp)
                }
            }
        }
    }

    private fun processEsc(cp: Int) {
        when {
            cp == '['.code -> {
                parserState = ParserState.CSI
                csiBuf.clear()
            }
            cp == ']'.code -> {
                parserState = ParserState.OSC
                oscBuf.clear()
            }
            // DCS (ESC P)、APC (ESC _)、PM (ESC ^)、SOS (ESC X)：吸收字符串直至 ST (ESC \)
            cp == 'P'.code || cp == '_'.code || cp == '^'.code || cp == 'X'.code -> {
                parserState = ParserState.STRING_IGNORE
                stringIgnoreLen = 0
            }
            // 中间字节（如 ESC ( B、ESC ) 0、ESC # 8），需要再消费一个最终字节
            cp in 0x20..0x2F -> {
                escIntermediate = cp.toChar()
                parserState = ParserState.ESC_INTERMEDIATE
            }
            cp == '7'.code -> {
                saveCursor()
                parserState = ParserState.GROUND
            }
            cp == '8'.code -> {
                restoreCursor()
                parserState = ParserState.GROUND
            }
            cp == 'D'.code -> {
                clearLastPrinted()
                pendingWrap = false
                lineFeed()
                parserState = ParserState.GROUND
            }
            cp == 'E'.code -> {
                clearLastPrinted()
                cursorCol = 0
                pendingWrap = false
                lineFeed()
                parserState = ParserState.GROUND
            }
            cp == 'M'.code -> {
                clearLastPrinted()
                pendingWrap = false
                reverseIndex()
                parserState = ParserState.GROUND
            }
            cp == 'H'.code -> {
                if (cursorCol in tabStops.indices) tabStops[cursorCol] = true
                parserState = ParserState.GROUND
            }
            cp == 'c'.code -> {
                reset()
            }
            cp == 0x1B -> {
                // 连续 ESC 留在 ESC 态
                escIntermediate = '\u0000'
            }
            cp < 0x20 -> {
                // ESC 中穿插 C0 控制符立即执行，保持 ESC 态
                executeEmbeddedC0(cp)
            }
            else -> {
                // ESC = / ESC > / ESC \ 等单字节 ESC 指令安全消费
                parserState = ParserState.GROUND
            }
        }
    }

    private fun processEscIntermediate(cp: Int) {
        when {
            cp in 0x20..0x2F -> {
                // 多个连续中间字节继续等待最终字节
            }
            cp == 0x1B -> {
                parserState = ParserState.ESC
                escIntermediate = '\u0000'
            }
            cp < 0x20 -> {
                executeEmbeddedC0(cp)
            }
            else -> {
                // 处理字符集指定：ESC ( 0 / ESC ( B / ESC ) 0 / ESC ) B
                val finalChar = cp.toChar()
                when (escIntermediate) {
                    '(' -> g0Charset = if (finalChar == '0') Charset.DEC_SPECIAL_GRAPHICS else Charset.ASCII
                    ')' -> g1Charset = if (finalChar == '0') Charset.DEC_SPECIAL_GRAPHICS else Charset.ASCII
                }
                escIntermediate = '\u0000'
                parserState = ParserState.GROUND
            }
        }
    }

    private fun processCsiChar(cp: Int) {
        when {
            cp in 0x40..0x7E -> {
                val raw = csiBuf.toString()
                csiBuf.clear()
                parserState = ParserState.GROUND
                handleCsi(raw, cp.toChar())
            }
            cp == 0x1B -> {
                csiBuf.clear()
                parserState = ParserState.ESC
                escIntermediate = '\u0000'
            }
            cp < 0x20 -> {
                // VT500 允许 CSI 内部穿插 C0 控制符
                executeEmbeddedC0(cp)
            }
            else -> {
                if (csiBuf.length < MAX_CSI_LENGTH) {
                    csiBuf.append(cp.toChar())
                }
            }
        }
    }

    private fun processOscChar(cp: Int) {
        when (cp) {
            0x07 -> {
                handleOsc(oscBuf.toString())
                oscBuf.clear()
                parserState = ParserState.GROUND
            }
            0x1B -> {
                parserState = ParserState.OSC_ESC
            }
            else -> {
                if (oscBuf.length < MAX_OSC_LENGTH && cp <= 0xFFFF) {
                    oscBuf.append(cp.toChar())
                }
            }
        }
    }

    private fun processOscEsc(cp: Int) {
        if (cp == '\\'.code) {
            handleOsc(oscBuf.toString())
            oscBuf.clear()
            parserState = ParserState.GROUND
        } else {
            // 非 ST，按新 ESC 序列起点处理
            oscBuf.clear()
            parserState = ParserState.ESC
            processEsc(cp)
        }
    }

    private fun processStringIgnore(cp: Int) {
        when {
            cp == 0x1B -> parserState = ParserState.STRING_IGNORE_ESC
            ++stringIgnoreLen > MAX_STRING_IGNORE_LENGTH -> {
                // 超长防卡死兜底，恢复普通态
                stringIgnoreLen = 0
                parserState = ParserState.GROUND
            }
        }
    }

    private fun processStringIgnoreEsc(cp: Int) {
        if (cp == '\\'.code) {
            stringIgnoreLen = 0
            parserState = ParserState.GROUND
        } else {
            parserState = ParserState.STRING_IGNORE
        }
    }

    private fun executeEmbeddedC0(cp: Int) {
        when (cp) {
            0x08 -> backspace()
            0x09 -> horizontalTab()
            0x0A, 0x0B, 0x0C -> {
                if (lineFeedNewLineMode) cursorCol = 0
                pendingWrap = false
                lineFeed()
            }
            0x0D -> {
                cursorCol = 0
                pendingWrap = false
            }
        }
    }

    // =========================================================================
    // 字符写入、宽字符碰撞清理、组合字符与延迟换行
    // =========================================================================

    private fun putCodePoint(rawCodePoint: Int) {
        val activeCharset = if (activeG1) g1Charset else g0Charset
        val cp = if (activeCharset == Charset.DEC_SPECIAL_GRAPHICS && rawCodePoint in 0x60..0x7E) {
            mapDecSpecialGraphics(rawCodePoint)
        } else {
            rawCodePoint
        }

        val width = TerminalUnicodeWidth.codePointWidth(cp)

        // 1. 零宽字符（组合音标、VS16、ZWJ、肤色修饰符）：附加到上一个基字符单元格
        if (width == 0) {
            attachCombiningMark(cp)
            return
        }

        // 2. 紧跟 ZWJ 的后续字符，或成对区域指示符（国旗 Emoji）：合并到上一个单元格形成单一 Grapheme
        if (pendingZwj && lastCellRow in 0 until rows && lastCellCol in 0 until cols) {
            pendingZwj = false
            appendToLastCell(codePointToString(cp))
            return
        }
        pendingZwj = false

        if (TerminalUnicodeWidth.isRegionalIndicator(cp) &&
            TerminalUnicodeWidth.isRegionalIndicator(lastCellBaseCodePoint) &&
            lastCellRow == cursorRow &&
            lastCellCol in 0 until cols
        ) {
            appendToLastCell(codePointToString(cp))
            lastCellBaseCodePoint = -1
            return
        }

        val text = codePointToString(cp)
        writePrintableCell(text, width, cp)
    }

    private fun attachCombiningMark(cp: Int) {
        if (lastCellRow !in 0 until rows || lastCellCol !in 0 until cols) return
        val rowCells = grid[lastCellRow].cells
        val prev = rowCells[lastCellCol]
        if (prev.isContinuation) return

        val markStr = codePointToString(cp)
        val combinedText = prev.text + markStr

        if (TerminalUnicodeWidth.isZwj(cp)) {
            rowCells[lastCellCol] = prev.copy(text = combinedText)
            pendingZwj = true
            return
        }

        // 若单宽 Emoji 候选字符紧跟 VS16（U+FE0F），在右侧允许时升级为 2 列宽呈现
        if (TerminalUnicodeWidth.isVariationSelector16(cp) &&
            prev.width == 1 &&
            TerminalUnicodeWidth.canWidenWithVs16(lastCellBaseCodePoint) &&
            lastCellCol + 1 < cols
        ) {
            clearWideCollision(lastCellRow, lastCellCol + 1)
            rowCells[lastCellCol] = prev.copy(text = combinedText, width = 2)
            rowCells[lastCellCol + 1] = continuationCell(prev.fg, prev.bg, prev.flags)
            if (cursorRow == lastCellRow && cursorCol == lastCellCol + 1) {
                if (lastCellCol + 2 >= cols) {
                    cursorCol = cols - 1
                    pendingWrap = autoWrapMode
                } else {
                    cursorCol = lastCellCol + 2
                }
            }
            lastPrintedText = combinedText
            lastPrintedWidth = 2
            return
        }

        rowCells[lastCellCol] = prev.copy(text = combinedText)
        lastPrintedText = combinedText
    }

    private fun appendToLastCell(suffix: String) {
        val rowCells = grid[lastCellRow].cells
        val prev = rowCells[lastCellCol]
        if (prev.isContinuation) return
        val combined = prev.text + suffix
        rowCells[lastCellCol] = prev.copy(text = combined)
        lastPrintedText = combined
    }

    private fun writePrintableCell(text: String, width: Int, baseCodePoint: Int) {
        val effectiveWidth = if (width == 2 && cols >= 2) 2 else 1

        // 延迟换行：仅当在行末又写入新图形字符时才真正折行
        if (pendingWrap) {
            if (autoWrapMode) {
                grid[cursorRow].wrapped = true
                cursorCol = 0
                lineFeed()
            }
            pendingWrap = false
        }

        // 双宽字符落在最后一列放不下时，先留空当前格并自动折到下一行第 0 列
        if (effectiveWidth == 2 && cursorCol >= cols - 1) {
            if (autoWrapMode) {
                clearWideCollision(cursorRow, cols - 1)
                grid[cursorRow].cells[cols - 1] = blankCellWithCurrentBg()
                grid[cursorRow].wrapped = true
                cursorCol = 0
                lineFeed()
            } else {
                cursorCol = (cols - 2).coerceAtLeast(0)
            }
        }

        // 插入模式（IRM，CSI 4 h）：先把光标及右侧单元格右移
        if (insertMode) {
            insertBlankCharsAtCursor(effectiveWidth)
        }

        val rowCells = grid[cursorRow].cells
        clearWideCollision(cursorRow, cursorCol)
        if (effectiveWidth == 2) {
            clearWideCollision(cursorRow, cursorCol + 1)
        }

        val cell = TerminalCell(
            text = text,
            width = effectiveWidth,
            fg = curFg,
            bg = curBg,
            flags = curFlags,
        )
        rowCells[cursorCol] = cell
        if (effectiveWidth == 2) {
            rowCells[cursorCol + 1] = continuationCell(curFg, curBg, curFlags)
        }

        lastCellRow = cursorRow
        lastCellCol = cursorCol
        lastCellBaseCodePoint = baseCodePoint
        lastPrintedText = text
        lastPrintedWidth = effectiveWidth

        val nextCol = cursorCol + effectiveWidth
        if (nextCol >= cols) {
            cursorCol = cols - 1
            pendingWrap = autoWrapMode
        } else {
            cursorCol = nextCol
        }
    }

    /** 若指定格是宽字符的左半或右半，清空其配对的另一半，杜绝半个残字。 */
    private fun clearWideCollision(row: Int, col: Int) {
        if (row !in 0 until rows || col !in 0 until cols) return
        val cells = grid[row].cells
        val cell = cells[col]
        if (cell.isContinuation && col > 0) {
            cells[col - 1] = blankCellWithBg(cells[col - 1].bg)
            cells[col] = blankCellWithBg(cell.bg)
        } else if (cell.width == 2 && col + 1 < cols && cells[col + 1].isContinuation) {
            cells[col + 1] = blankCellWithBg(cells[col + 1].bg)
            cells[col] = blankCellWithBg(cell.bg)
        }
    }

    private fun clearLastPrinted() {
        lastPrintedText = null
        lastPrintedWidth = 0
        lastCellRow = -1
        lastCellCol = -1
        lastCellBaseCodePoint = -1
        pendingZwj = false
    }

    // =========================================================================
    // 光标移动与滚动操作
    // =========================================================================

    private fun backspace() {
        clearLastPrinted()
        if (pendingWrap) {
            // VT100：处于延迟换行态时退格先清除延迟标志（或按 xterm 回到倒数第 2 列）
            pendingWrap = false
            if (cursorCol > 0) cursorCol--
        } else if (cursorCol > 0) {
            cursorCol--
        }
    }

    private fun horizontalTab() {
        clearLastPrinted()
        pendingWrap = false
        var next = cursorCol + 1
        while (next < cols - 1 && !tabStops[next]) {
            next++
        }
        cursorCol = next.coerceAtMost(cols - 1)
    }

    private fun lineFeed() {
        if (cursorRow == scrollBottom) {
            scrollUpRegion(1)
        } else if (cursorRow < rows - 1) {
            cursorRow++
        }
    }

    private fun reverseIndex() {
        if (cursorRow == scrollTop) {
            scrollDownRegion(1)
        } else if (cursorRow > 0) {
            cursorRow--
        }
    }

    private fun scrollUpRegion(count: Int) {
        val n = count.coerceIn(1, (scrollBottom - scrollTop + 1).coerceAtLeast(1))
        val isFullMainScreen = !usingAltScreen && scrollTop == 0 && scrollBottom == rows - 1
        repeat(n) {
            val removed = grid.removeAt(scrollTop)
            if (isFullMainScreen) {
                pushScrollback(removed)
            }
            grid.add(scrollBottom, ScreenLine(makeBlankRow(cols, curBg)))
        }
    }

    private fun scrollDownRegion(count: Int) {
        val n = count.coerceIn(1, (scrollBottom - scrollTop + 1).coerceAtLeast(1))
        repeat(n) {
            grid.removeAt(scrollBottom)
            grid.add(scrollTop, ScreenLine(makeBlankRow(cols, curBg)))
        }
    }

    private fun pushScrollback(line: ScreenLine) {
        if (maxScrollback <= 0) return
        scrollback.addLast(line)
        while (scrollback.size > maxScrollback) {
            scrollback.removeFirst()
        }
    }

    private fun saveCursor() {
        savedCursor = SavedCursorState(
            row = cursorRow,
            col = cursorCol,
            pendingWrap = pendingWrap,
            fg = curFg,
            bg = curBg,
            flags = curFlags,
            originMode = originMode,
            autoWrapMode = autoWrapMode,
            g0Charset = g0Charset,
            g1Charset = g1Charset,
            activeG1 = activeG1,
        )
    }

    private fun restoreCursor() {
        val s = savedCursor ?: return
        cursorRow = s.row.coerceIn(0, rows - 1)
        cursorCol = s.col.coerceIn(0, cols - 1)
        pendingWrap = s.pendingWrap && cursorCol == cols - 1
        curFg = s.fg
        curBg = s.bg
        curFlags = s.flags
        originMode = s.originMode
        autoWrapMode = s.autoWrapMode
        g0Charset = s.g0Charset
        g1Charset = s.g1Charset
        activeG1 = s.activeG1
        clearLastPrinted()
    }

    // =========================================================================
    // CSI 序列解析与分发
    // =========================================================================

    private fun handleCsi(rawParams: String, cmd: Char) {
        // 严格拆分：私有前缀字符（<, =, >, ?） + 参数段（数字/;/ :） + 中间字节（0x20..0x2F）
        var start = 0
        val prefix = if (rawParams.isNotEmpty() && rawParams[0] in charArrayOf('?', '>', '<', '=')) {
            start = 1
            rawParams[0]
        } else {
            '\u0000'
        }

        var end = rawParams.length
        while (end > start && rawParams[end - 1].code in 0x20..0x2F) {
            end--
        }
        val intermediates = if (end < rawParams.length) rawParams.substring(end) else ""
        val paramBody = if (start < end) rawParams.substring(start, end) else ""

        // 1. 含中间字节的特殊序列
        if (intermediates.isNotEmpty()) {
            handleCsiWithIntermediates(prefix, paramBody, intermediates, cmd)
            return
        }

        // 2. DEC 私有序列（CSI ? ...）
        if (prefix == '?') {
            handleDecPrivateCsi(paramBody, cmd)
            return
        }

        // 3. 其他私有前缀序列（如 Kitty Keyboard `CSI > 1 u`、modifyOtherKeys `CSI > 4;2 m`）：安全消费，绝不混入标准 CSI
        if (prefix != '\u0000') {
            return
        }

        // 4. 标准 CSI 序列
        if (cmd == 'm') {
            handleSgr(paramBody)
            return
        }

        val params = parseCsiIntParams(paramBody)
        fun p1(index: Int, max: Int = MAX_CSI_PARAM): Int {
            val v = params.getOrNull(index)
            val upper = max.coerceAtLeast(1)
            return if (v == null || v <= 0) 1 else v.coerceIn(1, upper)
        }

        fun p0(index: Int, max: Int = MAX_CSI_PARAM): Int {
            val v = params.getOrNull(index)
            val upper = max.coerceAtLeast(0)
            return if (v == null || v <= 0) 0 else v.coerceIn(0, upper)
        }

        if (cmd != 'b') {
            clearLastPrinted()
        }

        when (cmd) {
            'A' -> { // CUU 光标上移
                val minRow = if (cursorRow >= scrollTop) scrollTop else 0
                cursorRow = (cursorRow - p1(0, rows)).coerceIn(minRow, rows - 1)
                pendingWrap = false
            }
            'B', 'e' -> { // CUD / VPR 光标下移
                val maxRow = if (cursorRow <= scrollBottom) scrollBottom else rows - 1
                cursorRow = (cursorRow + p1(0, rows)).coerceIn(0, maxRow)
                pendingWrap = false
            }
            'C', 'a' -> { // CUF / HPR 光标右移
                cursorCol = (cursorCol + p1(0, cols)).coerceIn(0, cols - 1)
                pendingWrap = false
            }
            'D' -> { // CUB 光标左移
                cursorCol = (cursorCol - p1(0, cols)).coerceIn(0, cols - 1)
                pendingWrap = false
            }
            'E' -> { // CNL 下移并归零列
                val maxRow = if (cursorRow <= scrollBottom) scrollBottom else rows - 1
                cursorRow = (cursorRow + p1(0, rows)).coerceIn(0, maxRow)
                cursorCol = 0
                pendingWrap = false
            }
            'F' -> { // CPL 上移并归零列
                val minRow = if (cursorRow >= scrollTop) scrollTop else 0
                cursorRow = (cursorRow - p1(0, rows)).coerceIn(minRow, rows - 1)
                cursorCol = 0
                pendingWrap = false
            }
            'G', '`' -> { // CHA / HPA 绝对列定位（1-based）
                cursorCol = (p1(0, cols) - 1).coerceIn(0, cols - 1)
                pendingWrap = false
            }
            'd' -> { // VPA 绝对行定位（1-based）
                val rowParam = p1(0, rows)
                val targetRow = if (originMode) {
                    (scrollTop + rowParam - 1).coerceIn(scrollTop, scrollBottom)
                } else {
                    (rowParam - 1).coerceIn(0, rows - 1)
                }
                cursorRow = targetRow
                pendingWrap = false
            }
            'H', 'f' -> { // CUP / HVP 绝对行列定位（1-based）
                val rowParam = p1(0, rows)
                val colParam = p1(1, cols)
                val targetRow = if (originMode) {
                    (scrollTop + rowParam - 1).coerceIn(scrollTop, scrollBottom)
                } else {
                    (rowParam - 1).coerceIn(0, rows - 1)
                }
                val targetCol = (colParam - 1).coerceIn(0, cols - 1)
                cursorRow = targetRow
                cursorCol = targetCol
                pendingWrap = false
            }
            'I' -> { // CHT 向前跳 n 个制表位
                val steps = p1(0, cols)
                for (step in 0 until steps) {
                    horizontalTab()
                    if (cursorCol >= cols - 1) break
                }
            }
            'Z' -> { // CBT 向后跳 n 个制表位
                pendingWrap = false
                val steps = p1(0, cols)
                for (step in 0 until steps) {
                    if (cursorCol <= 0) break
                    var prev = cursorCol - 1
                    while (prev > 0 && !tabStops[prev]) prev--
                    cursorCol = prev.coerceIn(0, cols - 1)
                }
            }
            'g' -> { // TBC 清除制表位
                when (p0(0)) {
                    0 -> if (cursorCol in tabStops.indices) tabStops[cursorCol] = false
                    3 -> tabStops.fill(false)
                }
            }
            'J' -> eraseDisplay(p0(0))
            'K' -> eraseLine(p0(0))
            'X' -> eraseChars(p1(0, cols))
            '@' -> insertBlankCharsAtCursor(p1(0, cols))
            'P' -> deleteCharsAtCursor(p1(0, cols))
            'L' -> insertLinesAtCursor(p1(0, rows))
            'M' -> deleteLinesAtCursor(p1(0, rows))
            'S' -> scrollUpRegion(p1(0, rows))
            'T' -> scrollDownRegion(p1(0, rows))
            'b' -> repeatLastPrinted(p1(0, cols * rows))
            'r' -> { // DECSTBM 设置上下滚动区域
                val top = (p1(0, rows) - 1).coerceIn(0, rows - 1)
                val rawBottom = params.getOrNull(1)
                val bottom = if (rawBottom == null || rawBottom <= 0) {
                    rows - 1
                } else {
                    (rawBottom.coerceIn(1, rows) - 1).coerceIn(0, rows - 1)
                }
                if (top < bottom) {
                    scrollTop = top
                    scrollBottom = bottom
                } else {
                    scrollTop = 0
                    scrollBottom = rows - 1
                }
                cursorRow = if (originMode) scrollTop else 0
                cursorCol = 0
                pendingWrap = false
            }
            's' -> if (params.isEmpty()) saveCursor()
            'u' -> restoreCursor()
            'h' -> setStandardModes(params, enabled = true)
            'l' -> setStandardModes(params, enabled = false)
            // c / n / t 等设备查询或窗口操控指令安全忽略
        }
    }

    private fun handleCsiWithIntermediates(prefix: Char, paramBody: String, intermediates: String, cmd: Char) {
        // DECSCUSR：设置光标形状（`CSI n SP q`）
        if (prefix == '\u0000' && intermediates == " " && cmd == 'q') {
            val mode = parseCsiIntParams(paramBody).firstOrNull() ?: 0
            cursorStyle = when (mode) {
                3, 4 -> TerminalCursorStyle.UNDERLINE
                5, 6 -> TerminalCursorStyle.BAR
                else -> TerminalCursorStyle.BLOCK
            }
            return
        }
        // DECSTR：终端软重置（`CSI ! p`）
        if (prefix == '\u0000' && intermediates == "!" && cmd == 'p') {
            cursorVisible = true
            originMode = false
            autoWrapMode = true
            insertMode = false
            scrollTop = 0
            scrollBottom = rows - 1
            pendingWrap = false
            g0Charset = Charset.ASCII
            g1Charset = Charset.ASCII
            activeG1 = false
            resetSgr()
            clearLastPrinted()
        }
    }

    private fun handleDecPrivateCsi(paramBody: String, cmd: Char) {
        val params = parseCsiIntParams(paramBody)
        when (cmd) {
            'h', 'l' -> {
                val enable = cmd == 'h'
                for (rawMode in params) {
                    val mode = rawMode ?: continue
                    when (mode) {
                        1 -> applicationCursorKeys = enable
                        6 -> {
                            originMode = enable
                            cursorRow = if (enable) scrollTop else 0
                            cursorCol = 0
                            pendingWrap = false
                        }
                        7 -> autoWrapMode = enable
                        25 -> cursorVisible = enable
                        47 -> switchAltScreen(enable, saveCursor = false, clearAltOnExit = false)
                        1047 -> switchAltScreen(enable, saveCursor = false, clearAltOnExit = true)
                        1048 -> if (enable) saveCursor() else restoreCursor()
                        1049 -> switchAltScreen(enable, saveCursor = true, clearAltOnExit = true)
                        2004 -> bracketedPasteMode = enable
                        2026 -> {
                            isSynchronizedOutput = enable
                            if (enable) syncBlockGeneration++
                        }
                    }
                }
            }
            'J' -> eraseDisplay(params.firstOrNull() ?: 0)
            'K' -> eraseLine(params.firstOrNull() ?: 0)
        }
    }

    private fun setStandardModes(params: List<Int?>, enabled: Boolean) {
        for (rawMode in params) {
            when (rawMode) {
                4 -> insertMode = enabled
                20 -> lineFeedNewLineMode = enabled
            }
        }
    }

    private fun switchAltScreen(enable: Boolean, saveCursor: Boolean, clearAltOnExit: Boolean) {
        if (enable && !usingAltScreen) {
            if (saveCursor) saveCursor()
            savedMainGrid = grid
            savedMainCursor = savedCursor
            savedMainScrollTop = scrollTop
            savedMainScrollBottom = scrollBottom
            grid = createBlankGrid(cols, rows)
            cursorRow = 0
            cursorCol = 0
            scrollTop = 0
            scrollBottom = rows - 1
            pendingWrap = false
            usingAltScreen = true
            clearLastPrinted()
        } else if (!enable && usingAltScreen) {
            if (clearAltOnExit) {
                grid = createBlankGrid(cols, rows)
            }
            savedMainGrid?.let { main ->
                grid = main
                savedMainGrid = null
            }
            scrollTop = savedMainScrollTop.coerceIn(0, rows - 1)
            scrollBottom = savedMainScrollBottom.coerceIn(scrollTop, rows - 1)
            usingAltScreen = false
            pendingWrap = false
            if (saveCursor) {
                savedMainCursor?.let { savedCursor = it }
                restoreCursor()
            } else {
                cursorRow = cursorRow.coerceIn(0, rows - 1)
                cursorCol = cursorCol.coerceIn(0, cols - 1)
            }
            savedMainCursor = null
            clearLastPrinted()
        }
    }

    // =========================================================================
    // 区域擦除与行内/行间编辑
    // =========================================================================

    private fun eraseDisplay(mode: Int) {
        pendingWrap = false
        when (mode) {
            0 -> { // 光标到屏底
                eraseLine(0)
                for (r in (cursorRow + 1) until rows) {
                    grid[r] = ScreenLine(makeBlankRow(cols, curBg))
                }
            }
            1 -> { // 屏顶到光标（含光标格）
                for (r in 0 until cursorRow) {
                    grid[r] = ScreenLine(makeBlankRow(cols, curBg))
                }
                eraseLine(1)
            }
            2 -> { // 清空整个可视屏幕（遵循 VT100/ConPTY：保留当前光标位置）
                for (r in 0 until rows) {
                    grid[r] = ScreenLine(makeBlankRow(cols, curBg))
                }
            }
            3 -> { // 清除历史回滚缓冲（xterm 扩展）
                scrollback.clear()
            }
        }
    }

    private fun eraseLine(mode: Int) {
        pendingWrap = false
        val line = grid[cursorRow]
        val cells = line.cells
        val blank = blankCellWithCurrentBg()
        when (mode) {
            0 -> { // 光标到行尾
                clearWideCollision(cursorRow, cursorCol)
                for (c in cursorCol until cols) {
                    cells[c] = blank
                }
                line.wrapped = false
            }
            1 -> { // 行首到光标（含光标所在格！）
                val end = cursorCol.coerceAtMost(cols - 1)
                clearWideCollision(cursorRow, end)
                for (c in 0..end) {
                    cells[c] = blank
                }
            }
            2 -> { // 整行
                grid[cursorRow] = ScreenLine(makeBlankRow(cols, curBg))
            }
        }
    }

    private fun eraseChars(count: Int) {
        pendingWrap = false
        val safeCount = count.coerceIn(0, (cols - cursorCol).coerceAtLeast(0))
        val end = (cursorCol + safeCount).coerceIn(cursorCol, cols)
        if (cursorCol >= end) return
        clearWideCollision(cursorRow, cursorCol)
        clearWideCollision(cursorRow, end - 1)
        val cells = grid[cursorRow].cells
        val blank = blankCellWithCurrentBg()
        for (c in cursorCol until end) {
            cells[c] = blank
        }
    }

    private fun insertBlankCharsAtCursor(count: Int) {
        pendingWrap = false
        val n = count.coerceIn(1, (cols - cursorCol).coerceAtLeast(1))
        clearWideCollision(cursorRow, cursorCol)
        val cells = grid[cursorRow].cells
        val moveLen = cols - cursorCol - n
        if (moveLen > 0) {
            System.arraycopy(cells, cursorCol, cells, cursorCol + n, moveLen)
        }
        val blank = blankCellWithCurrentBg()
        for (c in cursorCol until (cursorCol + n).coerceAtMost(cols)) {
            cells[c] = blank
        }
        // 右移后最后一格若为被截断的宽字符左半格，清理掉
        if (cells[cols - 1].width == 2) {
            cells[cols - 1] = blank
        }
    }

    private fun deleteCharsAtCursor(count: Int) {
        pendingWrap = false
        val n = count.coerceIn(1, (cols - cursorCol).coerceAtLeast(1))
        val end = (cursorCol + n).coerceAtMost(cols)
        clearWideCollision(cursorRow, cursorCol)
        if (end < cols) {
            clearWideCollision(cursorRow, end)
        }
        val cells = grid[cursorRow].cells
        val moveLen = cols - end
        if (moveLen > 0) {
            System.arraycopy(cells, end, cells, cursorCol, moveLen)
        }
        val blank = blankCellWithCurrentBg()
        for (c in (cols - n).coerceAtLeast(cursorCol) until cols) {
            cells[c] = blank
        }
        grid[cursorRow].wrapped = false
    }

    private fun insertLinesAtCursor(count: Int) {
        pendingWrap = false
        if (cursorRow !in scrollTop..scrollBottom) return
        val n = count.coerceIn(1, scrollBottom - cursorRow + 1)
        repeat(n) {
            grid.removeAt(scrollBottom)
            grid.add(cursorRow, ScreenLine(makeBlankRow(cols, curBg)))
        }
        cursorCol = 0
    }

    private fun deleteLinesAtCursor(count: Int) {
        pendingWrap = false
        if (cursorRow !in scrollTop..scrollBottom) return
        val n = count.coerceIn(1, scrollBottom - cursorRow + 1)
        repeat(n) {
            grid.removeAt(cursorRow)
            grid.add(scrollBottom, ScreenLine(makeBlankRow(cols, curBg)))
        }
        cursorCol = 0
    }

    private fun repeatLastPrinted(count: Int) {
        val text = lastPrintedText ?: return
        val w = lastPrintedWidth
        if (w <= 0) return
        // 单次重复上限保护，防止极端畸形参数导致卡顿
        val safeCount = count.coerceIn(1, cols * rows)
        val baseCp = lastCellBaseCodePoint
        repeat(safeCount) {
            writePrintableCell(text, w, baseCp)
        }
    }

    // =========================================================================
    // SGR 颜色与样式解析（兼容 `;` 与 ITU `:` 子参数）
    // =========================================================================

    private fun resetSgr() {
        curFg = TerminalCell.DEFAULT_COLOR
        curBg = TerminalCell.DEFAULT_COLOR
        curFlags = 0
    }

    private fun handleSgr(paramBody: String) {
        if (paramBody.isEmpty()) {
            resetSgr()
            return
        }
        val tokens = paramBody.split(';')
        var i = 0
        while (i < tokens.size) {
            val token = tokens[i]
            if (token.indexOf(':') >= 0) {
                applySgrColonToken(token)
                i++
                continue
            }
            val code = if (token.isEmpty()) 0 else (parseBoundedDecimal(token, MAX_CSI_PARAM) ?: -1)
            when (code) {
                0 -> resetSgr()
                1 -> curFlags = curFlags or TerminalCell.FLAG_BOLD
                2 -> curFlags = curFlags or TerminalCell.FLAG_DIM
                3 -> curFlags = curFlags or TerminalCell.FLAG_ITALIC
                4 -> curFlags = curFlags or TerminalCell.FLAG_UNDERLINE
                7 -> curFlags = curFlags or TerminalCell.FLAG_INVERSE
                8 -> curFlags = curFlags or TerminalCell.FLAG_HIDDEN
                9 -> curFlags = curFlags or TerminalCell.FLAG_STRIKE
                21 -> curFlags = curFlags or TerminalCell.FLAG_UNDERLINE
                22 -> curFlags = curFlags and (TerminalCell.FLAG_BOLD or TerminalCell.FLAG_DIM).inv()
                23 -> curFlags = curFlags and TerminalCell.FLAG_ITALIC.inv()
                24 -> curFlags = curFlags and TerminalCell.FLAG_UNDERLINE.inv()
                27 -> curFlags = curFlags and TerminalCell.FLAG_INVERSE.inv()
                28 -> curFlags = curFlags and TerminalCell.FLAG_HIDDEN.inv()
                29 -> curFlags = curFlags and TerminalCell.FLAG_STRIKE.inv()
                in 30..37 -> curFg = ANSI_STD_COLORS[code - 30]
                39 -> curFg = TerminalCell.DEFAULT_COLOR
                in 40..47 -> curBg = ANSI_STD_COLORS[code - 40]
                49 -> curBg = TerminalCell.DEFAULT_COLOR
                in 90..97 -> curFg = ANSI_BRIGHT_COLORS[code - 90]
                in 100..107 -> curBg = ANSI_BRIGHT_COLORS[code - 100]
                38, 48 -> {
                    val isFg = code == 38
                    val mode = tokens.getOrNull(i + 1)?.let { parseBoundedDecimal(it, MAX_CSI_PARAM) }
                    if (mode == 5 && i + 2 < tokens.size) {
                        val idx = parseBoundedDecimal(tokens[i + 2], 255) ?: 0
                        val color = xterm256Color(idx)
                        if (isFg) curFg = color else curBg = color
                        i += 2
                    } else if (mode == 2 && i + 4 < tokens.size) {
                        val r = (parseBoundedDecimal(tokens[i + 2], 255) ?: 0).coerceIn(0, 255)
                        val g = (parseBoundedDecimal(tokens[i + 3], 255) ?: 0).coerceIn(0, 255)
                        val b = (parseBoundedDecimal(tokens[i + 4], 255) ?: 0).coerceIn(0, 255)
                        val color = packRgb(r, g, b)
                        if (isFg) curFg = color else curBg = color
                        i += 4
                    }
                }
            }
            i++
        }
    }

    /** 解析 ITU T.416 冒号子参数形式的 SGR，例如 `38:2::217:119:87`、`38:5:208`、`4:3`。 */
    private fun applySgrColonToken(token: String) {
        val parts = token.split(':')
        val main = parts.firstOrNull()?.let { parseBoundedDecimal(it, MAX_CSI_PARAM) } ?: return
        when (main) {
            4 -> {
                val style = parts.getOrNull(1)?.let { parseBoundedDecimal(it, MAX_CSI_PARAM) } ?: 1
                curFlags = if (style == 0) {
                    curFlags and TerminalCell.FLAG_UNDERLINE.inv()
                } else {
                    curFlags or TerminalCell.FLAG_UNDERLINE
                }
            }
            38, 48 -> {
                val isFg = main == 38
                val mode = parts.getOrNull(1)?.let { parseBoundedDecimal(it, MAX_CSI_PARAM) } ?: return
                if (mode == 5 && parts.size >= 3) {
                    val idx = parseBoundedDecimal(parts[2], 255) ?: 0
                    val color = xterm256Color(idx)
                    if (isFg) curFg = color else curBg = color
                } else if (mode == 2) {
                    // 兼容 `38:2:colorSpace:r:g:b`（6段）与省略 colorSpace 的 `38:2:r:g:b`（5段）
                    val rgbStart = if (parts.size >= 6) 3 else 2
                    if (parts.size >= rgbStart + 3) {
                        val r = (parseBoundedDecimal(parts[rgbStart], 255) ?: 0).coerceIn(0, 255)
                        val g = (parseBoundedDecimal(parts[rgbStart + 1], 255) ?: 0).coerceIn(0, 255)
                        val b = (parseBoundedDecimal(parts[rgbStart + 2], 255) ?: 0).coerceIn(0, 255)
                        val color = packRgb(r, g, b)
                        if (isFg) curFg = color else curBg = color
                    }
                }
            }
        }
    }

    private fun handleOsc(payload: String) {
        val sep = payload.indexOf(';')
        if (sep <= 0) return
        val cmd = parseBoundedDecimal(payload.substring(0, sep), MAX_CSI_PARAM) ?: return
        if (cmd == 0 || cmd == 2) {
            windowTitle = payload.substring(sep + 1)
        }
    }

    // =========================================================================
    // 内部工具函数
    // =========================================================================

    private fun blankCellWithCurrentBg(): TerminalCell = blankCellWithBg(curBg)

    private fun blankCellWithBg(bg: Int): TerminalCell =
        if (bg == TerminalCell.DEFAULT_COLOR) TerminalCell.EMPTY else TerminalCell(text = " ", width = 1, bg = bg)

    private fun continuationCell(fg: Int, bg: Int, flags: Int): TerminalCell =
        if (fg == TerminalCell.DEFAULT_COLOR && bg == TerminalCell.DEFAULT_COLOR && flags == 0) {
            TerminalCell.CONTINUATION
        } else {
            TerminalCell(text = "", width = 0, fg = fg, bg = bg, flags = flags)
        }

    private fun resizeGridBuffer(old: ArrayList<ScreenLine>, newCols: Int, newRows: Int): ArrayList<ScreenLine> {
        val next = ArrayList<ScreenLine>(newRows)
        for (r in 0 until newRows) {
            val oldLine = old.getOrNull(r)
            val newCells = makeBlankRow(newCols)
            if (oldLine != null) {
                val copyLen = minOf(oldLine.cells.size, newCols)
                System.arraycopy(oldLine.cells, 0, newCells, 0, copyLen)
                // 收缩列宽时如果最右一格是宽字符的左半格，避免残留半字
                if (newCols > 0 && newCells[newCols - 1].width == 2) {
                    newCells[newCols - 1] = TerminalCell.EMPTY
                }
            }
            next.add(ScreenLine(newCells, wrapped = oldLine?.wrapped == true && newCols == cols))
        }
        return next
    }

    private fun parseCsiIntParams(paramBody: String): List<Int?> {
        if (paramBody.isEmpty()) return emptyList()
        val parts = paramBody.split(';')
        val out = ArrayList<Int?>(parts.size)
        for (part in parts) {
            val main = part.substringBefore(':')
            out.add(parseBoundedDecimal(main, MAX_CSI_PARAM))
        }
        return out
    }

    /**
     * Parses a non-negative decimal parameter without risking `Int` overflow on arbitrarily long
     * digit strings; values above [max] saturate to [max] to match VT500/xterm clamping.
     */
    private fun parseBoundedDecimal(raw: String, max: Int): Int? {
        if (raw.isEmpty()) return null
        var acc = 0
        for (ch in raw) {
            if (ch !in '0'..'9') return null
            val digit = ch - '0'
            acc = if (acc > (max - digit) / 10) max else acc * 10 + digit
        }
        return acc
    }

    private fun codePointToString(cp: Int): String =
        if (cp <= 0xFFFF) cp.toChar().toString() else String(Character.toChars(cp))

    companion object {
        const val MIN_COLS: Int = 20
        const val MAX_COLS: Int = 1000
        const val MIN_ROWS: Int = 6
        const val MAX_ROWS: Int = 500
        const val DEFAULT_COLS: Int = 80
        const val DEFAULT_ROWS: Int = 24

        // Upper bound for CSI numeric parameters: accommodates the maximum grid cell count
        // (MAX_COLS * MAX_ROWS) and DEC private modes while keeping all cursor arithmetic overflow-free.
        private const val MAX_CSI_PARAM = MAX_COLS * MAX_ROWS
        private const val MAX_CSI_LENGTH = 256
        private const val MAX_OSC_LENGTH = 4096
        private const val MAX_STRING_IGNORE_LENGTH = 65_536

        fun clampCols(cols: Int): Int = cols.coerceIn(MIN_COLS, MAX_COLS)
        fun clampRows(rows: Int): Int = rows.coerceIn(MIN_ROWS, MAX_ROWS)

        /** 标准 ANSI 8 色（与暗色终端主题协调）。 */
        val ANSI_STD_COLORS: IntArray = intArrayOf(
            0xFF3A3A3A.toInt(), // 30 黑
            0xFFF07167.toInt(), // 31 红
            0xFF5BB98A.toInt(), // 32 绿
            0xFFD9A441.toInt(), // 33 黄
            0xFF7FA8E8.toInt(), // 34 蓝
            0xFFD88BD0.toInt(), // 35 紫
            0xFF6CC0D2.toInt(), // 36 青
            0xFFD4D4D4.toInt(), // 37 白
        )

        /** 标准 ANSI 亮 8 色。 */
        val ANSI_BRIGHT_COLORS: IntArray = intArrayOf(
            0xFF6B6B6B.toInt(), // 90 亮黑
            0xFFF4948C.toInt(), // 91 亮红
            0xFF7FCCA4.toInt(), // 92 亮绿
            0xFFE5BD6A.toInt(), // 93 亮黄
            0xFF9FBFF0.toInt(), // 94 亮蓝
            0xFFE3A9DD.toInt(), // 95 亮紫
            0xFF90D2E0.toInt(), // 96 亮青
            0xFFECECEC.toInt(), // 97 亮白
        )

        private val XTERM_CUBE_LEVELS = intArrayOf(0, 95, 135, 175, 215, 255)

        /** 标准 xterm-256 调色板转换。 */
        fun xterm256Color(index: Int): Int {
            val n = index.coerceIn(0, 255)
            return when {
                n < 8 -> ANSI_STD_COLORS[n]
                n < 16 -> ANSI_BRIGHT_COLORS[n - 8]
                n < 232 -> {
                    val v = n - 16
                    val r = XTERM_CUBE_LEVELS[(v / 36) % 6]
                    val g = XTERM_CUBE_LEVELS[(v / 6) % 6]
                    val b = XTERM_CUBE_LEVELS[v % 6]
                    packRgb(r, g, b)
                }
                else -> {
                    val gray = 8 + (n - 232) * 10
                    packRgb(gray, gray, gray)
                }
            }
        }

        fun packRgb(r: Int, g: Int, b: Int): Int =
            (0xFF shl 24) or ((r and 0xFF) shl 16) or ((g and 0xFF) shl 8) or (b and 0xFF)

        private fun makeBlankRow(cols: Int, bg: Int = TerminalCell.DEFAULT_COLOR): Array<TerminalCell> {
            val fill = if (bg == TerminalCell.DEFAULT_COLOR) TerminalCell.EMPTY else TerminalCell(text = " ", width = 1, bg = bg)
            return Array(cols) { fill }
        }

        private fun createBlankGrid(cols: Int, rows: Int): ArrayList<ScreenLine> {
            val list = ArrayList<ScreenLine>(rows)
            for (r in 0 until rows) {
                list.add(ScreenLine(makeBlankRow(cols)))
            }
            return list
        }

        private fun createDefaultTabStops(cols: Int): BooleanArray {
            val stops = BooleanArray(cols)
            var c = 8
            while (c < cols) {
                stops[c] = true
                c += 8
            }
            return stops
        }

        /** VT100 DEC Special Graphics 字符集（`ESC ( 0`）到 Unicode 框线/符号映射。 */
        private fun mapDecSpecialGraphics(cp: Int): Int = when (cp) {
            0x60 -> 0x25C6 // ◆
            0x61 -> 0x2592 // ▒
            0x66 -> 0x00B0 // °
            0x67 -> 0x00B1 // ±
            0x6A -> 0x2518 // ┘
            0x6B -> 0x2510 // ┐
            0x6C -> 0x250C // ┌
            0x6D -> 0x2514 // └
            0x6E -> 0x253C // ┼
            0x6F -> 0x23BA // ⎺
            0x70 -> 0x23BB // ⎻
            0x71 -> 0x2500 // ─
            0x72 -> 0x23BC // ⎼
            0x73 -> 0x23BD // ⎽
            0x74 -> 0x251C // ├
            0x75 -> 0x2524 // ┤
            0x76 -> 0x2534 // ┴
            0x77 -> 0x252C // ┬
            0x78 -> 0x2502 // │
            0x79 -> 0x2264 // ≤
            0x7A -> 0x2265 // ≥
            0x7B -> 0x03C0 // π
            0x7C -> 0x2260 // ≠
            0x7D -> 0x00A3 // £
            0x7E -> 0x00B7 // ·
            else -> cp
        }
    }
}
