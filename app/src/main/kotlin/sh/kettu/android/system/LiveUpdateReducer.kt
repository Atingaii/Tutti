package cn.sparkon.tutti.system

import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.ui.bots.botWorkPermission
import cn.sparkon.tutti.ui.requests.buildPermissionRequestPresentation
import sh.kettu.kit.model.LastTurn
import sh.kettu.kit.model.PlanItem
import sh.kettu.kit.model.PlanProgress
import sh.kettu.kit.model.SessionAttention
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionWork
import sh.kettu.kit.model.ThreadRequest
import sh.kettu.kit.push.HostAttention
import sh.kettu.kit.push.NotificationChoices

/** Live Update lifecycle phases ordered by display priority: WAITING > RUNNING > ERROR > DONE > BACKGROUND > IDLE. */
enum class LiveUpdatePhase {
    IDLE,
    /** Replied, while background tasks it started go on: neither running nor done. */
    BACKGROUND,
    WAITING,
    RUNNING,
    DONE,
    ERROR,
}

/** Tap destination when the user opens a Live Update notification. */
sealed interface LiveTapTarget {
    data class Session(val hostId: String, val sessionId: String) : LiveTapTarget
    data object Overview : LiveTapTarget
}

/** Pending approval payload and readable summary for a waiting session. */
data class LivePendingApproval(
    val allowOnce: HostAttention.AllowOnce? = null,
    val summary: String? = null,
    val isDestructive: Boolean = false,
    val denyRequestId: String? = allowOnce?.requestId,
) {
    val requestId: String?
        get() = denyRequestId?.takeIf { it.isNotBlank() } ?: allowOnce?.requestId

    /**
     * This notice held to the request itself once it is loaded: the line is the request's own, and
     * Allow once stays only where that line says all it allows.
     */
    internal fun heldTo(waiting: List<ThreadRequest>): LivePendingApproval {
        val permissions = loadedPermissions(waiting)
        val request = when (val id = requestId) {
            null -> permissions.singleOrNull()?.takeIf { waiting.size == 1 }
            else -> permissions.firstOrNull { it.permission.requestId == id }
        } ?: return this
        val presentation = buildPermissionRequestPresentation(request)
        return copy(
            allowOnce = allowOnce.takeIf { presentation.offersAllowOnce },
            summary = presentation.headline,
            denyRequestId = requestId,
        )
    }
}

/** The permission requests in [waiting], those of a Bot's work sessions among them. */
internal fun loadedPermissions(waiting: List<ThreadRequest>): List<ThreadRequest.Permission> =
    waiting.mapNotNull { request ->
        when (request) {
            is ThreadRequest.Permission -> request
            is ThreadRequest.BotWorkRequest -> botWorkPermission(request.entry)
            else -> null
        }
    }

/** Pure JVM snapshot of a single session used as input to [LiveUpdateReducer]. */
data class LiveSessionSnapshot(
    val hostId: String,
    val hostName: String,
    val sessionId: String,
    val agentId: String,
    val agentName: String? = null,
    val title: String? = null,
    val description: String? = null,
    val status: SessionStatus,
    val attention: SessionAttention = SessionAttention.NONE,
    val permissionCount: Int = 0,
    val origin: SessionOrigin = SessionOrigin.USER,
    val missing: Boolean = false,
    val archived: Boolean = false,
    val prepared: Boolean = false,
    val updatedAtMs: Long = 0L,
    val turnStartedAtMs: Long? = null,
    /** How far this phone's clock is ahead of the computer's, for the time shown as running. */
    val clockOffsetMs: Long = 0L,
    val plan: PlanProgress? = null,
    val lastTurn: LastTurn? = null,
    val isShowingInForeground: Boolean = false,
    val choices: NotificationChoices = NotificationChoices(),
    val hostOnline: Boolean = true,
    val pendingApproval: LivePendingApproval? = null,
    /** 本快照是否已由远端主机在线实时同步（false 表示仅来自冷启动磁盘离线缓存，尚未完成首次实时同步）。 */
    val hasLiveSnapshot: Boolean = true,
    /** 所属主机最近一次断线时间戳（毫秒）；在线或未知时为 null。 */
    val hostDisconnectedAtMs: Long? = null,
    /** 所属主机最近一次收到实时同步或事件的时间戳（毫秒）；0 表示未指定。 */
    val hostLastSyncAtMs: Long = 0L,
    /** Whether it works, waits on background tasks or has ended; by its status alone when not told. */
    val work: SessionWork = if (status.isRunning) SessionWork.Running else SessionWork.Ended,
) {
    val key: String get() = "$hostId:$sessionId"

    val harness: String get() = agentId.substringBefore("~").ifBlank { agentId }

    val isWaiting: Boolean
        get() = permissionCount > 0 || status == SessionStatus.AWAITING_PERMISSION

    val effectivePermissionCount: Int
        get() = if (permissionCount > 0) permissionCount else if (status == SessionStatus.AWAITING_PERMISSION) 1 else 0

    /** 当快照仍标记纯 RUNNING 但本轮 `turnStartedAtMs` 已早于或等于 `lastTurn.endedAt` 时，说明本轮实际已结束。 */
    val hasStaleEndedTurn: Boolean
        get() {
            if (status != SessionStatus.RUNNING || isWaiting) return false
            val turnStart = turnStartedAtMs?.takeIf { it > 0L } ?: return false
            val endedAt = lastTurn?.endedAt?.toLong()?.takeIf { it > 0L } ?: return false
            return endedAt >= turnStart
        }

    val isActiveRunning: Boolean
        get() = status == SessionStatus.RUNNING && work == SessionWork.Running && !isWaiting && !hasStaleEndedTurn

    /**
     * Whether its card says that background tasks go on: for a reply not read yet, or a turn kept
     * open meanwhile. A reply that was read, stopped or is not wanted needs no card.
     */
    val showsBackground: Boolean
        get() = work is SessionWork.Background && !isWaiting && choices.turnEnded &&
            if (lastTurn == null) {
                status == SessionStatus.RUNNING
            } else {
                attention == SessionAttention.UNREAD && lastTurn.reason != LastTurn.Reason.CANCELLED
            }
}

/** On-demand fetched digest data for a single lead session. */
data class LiveSessionDigest(
    val userPrompt: String? = null,
    val promptTurnKey: String? = null,
    val replySummary: String? = null,
    val replyTurnKey: String? = null,
    val planItems: List<PlanItem> = emptyList(),
    val planSignature: String? = null,
)

/** Compact representation of one active session in a multi-agent aggregation card. */
data class LiveActiveSessionItem(
    val key: String,
    val hostId: String,
    val sessionId: String,
    val hostName: String,
    val agentId: String,
    val agentName: String?,
    val title: String?,
    val isWaiting: Boolean,
    val permissionCount: Int,
    val plan: PlanProgress?,
    val startedAtMs: Long,
    val redacted: Boolean,
)

/** Reduced, render-ready Live Update state produced by [LiveUpdateReducer]. */
data class LiveUpdateState(
    val phase: LiveUpdatePhase = LiveUpdatePhase.IDLE,
    val leadKey: String? = null,
    val leadHostId: String? = null,
    val leadHostName: String? = null,
    val leadSessionId: String? = null,
    val leadAgentId: String? = null,
    val leadAgentName: String? = null,
    val leadTitle: String? = null,
    val leadDescription: String? = null,
    val leadUserPrompt: String? = null,
    val leadReplySummary: String? = null,
    val leadPlan: PlanProgress? = null,
    val leadPlanItems: List<PlanItem> = emptyList(),
    val leadError: String? = null,
    val limitLabel: String? = null,
    val limitResetsAtMs: Long? = null,
    val startedAtMs: Long = 0L,
    val endedAtMs: Long? = null,
    val expiresAtMs: Long? = null,
    val waitingSessionCount: Int = 0,
    val waitingRequestCount: Int = 0,
    val runningSessionCount: Int = 0,
    val totalActiveCount: Int = 0,
    /** How many background tasks go on in [LiveUpdatePhase.BACKGROUND]; null when nobody can count them. */
    val backgroundTasks: Int? = null,
    /** Whether [backgroundTasks] is only what the computer said last, as the app is not connected to it now. */
    val lastKnown: Boolean = false,
    val activeItems: List<LiveActiveSessionItem> = emptyList(),
    val isHeterogeneous: Boolean = false,
    val tapTarget: LiveTapTarget? = null,
    val redacted: Boolean = false,
    val leadAllowOnce: HostAttention.AllowOnce? = null,
    val leadApprovalSummary: String? = null,
    val leadApprovalIsDestructive: Boolean = false,
    val leadDenyRequestId: String? = null,
    val requireBiometricForAllow: Boolean = false,
    val canFetchDigest: Boolean = false,
    val digestTurnKey: String? = null,
    val digestPlanSignature: String? = null,
    val digestTerminalKey: String? = null,
) {
    val isActive: Boolean
        get() = phase == LiveUpdatePhase.WAITING || phase == LiveUpdatePhase.RUNNING ||
            (phase == LiveUpdatePhase.BACKGROUND && !lastKnown)

    val isTransient: Boolean
        get() = phase == LiveUpdatePhase.DONE || phase == LiveUpdatePhase.ERROR

    val isMultiAgent: Boolean
        get() = isActive && totalActiveCount >= 2

    companion object {
        val Idle = LiveUpdateState()
    }
}

/** Pure Markdown-to-plain-text summarizer for notification prompts and reply digests. */
object LiveUpdateMarkdown {
    private val FENCED_CODE_REGEX = Regex("""```[^\n]*\n?[\s\S]*?```""")
    private val IMAGE_REGEX = Regex("""!\[([^]]*)]\([^)]*\)""")
    private val LINK_REGEX = Regex("""\[([^]]+)]\([^)]*\)""")
    private val INLINE_CODE_REGEX = Regex("""`([^`]+)`""")
    private val HEADING_REGEX = Regex("""(?m)^\s{0,3}#{1,6}\s+""")
    private val BLOCKQUOTE_REGEX = Regex("""(?m)^\s*>\s?""")
    private val LIST_PREFIX_REGEX = Regex("""(?m)^\s*(?:[-*+]|\d+\.)\s+""")
    private val EMPHASIS_REGEX = Regex("""(\*\*|__|~~|\*|_)""")
    private val HTML_TAG_REGEX = Regex("""<[^>]+>""")
    private val HORIZONTAL_RULE_REGEX = Regex("""(?m)^\s*([-*_]){3,}\s*$""")
    private val MULTISPACE_REGEX = Regex("""[\s\u0085\u2028\u2029]+""")

    /** Strips Markdown syntax and collapses whitespace into a concise single-line summary. */
    fun summarize(raw: String?, maxChars: Int = 180): String {
        if (raw.isNullOrBlank()) return ""
        var text = raw
            .replace("\r\n", "\n")
            .replace('\r', '\n')
        text = FENCED_CODE_REGEX.replace(text, " ")
        text = IMAGE_REGEX.replace(text) { it.groupValues[1] }
        text = LINK_REGEX.replace(text) { it.groupValues[1] }
        text = INLINE_CODE_REGEX.replace(text) { it.groupValues[1] }
        text = HORIZONTAL_RULE_REGEX.replace(text, " ")
        text = HEADING_REGEX.replace(text, "")
        text = BLOCKQUOTE_REGEX.replace(text, "")
        text = LIST_PREFIX_REGEX.replace(text, "")
        text = HTML_TAG_REGEX.replace(text, " ")
        text = EMPHASIS_REGEX.replace(text, "")
        text = MULTISPACE_REGEX.replace(text, " ").trim()
        return truncate(text, maxChars)
    }

    /** Cleans a short prompt or step line without stripping benign punctuation. */
    fun cleanSingleLine(raw: String?, maxChars: Int = 120): String {
        if (raw.isNullOrBlank()) return ""
        val collapsed = MULTISPACE_REGEX.replace(raw, " ").trim()
        return truncate(collapsed, maxChars)
    }

    private fun truncate(text: String, maxChars: Int): String {
        if (maxChars <= 1 || text.length <= maxChars) return text
        return text.take(maxChars - 1).trimEnd() + "…"
    }
}

/**
 * Pure JVM state machine reducing all hosts' sessions into a single Android 16+ Live Update state.
 *
 * Enforces:
 * - Priority preemption: WAITING > RUNNING > ERROR > DONE > BACKGROUND > IDLE.
 * - A session that replied is done only once its last background task ended.
 * - Sticky lead selection when >= 2 sessions are active to prevent thrashing on streaming updates.
 * - Per-host [NotificationChoices] (muted, permission, turnEnded, errors, details, host-level off)
 *   and global Lock Screen redaction.
 * - Foreground suppression for transient DONE / ERROR cards when the session is currently visible
 *   on screen, while keeping active WAITING / RUNNING counts aligned with Overview and iOS.
 * - Filtering out [SessionOrigin.SUBAGENT], missing, archived, and prepared sessions.
 * - Single-celebration completed-Todo suppression across subsequent turns.
 * - Strict turn-isolated reply summaries and bounded transient TTL / swipe dismissal.
 */
class LiveUpdateReducer {
    companion object {
        const val DONE_TTL_MS = 30_000L
        const val ERROR_TTL_MS = 45_000L
        /** 活跃态（WAITING / RUNNING）无新快照或状态推进时的最长存活心跳上限（30 分钟）。 */
        const val ACTIVE_STALE_TIMEOUT_MS = 30 * 60_000L
        /** 主机断线后允许短暂保留活跃卡片的重连宽限期（2 分钟），超时未恢复则自动退场。 */
        const val OFFLINE_GRACE_MS = 2 * 60_000L
        const val MAX_ACTIVE_SUMMARY_ITEMS = 3

        /** Computes a stable signature for a session's current plan so plan updates can be detected. */
        fun planSignature(plan: PlanProgress?, items: List<PlanItem> = emptyList()): String? {
            if (items.isNotEmpty()) {
                return items.joinToString("|") { "${it.status.rawValue}:${it.content.trim()}" }
            }
            if (plan == null || plan.total <= 0) return null
            val step = plan.current?.let { "${it.index}:${it.text.trim()}" }.orEmpty()
            return "${plan.done}/${plan.total}/$step"
        }

        /** Formats a remaining rate-limit reset duration for card body display, or null if expired. */
        fun formatLimitCountdown(resetsAtMs: Long?, nowMs: Long): String? {
            if (resetsAtMs == null) return null
            val remainMs = resetsAtMs - nowMs
            if (remainMs <= 0L) return null
            val totalMinutes = (remainMs + 59_999L) / 60_000L
            val days = totalMinutes / (24L * 60L)
            val hours = (totalMinutes % (24L * 60L)) / 60L
            val minutes = totalMinutes % 60L
            val isZh = KettuStrings.isChinese()
            return when {
                days > 0L -> if (isZh) {
                    if (hours > 0L) "${days} 天 ${hours} 小时" else "${days} 天"
                } else {
                    if (hours > 0L) "${days}d ${hours}h" else "${days}d"
                }
                hours > 0L -> if (isZh) {
                    if (minutes > 0L) "${hours} 小时 ${minutes} 分钟" else "${hours} 小时"
                } else {
                    if (minutes > 0L) "${hours}h ${minutes}m" else "${hours}h"
                }
                else -> {
                    val m = minutes.coerceAtLeast(1L)
                    if (isZh) "${m} 分钟" else "${m}m"
                }
            }
        }

        /** Formats a compact rate-limit reset chip (<= 7 chars) for the Android 16 status bar capsule. */
        fun formatShortLimitCountdown(resetsAtMs: Long?, nowMs: Long): String? {
            if (resetsAtMs == null) return null
            val remainMs = resetsAtMs - nowMs
            if (remainMs <= 0L) return null
            val totalMinutes = (remainMs + 59_999L) / 60_000L
            val days = totalMinutes / (24L * 60L)
            val hours = (totalMinutes % (24L * 60L)) / 60L
            val minutes = totalMinutes % 60L
            val isZh = KettuStrings.isChinese()
            return when {
                days > 0L -> if (isZh) {
                    if (hours > 0L) "${days}天${hours}时" else "${days}天"
                } else {
                    "${days}d${hours}h"
                }
                hours > 0L -> if (isZh) {
                    if (minutes > 0L) "${hours}时${minutes}分" else "${hours}时"
                } else {
                    if (minutes > 0L) "${hours}h${minutes}m" else "${hours}h"
                }
                else -> {
                    val m = minutes.coerceAtLeast(1L)
                    if (isZh) "${m}分" else "${m}m"
                }
            }
        }
    }

    private data class TrackedActive(
        val key: String,
        val hostId: String,
        val hostName: String,
        val sessionId: String,
        val agentId: String,
        val agentName: String?,
        val title: String?,
        val description: String?,
        val startedAtMs: Long,
        val turnStartedAtMs: Long?,
        val plan: PlanProgress?,
        val planSignature: String?,
        val planCompleted: Boolean,
        val choices: NotificationChoices,
        val hostOnline: Boolean,
        val wasShowingInForeground: Boolean,
        /** 最近一次观测到该活跃会话新鲜在线快照的本地时间戳（用于 30 分钟心跳兜底）。 */
        val lastFreshAtMs: Long,
        val lastObservedUpdatedAtMs: Long,
        val lastObservedHostSyncAtMs: Long,
        val lastObservedStatus: SessionStatus,
        val lastObservedPermissionCount: Int,
        /** 首次观测到所属主机离线的时间戳（毫秒）；在线时为 null。 */
        val offlineSinceMs: Long?,
    )

    private data class CompletedPlanRecord(
        val signature: String,
        val celebratedTurnStartedAtMs: Long?,
    )

    private data class TransientRecord(
        val phase: LiveUpdatePhase,
        val key: String,
        val hostId: String,
        val hostName: String,
        val sessionId: String,
        val agentId: String,
        val agentName: String?,
        val title: String?,
        val description: String?,
        val error: String?,
        val limitLabel: String?,
        val limitResetsAtMs: Long?,
        val startedAtMs: Long,
        val endedAtMs: Long,
        val expiresAtMs: Long,
        val promptTurnKey: String,
        val terminalKey: String,
        val plan: PlanProgress?,
        val planItems: List<PlanItem>,
        val hostOnline: Boolean,
        val hostDetailsAllowed: Boolean,
        /** 曾活跃会话从快照列表中消失后生成的 DONE 瞬态，允许在 TTL 内保留而不被立即裁剪。 */
        val allowMissingSession: Boolean = false,
        /** 曾活跃会话因归档离场生成的 DONE/ERROR 瞬态，允许在 TTL 内跳过 archived 过滤。 */
        val allowArchivedSession: Boolean = false,
    ) {
        val terminalId: String get() = terminalKey.removePrefix("$key:")
    }

    private val trackedActive = LinkedHashMap<String, TrackedActive>()
    private val dismissedTerminals = LinkedHashMap<String, String>()
    private val completedPlansByKey = LinkedHashMap<String, CompletedPlanRecord>()
    private var stickyLeadKey: String? = null
    private var transient: TransientRecord? = null
    /** The reply whose background card was shown last, by session key and terminal id. */
    private var shownBackground: Pair<String, String>? = null

    /** 当前状态机内部是否仍持有活跃跟踪或未过期瞬态卡片（供回前台触发校正）。 */
    val hasActiveTracking: Boolean
        get() = trackedActive.isNotEmpty() || transient != null

    /** Reduces the latest cross-host session snapshot into a single renderable [LiveUpdateState]. */
    fun reduce(
        sessions: List<LiveSessionSnapshot>,
        digests: Map<String, LiveSessionDigest> = emptyMap(),
        appInForeground: Boolean,
        showLockScreenDetails: Boolean,
        nowMs: Long,
        requireBiometricForAllow: Boolean = false,
        /** Computers the app no longer stays connected to, whose background tasks are only last known. */
        releasedHosts: Set<String> = emptySet(),
    ): LiveUpdateState {
        val byKey = LinkedHashMap<String, LiveSessionSnapshot>(sessions.size)
        for (s in sessions) {
            byKey[s.key] = s
        }

        // 1. 先检测此前处于活跃态的会话是否转入终态、归档或从列表消失（必须在裁剪移除键前执行）。
        var newestTransition: TransientRecord? = null
        val trackedKeys = trackedActive.keys.toList()
        for (key in trackedKeys) {
            val prev = trackedActive[key] ?: continue
            val current = byKey[key]
            if (current == null) {
                // 曾经活跃的会话从快照列表消失（例如 workflow 步骤完成被归档移出）：按 DONE 瞬态收口，避免静默残留。
                trackedActive.remove(key)
                val candidate = buildMissingSessionDoneTransition(prev, appInForeground, nowMs)
                if (candidate != null) {
                    newestTransition = pickPreferredTransition(newestTransition, candidate)
                }
                continue
            }
            if (!current.hasLiveSnapshot) {
                // 尚未拿到远端权威实时快照时撤销旧跟踪态，避免离线缓存误触发完成或滞留运行。
                trackedActive.remove(key)
                continue
            }
            if (isExcludedSession(current)) {
                trackedActive.remove(key)
                // 仅当正常会话因“归档”被排除时按终态收口（手动静音、子 Agent、预热或缺失会话直接静默撤销）。
                val archivedOnly = current.archived && !isNonArchiveExcluded(current)
                if (archivedOnly) {
                    val candidate = buildTerminalTransition(
                        prev = prev,
                        current = current,
                        digests = digests,
                        appInForeground = appInForeground,
                        nowMs = nowMs,
                        allowArchivedSession = true,
                    )
                    if (candidate != null) {
                        newestTransition = pickPreferredTransition(newestTransition, candidate)
                    }
                }
                continue
            }
            if (current.isWaiting || current.isActiveRunning || current.showsBackground) {
                // 仍标记活跃的会话交由第 2 步统一校验心跳与断线宽限期。
                continue
            }
            if (current.work is SessionWork.Background) {
                // Its reply was read or is not wanted, so its tasks end without a card.
                trackedActive.remove(key)
                continue
            }

            // 会话离开运行/待审批态，进入正常终态（DONE / ERROR）。
            trackedActive.remove(key)
            val candidate = buildTerminalTransition(
                prev = prev,
                current = current,
                digests = digests,
                appInForeground = appInForeground,
                nowMs = nowMs,
                allowArchivedSession = false,
            )
            if (candidate != null) {
                newestTransition = pickPreferredTransition(newestTransition, candidate)
            }
        }

        if (newestTransition != null) {
            transient = newestTransition
        }

        // 清理已消失会话的辅助缓存（保留刚为消失活跃会话生成的 DONE 瞬态，直至其 30s TTL 到期或手动销卡）。
        pruneRemovedAuxState(byKey.keys)

        // 2. 收集当前全部有效且新鲜未超时的活跃会话（WAITING + RUNNING）。
        val waitingList = ArrayList<LiveSessionSnapshot>()
        val runningList = ArrayList<LiveSessionSnapshot>()
        val backgroundList = ArrayList<LiveSessionSnapshot>()
        val activeDeadlines = HashMap<String, Long>()
        for (session in sessions) {
            if (!session.hasLiveSnapshot) {
                trackedActive.remove(session.key)
                continue
            }
            if (isExcludedSession(session)) continue
            if (!hostAllowsAnyAlerts(session.choices)) continue
            if (!session.isWaiting && !session.isActiveRunning && !session.showsBackground) continue

            // 即使当前正在前台查看也纳入跟踪，便于切后台或结束时平滑衔接（但权限提醒关闭的等待态除外）。
            val isWaitingEligible = session.isWaiting && session.choices.permission
            val isRunningEligible = session.isActiveRunning
            val isBackgroundEligible = hasBackgroundCard(session)
            if (!isWaitingEligible && !isRunningEligible && !isBackgroundEligible) {
                if (session.showsBackground) trackedActive.remove(session.key)
                continue
            }

            val existing = trackedActive[session.key]
            // Its tasks go on for the turn that started them.
            val turnStartedAtMs = session.turnStartedAtMs
                ?: if (isBackgroundEligible) existing?.turnStartedAtMs else null
            val digestItems = digests[session.key]?.planItems.orEmpty()
            val sig = planSignature(session.plan, digestItems)

            // 计算新鲜度心跳与主机断线宽限截止时刻：无新快照推进超过 30 分钟或断线超过 2 分钟自动退出，杜绝僵尸计时。
            val hostSyncAdvanced = session.hostLastSyncAtMs > 0L &&
                existing != null &&
                session.hostLastSyncAtMs > existing.lastObservedHostSyncAtMs
            val sessionDataChanged = existing != null && (
                session.updatedAtMs != existing.lastObservedUpdatedAtMs ||
                    session.status != existing.lastObservedStatus ||
                    session.permissionCount != existing.lastObservedPermissionCount ||
                    sig != existing.planSignature ||
                    turnStartedAtMs != existing.turnStartedAtMs ||
                    (session.hostOnline && !existing.hostOnline)
                )
            val lastFreshAtMs = when {
                existing == null -> {
                    if (session.hostLastSyncAtMs > 0L) {
                        session.hostLastSyncAtMs.coerceAtMost(nowMs)
                    } else {
                        nowMs
                    }
                }
                session.hostOnline && (hostSyncAdvanced || sessionDataChanged) -> nowMs
                else -> existing.lastFreshAtMs
            }

            val offlineSinceMs = if (session.hostOnline) {
                null
            } else {
                session.hostDisconnectedAtMs?.takeIf { it > 0L }
                    ?: existing?.offlineSinceMs
                    ?: if (existing != null) {
                        nowMs
                    } else {
                        session.hostLastSyncAtMs.takeIf { it > 0L }
                            ?: session.updatedAtMs.takeIf { it > 0L }
                            ?: nowMs
                    }
            }

            val staleDeadlineMs = lastFreshAtMs + ACTIVE_STALE_TIMEOUT_MS
            val offlineDeadlineMs = offlineSinceMs?.let { it + OFFLINE_GRACE_MS }
            val activeDeadlineMs = if (offlineDeadlineMs != null) {
                minOf(staleDeadlineMs, offlineDeadlineMs)
            } else {
                staleDeadlineMs
            }

            // A reply stays true without news; its card then says that the tasks are only last known.
            if (nowMs >= activeDeadlineMs && !isBackgroundEligible) {
                trackedActive.remove(session.key)
                if (transient?.key == session.key) {
                    transient = null
                }
                continue
            }

            val startedAt = resolveStartTime(session, existing, nowMs)
            val completed = isPlanFullyCompleted(session.plan, digestItems)

            // If a new turn started with a different plan, clear stale completed-plan suppression.
            val prevCompleted = completedPlansByKey[session.key]
            if (prevCompleted != null && (!completed || (sig != null && sig != prevCompleted.signature))) {
                completedPlansByKey.remove(session.key)
            }
            // If an active session transitions to a new turn without passing through IDLE, remember
            // a previously completed plan so it does not falsely celebrate 100% during the new turn.
            if (existing != null &&
                existing.planCompleted &&
                existing.planSignature != null &&
                existing.turnStartedAtMs != null &&
                session.turnStartedAtMs != null &&
                session.turnStartedAtMs != existing.turnStartedAtMs &&
                completed &&
                sig == existing.planSignature
            ) {
                completedPlansByKey[session.key] = CompletedPlanRecord(
                    signature = existing.planSignature,
                    celebratedTurnStartedAtMs = existing.turnStartedAtMs,
                )
            }

            trackedActive[session.key] = TrackedActive(
                key = session.key,
                hostId = session.hostId,
                hostName = session.hostName,
                sessionId = session.sessionId,
                agentId = session.agentId,
                agentName = session.agentName,
                title = session.title,
                description = session.description,
                startedAtMs = startedAt,
                turnStartedAtMs = turnStartedAtMs,
                plan = session.plan,
                planSignature = sig,
                planCompleted = completed,
                choices = session.choices,
                hostOnline = session.hostOnline,
                wasShowingInForeground = session.isShowingInForeground,
                lastFreshAtMs = lastFreshAtMs,
                lastObservedUpdatedAtMs = session.updatedAtMs,
                lastObservedHostSyncAtMs = maxOf(
                    session.hostLastSyncAtMs,
                    existing?.lastObservedHostSyncAtMs ?: 0L,
                ),
                lastObservedStatus = session.status,
                lastObservedPermissionCount = session.permissionCount,
                offlineSinceMs = offlineSinceMs,
            )

            // Clear stale transient if this same session became active again.
            if (transient?.key == session.key) {
                transient = null
            }

            // Keep active WAITING / RUNNING sessions counted even while viewed in foreground so the
            // Live Update shade matches Overview and iOS; foreground suppression applies only to
            // transient DONE / ERROR celebrations.
            if (!isBackgroundEligible) {
                activeDeadlines[session.key] = activeDeadlineMs
            } else if (offlineDeadlineMs != null) {
                activeDeadlines[session.key] = offlineDeadlineMs
            }
            if (isWaitingEligible) {
                waitingList.add(session)
            } else if (isRunningEligible) {
                runningList.add(session)
            } else {
                backgroundList.add(session)
            }
        }

        // 3. If any active sessions exist, active always preempts transient (WAITING > RUNNING).
        val allActive = waitingList + runningList
        if (allActive.isNotEmpty()) {
            // Active sessions clear any prior transient celebration.
            transient = null

            val phase = if (waitingList.isNotEmpty()) LiveUpdatePhase.WAITING else LiveUpdatePhase.RUNNING
            val leadPool = if (waitingList.isNotEmpty()) waitingList else runningList
            val lead = selectStickyLead(leadPool)
            stickyLeadKey = lead.key

            val leadTracked = trackedActive[lead.key]
            val leadDigest = digests[lead.key]
            val leadRedacted = !showLockScreenDetails || !lead.choices.details
            val sortedActive = sortActiveSessions(waitingList, runningList, lead.key)
            val distinctHarnesses = allActive.map { it.harness }.toSet()
            val anyItemRedacted = !showLockScreenDetails || allActive.any { !it.choices.details }
            val isHeterogeneous = anyItemRedacted || distinctHarnesses.size > 1
            val activeItems = sortedActive.map { item ->
                val itemRedacted = !showLockScreenDetails || !item.choices.details
                val itemStartedAt = trackedActive[item.key]?.startedAtMs
                    ?: item.turnStartedAtMs
                    ?: item.updatedAtMs.takeIf { it > 0L }
                    ?: nowMs
                LiveActiveSessionItem(
                    key = item.key,
                    hostId = item.hostId,
                    sessionId = item.sessionId,
                    hostName = item.hostName,
                    agentId = item.agentId,
                    agentName = if (itemRedacted) null else item.agentName,
                    title = if (itemRedacted) null else item.title,
                    isWaiting = item.isWaiting,
                    permissionCount = item.effectivePermissionCount,
                    plan = if (itemRedacted) null else effectiveActivePlan(item, digests[item.key]),
                    startedAtMs = itemStartedAt,
                    redacted = itemRedacted,
                )
            }

            val tapTarget: LiveTapTarget = when {
                allActive.size == 1 -> LiveTapTarget.Session(lead.hostId, lead.sessionId)
                waitingList.size == 1 -> LiveTapTarget.Session(waitingList[0].hostId, waitingList[0].sessionId)
                else -> LiveTapTarget.Overview
            }

            val effectivePlan = if (leadRedacted) null else effectiveActivePlan(lead, leadDigest)
            val currentPlanSig = if (effectivePlan != null) planSignature(effectivePlan) else null
            val effectivePlanItems = if (leadRedacted || effectivePlan == null) {
                emptyList()
            } else {
                val items = leadDigest?.planItems.orEmpty()
                val matchesCurrent = leadDigest?.planSignature == null ||
                    currentPlanSig == null ||
                    leadDigest.planSignature == currentPlanSig
                if (matchesCurrent) items else emptyList()
            }
            val leadTurnKey = "${lead.key}:${buildActiveTurnKey(lead.turnStartedAtMs ?: leadTracked?.turnStartedAtMs)}"
            val userPrompt = if (leadRedacted) {
                null
            } else {
                leadDigest?.userPrompt?.takeIf {
                    it.isNotBlank() && (leadDigest.promptTurnKey == null || leadDigest.promptTurnKey == leadTurnKey)
                }
            }

            val waitingRequests = waitingList.sumOf { it.effectivePermissionCount }
            val startedAtMs = leadTracked?.startedAtMs ?: lead.turnStartedAtMs ?: nowMs
            // Always fetch lead-session digest while online & unredacted so multi-session cards
            // still show the lead session's real active plan step or prompt (1:1 iOS Live Activity).
            val canFetchDigest = !leadRedacted && lead.hostOnline
            val leadApprovalIsDestructive = phase == LiveUpdatePhase.WAITING &&
                !leadRedacted &&
                lead.pendingApproval?.isDestructive == true
            val leadDenyRequestId = if (phase == LiveUpdatePhase.WAITING && !leadRedacted) {
                lead.pendingApproval?.denyRequestId ?: lead.pendingApproval?.allowOnce?.requestId
            } else {
                null
            }
            // Destructive permissions never offer Allow once from Live Updates.
            val leadAllowOnce = if (phase == LiveUpdatePhase.WAITING && !leadRedacted && !leadApprovalIsDestructive) {
                lead.pendingApproval?.allowOnce
            } else {
                null
            }
            val leadApprovalSummary = if (phase == LiveUpdatePhase.WAITING && !leadRedacted) {
                lead.pendingApproval?.summary?.takeIf { it.isNotBlank() }
            } else {
                null
            }

            val earliestDeadlineMs = allActive.mapNotNull { activeDeadlines[it.key] }.minOrNull()

            return LiveUpdateState(
                phase = phase,
                leadKey = lead.key,
                leadHostId = lead.hostId,
                leadHostName = lead.hostName,
                leadSessionId = lead.sessionId,
                leadAgentId = if (leadRedacted) null else lead.agentId,
                leadAgentName = if (leadRedacted) null else lead.agentName,
                leadTitle = if (leadRedacted) null else lead.title,
                leadDescription = if (leadRedacted) null else lead.description,
                leadUserPrompt = userPrompt,
                leadReplySummary = null, // Never leak previous turn's reply while active.
                leadPlan = effectivePlan,
                leadPlanItems = effectivePlanItems,
                startedAtMs = startedAtMs,
                expiresAtMs = earliestDeadlineMs,
                waitingSessionCount = waitingList.size,
                waitingRequestCount = waitingRequests,
                runningSessionCount = runningList.size,
                totalActiveCount = allActive.size,
                activeItems = activeItems,
                isHeterogeneous = isHeterogeneous,
                tapTarget = tapTarget,
                redacted = leadRedacted,
                leadAllowOnce = leadAllowOnce,
                leadApprovalSummary = leadApprovalSummary,
                leadApprovalIsDestructive = leadApprovalIsDestructive,
                leadDenyRequestId = leadDenyRequestId,
                requireBiometricForAllow = requireBiometricForAllow,
                canFetchDigest = canFetchDigest,
                digestTurnKey = if (canFetchDigest) leadTurnKey else null,
                digestPlanSignature = if (canFetchDigest && currentPlanSig != null) "${lead.key}:$currentPlanSig" else null,
                digestTerminalKey = null,
            )
        }

        // No active sessions: release sticky lead lock.
        stickyLeadKey = null

        // 4. Evaluate transient DONE / ERROR state if still valid and unexpired.
        fun background(): LiveUpdateState =
            backgroundState(
                sessions = backgroundList,
                digests = digests,
                offlineDeadlines = activeDeadlines,
                releasedHosts = releasedHosts,
                appInForeground = appInForeground,
                showLockScreenDetails = showLockScreenDetails,
                nowMs = nowMs,
            )
        val currentTransient = transient ?: return background()
        if (nowMs >= currentTransient.expiresAtMs) {
            transient = null
            return background()
        }

        val liveSession = byKey[currentTransient.key]
        if (liveSession != null) {
            // 动态复检前台抑制、静音与主机通知开关；若瞬态由归档离场触发，则允许在 TTL 内保留展示。
            val excluded = if (currentTransient.allowArchivedSession) {
                isNonArchiveExcluded(liveSession)
            } else {
                isExcludedSession(liveSession)
            }
            val stillAllowed = !excluded &&
                if (currentTransient.phase == LiveUpdatePhase.ERROR) {
                    liveSession.choices.errors
                } else {
                    liveSession.choices.turnEnded
                }
            if (!stillAllowed || (appInForeground && liveSession.isShowingInForeground)) {
                dismissedTerminals[currentTransient.key] = currentTransient.terminalId
                transient = null
                return background()
            }
        }

        val effectiveHostDetails = liveSession?.choices?.details ?: currentTransient.hostDetailsAllowed
        val effectiveHostOnline = liveSession?.hostOnline ?: currentTransient.hostOnline
        val redacted = !showLockScreenDetails || !effectiveHostDetails
        val digest = digests[currentTransient.key]
        val replySummary = if (redacted) {
            null
        } else {
            digest?.replySummary?.takeIf {
                it.isNotBlank() && digest.replyTurnKey == currentTransient.terminalKey
            }
        }
        val userPrompt = if (redacted) {
            null
        } else {
            digest?.userPrompt?.takeIf {
                it.isNotBlank() && (digest.promptTurnKey == null || digest.promptTurnKey == currentTransient.promptTurnKey)
            }
        }
        val canFetchDigest = !redacted && effectiveHostOnline && liveSession != null

        return LiveUpdateState(
            phase = currentTransient.phase,
            leadKey = currentTransient.key,
            leadHostId = currentTransient.hostId,
            leadHostName = liveSession?.hostName ?: currentTransient.hostName,
            leadSessionId = currentTransient.sessionId,
            leadAgentId = if (redacted) null else currentTransient.agentId,
            leadAgentName = if (redacted) null else currentTransient.agentName,
            leadTitle = if (redacted) null else (liveSession?.title ?: currentTransient.title),
            leadDescription = if (redacted) null else (liveSession?.description ?: currentTransient.description),
            leadUserPrompt = userPrompt,
            leadReplySummary = replySummary,
            leadPlan = if (redacted) null else currentTransient.plan,
            leadPlanItems = if (redacted) emptyList() else currentTransient.planItems,
            leadError = if (redacted) null else currentTransient.error,
            limitLabel = if (redacted) null else currentTransient.limitLabel,
            limitResetsAtMs = currentTransient.limitResetsAtMs,
            startedAtMs = currentTransient.startedAtMs,
            endedAtMs = currentTransient.endedAtMs,
            expiresAtMs = currentTransient.expiresAtMs,
            tapTarget = LiveTapTarget.Session(currentTransient.hostId, currentTransient.sessionId),
            redacted = redacted,
            canFetchDigest = canFetchDigest,
            digestTurnKey = null,
            digestPlanSignature = null,
            digestTerminalKey = if (canFetchDigest) currentTransient.terminalKey else null,
        )
    }

    /** Whether [session] has a card that says its background tasks go on: one not read or put away. */
    fun hasBackgroundCard(session: LiveSessionSnapshot): Boolean =
        session.hasLiveSnapshot &&
            session.showsBackground &&
            !isExcludedSession(session) &&
            dismissedTerminals[session.key] != backgroundTerminalId(session)

    /** The latest reply whose background tasks go on, for as long as they do. */
    private fun backgroundState(
        sessions: List<LiveSessionSnapshot>,
        digests: Map<String, LiveSessionDigest>,
        offlineDeadlines: Map<String, Long>,
        releasedHosts: Set<String>,
        appInForeground: Boolean,
        showLockScreenDetails: Boolean,
        nowMs: Long,
    ): LiveUpdateState {
        val lead = sessions
            .filterNot { appInForeground && it.isShowingInForeground }
            .maxWithOrNull(compareBy({ it.lastTurn?.endedAt?.toLong() ?: it.updatedAtMs }, { it.key }))
            ?: return LiveUpdateState.Idle
        val terminalId = backgroundTerminalId(lead)
        shownBackground = lead.key to terminalId
        val redacted = !showLockScreenDetails || !lead.choices.details
        val terminalKey = "${lead.key}:$terminalId"
        // An open turn has not replied yet.
        val canFetchDigest = !redacted && lead.hostOnline && lead.lastTurn != null
        val tracked = trackedActive[lead.key]
        val offlineDeadlineMs = offlineDeadlines[lead.key]
        val lastKnown = lead.hostId in releasedHosts || (offlineDeadlineMs != null && nowMs >= offlineDeadlineMs)
        return LiveUpdateState(
            phase = LiveUpdatePhase.BACKGROUND,
            leadKey = lead.key,
            leadHostId = lead.hostId,
            leadHostName = lead.hostName,
            leadSessionId = lead.sessionId,
            leadAgentId = if (redacted) null else lead.agentId,
            leadAgentName = if (redacted) null else lead.agentName,
            leadTitle = if (redacted) null else lead.title,
            leadDescription = if (redacted) null else lead.description,
            leadReplySummary = digests[lead.key]
                ?.takeIf { !redacted && it.replyTurnKey == terminalKey }
                ?.replySummary?.takeIf { it.isNotBlank() },
            startedAtMs = tracked?.startedAtMs ?: 0L,
            endedAtMs = lead.lastTurn?.endedAt?.toLong()?.takeIf { it > 0L },
            expiresAtMs = offlineDeadlineMs.takeIf { !lastKnown },
            backgroundTasks = (lead.work as? SessionWork.Background)?.tasks,
            lastKnown = lastKnown,
            tapTarget = LiveTapTarget.Session(lead.hostId, lead.sessionId),
            redacted = redacted,
            canFetchDigest = canFetchDigest,
            digestTerminalKey = if (canFetchDigest) terminalKey else null,
        )
    }

    /**
     * Records that the DONE, ERROR or background card was put away. A reply keeps its id while its
     * background tasks run and once they are done, so it stays away for both.
     */
    fun dismissTransient(key: String? = null) {
        val current = transient
        if (current != null) {
            if (key != null && current.key != key) return
            dismissedTerminals[current.key] = current.terminalId
            transient = null
            return
        }
        val (shownKey, terminalId) = shownBackground ?: return
        if (key != null && shownKey != key) return
        dismissedTerminals[shownKey] = terminalId
        trackedActive.remove(shownKey)
        shownBackground = null
    }

    /** 遗忘单个已被用户主动删除的会话，避免误弹完成态瞬态卡片。 */
    fun forgetSession(key: String) {
        trackedActive.remove(key)
        dismissedTerminals.remove(key)
        completedPlansByKey.remove(key)
        if (stickyLeadKey == key) {
            stickyLeadKey = null
        }
        if (transient?.key == key) {
            transient = null
        }
    }

    /** Clears all cached state belonging to a removed or disconnected host. */
    fun removeHost(hostId: String) {
        val prefix = "$hostId:"
        trackedActive.keys.removeAll { it.startsWith(prefix) }
        dismissedTerminals.keys.removeAll { it.startsWith(prefix) }
        completedPlansByKey.keys.removeAll { it.startsWith(prefix) }
        if (stickyLeadKey?.startsWith(prefix) == true) {
            stickyLeadKey = null
        }
        if (transient?.hostId == hostId) {
            transient = null
        }
    }

    /** Prunes per-session maps for sessions that are no longer present in any visible host. */
    fun pruneRemovedSessions(presentKeys: Set<String>) {
        trackedActive.keys.retainAll(presentKeys)
        pruneRemovedAuxState(presentKeys)
    }

    private fun pruneRemovedAuxState(presentKeys: Set<String>) {
        dismissedTerminals.keys.retainAll(presentKeys)
        completedPlansByKey.keys.retainAll(presentKeys)
        if (stickyLeadKey != null && stickyLeadKey !in presentKeys) {
            stickyLeadKey = null
        }
        val currentTransient = transient
        if (currentTransient != null && !currentTransient.allowMissingSession && currentTransient.key !in presentKeys) {
            transient = null
        }
    }

    /** Resets all internal state (used when notifications or Live Updates are turned off). */
    fun reset() {
        trackedActive.clear()
        dismissedTerminals.clear()
        completedPlansByKey.clear()
        stickyLeadKey = null
        transient = null
        shownBackground = null
    }

    /** 为正常转入终态或归档离场的会话构造瞬态 DONE / ERROR 记录。 */
    private fun buildTerminalTransition(
        prev: TrackedActive,
        current: LiveSessionSnapshot,
        digests: Map<String, LiveSessionDigest>,
        appInForeground: Boolean,
        nowMs: Long,
        allowArchivedSession: Boolean,
    ): TransientRecord? {
        val key = prev.key
        // 前台正在查看当前会话时不弹出庆祝卡片
        if (appInForeground && current.isShowingInForeground) {
            val endedAt = current.lastTurn?.endedAt?.toLong() ?: nowMs
            dismissedTerminals[key] = terminalId(endedAt, current.lastTurn?.reason)
            recordCompletedPlanIfFull(key, current.plan, digests[key]?.planItems.orEmpty(), prev.turnStartedAtMs)
            return null
        }

        // 手动取消的轮次不弹完成/失败卡片
        if (current.lastTurn?.reason == LastTurn.Reason.CANCELLED) {
            return null
        }

        val isError = isTerminalError(current)
        val allowedByHost = if (isError) current.choices.errors else current.choices.turnEnded
        if (!allowedByHost) {
            return null
        }

        val endedAt = current.lastTurn?.endedAt?.toLong()?.takeIf { it > 0L } ?: nowMs
        val tId = terminalId(endedAt, current.lastTurn?.reason)
        if (dismissedTerminals[key] == tId) {
            return null
        }

        val phase = if (isError) LiveUpdatePhase.ERROR else LiveUpdatePhase.DONE
        val ttl = if (isError) ERROR_TTL_MS else DONE_TTL_MS
        val digest = digests[key]
        val planItems = digest?.planItems.orEmpty()
        val showCompletedPlan = shouldShowPlanOnTerminal(key, current.plan, planItems, prev.turnStartedAtMs)
        recordCompletedPlanIfFull(key, current.plan, planItems, prev.turnStartedAtMs)

        return TransientRecord(
            phase = phase,
            key = key,
            hostId = current.hostId,
            hostName = current.hostName,
            sessionId = current.sessionId,
            agentId = current.agentId,
            agentName = current.agentName,
            title = current.title,
            description = current.description,
            error = current.lastTurn?.error,
            limitLabel = current.lastTurn?.limit?.label,
            limitResetsAtMs = current.lastTurn?.limit?.resetsAt?.toLong(),
            startedAtMs = prev.startedAtMs,
            endedAtMs = endedAt,
            expiresAtMs = nowMs + ttl,
            promptTurnKey = "$key:${buildActiveTurnKey(current.turnStartedAtMs ?: prev.turnStartedAtMs)}",
            terminalKey = "$key:$tId",
            plan = if (showCompletedPlan) current.plan else null,
            planItems = if (showCompletedPlan) planItems else emptyList(),
            hostOnline = current.hostOnline,
            hostDetailsAllowed = current.choices.details,
            allowArchivedSession = allowArchivedSession,
        )
    }

    /** 为突然从列表消失的曾活跃会话构造 DONE 自动退场瞬态，防止卡片静默滞留。 */
    private fun buildMissingSessionDoneTransition(
        prev: TrackedActive,
        appInForeground: Boolean,
        nowMs: Long,
    ): TransientRecord? {
        if (!prev.hostOnline || !prev.choices.turnEnded) return null
        if (appInForeground && prev.wasShowingInForeground) return null

        val tId = terminalId(nowMs, LastTurn.Reason.END_TURN)
        if (dismissedTerminals[prev.key] == tId) return null

        val showPlan = prev.planCompleted && prev.plan != null && prev.plan.total > 0
        return TransientRecord(
            phase = LiveUpdatePhase.DONE,
            key = prev.key,
            hostId = prev.hostId,
            hostName = prev.hostName,
            sessionId = prev.sessionId,
            agentId = prev.agentId,
            agentName = prev.agentName,
            title = prev.title,
            description = prev.description,
            error = null,
            limitLabel = null,
            limitResetsAtMs = null,
            startedAtMs = prev.startedAtMs,
            endedAtMs = nowMs,
            expiresAtMs = nowMs + DONE_TTL_MS,
            promptTurnKey = "${prev.key}:${buildActiveTurnKey(prev.turnStartedAtMs)}",
            terminalKey = "${prev.key}:$tId",
            plan = if (showPlan) prev.plan else null,
            planItems = emptyList(),
            hostOnline = false,
            hostDetailsAllowed = prev.choices.details,
            allowMissingSession = true,
        )
    }

    /** 同一 tick 内多个会话同时结束时，优先展示 ERROR，其次选最新结束者。 */
    private fun pickPreferredTransition(
        current: TransientRecord?,
        candidate: TransientRecord,
    ): TransientRecord {
        if (current == null) return candidate
        if (candidate.phase == LiveUpdatePhase.ERROR && current.phase != LiveUpdatePhase.ERROR) return candidate
        if (candidate.phase == current.phase && candidate.endedAtMs >= current.endedAtMs) return candidate
        return current
    }

    private fun isNonArchiveExcluded(session: LiveSessionSnapshot): Boolean =
        session.prepared ||
            session.missing ||
            session.origin == SessionOrigin.SUBAGENT ||
            session.sessionId in session.choices.muted

    private fun isExcludedSession(session: LiveSessionSnapshot): Boolean =
        session.archived || isNonArchiveExcluded(session)

    private fun hostAllowsAnyAlerts(choices: NotificationChoices): Boolean =
        choices.permission || choices.turnEnded || choices.errors || choices.routines

    private fun isTerminalError(session: LiveSessionSnapshot): Boolean =
        session.status == SessionStatus.FAILED ||
            session.attention == SessionAttention.ERROR ||
            session.lastTurn?.reason in setOf(
                LastTurn.Reason.FAILED,
                LastTurn.Reason.LIMIT,
                LastTurn.Reason.REFUSAL,
            )

    private fun resolveStartTime(
        session: LiveSessionSnapshot,
        existing: TrackedActive?,
        nowMs: Long,
    ): Long {
        val turnStart = session.turnStartedAtMs?.takeIf { it > 0L }
        if (turnStart != null) return turnStart + session.clockOffsetMs
        if (existing != null && existing.startedAtMs > 0L) return existing.startedAtMs
        return nowMs
    }

    private fun selectStickyLead(pool: List<LiveSessionSnapshot>): LiveSessionSnapshot {
        val sticky = stickyLeadKey
        if (sticky != null) {
            pool.firstOrNull { it.key == sticky }?.let { return it }
        }
        // Stable deterministic ordering by turn start time (ascending) then key, avoiding updatedAt thrashing.
        return pool.minWith(
            compareBy<LiveSessionSnapshot>(
                { it.turnStartedAtMs ?: trackedActive[it.key]?.startedAtMs ?: Long.MAX_VALUE },
                { it.key },
            ),
        )
    }

    private fun sortActiveSessions(
        waiting: List<LiveSessionSnapshot>,
        running: List<LiveSessionSnapshot>,
        leadKey: String,
    ): List<LiveSessionSnapshot> {
        val comparator = compareBy<LiveSessionSnapshot>(
            { if (it.isWaiting) 0 else 1 },
            { if (it.key == leadKey) 0 else 1 },
            { it.turnStartedAtMs ?: trackedActive[it.key]?.startedAtMs ?: Long.MAX_VALUE },
            { it.key },
        )
        return (waiting + running).sortedWith(comparator)
    }

    private fun isPlanFullyCompleted(plan: PlanProgress?, items: List<PlanItem>): Boolean {
        if (items.isNotEmpty()) {
            return items.all { it.status == PlanItem.Status.COMPLETED }
        }
        return plan != null && plan.total > 0 && plan.done >= plan.total
    }

    private fun effectiveActivePlan(session: LiveSessionSnapshot, digest: LiveSessionDigest?): PlanProgress? {
        val plan = session.plan ?: return null
        if (plan.total <= 0) return null
        val items = digest?.planItems.orEmpty()
        val sig = planSignature(plan, items)
        val completedRecord = completedPlansByKey[session.key]
        if (completedRecord != null &&
            isPlanFullyCompleted(plan, items) &&
            sig == completedRecord.signature
        ) {
            // Suppress stale 100%-completed Todo list carried over from an earlier turn.
            return null
        }
        return plan
    }

    private fun shouldShowPlanOnTerminal(
        key: String,
        plan: PlanProgress?,
        items: List<PlanItem>,
        turnStartedAtMs: Long?,
    ): Boolean {
        if (plan == null || plan.total <= 0) return false
        val sig = planSignature(plan, items) ?: return false
        val prior = completedPlansByKey[key]
        if (prior != null && isPlanFullyCompleted(plan, items) && prior.signature == sig) {
            // Already celebrated this completed plan on an earlier turn.
            return prior.celebratedTurnStartedAtMs == turnStartedAtMs
        }
        return true
    }

    private fun recordCompletedPlanIfFull(
        key: String,
        plan: PlanProgress?,
        items: List<PlanItem>,
        turnStartedAtMs: Long?,
    ) {
        if (!isPlanFullyCompleted(plan, items)) return
        val sig = planSignature(plan, items) ?: return
        completedPlansByKey[key] = CompletedPlanRecord(
            signature = sig,
            celebratedTurnStartedAtMs = turnStartedAtMs,
        )
    }

    private fun buildActiveTurnKey(turnStartedAtMs: Long?): String =
        "turn:${turnStartedAtMs ?: 0L}"

    private fun backgroundTerminalId(session: LiveSessionSnapshot): String {
        val last = session.lastTurn ?: return "open:${session.turnStartedAtMs ?: 0L}"
        return terminalId(last.endedAt.toLong(), last.reason)
    }

    private fun terminalId(endedAtMs: Long, reason: LastTurn.Reason?): String =
        "$endedAtMs:${reason?.rawValue ?: "done"}"
}
