package cn.sparkon.tutti.ui.home

import androidx.compose.runtime.Immutable
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.ui.common.LazyListKeyUtils
import sh.kettu.kit.model.BotStatus
import sh.kettu.kit.model.LastTurn
import sh.kettu.kit.model.Project
import sh.kettu.kit.model.ProjectIcon
import sh.kettu.kit.model.ProjectOrderItem
import sh.kettu.kit.model.SessionAttention
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.SessionWork
import sh.kettu.kit.model.StepState
import sh.kettu.kit.model.TaskStatus
import sh.kettu.kit.model.TaskStepSummary
import sh.kettu.kit.model.TaskSummary
import sh.kettu.kit.model.allTaskStepSessionIds
import sh.kettu.kit.model.buildWorkflowStepRows
import sh.kettu.kit.model.waitsForTasks
import sh.kettu.kit.model.work
import java.util.Locale

// ============================================================================
// Home & Project tree model (1:1 with iOS HomeTree.swift, reused by Home,
// ProjectPage, Overview, and global RequestStore).
// ============================================================================

/** A child row beneath a top-level session or workflow task: a sub-session or a started step. */
@Immutable
internal data class HomeChild(
    val session: SessionSummary? = null,
    val step: TaskStepSummary? = null,
    val level: Int = 1,
    val subagents: List<SessionSummary> = emptyList(),
    val startedHere: Boolean = false,
    val roundNumber: Int? = null,
    val isLatestRound: Boolean = true,
    val sessionIdOverride: String? = null,
    val agentIdOverride: String? = null,
    val hostId: String? = null,
    val hostName: String? = null,
) {
    val id: String
        get() = when {
            step != null && roundNumber != null && !sessionIdOverride.isNullOrBlank() -> "step/${step.id}/$sessionIdOverride"
            step != null -> "step/${step.id}"
            session != null -> session.id
            else -> ""
        }

    val sessionId: String?
        get() = sessionIdOverride?.takeIf { it.isNotBlank() }
            ?: step?.sessionId?.takeIf { it.isNotBlank() }
            ?: session?.id

    val agentId: String?
        get() = agentIdOverride ?: session?.agentId ?: step?.agentId

    val asking: SessionSummary? by lazy(LazyThreadSafetyMode.PUBLICATION) {
        if (session != null && session.isWaitingUser) {
            session
        } else {
            subagents.firstOrNull { it.isWaitingUser }
        }
    }

    val waits: Boolean
        get() = asking != null || (isLatestRound && (step?.state == StepState.NEEDS_YOU || !step?.question.isNullOrBlank()))

    val failed: Boolean
        get() = (isLatestRound && step?.state == StepState.ERROR) ||
            session?.lastTurn?.reason == LastTurn.Reason.FAILED ||
            session?.lastTurn?.reason == LastTurn.Reason.LIMIT

    val interrupted: Boolean
        get() = session?.isInterrupted == true

    /** Its session replied and background tasks go on: neither running nor done. */
    val waitsOnBackground: Boolean
        get() = !waits && !running && session?.waitsForTasks == true

    val running: Boolean by lazy(LazyThreadSafetyMode.PUBLICATION) {
        val own = when {
            step != null -> (isLatestRound && step.state == StepState.RUNNING) || session?.isWorking == true
            session != null -> session.isWorking
            else -> false
        }
        own || (session?.waitsForTasks != true && subagents.any { it.isWorking })
    }

    val isUnread: Boolean
        get() = session?.attention == SessionAttention.UNREAD

    /** Whether this child row should render the unread indicator (Waiting > Running > Failed > Interrupted > Unread). */
    val showsUnreadDot: Boolean
        get() = isUnread && !waits && !running && !failed && !interrupted
}

/** Priority bucket: NeedsYou > Running > Recent. */
internal enum class HomeGroup { NeedsYou, Running, Recent }

/** Top-level tree node: a user session or workflow task with its child rows and sub-agents. */
@Immutable
internal data class HomeNode(
    val host: HostModel,
    val hostState: HostUiState,
    val session: SessionSummary? = null,
    val task: TaskSummary? = null,
    val children: List<HomeChild> = emptyList(),
    val subagents: List<SessionSummary> = emptyList(),
    val taskScratch: Boolean = false,
) : ProjectOrderItem {
    val parentId: String get() = session?.id ?: task?.id ?: ""
    val id: String get() = "${host.id}/$parentId"
    val isTask: Boolean get() = task != null
    /** Collision-free LazyList discriminator separating sessions and workflow tasks with identical raw IDs. */
    val stableListKey: String get() = "${host.id}/${if (isTask) "task" else "session"}/$parentId"

    val title: String
        get() = when {
            session != null -> session.displayTitle
            task != null -> task.title.ifBlank { task.workflowName }
            else -> ""
        }

    override val itemId: String get() = parentId
    override val sortTitle: String get() = title

    override val createdAt: Double
        get() = when {
            session != null -> session.createdAt
            task != null -> task.createdAt
            else -> 0.0
        }

    override val updatedAt: Double by lazy(LazyThreadSafetyMode.PUBLICATION) {
        when {
            session != null -> session.updatedAt
            task != null -> maxOf(task.updatedAt, children.firstOrNull { it.startedHere }?.session?.updatedAt ?: 0.0)
            else -> 0.0
        }
    }

    override val pinnedAt: Double?
        get() = session?.pinnedAt ?: task?.pinnedAt

    val projectPath: String
        get() = session?.projectPath ?: task?.projectPath ?: ""

    val projectOwner: String?
        get() = session?.projectOwner

    /** Originating top-level session adopted under this workflow task, if any. */
    val startedHereSession: SessionSummary?
        get() = children.firstOrNull { it.startedHere }?.session

    val scratch: Boolean
        get() = session?.scratch ?: taskScratch

    private fun hasUnloadedNeedsYouStep(): Boolean {
        val currentTask = task ?: return false
        val needsYouSteps = currentTask.steps.filter { it.state == StepState.NEEDS_YOU }
        if (needsYouSteps.isEmpty()) {
            return children.none { it.step != null && it.session != null }
        }
        return needsYouSteps.any { step ->
            children.none { child -> child.step?.id == step.id && child.isLatestRound && child.session != null }
        }
    }

    val ownWaits: Boolean
        get() = when {
            session != null -> session.isWaitingUser
            task != null -> task.hasOwnBlockingTaskNeed(
                stepSessionWaits = children.any { it.step != null && it.asking != null },
                hasUnloadedNeedsYouStep = hasUnloadedNeedsYouStep(),
            )
            else -> false
        }

    val ownRuns: Boolean
        get() = when {
            session != null -> session.isWorking
            task != null -> task.status == TaskStatus.RUNNING && task.running
            else -> false
        }

    val askingSubagent: SessionSummary? by lazy(LazyThreadSafetyMode.PUBLICATION) {
        subagents.firstOrNull { it.isWaitingUser }
    }

    val needsYou: Boolean by lazy(LazyThreadSafetyMode.PUBLICATION) {
        ownWaits || askingSubagent != null || children.any { it.waits }
    }

    val running: Boolean by lazy(LazyThreadSafetyMode.PUBLICATION) {
        // Sub-agents that a reply left running are its background tasks.
        ownRuns || (session?.waitsForTasks != true && subagents.any { it.isWorking }) || children.any { it.running }
    }

    /** Its session replied and background tasks go on: neither running nor done. */
    val waitsOnBackground: Boolean
        get() = !needsYou && !running && session?.waitsForTasks == true

    val ownUnread: Boolean
        get() = (session?.attention == SessionAttention.UNREAD) || (task?.unread == true)

    val hasUnreadChild: Boolean by lazy(LazyThreadSafetyMode.PUBLICATION) {
        children.any { it.isUnread }
    }

    val isUnread: Boolean by lazy(LazyThreadSafetyMode.PUBLICATION) {
        ownUnread || hasUnreadChild
    }

    /**
     * Unread state applicable to this parent row given whether its child list is [expanded].
     * Unread children roll up to the parent row only while collapsed; when expanded, each child row
     * renders its own unread indicator and the parent row reflects only [ownUnread].
     */
    fun isUnreadForRow(expanded: Boolean): Boolean =
        if (expanded) ownUnread else isUnread

    /**
     * Whether this row should render the unread indicator (dot and unread title emphasis),
     * preserving the tree status priority: Waiting > Running > Limit/Failed > Unread.
     */
    fun showsUnreadIndicator(expanded: Boolean): Boolean =
        isUnreadForRow(expanded) && !needsYou && !running && stoppedReason == null

    val stoppedReason: LastTurn.Reason?
        get() = when {
            session != null -> session.lastTurn?.reason?.takeIf {
                it == LastTurn.Reason.LIMIT || it == LastTurn.Reason.FAILED
            }
            task != null && task.error -> LastTurn.Reason.FAILED
            else -> null
        }

    val group: HomeGroup by lazy(LazyThreadSafetyMode.PUBLICATION) {
        when {
            needsYou -> HomeGroup.NeedsYou
            running || task?.status == TaskStatus.RUNNING -> HomeGroup.Running
            else -> HomeGroup.Recent
        }
    }

    /** Total count of waiting user requests across this node and its descendants. */
    val requestsCount: Int by lazy(LazyThreadSafetyMode.PUBLICATION) {
        var count = 0
        for (child in children) {
            val childWaits = if (child.step != null) {
                child.session?.isWaitingUser != true && child.subagents.any { it.isWaitingUser }
            } else {
                child.waits
            }
            if (childWaits) count++
        }
        for (sub in subagents) {
            if (sub.isWaitingUser) count++
        }
        when {
            session != null && session.isWaitingUser -> count += 1
            task != null -> {
                if (ownWaits) {
                    count += maxOf(1, task.steps.count { it.state == StepState.NEEDS_YOU })
                } else {
                    count += children.count { it.step != null && it.session?.isWaitingUser == true }
                }
            }
        }
        count
    }

    val requestAgents: List<String>
        get() = buildList {
            if (session != null && session.isWaitingUser) add(session.agentId)
            if (task != null && task.status == TaskStatus.RUNNING) {
                addAll(task.steps.filter { it.state == StepState.NEEDS_YOU }.mapNotNull { it.agentId })
            }
            addAll(subagents.filter { it.isWaitingUser }.map { it.agentId })
            addAll(children.mapNotNull { it.asking?.agentId })
        }

    val runningAgents: List<String>
        get() = buildList {
            if (session != null && ownRuns) add(session.agentId)
            if (task != null && task.status == TaskStatus.RUNNING) {
                addAll(task.steps.filter { it.state == StepState.RUNNING || it.state == StepState.NEEDS_YOU }.mapNotNull { it.agentId })
            }
            addAll(subagents.filter { it.isWorking }.map { it.agentId })
            addAll(children.filter { it.running }.mapNotNull { it.agentId })
        }

    val isInterrupted: Boolean by lazy(LazyThreadSafetyMode.PUBLICATION) {
        session?.isInterrupted == true ||
            task?.status == TaskStatus.CANCELLED ||
            children.any { it.interrupted }
    }

    /** Sessions expand automatically when a sub-session is running or waiting; tasks default collapsed. */
    val defaultOpen: Boolean by lazy(LazyThreadSafetyMode.PUBLICATION) {
        !isTask && children.any { it.running || it.waits }
    }

    /** True when this node's title, branch, or any child row contains [query] (case-insensitive). */
    fun matches(query: String): Boolean {
        val needle = query.trim().lowercase(Locale.ROOT)
        if (needle.isEmpty()) return true
        if (title.lowercase(Locale.ROOT).contains(needle)) return true
        if (session?.branch?.lowercase(Locale.ROOT)?.contains(needle) == true) return true
        if (task?.branch?.lowercase(Locale.ROOT)?.contains(needle) == true) return true
        return children.any { child ->
            child.session?.displayTitle?.lowercase(Locale.ROOT)?.contains(needle) == true ||
                child.session?.branch?.lowercase(Locale.ROOT)?.contains(needle) == true ||
                child.step?.name?.lowercase(Locale.ROOT)?.contains(needle) == true
        }
    }
}

internal val SessionSummary.isWaitingUser: Boolean
    get() = permissionCount > 0 || attention == SessionAttention.PERMISSION

/** Whether the agent is at work; not while it only waits on background tasks. */
internal val SessionSummary.isWorking: Boolean
    get() = work == SessionWork.Running || status == SessionStatus.STARTING

/** Whether a turn is open that can be stopped, also when it only waits on background tasks. */
internal val SessionSummary.hasOpenTurn: Boolean
    get() = status.isRunning || status == SessionStatus.STARTING

internal val SessionSummary.displayTitle: String
    get() = title?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Untitled session")

/**
 * 单台主机在某一 [HostUiState] 引用下的不可变派生缓存：
 * 首页列表、总览角标、电脑切换胶囊与项目详情共享同一棵树与项目行快照，
 * 将单次主机刷新引起的 5~6 遍重复全量建树归并为 1 次。
 */
internal class HostHomeDerivedCache(
    val host: HostModel,
    val state: HostUiState,
    val tree: List<HomeNode>,
) {
    val projects: List<HomeProject> by lazy(LazyThreadSafetyMode.PUBLICATION) {
        HomeProject.computeRowsForHost(host = host, state = state, tree = tree)
    }

    val overviewAttentionCount: Int by lazy(LazyThreadSafetyMode.PUBLICATION) {
        tree.count { it.needsYou }
    }

    val runningCount: Int by lazy(LazyThreadSafetyMode.PUBLICATION) {
        tree.count { it.running && !it.needsYou }
    }

    val needsCount: Int by lazy(LazyThreadSafetyMode.PUBLICATION) {
        var total = state.waitingBotWorkSessions.size
        val workCountByBot = HashMap<String, Int>()
        for (ws in state.waitingBotWorkSessions) {
            ws.bot?.botId?.let { bid -> workCountByBot[bid] = (workCountByBot[bid] ?: 0) + 1 }
        }
        val coveredBotMainIds = HashSet<String>()
        for (ms in state.waitingBotMainSessions) {
            val matchedBot = ms.bot?.botId?.let { state.bot(it) }
                ?: state.bots.firstOrNull { b -> b.mainSessionId == ms.id || b.chatForSessionId(ms.id) != null }
            if (matchedBot?.chatForSessionId(ms.id)?.archived == true) continue
            total += 1
            (ms.bot?.botId ?: matchedBot?.id)?.let { coveredBotMainIds.add(it) }
        }
        for (bot in state.bots) {
            if (bot.needsYouCount <= 0 && bot.effectiveStatus != BotStatus.NEEDS_YOU) continue
            if (bot.id in coveredBotMainIds) continue
            if (bot.defaultChat?.archived == true) continue
            val workCovered = workCountByBot[bot.id] ?: 0
            if (workCovered > 0 && workCovered >= bot.needsYouCount) continue
            total += 1
        }
        for (node in tree) {
            total += node.requestsCount
        }
        total
    }
}

/** 读取或构建与 `(host, state)` 精确绑定的单槽首页派生缓存（按引用相等 `===` 命中）。 */
internal fun hostHomeDerivedCache(host: HostModel, state: HostUiState): HostHomeDerivedCache {
    val existing = host.homeDerivedCache as? HostHomeDerivedCache
    if (existing != null && existing.state === state) {
        return existing
    }
    val fresh = HostHomeDerivedCache(
        host = host,
        state = state,
        tree = computeHostHomeTree(host, state),
    )
    host.homeDerivedCache = fresh
    return fresh
}

/** Builds the Home/Project tree for one host (excluding archived, prepared, and Bot sessions). */
internal fun buildHostHomeTree(host: HostModel, state: HostUiState): List<HomeNode> =
    hostHomeDerivedCache(host, state).tree

private fun computeHostHomeTree(host: HostModel, state: HostUiState): List<HomeNode> {
    val liveSessions = LazyListKeyUtils.deduplicateByKey(
        state.sessions.filter {
            it.prepared == null && !state.isSessionArchived(it.id) && !it.isHiddenFromNormalProjectList
        },
    ) { it.id }
    val byId = liveSessions.associateBy { it.id }

    val kids = mutableMapOf<String, MutableList<SessionSummary>>()
    val agents = mutableMapOf<String, MutableList<SessionSummary>>()

    for (s in liveSessions) {
        val parent = s.parentId ?: continue
        when (s.origin) {
            SessionOrigin.USER -> kids.getOrPut(parent) { mutableListOf() }.add(s)
            SessionOrigin.SUBAGENT -> agents.getOrPut(parent) { mutableListOf() }.add(s)
            else -> Unit
        }
    }
    kids.values.forEach { list -> list.sortWith(compareBy<SessionSummary> { it.createdAt }.thenBy { it.id }) }
    agents.values.forEach { list -> list.sortWith(compareBy<SessionSummary> { it.createdAt }.thenBy { it.id }) }

    fun collectChildren(parentId: String, level: Int, seen: MutableSet<String>): List<HomeChild> {
        val out = mutableListOf<HomeChild>()
        for (child in kids[parentId].orEmpty()) {
            if (!seen.add(child.id)) continue
            out.add(HomeChild(session = child, level = level, subagents = agents[child.id].orEmpty()))
            out.addAll(collectChildren(child.id, 2, seen))
        }
        for (sub in agents[parentId].orEmpty()) {
            if (!seen.add(sub.id)) continue
            out.addAll(collectChildren(sub.id, level, seen))
        }
        return out
    }

    val liveTasks = LazyListKeyUtils.deduplicateByKey(
        state.tasks.filter { it.archivedAt == null },
    ) { it.id }
    val stepSessionIds = state.tasks.flatMap(::allTaskStepSessionIds).toSet()
    val allSessionsById = LinkedHashMap<String, SessionSummary>(
        state.taskSessionsById.size + state.archivedSessions.size + state.sessions.size,
    )
    allSessionsById.putAll(state.taskSessionsById)
    for (s in state.archivedSessions) allSessionsById[s.id] = s
    for (s in state.sessions) allSessionsById[s.id] = s

    val registeredProjectPaths = registeredProjectPathKeys(state.projects)
    val scratchSessionPaths = HashSet<String>()
    for (s in allSessionsById.values) {
        if (!s.scratch) continue
        val normalized = normalizeProjectPathKey(s.projectPath)
        if (normalized.isNotEmpty()) scratchSessionPaths.add(normalized)
    }

    val startedFrom = mutableMapOf<String, String>()
    for (task in liveTasks.sortedByDescending { it.createdAt }) {
        val originId = task.from?.sessionId ?: continue
        if (originId in startedFrom) continue
        val originSession = byId[originId] ?: continue
        if (originSession.origin == SessionOrigin.USER && originSession.parentId == null) {
            startedFrom[originId] = task.id
        }
    }
    val taskOrigins = startedFrom.entries.associate { (sid, tid) -> tid to sid }

    val nodes = mutableListOf<HomeNode>()
    for (s in liveSessions) {
        if (s.origin != SessionOrigin.USER) continue
        val parent = s.parentId
        if (parent != null && (parent in byId || parent in stepSessionIds)) continue
        if (s.id in startedFrom) continue
        val seen = mutableSetOf(s.id)
        val childRows = collectChildren(s.id, 1, seen)
        nodes.add(
            HomeNode(
                host = host,
                hostState = state,
                session = s,
                children = childRows,
                subagents = agents[s.id].orEmpty(),
            ),
        )
    }

    for (task in liveTasks) {
        val seen = mutableSetOf<String>()
        val childRows = mutableListOf<HomeChild>()
        val originId = taskOrigins[task.id]
        val originSummary = originId?.let { byId[it] }
        if (originSummary != null) {
            seen.add(originSummary.id)
            childRows.add(
                HomeChild(
                    session = originSummary,
                    level = 1,
                    subagents = agents[originSummary.id].orEmpty(),
                    startedHere = true,
                ),
            )
            childRows.addAll(collectChildren(originSummary.id, 2, seen))
        }
        val stepRows = buildWorkflowStepRows(task)
        for (row in stepRows) {
            val sid = row.sessionId
            val stepSession = sid?.let { byId[it] ?: state.taskSessionsById[it] }
            val stepSubagents = sid?.let { agents[it].orEmpty() } ?: emptyList()
            childRows.add(
                HomeChild(
                    session = stepSession,
                    step = row.step,
                    level = 1,
                    subagents = stepSubagents,
                    roundNumber = row.roundNumber,
                    isLatestRound = row.isLatestRound,
                    sessionIdOverride = sid,
                    agentIdOverride = row.agentId,
                    hostId = row.hostId,
                    hostName = row.hostName,
                ),
            )
            if (sid != null && seen.add(sid)) {
                childRows.addAll(collectChildren(sid, 2, seen))
            }
        }
        val scratchTask = isScratchWorkflowTask(
            task = task,
            origin = originSummary,
            allSessionsById = allSessionsById,
            registeredProjectPaths = registeredProjectPaths,
            scratchSessionPaths = scratchSessionPaths,
        )
        nodes.add(
            HomeNode(
                host = host,
                hostState = state,
                task = task,
                children = childRows,
                taskScratch = scratchTask,
            ),
        )
    }

    return nodes.sortedByDescending { it.updatedAt }
}

/**
 * Normalized paths belonging to every registered project on the host (active and archived),
 * including secondary folders and discovered repositories.
 */
internal fun registeredProjectPathKeys(projects: List<Project>): Set<String> {
    val keys = HashSet<String>(projects.size * 2)
    for (project in projects) {
        normalizeProjectPathKey(project.path).takeIf { it.isNotEmpty() }?.let(keys::add)
        for (folder in project.folders.orEmpty()) {
            normalizeProjectPathKey(folder).takeIf { it.isNotEmpty() }?.let(keys::add)
        }
        for (repo in project.repositories.orEmpty()) {
            normalizeProjectPathKey(repo.path).takeIf { it.isNotEmpty() }?.let(keys::add)
        }
    }
    return keys
}

/** Matches generated scratch folder names of the form `scratch-YYYY-MM-DD-xxxxxx`. */
private fun isGeneratedScratchFolderName(segment: String): Boolean {
    if (segment.length != 25) return false
    if (!segment.startsWith("scratch-", ignoreCase = true)) return false
    if (segment[12] != '-' || segment[15] != '-' || segment[18] != '-') return false
    val digitIndices = intArrayOf(8, 9, 10, 11, 13, 14, 16, 17)
    for (idx in digitIndices) {
        if (segment[idx] !in '0'..'9') return false
    }
    for (idx in 19 until 25) {
        val c = segment[idx]
        val isHex = c in '0'..'9' || c in 'a'..'f' || c in 'A'..'F'
        if (!isHex) return false
    }
    return true
}

/**
 * Whether [path] matches Kettu's scratch workspace layout (`scratch-YYYY-MM-DD-xxxxxx` or a child
 * folder inside `<Kettu userData>/scratch/...`). Used only as a fallback when no originating or
 * sibling session summary is present and the path does not belong to a registered project.
 */
internal fun isScratchDirectoryPath(path: String): Boolean {
    val normalized = normalizeProjectPathKey(path)
    if (normalized.isEmpty()) return false
    val segments = normalized.split('/', '\\').filter { it.isNotEmpty() }
    if (segments.isEmpty()) return false
    if (segments.any(::isGeneratedScratchFolderName)) return true
    for (i in segments.indices) {
        if (!segments[i].equals("scratch", ignoreCase = true) || i == 0 || i + 1 >= segments.size) continue
        val parent = segments[i - 1].lowercase(Locale.ROOT)
        if (parent == "kettu" || parent == ".kettu" || parent.startsWith("kettu-") || parent.startsWith("kettu ")) {
            return true
        }
    }
    return false
}

/**
 * Classifies whether a workflow [task] belongs under "No project" (scratch) rather than a
 * registered project.
 */
internal fun isScratchWorkflowTask(
    task: TaskSummary,
    origin: SessionSummary?,
    allSessionsById: Map<String, SessionSummary>,
    registeredProjectPaths: Set<String>,
    scratchSessionPaths: Set<String>,
): Boolean {
    if (origin != null) return origin.scratch
    task.from?.sessionId?.let { allSessionsById[it] }?.let { return it.scratch }

    val normalizedPath = normalizeProjectPathKey(task.projectPath)
    if (normalizedPath.isEmpty()) return true
    if (normalizedPath in registeredProjectPaths) return false

    for (sid in allTaskStepSessionIds(task)) {
        if (allSessionsById[sid]?.scratch == true) return true
    }
    if (normalizedPath in scratchSessionPaths) return true
    return isScratchDirectoryPath(normalizedPath)
}

/** Resolves a project's display name on this host. */
internal fun HostUiState.projectDisplayName(path: String): String {
    if (path.isBlank()) return KettuStrings.t("No project")
    return projects.firstOrNull { it.path == path }?.name
        ?: path.trimEnd('/').substringAfterLast('/').ifBlank { path }
}

/** Grouped project rows on Home: non-archived projects in desktop sidebar order plus No project. */
@Immutable
internal data class HomeProjectGroup(
    val path: String,
    val scratch: Boolean,
    val name: String,
    val nodes: List<HomeNode>,
    val icon: ProjectIcon? = null,
    val project: Project? = null,
)

/**
 * Builds the ordered project list for one host:
 * - No project first (when scratch sessions exist and no project filter is active),
 * - then each non-archived project in desktop sidebar order.
 */
internal fun buildHomeProjectGroups(
    hostState: HostUiState,
    hostNodes: List<HomeNode>,
    projectFilter: String?,
): List<HomeProjectGroup> {
    val groups = mutableListOf<HomeProjectGroup>()
    val scratchNodes = hostNodes.filter { it.scratch }
    if (scratchNodes.isNotEmpty() && projectFilter == null) {
        groups.add(
            HomeProjectGroup(
                path = "",
                scratch = true,
                name = KettuStrings.t("No project"),
                nodes = scratchNodes,
            ),
        )
    }
    for (project in hostState.projects) {
        if (project.archivedAt != null) continue
        if (projectFilter != null && project.path != projectFilter) continue
        val nodesForProject = hostNodes.filter { !it.scratch && it.projectPath == project.path }
        groups.add(
            HomeProjectGroup(
                path = project.path,
                scratch = false,
                name = project.name,
                nodes = nodesForProject,
                icon = project.icon,
                project = project,
            ),
        )
    }
    return groups
}
