package cn.sparkon.tutti.ui.common

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.AttributeSet
import android.view.MotionEvent
import android.view.ViewConfiguration
import android.view.WindowManager
import android.webkit.MimeTypeMap
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.InlineTextContent
import androidx.compose.foundation.text.appendInlineContent
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChanged
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.Placeholder
import androidx.compose.ui.text.PlaceholderVerticalAlign
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import androidx.core.content.FileProvider
import androidx.core.graphics.drawable.toDrawable
import androidx.core.view.WindowCompat
import coil.compose.AsyncImage
import coil.request.ImageRequest
import coil.size.Scale
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuMonoFont
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.files.highlightCodeBlock
import sh.kettu.kit.highlight.CodeLanguage
import java.io.File
import java.util.UUID
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.roundToInt

private val RULE_REGEX = Regex("^([-*_])(?:\\s*\\1){2,}$")
private val HEADING_REGEX = Regex("^(#{1,6})\\s+(.+?)(?:\\s+#+)?\\s*$")

/** Top-level parsed Markdown block model. */
sealed interface MdBlock {
    data class Heading(val level: Int, val text: String) : MdBlock
    data class Paragraph(val text: String) : MdBlock
    data class CodeBlock(
        val language: String,
        val code: String,
        val closed: Boolean = true,
        val title: String? = null,
    ) : MdBlock
    data class MathBlock(val latex: String) : MdBlock
    data class Quote(
        val lines: List<String>,
        val alertKind: MarkdownAlertKind? = null,
    ) : MdBlock
    data class BulletList(
        val items: List<String>,
        val ordered: Boolean,
        val entries: List<MdListItem> = items.mapIndexed { index, text ->
            MdListItem(text = text, depth = 0, ordered = ordered, ordinal = index + 1)
        },
    ) : MdBlock
    data class Table(
        val headers: List<String>,
        val rows: List<List<String>>,
        val alignments: List<TableAlign?> = emptyList(),
    ) : MdBlock
    data object Rule : MdBlock
}

/** Splits Markdown text into structured blocks, keeping streaming output stable without flicker. */
fun parseMarkdownBlocks(source: String, streaming: Boolean = false): List<MdBlock> {
    if (source.isBlank()) return emptyList()
    val normalized = if ('\r' in source) source.replace("\r\n", "\n") else source
    return parseMarkdownTail(normalized, startOffset = 0, streaming = streaming).blocks
}

private data class LineSpan(
    val text: String,
    val nextLineStart: Int,
    val hasNewline: Boolean,
)

private data class TailParseResult(
    val blocks: List<MdBlock>,
    val committedBlockCount: Int,
    val committedEndOffset: Int,
)

/**
 * 面向流式回复的增量 Markdown 块级解析器。
 * 当新文本以前一次输入为前缀追加时，复用已经由换行/空行稳定闭合的前缀块，
 * 仅对末尾仍在增长的尾部切片重解析；遇到未闭合代码块或跨行 `$$` 公式块时停止推进提交点，
 * 保证任意分块喂入的结果与全量 [parseMarkdownBlocks] 逐块完全一致。
 */
internal class IncrementalMarkdownParser {
    private var lastNormalized: String = ""
    private var lastStreaming: Boolean = false
    private var committedEnd: Int = 0
    private var committedBlocks: List<MdBlock> = emptyList()
    private var lastBlocks: List<MdBlock> = emptyList()

    /** 最近一次 [parse] 实际扫描的尾部字符长度（便于单测断言前缀已缓存）。 */
    internal var lastParsedTailLength: Int = 0
        private set

    fun parse(source: String, streaming: Boolean = false): List<MdBlock> {
        if (source.isBlank()) {
            lastNormalized = ""
            lastStreaming = streaming
            committedEnd = 0
            committedBlocks = emptyList()
            lastBlocks = emptyList()
            lastParsedTailLength = 0
            return emptyList()
        }
        val normalized = if ('\r' in source) source.replace("\r\n", "\n") else source
        if (normalized == lastNormalized && streaming == lastStreaming) {
            lastParsedTailLength = 0
            return lastBlocks
        }
        val canReusePrefix = lastNormalized.isNotEmpty() &&
            committedEnd > 0 &&
            committedEnd <= normalized.length &&
            normalized.length >= lastNormalized.length &&
            normalized.startsWith(lastNormalized)
        if (!canReusePrefix) {
            committedEnd = 0
            committedBlocks = emptyList()
        }

        lastParsedTailLength = normalized.length - committedEnd
        val tail = parseMarkdownTail(normalized, startOffset = committedEnd, streaming = streaming)

        val result = if (committedBlocks.isEmpty()) {
            tail.blocks
        } else if (tail.blocks.isEmpty()) {
            committedBlocks
        } else {
            ArrayList<MdBlock>(committedBlocks.size + tail.blocks.size).apply {
                addAll(committedBlocks)
                addAll(tail.blocks)
            }
        }

        if (tail.committedEndOffset > committedEnd) {
            if (tail.committedBlockCount > 0) {
                val nextCommitted = ArrayList<MdBlock>(committedBlocks.size + tail.committedBlockCount)
                nextCommitted.addAll(committedBlocks)
                for (idx in 0 until tail.committedBlockCount) {
                    nextCommitted.add(tail.blocks[idx])
                }
                committedBlocks = nextCommitted
            }
            committedEnd = tail.committedEndOffset
        }

        lastNormalized = normalized
        lastStreaming = streaming
        lastBlocks = result
        return result
    }
}

private fun sliceMarkdownLines(text: String, startOffset: Int): Pair<List<LineSpan>, List<String>> {
    val spans = ArrayList<LineSpan>()
    val lines = ArrayList<String>()
    var pos = startOffset
    val len = text.length
    while (pos <= len) {
        val nl = text.indexOf('\n', pos)
        if (nl >= 0) {
            val line = text.substring(pos, nl)
            spans.add(LineSpan(text = line, nextLineStart = nl + 1, hasNewline = true))
            lines.add(line)
            pos = nl + 1
            if (pos == len) {
                spans.add(LineSpan(text = "", nextLineStart = len, hasNewline = false))
                lines.add("")
                break
            }
        } else {
            val line = text.substring(pos, len)
            spans.add(LineSpan(text = line, nextLineStart = len, hasNewline = false))
            lines.add(line)
            break
        }
    }
    return spans to lines
}

private fun parseMarkdownTail(text: String, startOffset: Int, streaming: Boolean = false): TailParseResult {
    if (startOffset >= text.length) {
        return TailParseResult(emptyList(), committedBlockCount = 0, committedEndOffset = startOffset)
    }
    val (spans, lines) = sliceMarkdownLines(text, startOffset)
    val out = ArrayList<MdBlock>()
    var committedCount = 0
    var committedOffset = startOffset
    var canCommit = true

    fun commitUpTo(nextOffset: Int) {
        if (canCommit && nextOffset > committedOffset) {
            committedCount = out.size
            committedOffset = nextOffset
        }
    }

    var i = 0
    while (i < lines.size) {
        val line = lines[i]
        val trimmed = line.trim()
        if (trimmed.isEmpty()) {
            if (canCommit && spans[i].hasNewline) {
                commitUpTo(spans[i].nextLineStart)
            }
            i++
            continue
        }
        // Fenced code blocks (` ``` ` or `~~~`); contents are kept verbatim so maths/SVG inside code is skipped.
        val openFence = codeFencePrefix(trimmed)
        if (openFence != null) {
            val fenceInfo = parseCodeFenceInfo(trimmed.substring(openFence.length))
            val buf = StringBuilder()
            i++
            while (i < lines.size && !isClosingCodeFence(lines[i].trim(), openFence)) {
                if (buf.isNotEmpty()) buf.append('\n')
                buf.append(lines[i])
                i++
            }
            val closed = i < lines.size
            val closingSpan = if (closed) spans[i] else null
            if (closed) i++
            out.add(
                MdBlock.CodeBlock(
                    language = fenceInfo.language,
                    code = buf.toString(),
                    closed = closed,
                    title = fenceInfo.title,
                ),
            )
            if (closed && closingSpan != null && closingSpan.hasNewline) {
                commitUpTo(closingSpan.nextLineStart)
            } else {
                canCommit = false
            }
            continue
        }
        // 裸 `<svg>...</svg>` 图形块（与桌面端 `inline-svg.ts` 对齐：闭合转 SVG 渲染卡，流式未闭合转流式占位卡）。
        if (startsInlineSvgLine(line)) {
            val svgMatch = matchInlineSvgBlock(lines, i)
            if (svgMatch != null) {
                out.add(MdBlock.CodeBlock(language = "svg", code = svgMatch.svg, closed = true))
                if (svgMatch.trailingText.isNotEmpty()) {
                    out.addAll(parseMarkdownTail(svgMatch.trailingText, startOffset = 0, streaming = streaming).blocks)
                }
                if (spans[svgMatch.endLineIndex].hasNewline) {
                    commitUpTo(spans[svgMatch.endLineIndex].nextLineStart)
                } else {
                    canCommit = false
                }
                i = svgMatch.endLineIndex + 1
                continue
            }
            // 未闭合 `<svg` 禁止提前提交，等待后续补齐 `</svg>` 或结束流式。
            canCommit = false
            if (streaming) {
                val rawSvg = lines.subList(i, lines.size).joinToString("\n").trimStart()
                out.add(MdBlock.CodeBlock(language = "svg", code = rawSvg, closed = false))
                i = lines.size
                continue
            }
        }
        // Standalone single-line display maths `$$...$$` (excludes lines with multiple inline formulas
        // such as `$$x^2$$ and $$y^2$$`, or prose adjacent to a formula).
        if (isSingleLineDisplayMath(trimmed)) {
            out.add(MdBlock.MathBlock(trimmed.substring(2, trimmed.length - 2).trim()))
            if (spans[i].hasNewline) {
                commitUpTo(spans[i].nextLineStart)
            } else {
                canCommit = false
            }
            i++
            continue
        }
        // Multi-line display maths delimited by `$$` on lines of their own.
        // An unclosed `$$` block while streaming stays as plain text until closed.
        if (trimmed == "$$") {
            val closeIdx = findClosingDisplayMathLine(lines, i)
            if (closeIdx > i) {
                val body = lines.subList(i + 1, closeIdx).joinToString("\n").trim()
                if (body.isNotEmpty()) {
                    out.add(MdBlock.MathBlock(body))
                }
                if (spans[closeIdx].hasNewline) {
                    commitUpTo(spans[closeIdx].nextLineStart)
                } else {
                    canCommit = false
                }
                i = closeIdx + 1
                continue
            }
            // 未闭合的多行 `$$` 不能提前提交，需等待闭合 `$$` 到达后重新解析
            canCommit = false
        }
        // 块级 `\[ ... \]` 公式（单行或多行，对齐桌面端 `fenceBracketMath`）。
        if (trimmed.startsWith("\\[")) {
            val bracketMatch = matchDisplayBracketMathBlock(lines, i)
            if (bracketMatch != null) {
                out.add(MdBlock.MathBlock(bracketMatch.latex))
                if (spans[bracketMatch.endLineIndex].hasNewline) {
                    commitUpTo(spans[bracketMatch.endLineIndex].nextLineStart)
                } else {
                    // 闭合 `\]` 所在行尚未换行，后续流式文本可能追加同行正文使其退化为行内公式，暂不提交。
                    canCommit = false
                }
                i = bracketMatch.endLineIndex + 1
                continue
            }
            if (isPotentialUnclosedBracketMathStart(lines, i)) {
                canCommit = false
            }
        }
        // Horizontal rule
        if (RULE_REGEX.matches(trimmed)) {
            out.add(MdBlock.Rule)
            if (spans[i].hasNewline) {
                commitUpTo(spans[i].nextLineStart)
            } else {
                canCommit = false
            }
            i++
            continue
        }
        // Heading (H1–H6, stripping optional trailing `#`)
        val hMatch = HEADING_REGEX.find(trimmed)
        if (hMatch != null) {
            out.add(MdBlock.Heading(hMatch.groupValues[1].length, hMatch.groupValues[2].trim()))
            if (spans[i].hasNewline) {
                commitUpTo(spans[i].nextLineStart)
            } else {
                canCommit = false
            }
            i++
            continue
        }
        // Block quote & GitHub Alerts (`> [!NOTE]` / `TIP` / `IMPORTANT` / `WARNING` / `CAUTION`)
        if (trimmed.startsWith(">")) {
            val qLines = mutableListOf<String>()
            while (i < lines.size && lines[i].trim().startsWith(">")) {
                qLines.add(lines[i].trim().removePrefix(">").trimStart())
                i++
            }
            val alertKind = qLines.firstOrNull()?.let { parseGitHubAlertMarker(it) }
            val bodyLines = if (alertKind != null) {
                qLines.drop(1).dropWhile { it.isBlank() }
            } else {
                qLines
            }
            out.add(MdBlock.Quote(lines = bodyLines, alertKind = alertKind))
            if (i < lines.size && lines[i].isBlank() && spans[i].hasNewline) {
                commitUpTo(spans[i].nextLineStart)
                i++
            } else {
                canCommit = false
            }
            continue
        }
        // Table (supports escaped `\|`, backtick code spans containing `|`, and column alignment)
        if (trimmed.contains("|") && i + 1 < lines.size && isTableSeparatorLine(lines[i + 1])) {
            val headers = splitTableRow(trimmed)
            val alignments = parseTableAlignments(lines[i + 1])
            i += 2
            val rows = mutableListOf<List<String>>()
            while (i < lines.size && lines[i].trim().contains("|")) {
                rows.add(splitTableRow(lines[i]))
                i++
            }
            out.add(MdBlock.Table(headers = headers, rows = rows, alignments = alignments))
            if (i < lines.size && lines[i].isBlank() && spans[i].hasNewline) {
                commitUpTo(spans[i].nextLineStart)
                i++
            } else {
                canCommit = false
            }
            continue
        }
        // Unordered / ordered / nested / GFM task list
        val firstListItem = parseMarkdownListItemLine(line)
        if (firstListItem != null) {
            val entries = mutableListOf<MdListItem>()
            while (i < lines.size) {
                val parsedItem = parseMarkdownListItemLine(lines[i]) ?: break
                entries.add(parsedItem)
                i++
            }
            out.add(
                MdBlock.BulletList(
                    items = entries.map { it.text },
                    ordered = firstListItem.ordered,
                    entries = entries,
                ),
            )
            if (i < lines.size && lines[i].isBlank() && spans[i].hasNewline) {
                commitUpTo(spans[i].nextLineStart)
                i++
            } else {
                canCommit = false
            }
            continue
        }
        // Regular paragraph (breaks only before an actual block starter, not inline `$$...$$`).
        val pLines = mutableListOf<String>()
        var hasUnclosedPendingBlock = false
        while (i < lines.size) {
            val currentLine = lines[i]
            val t = currentLine.trim()
            if (pLines.isNotEmpty() && (
                    t.isEmpty() ||
                        codeFencePrefix(t) != null ||
                        RULE_REGEX.matches(t) ||
                        HEADING_REGEX.matches(t) ||
                        t.startsWith(">") ||
                        parseMarkdownListItemLine(currentLine) != null ||
                        isDisplayMathBlockStart(lines, i) ||
                        (startsInlineSvgLine(currentLine) && (matchInlineSvgBlock(lines, i) != null || streaming)) ||
                        (t.contains("|") && i + 1 < lines.size && isTableSeparatorLine(lines[i + 1]))
                    )
            ) {
                break
            }
            if (t == "$$" || isPotentialUnclosedBracketMathStart(lines, i) || startsInlineSvgLine(currentLine)) {
                hasUnclosedPendingBlock = true
            }
            pLines.add(currentLine)
            i++
        }
        out.add(MdBlock.Paragraph(pLines.joinToString("\n")))
        if (hasUnclosedPendingBlock) {
            canCommit = false
        } else if (i < lines.size && lines[i].isBlank() && spans[i].hasNewline) {
            commitUpTo(spans[i].nextLineStart)
            i++
        } else {
            canCommit = false
        }
    }
    return TailParseResult(
        blocks = out,
        committedBlockCount = committedCount,
        committedEndOffset = committedOffset,
    )
}

/** 渲染 Agent 回复的 Markdown 正文（16sp 系统字体、狐狸橙行内代码、代码块高亮/命令条、Alerts、任务列表、Mermaid/KaTeX/SVG）。 */
@Composable
fun KettuMarkdown(
    markdown: String,
    modifier: Modifier = Modifier,
    highlightQuery: String = "",
    onLinkClick: ((String) -> Unit)? = null,
    onRunShellCommand: ((command: String, mode: String) -> Unit)? = null,
    streaming: Boolean = false,
) {
    val parser = remember { IncrementalMarkdownParser() }
    val blocks = remember(markdown, streaming) { parser.parse(markdown, streaming = streaming) }
    val proseStyle = KettuType.body.copy(fontSize = 16.sp, lineHeight = 26.4.sp)

    SelectionContainer {
        Column(
            modifier = modifier,
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            blocks.forEachIndexed { blockIdx, block ->
                MarkdownBlockContent(
                    block = block,
                    blockIdx = blockIdx,
                    proseStyle = proseStyle,
                    highlightQuery = highlightQuery,
                    onLinkClick = onLinkClick,
                    onRunShellCommand = onRunShellCommand,
                )
            }
        }
    }
}

/**
 * Virtualized Markdown document viewer for long Markdown files in [FileViewerScreen],
 * composing only visible blocks inside a [LazyColumn] to keep memory and frame time bounded.
 */
@Composable
fun LazyKettuMarkdown(
    markdown: String,
    modifier: Modifier = Modifier,
    contentPadding: PaddingValues = PaddingValues(16.dp),
    highlightQuery: String = "",
    onLinkClick: ((String) -> Unit)? = null,
    onRunShellCommand: ((command: String, mode: String) -> Unit)? = null,
) {
    val blocks = remember(markdown) { parseMarkdownBlocks(markdown, streaming = false) }
    val proseStyle = KettuType.body.copy(fontSize = 16.sp, lineHeight = 26.4.sp)

    SelectionContainer {
        LazyColumn(
            modifier = modifier,
            contentPadding = contentPadding,
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            itemsIndexed(blocks, key = { idx, _ -> idx }) { blockIdx, block ->
                MarkdownBlockContent(
                    block = block,
                    blockIdx = blockIdx,
                    proseStyle = proseStyle,
                    highlightQuery = highlightQuery,
                    onLinkClick = onLinkClick,
                    onRunShellCommand = onRunShellCommand,
                )
            }
        }
    }
}

@Composable
private fun MarkdownBlockContent(
    block: MdBlock,
    blockIdx: Int,
    proseStyle: TextStyle,
    highlightQuery: String,
    onLinkClick: ((String) -> Unit)?,
    onRunShellCommand: ((command: String, mode: String) -> Unit)?,
) {
    val colors = Palette.colors
    when (block) {
        is MdBlock.Heading -> {
            val size = when (block.level) {
                1 -> 19.sp
                2 -> 17.5.sp
                3 -> 16.5.sp
                4 -> 16.sp
                5 -> 15.sp
                else -> 14.5.sp
            }
            if (blockIdx > 0) Spacer(Modifier.height(4.dp))
            InlineMarkdownText(
                text = block.text,
                style = proseStyle.copy(
                    fontSize = size,
                    lineHeight = (size.value * 1.38f).sp,
                    fontWeight = FontWeight.SemiBold,
                ),
                color = if (block.level >= 6) colors.ink2 else colors.threadInk,
                highlightQuery = highlightQuery,
                onLinkClick = onLinkClick,
            )
        }
        is MdBlock.Paragraph -> {
            InlineMarkdownText(
                text = block.text,
                style = proseStyle,
                color = colors.prose,
                highlightQuery = highlightQuery,
                onLinkClick = onLinkClick,
            )
        }
        is MdBlock.Quote -> {
            val alertKind = block.alertKind
            val accentColor = when (alertKind) {
                MarkdownAlertKind.NOTE -> colors.primaryInk
                MarkdownAlertKind.TIP -> colors.success
                MarkdownAlertKind.IMPORTANT -> colors.merged
                MarkdownAlertKind.WARNING -> colors.warning
                MarkdownAlertKind.CAUTION -> colors.danger
                null -> colors.lineStrong
            }
            val barModifier = Modifier
                .fillMaxWidth()
                .drawBehind {
                    val barWidth = 2.dp.toPx()
                    val radius = CornerRadius(1.dp.toPx(), 1.dp.toPx())
                    drawRoundRect(
                        color = accentColor,
                        topLeft = Offset(0f, 2.dp.toPx()),
                        size = Size(barWidth, (size.height - 4.dp.toPx()).coerceAtLeast(12.dp.toPx())),
                        cornerRadius = radius,
                    )
                }
                .padding(start = if (alertKind != null) 14.dp else 12.dp)

            if (alertKind != null) {
                val alertIcon = when (alertKind) {
                    MarkdownAlertKind.NOTE -> KettuIcon.Info
                    MarkdownAlertKind.TIP -> KettuIcon.Bulb
                    MarkdownAlertKind.IMPORTANT -> KettuIcon.AlertCircle
                    MarkdownAlertKind.WARNING -> KettuIcon.Alert
                    MarkdownAlertKind.CAUTION -> KettuIcon.StopCircle
                }
                Column(
                    modifier = barModifier,
                    verticalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        KettuIconView(icon = alertIcon, size = 15.dp, tint = accentColor)
                        Text(
                            text = KettuStrings.t(alertKind.titleKey),
                            style = proseStyle.copy(
                                fontSize = 14.sp,
                                lineHeight = 20.sp,
                                fontWeight = FontWeight.SemiBold,
                            ),
                            color = accentColor,
                        )
                    }
                    if (block.lines.isNotEmpty()) {
                        InlineMarkdownText(
                            text = block.lines.joinToString("\n"),
                            style = proseStyle,
                            color = colors.prose,
                            highlightQuery = highlightQuery,
                            onLinkClick = onLinkClick,
                        )
                    }
                }
            } else {
                Box(modifier = barModifier) {
                    InlineMarkdownText(
                        text = block.lines.joinToString("\n"),
                        style = proseStyle,
                        color = colors.ink2,
                        highlightQuery = highlightQuery,
                        onLinkClick = onLinkClick,
                    )
                }
            }
        }
        is MdBlock.BulletList -> {
            Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                block.entries.forEach { entry ->
                    val checked = entry.taskChecked
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(start = (entry.depth * 16).dp),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalAlignment = Alignment.Top,
                    ) {
                        if (checked != null) {
                            Box(
                                modifier = Modifier
                                    .padding(top = 5.dp)
                                    .size(16.dp)
                                    .clip(RoundedCornerShape(4.dp))
                                    .then(
                                        if (checked) {
                                            Modifier.background(colors.primaryInk)
                                        } else {
                                            Modifier.border(
                                                width = 1.5.dp,
                                                color = colors.lineStrong,
                                                shape = RoundedCornerShape(4.dp),
                                            )
                                        },
                                    ),
                                contentAlignment = Alignment.Center,
                            ) {
                                if (checked) {
                                    KettuIconView(
                                        icon = KettuIcon.Check,
                                        size = 11.dp,
                                        tint = colors.onFill,
                                    )
                                }
                            }
                        } else {
                            val marker = if (entry.ordered) {
                                "${entry.ordinal}."
                            } else {
                                when (entry.depth) {
                                    0 -> "•"
                                    1 -> "◦"
                                    else -> "▪"
                                }
                            }
                            Text(
                                text = marker,
                                style = proseStyle,
                                color = colors.ink3,
                            )
                        }
                        InlineMarkdownText(
                            text = entry.text,
                            style = if (checked == true) {
                                proseStyle.copy(textDecoration = TextDecoration.LineThrough)
                            } else {
                                proseStyle
                            },
                            color = if (checked == true) colors.ink3 else colors.prose,
                            highlightQuery = highlightQuery,
                            onLinkClick = onLinkClick,
                            modifier = Modifier.weight(1f),
                        )
                    }
                }
            }
        }
        is MdBlock.Rule -> {
            HorizontalDivider(color = colors.line, thickness = 0.5.dp)
        }
        is MdBlock.Table -> {
            MarkdownTableView(
                table = block,
                highlightQuery = highlightQuery,
                onLinkClick = onLinkClick,
            )
        }
        is MdBlock.MathBlock -> {
            RichRenderCard(kind = "math", source = block.latex)
        }
        is MdBlock.CodeBlock -> {
            val langLower = block.language.lowercase()
            if (langLower == "mermaid" || langLower == "svg" || (langLower == "math" && block.code.isNotBlank())) {
                RichRenderCard(kind = langLower, source = block.code, closed = block.closed)
            } else {
                MarkdownCodeCard(
                    language = block.language,
                    code = block.code,
                    closed = block.closed,
                    title = block.title,
                    onRunShellCommand = onRunShellCommand,
                )
            }
        }
    }
}

@Composable
private fun InlineMarkdownText(
    text: String,
    style: TextStyle,
    color: Color,
    highlightQuery: String,
    onLinkClick: ((String) -> Unit)?,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val density = LocalDensity.current
    val screenWidthDp = LocalConfiguration.current.screenWidthDp
    val codeBg = if (colors.isDark) Color(0x26F27642) else Color(0x16F2581B)
    val codeBorder = if (colors.isDark) Color(0x2EF27642) else Color(0x1CF2581B)

    val nodes = remember(text) { parseInlineMarkdown(text) }
    val fontSizeDp = (style.fontSize.value * density.fontScale).coerceAtLeast(10f)
    val fontSizeCss = fontSizeDp.roundToInt().coerceIn(10, 48)
    val densityBucket = (density.density * 100f).roundToInt()
    val mathColorHex = remember(color, colors.isDark) { colorToRgbHex(color, colors.isDark) }
    val boldMathColorHex = remember(colors.threadInk, colors.isDark) { colorToRgbHex(colors.threadInk, colors.isDark) }

    val inlineMathKeys = remember(nodes, colors.isDark, mathColorHex, boldMathColorHex, fontSizeCss, densityBucket) {
        val keys = LinkedHashSet<RichRenderKey>()
        fun collect(list: List<InlineMdNode>, inBold: Boolean) {
            for (node in list) {
                when (node) {
                    is InlineMdNode.Math -> keys.add(
                        RichRenderKey(
                            kind = RichRenderKind.INLINE_MATH,
                            source = node.latex,
                            dark = colors.isDark,
                            colorHex = if (inBold) boldMathColorHex else mathColorHex,
                            fontSizeCss = fontSizeCss,
                            densityBucket = densityBucket,
                        ),
                    )
                    is InlineMdNode.Bold -> collect(node.children, inBold = true)
                    is InlineMdNode.Italic -> collect(node.children, inBold = inBold)
                    is InlineMdNode.Strike -> collect(node.children, inBold = inBold)
                    else -> Unit
                }
            }
        }
        collect(nodes, inBold = false)
        keys.toList()
    }

    LaunchedEffect(inlineMathKeys) {
        for (key in inlineMathKeys) {
            RichBlockRenderer.request(context, key)
        }
    }

    // Observe only the inline formulas present in this paragraph so unrelated renders never recompose it.
    val renderedMath = inlineMathKeys.associateWith { RichBlockRenderer.peek(it) }
    val maxInlineWidthDp = (screenWidthDp - 48).coerceAtLeast(160).toFloat()

    val inlineContent = HashMap<String, InlineTextContent>()
    var mathIndex = 0
    val annotated = buildAnnotatedString {
        fun appendNodes(list: List<InlineMdNode>, inBold: Boolean) {
            for (node in list) {
                when (node) {
                    is InlineMdNode.Text -> append(node.text)
                    is InlineMdNode.Code -> {
                        append("\u2009")
                        val codeStart = length
                        pushStringAnnotation("INLINE_CODE", "1")
                        withStyle(
                            SpanStyle(
                                fontFamily = KettuMonoFont,
                                fontSize = (style.fontSize.value - 1.7f).coerceAtLeast(12f).sp,
                                color = colors.codeInline,
                            ),
                        ) {
                            append("\u2009${node.code}\u2009")
                        }
                        pop()
                        if (length > codeStart) {
                            append("\u2009")
                        }
                    }
                    is InlineMdNode.Math -> {
                        val key = RichRenderKey(
                            kind = RichRenderKind.INLINE_MATH,
                            source = node.latex,
                            dark = colors.isDark,
                            colorHex = if (inBold) boldMathColorHex else mathColorHex,
                            fontSizeCss = fontSizeCss,
                            densityBucket = densityBucket,
                        )
                        val result = renderedMath[key]
                        if (result is RichRenderResult.Drawn) {
                            val id = "math_${mathIndex++}"
                            val fitScale = if (result.widthDp > maxInlineWidthDp) {
                                maxInlineWidthDp / result.widthDp
                            } else {
                                1f
                            }
                            val displayW = (result.widthDp * fitScale).coerceAtLeast(4f)
                            val displayH = (result.heightDp * fitScale).coerceAtLeast(8f)
                            val displayBaseline = result.baselineDp * fitScale
                            val shiftDp = computeInlineMathVerticalShiftDp(
                                heightDp = displayH,
                                baselineDp = displayBaseline,
                                fontSizeDp = fontSizeDp,
                            )
                            appendInlineContent(id = id, alternateText = node.latex)
                            inlineContent[id] = InlineTextContent(
                                placeholder = Placeholder(
                                    width = with(density) { displayW.dp.toSp() },
                                    height = with(density) { displayH.dp.toSp() },
                                    placeholderVerticalAlign = PlaceholderVerticalAlign.TextCenter,
                                ),
                            ) {
                                Image(
                                    bitmap = result.bitmap,
                                    contentDescription = node.latex,
                                    contentScale = ContentScale.Fit,
                                    modifier = Modifier
                                        .fillMaxSize()
                                        .graphicsLayer {
                                            translationY = with(density) { shiftDp.dp.toPx() }
                                        },
                                )
                            }
                        } else if (result is RichRenderResult.Failed) {
                            val (fine, wrong) = splitMathErrorSource(node.latex, result.errorStart)
                            val monoStyle = SpanStyle(
                                fontFamily = KettuMonoFont,
                                fontSize = (style.fontSize.value - 1.5f).coerceAtLeast(12f).sp,
                            )
                            if (fine.isNotEmpty()) {
                                withStyle(monoStyle.copy(color = colors.ink)) { append(fine) }
                            }
                            if (wrong.isNotEmpty()) {
                                withStyle(monoStyle.copy(color = colors.dangerStrong)) { append(wrong) }
                            }
                        } else {
                            // Pending off-screen KaTeX render: show faint mono source until ready.
                            withStyle(
                                SpanStyle(
                                    fontFamily = KettuMonoFont,
                                    fontSize = (style.fontSize.value - 1.5f).coerceAtLeast(12f).sp,
                                    color = colors.ink3,
                                ),
                            ) {
                                append(node.latex)
                            }
                        }
                    }
                    is InlineMdNode.Bold -> {
                        withStyle(SpanStyle(fontWeight = FontWeight.SemiBold, color = colors.threadInk)) {
                            appendNodes(node.children, inBold = true)
                        }
                    }
                    is InlineMdNode.Italic -> {
                        withStyle(SpanStyle(fontStyle = FontStyle.Italic)) {
                            appendNodes(node.children, inBold = inBold)
                        }
                    }
                    is InlineMdNode.Strike -> {
                        withStyle(SpanStyle(textDecoration = TextDecoration.LineThrough, color = colors.ink3)) {
                            appendNodes(node.children, inBold = inBold)
                        }
                    }
                    is InlineMdNode.Link -> {
                        val isBare = node.label == node.url
                        val linkColor = if (isBare) colors.control else colors.ink
                        val linkSpanStyle = SpanStyle(
                            color = linkColor,
                            textDecoration = TextDecoration.Underline,
                        )
                        if (onLinkClick != null) {
                            val link = LinkAnnotation.Url(
                                url = node.url,
                                styles = TextLinkStyles(style = linkSpanStyle),
                                linkInteractionListener = { onLinkClick(node.url) },
                            )
                            pushLink(link)
                            append(node.label)
                            pop()
                        } else {
                            withStyle(linkSpanStyle) {
                                append(node.label)
                            }
                        }
                    }
                }
            }
        }
        appendNodes(nodes, inBold = false)

        if (highlightQuery.length >= 2) {
            val plain = toString()
            val lowerPlain = plain.lowercase()
            val lowerQuery = highlightQuery.lowercase()
            var idx = lowerPlain.indexOf(lowerQuery)
            while (idx >= 0) {
                addStyle(SpanStyle(background = colors.searchMark), idx, idx + lowerQuery.length)
                idx = lowerPlain.indexOf(lowerQuery, idx + lowerQuery.length)
            }
        }
    }

    var textLayoutResult by remember(annotated) { mutableStateOf<TextLayoutResult?>(null) }
    val codeAnnotations = remember(annotated) {
        annotated.getStringAnnotations("INLINE_CODE", 0, annotated.length)
    }

    val drawCodePillsModifier = modifier.drawBehind {
        val layout = textLayoutResult ?: return@drawBehind
        if (codeAnnotations.isEmpty()) return@drawBehind
        val radius = CornerRadius(5.dp.toPx(), 5.dp.toPx())
        val padX = 2.dp.toPx()
        val insetY = 2.dp.toPx()
        val strokeWidth = 0.5.dp.toPx()
        val maxIdx = annotated.length - 1
        if (maxIdx < 0) return@drawBehind

        for (ann in codeAnnotations) {
            val start = ann.start.coerceIn(0, maxIdx)
            val endExclusive = ann.end.coerceIn(start + 1, annotated.length)
            val startLine = layout.getLineForOffset(start)
            val endLine = layout.getLineForOffset((endExclusive - 1).coerceAtLeast(start))

            for (line in startLine..endLine) {
                val segStart = if (line == startLine) start else layout.getLineStart(line)
                val segEndExclusive = if (line == endLine) endExclusive else layout.getLineEnd(line, visibleEnd = true)
                if (segEndExclusive <= segStart) continue

                val firstBox = layout.getBoundingBox(segStart.coerceIn(0, maxIdx))
                val lastBox = layout.getBoundingBox((segEndExclusive - 1).coerceIn(0, maxIdx))
                val left = (minOf(firstBox.left, lastBox.left) - padX).coerceAtLeast(0f)
                val right = (maxOf(firstBox.right, lastBox.right) + padX).coerceAtMost(size.width)
                val lineTop = layout.getLineTop(line)
                val lineBottom = layout.getLineBottom(line)
                val boxTop = (lineTop + insetY).coerceAtMost(lineBottom - 2f)
                val boxHeight = (lineBottom - lineTop - insetY * 2f).coerceAtLeast(10f)
                val boxWidth = (right - left).coerceAtLeast(4f)

                drawRoundRect(
                    color = codeBg,
                    topLeft = Offset(left, boxTop),
                    size = Size(boxWidth, boxHeight),
                    cornerRadius = radius,
                )
                drawRoundRect(
                    color = codeBorder,
                    topLeft = Offset(left, boxTop),
                    size = Size(boxWidth, boxHeight),
                    cornerRadius = radius,
                    style = Stroke(width = strokeWidth),
                )
            }
        }
    }

    Text(
        text = annotated,
        inlineContent = inlineContent,
        style = style,
        color = color,
        modifier = drawCodePillsModifier,
        onTextLayout = { textLayoutResult = it },
    )
}

private const val CODE_COLLAPSE_THRESHOLD = 20
private const val CODE_COLLAPSED_PREVIEW_LINES = 7
private const val CODE_COLLAPSED_RENDER_LINES = 9
private const val CODE_COLLAPSED_MAX_CHARS = 2_400
private const val CODE_COMMAND_BAR_MAX_LINES = 12
private const val CODE_COMMAND_BAR_MAX_CHARS = 1_200
private const val CODE_EXPANDED_INITIAL_LINES = 200
private const val CODE_EXPANDED_INITIAL_CHARS = 24_000
private const val CODE_MAX_HIGHLIGHT_CHARS = 60_000

/** Returns a bounded prefix of [source] containing at most [maxLines] lines and [maxChars] chars. */
private fun sliceCodePrefix(source: String, maxLines: Int, maxChars: Int): String {
    if (source.isEmpty()) return ""
    val hardLimit = minOf(source.length, maxChars)
    var linesSeen = 1
    var i = 0
    while (i < hardLimit) {
        if (source[i] == '\n') {
            if (linesSeen >= maxLines) {
                return source.substring(0, i)
            }
            linesSeen++
        }
        i++
    }
    return if (hardLimit < source.length) source.substring(0, hardLimit) + "\u2026" else source
}

private val NUMERIC_TABLE_CELL_REGEX = Regex(
    """^[~≈±+\-$€£¥]?\d[\d,_.\s]*(?:[%kKmMbBgGtT]|ms|s|px|pt|dp|KB|MB|GB|TB|GiB|MiB)?(?:\s*/\s*\w+)?$""",
)

private val SVG_BG_RECT_REGEX = Regex(
    """<rect\b[^>]*(?:width\s*=\s*["']100%["'][^>]*height\s*=\s*["']100%["']|height\s*=\s*["']100%["'][^>]*width\s*=\s*["']100%["'])[^>]*>""",
    RegexOption.IGNORE_CASE,
)
private val SVG_TRANSPARENT_FILL_REGEX = Regex(
    """fill\s*[:=]\s*["']?(?:none|transparent)\b""",
    RegexOption.IGNORE_CASE,
)
private val SVG_DARK_COLOR_REGEX = Regex(
    """(?:stroke|fill)\s*[:=]\s*["']?(?:#0[0-5a-f0-9]{2,5}|#1[0-5a-f0-9]{2,5}|#2[0-5a-f0-9]{2,5}|#3[0-5a-f0-9]{2,5}|black|rgb\(\s*[0-6]?\d\s*,)""",
    RegexOption.IGNORE_CASE,
)
private val SVG_LIGHT_COLOR_REGEX = Regex(
    """(?:stroke|fill)\s*[:=]\s*["']?(?:white|#[c-f][0-9a-f]{2,5}|currentColor)\b""",
    RegexOption.IGNORE_CASE,
)

/** Returns true when an SVG uses dark ink without an opaque background rect, needing a light backdrop in dark mode. */
internal fun svgNeedsLightPaper(source: String): Boolean {
    val bgRect = SVG_BG_RECT_REGEX.find(source)?.value
    if (bgRect != null && !SVG_TRANSPARENT_FILL_REGEX.containsMatchIn(bgRect)) {
        return false
    }
    if (SVG_DARK_COLOR_REGEX.containsMatchIn(source)) {
        return true
    }
    return !SVG_LIGHT_COLOR_REGEX.containsMatchIn(source)
}

@Composable
private fun BareIconAction(
    icon: KettuIcon,
    contentDescription: String,
    tint: Color,
    onClick: () -> Unit,
) {
    Box(
        modifier = Modifier
            .size(30.dp)
            .clip(RoundedCornerShape(8.dp))
            .clickable(onClick = onClick)
            .semantics { this.contentDescription = contentDescription },
        contentAlignment = Alignment.Center,
    ) {
        KettuIconView(icon = icon, size = 15.dp, tint = tint)
    }
}

/** Sunken frameless code block with compact short mode, syntax highlighting, >20-line folding, and clean shell command bar. */
@Composable
fun MarkdownCodeCard(
    language: String,
    code: String,
    modifier: Modifier = Modifier,
    closed: Boolean = true,
    title: String? = null,
    onRunShellCommand: ((command: String, mode: String) -> Unit)? = null,
) {
    val colors = Palette.colors
    val clipboard = LocalClipboardManager.current
    var copied by remember(code) { mutableStateOf(false) }
    var expanded by remember(code) { mutableStateOf(false) }
    var showFullExpanded by remember(code) { mutableStateOf(false) }
    val headerLabel = title?.takeIf { it.isNotBlank() } ?: language
    val isShell = language.lowercase() in setOf("sh", "bash", "zsh", "shell", "console")
    val trimmedCode = remember(code) { if (code.endsWith("\n")) code.dropLast(1) else code }
    val lineCount = remember(trimmedCode) { if (trimmedCode.isEmpty()) 0 else trimmedCode.count { it == '\n' } + 1 }
    val isCommandBar = isShell &&
        title.isNullOrBlank() &&
        onRunShellCommand != null &&
        lineCount <= CODE_COMMAND_BAR_MAX_LINES &&
        trimmedCode.length <= CODE_COMMAND_BAR_MAX_CHARS
    val isCompact = !isCommandBar && headerLabel.isBlank() && lineCount <= 3
    val canCollapse = !isCommandBar && closed && lineCount > CODE_COLLAPSE_THRESHOLD
    val isCollapsed = canCollapse && !expanded
    val needsExpandedSlice = !isCollapsed &&
        !showFullExpanded &&
        (lineCount > CODE_EXPANDED_INITIAL_LINES || trimmedCode.length > CODE_EXPANDED_INITIAL_CHARS)
    val displayCode = remember(trimmedCode, isCollapsed, needsExpandedSlice) {
        when {
            isCollapsed -> sliceCodePrefix(trimmedCode, CODE_COLLAPSED_RENDER_LINES, CODE_COLLAPSED_MAX_CHARS)
            needsExpandedSlice -> sliceCodePrefix(trimmedCode, CODE_EXPANDED_INITIAL_LINES, CODE_EXPANDED_INITIAL_CHARS)
            else -> trimmedCode
        }
    }
    val resolvedLanguage = remember(language, title) {
        CodeLanguage.fromName(language) ?: title?.let { CodeLanguage.fromPath(it) }
    }
    val highlightedCode = remember(displayCode, resolvedLanguage, colors.isDark) {
        if (displayCode.length > CODE_MAX_HIGHLIGHT_CHARS) {
            AnnotatedString(displayCode)
        } else {
            highlightCodeBlock(displayCode, resolvedLanguage, colors)
        }
    }
    val shape = RoundedCornerShape(12.dp)
    val ringModifier = if (colors.codeBlockRing != Color.Transparent) {
        Modifier.border(0.5.dp, colors.codeBlockRing, shape)
    } else {
        Modifier
    }

    if (isCommandBar) {
        val lines = remember(trimmedCode) { trimmedCode.split('\n') }
        Row(
            modifier = modifier
                .fillMaxWidth()
                .clip(shape)
                .background(colors.codeBlock)
                .then(ringModifier)
                .padding(start = 13.dp, end = 8.dp, top = 8.dp, bottom = 8.dp),
            verticalAlignment = Alignment.Top,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Column(
                modifier = Modifier
                    .weight(1f)
                    .horizontalScroll(rememberScrollState())
                    .padding(vertical = 3.dp),
                verticalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                lines.forEach { line ->
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(
                            text = "$",
                            style = KettuType.code.copy(lineHeight = 19.sp),
                            color = colors.threadFaint,
                        )
                        Text(
                            text = line,
                            style = KettuType.code.copy(lineHeight = 19.sp),
                            color = colors.ink,
                        )
                    }
                }
            }
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                BareIconAction(
                    icon = if (copied) KettuIcon.Check else KettuIcon.Copy,
                    contentDescription = if (copied) KettuStrings.t("Copied") else KettuStrings.t("Copy"),
                    tint = if (copied) colors.ok else colors.threadMuted,
                    onClick = {
                        clipboard.setText(AnnotatedString(code))
                        copied = true
                    },
                )
                Text(
                    text = KettuStrings.t("Run"),
                    style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                    color = colors.primaryInk,
                    modifier = Modifier
                        .clip(RoundedCornerShape(999.dp))
                        .background(colors.primaryBg)
                        .clickable { onRunShellCommand?.invoke(code.trim(), "run") }
                        .padding(horizontal = 10.dp, vertical = 5.dp),
                )
                BareIconAction(
                    icon = KettuIcon.Terminal,
                    contentDescription = KettuStrings.t("Put in terminal"),
                    tint = colors.threadMuted,
                    onClick = { onRunShellCommand?.invoke(code.trim(), "paste") },
                )
            }
        }
        return
    }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .clip(shape)
            .background(colors.codeBlock)
            .then(ringModifier),
    ) {
        if (!isCompact) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 12.dp, end = 4.dp, top = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(
                    text = headerLabel,
                    style = KettuType.tag.copy(fontFamily = KettuMonoFont),
                    color = colors.threadMuted,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                BareIconAction(
                    icon = if (copied) KettuIcon.Check else KettuIcon.Copy,
                    contentDescription = if (copied) KettuStrings.t("Copied") else KettuStrings.t("Copy"),
                    tint = if (copied) colors.ok else colors.threadMuted,
                    onClick = {
                        clipboard.setText(AnnotatedString(code))
                        copied = true
                    },
                )
            }
        }
        Box(modifier = Modifier.fillMaxWidth()) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .then(if (isCollapsed) Modifier.heightIn(max = 160.dp).clipToBounds() else Modifier)
                    .horizontalScroll(rememberScrollState())
                    .padding(
                        start = 12.dp,
                        end = if (isCompact) 38.dp else 12.dp,
                        top = if (isCompact) 10.dp else 4.dp,
                        bottom = if (isCollapsed) 26.dp else 10.dp,
                    ),
            ) {
                Text(
                    text = highlightedCode,
                    style = KettuType.code.copy(lineHeight = 19.sp),
                    color = colors.ink,
                )
            }
            if (isCollapsed) {
                Box(
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .fillMaxWidth()
                        .height(52.dp)
                        .background(
                            Brush.verticalGradient(
                                listOf(
                                    colors.codeBlock.copy(alpha = 0f),
                                    colors.codeBlock.copy(alpha = 0.92f),
                                    colors.codeBlock,
                                ),
                            ),
                        ),
                )
            }
            if (isCompact) {
                Box(
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(top = 4.dp, end = 4.dp),
                ) {
                    BareIconAction(
                        icon = if (copied) KettuIcon.Check else KettuIcon.Copy,
                        contentDescription = if (copied) KettuStrings.t("Copied") else KettuStrings.t("Copy"),
                        tint = if (copied) colors.ok else colors.threadMuted,
                        onClick = {
                            clipboard.setText(AnnotatedString(code))
                            copied = true
                        },
                    )
                }
            }
        }
        if (canCollapse || needsExpandedSlice) {
            val remaining = (lineCount - CODE_COLLAPSED_PREVIEW_LINES).coerceAtLeast(1)
            val expandedRemaining = (lineCount - CODE_EXPANDED_INITIAL_LINES).coerceAtLeast(1)
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(bottom = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (needsExpandedSlice) {
                    Row(
                        modifier = Modifier
                            .clip(RoundedCornerShape(999.dp))
                            .background(colors.card.copy(alpha = 0.85f))
                            .border(0.5.dp, colors.lineSubtle, RoundedCornerShape(999.dp))
                            .clickable { showFullExpanded = true }
                            .padding(horizontal = 10.dp, vertical = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        Text(
                            text = KettuStrings.tf("Show ^[%lld more line](inflect: true)", expandedRemaining),
                            style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                            color = colors.control,
                        )
                    }
                }
                if (canCollapse) {
                    Row(
                        modifier = Modifier
                            .clip(RoundedCornerShape(999.dp))
                            .background(colors.card.copy(alpha = 0.85f))
                            .border(0.5.dp, colors.lineSubtle, RoundedCornerShape(999.dp))
                            .clickable {
                                if (expanded) {
                                    expanded = false
                                    showFullExpanded = false
                                } else {
                                    expanded = true
                                }
                            }
                            .padding(horizontal = 10.dp, vertical = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        Text(
                            text = if (expanded) {
                                KettuStrings.t("Show less")
                            } else {
                                KettuStrings.tf("Show ^[%lld more line](inflect: true)", remaining)
                            },
                            style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                            color = colors.ink2,
                        )
                        KettuIconView(
                            icon = if (expanded) KettuIcon.ChevronUp else KettuIcon.ChevronDown,
                            size = 12.dp,
                            tint = colors.ink3,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun MarkdownTableView(
    table: MdBlock.Table,
    highlightQuery: String = "",
    onLinkClick: ((String) -> Unit)? = null,
) {
    val colors = Palette.colors
    val clipboard = LocalClipboardManager.current
    var copied by remember(table) { mutableStateOf(false) }

    val numericColumns = remember(table) {
        if (table.rows.isEmpty()) {
            emptySet()
        } else {
            val colCount = maxOf(table.headers.size, table.rows.maxOfOrNull { it.size } ?: 0)
            buildSet {
                for (col in 0 until colCount) {
                    var sawValue = false
                    var allNumeric = true
                    for (row in table.rows) {
                        val raw = row.getOrNull(col)?.trim().orEmpty()
                        if (raw.isEmpty() || raw == "-" || raw == "—" || raw == "N/A") continue
                        sawValue = true
                        if (!NUMERIC_TABLE_CELL_REGEX.matches(raw)) {
                            allNumeric = false
                            break
                        }
                    }
                    if (sawValue && allNumeric) add(col)
                }
            }
        }
    }

    Column(modifier = Modifier.fillMaxWidth()) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState()),
        ) {
            Row(
                modifier = Modifier.padding(vertical = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                table.headers.forEachIndexed { col, header ->
                    val align = resolveTableColumnAlign(table.alignments.getOrNull(col), col in numericColumns)
                    InlineMarkdownText(
                        text = header,
                        style = KettuType.facts.copy(
                            fontSize = 12.5.sp,
                            fontWeight = FontWeight.Medium,
                            textAlign = align,
                        ),
                        color = colors.ink3,
                        highlightQuery = highlightQuery,
                        onLinkClick = onLinkClick,
                        modifier = Modifier.width(120.dp),
                    )
                }
            }
            HorizontalDivider(color = colors.line, thickness = 1.dp)
            table.rows.forEachIndexed { rowIdx, row ->
                if (rowIdx > 0) {
                    HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)
                }
                Row(
                    modifier = Modifier.padding(vertical = 8.dp),
                    horizontalArrangement = Arrangement.spacedBy(16.dp),
                ) {
                    row.forEachIndexed { col, cell ->
                        val align = resolveTableColumnAlign(table.alignments.getOrNull(col), col in numericColumns)
                        InlineMarkdownText(
                            text = cell,
                            style = KettuType.facts.copy(textAlign = align),
                            color = colors.prose,
                            highlightQuery = highlightQuery,
                            onLinkClick = onLinkClick,
                            modifier = Modifier.width(120.dp),
                        )
                    }
                }
            }
        }
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.End,
        ) {
            BareIconAction(
                icon = if (copied) KettuIcon.Check else KettuIcon.Copy,
                contentDescription = if (copied) KettuStrings.t("Copied") else KettuStrings.t("Copy table"),
                tint = if (copied) colors.ok else colors.threadFaint,
                onClick = {
                    val escapedHeaders = table.headers.joinToString(" | ") { it.replace("|", "\\|").replace("\n", " ") }
                    val sep = table.headers.joinToString(" | ") { "---" }
                    val body = table.rows.joinToString("\n") { row ->
                        "| " + row.joinToString(" | ") { it.replace("|", "\\|").replace("\n", " ") } + " |"
                    }
                    clipboard.setText(AnnotatedString("| $escapedHeaders |\n| $sep |\n$body"))
                    copied = true
                },
            )
        }
    }
}

private fun resolveTableColumnAlign(explicit: TableAlign?, isNumeric: Boolean): TextAlign = when (explicit) {
    TableAlign.LEFT -> TextAlign.Start
    TableAlign.CENTER -> TextAlign.Center
    TableAlign.RIGHT -> TextAlign.End
    null -> if (isNumeric) TextAlign.End else TextAlign.Start
}

/** Compact sunken placeholder shown while a Mermaid or SVG fence is streaming or rendering. */
@Composable
private fun DiagramStreamingStrip(
    kind: String,
    source: String,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    var showSource by remember(source) { mutableStateOf(false) }
    val shape = RoundedCornerShape(12.dp)
    val ringModifier = if (colors.codeBlockRing != Color.Transparent) {
        Modifier.border(0.5.dp, colors.codeBlockRing, shape)
    } else {
        Modifier
    }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .clip(shape)
            .background(colors.codeBlock)
            .then(ringModifier),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 40.dp)
                .padding(horizontal = 12.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(7.dp)
                    .clip(CircleShape)
                    .background(colors.fox),
            )
            Text(
                text = if (kind == "svg") KettuStrings.t("Drawing SVG…") else KettuStrings.t("Drawing diagram…"),
                style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                color = colors.threadMuted,
                modifier = Modifier.weight(1f),
            )
            if (source.isNotBlank()) {
                Text(
                    text = if (showSource) KettuStrings.t("Hide source") else KettuStrings.t("Show the source"),
                    style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                    color = colors.ink3,
                    modifier = Modifier
                        .clip(RoundedCornerShape(6.dp))
                        .clickable { showSource = !showSource }
                        .padding(horizontal = 6.dp, vertical = 3.dp),
                )
            }
        }
        if (showSource && source.isNotBlank()) {
            HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState())
                    .padding(horizontal = 12.dp, vertical = 10.dp),
            ) {
                Text(
                    text = source,
                    style = KettuType.code,
                    color = colors.ink,
                )
            }
        }
    }
}

/**
 * Renders display maths (`math`), Mermaid diagrams (`mermaid`), and SVG pictures (`svg`) using the
 * bundled offline KaTeX + Mermaid engine via [RichBlockRenderer].
 *
 * Mermaid and SVG render framelessly inline with bare top-right icon controls (no outer card box,
 * no header strip, no checkerboard grid), dark-mode soft light paper backdrop for dark-ink SVGs,
 * and same-theme frameless full-screen zoom.
 */
@SuppressLint("SetJavaScriptEnabled")
@Composable
fun RichRenderCard(
    kind: String,
    source: String,
    modifier: Modifier = Modifier,
    closed: Boolean = true,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val density = LocalDensity.current
    val clipboard = LocalClipboardManager.current
    var showSource by remember(source) { mutableStateOf(false) }
    var copied by remember(source) { mutableStateOf(false) }
    var fullScreen by remember(source) { mutableStateOf(false) }
    var paperOverride by remember(source) { mutableStateOf<Boolean?>(null) }
    val isDark = colors.isDark
    val useSvgPaper = kind == "svg" && isDark && (paperOverride ?: remember(source) { svgNeedsLightPaper(source) })

    if (!closed && (kind == "mermaid" || kind == "svg")) {
        DiagramStreamingStrip(kind = kind, source = source, modifier = modifier)
        return
    }

    val renderKind = when (kind) {
        "mermaid" -> RichRenderKind.MERMAID
        "svg" -> RichRenderKind.SVG
        else -> RichRenderKind.DISPLAY_MATH
    }
    val mathColorHex = remember(colors.ink, isDark) { colorToRgbHex(colors.ink, isDark) }
    val mathFontSizeCss = (17.5f * density.fontScale).roundToInt().coerceIn(12, 52)
    val densityBucket = (density.density * 100f).roundToInt()
    val renderKey = remember(renderKind, source, isDark, mathColorHex, mathFontSizeCss, densityBucket) {
        RichRenderKey(
            kind = renderKind,
            source = source,
            dark = isDark,
            colorHex = if (renderKind == RichRenderKind.DISPLAY_MATH) mathColorHex else "",
            fontSizeCss = if (renderKind == RichRenderKind.DISPLAY_MATH) mathFontSizeCss else 16,
            densityBucket = densityBucket,
        )
    }

    LaunchedEffect(renderKey, showSource) {
        if (!showSource) {
            RichBlockRenderer.request(context, renderKey)
        }
    }
    val rendered = RichBlockRenderer.peek(renderKey)

    if (showSource) {
        val shape = RoundedCornerShape(12.dp)
        val ringModifier = if (colors.codeBlockRing != Color.Transparent) {
            Modifier.border(0.5.dp, colors.codeBlockRing, shape)
        } else {
            Modifier
        }
        Column(
            modifier = modifier
                .fillMaxWidth()
                .clip(shape)
                .background(colors.codeBlock)
                .then(ringModifier),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 12.dp, end = 4.dp, top = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Text(
                    text = when (kind) {
                        "mermaid" -> "mermaid"
                        "svg" -> "svg"
                        else -> "latex"
                    },
                    style = KettuType.tag.copy(fontFamily = KettuMonoFont),
                    color = colors.threadMuted,
                    modifier = Modifier.weight(1f),
                )
                BareIconAction(
                    icon = KettuIcon.Image,
                    contentDescription = KettuStrings.t("Preview"),
                    tint = colors.threadMuted,
                    onClick = { showSource = false },
                )
                BareIconAction(
                    icon = if (copied) KettuIcon.Check else KettuIcon.Copy,
                    contentDescription = if (copied) KettuStrings.t("Copied") else KettuStrings.t("Copy"),
                    tint = if (copied) colors.ok else colors.threadMuted,
                    onClick = {
                        clipboard.setText(AnnotatedString(source))
                        copied = true
                    },
                )
            }
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState())
                    .padding(start = 12.dp, end = 12.dp, top = 4.dp, bottom = 10.dp),
            ) {
                Text(
                    text = source,
                    style = KettuType.code,
                    color = colors.ink,
                )
            }
        }
    } else {
        RichRenderedBlockBody(
            kind = kind,
            source = source,
            result = rendered,
            useSvgPaper = useSvgPaper,
            copied = copied,
            modifier = modifier,
            onExpand = { fullScreen = true },
            onToggleSource = { showSource = true },
            onTogglePaper = { paperOverride = !useSvgPaper },
            onCopy = {
                clipboard.setText(AnnotatedString(source))
                copied = true
            },
        )
    }

    if (fullScreen) {
        Dialog(
            onDismissRequest = { fullScreen = false },
            properties = DialogProperties(usePlatformDefaultWidth = false),
        ) {
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .background(if (useSvgPaper) colors.svgPaper else colors.app)
                    .windowInsetsPadding(WindowInsets.safeDrawing),
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = when (kind) {
                            "mermaid" -> "Mermaid"
                            "svg" -> "SVG"
                            else -> "LaTeX"
                        },
                        style = KettuType.navTitle,
                        color = if (useSvgPaper) Color(0xFF1F1F1F) else colors.ink,
                        modifier = Modifier.weight(1f),
                    )
                    KettuButton(
                        text = KettuStrings.t("Done"),
                        onClick = { fullScreen = false },
                        style = KettuButtonStyle.Subtle,
                        compact = true,
                    )
                }
                RenderBundleWebView(
                    kind = kind,
                    source = source,
                    isDark = isDark,
                    svgPaper = useSvgPaper,
                    zoomable = true,
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }
    }
}

@Composable
private fun RichRenderedBlockBody(
    kind: String,
    source: String,
    result: RichRenderResult?,
    useSvgPaper: Boolean,
    copied: Boolean,
    onExpand: () -> Unit,
    onToggleSource: () -> Unit,
    onTogglePaper: () -> Unit,
    onCopy: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    when (result) {
        is RichRenderResult.Drawn -> {
            if (kind == "math") {
                Box(modifier = modifier.fillMaxWidth()) {
                    // Horizontal scroll stays orthogonal to the outer thread's vertical LazyColumn.
                    BoxWithConstraints(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = 52.dp),
                    ) {
                        val cardInnerMinWidth = maxWidth
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .horizontalScroll(rememberScrollState())
                                .clickable(onClick = onExpand),
                        ) {
                            Box(
                                modifier = Modifier
                                    .padding(start = 12.dp, end = 12.dp, top = 26.dp, bottom = 12.dp)
                                    .heightIn(min = 28.dp)
                                    .let { base ->
                                        if (result.widthDp.dp + 24.dp < cardInnerMinWidth) {
                                            base.width((cardInnerMinWidth - 24.dp).coerceAtLeast(1.dp))
                                        } else {
                                            base
                                        }
                                    },
                                contentAlignment = Alignment.Center,
                            ) {
                                Image(
                                    bitmap = result.bitmap,
                                    contentDescription = source,
                                    contentScale = ContentScale.Fit,
                                    modifier = Modifier.size(
                                        width = result.widthDp.dp,
                                        height = result.heightDp.dp,
                                    ),
                                )
                            }
                        }
                    }
                    Row(
                        modifier = Modifier
                            .align(Alignment.TopEnd)
                            .padding(top = 2.dp, end = 2.dp),
                        horizontalArrangement = Arrangement.spacedBy(2.dp),
                    ) {
                        BareIconAction(
                            icon = KettuIcon.SourceCode,
                            contentDescription = KettuStrings.t("Show the source"),
                            tint = colors.threadFaint,
                            onClick = onToggleSource,
                        )
                        BareIconAction(
                            icon = if (copied) KettuIcon.Check else KettuIcon.Copy,
                            contentDescription = if (copied) KettuStrings.t("Copied") else KettuStrings.t("Copy"),
                            tint = if (copied) colors.ok else colors.threadFaint,
                            onClick = onCopy,
                        )
                    }
                }
            } else {
                val iconTint = if (useSvgPaper) colors.svgPaperMuted else colors.threadMuted
                val containerShape = RoundedCornerShape(12.dp)
                Box(
                    modifier = modifier
                        .fillMaxWidth()
                        .then(
                            if (useSvgPaper) {
                                Modifier
                                    .clip(containerShape)
                                    .background(colors.svgPaper)
                            } else {
                                Modifier
                            },
                        ),
                ) {
                    BoxWithConstraints(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable(onClick = onExpand)
                            .padding(
                                top = 32.dp,
                                start = if (useSvgPaper) 10.dp else 4.dp,
                                end = if (useSvgPaper) 10.dp else 4.dp,
                                bottom = if (useSvgPaper) 12.dp else 4.dp,
                            ),
                        contentAlignment = Alignment.Center,
                    ) {
                        val availWidth = maxWidth.value.coerceAtLeast(120f)
                        val fitScale = minOf(1f, availWidth / result.widthDp.coerceAtLeast(1f))
                        val displayW = (result.widthDp * fitScale).coerceAtLeast(24f)
                        val displayH = (result.heightDp * fitScale).coerceIn(32f, 420f)
                        Image(
                            bitmap = result.bitmap,
                            contentDescription = result.title ?: kind,
                            contentScale = ContentScale.Fit,
                            modifier = Modifier.size(width = displayW.dp, height = displayH.dp),
                        )
                    }
                    Row(
                        modifier = Modifier
                            .align(Alignment.TopEnd)
                            .padding(top = 4.dp, end = 4.dp),
                        horizontalArrangement = Arrangement.spacedBy(2.dp),
                    ) {
                        BareIconAction(
                            icon = KettuIcon.Expand,
                            contentDescription = KettuStrings.t("Expand"),
                            tint = iconTint,
                            onClick = onExpand,
                        )
                        if (kind == "svg" && colors.isDark) {
                            BareIconAction(
                                icon = if (useSvgPaper) KettuIcon.Moon else KettuIcon.Sun,
                                contentDescription = if (useSvgPaper) {
                                    KettuStrings.t("Transparent backdrop")
                                } else {
                                    KettuStrings.t("Light backdrop")
                                },
                                tint = iconTint,
                                onClick = onTogglePaper,
                            )
                        }
                        BareIconAction(
                            icon = KettuIcon.SourceCode,
                            contentDescription = KettuStrings.t("Show the source"),
                            tint = iconTint,
                            onClick = onToggleSource,
                        )
                        BareIconAction(
                            icon = if (copied) KettuIcon.Check else KettuIcon.Copy,
                            contentDescription = if (copied) KettuStrings.t("Copied") else KettuStrings.t("Copy"),
                            tint = if (copied) colors.ok else iconTint,
                            onClick = onCopy,
                        )
                    }
                }
            }
        }

        is RichRenderResult.Failed -> {
            if (kind == "math") {
                val (fine, wrong) = splitMathErrorSource(source, result.errorStart)
                Box(
                    modifier = modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(12.dp))
                        .background(colors.codeBlock)
                        .horizontalScroll(rememberScrollState())
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                ) {
                    Text(
                        text = buildAnnotatedString {
                            if (fine.isNotEmpty()) {
                                withStyle(SpanStyle(color = colors.ink)) { append(fine) }
                            }
                            if (wrong.isNotEmpty()) {
                                withStyle(SpanStyle(color = colors.dangerStrong)) { append(wrong) }
                            }
                        },
                        style = KettuType.code,
                    )
                }
            } else {
                var expandedError by remember(source) { mutableStateOf(false) }
                val shape = RoundedCornerShape(12.dp)
                val ringModifier = if (colors.codeBlockRing != Color.Transparent) {
                    Modifier.border(0.5.dp, colors.codeBlockRing, shape)
                } else {
                    Modifier
                }
                Column(
                    modifier = modifier
                        .fillMaxWidth()
                        .clip(shape)
                        .background(colors.codeBlock)
                        .then(ringModifier),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(start = 12.dp, end = 4.dp, top = 6.dp, bottom = 6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.AlertCircle, size = 14.dp, tint = colors.threadFaint)
                        Text(
                            text = if (result.message.isNotBlank()) {
                                "${KettuStrings.t("Could not draw this diagram.")} ${result.message}"
                            } else {
                                KettuStrings.t("Could not draw this diagram.")
                            },
                            style = KettuType.facts,
                            color = colors.threadMuted,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                        Text(
                            text = if (expandedError) KettuStrings.t("Hide source") else KettuStrings.t("Show the source"),
                            style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                            color = colors.ink2,
                            modifier = Modifier
                                .clip(RoundedCornerShape(6.dp))
                                .clickable { expandedError = !expandedError }
                                .padding(horizontal = 6.dp, vertical = 3.dp),
                        )
                        BareIconAction(
                            icon = if (copied) KettuIcon.Check else KettuIcon.Copy,
                            contentDescription = if (copied) KettuStrings.t("Copied") else KettuStrings.t("Copy"),
                            tint = if (copied) colors.ok else colors.threadMuted,
                            onClick = onCopy,
                        )
                    }
                    if (expandedError) {
                        HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .horizontalScroll(rememberScrollState())
                                .padding(horizontal = 12.dp, vertical = 10.dp),
                        ) {
                            Text(
                                text = source,
                                style = KettuType.code,
                                color = colors.ink,
                            )
                        }
                    }
                }
            }
        }

        null -> {
            if (kind == "math") {
                Box(
                    modifier = modifier
                        .fillMaxWidth()
                        .heightIn(min = 48.dp)
                        .horizontalScroll(rememberScrollState())
                        .padding(horizontal = 14.dp, vertical = 12.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = source,
                        style = KettuType.code,
                        color = colors.ink3,
                    )
                }
            } else {
                DiagramStreamingStrip(kind = kind, source = source, modifier = modifier)
            }
        }
    }
}

@SuppressLint("SetJavaScriptEnabled", "ClickableViewAccessibility")
@Composable
private fun RenderBundleWebView(
    kind: String,
    source: String,
    isDark: Boolean,
    modifier: Modifier = Modifier,
    svgPaper: Boolean = false,
    zoomable: Boolean = false,
) {
    val bgHex = when {
        kind == "svg" && svgPaper -> "#ECECEF"
        isDark -> "#141416"
        else -> "#FFFFFF"
    }
    val fgHex = if (isDark) "#E9E9EA" else "#1F1F1F"
    val escaped = remember(source) {
        source.replace("\\", "\\\\").replace("`", "\\`").replace("\$", "\\\$")
    }
    val mermaidVarsJson = remember(isDark) {
        diagramThemeVariables(isDark).entries.joinToString(prefix = "{", postfix = "}") { (k, v) ->
            "${toJsStringLiteral(k)}:${toJsStringLiteral(v)}"
        }
    }
    val html = remember(kind, escaped, isDark, svgPaper, mermaidVarsJson) {
        when (kind) {
            "svg" -> """
                <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"/>
                <style>body{margin:0;padding:16px;display:flex;justify-content:center;align-items:center;min-height:100vh;box-sizing:border-box;background:$bgHex;}
                svg{max-width:100%;height:auto;}</style></head><body>$source</body></html>
            """.trimIndent()
            "math" -> """
                <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"/>
                <link rel="stylesheet" href="file:///android_asset/render/katex/katex.min.css"/>
                <script src="file:///android_asset/render/katex/katex.min.js"></script>
                <style>body{margin:0;padding:16px;background:$bgHex;color:$fgHex;display:flex;align-items:center;justify-content:center;min-height:100vh;box-sizing:border-box;}</style>
                </head><body><div id="m"></div><script>
                try{katex.render(`$escaped`,document.getElementById('m'),{displayMode:true,throwOnError:false});}
                catch(e){document.getElementById('m').textContent=`$escaped`;}
                </script></body></html>
            """.trimIndent()
            else -> """
                <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"/>
                <script src="file:///android_asset/render/mermaid.min.js"></script>
                <style>body{margin:0;padding:16px;background:$bgHex;color:$fgHex;display:flex;justify-content:center;align-items:center;min-height:100vh;box-sizing:border-box;}
                svg{max-width:100%;height:auto;}</style>
                </head><body><div id="g"></div><script>
                (async()=>{try{
                  mermaid.initialize({startOnLoad:false,htmlLabels:false,theme:'base',themeVariables:$mermaidVarsJson,themeCSS:'.node rect, .node polygon { rx: 8px; ry: 8px; } .cluster rect { rx: 10px; ry: 10px; stroke-dasharray: 4 3; }',flowchart:{htmlLabels:false,padding:14,useMaxWidth:false},securityLevel:'strict',suppressErrorRendering:true});
                  const r=await mermaid.render('kettu-m',`$escaped`);
                  document.getElementById('g').innerHTML=r.svg;
                }catch(e){document.getElementById('g').textContent=`$escaped`;}})();
                </script></body></html>
            """.trimIndent()
        }
    }

    var loadedHtml by remember { mutableStateOf<String?>(null) }

    AndroidView(
        modifier = modifier,
        factory = { ctx ->
            ThreadScrollSafeWebView(ctx).apply {
                allowVerticalScroll = zoomable
                settings.javaScriptEnabled = true
                settings.allowFileAccess = true
                @Suppress("DEPRECATION")
                settings.allowFileAccessFromFileURLs = true
                settings.builtInZoomControls = zoomable
                settings.displayZoomControls = false
                settings.setSupportZoom(zoomable)
                webViewClient = object : WebViewClient() {
                    override fun shouldOverrideUrlLoading(view: WebView?, request: WebResourceRequest?): Boolean = true
                }
                loadedHtml = html
                loadDataWithBaseURL("file:///android_asset/render/", html, "text/html", "UTF-8", null)
            }
        },
        update = { web ->
            if (loadedHtml != html) {
                loadedHtml = html
                web.loadDataWithBaseURL("file:///android_asset/render/", html, "text/html", "UTF-8", null)
            }
        },
        onRelease = { web ->
            web.stopLoading()
            web.destroy()
        },
    )
}

/**
 * WebView subclass that yields vertical drags to parent scroll containers when embedded inline
 * ([allowVerticalScroll] = false), while preserving horizontal scrolling for wide formulas/diagrams
 * and full pinch/pan interaction when expanded full-screen ([allowVerticalScroll] = true).
 */
private class ThreadScrollSafeWebView @JvmOverloads constructor(
    context: Context,
    attrs: AttributeSet? = null,
) : WebView(context, attrs) {
    var allowVerticalScroll: Boolean = false
    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop.toFloat()
    private var downX = 0f
    private var downY = 0f
    private var dragDecision = NestedDragDecision.UNDECIDED

    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        if (allowVerticalScroll) {
            return super.dispatchTouchEvent(ev)
        }
        when (ev.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                downX = ev.x
                downY = ev.y
                dragDecision = NestedDragDecision.UNDECIDED
                parent?.requestDisallowInterceptTouchEvent(false)
            }
            MotionEvent.ACTION_MOVE -> {
                if (dragDecision == NestedDragDecision.UNDECIDED) {
                    val canScrollHorizontally = canScrollHorizontally(-1) || canScrollHorizontally(1)
                    dragDecision = classifyNestedTouchDrag(
                        dxPx = ev.x - downX,
                        dyPx = ev.y - downY,
                        touchSlopPx = touchSlop,
                        canScrollHorizontally = canScrollHorizontally,
                    )
                }
                when (dragDecision) {
                    NestedDragDecision.CONSUME_HORIZONTAL -> {
                        parent?.requestDisallowInterceptTouchEvent(true)
                    }
                    NestedDragDecision.PASS_TO_PARENT_VERTICAL -> {
                        parent?.requestDisallowInterceptTouchEvent(false)
                        return false
                    }
                    NestedDragDecision.UNDECIDED -> Unit
                }
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                dragDecision = NestedDragDecision.UNDECIDED
                parent?.requestDisallowInterceptTouchEvent(false)
            }
        }
        return super.dispatchTouchEvent(ev)
    }
}

/**
 * Dialog properties for the full-screen edge-to-edge image viewer.
 * Disabling both platform default width and `decorFitsSystemWindows` lets the dialog window
 * draw behind the status bar, navigation bar, and display cutouts without platform dialog margins.
 */
internal val FULL_SCREEN_VIEWER_DIALOG_PROPERTIES = DialogProperties(
    dismissOnBackPress = true,
    dismissOnClickOutside = false,
    usePlatformDefaultWidth = false,
    decorFitsSystemWindows = false,
)

private const val VIEWER_MIN_SCALE = 1f
private const val VIEWER_MAX_SCALE = 5f
private const val VIEWER_DOUBLE_TAP_SCALE = 2.5f
private const val VIEWER_NEIGHBOR_CACHE_RADIUS = 2

/** Zoom and pan state for a single page inside [ImageViewerDialog]. */
internal data class ViewerZoomState(
    val scale: Float = VIEWER_MIN_SCALE,
    val offset: Offset = Offset.Zero,
)

/** Clamps pan [offset] so a zoomed image stays within its [viewportSize] bounds. */
internal fun clampViewerOffset(offset: Offset, scale: Float, viewportSize: IntSize): Offset {
    if (scale <= VIEWER_MIN_SCALE + 0.01f || viewportSize.width <= 0 || viewportSize.height <= 0) {
        return Offset.Zero
    }
    val maxX = (viewportSize.width * (scale - VIEWER_MIN_SCALE)) / 2f
    val maxY = (viewportSize.height * (scale - VIEWER_MIN_SCALE)) / 2f
    return Offset(
        x = offset.x.coerceIn(-maxX, maxX),
        y = offset.y.coerceIn(-maxY, maxY),
    )
}

/** Toggles between fit-to-screen (1x) and zoomed-in (2.5x) centered around [tapOffset]. */
internal fun toggleViewerZoom(
    currentScale: Float,
    tapOffset: Offset,
    viewportSize: IntSize,
): ViewerZoomState {
    if (currentScale > VIEWER_MIN_SCALE + 0.05f) {
        return ViewerZoomState(scale = VIEWER_MIN_SCALE, offset = Offset.Zero)
    }
    val nextScale = VIEWER_DOUBLE_TAP_SCALE
    val centerX = viewportSize.width / 2f
    val centerY = viewportSize.height / 2f
    val rawOffset = if (viewportSize.width > 0 && viewportSize.height > 0) {
        Offset(
            x = (centerX - tapOffset.x) * (nextScale - VIEWER_MIN_SCALE),
            y = (centerY - tapOffset.y) * (nextScale - VIEWER_MIN_SCALE),
        )
    } else {
        Offset.Zero
    }
    return ViewerZoomState(
        scale = nextScale,
        offset = clampViewerOffset(rawOffset, nextScale, viewportSize),
    )
}

/** Returns true when a downward pull gesture has passed [thresholdPx] and should dismiss the viewer. */
internal fun shouldDismissViewerDrag(dragY: Float, thresholdPx: Float): Boolean =
    thresholdPx > 0f && dragY >= thresholdPx

/** Returns the page indices kept loaded in memory around [currentPage] to bound viewer RAM usage. */
internal fun viewerPagesToKeep(currentPage: Int, pageCount: Int, radius: Int = VIEWER_NEIGHBOR_CACHE_RADIUS): IntRange {
    if (pageCount <= 0) return IntRange.EMPTY
    val safePage = currentPage.coerceIn(0, pageCount - 1)
    return (safePage - radius).coerceAtLeast(0)..(safePage + radius).coerceAtMost(pageCount - 1)
}

/** Returns the stable image IDs kept loaded in memory around [currentPage]. */
internal fun viewerImageIdsToKeep(
    images: List<ViewerImage>,
    currentPage: Int,
    radius: Int = VIEWER_NEIGHBOR_CACHE_RADIUS,
): Set<String> {
    val range = viewerPagesToKeep(currentPage, images.size, radius)
    if (range.isEmpty()) return emptySet()
    return range.mapNotNull { images.getOrNull(it)?.id }.toSet()
}

/**
 * Resolves the index of [anchoredImageId] inside [images] when the gallery changes in the background
 * (for example, as new messages arrive or unavailable entries are pruned) so active zoom stays locked
 * to the same image instead of jumping pages.
 */
internal fun resolveStableViewerPage(
    images: List<ViewerImage>,
    anchoredImageId: String?,
    fallbackIndex: Int,
): Int {
    if (images.isEmpty()) return 0
    if (anchoredImageId != null) {
        val found = images.indexOfFirst { it.id == anchoredImageId }
        if (found >= 0) return found
    }
    return fallbackIndex.coerceIn(0, images.lastIndex)
}

/**
 * Returns true only when the active viewer page switched to a genuinely different image ID,
 * never when the backing list changes length while showing the same image.
 */
internal fun shouldResetViewerPageState(previousImageId: String?, nextImageId: String?): Boolean =
    previousImageId != null && nextImageId != null && previousImageId != nextImageId

/** A picture in the viewer; [load] reads full bytes when its page comes into view, unless [bytes] already hold it. */
class ViewerImage(
    val mimeType: String?,
    val bytes: ByteArray? = null,
    val title: String? = null,
    val previewBytes: ByteArray? = null,
    val id: String = title?.takeIf { it.isNotBlank() } ?: "img:${mimeType.orEmpty()}:${bytes?.size ?: previewBytes?.size ?: 0}",
    val load: suspend () -> ByteArray,
)

/**
 * Configures the Compose Dialog window to fill the entire physical screen edge-to-edge on a pure black
 * backdrop with transparent system bars and light status/navigation bar icons.
 */
@Composable
private fun ConfigureFullScreenDarkDialogWindow() {
    val view = LocalView.current
    SideEffect {
        val window = (view.parent as? DialogWindowProvider)?.window ?: return@SideEffect
        WindowCompat.setDecorFitsSystemWindows(window, false)
        window.setLayout(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.MATCH_PARENT,
        )
        window.setBackgroundDrawable(android.graphics.Color.BLACK.toDrawable())
        window.setDimAmount(0f)
        window.decorView.setPadding(0, 0, 0, 0)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val cutoutMode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
            } else {
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
            if (window.attributes.layoutInDisplayCutoutMode != cutoutMode) {
                window.attributes = window.attributes.apply {
                    layoutInDisplayCutoutMode = cutoutMode
                }
            }
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.VANILLA_ICE_CREAM) {
            @Suppress("DEPRECATION")
            window.statusBarColor = android.graphics.Color.TRANSPARENT
            @Suppress("DEPRECATION")
            window.navigationBarColor = android.graphics.Color.TRANSPARENT
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isNavigationBarContrastEnforced = false
        }
        WindowCompat.getInsetsController(window, view).apply {
            isAppearanceLightStatusBars = false
            isAppearanceLightNavigationBars = false
        }
    }
}

/** A full-screen edge-to-edge picture viewer that swipes between [images], zooms, pulls down to close, and shares. */
@Composable
fun ImageViewerDialog(
    images: List<ViewerImage>,
    startIndex: Int = 0,
    title: String? = null,
    onShare: ((bytes: ByteArray, mimeType: String?) -> Unit)? = null,
    onDismiss: () -> Unit,
) {
    if (images.isEmpty()) return
    val safeStart = startIndex.coerceIn(0, images.lastIndex)
    val pager = rememberPagerState(initialPage = safeStart) { images.size }
    val loaded = remember { mutableStateMapOf<String, ByteArray>() }
    var anchoredImageId by remember { mutableStateOf<String?>(images.getOrNull(safeStart)?.id) }
    var previousImageId by remember { mutableStateOf<String?>(images.getOrNull(safeStart)?.id) }
    val current = images.getOrNull(pager.currentPage)
    val currentImageId = current?.id
    var currentPageZoomed by remember { mutableStateOf(false) }
    var dismissProgress by remember { mutableFloatStateOf(0f) }

    // Keep the pager anchored to the same stable image ID when background thread updates alter the list.
    val imageIds = remember(images) { images.map { it.id } }
    LaunchedEffect(imageIds) {
        val targetIndex = resolveStableViewerPage(images, anchoredImageId, pager.currentPage)
        if (targetIndex != pager.currentPage && targetIndex in images.indices) {
            pager.scrollToPage(targetIndex)
        }
    }

    // Reset zoom/dismiss UI chrome only when switching to a genuinely different image, never when
    // background thread updates change `images.size` while the user is zoomed in on the same image.
    LaunchedEffect(currentImageId) {
        if (shouldResetViewerPageState(previousImageId, currentImageId)) {
            currentPageZoomed = false
            dismissProgress = 0f
        }
        previousImageId = currentImageId
        if (currentImageId != null) {
            anchoredImageId = currentImageId
        }
    }

    // Keep only nearby images in memory so swiping back is instant without risking OOM.
    LaunchedEffect(currentImageId, images.size) {
        val keptIds = viewerImageIdsToKeep(images, pager.currentPage)
        loaded.keys.filter { it !in keptIds }.forEach { loaded.remove(it) }
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = FULL_SCREEN_VIEWER_DIALOG_PROPERTIES,
    ) {
        // 全屏看图期间允许手机端横屏查看，退出自动恢复竖屏锁定
        AllowLandscapeEffect()
        ConfigureFullScreenDarkDialogWindow()
        val backdropAlpha = (1f - dismissProgress * 0.65f).coerceIn(0.35f, 1f)
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(Color.Black.copy(alpha = backdropAlpha)),
        ) {
            HorizontalPager(
                state = pager,
                key = { page -> images.getOrNull(page)?.id ?: page },
                userScrollEnabled = !currentPageZoomed,
                modifier = Modifier.fillMaxSize(),
            ) { page ->
                val pageImage = images[page]
                val isCurrentPage = pageImage.id == currentImageId
                ViewerPage(
                    image = pageImage,
                    bytes = loaded[pageImage.id],
                    title = pageImage.title?.takeIf { it.isNotBlank() } ?: title,
                    isCurrentPage = isCurrentPage,
                    onLoaded = { loaded[pageImage.id] = it },
                    onZoomedChange = { zoomed ->
                        if (isCurrentPage) currentPageZoomed = zoomed
                    },
                    onDismissDragProgress = { progress ->
                        if (isCurrentPage) dismissProgress = progress
                    },
                    onDismiss = onDismiss,
                )
            }

            // Top bar with subtle gradient scrim and safe-area insets for status bar and display cutouts.
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .align(Alignment.TopCenter)
                    .background(
                        Brush.verticalGradient(
                            colors = listOf(
                                Color.Black.copy(alpha = 0.62f * backdropAlpha),
                                Color.Black.copy(alpha = 0.28f * backdropAlpha),
                                Color.Transparent,
                            ),
                        ),
                    )
                    .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal))
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    val headerTitle = current?.title?.takeIf { it.isNotBlank() } ?: title.orEmpty()
                    if (headerTitle.isNotEmpty()) {
                        Text(
                            text = headerTitle,
                            style = KettuType.navTitle,
                            color = Color.White,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    if (images.size > 1) {
                        val position = KettuStrings.tf("%lld of %lld", pager.currentPage + 1, images.size)
                        Text(
                            text = "${pager.currentPage + 1} / ${images.size}",
                            style = KettuType.facts,
                            color = Color.White.copy(alpha = 0.72f),
                            modifier = Modifier.semantics { contentDescription = position },
                        )
                    }
                }
                val shown = current?.id?.let { loaded[it] }
                if (onShare != null && current != null && shown != null) {
                    Box(
                        modifier = Modifier
                            .size(40.dp)
                            .clip(CircleShape)
                            .background(Color.Black.copy(alpha = 0.35f))
                            .clickable { onShare(shown, current.mimeType) },
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(
                            icon = KettuIcon.Share,
                            size = 20.dp,
                            tint = Color.White,
                            contentDescription = KettuStrings.t("Share"),
                        )
                    }
                }
                Box(
                    modifier = Modifier
                        .size(40.dp)
                        .clip(CircleShape)
                        .background(Color.Black.copy(alpha = 0.35f))
                        .clickable(onClick = onDismiss),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(
                        icon = KettuIcon.Close,
                        size = 20.dp,
                        tint = Color.White,
                        contentDescription = KettuStrings.t("Close"),
                    )
                }
            }
        }
    }
}

@Composable
private fun ViewerPage(
    image: ViewerImage,
    bytes: ByteArray?,
    title: String?,
    isCurrentPage: Boolean,
    onLoaded: (ByteArray) -> Unit,
    onZoomedChange: (Boolean) -> Unit,
    onDismissDragProgress: (Float) -> Unit,
    onDismiss: () -> Unit,
) {
    var failed by remember(image.id) { mutableStateOf(false) }
    var attempt by remember(image.id) { mutableIntStateOf(0) }
    LaunchedEffect(image.id, attempt) {
        if (bytes != null) return@LaunchedEffect
        failed = false
        try {
            onLoaded(image.bytes ?: image.load())
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            failed = true
        }
    }
    val displayedBytes = bytes ?: image.previewBytes
    Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        if (displayedBytes != null) {
            ZoomableImage(
                imageId = image.id,
                bytes = displayedBytes,
                contentDescription = title,
                isCurrentPage = isCurrentPage,
                onZoomedChange = onZoomedChange,
                onDismissDragProgress = onDismissDragProgress,
                onDismiss = onDismiss,
            )
            if (bytes == null && !failed) {
                DotMatrix(
                    size = 20.dp,
                    color = Color.White.copy(alpha = 0.85f),
                )
            } else if (bytes == null && failed) {
                Row(
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Bottom + WindowInsetsSides.Horizontal))
                        .padding(bottom = 20.dp)
                        .clip(RoundedCornerShape(999.dp))
                        .background(Color.Black.copy(alpha = 0.65f))
                        .clickable { attempt++ }
                        .padding(horizontal = 14.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Text(
                        text = KettuStrings.t("Try again"),
                        style = KettuType.button,
                        color = Color.White,
                    )
                }
            }
        } else if (failed) {
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                Text(
                    text = KettuStrings.t("This picture can't be read."),
                    style = KettuType.facts,
                    color = Color.White.copy(alpha = 0.7f),
                )
                Text(
                    text = KettuStrings.t("Try again"),
                    style = KettuType.button,
                    color = Color.White,
                    modifier = Modifier
                        .clickable { attempt++ }
                        .padding(horizontal = 12.dp, vertical = 8.dp),
                )
            }
        } else {
            DotMatrix(
                size = 22.dp,
                color = Color.White,
            )
        }
    }
}

/**
 * Full-screen zoomable picture: double-tap or pinch to zoom with clamped pan, horizontal one-finger swipe
 * passes through to the pager at 1x, and downward one-finger pull at 1x dismisses the viewer.
 *
 * Zoom and pan state are keyed on stable [imageId] so background thread updates or preview-to-full
 * byte upgrades never reset active pinch-zoom back to 1x.
 */
@Composable
private fun ZoomableImage(
    imageId: String,
    bytes: ByteArray,
    contentDescription: String?,
    isCurrentPage: Boolean,
    onZoomedChange: (Boolean) -> Unit,
    onDismissDragProgress: (Float) -> Unit,
    onDismiss: () -> Unit,
) {
    val context = LocalContext.current
    val density = LocalDensity.current
    val dismissThresholdPx = with(density) { 120.dp.toPx() }
    val touchSlopPx = with(density) { 12.dp.toPx() }
    var viewportSize by remember { mutableStateOf(IntSize.Zero) }
    var scale by remember(imageId) { mutableFloatStateOf(VIEWER_MIN_SCALE) }
    var offset by remember(imageId) { mutableStateOf(Offset.Zero) }
    var dismissDragY by remember(imageId) { mutableFloatStateOf(0f) }

    LaunchedEffect(imageId, isCurrentPage) {
        if (!isCurrentPage) {
            scale = VIEWER_MIN_SCALE
            offset = Offset.Zero
            dismissDragY = 0f
        }
    }

    LaunchedEffect(imageId, scale, isCurrentPage) {
        if (isCurrentPage) {
            onZoomedChange(scale > VIEWER_MIN_SCALE + 0.01f)
        }
    }

    val request = remember(context, bytes) {
        ImageRequest.Builder(context)
            .data(bytes)
            .scale(Scale.FIT)
            .crossfade(false)
            .build()
    }

    AsyncImage(
        model = request,
        contentDescription = contentDescription,
        contentScale = ContentScale.Fit,
        modifier = Modifier
            .fillMaxSize()
            .onSizeChanged { viewportSize = it }
            .pointerInput(viewportSize) {
                detectTapGestures(
                    onDoubleTap = { tapOffset ->
                        val toggled = toggleViewerZoom(scale, tapOffset, viewportSize)
                        scale = toggled.scale
                        offset = toggled.offset
                        dismissDragY = 0f
                        onDismissDragProgress(0f)
                    },
                )
            }
            .pointerInput(viewportSize, dismissThresholdPx, touchSlopPx) {
                awaitEachGesture {
                    awaitFirstDown(requireUnconsumed = false)
                    var verticalPullActive = false
                    var totalDx = 0f
                    var totalDy = 0f
                    do {
                        val event = awaitPointerEvent()
                        val pressedCount = event.changes.count { it.pressed }
                        if (pressedCount > 1 || scale > VIEWER_MIN_SCALE + 0.01f) {
                            verticalPullActive = false
                            if (dismissDragY != 0f) {
                                dismissDragY = 0f
                                onDismissDragProgress(0f)
                            }
                            val nextScale = (scale * event.calculateZoom()).coerceIn(VIEWER_MIN_SCALE, VIEWER_MAX_SCALE)
                            val pan = event.calculatePan()
                            scale = nextScale
                            offset = clampViewerOffset(offset + pan, nextScale, viewportSize)
                            event.changes.forEach { if (it.positionChanged()) it.consume() }
                        } else if (pressedCount == 1) {
                            val pan = event.calculatePan()
                            totalDx += pan.x
                            totalDy += pan.y
                            if (!verticalPullActive && totalDy > touchSlopPx && totalDy > abs(totalDx) * 1.25f) {
                                verticalPullActive = true
                            }
                            if (verticalPullActive) {
                                dismissDragY = (dismissDragY + pan.y).coerceAtLeast(0f)
                                onDismissDragProgress((dismissDragY / dismissThresholdPx).coerceIn(0f, 1f))
                                event.changes.forEach { if (it.positionChanged()) it.consume() }
                            }
                        }
                    } while (event.changes.any { it.pressed })

                    if (verticalPullActive) {
                        if (shouldDismissViewerDrag(dismissDragY, dismissThresholdPx)) {
                            onDismissDragProgress(0f)
                            onDismiss()
                        } else {
                            dismissDragY = 0f
                            onDismissDragProgress(0f)
                        }
                    }
                }
            }
            .graphicsLayer(
                scaleX = scale,
                scaleY = scale,
                translationX = offset.x,
                translationY = offset.y + dismissDragY,
            ),
    )
}

/** A copy this old was left by an earlier share, which the app it went to has read by now. */
private const val SHARED_IMAGE_KEPT_MS = 24L * 60 * 60 * 1000

/** Hands a picture to the system's share sheet, from a copy in the cache that the chosen app may read. */
suspend fun shareImage(context: Context, bytes: ByteArray, mimeType: String?) {
    val type = mimeType?.takeIf { it.startsWith("image/") } ?: "image/png"
    val file = withContext(Dispatchers.IO) {
        val root = File(context.cacheDir, "shared-images")
        val now = System.currentTimeMillis()
        root.listFiles()?.forEach { if (now - it.lastModified() > SHARED_IMAGE_KEPT_MS) it.deleteRecursively() }
        // A folder each, so an earlier share's address never shows this picture.
        val folder = File(root, UUID.randomUUID().toString()).apply { mkdirs() }
        val extension = MimeTypeMap.getSingleton().getExtensionFromMimeType(type) ?: "png"
        File(folder, "Image.$extension").apply { writeBytes(bytes) }
    }
    val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
    val send = Intent(Intent.ACTION_SEND).apply {
        this.type = type
        putExtra(Intent.EXTRA_STREAM, uri)
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
    context.startActivity(Intent.createChooser(send, null))
}
