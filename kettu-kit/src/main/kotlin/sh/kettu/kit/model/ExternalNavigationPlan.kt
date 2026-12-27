package sh.kettu.kit.model

import java.net.URLDecoder
import java.nio.charset.StandardCharsets
import java.util.Locale
import kotlin.math.max

/** Top-level tabs reachable from external entry points (notifications, live updates, widgets, deep links). */
enum class ExternalNavTab {
    SESSIONS,
    ARTIFACTS,
    ROUTINES,
    USAGE,
}

/** Destinations reachable from Android App Shortcuts, Quick Settings tiles, widgets, and `kettu://` system links. */
sealed class ExternalShortcutDestination {
    data class NewSession(val hostId: String? = null) : ExternalShortcutDestination()
    data object Requests : ExternalShortcutDestination()
    data class Search(val query: String? = null) : ExternalShortcutDestination()
    data object ScanPairingCode : ExternalShortcutDestination()
    data class Usage(val hostId: String? = null) : ExternalShortcutDestination()
    data object Home : ExternalShortcutDestination()
}

/** Planned tab + destination for a system App Shortcut or widget quick-entry deep link. */
data class ExternalShortcutPlan(
    val tab: ExternalNavTab,
    val destination: ExternalShortcutDestination,
    /** Whether the destination opens inside a host-scoped push when [hostFilter] targets another computer. */
    val needsHostScopedPush: Boolean = false,
)

/** Pure UI-independent route nodes for contextual back-stack planning. */
sealed class ExternalNavRoute {
    data class Project(val hostId: String, val path: String) : ExternalNavRoute()
    data class NoProject(val hostId: String) : ExternalNavRoute()
    data class Session(val hostId: String, val sessionId: String) : ExternalNavRoute()
    data class Task(val hostId: String, val taskId: String) : ExternalNavRoute()
    data class Bot(val hostId: String, val botId: String) : ExternalNavRoute()
    data class BotChat(
        val hostId: String,
        val botId: String,
        val chatId: String,
        val sessionId: String? = null,
    ) : ExternalNavRoute()
    data class Routine(val hostId: String, val routineId: String) : ExternalNavRoute()
    data class RoutineRun(val hostId: String, val sessionId: String) : ExternalNavRoute()
    /** Any non-container screen (search, overview, settings, etc.). */
    data object Other : ExternalNavRoute()
}

/** Known ownership metadata for a session opened from an external entry point. */
data class ExternalSessionContext(
    val hostId: String,
    val sessionId: String,
    val origin: SessionOrigin,
    val projectPath: String = "",
    val scratch: Boolean = false,
    val parentId: String? = null,
    val taskId: String? = null,
    val botId: String? = null,
    /** Owning host id for cross-host dispatched Bot work; defaults to [hostId]. */
    val botHomeHostId: String? = null,
    /** Backing Bot conversation id (`BotChat.id`) for `BOT_MAIN` sessions when resolved. */
    val botChatId: String? = null,
    val routineId: String? = null,
    /** True when the project exists and is not archived on its host. */
    val projectKnown: Boolean = false,
    /** True when the owning Bot still exists on its home host. */
    val botKnown: Boolean = false,
)

/** Planned navigation action for an external entry point. */
sealed class ExternalNavigationAction {
    /** User is already viewing the target; keep the current stack untouched. */
    data object KeepCurrent : ExternalNavigationAction()

    /** Switch to [tab] and install [stack]; [needsBackfill] requests silent parent backfill once details load. */
    data class Replace(
        val tab: ExternalNavTab,
        val stack: List<ExternalNavRoute>,
        val needsBackfill: Boolean,
    ) : ExternalNavigationAction()
}

/**
 * Pure planner that synthesizes contextual back stacks for notifications, live updates, widgets,
 * and deep links while preserving existing stacks on warm launches.
 */
object ExternalNavigationPlanner {
    private data class DesiredTarget(
        val tab: ExternalNavTab,
        val parents: List<ExternalNavRoute>,
        val leaf: ExternalNavRoute,
        val needsBackfill: Boolean,
    )

    /**
     * 规划从外部入口（通知、实时活动、小组件、深链）打开会话时的目标 Tab 与返回栈。
     *
     * 当 [projectStyle] 为 [HomeProjectStyle.TREE] 时，普通项目与无项目会话直接落回 Home，
     * 不再强行插入 `Project` / `NoProject` 中间层（由首页展开树承接上下文）。
     */
    fun planSession(
        currentTab: ExternalNavTab,
        currentStacks: Map<ExternalNavTab, List<ExternalNavRoute>>,
        hostId: String,
        sessionId: String,
        context: ExternalSessionContext?,
        hintRoutine: Boolean = false,
        projectStyle: HomeProjectStyle = HomeProjectStyle.DRILLDOWN,
    ): ExternalNavigationAction {
        val target = desiredSessionTarget(hostId, sessionId, context, hintRoutine, projectStyle)
        val currentStack = currentStacks[currentTab].orEmpty()

        // Rule 1: Already viewing the target page — keep the existing back stack intact.
        if (isViewingSameSession(currentStack.lastOrNull(), hostId, sessionId, context)) {
            return ExternalNavigationAction.KeepCurrent
        }

        // Rule 2: Already on target tab with a matching parent — preserve parent context.
        if (currentTab == target.tab) {
            val parentId = context?.parentId
            if (parentId != null &&
                currentStack.lastOrNull() == ExternalNavRoute.Session(hostId, parentId) &&
                target.leaf is ExternalNavRoute.Session
            ) {
                return ExternalNavigationAction.Replace(
                    tab = target.tab,
                    stack = currentStack + target.leaf,
                    needsBackfill = target.needsBackfill,
                )
            }

            val directParent = target.parents.lastOrNull()
            val parentIndex = if (directParent != null) currentStack.lastIndexOf(directParent) else -1
            if (parentIndex >= 0) {
                val preserved = currentStack.subList(0, parentIndex + 1)
                return ExternalNavigationAction.Replace(
                    tab = target.tab,
                    stack = preserved + target.leaf,
                    needsBackfill = target.needsBackfill,
                )
            }
        }

        // Rule 3: Cold launch or cross-context jump — synthesize complete ownership stack.
        return ExternalNavigationAction.Replace(
            tab = target.tab,
            stack = target.parents + target.leaf,
            needsBackfill = target.needsBackfill,
        )
    }

    /**
     * 规划从外部入口打开工作流任务时的目标 Tab 与返回栈。
     * 展开树模式下直接 `[Task]` 落回 Home，两层列表模式下保留 `[Project, Task]`。
     */
    fun planTask(
        currentTab: ExternalNavTab,
        currentStacks: Map<ExternalNavTab, List<ExternalNavRoute>>,
        hostId: String,
        taskId: String,
        projectPath: String?,
        projectKnown: Boolean,
        projectStyle: HomeProjectStyle = HomeProjectStyle.DRILLDOWN,
    ): ExternalNavigationAction {
        val leaf = ExternalNavRoute.Task(hostId, taskId)
        val currentStack = currentStacks[currentTab].orEmpty()
        if (currentStack.lastOrNull() == leaf) {
            return ExternalNavigationAction.KeepCurrent
        }

        val parent = if (projectStyle == HomeProjectStyle.DRILLDOWN && !projectPath.isNullOrEmpty() && projectKnown) {
            ExternalNavRoute.Project(hostId, projectPath)
        } else {
            null
        }

        if (currentTab == ExternalNavTab.SESSIONS && parent != null) {
            val parentIndex = currentStack.lastIndexOf(parent)
            if (parentIndex >= 0) {
                val preserved = currentStack.subList(0, parentIndex + 1)
                return ExternalNavigationAction.Replace(
                    tab = ExternalNavTab.SESSIONS,
                    stack = preserved + leaf,
                    needsBackfill = false,
                )
            }
        }

        val stack = if (parent != null) listOf(parent, leaf) else listOf(leaf)
        return ExternalNavigationAction.Replace(
            tab = ExternalNavTab.SESSIONS,
            stack = stack,
            needsBackfill = false,
        )
    }

    /**
     * 冷启动会话元数据到达后静默补全父级路由。
     * 展开树模式下不会为普通项目或无项目会话回填 `Project` / `NoProject` 中间层。
     */
    fun backfillSession(
        tab: ExternalNavTab,
        currentStack: List<ExternalNavRoute>,
        context: ExternalSessionContext,
        projectStyle: HomeProjectStyle = HomeProjectStyle.DRILLDOWN,
    ): List<ExternalNavRoute>? {
        if (currentStack.size != 1) return null
        val only = currentStack.first()
        val matchesLeaf = when (only) {
            is ExternalNavRoute.Session -> only.hostId == context.hostId && only.sessionId == context.sessionId
            is ExternalNavRoute.RoutineRun -> only.hostId == context.hostId && only.sessionId == context.sessionId
            is ExternalNavRoute.BotChat -> only.sessionId == context.sessionId &&
                only.hostId == (context.botHomeHostId ?: context.hostId)
            else -> false
        }
        if (!matchesLeaf) return null

        val target = desiredSessionTarget(
            hostId = context.hostId,
            sessionId = context.sessionId,
            context = context,
            hintRoutine = tab == ExternalNavTab.ROUTINES,
            projectStyle = projectStyle,
        )
        if (target.tab != tab) return null
        val leaf = if (only is ExternalNavRoute.Session && target.leaf is ExternalNavRoute.BotChat) {
            target.leaf
        } else {
            only
        }
        val nextStack = target.parents + leaf
        return if (nextStack == currentStack) null else nextStack
    }

    /**
     * Returns true when opening a host-scoped Usage / Routines entry requires pushing a dedicated
     * host page because the user's current computer filter points to a different host.
     */
    fun needsHostScopedPush(targetHostId: String?, currentHostFilter: String?): Boolean {
        if (targetHostId.isNullOrEmpty() || currentHostFilter.isNullOrEmpty()) return false
        return currentHostFilter != targetHostId
    }

    /** Non-negative count of waiting permissions outside the currently focused session or project. */
    fun waitingPermissionCountElsewhere(totalCount: Int, excludedCount: Int): Int =
        max(0, totalCount - max(0, excludedCount))

    /** Canonical App Shortcut identifiers shared between `shortcuts.xml`, `ShortcutManagerCompat`, and intent routing. */
    const val SHORTCUT_NEW_SESSION: String = "kettu_new_session"
    const val SHORTCUT_REQUESTS: String = "kettu_requests"
    const val SHORTCUT_SEARCH: String = "kettu_search"
    const val SHORTCUT_SCAN_PAIR: String = "kettu_scan_pair"
    const val SHORTCUT_USAGE: String = "kettu_usage"

    /**
     * Parses a system shortcut deep link (`kettu://new-session`, `kettu://requests`, `kettu://overview`,
     * `kettu://search`, `kettu://pair`, `kettu://usage[/<hostId>]`, `kettu://home`) or canonical
     * shortcut identifier (`kettu_new_session`, `kettu_requests`, `kettu_search`, `kettu_scan_pair`,
     * `kettu_usage`) into an [ExternalShortcutDestination]. Returns `null` for unrecognized inputs.
     */
    fun parseShortcutDestination(raw: String?): ExternalShortcutDestination? {
        val trimmed = raw?.trim()?.takeIf { it.isNotEmpty() } ?: return null
        if (trimmed.any { it == '\n' || it == '\r' || it == '\u0000' }) return null

        // Direct shortcut ID lookup.
        when (trimmed.lowercase(Locale.ROOT)) {
            SHORTCUT_NEW_SESSION -> return ExternalShortcutDestination.NewSession()
            SHORTCUT_REQUESTS -> return ExternalShortcutDestination.Requests
            SHORTCUT_SEARCH -> return ExternalShortcutDestination.Search()
            SHORTCUT_SCAN_PAIR -> return ExternalShortcutDestination.ScanPairingCode
            SHORTCUT_USAGE -> return ExternalShortcutDestination.Usage()
        }

        if (!trimmed.regionMatches(0, "kettu://", 0, 8, ignoreCase = true)) return null
        val afterScheme = trimmed.substring(8)
        val beforeFragment = afterScheme.substringBefore('#')
        val authorityAndPath = beforeFragment.substringBefore('?')
        val rawQuery = if ('?' in beforeFragment) beforeFragment.substringAfter('?') else null

        val slashIdx = authorityAndPath.indexOf('/')
        val host = (if (slashIdx >= 0) authorityAndPath.substring(0, slashIdx) else authorityAndPath)
            .lowercase(Locale.ROOT)
        val pathSegment = if (slashIdx >= 0) {
            authorityAndPath.substring(slashIdx + 1).trim('/').takeIf { it.isNotEmpty() }
                ?.substringBefore('/')
                ?.let(::safeDecodeQueryValue)
        } else {
            null
        }
        val params = parseQueryParams(rawQuery)

        return when (host) {
            "new-session", "new_session", "new" -> ExternalShortcutDestination.NewSession(
                hostId = params["host"] ?: params["hostId"] ?: pathSegment,
            )
            "requests", "overview", "waiting" -> ExternalShortcutDestination.Requests
            "search" -> ExternalShortcutDestination.Search(
                query = params["q"] ?: params["query"],
            )
            "pair", "scan", "add-device" -> ExternalShortcutDestination.ScanPairingCode
            "usage", "limits", "plan-limits" -> ExternalShortcutDestination.Usage(
                hostId = params["host"] ?: params["hostId"] ?: pathSegment,
            )
            "home", "sessions" -> ExternalShortcutDestination.Home
            else -> null
        }
    }

    /**
     * Plans the target tab and host-scoping behavior for a system App Shortcut or widget quick-entry
     * destination so Home, Requests, New session, Search, Pairing, and Usage all land predictably.
     */
    fun planShortcut(
        destination: ExternalShortcutDestination,
        currentHostFilter: String? = null,
    ): ExternalShortcutPlan = when (destination) {
        is ExternalShortcutDestination.NewSession -> ExternalShortcutPlan(
            tab = ExternalNavTab.SESSIONS,
            destination = destination,
        )
        ExternalShortcutDestination.Requests -> ExternalShortcutPlan(
            tab = ExternalNavTab.SESSIONS,
            destination = destination,
        )
        is ExternalShortcutDestination.Search -> ExternalShortcutPlan(
            tab = ExternalNavTab.SESSIONS,
            destination = destination,
        )
        ExternalShortcutDestination.ScanPairingCode -> ExternalShortcutPlan(
            tab = ExternalNavTab.SESSIONS,
            destination = destination,
        )
        is ExternalShortcutDestination.Usage -> ExternalShortcutPlan(
            tab = ExternalNavTab.USAGE,
            destination = destination,
            needsHostScopedPush = needsHostScopedPush(destination.hostId, currentHostFilter),
        )
        ExternalShortcutDestination.Home -> ExternalShortcutPlan(
            tab = ExternalNavTab.SESSIONS,
            destination = destination,
        )
    }

    /** Convenience helper combining [parseShortcutDestination] and [planShortcut]. */
    fun planShortcutUri(
        raw: String?,
        currentHostFilter: String? = null,
    ): ExternalShortcutPlan? {
        val destination = parseShortcutDestination(raw) ?: return null
        return planShortcut(destination, currentHostFilter)
    }

    private fun parseQueryParams(rawQuery: String?): Map<String, String> {
        if (rawQuery.isNullOrBlank()) return emptyMap()
        val out = LinkedHashMap<String, String>()
        for (pair in rawQuery.split('&')) {
            if (pair.isEmpty()) continue
            val eq = pair.indexOf('=')
            val key = (if (eq >= 0) pair.substring(0, eq) else pair).trim()
            if (key.isEmpty()) continue
            val rawVal = if (eq >= 0) pair.substring(eq + 1) else ""
            val decoded = safeDecodeQueryValue(rawVal)?.trim().orEmpty()
            if (decoded.isNotEmpty()) {
                out[key] = decoded
            }
        }
        return out
    }

    private fun safeDecodeQueryValue(raw: String): String? = runCatching {
        URLDecoder.decode(raw, StandardCharsets.UTF_8.name())
    }.getOrNull()

    private fun desiredSessionTarget(
        hostId: String,
        sessionId: String,
        context: ExternalSessionContext?,
        hintRoutine: Boolean,
        projectStyle: HomeProjectStyle,
    ): DesiredTarget {
        if (context == null) {
            return if (hintRoutine) {
                DesiredTarget(
                    tab = ExternalNavTab.ROUTINES,
                    parents = emptyList(),
                    leaf = ExternalNavRoute.RoutineRun(hostId, sessionId),
                    needsBackfill = true,
                )
            } else {
                DesiredTarget(
                    tab = ExternalNavTab.SESSIONS,
                    parents = emptyList(),
                    leaf = ExternalNavRoute.Session(hostId, sessionId),
                    needsBackfill = true,
                )
            }
        }

        return when (context.origin) {
            SessionOrigin.BOT_MAIN -> {
                val botId = context.botId
                val botHomeHostId = context.botHomeHostId ?: hostId
                val chatId = context.botChatId?.takeIf { it.isNotBlank() }
                when {
                    !botId.isNullOrEmpty() && context.botKnown && chatId != null -> DesiredTarget(
                        tab = ExternalNavTab.SESSIONS,
                        parents = listOf(ExternalNavRoute.Bot(botHomeHostId, botId)),
                        leaf = ExternalNavRoute.BotChat(
                            hostId = botHomeHostId,
                            botId = botId,
                            chatId = chatId,
                            sessionId = sessionId,
                        ),
                        needsBackfill = false,
                    )
                    !botId.isNullOrEmpty() && context.botKnown -> DesiredTarget(
                        tab = ExternalNavTab.SESSIONS,
                        parents = listOf(ExternalNavRoute.Bot(botHomeHostId, botId)),
                        leaf = ExternalNavRoute.Session(hostId, sessionId),
                        needsBackfill = false,
                    )
                    else -> DesiredTarget(
                        tab = ExternalNavTab.SESSIONS,
                        parents = emptyList(),
                        leaf = ExternalNavRoute.Session(hostId, sessionId),
                        needsBackfill = false,
                    )
                }
            }
            SessionOrigin.BOT_WORK -> {
                val leaf = ExternalNavRoute.Session(hostId, sessionId)
                val botId = context.botId
                if (!botId.isNullOrEmpty() && context.botKnown) {
                    DesiredTarget(
                        tab = ExternalNavTab.SESSIONS,
                        parents = listOf(ExternalNavRoute.Bot(context.botHomeHostId ?: hostId, botId)),
                        leaf = leaf,
                        needsBackfill = false,
                    )
                } else {
                    DesiredTarget(
                        tab = ExternalNavTab.SESSIONS,
                        parents = emptyList(),
                        leaf = leaf,
                        needsBackfill = false,
                    )
                }
            }
            SessionOrigin.ROUTINE -> {
                val leaf = ExternalNavRoute.RoutineRun(hostId, sessionId)
                val routineId = context.routineId
                if (!routineId.isNullOrEmpty()) {
                    DesiredTarget(
                        tab = ExternalNavTab.ROUTINES,
                        parents = listOf(ExternalNavRoute.Routine(hostId, routineId)),
                        leaf = leaf,
                        needsBackfill = false,
                    )
                } else {
                    DesiredTarget(
                        tab = ExternalNavTab.ROUTINES,
                        parents = emptyList(),
                        leaf = leaf,
                        needsBackfill = true,
                    )
                }
            }
            SessionOrigin.TASK -> {
                val leaf = ExternalNavRoute.Session(hostId, sessionId)
                val parents = mutableListOf<ExternalNavRoute>()
                if (projectStyle == HomeProjectStyle.DRILLDOWN &&
                    !context.scratch &&
                    context.projectPath.isNotEmpty() &&
                    context.projectKnown
                ) {
                    parents.add(ExternalNavRoute.Project(hostId, context.projectPath))
                }
                if (!context.taskId.isNullOrEmpty()) {
                    parents.add(ExternalNavRoute.Task(hostId, context.taskId))
                }
                DesiredTarget(
                    tab = ExternalNavTab.SESSIONS,
                    parents = parents,
                    leaf = leaf,
                    needsBackfill = false,
                )
            }
            SessionOrigin.USER, SessionOrigin.SUBAGENT, SessionOrigin.UNKNOWN -> {
                val leaf = ExternalNavRoute.Session(hostId, sessionId)
                if (projectStyle == HomeProjectStyle.TREE) {
                    // 展开树模式下直接返回首页（由首页自动展开所属项目）
                    DesiredTarget(
                        tab = ExternalNavTab.SESSIONS,
                        parents = emptyList(),
                        leaf = leaf,
                        needsBackfill = false,
                    )
                } else if (context.scratch) {
                    DesiredTarget(
                        tab = ExternalNavTab.SESSIONS,
                        parents = listOf(ExternalNavRoute.NoProject(hostId)),
                        leaf = leaf,
                        needsBackfill = false,
                    )
                } else if (context.projectPath.isNotEmpty() && context.projectKnown) {
                    DesiredTarget(
                        tab = ExternalNavTab.SESSIONS,
                        parents = listOf(ExternalNavRoute.Project(hostId, context.projectPath)),
                        leaf = leaf,
                        needsBackfill = false,
                    )
                } else {
                    DesiredTarget(
                        tab = ExternalNavTab.SESSIONS,
                        parents = emptyList(),
                        leaf = leaf,
                        needsBackfill = false,
                    )
                }
            }
        }
    }

    private fun isViewingSameSession(
        top: ExternalNavRoute?,
        hostId: String,
        sessionId: String,
        context: ExternalSessionContext?,
    ): Boolean = when (top) {
        is ExternalNavRoute.Session -> top.hostId == hostId && top.sessionId == sessionId
        is ExternalNavRoute.RoutineRun -> top.hostId == hostId && top.sessionId == sessionId
        is ExternalNavRoute.BotChat -> {
            val botId = context?.botId
            val botHomeHostId = context?.botHomeHostId ?: hostId
            val targetChatId = context?.botChatId?.takeIf { it.isNotBlank() }
            context?.origin == SessionOrigin.BOT_MAIN &&
                botId != null &&
                top.hostId == botHomeHostId &&
                top.botId == botId &&
                (
                    (top.sessionId != null && top.sessionId == sessionId) ||
                        (targetChatId != null && top.chatId == targetChatId)
                    )
        }
        else -> false
    }
}
