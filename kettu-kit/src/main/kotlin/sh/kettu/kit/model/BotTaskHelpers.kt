package sh.kettu.kit.model

import java.time.Instant
import java.time.ZoneId
import java.util.Locale

// ============================================================================
// Bot Tasks view grouping, failure bucketing, and Last 7 Days section helpers
// ============================================================================

/** Coarse failure reason bucket used to summarize not-done jobs in the bottom dock bar. */
enum class BotNotDoneCategory(val rawValue: String) {
    USAGE_LIMIT("usageLimit"),
    WORKTREE("worktree"),
    AUTH("auth"),
    API("api"),
    TIMEOUT("timeout"),
    EXPIRED("expired"),
    FAILED("failed"),
}

/** Aggregated count for one not-done failure reason bucket. */
data class BotNotDoneBucket(
    val category: BotNotDoneCategory,
    val count: Int,
)

/** Live sections computed for the Bot Tasks view. */
data class BotTaskSections(
    val needsYou: List<BotRequest> = emptyList(),
    val running: List<BotRequest> = emptyList(),
    val queued: List<BotRequest> = emptyList(),
    val waitingHost: List<BotRequest> = emptyList(),
    val notDone: List<BotRequest> = emptyList(),
    val todayDone: List<BotRequest> = emptyList(),
    /** Count of requests that ended in the last 7 days (including archived ones). */
    val weekCount: Int = 0,
) {
    companion object {
        private const val SEVEN_DAYS_MS: Double = 7.0 * 24.0 * 60.0 * 60.0 * 1000.0

        /** Groups requests into live Tasks view sections after collapsing earlier retry attempts. */
        fun build(
            requests: List<BotRequest>,
            nowMs: Double = System.currentTimeMillis().toDouble(),
            zoneId: ZoneId = ZoneId.systemDefault(),
        ): BotTaskSections {
            val rows = BotRequest.groupedAttempts(requests).first
            val startOfTodayMs = startOfDayMs(nowMs, zoneId)
            val weekStartMs = nowMs - SEVEN_DAYS_MS

            val needsYou = mutableListOf<BotRequest>()
            val running = mutableListOf<BotRequest>()
            val queued = mutableListOf<BotRequest>()
            val waitingHost = mutableListOf<BotRequest>()
            val notDone = mutableListOf<BotRequest>()
            val todayDone = mutableListOf<BotRequest>()
            var weekCount = 0

            for (req in rows) {
                val ended = req.status.isTerminal || req.status == BotRequestStatus.ApprovalTimeout
                if (ended && req.endTimestampMs >= weekStartMs) {
                    weekCount += 1
                }
                if (req.archivedAt != null) continue

                if (req.status == BotRequestStatus.Delivered && req.awaitsDeliveryAction) {
                    needsYou += req
                    continue
                }

                when (req.status) {
                    BotRequestStatus.WaitingUser -> needsYou += req
                    BotRequestStatus.Running -> running += req
                    BotRequestStatus.Queued, BotRequestStatus.Received -> queued += req
                    BotRequestStatus.WaitingHost -> waitingHost += req
                    BotRequestStatus.ApprovalTimeout -> notDone += req
                    BotRequestStatus.Failed, BotRequestStatus.Expired -> {
                        if (req.endTimestampMs >= startOfTodayMs) {
                            notDone += req
                        }
                    }
                    BotRequestStatus.Delivered -> {
                        if (req.endTimestampMs >= startOfTodayMs) {
                            todayDone += req
                        }
                    }
                    BotRequestStatus.Cancelled, is BotRequestStatus.Other -> Unit
                }
            }

            needsYou.sortBy { it.createdAt }
            running.sortByDescending { it.startedAt ?: it.createdAt }
            queued.sortBy { it.queueOrderKey }
            waitingHost.sortBy { it.createdAt }
            notDone.sortByDescending { it.releasedAt ?: it.endTimestampMs }
            todayDone.sortByDescending { it.endTimestampMs }

            return BotTaskSections(
                needsYou = needsYou,
                running = running,
                queued = queued,
                waitingHost = waitingHost,
                notDone = notDone,
                todayDone = todayDone,
                weekCount = weekCount,
            )
        }
    }
}

/** One grouped day section for the Last 7 days screen. */
data class BotDoneDaySection(
    val dayStartMs: Double,
    val requests: List<BotRequest>,
) {
    val id: Double get() = dayStartMs
}

/** One grouped chat section for the Last 7 days screen. */
data class BotDoneChatSection(
    val id: String,
    val title: String,
    val requests: List<BotRequest>,
)

private object BotNotDonePatterns {
    val usageLimit = Regex(
        "usage limit|rate limit|quota|too many requests|\\b429\\b|billing|credit balance|limit has been reached|hit your .*limit",
        RegexOption.IGNORE_CASE,
    )
    val worktree = Regex(
        "git worktree|worktree|branch .* already|already checked out|preparing worktree",
        RegexOption.IGNORE_CASE,
    )
    val auth = Regex(
        "unauthorized|invalid api key|authentication|not logged in|sign in|login required|\\b401\\b|\\b403\\b|permission denied",
        RegexOption.IGNORE_CASE,
    )
    val api = Regex(
        "badrequesterror|openaiexception|anthropicerror|apierror|econnrefused|etimedout|enotfound|network error|fetch failed|status code 5\\d\\d|\\b50[0234]\\b|bad request|invalid_request_error",
        RegexOption.IGNORE_CASE,
    )
    val timeout = Regex(
        "timed?\\s*out|timeout|deadline exceeded",
        RegexOption.IGNORE_CASE,
    )
}

internal fun startOfDayMs(epochMs: Double, zoneId: ZoneId): Double =
    Instant.ofEpochMilli(epochMs.toLong())
        .atZone(zoneId)
        .toLocalDate()
        .atStartOfDay(zoneId)
        .toInstant()
        .toEpochMilli()
        .toDouble()

/** Effective completion timestamp in milliseconds. */
val BotRequest.endTimestampMs: Double
    get() = endedAt ?: updatedAt

/** True when a delivered change still waits for the user to pick an action or finish steps. */
val BotRequest.awaitsDeliveryAction: Boolean
    get() = delivery?.waits == true

/** Whether this request can be dismissed from the live Tasks list without affecting active or awaiting-delivery jobs. */
val BotRequest.canArchive: Boolean
    get() {
        if (archivedAt != null) return false
        if (status == BotRequestStatus.Delivered && awaitsDeliveryAction) return false
        return status.isTerminal || status == BotRequestStatus.ApprovalTimeout
    }

/** Collapses a raw error string into a single compact line suitable for list rows. */
val BotRequest.oneLineError: String?
    get() {
        val raw = error ?: return null
        val flat = raw.trim().split(Regex("\\s+")).filter { it.isNotEmpty() }.joinToString(" ")
        return flat.takeIf { it.isNotEmpty() }
    }

/** Classifies a not-done request into a short failure reason bucket for dock summaries. */
val BotRequest.notDoneCategory: BotNotDoneCategory
    get() {
        if (status == BotRequestStatus.ApprovalTimeout) return BotNotDoneCategory.TIMEOUT
        if (status == BotRequestStatus.Expired) return BotNotDoneCategory.EXPIRED
        val text = oneLineError
        if (text != null) {
            if (BotNotDonePatterns.usageLimit.containsMatchIn(text)) return BotNotDoneCategory.USAGE_LIMIT
            if (BotNotDonePatterns.worktree.containsMatchIn(text)) return BotNotDoneCategory.WORKTREE
            if (BotNotDonePatterns.auth.containsMatchIn(text)) return BotNotDoneCategory.AUTH
            if (BotNotDonePatterns.api.containsMatchIn(text)) return BotNotDoneCategory.API
            if (BotNotDonePatterns.timeout.containsMatchIn(text)) return BotNotDoneCategory.TIMEOUT
        }
        return BotNotDoneCategory.FAILED
    }

/** Counts not-done requests per category, ordered by count descending (ties preserve first seen). */
fun BotRequest.Companion.notDoneBuckets(
    requests: List<BotRequest>,
    maxBuckets: Int = 3,
): List<BotNotDoneBucket> {
    val order = mutableListOf<BotNotDoneCategory>()
    val counts = LinkedHashMap<BotNotDoneCategory, Int>()
    for (req in requests) {
        val category = req.notDoneCategory
        if (!counts.containsKey(category)) {
            order += category
        }
        counts[category] = (counts[category] ?: 0) + 1
    }
    return order
        .map { BotNotDoneBucket(category = it, count = counts[it] ?: 0) }
        .sortedWith(
            compareByDescending<BotNotDoneBucket> { it.count }
                .thenBy { order.indexOf(it.category) },
        )
        .take(maxOf(0, maxBuckets))
}

/** Groups requests into descending day sections using their effective completion timestamp. */
fun BotRequest.Companion.groupDoneByDay(
    requests: List<BotRequest>,
    zoneId: ZoneId = ZoneId.systemDefault(),
): List<BotDoneDaySection> {
    val byDay = LinkedHashMap<Double, MutableList<BotRequest>>()
    for (req in requests) {
        val dayStart = startOfDayMs(req.endTimestampMs, zoneId)
        byDay.getOrPut(dayStart) { mutableListOf() }.add(req)
    }
    return byDay.keys
        .sortedDescending()
        .map { day ->
            BotDoneDaySection(
                dayStartMs = day,
                requests = (byDay[day] ?: emptyList()).sortedByDescending { it.endTimestampMs },
            )
        }
}

/** Groups requests by originating chat, ordered by each chat's most recent completion timestamp. */
fun BotRequest.Companion.groupDoneByChat(
    requests: List<BotRequest>,
    resolveChat: (BotRequest) -> Pair<String, String>,
): List<BotDoneChatSection> {
    val titles = LinkedHashMap<String, String>()
    val grouped = LinkedHashMap<String, MutableList<BotRequest>>()
    for (req in requests) {
        val (id, title) = resolveChat(req)
        if (!titles.containsKey(id)) titles[id] = title
        grouped.getOrPut(id) { mutableListOf() }.add(req)
    }
    return grouped.map { (id, list) ->
        BotDoneChatSection(
            id = id,
            title = titles[id] ?: "",
            requests = list.sortedByDescending { it.endTimestampMs },
        )
    }.sortedWith(
        compareByDescending<BotDoneChatSection> { it.requests.firstOrNull()?.endTimestampMs ?: 0.0 }
            .thenBy { it.title.lowercase(Locale.ROOT) },
    )
}
