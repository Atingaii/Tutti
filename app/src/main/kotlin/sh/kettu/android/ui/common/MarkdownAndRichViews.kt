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
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.Image
import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.indication
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material3.CircularProgressIndicator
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
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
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
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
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
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.Placeholder
import androidx.compose.ui.text.PlaceholderVerticalAlign
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextRange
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
import androidx.compose.ui.unit.TextUnit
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
import sh.kettu.kit.model.ReplyCard
import sh.kettu.kit.model.ThreadRefMark
import sh.kettu.kit.model.isBareThreadRefLabel
import sh.kettu.kit.terminal.ShellBlock
import java.io.File
import java.util.Locale
import java.util.UUID
import java.util.concurrent.atomic.AtomicReference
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

    /** What a card of a reply adds under its table, in small text. */
    data class CardNote(val text: String) : MdBlock

    /** Stands for the page of an `app` card, which only the computer can open. */
    data object CardOnComputer : MdBlock

    /** A `ui gallery` reply card rendered natively with `media.read` images when in a session. */
    data class ReplyGallery(
        val title: String?,
        val items: List<ReplyCard.GalleryItem>,
        val note: String?,
        val done: Boolean,
    ) : MdBlock
}

/** A card of a reply as its title over its table, or a native gallery card for `ui gallery`. */
private fun replyCardBlocks(card: ReplyCard): List<MdBlock> {
    if (card.type == "gallery") {
        val items = card.galleryItems()
        if (items.isNotEmpty() || !card.done) {
            return listOf(
                MdBlock.ReplyGallery(
                    title = card.title,
                    items = items,
                    note = card.note,
                    done = card.done,
                ),
            )
        }
    }
    return buildList {
        addAll(parseMarkdownBlocks(card.markdown(withNote = false)))
        if (card.type == "app") add(MdBlock.CardOnComputer)
        card.note?.let { add(MdBlock.CardNote(it)) }
    }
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
            if (fenceInfo.card != null) {
                out.addAll(
                    replyCardBlocks(ReplyCard.parse(fenceInfo.card, buf.toString(), done = closed || !streaming)),
                )
            } else {
                out.add(
                    MdBlock.CodeBlock(
                        language = fenceInfo.language,
                        code = buf.toString(),
                        closed = closed,
                        title = fenceInfo.title,
                    ),
                )
            }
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

/** What a button of a reply's command bar does with the command. */
enum class ShellCommandAction {
    RUN,

    /** Types it into a new terminal without Enter, for the user to check and start. */
    PUT_IN_TERMINAL,
}

/** 渲染 Agent 回复的 Markdown 正文（16sp 系统字体、狐狸橙行内代码、代码块高亮/命令条、Alerts、任务列表、Mermaid/KaTeX/SVG）。 */
@Composable
fun KettuMarkdown(
    markdown: String,
    modifier: Modifier = Modifier,
    highlightQuery: String = "",
    onLinkClick: ((String) -> Unit)? = null,
    onShellCommand: ((command: String, action: ShellCommandAction) -> Unit)? = null,
    streaming: Boolean = false,
    galleryMedia: ReplyGalleryMedia? = null,
) {
    val parser = remember { IncrementalMarkdownParser() }
    val blocks = remember(markdown, streaming) { parser.parse(markdown, streaming = streaming) }
    SelectionContainer {
        Column(
            modifier = modifier,
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            blocks.forEachIndexed { index, block ->
                MarkdownBlockContent(block, index, highlightQuery, onLinkClick, onShellCommand, galleryMedia)
            }
        }
    }
}

/** File previews share the reply renderer but compose only the visible part of a long document. */
@Composable
fun LazyKettuMarkdown(
    markdown: String,
    modifier: Modifier = Modifier,
    contentPadding: PaddingValues = PaddingValues(16.dp),
    onLinkClick: ((String) -> Unit)? = null,
) {
    var parsed by remember(markdown) { mutableStateOf<List<MdBlock>?>(null) }
    LaunchedEffect(markdown) {
        parsed = withContext(Dispatchers.Default) { parseMarkdownBlocks(markdown) }
    }
    val blocks = parsed
    if (blocks == null) {
        Box(modifier, contentAlignment = Alignment.Center) {
            CircularProgressIndicator(color = Palette.colors.ink2)
        }
        return
    }
    SelectionContainer {
        LazyColumn(
            modifier = modifier,
            contentPadding = contentPadding,
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            itemsIndexed(blocks) { index, block ->
                MarkdownBlockContent(block, index, "", onLinkClick, null)
            }
        }
    }
}

@Composable
private fun MarkdownBlockContent(
    block: MdBlock,
    blockIdx: Int,
    highlightQuery: String,
    onLinkClick: ((String) -> Unit)?,
    onShellCommand: ((String, ShellCommandAction) -> Unit)?,
    galleryMedia: ReplyGalleryMedia? = null,
) {
    val colors = Palette.colors
    // Match ReplyType: 16sp body text with 1.65x line height (26.4sp), following active reading/theme fonts.
    val proseStyle = KettuType.body.copy(fontSize = 16.sp, lineHeight = 26.4.sp)
    val headingFamily = KettuType.navTitle.fontFamily ?: proseStyle.fontFamily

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
                    fontFamily = headingFamily,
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
        is MdBlock.CardNote -> {
            Text(text = block.text, style = KettuType.facts, color = colors.ink3)
        }
        is MdBlock.CardOnComputer -> {
            Text(
                text = KettuStrings.t("Open on your computer to use this."),
                style = KettuType.facts,
                color = colors.ink3,
            )
        }
        is MdBlock.ReplyGallery -> {
            if (galleryMedia != null) {
                ReplyGalleryCard(
                    block = block,
                    media = galleryMedia,
                    onLinkClick = onLinkClick,
                )
            } else {
                if (!block.title.isNullOrBlank()) {
                    InlineMarkdownText(
                        text = "**${block.title}**",
                        style = proseStyle,
                        color = colors.prose,
                        highlightQuery = highlightQuery,
                        onLinkClick = onLinkClick,
                    )
                }
                if (block.items.isNotEmpty()) {
                    val hasDetail = block.items.any { it.detail.isNotEmpty() }
                    val headers = if (hasDetail) {
                        listOf("File", "Caption", "Detail")
                    } else {
                        listOf("File", "Caption")
                    }
                    val rows = block.items.map { item ->
                        if (hasDetail) {
                            listOf(item.path, item.caption, item.detail)
                        } else {
                            listOf(item.path, item.caption)
                        }
                    }
                    MarkdownTableView(
                        table = MdBlock.Table(headers = headers, rows = rows),
                        highlightQuery = highlightQuery,
                        onLinkClick = onLinkClick,
                    )
                }
                if (!block.note.isNullOrBlank()) {
                    Text(text = block.note, style = KettuType.facts, color = colors.ink3)
                }
            }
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
                    onShellCommand = onShellCommand,
                )
            }
        }
    }
}

private fun containsInlineMath(nodes: List<InlineMdNode>): Boolean {
    for (node in nodes) {
        when (node) {
            is InlineMdNode.Math -> return true
            is InlineMdNode.Bold -> if (containsInlineMath(node.children)) return true
            is InlineMdNode.Italic -> if (containsInlineMath(node.children)) return true
            is InlineMdNode.Strike -> if (containsInlineMath(node.children)) return true
            else -> Unit
        }
    }
    return false
}

/**
 * Converts a target inline formula dimension in dp into the `sp` value expected by Compose's
 * `PlaceholderSpan`, which multiplies `TextUnit.Sp` linearly by `density * fontScale` even on
 * Android 14+ where `Density.toSp()` applies a non-linear `FontScaleConverter`.
 */
internal fun inlineMathPlaceholderSp(dp: Float, fontScale: Float): TextUnit {
    val safeScale = fontScale.takeIf { it.isFinite() && it > 0f } ?: 1f
    val safeDp = dp.takeIf { it.isFinite() && it > 0f } ?: 1f
    return (safeDp / safeScale).sp
}

/**
 * Computes the maximum inline formula width in dp from the enclosing container's actual bounded
 * width (nested bullet lists, blockquotes, 120dp table cells) with a fallback to screen width.
 */
internal fun computeMaxInlineMathWidthDp(
    containerMaxWidthDp: Float?,
    screenWidthDp: Int,
): Float {
    val bounded = containerMaxWidthDp?.takeIf { it.isFinite() && it > 0f }
    if (bounded != null) {
        return (bounded - 4f).coerceAtLeast(48f)
    }
    return (screenWidthDp - 48).coerceAtLeast(160).toFloat()
}

/**
 * Builds a collision-resistant, content-derived inline placeholder id so streaming recompositions
 * and `LazyColumn` recycling never alias distinct formulas, sizes, colors, or themes onto the same
 * `InlineTextContent` slot id.
 */
internal fun inlineMathContentId(key: RichRenderKey, occurrence: Int): String {
    val sourceHash = sha256HexPrefix(key.source, byteCount = 16)
    val darkFlag = if (key.dark) 1 else 0
    return "math_${key.kind.ordinal}_d${darkFlag}_${sourceHash}_${key.colorHex}_${key.fontSizeCss}_${key.densityBucket}_$occurrence"
}

/**
 * Encodes [value] as a double-quoted JS string literal safe for embedding directly inside an
 * inline HTML `<script>` element (`<`, `>`, `&`, and `/` are escaped so `</script>` cannot break out).
 */
internal fun toSafeInlineScriptJsonLiteral(value: String): String = buildString(value.length + 2) {
    append('"')
    for (ch in value) {
        when (ch) {
            '\\' -> append("\\\\")
            '"' -> append("\\\"")
            '<' -> append("\\u003c")
            '>' -> append("\\u003e")
            '&' -> append("\\u0026")
            '/' -> append("\\/")
            '\n' -> append("\\n")
            '\r' -> append("\\r")
            '\t' -> append("\\t")
            '\b' -> append("\\b")
            '\u000C' -> append("\\f")
            '\u2028' -> append("\\u2028")
            '\u2029' -> append("\\u2029")
            else -> if (ch.code < 0x20) {
                append(String.format(java.util.Locale.US, "\\u%04x", ch.code))
            } else {
                append(ch)
            }
        }
    }
    append('"')
}

internal const val FULLSCREEN_SVG_SANDBOX_HOST = "kettu-svg-preview.local"
internal const val FULLSCREEN_SVG_SANDBOX_URL = "https://$FULLSCREEN_SVG_SANDBOX_HOST/svg.html"

internal const val FULLSCREEN_SVG_CSP =
    "default-src 'none'; script-src 'none'; style-src 'unsafe-inline'; " +
        "img-src data:; font-src data:; connect-src 'none'; frame-src 'none'; " +
        "object-src 'none'; form-action 'none'; base-uri 'none'"

/** Sandbox configuration policy for the full-screen math/Mermaid/SVG viewer. */
internal data class FullScreenRenderWebViewPolicy(
    val javaScriptEnabled: Boolean,
    val allowFileAccess: Boolean,
    val allowFileAccessFromFileURLs: Boolean,
    val blockNetworkLoads: Boolean,
    val domStorageEnabled: Boolean,
)

/** Interception decision for [RenderBundleWebView]. */
internal enum class FullScreenRenderInterceptDecision {
    SERVE_SVG_DOCUMENT,
    PASS_THROUGH,
    BLOCK,
}

/** Returns the sandbox settings profile for a full-screen render block of [kind]. */
internal fun fullScreenRenderWebViewPolicy(kind: String): FullScreenRenderWebViewPolicy =
    if (kind == "svg") {
        FullScreenRenderWebViewPolicy(
            javaScriptEnabled = false,
            allowFileAccess = false,
            allowFileAccessFromFileURLs = false,
            blockNetworkLoads = true,
            domStorageEnabled = false,
        )
    } else {
        FullScreenRenderWebViewPolicy(
            javaScriptEnabled = true,
            allowFileAccess = true,
            allowFileAccessFromFileURLs = true,
            blockNetworkLoads = true,
            domStorageEnabled = false,
        )
    }

/** Classifies a request from [RenderBundleWebView] according to [kind]. */
internal fun planFullScreenRenderIntercept(
    kind: String,
    scheme: String?,
    host: String?,
    port: Int,
    encodedPath: String?,
    rawUrl: String?,
): FullScreenRenderInterceptDecision {
    if (kind == "svg") {
        val lowerScheme = scheme?.lowercase(Locale.ROOT)
        if (
            lowerScheme == "https" &&
            host.equals(FULLSCREEN_SVG_SANDBOX_HOST, ignoreCase = true) &&
            (port == -1 || port == 443) &&
            encodedPath == "/svg.html"
        ) {
            return FullScreenRenderInterceptDecision.SERVE_SVG_DOCUMENT
        }
        return if (lowerScheme == "about" || lowerScheme == "data") {
            FullScreenRenderInterceptDecision.PASS_THROUGH
        } else {
            FullScreenRenderInterceptDecision.BLOCK
        }
    }
    return if (isAllowedRenderAssetUrl(rawUrl)) {
        FullScreenRenderInterceptDecision.PASS_THROUGH
    } else {
        FullScreenRenderInterceptDecision.BLOCK
    }
}

/** Builds sandboxed offline HTML for the full-screen math/Mermaid/SVG viewer with strict CSP. */
internal fun buildFullScreenRenderHtml(
    kind: String,
    source: String,
    isDark: Boolean,
    svgPaper: Boolean = false,
): String {
    val bgHex = when {
        kind == "svg" && svgPaper -> "#ECECEF"
        isDark -> "#141416"
        else -> "#FFFFFF"
    }
    val fgHex = if (isDark) "#E9E9EA" else "#1F1F1F"
    val safeSourceLiteral = toSafeInlineScriptJsonLiteral(source)
    val mermaidVarsJson = diagramThemeVariables(isDark).entries.joinToString(prefix = "{", postfix = "}") { (k, v) ->
        "${toSafeInlineScriptJsonLiteral(k)}:${toSafeInlineScriptJsonLiteral(v)}"
    }
    val csp =
        "default-src 'none'; script-src file: 'unsafe-inline' 'unsafe-eval'; style-src file: 'unsafe-inline'; " +
            "font-src file:; img-src data:; connect-src 'none'; frame-src 'none'; object-src 'none'"
    return when (kind) {
        "svg" -> """
            <!doctype html><html><head>
            <meta charset="utf-8"/>
            <meta http-equiv="Content-Security-Policy" content="$FULLSCREEN_SVG_CSP"/>
            <meta http-equiv="x-dns-prefetch-control" content="off"/>
            <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=5,user-scalable=yes"/>
            <style>
            html,body{margin:0;padding:0;width:100%;min-height:100vh;background:$bgHex;}
            body{padding:16px;display:flex;justify-content:center;align-items:center;box-sizing:border-box;}
            .svg-stage{width:100%;display:flex;justify-content:center;align-items:center;}
            .svg-stage>svg{max-width:100%;height:auto;display:block;}
            .svg-stage>svg:not([width]){width:100%;}
            </style></head><body><div id="s" class="svg-stage">$source</div></body></html>
        """.trimIndent()
        "math" -> """
            <!doctype html><html><head>
            <meta charset="utf-8"/>
            <meta http-equiv="Content-Security-Policy" content="$csp"/>
            <meta name="viewport" content="width=device-width,initial-scale=1"/>
            <link rel="stylesheet" href="file:///android_asset/render/katex/katex.min.css"/>
            <script src="file:///android_asset/render/katex/katex.min.js"></script>
            <style>body{margin:0;padding:16px;background:$bgHex;color:$fgHex;display:flex;align-items:center;justify-content:center;min-height:100vh;box-sizing:border-box;}</style>
            </head><body><div id="m"></div><script>
            (function(){var src=$safeSourceLiteral;var el=document.getElementById('m');
            try{katex.render(src,el,{displayMode:true,throwOnError:false,trust:false,strict:'ignore',output:'html',maxSize:20,maxExpand:1000});}
            catch(e){el.textContent=src;}})();
            </script></body></html>
        """.trimIndent()
        else -> """
            <!doctype html><html><head>
            <meta charset="utf-8"/>
            <meta http-equiv="Content-Security-Policy" content="$csp"/>
            <meta name="viewport" content="width=device-width,initial-scale=1"/>
            <script src="file:///android_asset/render/mermaid.min.js"></script>
            <style>body{margin:0;padding:16px;background:$bgHex;color:$fgHex;display:flex;justify-content:center;align-items:center;min-height:100vh;box-sizing:border-box;}
            svg{max-width:100%;height:auto;}</style>
            </head><body><div id="g"></div><script>
            (async()=>{var src=$safeSourceLiteral;var el=document.getElementById('g');try{
              mermaid.initialize({startOnLoad:false,htmlLabels:false,theme:'base',themeVariables:$mermaidVarsJson,themeCSS:'.node rect, .node polygon { rx: 8px; ry: 8px; } .cluster rect { rx: 10px; ry: 10px; stroke-dasharray: 4 3; }',flowchart:{htmlLabels:false,padding:14,useMaxWidth:false},securityLevel:'strict',suppressErrorRendering:true});
              const r=await mermaid.render('kettu-m',src);
              el.innerHTML=r.svg;
            }catch(e){el.textContent=src;}})();
            </script></body></html>
        """.trimIndent()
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
    val latestOnLinkClick by rememberUpdatedState(onLinkClick)
    val hasLinkClick = onLinkClick != null
    val codeBg = if (colors.isDark) Color(0x26F27642) else Color(0x16F2581B)
    val codeBorder = if (colors.isDark) Color(0x2EF27642) else Color(0x1CF2581B)

    val nodes = remember(text) { parseInlineMarkdown(text) }
    val threadRefs = LocalThreadRefs.current
    val refTargets = remember(nodes, threadRefs) {
        if (threadRefs == null) emptyMap() else collectThreadRefTargets(nodes)
    }
    val refViews = remember(refTargets, threadRefs) {
        derivedStateOf { threadRefs?.views(refTargets.values).orEmpty() }
    }
    // The text is laid out again for a new title, never for a status, which only redraws its mark.
    val refTexts by remember(refViews) { derivedStateOf { refViews.value.mapValues { it.value.text } } }
    val hasMath = remember(nodes) { containsInlineMath(nodes) }
    val fontSizeDp = with(density) { style.fontSize.toDp() }.value.coerceAtLeast(10f)
    val fontSizeCss = fontSizeDp.roundToInt().coerceIn(10, 48)
    val densityBucket = (density.density * 100f).roundToInt()
    val mathColorHex = remember(hasMath, color, colors.isDark) {
        if (hasMath) colorToRgbHex(color, colors.isDark) else ""
    }
    val boldMathColorHex = remember(hasMath, colors.threadInk, colors.isDark) {
        if (hasMath) colorToRgbHex(colors.threadInk, colors.isDark) else ""
    }
    val strikeMathColorHex = remember(hasMath, colors.ink3, colors.isDark) {
        if (hasMath) colorToRgbHex(colors.ink3, colors.isDark) else ""
    }

    val inlineMathKeys = remember(
        hasMath,
        nodes,
        colors.isDark,
        mathColorHex,
        boldMathColorHex,
        strikeMathColorHex,
        fontSizeCss,
        densityBucket,
    ) {
        if (!hasMath) {
            emptyList()
        } else {
            val keys = LinkedHashSet<RichRenderKey>()
            fun collect(list: List<InlineMdNode>, inBold: Boolean, inStrike: Boolean) {
                for (node in list) {
                    when (node) {
                        is InlineMdNode.Math -> keys.add(
                            RichRenderKey(
                                kind = RichRenderKind.INLINE_MATH,
                                source = node.latex,
                                dark = colors.isDark,
                                colorHex = when {
                                    inStrike -> strikeMathColorHex
                                    inBold -> boldMathColorHex
                                    else -> mathColorHex
                                },
                                fontSizeCss = fontSizeCss,
                                densityBucket = densityBucket,
                            ),
                        )
                        is InlineMdNode.Bold -> collect(node.children, inBold = true, inStrike = inStrike)
                        is InlineMdNode.Italic -> collect(node.children, inBold = inBold, inStrike = inStrike)
                        is InlineMdNode.Strike -> collect(node.children, inBold = inBold, inStrike = true)
                        else -> Unit
                    }
                }
            }
            collect(nodes, inBold = false, inStrike = false)
            keys.toList()
        }
    }

    val inlineMathSlots = remember(inlineMathKeys) {
        if (inlineMathKeys.isEmpty()) {
            emptyList()
        } else {
            inlineMathKeys.map { key -> key to RichBlockRenderer.slotFor(key) }
        }
    }

    if (inlineMathKeys.isNotEmpty()) {
        DisposableEffect(inlineMathKeys) {
            RichBlockRenderer.acquireAll(context, inlineMathKeys)
            onDispose {
                RichBlockRenderer.releaseAll(inlineMathKeys)
            }
        }
    }

    // Observe only the per-key State slots for this paragraph so unrelated renders never recompose it.
    val renderedMath = if (inlineMathSlots.isEmpty()) {
        emptyMap()
    } else {
        buildMap(inlineMathSlots.size) {
            for ((key, slot) in inlineMathSlots) {
                put(key, slot.value)
            }
        }
    }
    val codeFontFamily = KettuType.code.fontFamily ?: KettuMonoFont

    val renderText: @Composable (Modifier, Float) -> Unit = { textContainerModifier, maxInlineWidthDp ->
        val (annotated, inlineContent) = remember(
            nodes,
            renderedMath,
            colors,
            style,
            codeFontFamily,
            color,
            highlightQuery,
            maxInlineWidthDp,
            fontSizeDp,
            density,
            hasLinkClick,
            mathColorHex,
            boldMathColorHex,
            strikeMathColorHex,
            fontSizeCss,
            densityBucket,
            refTargets,
            refTexts,
        ) {
            val inlineMap = if (hasMath || refTexts.isNotEmpty()) {
                HashMap<String, InlineTextContent>()
            } else {
                emptyMap<String, InlineTextContent>()
            }
            val mutableInlineMap = inlineMap as? HashMap<String, InlineTextContent>
            val mathOccurrences = if (hasMath) HashMap<RichRenderKey, Int>() else null
            var refIndex = 0
            val built = buildAnnotatedString {
                /** Appends the reference [node] stands for; false when it is not one the app lists. */
                fun appendRef(node: InlineMdNode, words: String?): Boolean {
                    val refs = threadRefs ?: return false
                    val target = refTargets[node] ?: return false
                    val text = refTexts[target] ?: return false
                    val id = "ref_${refIndex++}"
                    val markSize = (style.fontSize.value * 0.875f).sp
                    appendThreadRef(
                        id = id,
                        target = target,
                        label = words ?: inlineRefTitle(text.title),
                        suffix = text.hostName,
                        look = ThreadRefLook.reply(colors, dim = text.dim),
                        onOpen = { refs.open(target) },
                    )
                    mutableInlineMap?.put(
                        id,
                        threadRefInlineContent(markSize) { size ->
                            ThreadRefMarkView(mark = refViews.value[target]?.mark ?: ThreadRefMark.IDLE, size = size)
                        },
                    )
                    return true
                }

                fun appendNodes(list: List<InlineMdNode>, inBold: Boolean, inStrike: Boolean) {
                    for (node in list) {
                        when (node) {
                            is InlineMdNode.Text -> append(node.text)
                            is InlineMdNode.Code -> if (!appendRef(node, words = null)) {
                                append("\u2009")
                                val codeStart = length
                                pushStringAnnotation("INLINE_CODE", "1")
                                withStyle(
                                    SpanStyle(
                                        fontFamily = codeFontFamily,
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
                                    colorHex = when {
                                        inStrike -> strikeMathColorHex
                                        inBold -> boldMathColorHex
                                        else -> mathColorHex
                                    },
                                    fontSizeCss = fontSizeCss,
                                    densityBucket = densityBucket,
                                )
                                val result = renderedMath[key]
                                if (result is RichRenderResult.Drawn) {
                                    val occ = mathOccurrences?.let { map ->
                                        val next = (map[key] ?: 0)
                                        map[key] = next + 1
                                        next
                                    } ?: 0
                                    val id = inlineMathContentId(key, occ)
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
                                    val shiftPx = with(density) { shiftDp.dp.toPx() }
                                    appendInlineContent(id = id, alternateText = node.latex)
                                    mutableInlineMap?.put(
                                        id,
                                        InlineTextContent(
                                            placeholder = Placeholder(
                                                width = inlineMathPlaceholderSp(displayW, density.fontScale),
                                                height = inlineMathPlaceholderSp(displayH, density.fontScale),
                                                placeholderVerticalAlign = PlaceholderVerticalAlign.TextCenter,
                                            ),
                                        ) {
                                            key(key, result.bitmap) {
                                                Image(
                                                    bitmap = result.bitmap,
                                                    contentDescription = node.latex,
                                                    contentScale = ContentScale.Fit,
                                                    modifier = Modifier
                                                        .fillMaxSize()
                                                        .graphicsLayer {
                                                            translationY = shiftPx
                                                        },
                                                )
                                            }
                                        },
                                    )
                                } else if (result is RichRenderResult.Failed) {
                                    val monoStyle = SpanStyle(
                                        fontFamily = KettuMonoFont,
                                        fontSize = (style.fontSize.value - 1.5f).coerceAtLeast(12f).sp,
                                    )
                                    if (result.isSyntaxError) {
                                        val (fine, wrong) = splitMathErrorSource(node.latex, result.errorStart)
                                        if (fine.isNotEmpty()) {
                                            withStyle(monoStyle.copy(color = colors.ink)) { append(fine) }
                                        }
                                        if (wrong.isNotEmpty()) {
                                            withStyle(monoStyle.copy(color = colors.dangerStrong)) { append(wrong) }
                                        }
                                    } else {
                                        withStyle(monoStyle.copy(color = colors.ink)) { append(node.latex) }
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
                                    appendNodes(node.children, inBold = true, inStrike = inStrike)
                                }
                            }
                            is InlineMdNode.Italic -> {
                                withStyle(SpanStyle(fontStyle = FontStyle.Italic)) {
                                    appendNodes(node.children, inBold = inBold, inStrike = inStrike)
                                }
                            }
                            is InlineMdNode.Strike -> {
                                withStyle(SpanStyle(textDecoration = TextDecoration.LineThrough, color = colors.ink3)) {
                                    appendNodes(node.children, inBold = inBold, inStrike = true)
                                }
                            }
                            is InlineMdNode.Link -> {
                                val refTarget = refTargets[node]
                                if (refTarget != null && threadRefs != null) {
                                    val bareLabel = isBareThreadRefLabel(node.label, refTarget)
                                    if (!appendRef(node, words = node.label.takeUnless { bareLabel })) {
                                        appendUnlistedThreadRef(
                                            label = node.label.ifBlank { refTarget.id },
                                            color = colors.ink3,
                                            onOpen = { threadRefs.open(refTarget) },
                                        )
                                    }
                                    continue
                                }
                                val isBare = node.label == node.url
                                val linkColor = if (isBare) colors.control else colors.ink
                                val linkSpanStyle = SpanStyle(
                                    color = linkColor,
                                    textDecoration = TextDecoration.Underline,
                                )
                                if (hasLinkClick) {
                                    val link = LinkAnnotation.Url(
                                        url = node.url,
                                        styles = TextLinkStyles(style = linkSpanStyle),
                                        linkInteractionListener = { latestOnLinkClick?.invoke(node.url) },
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
                appendNodes(nodes, inBold = false, inStrike = false)

                if (highlightQuery.length >= 2) {
                    addCaseInsensitiveMatchStyle(
                        needles = listOf(highlightQuery),
                        style = SpanStyle(background = colors.searchMark),
                        locale = Locale.getDefault(),
                    )
                }
            }
            built to inlineMap
        }

        val codeRanges = remember(annotated) {
            annotated.getStringAnnotations("INLINE_CODE", 0, annotated.length).map { TextRange(it.start, it.end) }
        }
        val needsLayout = codeRanges.isNotEmpty() || refTexts.isNotEmpty()
        var textLayoutResult by remember(annotated, needsLayout) { mutableStateOf<TextLayoutResult?>(null) }

        val body: @Composable (Modifier) -> Unit = { textModifier ->
            Text(
                text = annotated,
                inlineContent = inlineContent,
                style = style,
                color = color,
                modifier = textModifier.inlinePills(codeRanges, codeBg, codeBorder) { textLayoutResult },
                onTextLayout = if (needsLayout) {
                    { textLayoutResult = it }
                } else {
                    {}
                },
            )
        }
        if (threadRefs == null || refTexts.isEmpty()) {
            body(textContainerModifier)
        } else {
            ThreadRefPressArea(
                refs = threadRefs,
                layoutResult = { textLayoutResult },
                modifier = textContainerModifier,
            ) {
                body(Modifier.threadRefSemantics(threadRefs) { refViews.value })
            }
        }
    }

    if (hasMath) {
        BoxWithConstraints(modifier = modifier) {
            val maxInlineWidthDp = computeMaxInlineMathWidthDp(
                containerMaxWidthDp = if (constraints.hasBoundedWidth) maxWidth.value else null,
                screenWidthDp = screenWidthDp,
            )
            val innerModifier = if (constraints.hasFixedWidth) Modifier.fillMaxWidth() else Modifier
            renderText(innerModifier, maxInlineWidthDp)
        }
    } else {
        renderText(modifier, computeMaxInlineMathWidthDp(containerMaxWidthDp = null, screenWidthDp = screenWidthDp))
    }
}

private const val CODE_COLLAPSE_THRESHOLD = 20
private const val CODE_COLLAPSED_PREVIEW_LINES = 7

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
internal fun BareIconAction(
    icon: KettuIcon,
    contentDescription: String,
    tint: Color,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    iconAlignment: Alignment = Alignment.Center,
    iconPadding: PaddingValues = PaddingValues(0.dp),
) {
    val interactionSource = remember { MutableInteractionSource() }
    Box(
        modifier = modifier
            .sizeIn(minWidth = 48.dp, minHeight = 48.dp)
            .semantics(mergeDescendants = true) {
                this.contentDescription = contentDescription
                this.role = Role.Button
            }
            .clickable(
                interactionSource = interactionSource,
                indication = null,
                role = Role.Button,
                onClick = onClick,
            ),
        contentAlignment = iconAlignment,
    ) {
        Box(
            modifier = Modifier
                .padding(iconPadding)
                .size(30.dp)
                .clip(RoundedCornerShape(8.dp))
                .indication(interactionSource, LocalIndication.current),
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(icon = icon, size = 15.dp, tint = tint)
        }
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
    onShellCommand: ((command: String, action: ShellCommandAction) -> Unit)? = null,
) {
    val colors = Palette.colors
    val clipboard = LocalClipboardManager.current
    var copied by remember(code) { mutableStateOf(false) }
    var expanded by remember(code) { mutableStateOf(false) }
    val headerLabel = title?.takeIf { it.isNotBlank() } ?: language
    val trimmedCode = remember(code) { if (code.endsWith("\n")) code.dropLast(1) else code }
    val lineCount = remember(trimmedCode) { if (trimmedCode.isEmpty()) 0 else trimmedCode.count { it == '\n' } + 1 }
    val isCommandBar = ShellBlock.isCommand(language) && title.isNullOrBlank() && onShellCommand != null
    val isCompact = !isCommandBar && headerLabel.isBlank() && lineCount <= 3
    val canCollapse = !isCommandBar && closed && lineCount > CODE_COLLAPSE_THRESHOLD
    val isCollapsed = canCollapse && !expanded
    val resolvedLanguage = remember(language, title) {
        CodeLanguage.fromName(language) ?: title?.let { CodeLanguage.fromPath(it) }
    }
    val highlightedCode = remember(trimmedCode, resolvedLanguage, colors.isDark) {
        highlightCodeBlock(trimmedCode, resolvedLanguage, colors)
    }
    val shape = RoundedCornerShape(12.dp)
    val ringModifier = if (colors.codeBlockRing != Color.Transparent) {
        Modifier.border(0.5.dp, colors.codeBlockRing, shape)
    } else {
        Modifier
    }

    if (isCommandBar) {
        val lines = remember(trimmedCode) { trimmedCode.split('\n') }
        val command = remember(code, language) { ShellBlock.of(code, language) }
        val transcript = ShellBlock.isTranscript(language)
        Row(
            modifier = modifier
                .fillMaxWidth()
                .clip(shape)
                .background(colors.codeBlock)
                .then(ringModifier)
                .padding(start = 13.dp),
            verticalAlignment = Alignment.Top,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Column(
                modifier = Modifier
                    .weight(1f)
                    .horizontalScroll(rememberScrollState())
                    .padding(vertical = 14.dp),
                verticalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                lines.forEach { line ->
                    if (transcript) {
                        // A transcript writes its own prompts, and its output has none.
                        Text(
                            text = buildAnnotatedString {
                                append(line)
                                if (line == "$" || line.startsWith("$ ")) {
                                    addStyle(SpanStyle(color = colors.threadFaint), 0, 1)
                                }
                            },
                            style = KettuType.code.copy(lineHeight = 19.sp),
                            color = colors.ink,
                        )
                        return@forEach
                    }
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
            ) {
                BareIconAction(
                    icon = if (copied) KettuIcon.Check else KettuIcon.Copy,
                    contentDescription = if (copied) KettuStrings.t("Copied") else KettuStrings.t("Copy"),
                    tint = if (copied) colors.ok else colors.threadMuted,
                    onClick = {
                        clipboard.setText(AnnotatedString(command.copy))
                        copied = true
                    },
                )
                command.run?.let { run ->
                    val runInteraction = remember { MutableInteractionSource() }
                    Box(
                        modifier = Modifier
                            .sizeIn(minWidth = 48.dp, minHeight = 48.dp)
                            .clickable(
                                interactionSource = runInteraction,
                                indication = null,
                                role = Role.Button,
                                onClick = { onShellCommand?.invoke(run, ShellCommandAction.RUN) },
                            ),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            text = KettuStrings.t("Run"),
                            style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                            color = colors.primaryInk,
                            modifier = Modifier
                                .clip(RoundedCornerShape(999.dp))
                                .background(colors.primaryBg)
                                .indication(runInteraction, LocalIndication.current)
                                .padding(horizontal = 10.dp, vertical = 5.dp),
                        )
                    }
                    BareIconAction(
                        icon = KettuIcon.Terminal,
                        contentDescription = KettuStrings.t("Put in terminal"),
                        tint = colors.threadMuted,
                        onClick = { onShellCommand?.invoke(run, ShellCommandAction.PUT_IN_TERMINAL) },
                    )
                }
            }
        }
        return
    }

    Box(
        modifier = modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .clip(shape)
            .background(colors.codeBlock)
            .then(ringModifier),
    ) {
        Column(modifier = Modifier.fillMaxWidth()) {
            if (!isCompact) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 34.dp)
                        .padding(start = 12.dp, end = 48.dp, top = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = headerLabel,
                        style = KettuType.tag.copy(fontFamily = KettuMonoFont),
                        color = colors.threadMuted,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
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
                            end = if (isCompact) 48.dp else 12.dp,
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
            }
            if (canCollapse) {
                val remaining = (lineCount - CODE_COLLAPSED_PREVIEW_LINES).coerceAtLeast(1)
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(bottom = 8.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Row(
                        modifier = Modifier
                            .clip(RoundedCornerShape(999.dp))
                            .background(colors.card.copy(alpha = 0.85f))
                            .border(0.5.dp, colors.lineSubtle, RoundedCornerShape(999.dp))
                            .clickable { expanded = !expanded }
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
        BareIconAction(
            icon = if (copied) KettuIcon.Check else KettuIcon.Copy,
            contentDescription = if (copied) KettuStrings.t("Copied") else KettuStrings.t("Copy"),
            tint = if (copied) colors.ok else colors.threadMuted,
            onClick = {
                clipboard.setText(AnnotatedString(code))
                copied = true
            },
            modifier = Modifier.align(Alignment.TopEnd),
            iconAlignment = Alignment.TopEnd,
            iconPadding = PaddingValues(top = 4.dp, end = 4.dp),
        )
    }
}

private const val TABLE_MIN_COLUMN_WIDTH_DP = 88f
private const val TABLE_MAX_COLUMN_WIDTH_DP = 240f
private const val TABLE_COLUMN_GAP_DP = 16f

/**
 * Estimates per-column widths in dp for a horizontally scrollable Markdown table so wide inline
 * formulas keep natural legibility instead of being squeezed into 120dp cells, while short columns
 * stay compact and long prose still wraps cleanly.
 */
internal fun computeTableColumnWidthsDp(
    table: MdBlock.Table,
    fontScale: Float = 1f,
): List<Float> {
    val colCount = maxOf(table.headers.size, table.rows.maxOfOrNull { it.size } ?: 0)
    if (colCount == 0) return emptyList()
    val safeScale = fontScale.takeIf { it.isFinite() && it > 0f }?.coerceIn(1f, 2f) ?: 1f
    val minWidth = TABLE_MIN_COLUMN_WIDTH_DP
    val maxWidth = (TABLE_MAX_COLUMN_WIDTH_DP * safeScale).coerceAtMost(300f)

    return List(colCount) { col ->
        var maxLineDp = 0f
        table.headers.getOrNull(col)?.let { header ->
            maxLineDp = maxOf(maxLineDp, estimateTableCellMaxLineDp(header) * 0.96f)
        }
        for (row in table.rows) {
            val cell = row.getOrNull(col) ?: continue
            maxLineDp = maxOf(maxLineDp, estimateTableCellMaxLineDp(cell))
        }
        ((maxLineDp + 16f) * safeScale).coerceIn(minWidth, maxWidth)
    }
}

private fun estimateTableCellMaxLineDp(cell: String): Float {
    if (cell.isBlank()) return 0f
    val nodes = parseInlineMarkdown(cell)
    var bestLine = 0f
    var currentLine = 0f

    fun finishLine() {
        if (currentLine > bestLine) bestLine = currentLine
        currentLine = 0f
    }

    fun walk(list: List<InlineMdNode>) {
        for (node in list) {
            when (node) {
                is InlineMdNode.Text -> {
                    for (ch in node.text) {
                        if (ch == '\n') {
                            finishLine()
                        } else {
                            currentLine += estimateTableCharDp(ch)
                        }
                    }
                }
                is InlineMdNode.Code -> {
                    currentLine += 12f + node.code.sumOf { ch ->
                        if (ch.code >= 0x1100) 13.0 else 7.8
                    }.toFloat()
                }
                is InlineMdNode.Math -> {
                    currentLine += estimateInlineMathWidthDp(node.latex)
                }
                is InlineMdNode.Bold -> walk(node.children)
                is InlineMdNode.Italic -> walk(node.children)
                is InlineMdNode.Strike -> walk(node.children)
                is InlineMdNode.Link -> {
                    for (ch in node.label) {
                        currentLine += estimateTableCharDp(ch)
                    }
                }
            }
        }
    }
    walk(nodes)
    finishLine()
    return bestLine
}

private fun estimateTableCharDp(ch: Char): Float = when {
    ch.isWhitespace() -> 4.2f
    ch.code >= 0x1100 -> 13.5f
    ch in "MW@#%&" -> 9.5f
    ch in "il1.,:;'|!()" -> 4.8f
    else -> 7.6f
}

private fun estimateInlineMathWidthDp(latex: String): Float {
    var width = 10f
    var i = 0
    val len = latex.length
    while (i < len) {
        val ch = latex[i]
        when {
            ch == '\\' && i + 1 < len -> {
                val next = latex[i + 1]
                if (next.isLetter()) {
                    var end = i + 2
                    while (end < len && latex[end].isLetter()) end++
                    val cmd = latex.substring(i + 1, end)
                    width += when (cmd) {
                        "log", "sin", "cos", "tan", "min", "max", "lim", "exp", "det", "gcd" -> cmd.length * 7.2f + 2f
                        "cdot", "times", "pm", "mp", "le", "leq", "ge", "geq", "neq", "approx", "equiv" -> 12f
                        "to", "rightarrow", "leftarrow", "implies", "iff" -> 16f
                        "quad" -> 14f
                        "qquad" -> 24f
                        "mathrm", "mathbf", "mathit", "mathbb", "mathcal", "text", "operatorname", "left", "right" -> 0f
                        "frac" -> 4f
                        else -> 10f
                    }
                    i = end
                } else {
                    width += when (next) {
                        ',', ';', ':', ' ' -> 5f
                        '!' -> 0f
                        else -> 8f
                    }
                    i += 2
                }
            }
            ch == '{' || ch == '}' -> i += 1
            ch == '^' || ch == '_' -> {
                width += 1.5f
                i += 1
            }
            ch in "=+-<>*/" -> {
                width += 13f
                i += 1
            }
            ch.isWhitespace() -> {
                width += 2.5f
                i += 1
            }
            ch.code >= 0x1100 -> {
                width += 13.5f
                i += 1
            }
            else -> {
                width += 8.2f
                i += 1
            }
        }
    }
    return width
}

@Composable
private fun MarkdownTableView(
    table: MdBlock.Table,
    highlightQuery: String = "",
    onLinkClick: ((String) -> Unit)? = null,
) {
    val colors = Palette.colors
    val density = LocalDensity.current
    val clipboard = LocalClipboardManager.current
    var copied by remember(table) { mutableStateOf(false) }

    val columnWidthsDp = remember(table, density.fontScale) {
        computeTableColumnWidthsDp(table, fontScale = density.fontScale)
    }
    val totalTableWidthDp = remember(columnWidthsDp) {
        val gaps = TABLE_COLUMN_GAP_DP * (columnWidthsDp.size - 1).coerceAtLeast(0)
        (columnWidthsDp.sum() + gaps).dp
    }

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
        BoxWithConstraints(modifier = Modifier.fillMaxWidth()) {
            val dividerWidth = if (maxWidth > totalTableWidthDp) maxWidth else totalTableWidthDp
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
            ) {
                Row(
                    modifier = Modifier.padding(vertical = 8.dp),
                    horizontalArrangement = Arrangement.spacedBy(TABLE_COLUMN_GAP_DP.dp),
                ) {
                    table.headers.forEachIndexed { col, header ->
                        val align = resolveTableColumnAlign(table.alignments.getOrNull(col), col in numericColumns)
                        val colWidth = columnWidthsDp.getOrElse(col) { 120f }.dp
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
                            modifier = Modifier
                                .width(colWidth)
                                .clipToBounds(),
                        )
                    }
                }
                HorizontalDivider(
                    modifier = Modifier.width(dividerWidth),
                    color = colors.line,
                    thickness = 1.dp,
                )
                table.rows.forEachIndexed { rowIdx, row ->
                    if (rowIdx > 0) {
                        HorizontalDivider(
                            modifier = Modifier.width(dividerWidth),
                            color = colors.lineSubtle,
                            thickness = 0.5.dp,
                        )
                    }
                    Row(
                        modifier = Modifier.padding(vertical = 8.dp),
                        horizontalArrangement = Arrangement.spacedBy(TABLE_COLUMN_GAP_DP.dp),
                    ) {
                        row.forEachIndexed { col, cell ->
                            val align = resolveTableColumnAlign(table.alignments.getOrNull(col), col in numericColumns)
                            val colWidth = columnWidthsDp.getOrElse(col) { 120f }.dp
                            InlineMarkdownText(
                                text = cell,
                                style = KettuType.facts.copy(textAlign = align),
                                color = colors.prose,
                                highlightQuery = highlightQuery,
                                onLinkClick = onLinkClick,
                                modifier = Modifier
                                    .width(colWidth)
                                    .clipToBounds(),
                            )
                        }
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
                iconAlignment = Alignment.TopEnd,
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

    val renderSlot = remember(renderKey) { RichBlockRenderer.slotFor(renderKey) }
    DisposableEffect(renderKey, showSource) {
        if (!showSource) {
            RichBlockRenderer.acquire(context, renderKey)
            onDispose {
                RichBlockRenderer.release(renderKey)
            }
        } else {
            onDispose { }
        }
    }
    val rendered = renderSlot.value

    if (showSource) {
        val shape = RoundedCornerShape(12.dp)
        val ringModifier = if (colors.codeBlockRing != Color.Transparent) {
            Modifier.border(0.5.dp, colors.codeBlockRing, shape)
        } else {
            Modifier
        }
        Box(
            modifier = modifier
                .fillMaxWidth()
                .heightIn(min = 48.dp)
                .clip(shape)
                .background(colors.codeBlock)
                .then(ringModifier),
        ) {
            Column(modifier = Modifier.fillMaxWidth()) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 34.dp)
                        .padding(start = 12.dp, end = 96.dp, top = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = when (kind) {
                            "mermaid" -> "mermaid"
                            "svg" -> "svg"
                            else -> "latex"
                        },
                        style = KettuType.tag.copy(fontFamily = KettuMonoFont),
                        color = colors.threadMuted,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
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
            Row(
                modifier = Modifier.align(Alignment.TopEnd),
                verticalAlignment = Alignment.Top,
            ) {
                BareIconAction(
                    icon = KettuIcon.Image,
                    contentDescription = KettuStrings.t("Preview"),
                    tint = colors.threadMuted,
                    onClick = { showSource = false },
                    iconAlignment = Alignment.TopCenter,
                    iconPadding = PaddingValues(top = 4.dp),
                )
                BareIconAction(
                    icon = if (copied) KettuIcon.Check else KettuIcon.Copy,
                    contentDescription = if (copied) KettuStrings.t("Copied") else KettuStrings.t("Copy"),
                    tint = if (copied) colors.ok else colors.threadMuted,
                    onClick = {
                        clipboard.setText(AnnotatedString(source))
                        copied = true
                    },
                    iconAlignment = Alignment.TopCenter,
                    iconPadding = PaddingValues(top = 4.dp),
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
                        modifier = Modifier.align(Alignment.TopEnd),
                    ) {
                        BareIconAction(
                            icon = KettuIcon.SourceCode,
                            contentDescription = KettuStrings.t("Show the source"),
                            tint = colors.threadFaint,
                            onClick = onToggleSource,
                            iconAlignment = Alignment.TopCenter,
                            iconPadding = PaddingValues(top = 2.dp),
                        )
                        BareIconAction(
                            icon = if (copied) KettuIcon.Check else KettuIcon.Copy,
                            contentDescription = if (copied) KettuStrings.t("Copied") else KettuStrings.t("Copy"),
                            tint = if (copied) colors.ok else colors.threadFaint,
                            onClick = onCopy,
                            iconAlignment = Alignment.TopCenter,
                            iconPadding = PaddingValues(top = 2.dp),
                        )
                    }
                }
            } else {
                val iconTint = if (useSvgPaper) colors.svgPaperMuted else colors.threadMuted
                val containerShape = RoundedCornerShape(12.dp)
                Box(
                    modifier = modifier
                        .fillMaxWidth()
                        .heightIn(min = 48.dp)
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
                        modifier = Modifier.align(Alignment.TopEnd),
                    ) {
                        BareIconAction(
                            icon = KettuIcon.Expand,
                            contentDescription = KettuStrings.t("Expand"),
                            tint = iconTint,
                            onClick = onExpand,
                            iconAlignment = Alignment.TopCenter,
                            iconPadding = PaddingValues(top = 4.dp),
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
                                iconAlignment = Alignment.TopCenter,
                                iconPadding = PaddingValues(top = 4.dp),
                            )
                        }
                        BareIconAction(
                            icon = KettuIcon.SourceCode,
                            contentDescription = KettuStrings.t("Show the source"),
                            tint = iconTint,
                            onClick = onToggleSource,
                            iconAlignment = Alignment.TopCenter,
                            iconPadding = PaddingValues(top = 4.dp),
                        )
                        BareIconAction(
                            icon = if (copied) KettuIcon.Check else KettuIcon.Copy,
                            contentDescription = if (copied) KettuStrings.t("Copied") else KettuStrings.t("Copy"),
                            tint = if (copied) colors.ok else iconTint,
                            onClick = onCopy,
                            iconAlignment = Alignment.TopCenter,
                            iconPadding = PaddingValues(top = 4.dp),
                        )
                    }
                }
            }
        }

        is RichRenderResult.Failed -> {
            if (kind == "math") {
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
                            if (result.isSyntaxError) {
                                val (fine, wrong) = splitMathErrorSource(source, result.errorStart)
                                if (fine.isNotEmpty()) {
                                    withStyle(SpanStyle(color = colors.ink)) { append(fine) }
                                }
                                if (wrong.isNotEmpty()) {
                                    withStyle(SpanStyle(color = colors.dangerStrong)) { append(wrong) }
                                }
                            } else {
                                withStyle(SpanStyle(color = colors.ink)) { append(source) }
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
                            .padding(start = 12.dp, top = 2.dp, bottom = 2.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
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
    val isSvg = kind == "svg"
    val policy = remember(kind) { fullScreenRenderWebViewPolicy(kind) }
    val html = remember(kind, source, isDark, svgPaper) {
        buildFullScreenRenderHtml(kind = kind, source = source, isDark = isDark, svgPaper = svgPaper)
    }
    val svgHtmlBytesRef = remember { AtomicReference(html.toByteArray(Charsets.UTF_8)) }
    if (isSvg) {
        svgHtmlBytesRef.set(html.toByteArray(Charsets.UTF_8))
    }

    var loadedHtml by remember(isSvg) { mutableStateOf<String?>(null) }

    key(isSvg) {
        AndroidView(
            modifier = modifier,
            factory = { ctx ->
                ThreadScrollSafeWebView(ctx).apply {
                    allowVerticalScroll = zoomable
                    settings.applyKettuSandboxDefaults(
                        javaScriptEnabled = policy.javaScriptEnabled,
                        domStorageEnabled = policy.domStorageEnabled,
                        blockNetworkLoads = policy.blockNetworkLoads,
                        allowFileAccess = policy.allowFileAccess,
                        allowFileAccessFromFileURLs = policy.allowFileAccessFromFileURLs,
                        supportZoom = zoomable,
                        builtInZoomControls = zoomable,
                    )
                    webViewClient = object : WebViewClient() {
                        override fun shouldOverrideUrlLoading(view: WebView?, request: WebResourceRequest?): Boolean = true

                        override fun shouldInterceptRequest(
                            view: WebView?,
                            request: WebResourceRequest?,
                        ): WebResourceResponse? {
                            val uri = request?.url
                            return when (
                                planFullScreenRenderIntercept(
                                    kind = kind,
                                    scheme = uri?.scheme,
                                    host = uri?.host,
                                    port = uri?.port ?: -1,
                                    encodedPath = uri?.encodedPath,
                                    rawUrl = uri?.toString(),
                                )
                            ) {
                                FullScreenRenderInterceptDecision.SERVE_SVG_DOCUMENT ->
                                    sandboxHtmlResponse(svgHtmlBytesRef.get(), FULLSCREEN_SVG_CSP)
                                FullScreenRenderInterceptDecision.PASS_THROUGH -> null
                                FullScreenRenderInterceptDecision.BLOCK -> sandboxForbiddenResponse()
                            }
                        }
                    }
                    loadedHtml = html
                    if (isSvg) {
                        loadUrl(FULLSCREEN_SVG_SANDBOX_URL)
                    } else {
                        loadDataWithBaseURL("file:///android_asset/render/", html, "text/html", "UTF-8", null)
                    }
                }
            },
            update = { web ->
                if (loadedHtml != html) {
                    loadedHtml = html
                    if (isSvg) {
                        web.loadUrl(FULLSCREEN_SVG_SANDBOX_URL)
                    } else {
                        web.loadDataWithBaseURL("file:///android_asset/render/", html, "text/html", "UTF-8", null)
                    }
                }
            },
            onRelease = { web ->
                web.stopLoading()
                web.destroy()
            },
        )
    }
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
