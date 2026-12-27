package cn.sparkon.tutti.ui.session

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.DotMatrix
import sh.kettu.kit.model.ThreadEntry
import sh.kettu.kit.model.ToolEntry

/**
 * Silence window (ms) before a trailing streaming agent reply with no incoming prose yields its
 * inline turn spinner back to the working footer, matching Desktop's `WRITING_STALL_MS`.
 */
internal const val TURN_WRITING_STALL_MS: Long = 6_000L

/**
 * Brief settle window (ms) before showing the fallback working footer after an active inline
 * spinner (`WorkGroupStep` or `AgentReply`) completes, avoiding rapid footer mount/unmount bounce
 * across consecutive tool/thought/reply transitions while keeping fresh turn starts and stall
 * yields immediate.
 */
internal const val TURN_WORKING_FOOTER_ENTER_DELAY_MS: Long = 280L

/**
 * Single owner of the running turn's animated 3x3 `DotMatrix` spinner across the transcript tail
 * and bottom working footer, enforcing Desktop's invariant that two turn marks never show at once.
 */
@Immutable
internal sealed interface TurnSpinnerOwner {
    /** No running turn spinner is shown (idle session or waiting on user action/approval). */
    data object None : TurnSpinnerOwner

    /** Fallback bottom working footer (`DotMatrix + Working…`) owns the single spinner. */
    data object WorkingFooter : TurnSpinnerOwner

    /** The single trailing actively-streaming [AgentReplyBlock] owns the single spinner. */
    data class AgentReply(
        val entryId: String,
    ) : TurnSpinnerOwner

    /**
     * The single trailing active [SessionTimelineItem.WorkGroup] owns the single spinner:
     * - For a lone-step work group, [stepEntryId] renders the spinner.
     * - For a multi-step work group, the collapsed header renders the spinner while collapsed,
     *   and only [stepEntryId] renders the spinner while expanded.
     */
    data class WorkGroupStep(
        val groupId: String,
        val stepEntryId: String,
    ) : TurnSpinnerOwner
}

/**
 * Resolves which part of a [SessionTimelineItem.WorkGroup] renders the animated spinner when
 * assigned [activeSpinnerStepId].
 */
internal data class WorkGroupSpinnerPlacement(
    val showHeaderSpinner: Boolean,
    val activeStepIndex: Int,
)

/** Returns true when the working footer row should render the single running turn spinner. */
internal fun TurnSpinnerOwner.showsWorkingFooter(): Boolean =
    this == TurnSpinnerOwner.WorkingFooter

/** Returns true when the [AgentReplyBlock] for [entryId] should render its streaming spinner. */
internal fun TurnSpinnerOwner.showsAgentReplySpinner(entryId: String): Boolean =
    this is TurnSpinnerOwner.AgentReply && this.entryId == entryId

/** Returns the active step ID inside [groupId] owning the spinner, or null if another row owns it. */
internal fun TurnSpinnerOwner.activeWorkGroupSpinnerStepId(groupId: String): String? =
    (this as? TurnSpinnerOwner.WorkGroupStep)
        ?.takeIf { it.groupId == groupId }
        ?.stepEntryId

/** Returns true when a work-group step is actively streaming or executing. */
internal fun isActiveWorkStep(entry: ThreadEntry): Boolean = when (entry) {
    is ThreadEntry.Thought -> entry.entry.streaming
    is ThreadEntry.Tool -> entry.entry.status == ToolEntry.Status.IN_PROGRESS ||
        entry.entry.status == ToolEntry.Status.PENDING
    else -> false
}

/**
 * Returns true when a hidden `Plan` entry arrived in [entries] after [entryId] within the same turn,
 * signaling that the streaming reply should yield the turn indicator to the working footer.
 */
internal fun hasPlanAfterEntry(
    entries: List<ThreadEntry>,
    entryId: String,
): Boolean {
    for (idx in entries.lastIndex downTo 0) {
        val entry = entries[idx]
        if (entry.id == entryId) return false
        if (entry is ThreadEntry.Plan) return true
        if (entry is ThreadEntry.User && entry.entry.approval != true) return false
    }
    return false
}

/**
 * Resolves the single active turn-spinner owner for [timelineItems].
 *
 * Rules:
 * - When [!isRunning] or [hasPendingRequests], returns [TurnSpinnerOwner.None] (0 spinners).
 * - Otherwise scans [timelineItems] backwards from the tail, skipping out-of-band/invisible rows
 *   (`WorkflowCard`, `SwarmReceipt`, `Plan`, ungrouped `Thought`):
 *   - A trailing `WorkGroup` containing an active thought/tool step claims ownership via
 *     [TurnSpinnerOwner.WorkGroupStep] targeting its trailing active step.
 *   - A trailing `WorkGroup` whose steps are all completed/terminal stops the scan and yields to
 *     [TurnSpinnerOwner.WorkingFooter] so earlier streaming replies never retain a stale spinner.
 *   - A trailing `Agent` with `streaming == true` claims [TurnSpinnerOwner.AgentReply] unless
 *     [writingStalled] is true or a `Plan` entry appeared after it in [entries], in which case it
 *     yields to [TurnSpinnerOwner.WorkingFooter].
 *   - Any other trailing visible item stops the scan and yields to [TurnSpinnerOwner.WorkingFooter].
 *   - Empty timelines while running yield to [TurnSpinnerOwner.WorkingFooter].
 */
internal fun resolveActiveTurnSpinnerOwner(
    timelineItems: List<SessionTimelineItem>,
    isRunning: Boolean,
    hasPendingRequests: Boolean,
    entries: List<ThreadEntry> = emptyList(),
    writingStalled: Boolean = false,
): TurnSpinnerOwner {
    if (!isRunning || hasPendingRequests) return TurnSpinnerOwner.None

    for (idx in timelineItems.lastIndex downTo 0) {
        when (val item = timelineItems[idx]) {
            is SessionTimelineItem.WorkflowCard -> continue
            is SessionTimelineItem.WorkGroup -> {
                val activeStep = item.steps.lastOrNull(::isActiveWorkStep)
                return if (activeStep != null) {
                    TurnSpinnerOwner.WorkGroupStep(
                        groupId = item.id,
                        stepEntryId = activeStep.id,
                    )
                } else {
                    TurnSpinnerOwner.WorkingFooter
                }
            }
            is SessionTimelineItem.Entry -> {
                when (val entry = item.entry) {
                    is ThreadEntry.SwarmReceipt,
                    is ThreadEntry.Plan,
                    is ThreadEntry.Thought,
                    -> continue
                    is ThreadEntry.Agent -> {
                        if (!entry.entry.streaming) return TurnSpinnerOwner.WorkingFooter
                        val stalled = writingStalled ||
                            (entries.isNotEmpty() && hasPlanAfterEntry(entries, entry.id))
                        return if (stalled) {
                            TurnSpinnerOwner.WorkingFooter
                        } else {
                            TurnSpinnerOwner.AgentReply(entryId = entry.id)
                        }
                    }
                    else -> return TurnSpinnerOwner.WorkingFooter
                }
            }
            is SessionTimelineItem.Changes,
            is SessionTimelineItem.TurnFooter,
            -> return TurnSpinnerOwner.WorkingFooter
        }
    }
    return TurnSpinnerOwner.WorkingFooter
}

/**
 * Resolves where a [SessionTimelineItem.WorkGroup] displays its animated spinner so a multi-step
 * group never renders both a header spinner and a child step spinner simultaneously.
 */
internal fun resolveWorkGroupSpinnerPlacement(
    steps: List<ThreadEntry>,
    activeSpinnerStepId: String?,
    expanded: Boolean,
): WorkGroupSpinnerPlacement {
    if (activeSpinnerStepId == null || steps.isEmpty()) {
        return WorkGroupSpinnerPlacement(showHeaderSpinner = false, activeStepIndex = -1)
    }
    val stepIndex = steps.indexOfLast { it.id == activeSpinnerStepId }
    if (stepIndex < 0) {
        return WorkGroupSpinnerPlacement(showHeaderSpinner = false, activeStepIndex = -1)
    }
    if (steps.size == 1 || expanded) {
        return WorkGroupSpinnerPlacement(showHeaderSpinner = false, activeStepIndex = stepIndex)
    }
    return WorkGroupSpinnerPlacement(showHeaderSpinner = true, activeStepIndex = -1)
}

/**
 * Counts how many animated turn spinners are rendered across [timelineItems] and the working footer
 * for a resolved [owner] and set of expanded work-group IDs.
 */
internal fun countRenderedTurnSpinners(
    timelineItems: List<SessionTimelineItem>,
    owner: TurnSpinnerOwner,
    expandedGroupIds: Set<String> = emptySet(),
): Int {
    var count = 0
    for (item in timelineItems) {
        when (item) {
            is SessionTimelineItem.WorkGroup -> {
                val placement = resolveWorkGroupSpinnerPlacement(
                    steps = item.steps,
                    activeSpinnerStepId = owner.activeWorkGroupSpinnerStepId(item.id),
                    expanded = item.id in expandedGroupIds,
                )
                if (placement.showHeaderSpinner) count += 1
                if (placement.activeStepIndex in item.steps.indices) count += 1
            }
            is SessionTimelineItem.Entry -> {
                val entry = item.entry
                if (entry is ThreadEntry.Agent && owner.showsAgentReplySpinner(entry.id)) {
                    count += 1
                }
            }
            is SessionTimelineItem.WorkflowCard,
            is SessionTimelineItem.Changes,
            is SessionTimelineItem.TurnFooter,
            -> Unit
        }
    }
    if (owner.showsWorkingFooter()) {
        count += 1
    }
    return count
}

/**
 * Returns true when entering [TurnSpinnerOwner.WorkingFooter] from an active inline spinner
 * ([TurnSpinnerOwner.WorkGroupStep] or [TurnSpinnerOwner.AgentReply]) should wait briefly so
 * back-to-back tool/thought/reply handoffs do not flash the footer row in and out.
 *
 * Fresh turn starts (`None -> WorkingFooter`) and stall yields (`writingStalled == true`)
 * always appear immediately.
 */
internal fun shouldDelayWorkingFooterTransition(
    previousOwner: TurnSpinnerOwner,
    nextOwner: TurnSpinnerOwner,
    writingStalled: Boolean,
): Boolean {
    if (nextOwner != TurnSpinnerOwner.WorkingFooter) return false
    if (writingStalled) return false
    return previousOwner is TurnSpinnerOwner.WorkGroupStep ||
        previousOwner is TurnSpinnerOwner.AgentReply
}

/**
 * Shared fallback working footer row with deterministic single-line height so streaming layout
 * passes never wrap or vertically reflow the indicator.
 */
@Composable
internal fun WorkingFooterRow(
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    Row(
        modifier = modifier
            .fillMaxWidth()
            .heightIn(min = 38.dp)
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        DotMatrix(size = 13.dp, color = colors.fox, animated = true)
        Text(
            text = KettuStrings.t("Working…"),
            style = KettuType.facts,
            color = colors.threadMuted,
            maxLines = 1,
            softWrap = false,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/**
 * Remembers the active [TurnSpinnerOwner] for a session or Bot chat screen, automatically yielding
 * a silent streaming [AgentReplyBlock] back to [TurnSpinnerOwner.WorkingFooter] after
 * [stallTimeoutMs] with no prose growth and debouncing transient inter-step transitions into the
 * working footer by [footerEnterDelayMs].
 */
@Composable
internal fun rememberActiveTurnSpinnerOwner(
    sessionKey: String,
    timelineItems: List<SessionTimelineItem>,
    entries: List<ThreadEntry>,
    isRunning: Boolean,
    hasPendingRequests: Boolean,
    stallTimeoutMs: Long = TURN_WRITING_STALL_MS,
    footerEnterDelayMs: Long = TURN_WORKING_FOOTER_ENTER_DELAY_MS,
): TurnSpinnerOwner {
    val rawOwner = remember(timelineItems, entries, isRunning, hasPendingRequests) {
        resolveActiveTurnSpinnerOwner(
            timelineItems = timelineItems,
            isRunning = isRunning,
            hasPendingRequests = hasPendingRequests,
            entries = entries,
            writingStalled = false,
        )
    }
    val activeReply = remember(rawOwner, timelineItems) {
        val replyId = (rawOwner as? TurnSpinnerOwner.AgentReply)?.entryId ?: return@remember null
        timelineItems.lastOrNull { item ->
            item is SessionTimelineItem.Entry && item.entry.id == replyId
        }?.let { (it as SessionTimelineItem.Entry).entry as? ThreadEntry.Agent }?.entry
    }
    val activeReplyId = activeReply?.id
    val activeReplyLength = activeReply?.markdown?.length ?: -1

    var stalledReplyId by remember(sessionKey) { mutableStateOf<String?>(null) }
    var stalledReplyLength by remember(sessionKey) { mutableIntStateOf(-1) }

    LaunchedEffect(sessionKey, activeReplyId, activeReplyLength, stallTimeoutMs) {
        if (activeReplyId == null) {
            stalledReplyId = null
            stalledReplyLength = -1
            return@LaunchedEffect
        }
        if (stalledReplyId == activeReplyId && stalledReplyLength == activeReplyLength) {
            return@LaunchedEffect
        }
        delay(stallTimeoutMs)
        stalledReplyId = activeReplyId
        stalledReplyLength = activeReplyLength
    }

    val writingStalled = activeReplyId != null &&
        stalledReplyId == activeReplyId &&
        stalledReplyLength == activeReplyLength

    val resolvedOwner = if (writingStalled) {
        resolveActiveTurnSpinnerOwner(
            timelineItems = timelineItems,
            isRunning = isRunning,
            hasPendingRequests = hasPendingRequests,
            entries = entries,
            writingStalled = true,
        )
    } else {
        rawOwner
    }

    var lastSettledOwner by remember(sessionKey) { mutableStateOf<TurnSpinnerOwner>(TurnSpinnerOwner.None) }
    var footerDelayElapsed by remember(sessionKey) { mutableStateOf(false) }

    val delayFooter = shouldDelayWorkingFooterTransition(
        previousOwner = lastSettledOwner,
        nextOwner = resolvedOwner,
        writingStalled = writingStalled,
    )

    LaunchedEffect(sessionKey, resolvedOwner, delayFooter, footerEnterDelayMs) {
        if (delayFooter && footerEnterDelayMs > 0L) {
            footerDelayElapsed = false
            delay(footerEnterDelayMs)
            footerDelayElapsed = true
            lastSettledOwner = TurnSpinnerOwner.WorkingFooter
        } else {
            footerDelayElapsed = false
            lastSettledOwner = resolvedOwner
        }
    }

    return if (delayFooter && !footerDelayElapsed) {
        TurnSpinnerOwner.None
    } else {
        resolvedOwner
    }
}
