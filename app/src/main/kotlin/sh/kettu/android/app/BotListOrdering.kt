package cn.sparkon.tutti.app

import sh.kettu.kit.model.BotRequest
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.SessionSummary
import java.util.Locale

/** Default number of Bot rows shown in the Home screen Bots section when fewer are pinned. */
internal const val HOME_DEFAULT_VISIBLE_BOTS = 3

/** Sorting mode for Bot lists on the Home (Sessions) and Bots screens. */
enum class BotSortMode(val rawValue: String) {
    /** Most recently active conversation or dispatch first (default). */
    LastConversation("last_conversation"),

    /** Aggregate attention/running priority first, then recency. */
    StatusPriority("status_priority");

    companion object {
        fun fromRaw(raw: String?): BotSortMode =
            entries.firstOrNull { it.rawValue == raw } ?: LastConversation
    }
}

/** Builds a host-scoped unique key for persisting a pinned Bot across multiple computers. */
fun botPinKey(hostId: String, botId: String): String = "$hostId/$botId"

/** Returns true when the given host/bot pair is pinned. */
fun isBotPinned(pinnedKeys: Set<String>, hostId: String, botId: String): Boolean =
    botPinKey(hostId, botId) in pinnedKeys

/** Returns a new set with the given host/bot pin state toggled. */
fun togglePinnedBotKey(pinnedKeys: Set<String>, hostId: String, botId: String): Set<String> {
    val key = botPinKey(hostId, botId)
    return if (key in pinnedKeys) pinnedKeys - key else pinnedKeys + key
}

/** Returns a new set with the given host/bot explicitly pinned or unpinned. */
fun setPinnedBotKey(
    pinnedKeys: Set<String>,
    hostId: String,
    botId: String,
    pinned: Boolean,
): Set<String> {
    val key = botPinKey(hostId, botId)
    return if (pinned) pinnedKeys + key else pinnedKeys - key
}

/** Drops all pinned Bot keys belonging to a removed computer. */
fun prunePinnedBotsForHost(pinnedKeys: Set<String>, hostId: String): Set<String> {
    val prefix = "$hostId/"
    return pinnedKeys.filterNotTo(LinkedHashSet()) { it.startsWith(prefix) }
}

/** Storage backend abstraction for Bot pin and sort preferences. */
interface BotPreferencesBackend {
    fun readPinnedBots(): Set<String>
    fun writePinnedBots(keys: Set<String>)
    fun readSortMode(): String?
    fun writeSortMode(rawValue: String)
}

/** Persistence helper managing pinned Bots and Bot list sort preferences. */
class BotPreferencesStore(private val backend: BotPreferencesBackend) {
    fun pinnedBots(): Set<String> = backend.readPinnedBots().toSet()

    fun isPinned(hostId: String, botId: String): Boolean =
        isBotPinned(pinnedBots(), hostId, botId)

    fun togglePin(hostId: String, botId: String): Set<String> {
        val next = togglePinnedBotKey(pinnedBots(), hostId, botId)
        backend.writePinnedBots(next)
        return next
    }

    fun setPinned(hostId: String, botId: String, pinned: Boolean): Set<String> {
        val current = pinnedBots()
        val next = setPinnedBotKey(current, hostId, botId, pinned)
        if (next != current) {
            backend.writePinnedBots(next)
        }
        return next
    }

    fun removeHost(hostId: String): Set<String> {
        val current = pinnedBots()
        val next = prunePinnedBotsForHost(current, hostId)
        if (next != current) {
            backend.writePinnedBots(next)
        }
        return next
    }

    fun sortMode(): BotSortMode = BotSortMode.fromRaw(backend.readSortMode())

    fun setSortMode(mode: BotSortMode): BotSortMode {
        backend.writeSortMode(mode.rawValue)
        return mode
    }
}

/**
 * Resolves a Bot's latest conversation or activity timestamp in epoch milliseconds.
 *
 * Checks:
 * 1. Host-reported [BotView.lastActivityAt].
 * 2. The Bot's main session ([BotView.mainSessionId] or `origin == BOT_MAIN`) and associated
 *    work sessions (`origin == BOT_WORK`) from [sessions], ignoring prepared placeholders.
 * 3. Dispatch ledger timestamps from [requests] matching `bot.id`.
 *
 * Returns null when no positive finite conversation/activity timestamp exists.
 */
fun resolveBotLastConversationAt(
    bot: BotView,
    sessions: List<SessionSummary> = emptyList(),
    requests: List<BotRequest> = emptyList(),
): Double? {
    var latest: Double? = null

    fun consider(ts: Double?) {
        if (ts != null && ts.isFinite() && ts > 0.0) {
            if (latest == null || ts > latest!!) {
                latest = ts
            }
        }
    }

    consider(bot.lastActivityAt)

    val mainId = bot.mainSessionId?.takeIf { it.isNotBlank() }
    for (session in sessions) {
        if (session.prepared != null) continue
        val matchesMain = (mainId != null && session.id == mainId) ||
            (session.isBotMain && session.bot?.botId == bot.id)
        val matchesWork = session.isBotWork && session.bot?.botId == bot.id
        if (!matchesMain && !matchesWork) continue

        if (session.updatedAt.isFinite() && session.updatedAt > 0.0) {
            consider(session.updatedAt)
        } else {
            consider(session.createdAt)
        }
    }

    for (request in requests) {
        if (request.botId != bot.id) continue
        consider(request.updatedAt)
        consider(request.endedAt)
        consider(request.startedAt)
        consider(request.createdAt)
    }

    return latest
}

/** Pure sortable entry pairing a Bot with its owning computer ID and resolved conversation time. */
data class BotSortEntry<T>(
    val hostId: String,
    val bot: BotView,
    val lastConversationAt: Double?,
    val payload: T,
) {
    val pinKey: String get() = botPinKey(hostId, bot.id)
}

private fun finitePositiveOrZero(value: Double): Double =
    if (value.isFinite() && value > 0.0) value else 0.0

private fun <T> botComparator(
    pinnedBotKeys: Set<String>,
    sortMode: BotSortMode,
): Comparator<BotSortEntry<T>> {
    val byPinned = compareByDescending<BotSortEntry<T>> { it.pinKey in pinnedBotKeys }
    val withMode = when (sortMode) {
        BotSortMode.LastConversation -> byPinned
            .thenByDescending { it.lastConversationAt != null }
            .thenByDescending { it.lastConversationAt ?: Double.NEGATIVE_INFINITY }

        BotSortMode.StatusPriority -> byPinned
            .thenBy { it.bot.homePriority }
            .thenByDescending { it.bot.needsYouCount }
            .thenByDescending { it.lastConversationAt != null }
            .thenByDescending { it.lastConversationAt ?: Double.NEGATIVE_INFINITY }
    }
    return withMode
        .thenByDescending { finitePositiveOrZero(it.bot.updatedAt) }
        .thenByDescending { finitePositiveOrZero(it.bot.createdAt) }
        .thenBy { it.bot.name.lowercase(Locale.ROOT) }
        .thenBy { it.hostId }
        .thenBy { it.bot.id }
}

/**
 * Deterministically orders Bots across one or more computers.
 *
 * Pinned Bots always stay ahead of unpinned Bots regardless of [sortMode] or timestamps.
 * Within each group (pinned and unpinned), items follow [sortMode] with stable fallback
 * ordering when timestamps are missing or equal.
 */
fun <T> orderBots(
    entries: List<BotSortEntry<T>>,
    pinnedBotKeys: Set<String>,
    sortMode: BotSortMode = BotSortMode.LastConversation,
): List<BotSortEntry<T>> = entries.sortedWith(botComparator(pinnedBotKeys, sortMode))

/**
 * Selects the Bots visible in the Home screen Bots card: at least [defaultLimit] items,
 * expanding when more than [defaultLimit] Bots are pinned so pinned Bots are never hidden.
 */
fun <T> selectHomeVisibleBots(
    orderedEntries: List<T>,
    isPinned: (T) -> Boolean,
    defaultLimit: Int = HOME_DEFAULT_VISIBLE_BOTS,
): List<T> {
    val safeLimit = defaultLimit.coerceAtLeast(0)
    val pinnedCount = orderedEntries.count(isPinned)
    return orderedEntries.take(maxOf(safeLimit, pinnedCount))
}
