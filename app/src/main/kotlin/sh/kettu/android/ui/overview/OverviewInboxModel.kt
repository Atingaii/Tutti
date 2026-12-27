package cn.sparkon.tutti.ui.overview

import cn.sparkon.tutti.app.DoneBlockingRecord
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.NeedItem
import cn.sparkon.tutti.app.RequestStore
import cn.sparkon.tutti.app.SessionAnswers
import cn.sparkon.tutti.app.WaitingRequestEntry
import cn.sparkon.tutti.system.BackgroundWords
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.LazyListKeyUtils
import cn.sparkon.tutti.ui.home.HomeNode
import cn.sparkon.tutti.ui.home.buildHostHomeTree
import cn.sparkon.tutti.ui.home.displayTitle
import cn.sparkon.tutti.ui.requests.buildPermissionRequestPresentation
import cn.sparkon.tutti.ui.requests.requestHeadline
import cn.sparkon.tutti.ui.requests.waitingEntrySummaryLine
import cn.sparkon.tutti.ui.usage.planPoolSubject
import cn.sparkon.tutti.ui.usage.planUsedUpText
import sh.kettu.kit.model.AgentInboxArtifact
import sh.kettu.kit.model.AgentInboxItem
import sh.kettu.kit.model.AgentInboxKind
import sh.kettu.kit.model.AgentInboxStatus
import sh.kettu.kit.model.AgentInboxStoreState
import sh.kettu.kit.model.AgentStatus
import sh.kettu.kit.model.BotDelivery
import sh.kettu.kit.model.BotRequest
import sh.kettu.kit.model.BotRequestStatus
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.DiffLine
import sh.kettu.kit.model.FullestPlanLimit
import sh.kettu.kit.model.HostPlanSnapshot
import sh.kettu.kit.model.HostUpdateStatus
import sh.kettu.kit.model.LastTurn
import sh.kettu.kit.model.OverviewDecisionGroup
import sh.kettu.kit.model.OverviewDecisionGroups
import sh.kettu.kit.model.OverviewDecisionSource
import sh.kettu.kit.model.PermissionRisk
import sh.kettu.kit.model.ReplyCard
import sh.kettu.kit.model.Routine
import sh.kettu.kit.model.SessionOutputs
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.SessionWork
import sh.kettu.kit.model.StepState
import sh.kettu.kit.model.TaskStatus
import sh.kettu.kit.model.TaskSummary
import sh.kettu.kit.model.ThreadEntry
import sh.kettu.kit.model.ThreadRequest
import sh.kettu.kit.model.ThreadState
import sh.kettu.kit.model.ToolContent
import sh.kettu.kit.model.ToolEntry
import sh.kettu.kit.model.UserContent
import sh.kettu.kit.model.classifyOverviewDecisionGroup
import sh.kettu.kit.model.groupOverviewDecisions
import sh.kettu.kit.model.isBatchSelectablePermission
import sh.kettu.kit.model.isPendingBotWorktreeDelivery
import sh.kettu.kit.model.orderBlockingDecisionItems
import sh.kettu.kit.model.pickFullestPlanLimit
import sh.kettu.kit.model.resolvePermissionRisk
import sh.kettu.kit.model.selectDoneAgentInboxItems
import sh.kettu.kit.model.selectOpenAgentInboxItems
import sh.kettu.kit.model.selectPendingBotWorktreeDeliveries
import sh.kettu.kit.model.waitsForTasks
import sh.kettu.kit.model.work

internal const val OVERVIEW_OUTPUTS_PREFETCH_LIMIT = 24
internal const val OVERVIEW_RECENTLY_ACTIVE_WINDOW_MS = 24 * 3600_000L
internal const val OVERVIEW_OUTPUTS_CONCURRENCY = 4
internal const val OVERVIEW_SCREEN_OUTPUTS_FRESH_MS = 15_000L
internal const val OVERVIEW_FILTER_MIN_ITEMS = 3
internal const val OVERVIEW_QUOTA_ALERT_PERCENT = 85

// ============================================================================
// Entry badge state (strictly blocking-only for the orange attention badge)
// ============================================================================

/** Visual tone for the Overview entry badge in the top bar and tablet sidebar. */
internal enum class OverviewBadgeTone {
    None,
    Waiting,
    Ready,
}

/**
 * Badge state for the Overview navigation entry.
 * Under the unified Overview workbench (`Needs review / Panorama / Resolved`), the orange
 * entry badge counts strictly `blocking` items (`Waiting`); non-blocking deliveries, inbox
 * notices, and unattended failures never inflate the orange badge.
 */
internal data class OverviewBadgeState(
    val count: Int,
    val tone: OverviewBadgeTone,
) {
    val visible: Boolean get() = tone != OverviewBadgeTone.None && count > 0
}

/**
 * Whether a [WaitingRequestEntry] actively blocks an agent turn or workflow step.
 * Bot worktree deliveries (`ThreadRequest.BotDelivery`) are non-blocking deliverable decisions
 * that belong in the `delivery` tier and never inflate the strictly blocking orange badge.
 */
internal fun isOverviewBlockingWaitingEntry(entry: WaitingRequestEntry): Boolean =
    entry.request !is ThreadRequest.BotDelivery

/**
 * Counts strictly blocking waiting entries across the active host scope.
 * Matches `OverviewDecisionGroups.counts.blocking` and drives the orange entry badge.
 */
internal fun countOverviewBlockingEntries(entries: List<WaitingRequestEntry>): Int =
    entries.count(::isOverviewBlockingWaitingEntry)

/**
 * Computes the strictly blocking-only orange badge state for the Overview entry button.
 * Non-blocking deliveries, `agentInbox` messages, and failures never increment this badge.
 */
internal fun computeOverviewBlockingBadgeState(blockingCount: Int): OverviewBadgeState =
    if (blockingCount > 0) {
        OverviewBadgeState(count = blockingCount, tone = OverviewBadgeTone.Waiting)
    } else {
        OverviewBadgeState(count = 0, tone = OverviewBadgeTone.None)
    }

/** Legacy badge helper retained for callers/tests comparing Waiting vs Ready counts. */
internal fun computeOverviewBadgeState(
    waitingRequestCount: Int,
    readyItemCount: Int,
): OverviewBadgeState = when {
    waitingRequestCount > 0 -> OverviewBadgeState(count = waitingRequestCount, tone = OverviewBadgeTone.Waiting)
    readyItemCount > 0 -> OverviewBadgeState(count = readyItemCount, tone = OverviewBadgeTone.Ready)
    else -> OverviewBadgeState(count = 0, tone = OverviewBadgeTone.None)
}

// ============================================================================
// Host scoping, Ready bucket helpers (shared with HomeScreen greeting)
// ============================================================================

/**
 * Resolves the effective hosts and effective filter id for [hostFilter].
 * When [hostFilter] matches a paired host, returns only that host; when null or stale
 * (e.g., after removing a computer), falls back consistently to all paired hosts and a null filter.
 */
internal fun <H> resolveScopedHosts(
    hosts: List<H>,
    hostFilter: String?,
    idOf: (H) -> String,
): Pair<List<H>, String?> {
    if (hostFilter == null) return hosts to null
    val chosen = hosts.firstOrNull { idOf(it) == hostFilter }
    return if (chosen != null) listOf(chosen) to hostFilter else hosts to null
}

/** Filters global waiting entries to [effectiveHostFilter] and deduplicates by entry id. */
internal fun scopeWaitingEntries(
    entries: List<WaitingRequestEntry>,
    effectiveHostFilter: String?,
): List<WaitingRequestEntry> {
    val scoped = if (effectiveHostFilter == null) {
        entries
    } else {
        entries.filter { it.host.id == effectiveHostFilter }
    }
    return LazyListKeyUtils.deduplicateByKey(scoped) { it.id }
}

/** Builds the sorted, `stableListKey`-deduplicated list of top-level Overview nodes across [hosts]. */
internal fun buildOverviewNodes(
    hosts: List<Pair<HostModel, HostUiState>>,
): List<HomeNode> {
    val raw = hosts.flatMap { (host, state) ->
        buildHostHomeTree(host, state)
    }.sortedByDescending { it.updatedAt }
    return LazyListKeyUtils.deduplicateByKey(raw) { it.stableListKey }
}

/** Resolves cached [SessionOutputs] for a session [HomeNode] from a per-host cache map. */
internal fun sessionOutputsForNode(
    node: HomeNode,
    outputsByHost: Map<String, Map<String, SessionOutputs>>,
): SessionOutputs? {
    val sessionId = node.session?.id ?: return null
    return outputsByHost[node.host.id]?.get(sessionId)
}

internal fun SessionSummary.isOverviewFailed(): Boolean =
    status == SessionStatus.FAILED ||
        endedReason == LastTurn.Reason.FAILED ||
        endedReason == LastTurn.Reason.LIMIT ||
        endedReason == LastTurn.Reason.CANCELLED

internal fun SessionSummary.isOverviewPlanDone(): Boolean =
    plan != null && plan!!.total > 0 && plan!!.done >= plan!!.total

/** Counts unique Ready-to-deliver items across [hosts] (shared with Home greeting). */
internal fun computeOverviewReadyCount(
    hosts: List<Pair<HostModel, HostUiState>>,
    outputsByHost: Map<String, Map<String, SessionOutputs>> = emptyMap(),
    nowMs: Long = System.currentTimeMillis(),
): Int = computeOverviewReadyCountForNodes(
    nodes = buildOverviewNodes(hosts),
    outputsByHost = outputsByHost,
    nowMs = nowMs,
)

/** Counts unique Ready-to-deliver items from [nodes] using [outputsByHost] and [nowMs]. */
internal fun computeOverviewReadyCountForNodes(
    nodes: List<HomeNode>,
    outputsByHost: Map<String, Map<String, SessionOutputs>> = emptyMap(),
    nowMs: Long = System.currentTimeMillis(),
): Int = LazyListKeyUtils.deduplicateByKey(nodes) { it.stableListKey }.count { node ->
    classifyOverviewBucket(
        node = node,
        outputs = sessionOutputsForNode(node, outputsByHost),
        nowMs = nowMs,
    ) == OverviewBucket.Ready
}

/**
 * Returns true when [node] would fall into [OverviewBucket.Stopped] without [SessionOutputs],
 * meaning non-empty `outputs.artifacts` can promote it to [OverviewBucket.Ready].
 */
internal fun needsOutputsForReadyClassification(
    node: HomeNode,
    nowMs: Long = System.currentTimeMillis(),
): Boolean {
    if (node.needsYou) return false
    if (node.running || node.waitsOnBackground || node.task?.status == TaskStatus.RUNNING) return false
    if (node.task != null) return false
    val session = node.session ?: return false
    if (session.isOverviewFailed()) return false
    if (!session.prs.isNullOrEmpty() || session.pr != null) return false
    if (session.isOverviewPlanDone()) return false
    val recentlyActive = (nowMs - session.updatedAt.toLong()) <= OVERVIEW_RECENTLY_ACTIVE_WINDOW_MS
    if (session.endedReason == LastTurn.Reason.END_TURN && recentlyActive) return false
    return true
}

/** Selects online session nodes within the top-[limit] window whose Ready status depends on `sessions.outputs`. */
internal fun selectOverviewReadyOutputsCandidates(
    nodes: List<HomeNode>,
    nowMs: Long = System.currentTimeMillis(),
    limit: Int = OVERVIEW_OUTPUTS_PREFETCH_LIMIT,
): List<HomeNode> = nodes
    .filter { it.hostState.linkVisual == HostLinkVisual.Online }
    .take(limit)
    .filter { needsOutputsForReadyClassification(it, nowMs) }

/** Returns the earliest epoch timestamp (ms) when a Ready node drops out of Ready due to 24h expiry. */
internal fun nextOverviewReadyExpiryMs(
    nodes: List<HomeNode>,
    outputsByHost: Map<String, Map<String, SessionOutputs>> = emptyMap(),
    nowMs: Long = System.currentTimeMillis(),
): Long? {
    var earliest: Long? = null
    for (node in nodes) {
        if (node.needsYou || node.running || node.waitsOnBackground || node.task != null) continue
        val session = node.session ?: continue
        if (session.endedReason != LastTurn.Reason.END_TURN) continue
        if (session.isOverviewFailed()) continue
        val outputs = sessionOutputsForNode(node, outputsByHost)
        val hasDeliverable = !session.prs.isNullOrEmpty() || session.pr != null ||
            (outputs?.artifacts?.isNotEmpty() == true)
        if (hasDeliverable || session.isOverviewPlanDone()) continue
        val expiryAt = session.updatedAt.toLong() + OVERVIEW_RECENTLY_ACTIVE_WINDOW_MS + 1L
        if (expiryAt > nowMs) {
            earliest = if (earliest == null) expiryAt else minOf(earliest, expiryAt)
        }
    }
    return earliest
}

// ============================================================================
// View 1 · Needs Review unified queue model (Blocking + Bot Delivery + AgentInbox)
// ============================================================================

/** Compact category filter pills shown above Needs Review when total items > 3. */
internal enum class OverviewReviewFilter {
    All,
    Permission,
    Plan,
    Delivery,
    Failure,
}

internal data class OverviewReviewFilterCounts(
    val all: Int,
    val permission: Int,
    val plan: Int,
    val delivery: Int,
    val failure: Int,
) {
    fun countFor(filter: OverviewReviewFilter): Int = when (filter) {
        OverviewReviewFilter.All -> all
        OverviewReviewFilter.Permission -> permission
        OverviewReviewFilter.Plan -> plan
        OverviewReviewFilter.Delivery -> delivery
        OverviewReviewFilter.Failure -> failure
    }
}

/** Semantic tone for row badges in the Review queue. */
internal enum class InboxKindTone {
    Normal,
    Info,
    Risky,
    Destructive,
}

/** One unified item in View 1 (`Needs review`). */
internal sealed interface OverviewReviewItem {
    val key: String
    val host: HostModel
    val hostState: HostUiState
    val group: OverviewDecisionGroup
    val timestampMs: Long

    data class Blocking(
        override val key: String,
        val entry: WaitingRequestEntry,
        override val host: HostModel,
        override val hostState: HostUiState,
        override val timestampMs: Long,
        val deferred: Boolean,
    ) : OverviewReviewItem {
        override val group: OverviewDecisionGroup
            get() = if (isOverviewBlockingWaitingEntry(entry)) {
                classifyOverviewDecisionGroup(OverviewDecisionSource.Blocking)
            } else {
                classifyOverviewDecisionGroup(OverviewDecisionSource.BotDelivery)
            }
    }

    data class BotWorktreeDelivery(
        override val key: String,
        val request: BotRequest,
        val bot: BotView?,
        override val host: HostModel,
        override val hostState: HostUiState,
        override val timestampMs: Long,
    ) : OverviewReviewItem {
        override val group: OverviewDecisionGroup
            get() = classifyOverviewDecisionGroup(OverviewDecisionSource.BotDelivery)
    }

    data class InboxMessage(
        override val key: String,
        val item: AgentInboxItem,
        override val host: HostModel,
        override val hostState: HostUiState,
        val deferred: Boolean,
    ) : OverviewReviewItem {
        override val timestampMs: Long get() = item.createdAtMs
        override val group: OverviewDecisionGroup
            get() = classifyOverviewDecisionGroup(OverviewDecisionSource.Inbox(item.kind))
    }
}

/** Whether [item] matches the active compact [filter] pill. */
internal fun matchesOverviewReviewFilter(
    item: OverviewReviewItem,
    filter: OverviewReviewFilter,
): Boolean {
    if (filter == OverviewReviewFilter.All) return true
    return when (item) {
        is OverviewReviewItem.Blocking -> when (filter) {
            OverviewReviewFilter.Permission -> item.entry.request is ThreadRequest.Permission ||
                item.entry.request is ThreadRequest.FileAccess ||
                item.entry.request is ThreadRequest.BotWorkRequest ||
                item.entry.request is ThreadRequest.SshAccess ||
                item.entry.request is ThreadRequest.SshExec ||
                item.entry.request is ThreadRequest.DeviceAccess ||
                item.entry.request is ThreadRequest.HostAccess ||
                item.entry.request is ThreadRequest.SurfaceAccess
            OverviewReviewFilter.Plan -> item.entry.request is ThreadRequest.PlanApproval ||
                item.entry.request is ThreadRequest.Decision ||
                item.entry.request is ThreadRequest.Questions ||
                item.entry.request is ThreadRequest.WorkflowProposal ||
                item.entry.suggestion != null ||
                item.entry.needItem.kind is NeedItem.Kind.Task
            OverviewReviewFilter.Delivery -> item.entry.request is ThreadRequest.BotDelivery ||
                item.entry.request is ThreadRequest.MarketPublish
            OverviewReviewFilter.Failure -> false
            OverviewReviewFilter.All -> true
        }
        is OverviewReviewItem.BotWorktreeDelivery -> filter == OverviewReviewFilter.Delivery
        is OverviewReviewItem.InboxMessage -> when (filter) {
            OverviewReviewFilter.Failure -> item.item.kind == AgentInboxKind.FAILED
            OverviewReviewFilter.Plan -> item.item.kind == AgentInboxKind.DEFAULT_CHOSEN ||
                (item.item.kind == AgentInboxKind.HAND_OFF && !item.item.options.isNullOrEmpty())
            OverviewReviewFilter.Delivery -> item.item.kind == AgentInboxKind.REPORT ||
                (item.item.kind == AgentInboxKind.HAND_OFF && item.item.options.isNullOrEmpty())
            OverviewReviewFilter.Permission -> false
            OverviewReviewFilter.All -> true
        }
    }
}

/** Computes counts for the compact Review filter pills. */
internal fun countOverviewReviewFilters(items: List<OverviewReviewItem>): OverviewReviewFilterCounts {
    var permission = 0
    var plan = 0
    var delivery = 0
    var failure = 0
    for (item in items) {
        if (matchesOverviewReviewFilter(item, OverviewReviewFilter.Permission)) permission++
        if (matchesOverviewReviewFilter(item, OverviewReviewFilter.Plan)) plan++
        if (matchesOverviewReviewFilter(item, OverviewReviewFilter.Delivery)) delivery++
        if (matchesOverviewReviewFilter(item, OverviewReviewFilter.Failure)) failure++
    }
    return OverviewReviewFilterCounts(
        all = items.size,
        permission = permission,
        plan = plan,
        delivery = delivery,
        failure = failure,
    )
}

/**
 * Builds the 3-tier Review queue (`blocking`, `delivery`, `failure`) across scoped hosts from:
 * 1. Scoped waiting blocking requests (ordered newest-first, deferred at end)
 * 2. Pending Bot worktree deliveries (`isPendingBotWorktreeDelivery`)
 * 3. Open non-blocking `agentInbox` messages (ordered newest-first, `Later`-deferred at end)
 */
internal fun buildOverviewReviewGroups(
    scopedWaitingEntries: List<WaitingRequestEntry>,
    scopedHosts: List<Pair<HostModel, HostUiState>>,
    inboxState: AgentInboxStoreState,
    effectiveHostFilter: String?,
    deferredBlocking: Map<String, Long>,
    nowMs: Long,
): OverviewDecisionGroups<OverviewReviewItem> {
    val hostsById = scopedHosts.associate { it.first.id to it }
    val allItems = mutableListOf<OverviewReviewItem>()

    // Collect pending Bot worktree deliveries first so richer BotRequest metadata wins when
    // both a BotRequest delivery and a thread BotDelivery waiting entry exist for the same id.
    val pendingDeliveriesByHost = scopedHosts.map { (host, state) ->
        Triple(host, state, selectPendingBotWorktreeDeliveries(state.botRequests))
    }
    val pendingBotDeliveryIds = pendingDeliveriesByHost
        .flatMap { (_, _, list) -> list.map { it.id } }
        .toSet()

    // 1. Blocking waiting requests (excluding BotDelivery entries already represented below)
    val orderedBlocking = orderBlockingDecisionItems(
        items = scopedWaitingEntries.filter { entry ->
            val botDelId = (entry.request as? ThreadRequest.BotDelivery)?.entry?.requestId
            botDelId == null || botDelId !in pendingBotDeliveryIds
        },
        deferredAt = deferredBlocking,
        keyOf = { "blocking:${it.id}" },
        askedAtOf = { it.askedAt.toLong() },
    )
    for (entry in orderedBlocking) {
        val key = "blocking:${entry.id}"
        allItems.add(
            OverviewReviewItem.Blocking(
                key = key,
                entry = entry,
                host = entry.host,
                hostState = entry.hostState,
                timestampMs = entry.askedAt.toLong(),
                deferred = deferredBlocking.containsKey(key),
            ),
        )
    }

    // 2. Pending Bot worktree deliveries
    for ((host, state, pendingDeliveries) in pendingDeliveriesByHost) {
        for (req in pendingDeliveries) {
            val reportedAt = (req.delivery?.reportedAt ?: req.endedAt ?: req.updatedAt).toLong()
            allItems.add(
                OverviewReviewItem.BotWorktreeDelivery(
                    key = "bot_delivery:${host.id}/${req.id}",
                    request = req,
                    bot = state.bot(req.botId),
                    host = host,
                    hostState = state,
                    timestampMs = reportedAt,
                ),
            )
        }
    }

    // 3. Open non-blocking agentInbox items
    val openInbox = selectOpenAgentInboxItems(
        state = inboxState,
        nowMs = nowMs,
        hostFilter = effectiveHostFilter,
    )
    for (hosted in openInbox) {
        val (host, state) = hostsById[hosted.hostId] ?: continue
        val laterAt = hosted.item.laterAt
        val deferred = laterAt != null && laterAt > nowMs.toDouble()
        allItems.add(
            OverviewReviewItem.InboxMessage(
                key = "inbox:${hosted.compositeKey}",
                item = hosted.item,
                host = host,
                hostState = state,
                deferred = deferred,
            ),
        )
    }

    return groupOverviewDecisions(allItems) { it.group }
}

/**
 * Returns true when a blocking row can be checked in batch Select mode:
 * only safe permissions belonging to a non-Bot session that offer an allow action, and whose row
 * says all they would do. The others are opened and answered one by one.
 */
internal fun isInboxEntryBatchEligible(entry: WaitingRequestEntry): Boolean {
    if (entry.sessionId == null) return false
    if (entry.needItem.kind is NeedItem.Kind.BotMain) return false
    if ((entry.needItem.kind as? NeedItem.Kind.Session)?.summary?.let { it.isBotWork || it.isBotMain } == true) return false
    val req = entry.request as? ThreadRequest.Permission ?: return false
    if (!isBatchSelectablePermission(req.permission, req.tool.toolKind)) return false
    if (!buildPermissionRequestPresentation(req).fitsOneLine) return false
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

/** Render-ready presentation for one review item row in View 1. */
internal data class OverviewReviewRowPresentation(
    val key: String,
    val title: String,
    val isTitleMono: Boolean,
    val kindLabel: String,
    val kindTone: InboxKindTone,
    val sourceLabel: String,
    val projectLabel: String?,
    val hostName: String,
    val hostPlatform: String?,
    val showHost: Boolean,
    val timestampMs: Long,
    val unread: Boolean,
    val deferred: Boolean,
    val batchEligible: Boolean,
    val failureMessage: String?,
)

internal fun buildReviewRowPresentation(
    item: OverviewReviewItem,
    allHostStates: Map<String, HostUiState>,
    snapshot: RequestStore.Snapshot,
    answersByHost: Map<String, Map<String, SessionAnswers>>,
    showHost: Boolean,
): OverviewReviewRowPresentation = when (item) {
    is OverviewReviewItem.Blocking -> {
        val entry = item.entry
        val (title, isMono) = resolveInboxRowTitle(entry, snapshot)
        val (kindLabel, kindTone) = resolveInboxRowKind(entry)
        val sessionAnswers = entry.sessionId?.let { answersByHost[entry.host.id]?.get(it) } ?: SessionAnswers()
        val failure = entry.request?.let { sessionAnswers.failure(it) }
        val projectPath = entry.needItem.folder
        OverviewReviewRowPresentation(
            key = item.key,
            title = title,
            isTitleMono = isMono,
            kindLabel = kindLabel,
            kindTone = kindTone,
            sourceLabel = entry.needItem.name(allHostStates),
            projectLabel = projectPath?.takeIf { it.isNotBlank() }?.let { entry.hostState.projectName(it) },
            hostName = entry.hostState.name,
            hostPlatform = entry.hostState.platform,
            showHost = showHost,
            timestampMs = item.timestampMs,
            unread = false,
            deferred = item.deferred,
            batchEligible = isInboxEntryBatchEligible(entry),
            failureMessage = failure,
        )
    }
    is OverviewReviewItem.BotWorktreeDelivery -> {
        val req = item.request
        val projName = req.projectName.ifBlank { item.hostState.projectName(req.projectPath) }
        val stuck = req.delivery?.stuck != null
        val title = req.delivery?.summary?.takeIf { it.isNotBlank() }
            ?: if (stuck) {
                KettuStrings.tf("%@ delivery stopped short", projName)
            } else {
                KettuStrings.tf("%@ worktree ready to deliver", projName)
            }
        OverviewReviewRowPresentation(
            key = item.key,
            title = title,
            isTitleMono = false,
            kindLabel = KettuStrings.t("Bot delivery"),
            kindTone = if (stuck) InboxKindTone.Risky else InboxKindTone.Info,
            sourceLabel = item.bot?.name ?: KettuStrings.t("Bot"),
            projectLabel = projName,
            hostName = item.hostState.name,
            hostPlatform = item.hostState.platform,
            showHost = showHost,
            timestampMs = item.timestampMs,
            unread = false,
            deferred = false,
            batchEligible = false,
            failureMessage = null,
        )
    }
    is OverviewReviewItem.InboxMessage -> {
        val msg = item.item
        val bot = msg.botId?.let { item.hostState.bot(it) }
        val source = bot?.name
            ?: msg.agentName?.takeIf { it.isNotBlank() }
            ?: msg.agentId?.let { item.hostState.agentName(it) }
            ?: msg.taskTitle.takeIf { it.isNotBlank() }
            ?: KettuStrings.t("Agent")
        val (kindLabel, kindTone) = when (msg.kind) {
            AgentInboxKind.HAND_OFF -> KettuStrings.t("Your turn (overview)") to InboxKindTone.Info
            AgentInboxKind.DEFAULT_CHOSEN -> KettuStrings.t("Picked a default") to InboxKindTone.Info
            AgentInboxKind.REPORT -> KettuStrings.t("Report (overview)") to InboxKindTone.Normal
            AgentInboxKind.FAILED -> KettuStrings.t("Failed (overview)") to InboxKindTone.Destructive
        }
        OverviewReviewRowPresentation(
            key = item.key,
            title = msg.title,
            isTitleMono = false,
            kindLabel = kindLabel,
            kindTone = kindTone,
            sourceLabel = source,
            projectLabel = msg.projectPath?.takeIf { it.isNotBlank() }?.let { item.hostState.projectName(it) },
            hostName = item.hostState.name,
            hostPlatform = item.hostState.platform,
            showHost = showHost,
            timestampMs = item.timestampMs,
            unread = msg.unread,
            deferred = item.deferred,
            batchEligible = false,
            failureMessage = null,
        )
    }
}

internal fun resolveInboxRowTitle(
    entry: WaitingRequestEntry,
    snapshot: RequestStore.Snapshot,
): Pair<String, Boolean> {
    return when (val req = entry.request) {
        is ThreadRequest.Permission -> {
            buildPermissionRequestPresentation(req).line to (req.tool.toolKind == ToolEntry.Kind.EXECUTE)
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
        is ThreadRequest.FileAccess -> {
            requestHeadline(req, entry.hostState.name) to false
        }
        else -> waitingEntrySummaryLine(entry, snapshot) to false
    }
}

internal fun resolveInboxRowKind(entry: WaitingRequestEntry): Pair<String, InboxKindTone> {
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
        is ThreadRequest.FileAccess -> KettuStrings.t("File access") to InboxKindTone.Normal
        is ThreadRequest.PlanApproval -> KettuStrings.t("Confirm plan") to InboxKindTone.Normal
        is ThreadRequest.WorkflowProposal -> KettuStrings.t("Workflow") to InboxKindTone.Normal
        is ThreadRequest.BotDelivery -> KettuStrings.t("Bot delivery") to InboxKindTone.Info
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
            is NeedItem.Kind.BotMain -> KettuStrings.t("Bot") to InboxKindTone.Normal
            else -> KettuStrings.t("Request") to InboxKindTone.Normal
        }
        else -> KettuStrings.t("Request") to InboxKindTone.Normal
    }
}

// ============================================================================
// View 2 · Panorama Live Jobs & Recent 24h Deliveries
// ============================================================================

internal enum class OverviewLiveJobKind {
    Workflow,
    Bot,
    Session,
    Routine,
}

internal enum class OverviewLiveJobState {
    NeedsYou,
    Running,
    /** Replied, while background tasks go on. */
    Background,
    Paused,
}

internal data class OverviewLiveJob(
    val id: String,
    val kind: OverviewLiveJobKind,
    val host: HostModel,
    val hostState: HostUiState,
    val targetId: String,
    val sessionId: String?,
    val runId: String?,
    val botId: String?,
    val agentId: String?,
    val taskId: String?,
    val projectPath: String,
    val projectLabel: String,
    val title: String,
    val stepBadge: String,
    val statusLine: String,
    val startedAtMs: Long,
    val state: OverviewLiveJobState,
    val canStop: Boolean,
    val canResume: Boolean,
    val taskBranch: String? = null,
)

/** The jobs at work now, without the ones that wait for an answer, wait on background tasks or are paused. */
internal fun runningLiveJobs(jobs: List<OverviewLiveJob>): List<OverviewLiveJob> =
    jobs.filter { it.state == OverviewLiveJobState.Running }

/** Projects all currently running / waiting / paused jobs across scoped hosts for Panorama & queue footer. */
internal fun buildOverviewLiveJobs(
    scopedHosts: List<Pair<HostModel, HostUiState>>,
    routinesByHost: Map<String, List<Routine>>,
): List<OverviewLiveJob> {
    val out = mutableListOf<OverviewLiveJob>()
    val seenSessions = HashSet<String>()

    for ((host, state) in scopedHosts) {
        // 1. Active Bot dispatches
        for (req in state.botRequests) {
            if (req.archivedAt != null) continue
            val isLive = req.status == BotRequestStatus.Running ||
                req.status == BotRequestStatus.Queued ||
                req.status == BotRequestStatus.Received
            if (!isLive) continue
            val bot = state.bot(req.botId)
            val sid = req.sessionId
            if (sid != null) seenSessions.add("${host.id}/$sid")
            out.add(
                OverviewLiveJob(
                    id = "botreq:${host.id}/${req.id}",
                    kind = OverviewLiveJobKind.Bot,
                    host = host,
                    hostState = state,
                    targetId = req.id,
                    sessionId = sid,
                    runId = null,
                    botId = req.botId,
                    agentId = req.agentId,
                    taskId = null,
                    projectPath = req.projectPath,
                    projectLabel = req.projectName.ifBlank { state.projectName(req.projectPath) },
                    title = req.title.ifBlank { bot?.name ?: KettuStrings.t("Bot") },
                    stepBadge = bot?.name ?: KettuStrings.t("Bot"),
                    statusLine = KettuStrings.t("Working"),
                    startedAtMs = state.phoneTime(req.startedAt ?: req.updatedAt).toLong(),
                    state = OverviewLiveJobState.Running,
                    canStop = sid != null,
                    canResume = false,
                ),
            )
        }

        // 2. Running workflow tasks
        for (task in state.tasks) {
            if (task.archivedAt != null || task.status != TaskStatus.RUNNING) continue
            val done = task.steps.count { it.state == StepState.DONE }
            val total = task.steps.size
            val front = task.steps.firstOrNull {
                it.state == StepState.NEEDS_YOU || it.state == StepState.RUNNING || it.state == StepState.ERROR
            } ?: task.steps.firstOrNull { it.state != StepState.DONE }
            for (s in task.steps) {
                s.sessionId?.let { seenSessions.add("${host.id}/$it") }
            }
            val jobState = when {
                task.error -> OverviewLiveJobState.Paused
                task.needsYou -> OverviewLiveJobState.NeedsYou
                else -> OverviewLiveJobState.Running
            }
            val stepProgress = if (total > 0) "$done/$total" else null
            out.add(
                OverviewLiveJob(
                    id = "task:${host.id}/${task.id}",
                    kind = OverviewLiveJobKind.Workflow,
                    host = host,
                    hostState = state,
                    targetId = task.id,
                    sessionId = front?.sessionId,
                    runId = null,
                    botId = null,
                    agentId = front?.agentId,
                    taskId = task.id,
                    projectPath = task.projectPath,
                    projectLabel = state.projectName(task.projectPath),
                    title = task.title.ifBlank { task.workflowName },
                    stepBadge = if (stepProgress != null) {
                        "${KettuStrings.t("Workflow")} · $stepProgress"
                    } else {
                        KettuStrings.t("Workflow")
                    },
                    statusLine = front?.name?.takeIf { it.isNotBlank() } ?: when (jobState) {
                        OverviewLiveJobState.NeedsYou -> KettuStrings.t("Needs you")
                        OverviewLiveJobState.Paused -> KettuStrings.t("Paused")
                        OverviewLiveJobState.Running, OverviewLiveJobState.Background -> KettuStrings.t("Working")
                    },
                    startedAtMs = state.phoneTime(task.createdAt.takeIf { it > 0.0 } ?: task.updatedAt).toLong(),
                    state = jobState,
                    canStop = jobState == OverviewLiveJobState.Running,
                    canResume = false,
                    taskBranch = task.branch?.takeIf { it.isNotBlank() },
                ),
            )
        }

        // 3. Active sessions (waiting, running, starting, interrupted)
        for (summary in state.sessions) {
            if (summary.prepared != null || state.isSessionArchived(summary.id)) continue
            if (summary.origin == sh.kettu.kit.model.SessionOrigin.SUBAGENT) continue
            val composite = "${host.id}/${summary.id}"
            if (composite in seenSessions) continue
            val waiting = summary.permissionCount > 0 || summary.status == SessionStatus.AWAITING_PERMISSION
            val running = summary.work == SessionWork.Running
            val background = !waiting && summary.waitsForTasks
            val paused = !waiting && !running && !background && summary.isInterrupted
            if (!waiting && !running && !background && !paused) continue
            seenSessions.add(composite)
            val isBot = summary.isBotMain || summary.isBotWork
            val bot = summary.bot?.botId?.let { state.bot(it) }
            val jobState = when {
                waiting -> OverviewLiveJobState.NeedsYou
                running -> OverviewLiveJobState.Running
                background -> OverviewLiveJobState.Background
                else -> OverviewLiveJobState.Paused
            }
            out.add(
                OverviewLiveJob(
                    id = "session:$composite",
                    kind = if (isBot) OverviewLiveJobKind.Bot else OverviewLiveJobKind.Session,
                    host = host,
                    hostState = state,
                    targetId = summary.id,
                    sessionId = summary.id,
                    runId = null,
                    botId = summary.bot?.botId,
                    agentId = summary.agentId,
                    taskId = summary.task?.taskId,
                    projectPath = summary.projectPath,
                    projectLabel = if (summary.scratch) KettuStrings.t("No project") else state.projectName(summary.projectPath),
                    title = bot?.name?.let { bName ->
                        val base = summary.displayTitle
                        if (base.startsWith(bName)) base else "$bName · $base"
                    } ?: summary.displayTitle,
                    stepBadge = if (isBot) KettuStrings.t("Bot") else KettuStrings.t("Session"),
                    statusLine = when (jobState) {
                        OverviewLiveJobState.NeedsYou -> KettuStrings.t("Needs you")
                        OverviewLiveJobState.Paused -> KettuStrings.t("Paused")
                        OverviewLiveJobState.Background -> BackgroundWords.of(summary).orEmpty()
                        OverviewLiveJobState.Running -> summary.plan?.current?.text?.takeIf { it.isNotBlank() }
                            ?: KettuStrings.t("Working")
                    },
                    startedAtMs = state.phoneTime(summary.turnStartedAt ?: summary.updatedAt).toLong(),
                    state = jobState,
                    canStop = summary.status.isRunning,
                    canResume = paused,
                ),
            )
        }

        // 4. Running routines not already represented by their session
        for (routine in routinesByHost[host.id].orEmpty()) {
            val run = routine.activeRun ?: continue
            if (!run.status.isActive) continue
            val sid = run.sessionId
            if (sid != null && "${host.id}/$sid" in seenSessions) continue
            out.add(
                OverviewLiveJob(
                    id = "routine:${host.id}/${routine.id}:${run.id}",
                    kind = OverviewLiveJobKind.Routine,
                    host = host,
                    hostState = state,
                    targetId = routine.id,
                    sessionId = sid,
                    runId = run.id,
                    botId = routine.botId,
                    agentId = routine.agentId,
                    taskId = null,
                    projectPath = routine.projectPath.orEmpty(),
                    projectLabel = routine.projectPath?.takeIf { it.isNotBlank() }?.let { state.projectName(it) }
                        ?: KettuStrings.t("No project"),
                    title = routine.name.ifBlank { KettuStrings.t("Routine") },
                    stepBadge = KettuStrings.t("Routine"),
                    statusLine = KettuStrings.t("Working"),
                    startedAtMs = state.phoneTime(run.startedAt ?: routine.updatedAt).toLong(),
                    state = OverviewLiveJobState.Running,
                    canStop = true,
                    canResume = false,
                ),
            )
        }
    }

    val stateRank: (OverviewLiveJobState) -> Int = {
        when (it) {
            OverviewLiveJobState.NeedsYou -> 0
            OverviewLiveJobState.Running -> 1
            OverviewLiveJobState.Background -> 2
            OverviewLiveJobState.Paused -> 3
        }
    }
    return out.sortedWith(
        compareBy<OverviewLiveJob> { stateRank(it.state) }
            .thenByDescending { it.startedAtMs }
            .thenBy { it.id },
    )
}

/** One read-only recent delivery entry (PR, completed workflow task, or completed Bot delivery) within 24h. */
internal data class OverviewDeliveryRow(
    val key: String,
    val hostId: String,
    val kind: Kind,
    val state: State,
    val title: String,
    val repoLabel: String,
    val numberLabel: String?,
    val statsLabel: String?,
    val ciFailing: Boolean,
    val atMs: Long,
    val url: String? = null,
    val sessionId: String? = null,
    val taskId: String? = null,
    val botId: String? = null,
) {
    enum class Kind { PR, TASK, BOT }
    enum class State { MERGED, OPEN, DRAFT, DONE }
}

/** Builds the read-only last-24h delivery wall across scoped hosts (capped at 6 entries). */
internal fun buildRecentDeliveries24h(
    scopedHosts: List<Pair<HostModel, HostUiState>>,
    nowMs: Long,
): List<OverviewDeliveryRow> {
    val cutoff = (nowMs - OVERVIEW_RECENTLY_ACTIVE_WINDOW_MS).toDouble()
    val rows = mutableListOf<OverviewDeliveryRow>()
    val seenUrls = HashSet<String>()

    for ((host, state) in scopedHosts) {
        // 1. Pull requests from active sessions in the last 24h
        for (summary in state.sessions) {
            if (summary.prepared != null || state.isSessionArchived(summary.id)) continue
            if (summary.updatedAt < cutoff) continue
            val prs = summary.prs.orEmpty()
            for (pr in prs) {
                if (!seenUrls.add(pr.url)) continue
                val prState = when (pr.state?.lowercase()) {
                    "merged" -> OverviewDeliveryRow.State.MERGED
                    "draft" -> OverviewDeliveryRow.State.DRAFT
                    else -> OverviewDeliveryRow.State.OPEN
                }
                rows.add(
                    OverviewDeliveryRow(
                        key = "pr:${pr.url}",
                        hostId = host.id,
                        kind = OverviewDeliveryRow.Kind.PR,
                        state = prState,
                        title = summary.title?.takeIf { it.isNotBlank() } ?: "${pr.owner}/${pr.repo} #${pr.number}",
                        repoLabel = pr.repo,
                        numberLabel = "#${pr.number}",
                        statsLabel = null,
                        ciFailing = pr.failing == true,
                        atMs = summary.updatedAt.toLong(),
                        url = pr.url,
                        sessionId = summary.id,
                    ),
                )
            }
            val singlePr = summary.pr
            if (prs.isEmpty() && singlePr != null && seenUrls.add(singlePr.url)) {
                val prState = when (singlePr.state.lowercase()) {
                    "merged" -> OverviewDeliveryRow.State.MERGED
                    "draft" -> OverviewDeliveryRow.State.DRAFT
                    else -> OverviewDeliveryRow.State.OPEN
                }
                rows.add(
                    OverviewDeliveryRow(
                        key = "pr:${singlePr.url}",
                        hostId = host.id,
                        kind = OverviewDeliveryRow.Kind.PR,
                        state = prState,
                        title = summary.displayTitle,
                        repoLabel = state.projectName(summary.projectPath),
                        numberLabel = "#${singlePr.number}",
                        statsLabel = null,
                        ciFailing = false,
                        atMs = summary.updatedAt.toLong(),
                        url = singlePr.url,
                        sessionId = summary.id,
                    ),
                )
            }
        }

        // 2. Completed workflow tasks in the last 24h
        for (task in state.tasks) {
            if (task.archivedAt != null || task.status != TaskStatus.DONE) continue
            if (task.updatedAt < cutoff) continue
            rows.add(
                OverviewDeliveryRow(
                    key = "task:${host.id}/${task.id}",
                    hostId = host.id,
                    kind = OverviewDeliveryRow.Kind.TASK,
                    state = OverviewDeliveryRow.State.DONE,
                    title = task.title,
                    repoLabel = task.workflowName.ifBlank { state.projectName(task.projectPath) },
                    numberLabel = null,
                    statsLabel = KettuStrings.t("Task completed"),
                    ciFailing = false,
                    atMs = task.updatedAt.toLong(),
                    taskId = task.id,
                ),
            )
        }

        // 3. Completed Bot deliveries in the last 24h (excluding worktrees still pending decision)
        for (req in state.botRequests) {
            if (req.archivedAt != null || req.status != BotRequestStatus.Delivered) continue
            if (isPendingBotWorktreeDelivery(req)) continue
            val at = req.delivery?.reportedAt ?: req.endedAt ?: req.updatedAt
            if (at < cutoff) continue
            val prNum = req.delivery?.prNumber
            val merged = req.delivery?.isMerged == true
            val stats = req.delivery?.let { d ->
                if (d.added != null || d.removed != null) "+${d.added ?: 0} −${d.removed ?: 0}" else null
            } ?: KettuStrings.t("Bot delivered")
            rows.add(
                OverviewDeliveryRow(
                    key = "bot:${host.id}/${req.id}",
                    hostId = host.id,
                    kind = OverviewDeliveryRow.Kind.BOT,
                    state = when {
                        merged -> OverviewDeliveryRow.State.MERGED
                        prNum != null -> OverviewDeliveryRow.State.OPEN
                        else -> OverviewDeliveryRow.State.DONE
                    },
                    title = req.delivery?.summary?.takeIf { it.isNotBlank() } ?: req.title,
                    repoLabel = req.projectName.ifBlank { state.projectName(req.projectPath) },
                    numberLabel = prNum?.let { "#$it" },
                    statsLabel = stats,
                    ciFailing = false,
                    atMs = at.toLong(),
                    sessionId = req.sessionId,
                    botId = req.botId,
                ),
            )
        }
    }

    return rows.sortedByDescending { it.atMs }.take(6)
}

// ============================================================================
// View 3 · Resolved History entries
// ============================================================================

internal sealed interface OverviewResolvedEntry {
    val key: String
    val hostId: String
    val atMs: Long

    data class InboxMessage(
        override val key: String,
        override val hostId: String,
        val host: HostModel,
        val hostState: HostUiState,
        val item: AgentInboxItem,
        override val atMs: Long,
    ) : OverviewResolvedEntry

    data class DoneBlocking(
        override val key: String,
        override val hostId: String,
        val hostState: HostUiState?,
        val record: DoneBlockingRecord,
        override val atMs: Long,
    ) : OverviewResolvedEntry
}

internal fun buildOverviewResolvedEntries(
    scopedHosts: List<Pair<HostModel, HostUiState>>,
    inboxState: AgentInboxStoreState,
    recentDoneBlocking: List<DoneBlockingRecord>,
    effectiveHostFilter: String?,
): List<OverviewResolvedEntry> {
    val hostsById = scopedHosts.associate { it.first.id to it }
    val out = mutableListOf<OverviewResolvedEntry>()

    for (hosted in selectDoneAgentInboxItems(inboxState, hostFilter = effectiveHostFilter)) {
        val (host, state) = hostsById[hosted.hostId] ?: continue
        val at = hosted.item.done?.atMs ?: hosted.item.updatedAtMs
        out.add(
            OverviewResolvedEntry.InboxMessage(
                key = "done_inbox:${hosted.compositeKey}",
                hostId = hosted.hostId,
                host = host,
                hostState = state,
                item = hosted.item,
                atMs = at,
            ),
        )
    }

    for (record in recentDoneBlocking) {
        if (effectiveHostFilter != null && record.hostId != effectiveHostFilter) continue
        out.add(
            OverviewResolvedEntry.DoneBlocking(
                key = "done_blocking:${record.key}",
                hostId = record.hostId,
                hostState = hostsById[record.hostId]?.second,
                record = record,
                atMs = record.answeredAtMs,
            ),
        )
    }

    return out.sortedByDescending { it.atMs }
}

// ============================================================================
// On-demand System Alert derivation (0dp when healthy)
// ============================================================================

internal enum class OverviewAlertTone { Warning, Danger }

internal sealed interface OverviewAlertAction {
    data class OpenAgents(val hostId: String, val agentId: String?) : OverviewAlertAction
    data class ReconnectHosts(val hostIds: List<String>) : OverviewAlertAction
    data object OpenUsage : OverviewAlertAction
    data class OpenHostUpdate(val hostId: String) : OverviewAlertAction
    data object OpenAppUpdate : OverviewAlertAction
}

internal data class OverviewAlertItem(
    val id: String,
    val tone: OverviewAlertTone,
    val text: String,
    val actionLabel: String,
    val action: OverviewAlertAction,
)

/**
 * Pure alert selector matching desktop `OverviewAlertStrip`:
 * returns an empty list when healthy so the alert strip renders 0dp.
 */
internal fun computeOverviewSystemAlerts(
    scopedHosts: List<Pair<HostModel, HostUiState>>,
    routinesByHost: Map<String, List<Routine>>,
    dismissedAlertIds: Set<String>,
    nowMs: Long,
    appUpdateReadyVersion: String? = null,
    formatResetShort: (resetsAtMs: Double, nowMs: Double) -> String = { _, _ -> "" },
): List<OverviewAlertItem> {
    val alerts = mutableListOf<OverviewAlertItem>()

    // 1. Agents needing sign-in on online hosts
    val signInNeeded = mutableListOf<Pair<String, AgentStatus>>()
    for ((host, state) in scopedHosts) {
        if (state.effectiveLinkVisual(nowMs) != HostLinkVisual.Online) continue
        for (agent in state.agents) {
            if (agent.registered == false || agent.disabled == true) continue
            if (agent.signIn == "required") {
                signInNeeded.add(host.id to agent)
            }
        }
    }
    if (signInNeeded.isNotEmpty()) {
        val ids = signInNeeded.joinToString(",") { "${it.first}:${it.second.id}" }
        val text = if (signInNeeded.size == 1) {
            KettuStrings.tf("%@ needs you to sign in again", signInNeeded.first().second.name)
        } else {
            KettuStrings.tf("%lld agents need you to sign in again", signInNeeded.size.toLong())
        }
        val firstHostId = signInNeeded.first().first
        val singleAgentId = if (signInNeeded.size == 1) signInNeeded.first().second.id else null
        alerts.add(
            OverviewAlertItem(
                id = "sign-in:$ids",
                tone = OverviewAlertTone.Warning,
                text = text,
                actionLabel = KettuStrings.t("Sign in"),
                action = OverviewAlertAction.OpenAgents(firstHostId, singleAgentId),
            ),
        )
    }

    // 2. Offline hosts with waiting/running sessions, active tasks, or enabled/active routines
    val offlineWithWork = scopedHosts.filter { (host, state) ->
        if (state.effectiveLinkVisual(nowMs) == HostLinkVisual.Online) return@filter false
        val hasSessionWork = state.sessions.any { s ->
            s.prepared == null && !state.isSessionArchived(s.id) &&
                (s.permissionCount > 0 || s.status.isRunning || s.status == SessionStatus.AWAITING_PERMISSION || s.isInterrupted)
        }
        val hasTaskWork = state.tasks.any { t -> t.archivedAt == null && t.status == TaskStatus.RUNNING }
        val hasRoutineWork = routinesByHost[host.id].orEmpty().any { r ->
            r.enabled || r.activeRun?.status?.isActive == true
        }
        hasSessionWork || hasTaskWork || hasRoutineWork
    }
    if (offlineWithWork.isNotEmpty()) {
        val ids = offlineWithWork.joinToString(",") { it.first.id }
        val text = if (offlineWithWork.size == 1) {
            KettuStrings.tf("%@ is offline with work waiting", offlineWithWork.first().second.name)
        } else {
            KettuStrings.tf("%lld paired computers are offline with work waiting", offlineWithWork.size.toLong())
        }
        alerts.add(
            OverviewAlertItem(
                id = "host-offline:$ids",
                tone = OverviewAlertTone.Warning,
                text = text,
                actionLabel = KettuStrings.t("Reconnect"),
                action = OverviewAlertAction.ReconnectHosts(offlineWithWork.map { it.first.id }),
            ),
        )
    }

    // 3. Plan quota >= 85% or reached across scoped hosts
    val planSnapshots = scopedHosts.map { (host, state) ->
        HostPlanSnapshot(hostId = host.id, agents = state.agents)
    }
    val fullest: FullestPlanLimit? = pickFullestPlanLimit(
        hosts = planSnapshots,
        nowMs = nowMs.toDouble(),
    )
    val quota = fullest?.summary?.lead?.window
    if (fullest != null && quota != null && (quota.reached || quota.percent >= OVERVIEW_QUOTA_ALERT_PERCENT)) {
        val pct = quota.percent
        val bucket = if (pct >= 100) "max" else (pct / 5).toString()
        val subject = planPoolSubject(fullest.label, fullest.summary.lead)
        val resetText = quota.limit.resetsAt
            ?.let { formatResetShort(it, nowMs.toDouble()) }
            ?.takeIf { it.isNotBlank() }
        val text = when {
            quota.reached -> planUsedUpText(fullest)
            resetText != null -> KettuStrings.tf("%@ plan limit at %lld%% (resets in %@)", subject, pct.toLong(), resetText)
            else -> KettuStrings.tf("%@ plan limit at %lld%%", subject, pct.toLong())
        }
        // A dismissed alert about one pool must not hide the one about the whole plan.
        val scope = if (fullest.summary.usedUp) "" else ":pool"
        alerts.add(
            OverviewAlertItem(
                id = "quota:${fullest.label}:${quota.limit.window}:$bucket$scope",
                tone = if (quota.reached || pct >= 95) OverviewAlertTone.Danger else OverviewAlertTone.Warning,
                text = text,
                actionLabel = KettuStrings.t("View usage"),
                action = OverviewAlertAction.OpenUsage,
            ),
        )
    }

    // 4. Downloaded Kettu update ready (host or Android app)
    val hostUpdateReady = scopedHosts.firstNotNullOfOrNull { (host, state) ->
        val ready = (state.updateStatus?.state as? HostUpdateStatus.State.Ready)
            ?.takeIf { it.version.isNotBlank() && state.updateStatus?.dismissed != it.version }
            ?.version
            ?: state.updateReadyVersion?.takeIf { it.isNotBlank() }
        ready?.let { host.id to it }
    }
    if (appUpdateReadyVersion != null) {
        alerts.add(
            OverviewAlertItem(
                id = "app-update:$appUpdateReadyVersion",
                tone = OverviewAlertTone.Warning,
                text = KettuStrings.tf("Kettu %@ is ready to install", appUpdateReadyVersion),
                actionLabel = KettuStrings.t("Install update"),
                action = OverviewAlertAction.OpenAppUpdate,
            ),
        )
    } else if (hostUpdateReady != null) {
        alerts.add(
            OverviewAlertItem(
                id = "host-update:${hostUpdateReady.first}:${hostUpdateReady.second}",
                tone = OverviewAlertTone.Warning,
                text = KettuStrings.tf("Kettu %@ is ready to install", hostUpdateReady.second),
                actionLabel = KettuStrings.t("Install update"),
                action = OverviewAlertAction.OpenHostUpdate(hostUpdateReady.first),
            ),
        )
    }

    return alerts.filterNot { it.id in dismissedAlertIds }
}

// ============================================================================
// Context Preview Sheet pure extraction (Diff files + Recent thread messages)
// ============================================================================

internal enum class OverviewContextTab {
    Diff,
    Artifact,
    Thread,
}

internal data class OverviewContextSubject(
    val host: HostModel,
    val hostState: HostUiState,
    val sessionId: String?,
    val taskId: String?,
    val projectPath: String,
    val extraArtifacts: List<AgentInboxArtifact> = emptyList(),
    val delivery: BotDelivery? = null,
    val focusEntryId: String? = null,
)

internal data class OverviewParsedDiffLine(
    val kind: DiffLine.Kind,
    val text: String,
)

internal data class OverviewParsedDiffFile(
    val path: String,
    val displayPath: String,
    val added: Int,
    val removed: Int,
    val lines: List<OverviewParsedDiffLine>,
)

internal data class OverviewRecentMessage(
    val id: String,
    val isUser: Boolean,
    val text: String,
    val atMs: Long?,
)

private const val MAX_CONTEXT_DIFF_FILES = 12
private const val MAX_CONTEXT_DIFF_LINES_PER_FILE = 40
private const val MAX_CONTEXT_THREAD_MESSAGES = 10

internal fun relativeDisplayPath(path: String, projectPath: String): String {
    if (projectPath.isBlank()) return path
    val normalizedProject = projectPath.trimEnd('/', '\\')
    return when {
        path.startsWith("$normalizedProject/") -> path.removePrefix("$normalizedProject/")
        path.startsWith("$normalizedProject\\") -> path.removePrefix("$normalizedProject\\")
        else -> path
    }
}

/** Extracts diff files from a loaded [ThreadState] (focus entry first, then newest tool entries). */
internal fun extractOverviewDiffFiles(
    state: ThreadState?,
    projectPath: String,
    focusEntryId: String? = null,
): List<OverviewParsedDiffFile> {
    if (state == null) return emptyList()
    val byPath = LinkedHashMap<String, OverviewParsedDiffFile>()

    fun inspectEntry(entry: ThreadEntry) {
        if (entry !is ThreadEntry.Tool) return
        val tool = entry.entry
        for (content in tool.content) {
            if (content !is ToolContent.Diff) continue
            val lineDiff = content.computeLineDiff(context = 2)
            val parsedLines = lineDiff.lines
                .take(MAX_CONTEXT_DIFF_LINES_PER_FILE)
                .map { dl ->
                    val prefix = when (dl.kind) {
                        DiffLine.Kind.ADDED -> "+"
                        DiffLine.Kind.REMOVED -> "-"
                        DiffLine.Kind.CONTEXT -> " "
                    }
                    OverviewParsedDiffLine(kind = dl.kind, text = "$prefix${dl.text}")
                }
            val display = relativeDisplayPath(content.path, projectPath)
            val existing = byPath[content.path]
            if (existing != null) {
                val mergedLines = if (existing.lines.size < MAX_CONTEXT_DIFF_LINES_PER_FILE) {
                    existing.lines + parsedLines.take(MAX_CONTEXT_DIFF_LINES_PER_FILE - existing.lines.size)
                } else {
                    existing.lines
                }
                byPath[content.path] = existing.copy(
                    added = existing.added + lineDiff.insertions,
                    removed = existing.removed + lineDiff.deletions,
                    lines = mergedLines,
                )
            } else {
                byPath[content.path] = OverviewParsedDiffFile(
                    path = content.path,
                    displayPath = display,
                    added = lineDiff.insertions,
                    removed = lineDiff.deletions,
                    lines = parsedLines,
                )
            }
        }
        if (tool.toolKind == ToolEntry.Kind.EDIT || tool.toolKind == ToolEntry.Kind.DELETE) {
            for (loc in tool.locations) {
                if (byPath.containsKey(loc.path)) continue
                byPath[loc.path] = OverviewParsedDiffFile(
                    path = loc.path,
                    displayPath = relativeDisplayPath(loc.path, projectPath),
                    added = 0,
                    removed = 0,
                    lines = emptyList(),
                )
            }
        }
    }

    val entries = state.entries
    if (!focusEntryId.isNullOrBlank()) {
        entries.firstOrNull { it.id == focusEntryId }?.let(::inspectEntry)
    }
    for (i in entries.lastIndex downTo 0) {
        if (byPath.size >= MAX_CONTEXT_DIFF_FILES) break
        val entry = entries[i]
        if (entry.id == focusEntryId) continue
        inspectEntry(entry)
    }
    return byPath.values.take(MAX_CONTEXT_DIFF_FILES)
}

/** Extracts the last user & agent text messages from a [ThreadState] for the Context sheet. */
internal fun extractOverviewRecentMessages(state: ThreadState?): List<OverviewRecentMessage> {
    if (state == null) return emptyList()
    val out = mutableListOf<OverviewRecentMessage>()
    val entries = state.entries
    for (i in entries.lastIndex downTo 0) {
        if (out.size >= MAX_CONTEXT_THREAD_MESSAGES) break
        when (val entry = entries[i]) {
            is ThreadEntry.Agent -> {
                val text = ReplyCard.plain(entry.entry.markdown).trim()
                if (text.isNotEmpty()) {
                    out.add(
                        OverviewRecentMessage(
                            id = entry.id,
                            isUser = false,
                            text = text.take(420),
                            atMs = entry.entry.at?.toLong(),
                        ),
                    )
                }
            }
            is ThreadEntry.User -> {
                if (entry.entry.approval == true || entry.entry.kettu == true) continue
                val text = entry.entry.content.mapNotNull { part ->
                    when (part) {
                        is UserContent.Text -> part.text
                        is UserContent.Command -> part.text
                        is UserContent.Ref -> null
                    }
                }.joinToString("\n").trim()
                if (text.isNotEmpty()) {
                    out.add(
                        OverviewRecentMessage(
                            id = entry.id,
                            isUser = true,
                            text = text.take(320),
                            atMs = entry.entry.at?.toLong(),
                        ),
                    )
                }
            }
            else -> Unit
        }
    }
    return out.reversed()
}
