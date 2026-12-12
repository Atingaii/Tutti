package cn.sparkon.tutti.ui.composer

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import sh.kettu.kit.model.QueuedPrompt
import sh.kettu.kit.model.QueuedPromptPreview
import sh.kettu.kit.model.canSendNow
import sh.kettu.kit.model.computeExpandedQueueMaxHeightDp
import sh.kettu.kit.model.preview
import sh.kettu.kit.model.summarizeCollapsedQueue

/**
 * Formats the primary preview text for a queued message, falling back cleanly to
 * named attachments, attachment counts, review comment counts, or report origin titles.
 */
internal fun formatQueuedPromptSnippet(preview: QueuedPromptPreview): String {
    preview.primaryText?.let { return it }
    preview.firstAttachmentName?.let { name ->
        return if (preview.attachmentCount > 1) {
            "$name · ${KettuStrings.tf("^[%lld attachment](inflect: true)", preview.attachmentCount)}"
        } else {
            name
        }
    }
    if (preview.attachmentCount > 0) {
        return KettuStrings.tf("^[%lld attachment](inflect: true)", preview.attachmentCount)
    }
    if (preview.commentCount > 0) {
        return KettuStrings.tf("^[%lld comment](inflect: true)", preview.commentCount)
    }
    preview.reportTitle?.let { title ->
        return KettuStrings.tf("From %@", title)
    }
    return KettuStrings.t("Queued message")
}

/**
 * Formats optional secondary metadata shown beneath an expanded queued item (attachments carried
 * alongside text, comment counts, or origin session/device attribution).
 */
internal fun formatQueuedPromptMeta(
    prompt: QueuedPrompt,
    preview: QueuedPromptPreview,
    ownDeviceName: String? = null,
    sessionTitleLookup: (String) -> String? = { null },
): String? {
    val parts = buildList {
        if (preview.primaryText != null && preview.attachmentCount > 0) {
            add(KettuStrings.tf("^[%lld attachment](inflect: true)", preview.attachmentCount))
        }
        if (preview.commentCount > 0 && preview.primaryText != null) {
            add(KettuStrings.tf("^[%lld comment](inflect: true)", preview.commentCount))
        }
        val fromSession = prompt.from
        when {
            fromSession != null -> {
                val resolvedTitle = sessionTitleLookup(fromSession.sessionId)
                    ?.takeIf { it.isNotBlank() }
                    ?: fromSession.title?.takeIf { it.isNotBlank() }
                if (resolvedTitle != null) {
                    if (preview.reportTitle == null || preview.primaryText != null) {
                        add(KettuStrings.tf("From %@", resolvedTitle))
                    }
                } else {
                    add(KettuStrings.t("From another session"))
                }
            }
            prompt.kettu == true -> add(KettuStrings.t("From Kettu"))
            prompt.device != null && prompt.device!!.name != ownDeviceName -> {
                add(KettuStrings.tf("From %@", prompt.device!!.name))
            }
        }
    }
    return parts.takeIf { it.isNotEmpty() }?.joinToString(" · ")
}

/**
 * Message queue bar above the composer.
 *
 * Defaults to a compact single-row preview (paused/queued indicator, first item snippet or
 * attachment fallback, queued count, and expand chevron — with no inline action clutter).
 * Tapping expands the queue into a height-capped scrollable list with per-row Send now, Edit,
 * and Remove controls, plus Resume (when paused) and an explicit Collapse header control.
 * Toggling expanded/collapsed only changes presentation and never mutates queue order or pause state.
 */
@Composable
internal fun QueuedPromptsStrip(
    prompts: List<QueuedPrompt>,
    paused: Boolean,
    isRunning: Boolean,
    expanded: Boolean,
    imeVisible: Boolean,
    sendingPromptId: String?,
    ownDeviceName: String? = null,
    sessionTitleLookup: (String) -> String? = { null },
    onToggleExpanded: () -> Unit,
    onCollapse: () -> Unit,
    onResumeQueue: () -> Unit,
    onSendNow: (String) -> Unit,
    onEditPrompt: (QueuedPrompt) -> Unit,
    onRemovePrompt: (QueuedPrompt) -> Unit,
) {
    val summary = summarizeCollapsedQueue(prompts, paused) ?: return
    val colors = Palette.colors
    val shape = RoundedCornerShape(12.dp)

    Box(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 12.dp)
            .padding(top = 6.dp)
            .clip(shape)
            .background(colors.card)
            .border(0.5.dp, colors.line, shape),
    ) {
        AnimatedContent(
            targetState = expanded,
            transitionSpec = {
                (fadeIn() togetherWith fadeOut()).using(SizeTransform(clip = false))
            },
            label = "queued_prompts_presentation",
        ) { isExpanded ->
            if (!isExpanded) {
                CollapsedQueuePreviewRow(
                    paused = summary.paused,
                    count = summary.count,
                    snippet = formatQueuedPromptSnippet(summary.firstItem),
                    onExpand = onToggleExpanded,
                )
            } else {
                ExpandedQueuePanel(
                    prompts = prompts,
                    paused = paused,
                    isRunning = isRunning,
                    imeVisible = imeVisible,
                    sendingPromptId = sendingPromptId,
                    ownDeviceName = ownDeviceName,
                    sessionTitleLookup = sessionTitleLookup,
                    onCollapse = onCollapse,
                    onResumeQueue = onResumeQueue,
                    onSendNow = onSendNow,
                    onEditPrompt = onEditPrompt,
                    onRemovePrompt = onRemovePrompt,
                )
            }
        }
    }
}

/**
 * Compact single-row collapsed queue preview without inline Edit / Send-now / Remove buttons.
 */
@Composable
private fun CollapsedQueuePreviewRow(
    paused: Boolean,
    count: Int,
    snippet: String,
    onExpand: () -> Unit,
) {
    val colors = Palette.colors
    val expandLabel = KettuStrings.t("Expand queue")
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 40.dp)
            .clickable(
                role = Role.Button,
                onClickLabel = expandLabel,
                onClick = onExpand,
            )
            .padding(horizontal = 10.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        if (paused) {
            Row(
                modifier = Modifier
                    .clip(RoundedCornerShape(6.dp))
                    .background(colors.warningTint)
                    .padding(horizontal = 6.dp, vertical = 2.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                KettuIconView(icon = KettuIcon.Pause, size = 11.dp, tint = colors.warning)
                Text(
                    text = KettuStrings.t("Paused"),
                    style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.warning,
                    maxLines = 1,
                    softWrap = false,
                )
            }
        } else {
            KettuIconView(icon = KettuIcon.Queue, size = 14.dp, tint = colors.control)
        }

        Text(
            text = snippet,
            style = KettuType.facts,
            color = colors.ink,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )

        Text(
            text = KettuStrings.tf("%lld queued", count),
            style = KettuType.tag.copy(
                fontWeight = FontWeight.Medium,
                fontFeatureSettings = "tnum",
            ),
            color = colors.ink3,
            maxLines = 1,
            softWrap = false,
        )

        KettuIconView(
            icon = KettuIcon.ChevronUp,
            size = 14.dp,
            tint = colors.ink3,
            contentDescription = expandLabel,
        )
    }
}

@Composable
private fun ExpandedQueuePanel(
    prompts: List<QueuedPrompt>,
    paused: Boolean,
    isRunning: Boolean,
    imeVisible: Boolean,
    sendingPromptId: String?,
    ownDeviceName: String?,
    sessionTitleLookup: (String) -> String?,
    onCollapse: () -> Unit,
    onResumeQueue: () -> Unit,
    onSendNow: (String) -> Unit,
    onEditPrompt: (QueuedPrompt) -> Unit,
    onRemovePrompt: (QueuedPrompt) -> Unit,
) {
    val colors = Palette.colors
    val density = LocalDensity.current
    val windowHeightDp = with(density) { LocalWindowInfo.current.containerSize.height.toDp().value }
    val maxListHeight = computeExpandedQueueMaxHeightDp(
        screenHeightDp = windowHeightDp,
        imeVisible = imeVisible,
    ).dp
    val collapseLabel = KettuStrings.t("Collapse queue")

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 10.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        // Header row with queue status, optional Resume action, and explicit Collapse control.
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Row(
                modifier = Modifier
                    .weight(1f)
                    .clip(RoundedCornerShape(6.dp))
                    .clickable(
                        role = Role.Button,
                        onClickLabel = collapseLabel,
                        onClick = onCollapse,
                    )
                    .padding(vertical = 2.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                KettuIconView(
                    icon = if (paused) KettuIcon.Pause else KettuIcon.Queue,
                    size = 14.dp,
                    tint = if (paused) colors.warning else colors.control,
                )
                Text(
                    text = if (paused) {
                        KettuStrings.tf("Queue paused · %lld", prompts.size)
                    } else {
                        KettuStrings.tf("%lld queued", prompts.size)
                    },
                    style = KettuType.facts.copy(
                        fontWeight = FontWeight.SemiBold,
                        fontFeatureSettings = "tnum",
                    ),
                    color = if (paused) colors.warning else colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }

            if (paused) {
                Text(
                    text = KettuStrings.t("Resume"),
                    style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.control,
                    modifier = Modifier
                        .clip(RoundedCornerShape(6.dp))
                        .background(colors.primaryBg)
                        .clickable(role = Role.Button, onClick = onResumeQueue)
                        .padding(horizontal = 8.dp, vertical = 4.dp),
                )
            }

            Row(
                modifier = Modifier
                    .clip(RoundedCornerShape(6.dp))
                    .clickable(
                        role = Role.Button,
                        onClickLabel = collapseLabel,
                        onClick = onCollapse,
                    )
                    .padding(horizontal = 6.dp, vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                Text(
                    text = KettuStrings.t("Collapse"),
                    style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                    color = colors.ink3,
                    maxLines = 1,
                    softWrap = false,
                )
                KettuIconView(
                    icon = KettuIcon.ChevronDown,
                    size = 14.dp,
                    tint = colors.ink3,
                    contentDescription = collapseLabel,
                )
            }
        }

        HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)

        // Height-capped scrollable list responsive to IME open state so the composer stays usable.
        LazyColumn(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(max = maxListHeight),
        ) {
            itemsIndexed(
                items = prompts,
                key = { _, item -> item.id },
            ) { index, prompt ->
                if (index > 0) {
                    HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)
                }
                val itemPreview = prompt.preview()
                val snippet = formatQueuedPromptSnippet(itemPreview)
                val meta = formatQueuedPromptMeta(
                    prompt = prompt,
                    preview = itemPreview,
                    ownDeviceName = ownDeviceName,
                    sessionTitleLookup = sessionTitleLookup,
                )
                ExpandedQueueRow(
                    number = index + 1,
                    snippet = snippet,
                    meta = meta,
                    canSendNow = isRunning && prompt.canSendNow(),
                    sendingBusy = sendingPromptId != null,
                    onSendNow = { onSendNow(prompt.id) },
                    onEdit = { onEditPrompt(prompt) },
                    onRemove = { onRemovePrompt(prompt) },
                )
            }
        }
    }
}

@Composable
private fun ExpandedQueueRow(
    number: Int,
    snippet: String,
    meta: String?,
    canSendNow: Boolean,
    sendingBusy: Boolean,
    onSendNow: () -> Unit,
    onEdit: () -> Unit,
    onRemove: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Box(
            modifier = Modifier
                .size(20.dp)
                .clip(RoundedCornerShape(6.dp))
                .background(colors.subtle),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                text = number.toString(),
                style = KettuType.tag.copy(
                    fontWeight = FontWeight.SemiBold,
                    fontFeatureSettings = "tnum",
                ),
                color = colors.ink3,
            )
        }

        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(1.dp),
        ) {
            Text(
                text = snippet,
                style = KettuType.facts,
                color = colors.ink,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            if (meta != null) {
                Text(
                    text = meta,
                    style = KettuType.tag,
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }

        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            if (canSendNow) {
                val sendNowLabel = KettuStrings.t("Send now")
                Box(
                    modifier = Modifier
                        .size(30.dp)
                        .clip(RoundedCornerShape(8.dp))
                        .background(colors.primaryBg)
                        .alpha(if (sendingBusy) 0.45f else 1f)
                        .semantics {
                            role = Role.Button
                            contentDescription = sendNowLabel
                        }
                        .clickable(
                            enabled = !sendingBusy,
                            role = Role.Button,
                            onClickLabel = sendNowLabel,
                            onClick = onSendNow,
                        ),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(
                        icon = KettuIcon.Send,
                        size = 14.dp,
                        tint = colors.control,
                    )
                }
            }

            val editLabel = KettuStrings.t("Edit")
            Box(
                modifier = Modifier
                    .size(30.dp)
                    .clip(RoundedCornerShape(8.dp))
                    .semantics {
                        role = Role.Button
                        contentDescription = editLabel
                    }
                    .clickable(
                        role = Role.Button,
                        onClickLabel = editLabel,
                        onClick = onEdit,
                    ),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(
                    icon = KettuIcon.Edit,
                    size = 14.dp,
                    tint = colors.ink2,
                )
            }

            val removeLabel = KettuStrings.t("Remove")
            Box(
                modifier = Modifier
                    .size(30.dp)
                    .clip(CircleShape)
                    .semantics {
                        role = Role.Button
                        contentDescription = removeLabel
                    }
                    .clickable(
                        role = Role.Button,
                        onClickLabel = removeLabel,
                        onClick = onRemove,
                    ),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(
                    icon = KettuIcon.Close,
                    size = 14.dp,
                    tint = colors.ink3,
                )
            }
        }
    }
}
