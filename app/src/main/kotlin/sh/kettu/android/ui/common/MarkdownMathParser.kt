package cn.sparkon.tutti.ui.common

import sh.kettu.kit.model.ReplyCard
import sh.kettu.kit.model.parseThreadRefLink
import kotlin.math.abs

/**
 * Structured inline token produced by [parseInlineMarkdown].
 * Code spans and maths spans are tokenized before emphasis and link markup so operators like `*`,
 * `_`, `~`, or URLs inside formulas never break into nested formatting.
 */
internal sealed interface InlineMdNode {
    data class Text(val text: String) : InlineMdNode
    data class Code(val code: String) : InlineMdNode
    data class Math(val latex: String) : InlineMdNode
    data class Bold(val children: List<InlineMdNode>) : InlineMdNode
    data class Italic(val children: List<InlineMdNode>) : InlineMdNode
    data class Strike(val children: List<InlineMdNode>) : InlineMdNode
    data class Link(val label: String, val url: String) : InlineMdNode
}

/** GitHub 风格告警提示块类型（与桌面端 `github-alerts.ts` 及 iOS/鸿蒙严格 1:1 对齐）。 */
enum class MarkdownAlertKind(val titleKey: String) {
    NOTE("Note"),
    TIP("Tip"),
    IMPORTANT("Important"),
    WARNING("Warning"),
    CAUTION("Caution"),
}

/** Markdown 表格列对齐方式（null 表示未显式指定，由渲染层按数字列自动右对齐）。 */
enum class TableAlign {
    LEFT,
    CENTER,
    RIGHT,
}

/** 结构化 Markdown 列表项，支持多级缩进、自定义有序编号以及 GFM 任务复选框。 */
data class MdListItem(
    val text: String,
    val depth: Int = 0,
    val ordered: Boolean = false,
    val ordinal: Int = 1,
    val taskChecked: Boolean? = null,
)

/** 代码围栏首行信息（语言标签与可选文件标题，与桌面端 `code-meta.ts` 和 iOS `CodeFence` 对齐）。 */
internal data class CodeFenceInfo(
    val language: String,
    val title: String? = null,
    /** The card a `ui` fence holds, as `ui chart` does; null for every other fence. */
    val card: String? = null,
) {
    val header: String get() = title?.takeIf { it.isNotBlank() } ?: language
}

/** 裸 `<svg>...</svg>` 块匹配结果，包含完整 SVG 源码、结束行号以及闭合标签后的同行剩余正文。 */
internal data class InlineSvgBlockMatch(
    val svg: String,
    val endLineIndex: Int,
    val trailingText: String,
)

/**
 * Result of classifying a touch drag gesture started on an embedded rich block (maths / diagram)
 * inside a vertically scrolling session thread.
 */
internal enum class NestedDragDecision {
    /** Finger movement has not yet exceeded touch slop. */
    UNDECIDED,

    /** Gesture is vertical (or horizontal scrolling is unavailable): let the parent thread scroll. */
    PASS_TO_PARENT_VERTICAL,

    /** Gesture is clearly horizontal and the block can scroll sideways. */
    CONSUME_HORIZONTAL,
}

/**
 * Classifies a pointer drag vector ([dxPx], [dyPx]) relative to [touchSlopPx].
 * Vertical drags always yield to the enclosing session thread so dragging on maths or diagram
 * blocks scrolls the conversation smoothly, while wide blocks retain horizontal panning.
 */
internal fun classifyNestedTouchDrag(
    dxPx: Float,
    dyPx: Float,
    touchSlopPx: Float,
    canScrollHorizontally: Boolean,
): NestedDragDecision {
    val absX = abs(dxPx)
    val absY = abs(dyPx)
    val slop = touchSlopPx.coerceAtLeast(1f)
    if (absX < slop && absY < slop) {
        return NestedDragDecision.UNDECIDED
    }
    if (canScrollHorizontally && absX > absY * 1.15f) {
        return NestedDragDecision.CONSUME_HORIZONTAL
    }
    return NestedDragDecision.PASS_TO_PARENT_VERTICAL
}

/**
 * Returns the opening fence marker (e.g. "```" or "~~~") when [trimmedLine] starts a fenced code
 * block, or null otherwise.
 */
internal fun codeFencePrefix(trimmedLine: String): String? {
    if (trimmedLine.length < 3) return null
    val marker = trimmedLine[0]
    if (marker != '`' && marker != '~') return null
    var count = 0
    while (count < trimmedLine.length && trimmedLine[count] == marker) {
        count++
    }
    if (count < 3) return null
    val rest = trimmedLine.substring(count)
    // CommonMark forbids backticks in the info string of a backtick code fence.
    if (marker == '`' && rest.contains('`')) return null
    return trimmedLine.substring(0, count)
}

/** Returns true when [trimmedLine] closes a fenced code block opened by [openFence]. */
internal fun isClosingCodeFence(trimmedLine: String, openFence: String): Boolean {
    if (openFence.isEmpty() || trimmedLine.length < openFence.length) return false
    val marker = openFence[0]
    var count = 0
    while (count < trimmedLine.length && trimmedLine[count] == marker) {
        count++
    }
    return count >= openFence.length && trimmedLine.substring(count).isBlank()
}

private val CODE_FENCE_PATHLIKE_REGEX = Regex(
    """^(?:[\w.~@-]+[\\/])*[\w.@-]*\.[\w-]+$|^(?:[\w.~@-]+[\\/])+[\w.@-]+$""",
)
private val ALERT_MARKER_REGEX = Regex(
    """^[ \t]*\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\][ \t]*$""",
    RegexOption.IGNORE_CASE,
)
private val ORDERED_LIST_ITEM_REGEX = Regex("""^(\d+)[.)]\s+(.*)$""")
private val TASK_CHECKBOX_PREFIX_REGEX = Regex("""^\[([ xX])\](?:\s+(.*)|$)""")
private val TABLE_SEP_CELL_REGEX = Regex("""^:?-{1,}:?$""")

/**
 * 解析代码围栏信息串（如 `ts title="src/clock.ts"`、`ts:src/clock.ts`、`python app.py`、`title="a.ts"`）。
 */
internal fun parseCodeFenceInfo(rawInfo: String): CodeFenceInfo {
    val raw = rawInfo.trim()
    if (raw.isEmpty()) return CodeFenceInfo(language = "", title = null)

    var firstEnd = 0
    while (firstEnd < raw.length && !raw[firstEnd].isWhitespace()) firstEnd++
    val firstWord = raw.substring(0, firstEnd)
    val tail = raw.substring(firstEnd).trimStart()

    val language: String
    val colonTitle: String?
    val meta: String
    if (startsWithFenceAttribute(firstWord)) {
        language = ""
        colonTitle = null
        meta = raw
    } else {
        val colon = firstWord.indexOf(':')
        if (colon > 0) {
            language = firstWord.substring(0, colon).trim()
            colonTitle = firstWord.substring(colon + 1).trim().takeIf { it.isNotEmpty() }
            meta = tail
        } else {
            language = firstWord.trim()
            colonTitle = null
            meta = tail
        }
    }

    val metaTitle = parseCodeFenceMetaTitle(meta)
    return CodeFenceInfo(
        language = language,
        title = metaTitle ?: colonTitle,
        card = if (firstWord.equals(ReplyCard.LANGUAGE, ignoreCase = true)) ReplyCard.nameOf(tail) else null,
    )
}

private fun isFenceAttrName(text: String): Boolean {
    if (text.isEmpty()) return false
    val first = text[0]
    if (first !in 'a'..'z' && first !in 'A'..'Z') return false
    return text.all { it in 'a'..'z' || it in 'A'..'Z' || it in '0'..'9' || it == '_' || it == '-' }
}

private fun startsWithFenceAttribute(token: String): Boolean {
    val eq = token.indexOf('=')
    return eq > 0 && isFenceAttrName(token.substring(0, eq))
}

private fun parseCodeFenceMetaTitle(meta: String): String? {
    if (meta.isEmpty()) return null
    var explicitTitle: String? = null
    var fileTitle: String? = null
    var pathTitle: String? = null
    val len = meta.length
    var idx = 0
    while (idx < len) {
        while (idx < len && meta[idx].isWhitespace()) idx++
        if (idx >= len) break
        // 跳过花括号高亮元数据，例如 `{1,3}`。
        if (meta[idx] == '{') {
            while (idx < len && meta[idx] != '}') idx++
            if (idx < len) idx++
            continue
        }
        val attr = readCodeFenceAttribute(meta, idx)
        if (attr != null) {
            idx = attr.nextIndex
            val clean = attr.value?.trim()?.takeIf { it.isNotEmpty() }
            if (clean != null) {
                when (attr.key.lowercase()) {
                    "title" -> if (explicitTitle == null) explicitTitle = clean
                    "file", "filename", "name" -> if (fileTitle == null) fileTitle = clean
                }
            }
            continue
        }
        val wordStart = idx
        while (idx < len && !meta[idx].isWhitespace()) idx++
        val word = meta.substring(wordStart, idx)
        if (pathTitle == null && '=' !in word && CODE_FENCE_PATHLIKE_REGEX.matches(word)) {
            pathTitle = word
        }
    }
    return explicitTitle ?: fileTitle ?: pathTitle
}

private data class FenceAttribute(val key: String, val value: String?, val nextIndex: Int)

private fun readCodeFenceAttribute(text: String, start: Int): FenceAttribute? {
    val len = text.length
    var cursor = start
    while (cursor < len && !text[cursor].isWhitespace() && text[cursor] != '=') cursor++
    if (cursor >= len || text[cursor] != '=') return null
    val key = text.substring(start, cursor)
    if (!isFenceAttrName(key)) return null
    val valueStart = cursor + 1
    if (valueStart >= len || text[valueStart].isWhitespace()) {
        return FenceAttribute(key, null, valueStart)
    }
    val first = text[valueStart]
    if (first == '"' || first == '\'') {
        var i = valueStart + 1
        val sb = StringBuilder()
        while (i < len) {
            val c = text[i]
            if (c == '\\' && i + 1 < len && (text[i + 1] == first || text[i + 1] == '\\')) {
                sb.append(text[i + 1])
                i += 2
                continue
            }
            if (c == first) {
                return FenceAttribute(key, sb.toString(), i + 1)
            }
            sb.append(c)
            i++
        }
        return FenceAttribute(key, null, len)
    }
    var end = valueStart
    while (end < len && !text[end].isWhitespace()) end++
    return FenceAttribute(key, text.substring(valueStart, end), end)
}

/** 识别引用块首行的 GitHub Alert 标记（仅当整行精确为 `[!KIND]` 时命中，同行带正文则忽略）。 */
internal fun parseGitHubAlertMarker(firstLine: String): MarkdownAlertKind? {
    val match = ALERT_MARKER_REGEX.matchEntire(firstLine) ?: return null
    return when (match.groupValues[1].uppercase()) {
        "NOTE" -> MarkdownAlertKind.NOTE
        "TIP" -> MarkdownAlertKind.TIP
        "IMPORTANT" -> MarkdownAlertKind.IMPORTANT
        "WARNING" -> MarkdownAlertKind.WARNING
        "CAUTION" -> MarkdownAlertKind.CAUTION
        else -> null
    }
}

/**
 * 拆分单行 Markdown 表格单元格：保护反引号行内代码内的 `|` 以及转义 `\|`，避免表格错列。
 */
internal fun splitTableRow(line: String): List<String> {
    var trimmed = line.trim()
    if (trimmed.startsWith('|')) {
        trimmed = trimmed.substring(1)
    }
    // 仅剥离未转义的尾随外框 `|`，保护单元格末尾的 `\|`。
    if (trimmed.endsWith('|') && !isEscapedAt(trimmed, trimmed.length - 1)) {
        trimmed = trimmed.substring(0, trimmed.length - 1)
    }

    val cells = ArrayList<String>()
    val buf = StringBuilder()
    val len = trimmed.length
    var i = 0
    while (i < len) {
        val c = trimmed[i]
        if (c == '`') {
            val codeSpan = matchCodeSpan(trimmed, i)
            if (codeSpan != null) {
                buf.append(trimmed, i, codeSpan.endExclusive)
                i = codeSpan.endExclusive
                continue
            }
            var tickEnd = i
            while (tickEnd < len && trimmed[tickEnd] == '`') tickEnd++
            buf.append(trimmed, i, tickEnd)
            i = tickEnd
            continue
        }
        if (c == '\\' && i + 1 < len && trimmed[i + 1] == '|') {
            buf.append('|')
            i += 2
            continue
        }
        if (c == '|') {
            cells.add(buf.toString().trim())
            buf.setLength(0)
            i += 1
            continue
        }
        buf.append(c)
        i += 1
    }
    cells.add(buf.toString().trim())
    return cells
}

/** 判断一行是否为合法的 GFM 表格分隔行（每列至少含一个 `-`，可选首尾 `:`）。 */
internal fun isTableSeparatorLine(line: String): Boolean {
    val trimmed = line.trim()
    if (trimmed.isEmpty() || '-' !in trimmed) return false
    if (!trimmed.all { it == '|' || it == ':' || it == '-' || it == ' ' || it == '\t' }) return false
    val cells = splitTableRow(trimmed)
    return cells.isNotEmpty() && cells.all { TABLE_SEP_CELL_REGEX.matches(it) }
}

/** 解析 GFM 表格分隔行的列对齐指令（未显式写冒号的列返回 null）。 */
internal fun parseTableAlignments(separatorLine: String): List<TableAlign?> {
    return splitTableRow(separatorLine).map { cell ->
        val left = cell.startsWith(':')
        val right = cell.endsWith(':')
        when {
            left && right -> TableAlign.CENTER
            right -> TableAlign.RIGHT
            left -> TableAlign.LEFT
            else -> null
        }
    }
}

/**
 * 解析单行 Markdown 列表项（支持 2 空格缩进嵌套、`-`/`*`/`+`/`•` 无序、`\d+[.)]` 有序及 `- [ ]`/`- [x]` 任务列表）。
 */
internal fun parseMarkdownListItemLine(rawLine: String): MdListItem? {
    var indent = 0
    var pos = 0
    while (pos < rawLine.length) {
        when (rawLine[pos]) {
            ' ' -> {
                indent += 1
                pos += 1
            }
            '\t' -> {
                indent += 2
                pos += 1
            }
            else -> break
        }
    }
    if (pos >= rawLine.length) return null
    val content = rawLine.substring(pos)
    val depth = (indent / 2).coerceIn(0, 5)

    val ordered: Boolean
    val ordinal: Int
    val bodyAfterMarker: String
    when {
        content.startsWith("- ") || content.startsWith("* ") || content.startsWith("+ ") || content.startsWith("• ") -> {
            ordered = false
            ordinal = 1
            bodyAfterMarker = content.substring(2)
        }
        else -> {
            val orderedMatch = ORDERED_LIST_ITEM_REGEX.matchEntire(content) ?: return null
            ordered = true
            ordinal = orderedMatch.groupValues[1].toIntOrNull()?.coerceAtLeast(0) ?: 1
            bodyAfterMarker = orderedMatch.groupValues[2]
        }
    }

    val taskMatch = TASK_CHECKBOX_PREFIX_REGEX.matchEntire(bodyAfterMarker)
    return if (taskMatch != null) {
        val checked = taskMatch.groupValues[1] != " "
        val taskText = taskMatch.groupValues[2]
        MdListItem(
            text = taskText,
            depth = depth,
            ordered = ordered,
            ordinal = ordinal,
            taskChecked = checked,
        )
    } else {
        MdListItem(
            text = bodyAfterMarker,
            depth = depth,
            ordered = ordered,
            ordinal = ordinal,
            taskChecked = null,
        )
    }
}

/** 判断某行是否以裸 `<svg` 起始（允许最多 3 空格缩进，4 空格及以上按缩进代码块跳过）。 */
internal fun startsInlineSvgLine(line: String): Boolean {
    var lead = 0
    while (lead < line.length && line[lead] == ' ') lead++
    if (lead > 3 || lead >= line.length) return false
    return matchesAsciiSvgOpenAt(line, lead)
}

/**
 * 从 `lines[openIndex]` 开始扫描一个完整闭合的裸 `<svg>...</svg>` 块（支持单行、多行、嵌套 `<svg>` 与自闭合 `<svg .../>`）。
 * 若流式输出尚未闭合，返回 null。
 */
internal fun matchInlineSvgBlock(lines: List<String>, openIndex: Int): InlineSvgBlockMatch? {
    if (openIndex !in lines.indices || !startsInlineSvgLine(lines[openIndex])) return null

    var lead = 0
    val firstLine = lines[openIndex]
    while (lead < firstLine.length && firstLine[lead] == ' ') lead++

    var depth = 0
    var inOpenTag = false
    var quoteChar: Char? = null
    val buf = StringBuilder()

    for (lineIdx in openIndex until lines.size) {
        val line = lines[lineIdx]
        val startCol = if (lineIdx == openIndex) lead else 0
        val len = line.length
        var col = startCol
        var closeEnd = -1

        while (col < len) {
            if (inOpenTag) {
                val c = line[col]
                if (quoteChar != null) {
                    if (c == quoteChar) quoteChar = null
                    col++
                    continue
                }
                if (c == '"' || c == '\'') {
                    quoteChar = c
                    col++
                    continue
                }
                if (c == '>') {
                    inOpenTag = false
                    var prev = col - 1
                    while (prev >= startCol && line[prev].isWhitespace()) prev--
                    val selfClosing = prev >= startCol && line[prev] == '/'
                    if (selfClosing) {
                        depth = (depth - 1).coerceAtLeast(0)
                    }
                    col++
                    if (depth == 0) {
                        closeEnd = col
                        break
                    }
                    continue
                }
                col++
                continue
            }

            if (line[col] == '<') {
                if (matchesAsciiSvgOpenAt(line, col)) {
                    depth += 1
                    inOpenTag = true
                    quoteChar = null
                    col += 4
                    continue
                }
                val closeTagEnd = matchAsciiSvgCloseEnd(line, col)
                if (closeTagEnd > col) {
                    depth = (depth - 1).coerceAtLeast(0)
                    col = closeTagEnd
                    if (depth == 0) {
                        closeEnd = col
                        break
                    }
                    continue
                }
            }
            col++
        }

        if (closeEnd >= 0) {
            if (buf.isNotEmpty()) buf.append('\n')
            buf.append(line, startCol, closeEnd)
            val trailing = line.substring(closeEnd).trim()
            return InlineSvgBlockMatch(
                svg = buf.toString(),
                endLineIndex = lineIdx,
                trailingText = trailing,
            )
        }
        if (buf.isNotEmpty()) buf.append('\n')
        buf.append(if (lineIdx == openIndex) line.substring(startCol) else line)
    }
    return null
}

private fun matchesAsciiSvgOpenAt(line: String, index: Int): Boolean {
    if (index + 4 > line.length) return false
    if (line[index] != '<') return false
    val s = line[index + 1]
    val v = line[index + 2]
    val g = line[index + 3]
    if ((s != 's' && s != 'S') || (v != 'v' && v != 'V') || (g != 'g' && g != 'G')) return false
    if (index + 4 == line.length) return true
    val after = line[index + 4]
    return after.isWhitespace() || after == '>' || after == '/'
}

private fun matchAsciiSvgCloseEnd(line: String, index: Int): Int {
    if (index + 6 > line.length) return -1
    if (line[index] != '<' || line[index + 1] != '/') return -1
    val s = line[index + 2]
    val v = line[index + 3]
    val g = line[index + 4]
    if ((s != 's' && s != 'S') || (v != 'v' && v != 'V') || (g != 'g' && g != 'G')) return -1
    var cursor = index + 5
    while (cursor < line.length && line[cursor].isWhitespace()) cursor++
    return if (cursor < line.length && line[cursor] == '>') cursor + 1 else -1
}

/**
 * Returns true when [trimmedLine] is a standalone single-line display maths block (`$$...$$`).
 * Lines containing multiple inline formulas (e.g. `$$x^2$$ and $$y^2$$`) or prose next to a
 * formula (e.g. `$$x^2$$ holds`) return false so they stay in a paragraph and parse inline.
 */
internal fun isSingleLineDisplayMath(trimmedLine: String): Boolean {
    if (trimmedLine.length <= 4) return false
    if (!trimmedLine.startsWith("$$") || !trimmedLine.endsWith("$$")) return false
    if (isEscapedAt(trimmedLine, trimmedLine.length - 2)) return false
    val inner = trimmedLine.substring(2, trimmedLine.length - 2)
    if (inner.isBlank()) return false
    return findClosingDoubleDollar(inner, 0) < 0
}

/**
 * Finds the matching closing `$$` line for a multi-line display maths block opened on [openIndex],
 * or returns -1 when no closing delimiter exists yet (for example while a reply is streaming).
 */
internal fun findClosingDisplayMathLine(lines: List<String>, openIndex: Int): Int {
    if (openIndex !in lines.indices || lines[openIndex].trim() != "$$") return -1
    var idx = openIndex + 1
    while (idx < lines.size) {
        if (lines[idx].trim() == "$$") return idx
        idx++
    }
    return -1
}

/** 块级 `\[ ... \]` 数学公式的匹配结果，包含公式正文与闭合行索引。 */
internal data class DisplayBracketMathMatch(
    val latex: String,
    val endLineIndex: Int,
)

/**
 * 匹配从 `lines[openIndex]` 开始的块级 `\[ ... \]` 数学公式（单行或多行，对齐桌面端 `fenceBracketMath`）。
 * 仅当第一个未转义 `\]` 之后行尾无非空白正文、且内部非空时返回匹配结果；
 * 同行 `\]` 后带正文（如 `\[a\] and \[b\]`）或流式输出尚未闭合时返回 null。
 */
internal fun matchDisplayBracketMathBlock(lines: List<String>, openIndex: Int): DisplayBracketMathMatch? {
    if (openIndex !in lines.indices) return null
    val firstTrimmed = lines[openIndex].trim()
    if (!firstTrimmed.startsWith("\\[")) return null

    val bodyLines = ArrayList<String>()
    for (j in openIndex until lines.size) {
        val segment = if (j == openIndex) firstTrimmed.substring(2) else lines[j]
        val closePos = findUnescapedBracketCloseInLine(segment)
        if (closePos >= 0) {
            if (segment.substring(closePos + 2).isNotBlank()) {
                return null
            }
            val before = segment.substring(0, closePos)
            if (j == openIndex) {
                val trimmedBefore = before.trim()
                if (trimmedBefore.isNotEmpty()) bodyLines.add(trimmedBefore)
            } else if (before.isNotBlank()) {
                bodyLines.add(before)
            }
            val body = bodyLines.joinToString("\n").trim()
            return if (body.isNotEmpty()) DisplayBracketMathMatch(latex = body, endLineIndex = j) else null
        }
        if (j > openIndex || segment.isNotBlank()) {
            bodyLines.add(segment)
        }
    }
    return null
}

/**
 * 判断 `lines[openIndex]` 是否为一个尚未闭合的多行 `\[` 块级公式起始行（用于阻止增量解析器提前提交）。
 */
internal fun isPotentialUnclosedBracketMathStart(lines: List<String>, openIndex: Int): Boolean {
    if (openIndex !in lines.indices) return false
    val firstTrimmed = lines[openIndex].trim()
    if (!firstTrimmed.startsWith("\\[")) return false
    // 若同一行内已出现 `\]`（即使后面有正文），则它已闭合或属于行内公式，而非未闭合多行块。
    if (findUnescapedBracketCloseInLine(firstTrimmed.substring(2)) >= 0) return false
    for (j in openIndex + 1 until lines.size) {
        if (findUnescapedBracketCloseInLine(lines[j]) >= 0) return false
    }
    return true
}

/** 在单行内查找第一个未转义且不跨越反引号的 `\]` 起始索引，未找到返回 -1。 */
private fun findUnescapedBracketCloseInLine(segment: String): Int {
    val len = segment.length
    var j = 0
    while (j < len) {
        val c = segment[j]
        if (c == '`') return -1
        if (c == '\\' && j + 1 < len) {
            if (segment[j + 1] == ']') return j
            if (segment[j + 1] == '`') return -1
            j += 2
            continue
        }
        j += 1
    }
    return -1
}

/**
 * Returns true when `lines[index]` starts a display maths block (standalone single-line `$$...$$`,
 * closed multi-line `$$\n...\n$$`, or closed single/multi-line `\[ ... \]`).
 */
internal fun isDisplayMathBlockStart(lines: List<String>, index: Int): Boolean {
    if (index !in lines.indices) return false
    val trimmed = lines[index].trim()
    if (isSingleLineDisplayMath(trimmed)) return true
    if (trimmed == "$$") {
        val close = findClosingDisplayMathLine(lines, index)
        if (close > index + 1) {
            val hasNonBlank = (index + 1 until close).any { lines[it].isNotBlank() }
            if (hasNonBlank) return true
        }
    }
    if (matchDisplayBracketMathBlock(lines, index) != null) return true
    return false
}

/**
 * Tokenizes inline Markdown text into structured [InlineMdNode] runs.
 *
 * Rules:
 * - Backtick code spans (single or multi-backtick) take precedence and protect any `$` / `$$` inside.
 * - Escaped `\$` emits a literal `$` and never opens a maths span.
 * - Inline `$$...$$` renders as inline maths whenever non-blank and closed on the same line.
 * - Single-dollar `$...$` follows Pandoc's currency-safe rule (aligned with Kettu desktop):
 *   the opening `$` cannot be followed by whitespace, `$`, or a backtick; the closing `$` cannot
 *   be preceded by whitespace, cannot cross a line break or backtick, and cannot be followed by a
 *   digit (so `$10 and $20`, `$10-$20`, `$5/$10`, and `costs $5. Use \`$HOME\`` remain text).
 */
internal fun parseInlineMarkdown(text: String): List<InlineMdNode> =
    parseInlineMarkdownDepth(text, depth = 0)

private fun parseInlineMarkdownDepth(text: String, depth: Int): List<InlineMdNode> {
    if (text.isEmpty()) return emptyList()
    val out = ArrayList<InlineMdNode>()
    val plain = StringBuilder()

    fun flushPlain() {
        if (plain.isNotEmpty()) {
            out.add(InlineMdNode.Text(plain.toString()))
            plain.setLength(0)
        }
    }

    var i = 0
    val len = text.length
    while (i < len) {
        val ch = text[i]

        // 反斜杠处理：依次支持 `\\` 转义保护、`\$` 字面美元符号，以及行内 `\(...\)` / `\[...\]` 公式。
        if (ch == '\\' && i + 1 < len) {
            val next = text[i + 1]
            if (next == '\\') {
                // 整体消费连续双反斜杠，避免 `\\(` 或 `\\[` 被误判为行内公式，同时不影响紧随其后的 `$x$`。
                plain.append("\\\\")
                i += 2
                continue
            }
            if (next == '$') {
                plain.append('$')
                i += 2
                continue
            }
            if (next == '(' || next == '[') {
                val closer = if (next == '(') ')' else ']'
                val close = findClosingBackslashMath(text, i + 2, closer)
                if (close >= 0) {
                    val trimmed = text.substring(i + 2, close).trim()
                    if (trimmed.isNotEmpty()) {
                        flushPlain()
                        out.add(InlineMdNode.Math(trimmed))
                        i = close + 2
                        continue
                    }
                }
            }
        }

        // Inline code spans (CommonMark matching backtick runs).
        if (ch == '`') {
            val codeSpan = matchCodeSpan(text, i)
            if (codeSpan != null) {
                flushPlain()
                out.add(InlineMdNode.Code(codeSpan.content))
                i = codeSpan.endExclusive
                continue
            }
            var tickEnd = i
            while (tickEnd < len && text[tickEnd] == '`') tickEnd++
            plain.append(text, i, tickEnd)
            i = tickEnd
            continue
        }

        // Inline double-dollar maths: `$$...$$`.
        if (ch == '$' && i + 1 < len && text[i + 1] == '$') {
            val close = findClosingDoubleDollar(text, i + 2)
            if (close >= 0) {
                val raw = text.substring(i + 2, close)
                val trimmed = raw.trim()
                if (trimmed.isNotEmpty()) {
                    flushPlain()
                    out.add(InlineMdNode.Math(trimmed))
                } else {
                    plain.append(text, i, close + 2)
                }
                i = close + 2
            } else {
                // Keep both dollars literal so an unclosed `$$` never degenerates into single `$`.
                plain.append("$$")
                i += 2
            }
            continue
        }

        // Inline single-dollar maths (`$...$`) using Pandoc's currency-safe rules.
        if (ch == '$') {
            val close = findClosingSingleDollar(text, i)
            if (close >= 0) {
                val latex = text.substring(i + 1, close)
                flushPlain()
                out.add(InlineMdNode.Math(latex))
                i = close + 1
                continue
            }
            plain.append('$')
            i += 1
            continue
        }

        // Inline HTML line break `<br>`, `<br/>`, `<br />` (after code/math so those stay literal).
        if (ch == '<') {
            val brEnd = matchInlineHtmlBreakEnd(text, i)
            if (brEnd > i) {
                plain.append('\n')
                i = brEnd
                continue
            }
        }

        // 粗斜体 `***...***`（须优先于 `**` 和 `*` 匹配）。
        if (depth < 3 && ch == '*' && i + 2 < len && text[i + 1] == '*' && text[i + 2] == '*') {
            if (i + 3 < len && !text[i + 3].isWhitespace()) {
                val close = findClosingMarker(text, i + 3, "***", requireNonWhitespaceBefore = true)
                if (close > i + 3) {
                    flushPlain()
                    val inner = text.substring(i + 3, close)
                    out.add(
                        InlineMdNode.Bold(
                            listOf(InlineMdNode.Italic(parseInlineMarkdownDepth(inner, depth + 1))),
                        ),
                    )
                    i = close + 3
                    continue
                }
            }
        }

        // Bold `**...**` (may wrap italic, inline maths, or code spans).
        if (depth < 3 && ch == '*' && i + 1 < len && text[i + 1] == '*') {
            if (i + 2 < len && !text[i + 2].isWhitespace()) {
                val close = findClosingMarker(text, i + 2, "**", requireNonWhitespaceBefore = true)
                if (close > i + 2) {
                    flushPlain()
                    val inner = text.substring(i + 2, close)
                    out.add(InlineMdNode.Bold(parseInlineMarkdownDepth(inner, depth + 1)))
                    i = close + 2
                    continue
                }
            }
        }

        // 双下划线粗体 `__...__`（遵守 CommonMark 词内保护规则，避免破坏 `foo__bar__baz`）。
        if (depth < 3 && ch == '_' && i + 1 < len && text[i + 1] == '_') {
            val prevIsWord = i > 0 && text[i - 1].isLetterOrDigit()
            if (!prevIsWord && i + 2 < len && !text[i + 2].isWhitespace() && text[i + 2] != '_') {
                val close = findClosingUnderscoreMarker(text, i + 2, markerLen = 2)
                if (close > i + 2) {
                    flushPlain()
                    val inner = text.substring(i + 2, close)
                    out.add(InlineMdNode.Bold(parseInlineMarkdownDepth(inner, depth + 1)))
                    i = close + 2
                    continue
                }
            }
        }

        // 星号斜体 `*...*`（要求开启星号后非空白、闭合星号前非空白，保护 `3 * 4 * 5`）。
        if (depth < 3 && ch == '*' && !(i + 1 < len && text[i + 1] == '*')) {
            if (i + 1 < len && !text[i + 1].isWhitespace()) {
                val close = findClosingSingleAsterisk(text, i + 1)
                if (close > i + 1) {
                    flushPlain()
                    val inner = text.substring(i + 1, close)
                    out.add(InlineMdNode.Italic(parseInlineMarkdownDepth(inner, depth + 1)))
                    i = close + 1
                    continue
                }
            }
        }

        // 下划线斜体 `_..._`（严格遵守 CommonMark intraword 规则，保护 `foo_bar_baz` 等标识符）。
        if (depth < 3 && ch == '_' && !(i + 1 < len && text[i + 1] == '_')) {
            val prevIsWord = i > 0 && text[i - 1].isLetterOrDigit()
            if (!prevIsWord && i + 1 < len && !text[i + 1].isWhitespace() && text[i + 1] != '_') {
                val close = findClosingUnderscoreMarker(text, i + 1, markerLen = 1)
                if (close > i + 1) {
                    flushPlain()
                    val inner = text.substring(i + 1, close)
                    out.add(InlineMdNode.Italic(parseInlineMarkdownDepth(inner, depth + 1)))
                    i = close + 1
                    continue
                }
            }
        }

        // Strikethrough `~~...~~` (may wrap inline maths or code spans).
        if (depth < 3 && ch == '~' && i + 1 < len && text[i + 1] == '~') {
            val close = findClosingMarker(text, i + 2, "~~")
            if (close > i + 2) {
                flushPlain()
                val inner = text.substring(i + 2, close)
                out.add(InlineMdNode.Strike(parseInlineMarkdownDepth(inner, depth + 1)))
                i = close + 2
                continue
            }
        }

        // Markdown link `[label](url)`.
        if (ch == '[') {
            val link = matchMarkdownLink(text, i)
            if (link != null) {
                flushPlain()
                out.add(InlineMdNode.Link(link.label, link.url))
                i = link.endExclusive
                continue
            }
        }

        // Bare HTTP/HTTPS or Kettu link.
        val bareSchemeLen = matchBareUrlSchemeLength(text, i)
        if (bareSchemeLen > 0) {
            val urlEnd = findBareUrlEnd(text, i)
            if (urlEnd > i + bareSchemeLen) {
                val url = text.substring(i, urlEnd)
                flushPlain()
                out.add(InlineMdNode.Link(url, url))
                i = urlEnd
                continue
            }
        }

        plain.append(ch)
        i += 1
    }

    flushPlain()
    return out
}

/**
 * Matches an inline HTML `<br>`, `<br/>`, or `<br />` tag (case-insensitive, optional ASCII
 * whitespace before `/` and `>`) at [startIndex], returning the exclusive end index or -1.
 */
internal fun matchInlineHtmlBreakEnd(text: String, startIndex: Int): Int {
    val len = text.length
    if (startIndex + 4 > len || text[startIndex] != '<') return -1
    val b = text[startIndex + 1]
    val r = text[startIndex + 2]
    if ((b != 'b' && b != 'B') || (r != 'r' && r != 'R')) return -1
    var cursor = startIndex + 3
    while (cursor < len && (text[cursor] == ' ' || text[cursor] == '\t')) cursor++
    if (cursor < len && text[cursor] == '/') {
        cursor++
        while (cursor < len && (text[cursor] == ' ' || text[cursor] == '\t')) cursor++
    }
    return if (cursor < len && text[cursor] == '>') cursor + 1 else -1
}

/**
 * Splits a failed formula at KaTeX's error offset into `(validPrefix, errorTail)`, matching the
 * iOS `MathSource.split` behavior so parse errors highlight from where KaTeX stopped.
 */
internal fun splitMathErrorSource(tex: String, errorStart: Int): Pair<String, String> {
    if (tex.isEmpty()) return "" to ""
    val index = if (errorStart in tex.indices) errorStart else 0
    return tex.substring(0, index) to tex.substring(index)
}

/**
 * Computes the vertical translation in dp needed to align a rendered inline formula image with the
 * surrounding text baseline when the inline placeholder uses [PlaceholderVerticalAlign.TextCenter].
 */
internal fun computeInlineMathVerticalShiftDp(
    heightDp: Float,
    baselineDp: Float,
    fontSizeDp: Float,
): Float {
    if (heightDp <= 0f || fontSizeDp <= 0f) return 0f
    // Approximate distance from text vertical center down to the alphabetic baseline (~0.28em).
    val centerToBaselineDp = fontSizeDp * 0.28f
    val rawShift = (heightDp * 0.5f) + centerToBaselineDp - baselineDp
    val maxShift = (heightDp * 0.45f).coerceAtLeast(4f)
    return rawShift.coerceIn(-maxShift, maxShift)
}

private data class CodeSpanMatch(val content: String, val endExclusive: Int)

private fun matchCodeSpan(text: String, openIndex: Int): CodeSpanMatch? {
    val len = text.length
    var tickCount = 0
    while (openIndex + tickCount < len && text[openIndex + tickCount] == '`') {
        tickCount++
    }
    var j = openIndex + tickCount
    while (j < len) {
        if (text[j] == '`') {
            var run = 0
            while (j + run < len && text[j + run] == '`') run++
            if (run == tickCount) {
                var inner = text.substring(openIndex + tickCount, j)
                if (inner.length >= 2 && inner.startsWith(' ') && inner.endsWith(' ') && inner.any { it != ' ' }) {
                    inner = inner.substring(1, inner.length - 1)
                }
                if (inner.isNotEmpty()) {
                    return CodeSpanMatch(inner, j + run)
                }
                return null
            }
            j += run
        } else {
            j += 1
        }
    }
    return null
}

/**
 * Finds the next unescaped `$$` on the same line starting at [startIndex], or returns -1.
 */
internal fun findClosingDoubleDollar(text: String, startIndex: Int): Int {
    val len = text.length
    var j = startIndex
    while (j + 1 < len) {
        val c = text[j]
        if (c == '\n') return -1
        if (c == '\\') {
            j += 2
            continue
        }
        if (c == '$' && text[j + 1] == '$') {
            return j
        }
        j += 1
    }
    return -1
}

/**
 * Finds the closing single `$` for an opening `$` at [openIndex] using Pandoc's rule, or returns -1.
 */
private fun findClosingSingleDollar(text: String, openIndex: Int): Int {
    val len = text.length
    if (openIndex + 1 >= len) return -1
    val first = text[openIndex + 1]
    if (first.isWhitespace() || first == '$' || first == '`') return -1

    var j = openIndex + 1
    while (j < len) {
        val c = text[j]
        if (c == '\n' || c == '`') return -1
        if (c == '\\' && j + 1 < len) {
            // Keep escaped characters inside the formula without letting `\$` close it prematurely.
            if (text[j + 1] == '\n' || text[j + 1] == '`') return -1
            j += 2
            continue
        }
        if (c == '$') {
            // Reject when preceded by whitespace (e.g. `$5 to $10`), followed by another `$`,
            // or followed by a digit (e.g. `$10-$20`, `$5/$10`, `$x$5`).
            if (text[j - 1].isWhitespace()) return -1
            if (j + 1 < len && (text[j + 1] == '$' || text[j + 1].isDigit())) return -1
            return j
        }
        j += 1
    }
    return -1
}

/**
 * 查找行内 `\(...\)` 或 `\[...\]` 对应的未转义闭合标记（`\)` 或 `\]`）的反斜杠索引，未闭合返回 -1。
 */
private fun findClosingBackslashMath(text: String, startIndex: Int, closer: Char): Int {
    val len = text.length
    var j = startIndex
    while (j < len) {
        val c = text[j]
        if (c == '\n' || c == '`') return -1
        if (c == '\\' && j + 1 < len) {
            val next = text[j + 1]
            if (next == closer) return j
            if (next == '\n' || next == '`') return -1
            j += 2
            continue
        }
        j += 1
    }
    return -1
}

private fun isEscapedAt(text: String, index: Int): Boolean {
    var backslashes = 0
    var pos = index - 1
    while (pos >= 0 && text[pos] == '\\') {
        backslashes++
        pos--
    }
    return backslashes % 2 == 1
}

private fun skipProtectedInlineSpan(text: String, j: Int): Int {
    val len = text.length
    val c = text[j]
    if (c == '`') {
        val span = matchCodeSpan(text, j)
        return span?.endExclusive ?: -1
    }
    if (c == '\\' && j + 1 < len) {
        val next = text[j + 1]
        if (next == '\\' || next == '$') {
            return j + 2
        }
        if (next == '(' || next == '[') {
            val closer = if (next == '(') ')' else ']'
            val closeMath = findClosingBackslashMath(text, j + 2, closer)
            if (closeMath >= 0 && text.substring(j + 2, closeMath).isNotBlank()) {
                return closeMath + 2
            }
        }
    }
    if (c == '$' && j + 1 < len && text[j + 1] == '$') {
        val closeMath = findClosingDoubleDollar(text, j + 2)
        if (closeMath >= 0) return closeMath + 2
    }
    if (c == '$') {
        val closeMath = findClosingSingleDollar(text, j)
        if (closeMath >= 0) return closeMath + 1
    }
    return j
}

private fun findClosingMarker(
    text: String,
    startIndex: Int,
    marker: String,
    requireNonWhitespaceBefore: Boolean = false,
    preferTrailingStars: Boolean = true,
): Int {
    val len = text.length
    var j = startIndex
    var unpairedSingleStar = false
    while (j + marker.length <= len) {
        val c = text[j]
        if (c == '\n') return -1
        val skipped = skipProtectedInlineSpan(text, j)
        if (skipped < 0) return -1
        if (skipped > j) {
            j = skipped
            continue
        }
        if (marker == "**" && c == '*') {
            var run = 0
            while (j + run < len && text[j + run] == '*') run++
            if (run == 1) {
                unpairedSingleStar = !unpairedSingleStar
                j += 1
                continue
            }
            // 当查找 `**` 闭合且内部存在未配对单 `*` 并遇到 `***`（如 `**foo *bar***`）时，
            // 取该星号串末尾的 2 个闭合外层粗体，让内层 `*bar*` 留给递归解析。
            val candidate = if (preferTrailingStars && unpairedSingleStar && run >= 3) j + run - 2 else j
            if (!requireNonWhitespaceBefore || (candidate > startIndex && !text[candidate - 1].isWhitespace())) {
                return candidate
            }
            j += run
            continue
        }
        if (text.startsWith(marker, j)) {
            if (!requireNonWhitespaceBefore || (j > startIndex && !text[j - 1].isWhitespace())) {
                return j
            }
        }
        j += 1
    }
    return -1
}

/** 查找单个 `*` 的闭合位置：跳过代码/公式以及内嵌的成对 `**...**`，且闭合前不能是空白。 */
private fun findClosingSingleAsterisk(text: String, startIndex: Int): Int {
    val len = text.length
    var j = startIndex
    while (j < len) {
        val c = text[j]
        if (c == '\n') return -1
        val skipped = skipProtectedInlineSpan(text, j)
        if (skipped < 0) return -1
        if (skipped > j) {
            j = skipped
            continue
        }
        if (c == '*') {
            var run = 0
            while (j + run < len && text[j + run] == '*') run++
            if (run == 1) {
                if (j > startIndex && !text[j - 1].isWhitespace()) return j
                j += 1
                continue
            }
            if (run == 2) {
                // 跳过内部成对的粗体 `**...**`（例如 `*italic **bold** tail*` 或 `*italic **bold***`）。
                if (j + 2 < len && !text[j + 2].isWhitespace()) {
                    val boldClose = findClosingMarker(
                        text = text,
                        startIndex = j + 2,
                        marker = "**",
                        requireNonWhitespaceBefore = true,
                        preferTrailingStars = false,
                    )
                    if (boldClose > j + 2) {
                        j = boldClose + 2
                        continue
                    }
                }
                j += 2
                continue
            }
            // run >= 3（未在前面成对开启 `**` 时）：取最后一个 `*` 闭合斜体。
            if (j > startIndex && !text[j - 1].isWhitespace()) {
                return j + run - 1
            }
            j += run
            continue
        }
        j += 1
    }
    return -1
}

/** 查找 `_` 或 `__` 的闭合位置，严格遵守 CommonMark 词内（intraword）边界规则。 */
private fun findClosingUnderscoreMarker(text: String, startIndex: Int, markerLen: Int): Int {
    val len = text.length
    var j = startIndex
    while (j + markerLen <= len) {
        val c = text[j]
        if (c == '\n') return -1
        val skipped = skipProtectedInlineSpan(text, j)
        if (skipped < 0) return -1
        if (skipped > j) {
            j = skipped
            continue
        }
        if (c == '_') {
            var run = 0
            while (j + run < len && text[j + run] == '_') run++
            if (run == markerLen) {
                val nextIndex = j + markerLen
                val nextIsWord = nextIndex < len && text[nextIndex].isLetterOrDigit()
                if (j > startIndex && !text[j - 1].isWhitespace() && !nextIsWord) {
                    return j
                }
            }
            j += run
            continue
        }
        j += 1
    }
    return -1
}

private data class LinkMatch(val label: String, val url: String, val endExclusive: Int)

/** The link at [openBracket]. One without words counts only when it names a session or request. */
private fun matchMarkdownLink(text: String, openBracket: Int): LinkMatch? =
    matchLinkWithOptionalLabel(text, openBracket)
        ?.takeIf { it.label.isNotEmpty() || parseThreadRefLink(it.url) != null }

private fun matchLinkWithOptionalLabel(text: String, openBracket: Int): LinkMatch? {
    val len = text.length
    val closeBracket = text.indexOf(']', openBracket + 1)
    if (closeBracket <= openBracket || closeBracket + 1 >= len || text[closeBracket + 1] != '(') {
        return null
    }
    val label = text.substring(openBracket + 1, closeBracket)
    if (label.contains('\n')) return null

    var pos = closeBracket + 2
    while (pos < len && (text[pos] == ' ' || text[pos] == '\t')) pos++
    if (pos >= len) return null

    if (text[pos] == '<') {
        val closeAngle = text.indexOf('>', pos + 1)
        if (closeAngle <= pos + 1) return null
        val url = text.substring(pos + 1, closeAngle).trim()
        if (url.isEmpty() || '\n' in url) return null
        val closeParen = findClosingLinkParenAfterDestination(text, closeAngle + 1) ?: return null
        return LinkMatch(label = label, url = url, endExclusive = closeParen + 1)
    }

    var parenDepth = 0
    var quoteChar: Char? = null
    var j = pos
    while (j < len) {
        val c = text[j]
        if (c == '\n') return null
        if (quoteChar != null) {
            if (c == '\\' && j + 1 < len) {
                j += 2
                continue
            }
            if (c == quoteChar) {
                quoteChar = null
            }
            j += 1
            continue
        }
        when (c) {
            '(' -> parenDepth += 1
            ')' -> {
                if (parenDepth == 0) {
                    val rawDest = text.substring(pos, j).trim()
                    val url = stripOptionalLinkTitle(rawDest)
                    if (url.isEmpty()) return null
                    return LinkMatch(label = label, url = url, endExclusive = j + 1)
                }
                parenDepth -= 1
            }
            '"', '\'' -> {
                if (j > pos && text[j - 1].isWhitespace()) {
                    quoteChar = c
                }
            }
        }
        j += 1
    }
    return null
}

private fun findClosingLinkParenAfterDestination(text: String, startIndex: Int): Int? {
    val len = text.length
    var j = startIndex
    while (j < len && (text[j] == ' ' || text[j] == '\t')) j++
    if (j >= len) return null
    if (text[j] == ')') return j
    if (text[j] == '"' || text[j] == '\'') {
        val quote = text[j]
        j += 1
        while (j < len) {
            val c = text[j]
            if (c == '\n') return null
            if (c == '\\' && j + 1 < len) {
                j += 2
                continue
            }
            if (c == quote) {
                j += 1
                break
            }
            j += 1
        }
        while (j < len && (text[j] == ' ' || text[j] == '\t')) j++
        if (j < len && text[j] == ')') return j
    }
    return null
}

private fun stripOptionalLinkTitle(rawDest: String): String {
    if (rawDest.length < 4) return rawDest
    val quote = rawDest.last()
    if (quote != '"' && quote != '\'') return rawDest
    var i = rawDest.lastIndex - 1
    while (i > 0) {
        if (rawDest[i] == quote && !isEscapedAt(rawDest, i) && rawDest[i - 1].isWhitespace()) {
            return rawDest.substring(0, i).trimEnd()
        }
        i -= 1
    }
    return rawDest
}

/**
 * Extracts clickable links (`http://`, `https://`, and `kettu://`, either bare or written as
 * `[label](url)`) from plain user-authored chat text without altering other Markdown syntax.
 */
internal fun parsePlainTextLinks(text: String): List<InlineMdNode> {
    if (text.isEmpty()) return emptyList()
    val out = ArrayList<InlineMdNode>()
    val plain = StringBuilder()

    fun flushPlain() {
        if (plain.isNotEmpty()) {
            out.add(InlineMdNode.Text(plain.toString()))
            plain.setLength(0)
        }
    }

    var i = 0
    val len = text.length
    while (i < len) {
        val ch = text[i]
        if (ch == '[') {
            val link = matchMarkdownLink(text, i)
            if (link != null && link.label.isNotEmpty() && isClickablePlainLinkDestination(link.url)) {
                flushPlain()
                out.add(InlineMdNode.Link(link.label, link.url))
                i = link.endExclusive
                continue
            }
        }
        val bareSchemeLen = matchBareUrlSchemeLength(text, i)
        if (bareSchemeLen > 0) {
            val urlEnd = findBareUrlEnd(text, i)
            if (urlEnd > i + bareSchemeLen) {
                val url = text.substring(i, urlEnd)
                flushPlain()
                out.add(InlineMdNode.Link(url, url))
                i = urlEnd
                continue
            }
        }
        plain.append(ch)
        i += 1
    }

    flushPlain()
    return out
}

private fun isClickablePlainLinkDestination(url: String): Boolean {
    val trimmed = url.trim()
    return trimmed.startsWith("https://", ignoreCase = true) ||
        trimmed.startsWith("http://", ignoreCase = true) ||
        trimmed.startsWith("kettu://", ignoreCase = true)
}

private fun matchBareUrlSchemeLength(text: String, startIndex: Int): Int {
    if (startIndex > 0) {
        val prev = text[startIndex - 1]
        if (prev in 'a'..'z' || prev in 'A'..'Z' || prev in '0'..'9') {
            return 0
        }
    }
    return when {
        text.regionMatches(startIndex, "https://", 0, 8, ignoreCase = true) -> 8
        text.regionMatches(startIndex, "http://", 0, 7, ignoreCase = true) -> 7
        text.regionMatches(startIndex, "kettu://", 0, 8, ignoreCase = true) -> 8
        else -> 0
    }
}

private fun findBareUrlEnd(text: String, startIndex: Int): Int {
    val len = text.length
    var j = startIndex
    while (j < len) {
        val c = text[j]
        if (
            c.isWhitespace() ||
            c == ')' ||
            c == '`' ||
            c == '<' ||
            c == '>' ||
            c == '"' ||
            c == '\'' ||
            c in "，。；：！？、（）【】《》“”‘’"
        ) {
            break
        }
        j += 1
    }
    while (j > startIndex && text[j - 1] in ".,;:!?]") {
        j -= 1
    }
    return j
}
