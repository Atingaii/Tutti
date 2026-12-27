package cn.sparkon.tutti.system

import android.content.Context
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import cn.sparkon.tutti.app.KettuStrings
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.model.BotChatKind
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.LastTurn
import sh.kettu.kit.model.SessionAttention
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.SessionWork
import sh.kettu.kit.model.work

/** Persistence adapter for per-host Bot reply catch-up watermarks. */
internal interface BotReplyCatchUpStore {
    fun load(hostId: String): String?
    fun save(hostId: String, raw: String)
    fun remove(hostId: String)
}

/** SharedPreferences-backed store surviving process restarts across background kills. */
internal class SharedPreferencesBotReplyCatchUpStore(context: Context) : BotReplyCatchUpStore {
    private val prefs = context.getSharedPreferences("kettu_bot_reply_catchup", Context.MODE_PRIVATE)

    override fun load(hostId: String): String? = prefs.getString(key(hostId), null)

    override fun save(hostId: String, raw: String) {
        prefs.edit().putString(key(hostId), raw).apply()
    }

    override fun remove(hostId: String) {
        prefs.edit().remove(key(hostId)).apply()
    }

    private fun key(hostId: String): String = "host:$hostId"
}

/** Snapshot of one Bot conversation session evaluated on reconnect catch-up. */
internal data class BotReplySnapshot(
    val sessionId: String,
    val botId: String? = null,
    val botName: String? = null,
    val chatTitle: String? = null,
    val sessionTitle: String? = null,
    val agentId: String = "",
    val attention: SessionAttention = SessionAttention.NONE,
    val isRunning: Boolean = false,
    val lastTurn: LastTurn? = null,
    val updatedAtMs: Long = 0L,
    val backgroundTasks: Int = 0,
    val botNotifyDone: Boolean = true,
    val isShowingOnPhone: Boolean = false,
    val muted: Boolean = false,
    val description: String? = null,
)

/** Unseen Bot reply selected for a one-time catch-up notification after reconnect. */
internal data class CaughtUpBotReply(
    val hostId: String,
    val sessionId: String,
    val botId: String?,
    val title: String,
    val fallbackBody: String,
    val agentId: String,
    val endedAtMs: Long,
    val replyKey: String,
    val backgroundTasks: Int = 0,
)

/** Render-ready notification plan for one or multiple caught-up Bot replies. */
internal sealed interface BotReplyNotificationPlan {
    data class Item(
        val sessionId: String,
        val botId: String?,
        val agentId: String,
        val title: String,
        val body: String,
        val redactedTitle: String,
        val redactedBody: String,
        val backgroundTasks: Int = 0,
    )

    data class Single(
        val hostId: String,
        val item: Item,
    ) : BotReplyNotificationPlan

    data class Grouped(
        val hostId: String,
        val groupKey: String,
        val summaryTitle: String,
        val summaryBody: String,
        val summaryLines: List<String>,
        val redactedTitle: String,
        val redactedBody: String,
        val children: List<Item>,
    ) : BotReplyNotificationPlan
}

@Serializable
internal data class HandledBotReply(
    val replyKey: String,
    val endedAtMs: Long,
)

@Serializable
internal data class HostBotReplyRecord(
    val initialized: Boolean = false,
    val handledReplies: Map<String, HandledBotReply> = emptyMap(),
    val baselineWaterMarkMs: Long = 0L,
)

/**
 * Tracks Bot replies seen or notified per host so background reconnect catch-up delivers unseen
 * replies exactly once, never floods history on first connection, and survives process restarts.
 */
internal class BotReplyCatchUpTracker(
    private val store: BotReplyCatchUpStore,
    private val clock: () -> Long = System::currentTimeMillis,
) {
    private val lock = Any()
    private val records = HashMap<String, HostBotReplyRecord>()
    private val liveNotifiedAtMs = HashMap<String, Long>()

    companion object {
        internal const val MAX_TRACKED_SESSIONS = 200
        internal const val LIVE_NOTIFY_GRACE_MS = 60_000L
        private const val MAX_INBOX_LINES = 5
        private const val MAX_BODY_CHARS = 240
        private val GENERIC_CHAT_TITLES = setOf("main", "default chat", "default")

        fun groupKeyForHost(hostId: String): String = "cn.sparkon.tutti.group.BOT_REPLIES:$hostId"

        fun collectSnapshots(
            sessions: List<SessionSummary>,
            bots: List<BotView>,
            mutedSessionIds: Set<String> = emptySet(),
            shownSessionIds: Set<String> = emptySet(),
            shownBotIds: Set<String> = emptySet(),
            appInForeground: Boolean = false,
        ): List<BotReplySnapshot> {
            val botsById = bots.associateBy { it.id }
            val result = ArrayList<BotReplySnapshot>()
            for (s in sessions) {
                if (s.archivedAt != null || s.prepared != null || s.missing) continue
                if (s.origin == SessionOrigin.BOT_WORK) continue

                val matchedBot = s.bot?.botId?.let { botsById[it] }
                    ?: bots.firstOrNull { bot ->
                        bot.chatForSessionId(s.id) != null || bot.mainSessionId == s.id
                    }
                val matchedChat = matchedBot?.chatForSessionId(s.id)
                val isBotConversation = s.origin == SessionOrigin.BOT_MAIN ||
                    (matchedBot != null && (matchedChat != null || matchedBot.mainSessionId == s.id))
                if (!isBotConversation) continue
                if (matchedChat?.archived == true) continue

                val botName = matchedBot?.name?.trim()?.takeIf { it.isNotEmpty() }
                val isMainChat = matchedChat?.kind == BotChatKind.MAIN ||
                    (matchedChat == null && matchedBot != null && matchedBot.mainSessionId == s.id)
                val rawChatTitle = when {
                    matchedChat != null -> matchedChat.title.trim()
                    else -> s.title?.trim().orEmpty()
                }
                val chatTitle = rawChatTitle.takeIf { title ->
                    title.isNotEmpty() && !(isMainChat && title.lowercase() in GENERIC_CHAT_TITLES)
                }
                val showingOnPhone = appInForeground && (
                    s.id in shownSessionIds ||
                        (matchedBot != null && matchedBot.id in shownBotIds)
                    )
                val bgTasks = (s.work as? SessionWork.Background)?.tasks ?: 0
                result.add(
                    BotReplySnapshot(
                        sessionId = s.id,
                        botId = matchedBot?.id ?: s.bot?.botId,
                        botName = botName,
                        chatTitle = chatTitle,
                        sessionTitle = s.title?.trim()?.takeIf { it.isNotEmpty() },
                        agentId = s.agentId,
                        attention = s.attention,
                        isRunning = s.status.isRunning || s.status == SessionStatus.STARTING,
                        lastTurn = s.lastTurn,
                        updatedAtMs = s.updatedAt.toLong(),
                        backgroundTasks = bgTasks,
                        botNotifyDone = matchedBot?.notify?.done != false,
                        isShowingOnPhone = showingOnPhone,
                        muted = s.id in mutedSessionIds,
                        description = s.description,
                    ),
                )
            }
            return result
        }

        fun buildNotificationPlan(
            hostId: String,
            hostName: String,
            replies: List<CaughtUpBotReply>,
            fetchedBodiesBySession: Map<String, String> = emptyMap(),
            showsDetails: Boolean,
        ): BotReplyNotificationPlan? {
            if (replies.isEmpty()) return null
            val safeHost = hostName.trim().ifBlank { "Kettu" }
            val redactedBody = KettuStrings.t("Activity on your computer")
            val defaultBody = KettuStrings.t("New reply")

            val items = replies.map { reply ->
                val rawBody = cleanSnippet(fetchedBodiesBySession[reply.sessionId])
                    ?: cleanSnippet(reply.fallbackBody)
                    ?: defaultBody
                val itemTitle = if (showsDetails) reply.title.ifBlank { safeHost } else safeHost
                val itemBody = if (showsDetails) rawBody else redactedBody
                BotReplyNotificationPlan.Item(
                    sessionId = reply.sessionId,
                    botId = reply.botId,
                    agentId = reply.agentId,
                    title = itemTitle,
                    body = itemBody,
                    redactedTitle = safeHost,
                    redactedBody = redactedBody,
                    backgroundTasks = reply.backgroundTasks,
                )
            }

            if (items.size == 1) {
                return BotReplyNotificationPlan.Single(hostId = hostId, item = items[0])
            }

            val summaryTitle = if (showsDetails) {
                KettuStrings.tf("%lld new Bot replies", items.size)
            } else {
                safeHost
            }
            val summaryLines = if (showsDetails) {
                items.take(MAX_INBOX_LINES).map { item -> "${item.title}: ${item.body}" }
            } else {
                emptyList()
            }
            val summaryBody = if (showsDetails) {
                items.take(3).joinToString(" · ") { it.title }
            } else {
                redactedBody
            }

            return BotReplyNotificationPlan.Grouped(
                hostId = hostId,
                groupKey = groupKeyForHost(hostId),
                summaryTitle = summaryTitle,
                summaryBody = summaryBody,
                summaryLines = summaryLines,
                redactedTitle = safeHost,
                redactedBody = redactedBody,
                children = items,
            )
        }

        private fun cleanSnippet(raw: String?): String? {
            if (raw.isNullOrBlank()) return null
            val singleLine = raw
                .replace('\r', ' ')
                .replace('\n', ' ')
                .replace(Regex("\\s+"), " ")
                .trim()
            if (singleLine.isEmpty()) return null
            return if (singleLine.length <= MAX_BODY_CHARS) {
                singleLine
            } else {
                singleLine.take(MAX_BODY_CHARS - 1).trimEnd() + "…"
            }
        }

        internal fun extractReplyId(snapshot: BotReplySnapshot): HandledBotReply? =
            extractReplyId(
                lastTurn = snapshot.lastTurn,
                isRunning = snapshot.isRunning,
                attention = snapshot.attention,
                updatedAtMs = snapshot.updatedAtMs,
            )

        internal fun extractReplyId(summary: SessionSummary): HandledBotReply? =
            extractReplyId(
                lastTurn = summary.lastTurn,
                isRunning = summary.status.isRunning || summary.status == SessionStatus.STARTING,
                attention = summary.attention,
                updatedAtMs = summary.updatedAt.toLong(),
            )

        private fun extractReplyId(
            lastTurn: LastTurn?,
            isRunning: Boolean,
            attention: SessionAttention,
            updatedAtMs: Long,
        ): HandledBotReply? {
            if (lastTurn != null) {
                if (lastTurn.reason == LastTurn.Reason.CANCELLED) return null
                val endedAtMs = lastTurn.endedAt.toLong()
                if (endedAtMs <= 0L) return null
                return HandledBotReply(
                    replyKey = "turn:$endedAtMs:${lastTurn.reason.rawValue}",
                    endedAtMs = endedAtMs,
                )
            }
            if (!isRunning && updatedAtMs > 0L &&
                (attention == SessionAttention.UNREAD || attention == SessionAttention.ERROR)
            ) {
                return HandledBotReply(
                    replyKey = "upd:$updatedAtMs",
                    endedAtMs = updatedAtMs,
                )
            }
            return null
        }

        private fun formatReplyTitle(snapshot: BotReplySnapshot): String {
            val botName = snapshot.botName?.trim()?.takeIf { it.isNotEmpty() }
            val chatTitle = snapshot.chatTitle?.trim()?.takeIf { it.isNotEmpty() }
            return when {
                botName != null && chatTitle != null && !chatTitle.equals(botName, ignoreCase = true) ->
                    "$botName · $chatTitle"
                botName != null -> botName
                chatTitle != null -> chatTitle
                else -> snapshot.sessionTitle?.trim()?.takeIf { it.isNotEmpty() } ?: KettuStrings.t("New reply")
            }
        }
    }

    fun reconcileOnReconnect(
        hostId: String,
        snapshots: List<BotReplySnapshot>,
        notificationsAllowed: Boolean = true,
        hostTurnEndedAllowed: Boolean = true,
    ): List<CaughtUpBotReply> = synchronized(lock) {
        val nowMs = clock()
        pruneLiveGraceLocked(nowMs)
        val record = loadRecordLocked(hostId)

        // First connection to this host establishes a quiet baseline so history is never flooded.
        if (!record.initialized) {
            val handled = LinkedHashMap<String, HandledBotReply>(record.handledReplies)
            var watermark = record.baselineWaterMarkMs
            for (snap in snapshots) {
                val reply = extractReplyId(snap)
                if (reply != null) {
                    val prev = handled[snap.sessionId]
                    if (prev == null || reply.endedAtMs >= prev.endedAtMs) {
                        handled[snap.sessionId] = reply
                    }
                    if (reply.endedAtMs > watermark) watermark = reply.endedAtMs
                }
                if (snap.updatedAtMs > watermark) watermark = snap.updatedAtMs
            }
            val (trimmed, nextWatermark) = trimTrackedLocked(handled, watermark)
            saveRecordLocked(
                hostId,
                HostBotReplyRecord(
                    initialized = true,
                    handledReplies = trimmed,
                    baselineWaterMarkMs = nextWatermark,
                ),
            )
            return emptyList()
        }

        val handled = LinkedHashMap<String, HandledBotReply>(record.handledReplies)
        var watermark = record.baselineWaterMarkMs
        var dirty = false
        val caughtUp = ArrayList<CaughtUpBotReply>()

        val candidates = snapshots
            .mapNotNull { snap -> extractReplyId(snap)?.let { snap to it } }
            .sortedWith(compareBy<Pair<BotReplySnapshot, HandledBotReply>>({ it.second.endedAtMs }, { it.first.sessionId }))

        for ((snap, reply) in candidates) {
            val prev = handled[snap.sessionId]
            val alreadyHandled = if (prev != null) {
                prev.replyKey == reply.replyKey || reply.endedAtMs <= prev.endedAtMs
            } else {
                reply.endedAtMs <= watermark
            }
            if (alreadyHandled) continue

            // Always mark observed replies as handled so future reconnects never revisit them.
            handled[snap.sessionId] = reply
            dirty = true

            val liveKey = liveKey(hostId, snap.sessionId)
            val liveAt = liveNotifiedAtMs[liveKey]
            val inLiveGrace = liveAt != null && (nowMs - liveAt) <= LIVE_NOTIFY_GRACE_MS
            if (inLiveGrace) {
                liveNotifiedAtMs.remove(liveKey)
            }

            val shouldNotify = snap.attention == SessionAttention.UNREAD &&
                !snap.isRunning &&
                notificationsAllowed &&
                hostTurnEndedAllowed &&
                snap.botNotifyDone &&
                !snap.muted &&
                !snap.isShowingOnPhone &&
                !inLiveGrace

            if (shouldNotify) {
                caughtUp.add(
                    CaughtUpBotReply(
                        hostId = hostId,
                        sessionId = snap.sessionId,
                        botId = snap.botId,
                        title = formatReplyTitle(snap),
                        fallbackBody = snap.description?.trim().orEmpty(),
                        agentId = snap.agentId,
                        endedAtMs = reply.endedAtMs,
                        replyKey = reply.replyKey,
                        backgroundTasks = snap.backgroundTasks,
                    ),
                )
            }
        }

        if (dirty) {
            val (trimmed, nextWatermark) = trimTrackedLocked(handled, watermark)
            saveRecordLocked(
                hostId,
                HostBotReplyRecord(
                    initialized = true,
                    handledReplies = trimmed,
                    baselineWaterMarkMs = nextWatermark,
                ),
            )
        }
        caughtUp
    }

    fun markLiveNotified(hostId: String, sessionId: String, summary: SessionSummary?) = synchronized(lock) {
        liveNotifiedAtMs[liveKey(hostId, sessionId)] = clock()
        if (summary != null) {
            val reply = extractReplyId(summary) ?: return
            recordHandledReplyLocked(hostId, sessionId, reply)
        }
    }

    fun markSeenOrHandledOnline(hostId: String, summary: SessionSummary) = synchronized(lock) {
        if (summary.origin == SessionOrigin.BOT_WORK) return
        if (summary.origin != SessionOrigin.BOT_MAIN && summary.bot == null) return
        // Only record automatically when already read/cleared (e.g. seen on another device);
        // unread live replies are recorded when live attention notifies or the user opens the chat.
        if (summary.attention == SessionAttention.UNREAD) return
        val reply = extractReplyId(summary) ?: return
        recordHandledReplyLocked(hostId, summary.id, reply)
    }

    fun markSessionSeen(hostId: String, sessionId: String, summary: SessionSummary?) = synchronized(lock) {
        liveNotifiedAtMs[liveKey(hostId, sessionId)] = clock()
        if (summary != null) {
            val reply = extractReplyId(summary) ?: return
            recordHandledReplyLocked(hostId, sessionId, reply)
        }
    }

    fun forgetHost(hostId: String) = synchronized(lock) {
        records.remove(hostId)
        val prefix = "$hostId:"
        liveNotifiedAtMs.keys.removeAll { it.startsWith(prefix) }
        store.remove(hostId)
    }

    private fun recordHandledReplyLocked(hostId: String, sessionId: String, reply: HandledBotReply) {
        val record = loadRecordLocked(hostId)
        val prev = record.handledReplies[sessionId]
        if (prev != null && (prev.replyKey == reply.replyKey || reply.endedAtMs <= prev.endedAtMs)) {
            return
        }
        val next = LinkedHashMap<String, HandledBotReply>(record.handledReplies)
        next[sessionId] = reply
        val (trimmed, nextWatermark) = trimTrackedLocked(next, record.baselineWaterMarkMs)
        saveRecordLocked(
            hostId,
            record.copy(
                handledReplies = trimmed,
                baselineWaterMarkMs = nextWatermark,
            ),
        )
    }

    private fun loadRecordLocked(hostId: String): HostBotReplyRecord {
        records[hostId]?.let { return it }
        val raw = store.load(hostId)
        val decoded = if (raw.isNullOrBlank()) {
            HostBotReplyRecord()
        } else {
            runCatching { KettuJson.decodeFromString<HostBotReplyRecord>(raw) }
                .getOrElse { HostBotReplyRecord() }
        }
        records[hostId] = decoded
        return decoded
    }

    private fun saveRecordLocked(hostId: String, record: HostBotReplyRecord) {
        records[hostId] = record
        runCatching {
            store.save(hostId, KettuJson.encodeToString(record))
        }
    }

    private fun trimTrackedLocked(
        handled: LinkedHashMap<String, HandledBotReply>,
        baselineWaterMarkMs: Long,
    ): Pair<Map<String, HandledBotReply>, Long> {
        if (handled.size <= MAX_TRACKED_SESSIONS) {
            return handled.toMap() to baselineWaterMarkMs
        }
        val sorted = handled.entries.sortedBy { it.value.endedAtMs }
        val evictCount = handled.size - MAX_TRACKED_SESSIONS
        var watermark = baselineWaterMarkMs
        val kept = LinkedHashMap<String, HandledBotReply>(MAX_TRACKED_SESSIONS)
        for ((index, entry) in sorted.withIndex()) {
            if (index < evictCount) {
                if (entry.value.endedAtMs > watermark) watermark = entry.value.endedAtMs
            } else {
                kept[entry.key] = entry.value
            }
        }
        return kept to watermark
    }

    private fun pruneLiveGraceLocked(nowMs: Long) {
        val iter = liveNotifiedAtMs.entries.iterator()
        while (iter.hasNext()) {
            val entry = iter.next()
            if (nowMs - entry.value > LIVE_NOTIFY_GRACE_MS) {
                iter.remove()
            }
        }
    }

    private fun liveKey(hostId: String, sessionId: String): String = "$hostId:$sessionId"
}
