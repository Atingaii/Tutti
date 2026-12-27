package cn.sparkon.tutti.ui.common

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.InlineTextContent
import androidx.compose.foundation.text.appendInlineContent
import androidx.compose.foundation.text.selection.DisableSelection
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.Placeholder
import androidx.compose.ui.text.PlaceholderVerticalAlign
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.formatModelChoiceLabel
import cn.sparkon.tutti.system.BackgroundWords
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.KettuColors
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuMonoFont
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.bots.BotV2Labels
import sh.kettu.kit.model.BotRequestStatus
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.ThreadRefMark
import sh.kettu.kit.model.ThreadRefRecord
import sh.kettu.kit.model.ThreadRefTarget
import sh.kettu.kit.model.mark

/** Marks the text of a reference with the target it names. */
private const val THREAD_REF_TAG = "THREAD_REF"

/** The longest title a reference shows between other words; a long press shows all of it. */
private const val MAX_INLINE_TITLE = 64

// Neither lets a line break between the mark and the title.
private const val MARK_PLACE = "\u00A0"
private const val MARK_GAP = "\u202F"

/** How a reference's words are drawn. */
internal data class ThreadRefLook(
    val color: Color,
    val suffixColor: Color,
    val decoration: TextDecoration?,
    val weight: FontWeight?,
) {
    companion object {
        /** In a reply: the line of the reply's other links. */
        fun reply(colors: KettuColors, dim: Boolean) = ThreadRefLook(
            color = colors.ink.copy(alpha = if (dim) 0.7f else 1f),
            suffixColor = colors.ink3,
            decoration = TextDecoration.Underline,
            weight = null,
        )

        /** In a sent message: a chip, whose pill the text's modifier draws. */
        fun chip(colors: KettuColors, listed: Boolean) = ThreadRefLook(
            color = if (listed) colors.ink else colors.ink2,
            suffixColor = colors.ink3,
            decoration = null,
            weight = FontWeight.Medium,
        )
    }
}

private fun ThreadRefTarget.encode(): String = "$kind ${hostId.orEmpty()} $id"

private fun decodeTarget(encoded: String): ThreadRefTarget? {
    val (kind, hostId, id) = encoded.split(' ').takeIf { it.size == 3 } ?: return null
    return ThreadRefTarget(ThreadRefTarget.Kind.valueOf(kind), id, hostId.ifEmpty { null })
}

/** [title] on one line and no longer than reads well between other words. */
internal fun inlineRefTitle(title: String): String {
    val line = title.replace('\n', ' ').trim()
    if (line.length <= MAX_INLINE_TITLE) return line
    val end = if (line[MAX_INLINE_TITLE - 1].isHighSurrogate()) MAX_INLINE_TITLE - 1 else MAX_INLINE_TITLE
    return line.substring(0, end).trimEnd() + "…"
}

/**
 * Appends a reference: the mark or icon the text's inline content [id] draws, [label] and, in
 * fainter ink, [suffix].
 */
internal fun AnnotatedString.Builder.appendThreadRef(
    id: String,
    target: ThreadRefTarget,
    label: String,
    suffix: String?,
    look: ThreadRefLook,
    iconDescription: String = MARK_PLACE,
    onOpen: () -> Unit,
) {
    pushStringAnnotation(THREAD_REF_TAG, target.encode())
    pushLink(LinkAnnotation.Clickable(tag = id, linkInteractionListener = { onOpen() }))
    appendInlineContent(id, iconDescription)
    append(MARK_GAP)
    withStyle(SpanStyle(color = look.color, textDecoration = look.decoration, fontWeight = look.weight)) {
        append(label)
    }
    if (suffix != null) {
        withStyle(SpanStyle(color = look.suffixColor)) { append(" · $suffix") }
    }
    pop()
    pop()
}

/** Appends a link to a record this app does not list: its own words, which say so when tapped. */
internal fun AnnotatedString.Builder.appendUnlistedThreadRef(label: String, color: Color, onOpen: () -> Unit) {
    pushLink(LinkAnnotation.Clickable(tag = "unlisted", linkInteractionListener = { onOpen() }))
    withStyle(SpanStyle(color = color)) { append(label) }
    pop()
}

/** The place of a reference's mark in its line, as tall as the text around it. */
internal fun threadRefInlineContent(size: TextUnit, content: @Composable (Dp) -> Unit) = InlineTextContent(
    Placeholder(width = size, height = size, placeholderVerticalAlign = PlaceholderVerticalAlign.TextCenter),
) {
    // A layer of its own, so a moving mark does not draw the paragraph again each frame.
    Box(
        modifier = Modifier
            .fillMaxSize()
            .graphicsLayer()
            .clearAndSetSemantics {},
        contentAlignment = Alignment.Center,
    ) {
        content(with(LocalDensity.current) { size.toDp() })
    }
}

/** Where a record stands, told by shape as well as color. */
@Composable
internal fun ThreadRefMarkView(mark: ThreadRefMark, size: Dp) {
    val colors = Palette.colors
    when (mark) {
        ThreadRefMark.RUNNING -> DotMatrix(size = size, color = colors.fox)
        ThreadRefMark.FAILED -> KettuIconView(icon = KettuIcon.Alert, size = size, tint = colors.dangerStrong)
        ThreadRefMark.INTERRUPTED -> KettuIconView(icon = KettuIcon.AlertCircle, size = size, tint = colors.warning)
        ThreadRefMark.DONE -> KettuIconView(icon = KettuIcon.Check, size = size, tint = colors.ink3)
        ThreadRefMark.WAITING, ThreadRefMark.QUEUED, ThreadRefMark.BACKGROUND, ThreadRefMark.IDLE ->
            Canvas(Modifier.size(size)) {
                val unit = this.size.minDimension
                when (mark) {
                    ThreadRefMark.WAITING -> drawCircle(color = colors.attDot, radius = unit * 0.32f)
                    ThreadRefMark.QUEUED -> drawCircle(
                        color = colors.ink3,
                        radius = unit * 0.27f,
                        style = Stroke(width = unit * 0.11f),
                    )
                    ThreadRefMark.BACKGROUND -> for (step in -1..1) {
                        drawCircle(
                            color = colors.fox,
                            radius = unit * 0.1f,
                            center = center + Offset(step * unit * 0.32f, 0f),
                        )
                    }
                    else -> drawCircle(color = colors.ink3, radius = unit * 0.2f)
                }
            }
    }
}

/** The three still dots of a session that replied while its background tasks go on. */
@Composable
internal fun BackgroundTasksMark(session: SessionSummary?, size: Dp, modifier: Modifier = Modifier) {
    val words = session?.let(BackgroundWords::of).orEmpty()
    Box(modifier = modifier.clearAndSetSemantics { contentDescription = words }) {
        ThreadRefMarkView(ThreadRefMark.BACKGROUND, size)
    }
}

internal fun threadRefMarkLabel(mark: ThreadRefMark): String = KettuStrings.t(
    when (mark) {
        ThreadRefMark.WAITING -> "Waiting for you (board)"
        ThreadRefMark.QUEUED -> "Queued"
        ThreadRefMark.RUNNING -> "Running"
        ThreadRefMark.BACKGROUND -> "Still running in background"
        ThreadRefMark.INTERRUPTED -> "Interrupted by restart"
        ThreadRefMark.FAILED -> "Failed"
        ThreadRefMark.DONE -> "Done"
        ThreadRefMark.IDLE -> "Idle"
    },
)

/** Reads the status of each reference in a text aloud, and offers what a long press shows. */
internal fun Modifier.threadRefSemantics(
    refs: ThreadRefs,
    views: () -> Map<ThreadRefTarget, ThreadRefView>,
): Modifier = semantics {
    val shown = views()
    stateDescription = shown.values.joinToString("; ") { "${it.text.title}: ${threadRefMarkLabel(it.mark)}" }
    customActions = shown.map { (target, view) ->
        CustomAccessibilityAction(KettuStrings.tf("Details of “%@”", view.text.title)) {
            refs.details.value = ThreadRefDetails(refs, target)
            true
        }
    }
}

/** How long before the system's long press ours fires, so that the text never starts a selection. */
private const val PRESS_LEAD_MS = 100L

/**
 * Shows a reference's details when it is held. Links in a text take no long press, and the text
 * around them selects on one, so the selection is off from just before it would start until the
 * finger lifts. Elsewhere in the text a long press selects as it always does.
 */
@Composable
internal fun ThreadRefPressArea(
    refs: ThreadRefs,
    layoutResult: () -> TextLayoutResult?,
    modifier: Modifier = Modifier,
    content: @Composable () -> Unit,
) {
    val haptic = LocalHapticFeedback.current
    val layout by rememberUpdatedState(layoutResult)
    var held by remember { mutableStateOf(false) }
    Box(
        propagateMinConstraints = true,
        modifier = modifier.pointerInput(refs) {
            awaitEachGesture {
                val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                val target = layout()?.threadRefAt(down.position) ?: return@awaitEachGesture
                val timeout = (viewConfiguration.longPressTimeoutMillis - PRESS_LEAD_MS).coerceAtLeast(PRESS_LEAD_MS)
                val released = withTimeoutOrNull(timeout) {
                    while (true) {
                        val event = awaitPointerEvent(PointerEventPass.Initial)
                        val change = event.changes.singleOrNull()
                        if (change == null || !change.pressed ||
                            (change.position - down.position).getDistance() > viewConfiguration.touchSlop
                        ) {
                            break
                        }
                    }
                    true
                }
                if (released != null) return@awaitEachGesture
                held = true
                haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                refs.details.value = ThreadRefDetails(refs, target)
                try {
                    do {
                        val event = awaitPointerEvent(PointerEventPass.Initial)
                        event.changes.forEach { it.consume() }
                    } while (event.changes.any { it.pressed })
                } finally {
                    held = false
                }
            }
        },
    ) {
        if (held) DisableSelection(content) else content()
    }
}

private fun TextLayoutResult.threadRefAt(position: Offset): ThreadRefTarget? {
    if (position.y < 0f || position.y > size.height) return null
    val line = getLineForVerticalPosition(position.y)
    if (position.x < getLineLeft(line) || position.x > getLineRight(line)) return null
    val offset = getOffsetForPosition(position)
    val text = layoutInput.text
    return text.getStringAnnotations(THREAD_REF_TAG, (offset - 1).coerceAtLeast(0), offset + 1)
        .firstOrNull { range ->
            (range.start until range.end).any { getLineForOffset(it) == line && getBoundingBox(it).contains(position) }
        }
        ?.let { decodeTarget(it.item) }
}

/** What a long press on a reference shows: all that its line leaves out. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ThreadRefDetailsSheet(app: AppModel, details: ThreadRefDetails, onDismiss: () -> Unit) {
    val (refs, target) = details
    val record = refs.find(target)
    // Deleted while the sheet is up.
    LaunchedEffect(record == null) { if (record == null) onDismiss() }
    if (record == null) return
    val colors = Palette.colors
    val clipboard = LocalClipboardManager.current
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.card,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 22.dp, vertical = 6.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            ThreadRefFacts(app = app, refs = refs, record = record)
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(
                    text = target.id,
                    style = KettuType.facts.copy(fontFamily = KettuMonoFont),
                    color = colors.ink3,
                    modifier = Modifier.weight(1f),
                )
                BareIconAction(
                    icon = KettuIcon.Copy,
                    contentDescription = KettuStrings.t("Copy ID"),
                    tint = colors.ink3,
                    onClick = {
                        clipboard.setText(AnnotatedString(target.id))
                        onDismiss()
                        app.showToast(KettuStrings.t("Copied"))
                    },
                )
            }
            KettuButton(
                text = KettuStrings.t("Open"),
                onClick = {
                    onDismiss()
                    refs.open(target)
                },
                modifier = Modifier.fillMaxWidth(),
            )
            Spacer(Modifier.height(12.dp))
        }
    }
}

@Composable
private fun ThreadRefFacts(app: AppModel, refs: ThreadRefs, record: ThreadRefRecord) {
    val colors = Palette.colors
    val session = record.session
    val request = record.request
    // The computer that runs it knows its project, agents and models; the one that keeps the Bot, its name.
    val runsOn = remember(record.hostId) { app.hostById(record.hostId) }?.state?.collectAsState()?.value
    val botHostId = record.requestHostId ?: session?.bot?.homeHostId ?: record.hostId
    val keeper = remember(botHostId) { app.hostById(botHostId) }?.state?.collectAsState()?.value

    val mark = record.mark
    // Delivered work that waits for a choice needs the user, whatever its own status says.
    val state = if (request != null && !(request.status == BotRequestStatus.Delivered && mark == ThreadRefMark.WAITING)) {
        BotV2Labels.requestStatusLabel(request.status)
    } else {
        threadRefMarkLabel(mark)
    }
    val status = listOfNotNull(
        state,
        KettuStrings.t("Archived").takeIf { refs.isArchived(record) },
        KettuStrings.t("Computer is offline").takeIf { !refs.isOnline(record) },
    )
    val projectPath = session?.projectPath ?: request?.projectPath.orEmpty()
    val project = when {
        session?.scratch == true -> KettuStrings.t("No project")
        request?.workspace == true -> KettuStrings.t("Bot workspace")
        else -> runsOn?.projects?.let { findProjectForPath(it, projectPath) }?.name
            ?: request?.projectName?.takeIf { it.isNotBlank() }
            ?: projectBaseName(projectPath)
    }
    val botId = request?.botId ?: session?.bot?.botId
    val bot = botId?.let { keeper?.bot(it)?.name } ?: session?.bot?.botName
    val place = listOfNotNull(project.takeIf { it.isNotBlank() }, bot, refs.hostName(record))
    val agentId = session?.agentId ?: request?.agentId.orEmpty()
    val model = session?.model ?: request?.model
    val agent = listOfNotNull(
        runsOn?.agents?.firstOrNull { it.id == agentId }?.name ?: agentId,
        runsOn?.formatModelChoiceLabel(agentId, model) ?: model,
    )

    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        Box(Modifier.clearAndSetSemantics {}) { ThreadRefMarkView(mark = mark, size = 15.dp) }
        Text(text = status.joinToString(" · "), style = KettuType.facts, color = colors.ink2)
    }
    Text(
        text = refs.title(record),
        style = KettuType.body.copy(fontSize = 17.sp, fontWeight = FontWeight.SemiBold),
        color = colors.ink,
        maxLines = 8,
        overflow = TextOverflow.Ellipsis,
    )
    Text(text = place.joinToString(" · "), style = KettuType.facts, color = colors.ink2)
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        AgentMark(agentId = agentId, size = 15.dp)
        Text(text = agent.joinToString(" · "), style = KettuType.facts, color = colors.ink2)
    }
}

/** The last folder of a project's path, on any platform. */
internal fun projectBaseName(path: String): String =
    path.trimEnd('/', '\\').substringAfterLast('/').substringAfterLast('\\')
