package cn.sparkon.tutti.ui.tasks

import cn.sparkon.tutti.app.TaskRef
import cn.sparkon.tutti.ui.common.LazyListKeyUtils
import sh.kettu.kit.model.RoundState
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.StepState
import sh.kettu.kit.model.TaskStatus
import sh.kettu.kit.model.TaskSummary
import sh.kettu.kit.model.TaskView
import sh.kettu.kit.model.WorkflowStep

/** View mode tabs on [TaskScreen]. */
enum class TaskViewMode(val rawValue: String) {
    Timeline("timeline"),
    Flowchart("flowchart");

    companion object {
        fun fromRaw(raw: String?): TaskViewMode? =
            entries.firstOrNull { it.rawValue == raw }
    }
}

/** Remembered [androidx.compose.foundation.lazy.LazyListState] anchor for a task's timeline. */
data class TimelineScrollPosition(
    val firstVisibleItemIndex: Int = 0,
    val firstVisibleItemScrollOffset: Int = 0,
)

/** Remembered Canvas zoom/pan transform for a task's flowchart. */
data class FlowchartViewportState(
    val scale: Float,
    val panX: Float,
    val panY: Float,
)

/** In-memory UI state snapshot cached per [TaskRef] while the app process lives. */
data class TaskUiState(
    val viewMode: TaskViewMode? = null,
    val timelineScroll: TimelineScrollPosition? = null,
    val initialTimelineScrollApplied: Boolean = false,
    val flowchartViewport: FlowchartViewportState? = null,
    val cachedView: TaskView? = null,
    val cachedSessions: List<SessionSummary> = emptyList(),
)

/** Initial landing target when opening a task's Timeline with no saved scroll position. */
internal sealed class TimelineInitialScrollTarget {
    /** Stay at the top of the timeline (e.g. finished tasks so summary/deliverables show first). */
    data object Top : TimelineInitialScrollTarget()

    /** Scroll to the target [androidx.compose.foundation.lazy.LazyColumn] item index. */
    data class Item(val index: Int) : TimelineInitialScrollTarget()

    /** Scroll to the end of the timeline list. */
    data object Bottom : TimelineInitialScrollTarget()
}

/** Persistence backend for surviving process restarts (global and per-task view mode). */
interface TaskScreenStateBackend {
    fun readDefaultViewMode(): String?
    fun writeDefaultViewMode(rawValue: String)
    fun readTaskViewModes(): Map<String, String>
    fun writeTaskViewModes(modes: Map<String, String>)
}

/** Builds a host-scoped unique key for persisting per-task UI state across computers. */
internal fun taskStateKey(ref: TaskRef): String = "${ref.hostId}/${ref.taskId}"

/**
 * Manages persisted view-mode preferences and in-memory per-task UI state (timeline scroll anchor,
 * flowchart viewport, and latest loaded snapshot) for [TaskScreen].
 *
 * View-mode choices persist across app restarts via [TaskScreenStateBackend], while scroll,
 * viewport, and cached snapshots survive route push/pop, Timeline/Flowchart toggles, and
 * exiting/re-entering a task within the running process.
 */
class TaskScreenStateStore(
    private val backend: TaskScreenStateBackend,
    private val maxPersistedViewModes: Int = DEFAULT_MAX_PERSISTED_VIEW_MODES,
    private val maxInMemoryStates: Int = DEFAULT_MAX_IN_MEMORY_STATES,
    private val maxCachedSnapshots: Int = DEFAULT_MAX_CACHED_SNAPSHOTS,
) {
    private val lock = Any()
    private val inMemoryStates = LinkedHashMap<String, TaskUiState>()
    private val persistedViewModes = LinkedHashMap<String, TaskViewMode>()
    private var defaultViewMode: TaskViewMode = TaskViewMode.fromRaw(backend.readDefaultViewMode())
        ?: TaskViewMode.Timeline

    init {
        for ((key, raw) in backend.readTaskViewModes()) {
            val mode = TaskViewMode.fromRaw(raw) ?: continue
            persistedViewModes[key] = mode
        }
        trimPersistedViewModesLocked()
    }

    /** Resolves which view mode to open for [ref]: per-task memory -> global preference -> Timeline. */
    fun resolveInitialViewMode(ref: TaskRef): TaskViewMode = synchronized(lock) {
        val key = taskStateKey(ref)
        inMemoryStates[key]?.viewMode
            ?: persistedViewModes[key]
            ?: defaultViewMode
    }

    /** Records an explicit user view-mode selection for [ref] and updates the global default. */
    fun setViewMode(ref: TaskRef, mode: TaskViewMode) = synchronized(lock) {
        val key = taskStateKey(ref)
        val existing = inMemoryStates.remove(key) ?: TaskUiState()
        inMemoryStates[key] = existing.copy(viewMode = mode)
        trimInMemoryLocked()

        persistedViewModes.remove(key)
        persistedViewModes[key] = mode
        trimPersistedViewModesLocked()
        backend.writeTaskViewModes(persistedViewModes.mapValues { it.value.rawValue })

        if (defaultViewMode != mode) {
            defaultViewMode = mode
        }
        backend.writeDefaultViewMode(mode.rawValue)
    }

    /** Returns the cached in-memory UI state for [ref], if any. */
    fun stateFor(ref: TaskRef): TaskUiState? = synchronized(lock) {
        inMemoryStates[taskStateKey(ref)]
    }

    /** Records the latest Timeline scroll position for [ref]. */
    fun saveTimelineScroll(
        ref: TaskRef,
        index: Int,
        offset: Int,
        markInitialApplied: Boolean = true,
    ) = synchronized(lock) {
        val key = taskStateKey(ref)
        val existing = inMemoryStates.remove(key) ?: TaskUiState()
        val scroll = TimelineScrollPosition(
            firstVisibleItemIndex = index.coerceAtLeast(0),
            firstVisibleItemScrollOffset = offset.coerceAtLeast(0),
        )
        inMemoryStates[key] = existing.copy(
            timelineScroll = scroll,
            initialTimelineScrollApplied = existing.initialTimelineScrollApplied || markInitialApplied,
        )
        trimInMemoryLocked()
    }

    /** Marks first-entry Timeline auto-scroll as completed for [ref]. */
    fun markInitialTimelineScrollApplied(ref: TaskRef) = synchronized(lock) {
        val key = taskStateKey(ref)
        val existing = inMemoryStates.remove(key) ?: TaskUiState()
        inMemoryStates[key] = existing.copy(initialTimelineScrollApplied = true)
        trimInMemoryLocked()
    }

    /** Records the latest Flowchart Canvas viewport for [ref], ignoring non-finite transforms. */
    fun saveFlowchartViewport(ref: TaskRef, viewport: FlowchartViewportState) = synchronized(lock) {
        if (!viewport.scale.isFinite() || viewport.scale <= 0f) return@synchronized
        if (!viewport.panX.isFinite() || !viewport.panY.isFinite()) return@synchronized
        val key = taskStateKey(ref)
        val existing = inMemoryStates.remove(key) ?: TaskUiState()
        inMemoryStates[key] = existing.copy(flowchartViewport = viewport)
        trimInMemoryLocked()
    }

    /** Caches the latest fetched task view and sessions in memory for instant back-navigation restore. */
    fun saveSnapshot(
        ref: TaskRef,
        view: TaskView,
        sessions: List<SessionSummary>,
    ) = synchronized(lock) {
        val key = taskStateKey(ref)
        val existing = inMemoryStates.remove(key) ?: TaskUiState()
        inMemoryStates[key] = existing.copy(
            cachedView = view,
            cachedSessions = sessions,
        )
        trimInMemoryLocked()
    }

    /** Removes all in-memory and persisted state for a deleted or missing task. */
    fun removeTask(ref: TaskRef) = synchronized(lock) {
        val key = taskStateKey(ref)
        inMemoryStates.remove(key)
        if (persistedViewModes.remove(key) != null) {
            backend.writeTaskViewModes(persistedViewModes.mapValues { it.value.rawValue })
        }
    }

    /**
     * Drops a stale cached [TaskView] snapshot when a live [TaskSummary] reports a status,
     * archive, or timestamp change (including archive-only updates that leave `updatedAt` unchanged).
     */
    fun syncTaskSummary(ref: TaskRef, summary: TaskSummary) = synchronized(lock) {
        val key = taskStateKey(ref)
        val existing = inMemoryStates[key] ?: return@synchronized
        val cached = existing.cachedView ?: return@synchronized
        val changed = cached.summary.archivedAt != summary.archivedAt ||
            cached.summary.status != summary.status ||
            cached.summary.end != summary.end ||
            cached.summary.updatedAt != summary.updatedAt
        if (changed) {
            inMemoryStates[key] = existing.copy(
                cachedView = null,
                cachedSessions = emptyList(),
            )
        }
    }

    /** Reconciles cached task views for [hostId] against an authoritative `tasks.list` snapshot. */
    fun reconcileHostTasks(hostId: String, liveTasks: Map<String, TaskSummary>) = synchronized(lock) {
        val prefix = "$hostId/"
        val missingKeys = ArrayList<String>()
        for ((key, state) in inMemoryStates) {
            if (!key.startsWith(prefix)) continue
            val taskId = key.removePrefix(prefix)
            val summary = liveTasks[taskId]
            if (summary == null) {
                missingKeys.add(key)
                continue
            }
            val cached = state.cachedView ?: continue
            val changed = cached.summary.archivedAt != summary.archivedAt ||
                cached.summary.status != summary.status ||
                cached.summary.end != summary.end ||
                cached.summary.updatedAt != summary.updatedAt
            if (changed) {
                inMemoryStates[key] = state.copy(
                    cachedView = null,
                    cachedSessions = emptyList(),
                )
            }
        }
        var persistedRemoved = false
        for (key in missingKeys) {
            inMemoryStates.remove(key)
            if (persistedViewModes.remove(key) != null) {
                persistedRemoved = true
            }
        }
        if (persistedRemoved) {
            backend.writeTaskViewModes(persistedViewModes.mapValues { it.value.rawValue })
        }
    }

    /** Clears only in-memory state for a host (e.g. temporarily hidden after an account switch). */
    fun clearInMemoryForHost(hostId: String) = synchronized(lock) {
        val prefix = "$hostId/"
        inMemoryStates.keys.removeAll { it.startsWith(prefix) }
    }

    /** Permanently removes all in-memory and persisted state belonging to a removed host. */
    fun removeHost(hostId: String) = synchronized(lock) {
        val prefix = "$hostId/"
        inMemoryStates.keys.removeAll { it.startsWith(prefix) }
        val removedPersisted = persistedViewModes.keys.removeAll { it.startsWith(prefix) }
        if (removedPersisted) {
            backend.writeTaskViewModes(persistedViewModes.mapValues { it.value.rawValue })
        }
    }

    private fun trimPersistedViewModesLocked() {
        val limit = maxPersistedViewModes.coerceAtLeast(0)
        while (persistedViewModes.size > limit) {
            val oldest = persistedViewModes.entries.firstOrNull()?.key ?: break
            persistedViewModes.remove(oldest)
        }
    }

    private fun trimInMemoryLocked() {
        val limit = maxInMemoryStates.coerceAtLeast(0)
        while (inMemoryStates.size > limit) {
            val oldest = inMemoryStates.entries.firstOrNull()?.key ?: break
            inMemoryStates.remove(oldest)
        }
        val snapshotLimit = maxCachedSnapshots.coerceAtLeast(0)
        var snapshotCount = inMemoryStates.values.count { it.cachedView != null }
        if (snapshotCount > snapshotLimit) {
            val iter = inMemoryStates.entries.iterator()
            while (iter.hasNext() && snapshotCount > snapshotLimit) {
                val entry = iter.next()
                if (entry.value.cachedView != null) {
                    entry.setValue(
                        entry.value.copy(
                            cachedView = null,
                            cachedSessions = emptyList(),
                        ),
                    )
                    snapshotCount--
                }
            }
        }
    }

    companion object {
        const val DEFAULT_MAX_PERSISTED_VIEW_MODES = 64
        const val DEFAULT_MAX_IN_MEMORY_STATES = 64
        const val DEFAULT_MAX_CACHED_SNAPSHOTS = 16
    }
}

/**
 * Disjoint Compose `LazyColumn` key namespaces for `TaskTimelineContent`.
 *
 * Static sections live under `section:`, workflow steps under `step:`, and notes under `note:`
 * so dynamic workflow step IDs (such as `"brief"`, `"deliverables"`, `"steps_head"`,
 * `"notes_head"`, or duplicate step IDs) can never collide with sibling timeline items.
 */
internal object TaskTimelineKeys {
    const val BRIEF = "section:brief"
    const val KEPT_WORKTREES = "section:kept_worktrees"
    const val DELIVERABLES = "section:deliverables"
    const val STEPS_HEAD = "section:steps_head"
    const val NOTES_HEAD = "section:notes_head"
    const val BOTTOM_SPACER = "section:bottom_spacer"

    fun stepKeys(steps: List<WorkflowStep>): List<String> =
        LazyListKeyUtils.uniqueScopedKeys("step", steps) { it.id }

    fun noteKey(index: Int): String = "note:$index"

    /**
     * Returns the exact ordered `LazyColumn` keys registered by `TaskTimelineContent` for [view].
     */
    fun allKeysFor(view: TaskView): List<String> = buildList {
        add(BRIEF)
        if (view.keptWorktrees.orEmpty().isNotEmpty()) {
            add(KEPT_WORKTREES)
        }
        if (view.deliverables.orEmpty().isNotEmpty()) {
            add(DELIVERABLES)
        }
        add(STEPS_HEAD)
        addAll(stepKeys(view.workflow.steps))
        if (view.notes.isNotEmpty()) {
            add(NOTES_HEAD)
            for (idx in view.notes.indices) {
                add(noteKey(idx))
            }
        }
        add(BOTTOM_SPACER)
    }
}

/**
 * Computes the first-entry scroll target for `TaskTimelineContent`'s `LazyColumn`:
 * - Non-running tasks stay at [TimelineInitialScrollTarget.Top] so outcome/deliverables show first.
 * - Running tasks target the first step needing action (`needs` -> `NEEDS_YOU`), else the first
 *   `RUNNING` step (or actively running round), else the first `ERROR`/`STUCK` step, else the last
 *   step with execution rounds, else a `WAITING` / `summary.at` step, else [TimelineInitialScrollTarget.Bottom]
 *   when notes exist or [TimelineInitialScrollTarget.Top] when nothing has started yet.
 *
 * Item indices mirror `TaskTimelineContent`'s `LazyColumn` order:
 * `0: brief`, optional `kept_worktrees` and `deliverables`, `steps_head`, then `view.workflow.steps`.
 */
internal fun resolveInitialTimelineScrollTarget(view: TaskView): TimelineInitialScrollTarget {
    if (view.status != TaskStatus.RUNNING) {
        return TimelineInitialScrollTarget.Top
    }

    val steps = view.workflow.steps
    val stepsStartIndex = 2 +
        (if (view.keptWorktrees.orEmpty().isNotEmpty()) 1 else 0) +
        (if (view.deliverables.orEmpty().isNotEmpty()) 1 else 0)
    if (steps.isEmpty()) {
        return if (view.notes.isNotEmpty()) {
            TimelineInitialScrollTarget.Bottom
        } else {
            TimelineInitialScrollTarget.Top
        }
    }

    val stepIndexById = steps.withIndex().associate { (index, step) -> step.id to index }
    val summaryByStep = view.summary.steps.associateBy { it.id }
    val latestRoundByStep = LinkedHashMap<String, RoundState>()
    for (round in view.rounds) {
        latestRoundByStep[round.stepId] = round.state
    }

    val activeNeedIndex = activeTaskNeeds(view).firstNotNullOfOrNull { need ->
        need.stepIdOrNull?.let { stepIndexById[it] }
    }
    val needsYouIndex = steps.indexOfFirst { step ->
        summaryByStep[step.id]?.state == StepState.NEEDS_YOU
    }.takeIf { it >= 0 }
    val runningIndex = steps.indexOfFirst { step ->
        val state = summaryByStep[step.id]?.state
        val roundState = latestRoundByStep[step.id]
        state == StepState.RUNNING ||
            roundState == RoundState.STARTING ||
            roundState == RoundState.WORKING ||
            roundState == RoundState.PICKING
    }.takeIf { it >= 0 }
    val errorIndex = steps.indexOfFirst { step ->
        val state = summaryByStep[step.id]?.state
        val roundState = latestRoundByStep[step.id]
        state == StepState.ERROR || roundState == RoundState.STUCK
    }.takeIf { it >= 0 }
    val lastExecutedIndex = steps.indexOfLast { step ->
        step.id in latestRoundByStep || (summaryByStep[step.id]?.rounds ?: 0) > 0
    }.takeIf { it >= 0 }
    val waitingIndex = steps.indexOfFirst { step ->
        summaryByStep[step.id]?.state == StepState.WAITING
    }.takeIf { it >= 0 }
    val atIndex = view.summary.at?.takeIf { it in steps.indices }

    val targetStepIndex = activeNeedIndex
        ?: needsYouIndex
        ?: runningIndex
        ?: errorIndex
        ?: lastExecutedIndex
        ?: waitingIndex
        ?: atIndex

    return when {
        targetStepIndex != null -> TimelineInitialScrollTarget.Item(stepsStartIndex + targetStepIndex)
        view.notes.isNotEmpty() -> TimelineInitialScrollTarget.Bottom
        else -> TimelineInitialScrollTarget.Top
    }
}

/**
 * Computes any additional downward scroll delta (in px) needed after `scrollToItem(targetIndex)`
 * so that the bottom of the target step card (where its latest round and "Open session" button
 * sit) is not clipped behind the bottom dock or below the viewport on tall multi-round cards.
 */
internal fun computeTimelineTargetRevealDeltaPx(
    itemOffsetPx: Int,
    itemSizePx: Int,
    visibleBottomPx: Int,
): Int {
    if (visibleBottomPx <= 0 || itemSizePx <= 0) return 0
    val overflow = (itemOffsetPx + itemSizePx) - visibleBottomPx
    return if (overflow > 0) overflow else 0
}
