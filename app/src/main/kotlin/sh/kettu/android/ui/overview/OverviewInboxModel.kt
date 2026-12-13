package cn.sparkon.tutti.ui.overview

import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.NeedItem
import cn.sparkon.tutti.app.RequestStore
import cn.sparkon.tutti.app.SessionAnswers
import cn.sparkon.tutti.app.WaitingRequestEntry
import cn.sparkon.tutti.ui.home.hostHomeDerivedCache
import cn.sparkon.tutti.ui.requests.buildPermissionRequestPresentation
import cn.sparkon.tutti.ui.requests.requestHeadline
import cn.sparkon.tutti.ui.requests.waitingEntrySummaryLine
import sh.kettu.kit.model.PermissionRisk
import sh.kettu.kit.model.ThreadRequest
import sh.kettu.kit.model.ToolEntry
import sh.kettu.kit.model.isBatchSelectablePermission
import sh.kettu.kit.model.resolvePermissionRisk

/** Filter chips above Overview Inbox's Needs you list. */
internal enum class InboxRequestFilter {
    All,
    Permissions,
    Questions,
    Plans,
}

/** Counts shown inside Overview Inbox's filter chips. */
internal data class InboxFilterCounts(
    val all: Int,
    val permissions: Int,
    val questions: Int,
    val plans: Int,
) {
    fun countFor(filter: InboxRequestFilter): Int = when (filter) {
        InboxRequestFilter.All -> all
        InboxRequestFilter.Permissions -> permissions
        InboxRequestFilter.Questions -> questions
        InboxRequestFilter.Plans -> plans
    }
}

/** Semantic tone for the kind label on the second line of an Inbox request row. */
internal enum class InboxKindTone {
    Normal,
    Risky,
    Destructive,
}

/** Render-ready presentation for one waiting request row in Overview Inbox. */
internal data class OverviewInboxRowModel(
    val entryId: String,
    val title: String,
    val isTitleMono: Boolean,
    val kindLabel: String,
    val kindTone: InboxKindTone,
    val sessionName: String,
    val showHost: Boolean,
    val hostPlatform: String?,
    val hostName: String,
    val askedAt: Double,
    val batchEligible: Boolean,
    val failureMessage: String?,
)

/** Visual tone for the Overview entry badge in the top bar and tablet sidebar. */
internal enum class OverviewBadgeTone {
    None,
    Waiting,
    Ready,
}

/**
 * Badge state for the Overview navigation entry:
 * waiting requests win (solid `attDot` pill with white text), falling back to a muted gray count
 * of ready items when nothing waits, or hidden when neither exists.
 */
internal data class OverviewBadgeState(
    val count: Int,
    val tone: OverviewBadgeTone,
) {
    val visible: Boolean get() = tone != OverviewBadgeTone.None && count > 0
}

/** Computes the Overview top bar / sidebar badge state from waiting request and ready counts. */
internal fun computeOverviewBadgeState(
    waitingRequestCount: Int,
    readyItemCount: Int,
): OverviewBadgeState = when {
    waitingRequestCount > 0 -> OverviewBadgeState(count = waitingRequestCount, tone = OverviewBadgeTone.Waiting)
    readyItemCount > 0 -> OverviewBadgeState(count = readyItemCount, tone = OverviewBadgeTone.Ready)
    else -> OverviewBadgeState(count = 0, tone = OverviewBadgeTone.None)
}

/** Counts Ready-to-deliver items across all paired hosts using the per-host derived cache. */
internal fun computeOverviewReadyCount(
    hosts: List<Pair<HostModel, HostUiState>>,
): Int {
    var count = 0
    for ((host, state) in hosts) {
        count += hostHomeDerivedCache(host, state).overviewReadyCount
    }
    return count
}

/** Maps a waiting entry to its dedicated filter chip category, or null if shown only under All. */
internal fun inboxFilterCategory(entry: WaitingRequestEntry): InboxRequestFilter? = when (entry.request) {
    is ThreadRequest.Permission -> InboxRequestFilter.Permissions
    is ThreadRequest.Questions -> InboxRequestFilter.Questions
    is ThreadRequest.PlanApproval -> InboxRequestFilter.Plans
    else -> null
}

/** Filters waiting entries by the active Inbox chip. */
internal fun filterInboxEntries(
    entries: List<WaitingRequestEntry>,
    filter: InboxRequestFilter,
): List<WaitingRequestEntry> = if (filter == InboxRequestFilter.All) {
    entries
} else {
    entries.filter { inboxFilterCategory(it) == filter }
}

/** Tallies waiting entries for the All / Permissions / Questions / Plans filter chips. */
internal fun countInboxFilters(entries: List<WaitingRequestEntry>): InboxFilterCounts {
    var permissions = 0
    var questions = 0
    var plans = 0
    for (entry in entries) {
        when (inboxFilterCategory(entry)) {
            InboxRequestFilter.Permissions -> permissions++
            InboxRequestFilter.Questions -> questions++
            InboxRequestFilter.Plans -> plans++
            InboxRequestFilter.All, null -> Unit
        }
    }
    return InboxFilterCounts(
        all = entries.size,
        permissions = permissions,
        questions = questions,
        plans = plans,
    )
}

/**
 * Returns true when an Inbox row can be checked in batch Select mode:
 * only unflagged permissions (`host risk == safe`, else legacy `risky != true` and the local check
 * does not mark it Risky) that belong to a session and offer an allow action.
 */
internal fun isInboxEntryBatchEligible(entry: WaitingRequestEntry): Boolean {
    if (entry.sessionId == null) return false
    // bot_work 会话权限需经 Bot 主对话转发，不直接参与对工作会话的批量直提
    if ((entry.needItem.kind as? NeedItem.Kind.Session)?.summary?.isBotWork == true) return false
    val req = entry.request as? ThreadRequest.Permission ?: return false
    if (!isBatchSelectablePermission(req.permission, req.tool.toolKind)) return false
    val options = req.permission.options
    return options.isEmpty() || options.any { it.kind.allows }
}

/** Extracts the first heading or non-blank line from a plan's Markdown for single-line Inbox rows. */
internal fun extractPlanTitle(markdown: String): String? {
    val lines = markdown.lineSequence().map { it.trim() }.filter { it.isNotEmpty() }.toList()
    if (lines.isEmpty()) return null
    val heading = lines.firstOrNull { it.startsWith("#") }
        ?.trimStart('#')
        ?.trim()
        ?.takeIf { it.isNotEmpty() }
    return heading ?: lines.first()
}

/** Maps a single [WaitingRequestEntry] to its Overview Inbox row presentation. */
internal fun buildInboxRowModel(
    entry: WaitingRequestEntry,
    hostStates: Map<String, HostUiState>,
    snapshot: RequestStore.Snapshot,
    sessionAnswers: SessionAnswers,
    showHost: Boolean,
): OverviewInboxRowModel {
    val req = entry.request
    val (title, isMono) = resolveInboxRowTitle(entry, snapshot)
    val (kindLabel, kindTone) = resolveInboxRowKind(entry)
    val failure = req?.let { sessionAnswers.failure(it) }
    return OverviewInboxRowModel(
        entryId = entry.id,
        title = title,
        isTitleMono = isMono,
        kindLabel = kindLabel,
        kindTone = kindTone,
        sessionName = entry.needItem.name(hostStates),
        showHost = showHost,
        hostPlatform = entry.hostState.platform,
        hostName = entry.hostState.name,
        askedAt = entry.askedAt,
        batchEligible = isInboxEntryBatchEligible(entry),
        failureMessage = failure,
    )
}

private fun resolveInboxRowTitle(
    entry: WaitingRequestEntry,
    snapshot: RequestStore.Snapshot,
): Pair<String, Boolean> {
    return when (val req = entry.request) {
        is ThreadRequest.Permission -> {
            val tool = req.tool
            if (tool.toolKind == ToolEntry.Kind.EXECUTE) {
                val cmd = tool.rawInput
                    ?.lineSequence()
                    ?.map { it.trim() }
                    ?.firstOrNull { it.isNotEmpty() }
                    ?: tool.title.trim().takeIf { it.isNotEmpty() }
                    ?: requestHeadline(req, entry.hostState.name)
                cmd to true
            } else {
                val presentation = buildPermissionRequestPresentation(tool)
                val targetLine = presentation.targetText
                    ?.lineSequence()
                    ?.map { it.trim() }
                    ?.firstOrNull { it.isNotEmpty() }
                (targetLine ?: presentation.headline) to false
            }
        }
        is ThreadRequest.Questions -> {
            val text = req.questions.firstOrNull()?.question?.trim()?.takeIf { it.isNotEmpty() }
                ?: req.tool.question?.trim()?.takeIf { it.isNotEmpty() }
                ?: requestHeadline(req, entry.hostState.name)
            text to false
        }
        is ThreadRequest.PlanApproval -> {
            val title = extractPlanTitle(req.plan.markdown)
                ?: requestHeadline(req, entry.hostState.name)
            title to false
        }
        is ThreadRequest.Decision -> {
            req.entry.title.ifBlank { requestHeadline(req, entry.hostState.name) } to false
        }
        else -> waitingEntrySummaryLine(entry, snapshot) to false
    }
}

private fun resolveInboxRowKind(entry: WaitingRequestEntry): Pair<String, InboxKindTone> {
    if (entry.suggestion != null) {
        return KettuStrings.t("Workflow") to InboxKindTone.Normal
    }
    return when (val req = entry.request) {
        is ThreadRequest.Permission -> {
            when (resolvePermissionRisk(req.permission, req.tool.toolKind)) {
                PermissionRisk.DESTRUCTIVE ->
                    "${KettuStrings.t("Permission (inbox)")} · ${KettuStrings.t("Destructive")}" to InboxKindTone.Destructive
                PermissionRisk.RISKY ->
                    "${KettuStrings.t("Permission (inbox)")} · ${KettuStrings.t("Risky")}" to InboxKindTone.Risky
                PermissionRisk.SAFE ->
                    KettuStrings.t("Permission (inbox)") to InboxKindTone.Normal
            }
        }
        is ThreadRequest.Questions -> KettuStrings.t("Question (inbox)") to InboxKindTone.Normal
        is ThreadRequest.Decision -> KettuStrings.t("Decision") to InboxKindTone.Normal
        is ThreadRequest.PlanApproval -> KettuStrings.t("Plan") to InboxKindTone.Normal
        is ThreadRequest.WorkflowProposal -> KettuStrings.t("Workflow") to InboxKindTone.Normal
        is ThreadRequest.BotWorkRequest -> {
            val risk = req.entry.permission?.let { resolvePermissionRisk(it, req.entry.toolKind) }
            if (risk == PermissionRisk.DESTRUCTIVE) {
                "${KettuStrings.t("Permission (inbox)")} · ${KettuStrings.t("Destructive")}" to InboxKindTone.Destructive
            } else {
                KettuStrings.t("Permission (inbox)") to InboxKindTone.Normal
            }
        }
        null -> when (entry.needItem.kind) {
            is NeedItem.Kind.Task -> KettuStrings.t("Task") to InboxKindTone.Normal
            else -> KettuStrings.t("Request") to InboxKindTone.Normal
        }
        else -> KettuStrings.t("Request") to InboxKindTone.Normal
    }
}
