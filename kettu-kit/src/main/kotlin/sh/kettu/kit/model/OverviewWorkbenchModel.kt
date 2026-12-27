package sh.kettu.kit.model

import java.time.Instant
import java.time.ZoneId
import java.time.temporal.ChronoUnit

// ============================================================================
// Multi-host AgentInbox store reducer, 3-tier Overview decision grouping,
// smart default tab resolution, Bot worktree pending delivery selection,
// and day-grouped Resolved history model.
// 1:1 aligned with Kettu desktop `src/shared/home-inbox.ts`
// ============================================================================

/** Three primary views of the Overview workbench. */
enum class OverviewTab(val key: String) {
    REVIEW("review"),
    PANORAMA("panorama"),
    DONE("done");

    companion object {
        fun fromKey(raw: String?): OverviewTab =
            entries.firstOrNull { it.key == raw } ?: REVIEW
    }
}

/**
 * Resolves the smart default landing tab when opening Overview:
 * - [OverviewTab.REVIEW] whenever there is at least one open review item;
 * - [OverviewTab.PANORAMA] when the review queue is clear (`<= 0`).
 */
fun resolveDefaultOverviewTab(openReviewCount: Int): OverviewTab =
    if (openReviewCount > 0) OverviewTab.REVIEW else OverviewTab.PANORAMA

/**
 * Three-tier decision grouping for Overview's Review queue:
 * - [BLOCKING]: actively blocks an agent turn or workflow step (strictly matches orange badge).
 * - [DELIVERY]: non-blocking deliverable review, hand-off, default choice, or pending Bot worktree delivery.
 * - [FAILURE]: unattended task failure awaiting recovery or dismissal.
 */
enum class OverviewDecisionGroup {
    BLOCKING,
    DELIVERY,
    FAILURE,
}

sealed interface OverviewDecisionSource {
    data object Blocking : OverviewDecisionSource
    data object BotDelivery : OverviewDecisionSource
    data class Inbox(val kind: AgentInboxKind) : OverviewDecisionSource
    data object Failure : OverviewDecisionSource
}

/** Classifies an Overview review item into one of the three decision tiers. */
fun classifyOverviewDecisionGroup(source: OverviewDecisionSource): OverviewDecisionGroup = when (source) {
    OverviewDecisionSource.Blocking -> OverviewDecisionGroup.BLOCKING
    OverviewDecisionSource.BotDelivery -> OverviewDecisionGroup.DELIVERY
    OverviewDecisionSource.Failure -> OverviewDecisionGroup.FAILURE
    is OverviewDecisionSource.Inbox ->
        if (source.kind == AgentInboxKind.FAILED) OverviewDecisionGroup.FAILURE else OverviewDecisionGroup.DELIVERY
}

data class OverviewDecisionCounts(
    /** Strictly counts only [OverviewDecisionGroup.BLOCKING] items; never inflated by deliveries or failures. */
    val blocking: Int,
    val delivery: Int,
    val failure: Int,
) {
    val total: Int get() = blocking + delivery + failure
}

data class OverviewDecisionGroups<T>(
    val blocking: List<T>,
    val delivery: List<T>,
    val failure: List<T>,
    val counts: OverviewDecisionCounts,
) {
    val allOrdered: List<T> get() = blocking + delivery + failure
}

/**
 * Partitions Overview review items into the three decision tiers (`blocking`, `delivery`,
 * `failure`) while preserving relative order inside each tier.
 */
fun <T> groupOverviewDecisions(
    items: List<T>,
    classify: (T) -> OverviewDecisionGroup,
): OverviewDecisionGroups<T> {
    val blocking = mutableListOf<T>()
    val delivery = mutableListOf<T>()
    val failure = mutableListOf<T>()
    for (item in items) {
        when (classify(item)) {
            OverviewDecisionGroup.BLOCKING -> blocking.add(item)
            OverviewDecisionGroup.DELIVERY -> delivery.add(item)
            OverviewDecisionGroup.FAILURE -> failure.add(item)
        }
    }
    return OverviewDecisionGroups(
        blocking = blocking,
        delivery = delivery,
        failure = failure,
        counts = OverviewDecisionCounts(
            blocking = blocking.size,
            delivery = delivery.size,
            failure = failure.size,
        ),
    )
}

/** Orders blocking items: non-deferred newest first, deferred (`Later`) items appended earliest-deferred first. */
fun <T> orderBlockingDecisionItems(
    items: List<T>,
    deferredAt: Map<String, Long>,
    keyOf: (T) -> String,
    askedAtOf: (T) -> Long,
): List<T> = items.sortedWith { a, b ->
    val keyA = keyOf(a)
    val keyB = keyOf(b)
    val defA = deferredAt[keyA]
    val defB = deferredAt[keyB]
    val aIsDef = defA != null
    val bIsDef = defB != null
    when {
        aIsDef != bIsDef -> if (aIsDef) 1 else -1
        aIsDef && bIsDef -> defA!!.compareTo(defB!!).let { if (it != 0) it else keyA.compareTo(keyB) }
        else -> askedAtOf(b).compareTo(askedAtOf(a)).let { if (it != 0) it else keyA.compareTo(keyB) }
    }
}

/**
 * Whether a Bot worktree request is waiting on the user to decide how to deliver its changes
 * (Merge / Push & PR / Discard / Continue).
 */
fun isPendingBotWorktreeDelivery(request: BotRequest?): Boolean {
    if (request == null) return false
    if (request.archivedAt != null || !request.supersededBy.isNullOrBlank()) return false
    if (request.status != BotRequestStatus.Delivered) return false
    return request.delivery?.isPendingDecision == true
}

/** Selects pending Bot worktree delivery requests ordered newest-first by delivery report time. */
fun selectPendingBotWorktreeDeliveries(requests: Iterable<BotRequest>): List<BotRequest> =
    requests.filter(::isPendingBotWorktreeDelivery).sortedWith { a, b ->
        val aAt = a.delivery?.reportedAt ?: a.endedAt ?: a.updatedAt
        val bAt = b.delivery?.reportedAt ?: b.endedAt ?: b.updatedAt
        bAt.compareTo(aAt)
            .let { if (it != 0) it else b.updatedAt.compareTo(a.updatedAt) }
            .let { if (it != 0) it else a.id.compareTo(b.id) }
    }

// ============================================================================
// Multi-host pure AgentInbox store reducer
// ============================================================================

/** One inbox item paired with the host that owns it. */
data class HostedAgentInboxItem(
    val hostId: String,
    val item: AgentInboxItem,
) {
    /** Stable composite key safe even if two hosts ever emitted identical raw ids. */
    val compositeKey: String get() = "$hostId/${item.id}"
}

/** Pure immutable state backing multi-host `agentInbox.*` synchronization. */
data class AgentInboxStoreState(
    val byKey: Map<String, HostedAgentInboxItem> = emptyMap(),
    val loadedHosts: Set<String> = emptySet(),
) {
    fun itemFor(hostId: String, itemId: String): AgentInboxItem? =
        byKey["$hostId/$itemId"]?.item

    fun hostItems(hostId: String): List<AgentInboxItem> =
        byKey.values.filter { it.hostId == hostId }.map { it.item }
}

/** Replaces every item belonging to [hostId] with the fresh list returned by `agentInbox.list`. */
fun applyAgentInboxList(
    state: AgentInboxStoreState,
    hostId: String,
    items: List<AgentInboxItem>,
): AgentInboxStoreState {
    val next = LinkedHashMap<String, HostedAgentInboxItem>(state.byKey.size + items.size)
    for ((key, entry) in state.byKey) {
        if (entry.hostId != hostId) next[key] = entry
    }
    for (item in items) {
        val hosted = HostedAgentInboxItem(hostId = hostId, item = item)
        next[hosted.compositeKey] = hosted
    }
    return AgentInboxStoreState(
        byKey = next,
        loadedHosts = state.loadedHosts + hostId,
    )
}

/** Applies one live `agentInbox.changed` event from [hostId]. */
fun applyAgentInboxEvent(
    state: AgentInboxStoreState,
    hostId: String,
    event: AgentInboxChangedPayload,
): AgentInboxStoreState {
    if (event.allRead == true) {
        var changed = false
        val next = LinkedHashMap<String, HostedAgentInboxItem>(state.byKey.size)
        for ((key, entry) in state.byKey) {
            if (entry.hostId == hostId && entry.item.unread) {
                next[key] = entry.copy(item = entry.item.copy(unread = false))
                changed = true
            } else {
                next[key] = entry
            }
        }
        return if (changed) state.copy(byKey = next) else state
    }

    val removedId = event.removedId
    if (!removedId.isNullOrEmpty()) {
        val composite = "$hostId/$removedId"
        if (!state.byKey.containsKey(composite)) return state
        return state.copy(byKey = state.byKey - composite)
    }

    val item = event.item
    if (item != null) {
        val hosted = HostedAgentInboxItem(hostId = hostId, item = item)
        return state.copy(byKey = state.byKey + (hosted.compositeKey to hosted))
    }

    return state
}

/** Removes every item and loaded marker belonging to a removed/disconnected host. */
fun removeAgentInboxHost(
    state: AgentInboxStoreState,
    hostId: String,
): AgentInboxStoreState {
    val filtered = state.byKey.filterValues { it.hostId != hostId }
    if (filtered.size == state.byKey.size && hostId !in state.loadedHosts) return state
    return AgentInboxStoreState(
        byKey = filtered,
        loadedHosts = state.loadedHosts - hostId,
    )
}

data class AgentInboxMarkAllReadResult(
    val state: AgentInboxStoreState,
    val affectedHosts: List<String>,
)

/** Optimistically marks all unread items across all hosts (or [hostFilter]) as read. */
fun applyAgentInboxMarkAllRead(
    state: AgentInboxStoreState,
    hostFilter: String? = null,
): AgentInboxMarkAllReadResult {
    val affected = LinkedHashSet<String>()
    var changed = false
    val next = LinkedHashMap<String, HostedAgentInboxItem>(state.byKey.size)
    for ((key, entry) in state.byKey) {
        val matchesHost = hostFilter == null || entry.hostId == hostFilter
        if (matchesHost && entry.item.unread) {
            affected.add(entry.hostId)
            next[key] = entry.copy(item = entry.item.copy(unread = false))
            changed = true
        } else {
            next[key] = entry
        }
    }
    return AgentInboxMarkAllReadResult(
        state = if (changed) state.copy(byKey = next) else state,
        affectedHosts = affected.toList(),
    )
}

data class AgentInboxArchiveReportsResult(
    val state: AgentInboxStoreState,
    val affectedHosts: List<String>,
    val count: Int,
)

/**
 * Optimistically archives all open `report` items across all hosts (or [hostFilter]) without
 * touching blocking requests or `hand_off`, `default_chosen`, or `failed` items.
 */
fun applyAgentInboxArchiveReports(
    state: AgentInboxStoreState,
    autoGeneratedOnly: Boolean = false,
    hostFilter: String? = null,
    atMs: Long = System.currentTimeMillis(),
): AgentInboxArchiveReportsResult {
    val affected = LinkedHashSet<String>()
    var count = 0
    val atDouble = atMs.toDouble()
    val next = LinkedHashMap<String, HostedAgentInboxItem>(state.byKey.size)
    for ((key, entry) in state.byKey) {
        val matchesHost = hostFilter == null || entry.hostId == hostFilter
        if (matchesHost && isArchivableInboxReport(entry.item, autoGeneratedOnly)) {
            affected.add(entry.hostId)
            count++
            next[key] = entry.copy(
                item = entry.item.copy(
                    status = AgentInboxStatus.DONE,
                    unread = false,
                    laterAt = null,
                    updatedAt = atDouble,
                    done = AgentInboxDone(
                        answer = AgentInboxAnswer.Archive,
                        at = atDouble,
                        label = "Archived",
                        outcome = "Archived",
                        artifacts = entry.item.artifacts?.takeIf { it.isNotEmpty() },
                    ),
                ),
            )
        } else {
            next[key] = entry
        }
    }
    return AgentInboxArchiveReportsResult(
        state = if (count > 0) state.copy(byKey = next) else state,
        affectedHosts = affected.toList(),
        count = count,
    )
}

/** Whether an open non-blocking item is currently deferred via `Later`. */
fun isAgentInboxDeferred(item: AgentInboxItem, nowMs: Long): Boolean =
    item.laterAt != null && item.laterAt > nowMs.toDouble()

/**
 * Selects open non-blocking `agentInbox` items scoped to [hostFilter]:
 * non-deferred items first (newest `createdAt` first), followed by deferred items
 * ordered earliest `laterAt` first so newly deferred items land at the end.
 */
fun selectOpenAgentInboxItems(
    state: AgentInboxStoreState,
    nowMs: Long,
    hostFilter: String? = null,
): List<HostedAgentInboxItem> = state.byKey.values
    .filter { (hostFilter == null || it.hostId == hostFilter) && it.item.status == AgentInboxStatus.OPEN }
    .sortedWith { a, b ->
        val aDef = isAgentInboxDeferred(a.item, nowMs)
        val bDef = isAgentInboxDeferred(b.item, nowMs)
        when {
            aDef != bDef -> if (aDef) 1 else -1
            aDef && bDef -> (a.item.laterAt ?: 0.0).compareTo(b.item.laterAt ?: 0.0)
                .let { if (it != 0) it else a.item.updatedAt.compareTo(b.item.updatedAt) }
                .let { if (it != 0) it else a.compositeKey.compareTo(b.compositeKey) }
            else -> b.item.createdAt.compareTo(a.item.createdAt)
                .let { if (it != 0) it else b.item.updatedAt.compareTo(a.item.updatedAt) }
                .let { if (it != 0) it else b.compositeKey.compareTo(a.compositeKey) }
        }
    }

/** Selects done non-blocking `agentInbox` items scoped to [hostFilter], sorted by completion time descending. */
fun selectDoneAgentInboxItems(
    state: AgentInboxStoreState,
    hostFilter: String? = null,
): List<HostedAgentInboxItem> = state.byKey.values
    .filter { (hostFilter == null || it.hostId == hostFilter) && it.item.status == AgentInboxStatus.DONE }
    .sortedWith { a, b ->
        val aAt = a.item.done?.at ?: a.item.updatedAt
        val bAt = b.item.done?.at ?: b.item.updatedAt
        bAt.compareTo(aAt)
            .let { if (it != 0) it else b.item.updatedAt.compareTo(a.item.updatedAt) }
            .let { if (it != 0) it else b.compositeKey.compareTo(a.compositeKey) }
    }

/** Counts unread open non-blocking messages (used for showing "Mark all read", never the orange badge). */
fun countUnreadOpenAgentInboxMessages(
    state: AgentInboxStoreState,
    hostFilter: String? = null,
): Int = state.byKey.values.count {
    (hostFilter == null || it.hostId == hostFilter) &&
        it.item.status == AgentInboxStatus.OPEN &&
        it.item.unread
}

/** Counts open report items eligible for bulk archival via `agentInbox.archiveReports`. */
fun countArchivableOpenReports(
    state: AgentInboxStoreState,
    hostFilter: String? = null,
    autoGeneratedOnly: Boolean = false,
): Int = state.byKey.values.count {
    (hostFilter == null || it.hostId == hostFilter) &&
        isArchivableInboxReport(it.item, autoGeneratedOnly)
}

// ============================================================================
// Resolved history day grouping (`Today` / `Yesterday` / `Earlier`)
// ============================================================================

enum class ResolvedDayBucket {
    TODAY,
    YESTERDAY,
    EARLIER,
}

data class ResolvedDayGroup<T>(
    val bucket: ResolvedDayBucket,
    val items: List<T>,
)

/** Classifies [atMs] relative to [nowMs] in [zoneId] into calendar day buckets. */
fun resolveDayBucket(
    atMs: Long,
    nowMs: Long,
    zoneId: ZoneId = ZoneId.systemDefault(),
): ResolvedDayBucket {
    val itemDate = Instant.ofEpochMilli(atMs).atZone(zoneId).toLocalDate()
    val today = Instant.ofEpochMilli(nowMs).atZone(zoneId).toLocalDate()
    val diffDays = ChronoUnit.DAYS.between(itemDate, today)
    return when {
        diffDays <= 0L -> ResolvedDayBucket.TODAY
        diffDays == 1L -> ResolvedDayBucket.YESTERDAY
        else -> ResolvedDayBucket.EARLIER
    }
}

/** Groups resolved history items by calendar day (omitting empty buckets, preserving input order within each day). */
fun <T> groupResolvedByDay(
    items: List<T>,
    nowMs: Long,
    zoneId: ZoneId = ZoneId.systemDefault(),
    atMsOf: (T) -> Long,
): List<ResolvedDayGroup<T>> {
    val today = mutableListOf<T>()
    val yesterday = mutableListOf<T>()
    val earlier = mutableListOf<T>()
    for (item in items) {
        when (resolveDayBucket(atMsOf(item), nowMs, zoneId)) {
            ResolvedDayBucket.TODAY -> today.add(item)
            ResolvedDayBucket.YESTERDAY -> yesterday.add(item)
            ResolvedDayBucket.EARLIER -> earlier.add(item)
        }
    }
    return buildList {
        if (today.isNotEmpty()) add(ResolvedDayGroup(ResolvedDayBucket.TODAY, today))
        if (yesterday.isNotEmpty()) add(ResolvedDayGroup(ResolvedDayBucket.YESTERDAY, yesterday))
        if (earlier.isNotEmpty()) add(ResolvedDayGroup(ResolvedDayBucket.EARLIER, earlier))
    }
}
