package cn.sparkon.tutti.ui.home

import androidx.compose.runtime.Immutable
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import sh.kettu.kit.model.LastTurn
import sh.kettu.kit.model.Project
import sh.kettu.kit.model.ProjectIcon
import sh.kettu.kit.model.ProjectOrderItem
import sh.kettu.kit.model.SessionAttention
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.StepState
import sh.kettu.kit.model.TaskStatus
import sh.kettu.kit.model.TaskStepSummary
import sh.kettu.kit.model.TaskSummary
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
) {
    val id: String
        get() = when {
            step != null -> "step/${step.id}"
            session != null -> session.id
            else -> ""
        }

    val sessionId: String?
        get() = step?.sessionId ?: session?.id

    val agentId: String?
        get() = session?.agentId ?: step?.agentId

    val asking: SessionSummary? by lazy(LazyThreadSafetyMode.PUBLICATION) {
        if (session != null && session.isWaitingUser) {
            session
        } else {
            subagents.firstOrNull { it.isWaitingUser }
        }
    }

    val waits: Boolean get() = asking != null

    val running: Boolean by lazy(LazyThreadSafetyMode.PUBLICATION) {
        val own = when {
            step != null -> step.state == StepState.RUNNING
            session != null -> session.isWorking
            else -> false
        }
        own || subagents.any { it.isWorking }
    }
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
) : ProjectOrderItem {
    val parentId: String get() = session?.id ?: task?.id ?: ""
    val id: String get() = "${host.id}/$parentId"
    val isTask: Boolean get() = task != null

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

    val scratch: Boolean
        get() = session?.scratch == true

    val ownWaits: Boolean
        get() = when {
            session != null -> session.isWaitingUser
            task != null -> task.status == TaskStatus.RUNNING && task.needsYou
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
        ownRuns || subagents.any { it.isWorking } || children.any { it.running }
    }

    val isUnread: Boolean by lazy(LazyThreadSafetyMode.PUBLICATION) {
        (session?.attention == SessionAttention.UNREAD) ||
            (task?.unread == true) ||
            children.any { it.session?.attention == SessionAttention.UNREAD }
    }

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
                child.session?.isWaitingUser == false && child.waits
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
            task != null && task.status == TaskStatus.RUNNING && task.needsYou -> {
                count += maxOf(1, task.steps.count { it.state == StepState.NEEDS_YOU })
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

internal val SessionSummary.isWorking: Boolean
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

    val overviewReadyCount: Int by lazy(LazyThreadSafetyMode.PUBLICATION) {
        tree.count { cn.sparkon.tutti.ui.overview.classifyOverviewBucket(it) == cn.sparkon.tutti.ui.overview.OverviewBucket.Ready }
    }

    val runningCount: Int by lazy(LazyThreadSafetyMode.PUBLICATION) {
        tree.count { it.running && !it.needsYou }
    }

    val needsCount: Int by lazy(LazyThreadSafetyMode.PUBLICATION) {
        var total = state.waitingBotWorkSessions.size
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
    val liveSessions = state.sessions.filter {
        it.prepared == null && !state.isSessionArchived(it.id) && !it.isHiddenFromNormalProjectList
    }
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

    val liveTasks = state.tasks.filter { it.archivedAt == null }
    val stepSessionIds = state.tasks.flatMap { it.steps.mapNotNull { st -> st.sessionId } }.toSet()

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
        val startedSteps = task.steps
            .filter { it.rounds > 0 && it.startedAt != null }
            .sortedWith(compareBy<TaskStepSummary> { it.startedAt ?: 0.0 }.thenBy { it.id })
        for (step in startedSteps) {
            val stepSession = step.sessionId?.let { byId[it] }
            val stepSubagents = step.sessionId?.let { agents[it].orEmpty() } ?: emptyList()
            childRows.add(HomeChild(session = stepSession, step = step, level = 1, subagents = stepSubagents))
            val sid = step.sessionId
            if (sid != null && seen.add(sid)) {
                childRows.addAll(collectChildren(sid, 2, seen))
            }
        }
        nodes.add(HomeNode(host = host, hostState = state, task = task, children = childRows))
    }

    return nodes.sortedByDescending { it.updatedAt }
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
