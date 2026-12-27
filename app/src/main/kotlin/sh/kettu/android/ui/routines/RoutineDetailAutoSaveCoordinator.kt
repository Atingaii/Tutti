package cn.sparkon.tutti.ui.routines

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import sh.kettu.kit.model.PermissionScope
import sh.kettu.kit.model.Routine
import sh.kettu.kit.model.RoutineChange
import sh.kettu.kit.model.RoutineOption
import sh.kettu.kit.model.Schedule

/** Editable form snapshot and persistence status for RoutineDetailScreen. */
internal data class RoutineDetailFormState(
    val routine: Routine? = null,
    val editName: String = "",
    val editPrompt: String = "",
    val editEnabled: Boolean = true,
    val editSchedule: Schedule = Schedule.STANDARD,
    val editProjectPath: String? = null,
    val editAgentId: String = "claude-code",
    val editOptions: List<RoutineOption> = emptyList(),
    val editScope: PermissionScope = PermissionScope.STANDARD,
    val editTimeLimit: Int = 60,
    val formInitialized: Boolean = false,
    val saving: Boolean = false,
) {
    val hasTextEdits: Boolean
        get() = routine != null && formInitialized && (
            editName.trim() != routine.name ||
                editPrompt.trim() != routine.prompt
            )

    internal fun syncedFrom(r: Routine): RoutineDetailFormState = copy(
        routine = r,
        editName = r.name,
        editPrompt = r.prompt,
        editEnabled = r.enabled,
        editSchedule = r.schedule,
        editProjectPath = r.projectPath,
        editAgentId = r.agentId,
        editOptions = r.options,
        editScope = r.scope,
        editTimeLimit = r.timeLimitMinutes,
        formInitialized = true,
    )
}

/**
 * Coordinates debounced text auto-save, immediate non-text mutations, and exit flushing for a
 * single routine detail screen instance.
 *
 * All RPC mutations execute on [host]'s long-lived scope via [HostModel.updateRoutine], while
 * debounce timers and UI state observers run strictly on [uiScope] and are detached on
 * [flushOnDispose] so leaving the screen neither cancels pending saves nor leaks screen state.
 */
internal class RoutineDetailAutoSaveCoordinator(
    private val host: HostModel,
    private val routineId: String,
    private val uiScope: CoroutineScope,
    private val debounceMs: Long = DEFAULT_TEXT_DEBOUNCE_MS,
    private val fallbackErrorMessage: () -> String = {
        if (KettuStrings.isChinese()) "保存修改失败" else "Failed to save routine"
    },
) {
    companion object {
        const val DEFAULT_TEXT_DEBOUNCE_MS: Long = 700L
    }

    private enum class TrackedField {
        NAME,
        PROMPT,
        ENABLED,
        SCHEDULE,
        PROJECT_PATH,
        AGENT,
        OPTIONS,
        SCOPE,
        TIME_LIMIT,
    }

    private data class PendingTextSubmission(
        val token: Long,
        val value: String,
    )

    private val _state = MutableStateFlow(RoutineDetailFormState())
    val state: StateFlow<RoutineDetailFormState> = _state.asStateFlow()

    private val observerLock = Any()
    private val observerJobs = LinkedHashSet<Job>()

    private var nextToken = 0L
    private var inFlightSaveCount = 0
    private var inFlightName: PendingTextSubmission? = null
    private var inFlightPrompt: PendingTextSubmission? = null
    private val inFlightFieldTokens = HashMap<TrackedField, Long>()
    private var debounceJob: Job? = null
    private var deleted = false
    private var disposed = false

    /** Active UI-scoped observer count (internal for testing leak-free disposal). */
    internal fun activeObserverCount(): Int = synchronized(observerLock) { observerJobs.size }

    /** Applies a loaded or live-updated [Routine] snapshot without clobbering active text edits. */
    fun onRoutineSnapshot(loaded: Routine, forceSyncForm: Boolean = false) {
        if (disposed || deleted) return
        val cur = _state.value
        val shouldSyncForm = forceSyncForm || !cur.formInitialized || !hasUnsyncedTextEdits(cur)
        _state.update { state ->
            if (shouldSyncForm) {
                state.syncedFrom(loaded)
            } else {
                state.copy(routine = loaded)
            }
        }
        if (!shouldSyncForm && debounceJob?.isActive != true) {
            scheduleDebouncedTextFlush(restartExisting = false)
        }
    }

    /** Updates run metadata on the cached [Routine] without touching form edits. */
    fun updateRoutineRunMeta(transform: (Routine) -> Routine) {
        if (disposed || deleted) return
        _state.update { cur ->
            val existing = cur.routine ?: return@update cur
            cur.copy(routine = transform(existing))
        }
    }

    /** Marks the routine as deleted so screen disposal does not send updates for it. */
    fun markDeleted() {
        deleted = true
        debounceJob?.cancel()
        debounceJob = null
    }

    /** Re-arms pending debounced auto-save if the host comes back online with unsaved text edits. */
    fun onOnlineChanged(isOnline: Boolean) {
        if (disposed || deleted || !isOnline) return
        scheduleDebouncedTextFlush(restartExisting = false)
    }

    fun onNameChanged(name: String) {
        if (disposed || deleted) return
        _state.update { it.copy(editName = name) }
        scheduleDebouncedTextFlush(restartExisting = true)
    }

    fun onPromptChanged(prompt: String) {
        if (disposed || deleted) return
        _state.update { it.copy(editPrompt = prompt) }
        scheduleDebouncedTextFlush(restartExisting = true)
    }

    fun updateEnabled(enabled: Boolean) {
        if (disposed || deleted) return
        _state.update { it.copy(editEnabled = enabled) }
        commitChanges(listOf(RoutineChange.Enabled(enabled)))
    }

    fun updateSchedule(schedule: Schedule, nowMs: Double, zoneId: java.time.ZoneId = java.time.ZoneId.systemDefault()) {
        if (disposed || deleted) return
        val prevState = _state.value
        val prevSaved = prevState.routine?.schedule
        val prevEdit = prevState.editSchedule
        _state.update { it.copy(editSchedule = schedule) }
        val hasPendingSchedule = TrackedField.SCHEDULE in inFlightFieldTokens
        val changed = schedule != prevSaved || (hasPendingSchedule && schedule != prevEdit)
        if (schedule.problem(nowMs, zoneId) == null && changed) {
            commitChanges(listOf(RoutineChange.ScheduleChange(schedule)))
        }
    }

    fun updateProjectPath(projectPath: String?) {
        if (disposed || deleted) return
        if (projectPath == _state.value.editProjectPath) return
        _state.update { it.copy(editProjectPath = projectPath) }
        commitChanges(listOf(RoutineChange.ProjectPath(projectPath)))
    }

    fun updateAgent(agentId: String) {
        if (disposed || deleted) return
        if (agentId == _state.value.editAgentId) return
        _state.update { it.copy(editAgentId = agentId, editOptions = emptyList()) }
        commitChanges(listOf(RoutineChange.Agent(agentId, emptyList())))
    }

    fun updateOptions(options: List<RoutineOption>) {
        if (disposed || deleted) return
        _state.update { it.copy(editOptions = options) }
        commitChanges(listOf(RoutineChange.Options(options)))
    }

    fun updateScope(scope: PermissionScope) {
        if (disposed || deleted) return
        _state.update { it.copy(editScope = scope) }
        commitChanges(listOf(RoutineChange.Scope(scope)))
    }

    fun updateTimeLimit(minutes: Int) {
        if (disposed || deleted) return
        _state.update { it.copy(editTimeLimit = minutes) }
        commitChanges(listOf(RoutineChange.TimeLimitMinutes(minutes)))
    }

    /** Submits [changes] on [HostModel]'s persistent scope and observes results while screen is alive. */
    fun commitChanges(changes: List<RoutineChange>): Boolean {
        if (disposed || deleted) return false
        return submitChanges(changes, observeInUi = true)
    }

    /** Flushes unsubmitted text edits while the screen is still active. */
    fun flushTextChanges(): Boolean {
        if (disposed || deleted) return false
        val changes = computePendingTextChanges(_state.value)
        if (changes.isEmpty()) return false
        return submitChanges(changes, observeInUi = true)
    }

    /**
     * Cancels pending debounce timers and UI observers, then flushes any remaining unsubmitted
     * text edits directly to [HostModel]'s persistent scope without retaining screen references.
     */
    fun flushOnDispose(): Boolean {
        if (disposed) return false
        disposed = true
        debounceJob?.cancel()
        debounceJob = null
        val activeObservers = synchronized(observerLock) {
            val copy = observerJobs.toList()
            observerJobs.clear()
            copy
        }
        activeObservers.forEach { it.cancel() }
        if (deleted) return false
        val changes = computePendingTextChanges(_state.value)
        if (changes.isEmpty()) return false
        return submitChanges(changes, observeInUi = false)
    }

    private fun hasUnsyncedTextEdits(cur: RoutineDetailFormState): Boolean =
        cur.hasTextEdits || inFlightName != null || inFlightPrompt != null

    private fun computePendingTextChanges(cur: RoutineDetailFormState): List<RoutineChange> {
        val base = cur.routine ?: return emptyList()
        if (!cur.formInitialized || !host.isOnline) return emptyList()
        val baselineName = inFlightName?.value ?: base.name
        val baselinePrompt = inFlightPrompt?.value ?: base.prompt
        val trimmedName = cur.editName.trim()
        val trimmedPrompt = cur.editPrompt.trim()
        val changes = ArrayList<RoutineChange>(2)
        if (trimmedName.isNotEmpty() && trimmedName != baselineName) {
            changes.add(RoutineChange.Name(trimmedName))
        }
        if (trimmedPrompt.isNotEmpty() && trimmedPrompt != baselinePrompt) {
            changes.add(RoutineChange.Prompt(trimmedPrompt))
        }
        return changes
    }

    private fun scheduleDebouncedTextFlush(restartExisting: Boolean) {
        if (disposed || deleted) return
        val pending = computePendingTextChanges(_state.value)
        if (pending.isEmpty()) {
            debounceJob?.cancel()
            debounceJob = null
            return
        }
        if (!restartExisting && debounceJob?.isActive == true) return
        debounceJob?.cancel()
        if (!uiScope.isActive) {
            debounceJob = null
            return
        }
        debounceJob = uiScope.launch {
            delay(debounceMs)
            flushTextChanges()
        }
    }

    private fun submitChanges(changes: List<RoutineChange>, observeInUi: Boolean): Boolean {
        if (changes.isEmpty() || !host.isOnline) return false
        val token = ++nextToken
        recordInFlightFields(token, changes)
        val pending = host.updateRoutine(
            routineId = routineId,
            changes = changes,
            fallbackErrorMessage = fallbackErrorMessage(),
        )
        if (!observeInUi || !uiScope.isActive) return true

        inFlightSaveCount += 1
        _state.update { it.copy(saving = true) }
        val observerJob = uiScope.launch(start = CoroutineStart.LAZY) {
            try {
                val outcome = pending.await()
                if (disposed) return@launch
                outcome
                    .onSuccess { updated -> onCommitSuccess(token, changes, updated) }
                    .onFailure { onCommitFailure(token, changes) }
            } catch (e: CancellationException) {
                throw e
            } finally {
                inFlightSaveCount = (inFlightSaveCount - 1).coerceAtLeast(0)
                if (!disposed) {
                    _state.update { it.copy(saving = inFlightSaveCount > 0) }
                }
            }
        }
        synchronized(observerLock) { observerJobs.add(observerJob) }
        observerJob.invokeOnCompletion {
            synchronized(observerLock) { observerJobs.remove(observerJob) }
        }
        observerJob.start()
        return true
    }

    private fun recordInFlightFields(token: Long, changes: List<RoutineChange>) {
        for (change in changes) {
            when (change) {
                is RoutineChange.Name -> {
                    inFlightName = PendingTextSubmission(token, change.name)
                    inFlightFieldTokens[TrackedField.NAME] = token
                }
                is RoutineChange.Prompt -> {
                    inFlightPrompt = PendingTextSubmission(token, change.prompt)
                    inFlightFieldTokens[TrackedField.PROMPT] = token
                }
                is RoutineChange.Enabled -> inFlightFieldTokens[TrackedField.ENABLED] = token
                is RoutineChange.ScheduleChange -> inFlightFieldTokens[TrackedField.SCHEDULE] = token
                is RoutineChange.ProjectPath -> inFlightFieldTokens[TrackedField.PROJECT_PATH] = token
                is RoutineChange.Agent -> {
                    inFlightFieldTokens[TrackedField.AGENT] = token
                    inFlightFieldTokens[TrackedField.OPTIONS] = token
                }
                is RoutineChange.Options -> inFlightFieldTokens[TrackedField.OPTIONS] = token
                is RoutineChange.Scope -> inFlightFieldTokens[TrackedField.SCOPE] = token
                is RoutineChange.TimeLimitMinutes -> inFlightFieldTokens[TrackedField.TIME_LIMIT] = token
            }
        }
    }

    private fun clearFieldTokenIfMatching(field: TrackedField, token: Long): Boolean {
        if (inFlightFieldTokens[field] != token) return false
        inFlightFieldTokens.remove(field)
        return true
    }

    private fun onCommitSuccess(token: Long, changes: List<RoutineChange>, updated: Routine) {
        for (change in changes) {
            when (change) {
                is RoutineChange.Name -> {
                    if (inFlightName?.token == token) inFlightName = null
                    clearFieldTokenIfMatching(TrackedField.NAME, token)
                }
                is RoutineChange.Prompt -> {
                    if (inFlightPrompt?.token == token) inFlightPrompt = null
                    clearFieldTokenIfMatching(TrackedField.PROMPT, token)
                }
                is RoutineChange.Enabled -> clearFieldTokenIfMatching(TrackedField.ENABLED, token)
                is RoutineChange.ScheduleChange -> clearFieldTokenIfMatching(TrackedField.SCHEDULE, token)
                is RoutineChange.ProjectPath -> clearFieldTokenIfMatching(TrackedField.PROJECT_PATH, token)
                is RoutineChange.Agent -> {
                    clearFieldTokenIfMatching(TrackedField.AGENT, token)
                    clearFieldTokenIfMatching(TrackedField.OPTIONS, token)
                }
                is RoutineChange.Options -> clearFieldTokenIfMatching(TrackedField.OPTIONS, token)
                is RoutineChange.Scope -> clearFieldTokenIfMatching(TrackedField.SCOPE, token)
                is RoutineChange.TimeLimitMinutes -> clearFieldTokenIfMatching(TrackedField.TIME_LIMIT, token)
            }
        }
        _state.update { cur ->
            cur.copy(
                routine = updated,
                // Keep ongoing text typing and newer in-flight non-text changes untouched.
                editEnabled = if (TrackedField.ENABLED in inFlightFieldTokens) cur.editEnabled else updated.enabled,
                editSchedule = if (TrackedField.SCHEDULE in inFlightFieldTokens) cur.editSchedule else updated.schedule,
                editProjectPath = if (TrackedField.PROJECT_PATH in inFlightFieldTokens) cur.editProjectPath else updated.projectPath,
                editAgentId = if (TrackedField.AGENT in inFlightFieldTokens) cur.editAgentId else updated.agentId,
                editOptions = if (TrackedField.OPTIONS in inFlightFieldTokens) cur.editOptions else updated.options,
                editScope = if (TrackedField.SCOPE in inFlightFieldTokens) cur.editScope else updated.scope,
                editTimeLimit = if (TrackedField.TIME_LIMIT in inFlightFieldTokens) cur.editTimeLimit else updated.timeLimitMinutes,
            )
        }
    }

    private fun onCommitFailure(token: Long, changes: List<RoutineChange>) {
        val failedFields = HashSet<TrackedField>()
        var failedName: String? = null
        var failedPrompt: String? = null
        for (change in changes) {
            when (change) {
                is RoutineChange.Name -> {
                    failedName = change.name
                    if (inFlightName?.token == token) inFlightName = null
                    if (clearFieldTokenIfMatching(TrackedField.NAME, token)) {
                        failedFields.add(TrackedField.NAME)
                    }
                }
                is RoutineChange.Prompt -> {
                    failedPrompt = change.prompt
                    if (inFlightPrompt?.token == token) inFlightPrompt = null
                    if (clearFieldTokenIfMatching(TrackedField.PROMPT, token)) {
                        failedFields.add(TrackedField.PROMPT)
                    }
                }
                is RoutineChange.Enabled -> if (clearFieldTokenIfMatching(TrackedField.ENABLED, token)) failedFields.add(TrackedField.ENABLED)
                is RoutineChange.ScheduleChange -> if (clearFieldTokenIfMatching(TrackedField.SCHEDULE, token)) failedFields.add(TrackedField.SCHEDULE)
                is RoutineChange.ProjectPath -> if (clearFieldTokenIfMatching(TrackedField.PROJECT_PATH, token)) failedFields.add(TrackedField.PROJECT_PATH)
                is RoutineChange.Agent -> {
                    if (clearFieldTokenIfMatching(TrackedField.AGENT, token)) failedFields.add(TrackedField.AGENT)
                    if (clearFieldTokenIfMatching(TrackedField.OPTIONS, token)) failedFields.add(TrackedField.OPTIONS)
                }
                is RoutineChange.Options -> if (clearFieldTokenIfMatching(TrackedField.OPTIONS, token)) failedFields.add(TrackedField.OPTIONS)
                is RoutineChange.Scope -> if (clearFieldTokenIfMatching(TrackedField.SCOPE, token)) failedFields.add(TrackedField.SCOPE)
                is RoutineChange.TimeLimitMinutes -> if (clearFieldTokenIfMatching(TrackedField.TIME_LIMIT, token)) failedFields.add(TrackedField.TIME_LIMIT)
            }
        }
        val confirmed = _state.value.routine ?: return
        if (failedFields.isEmpty()) return
        _state.update { cur ->
            var next = cur
            if (TrackedField.NAME in failedFields && failedName != null && cur.editName.trim() == failedName) {
                next = next.copy(editName = confirmed.name)
            }
            if (TrackedField.PROMPT in failedFields && failedPrompt != null && cur.editPrompt.trim() == failedPrompt) {
                next = next.copy(editPrompt = confirmed.prompt)
            }
            if (TrackedField.ENABLED in failedFields) next = next.copy(editEnabled = confirmed.enabled)
            if (TrackedField.SCHEDULE in failedFields) next = next.copy(editSchedule = confirmed.schedule)
            if (TrackedField.PROJECT_PATH in failedFields) next = next.copy(editProjectPath = confirmed.projectPath)
            if (TrackedField.AGENT in failedFields) next = next.copy(editAgentId = confirmed.agentId)
            if (TrackedField.OPTIONS in failedFields) next = next.copy(editOptions = confirmed.options)
            if (TrackedField.SCOPE in failedFields) next = next.copy(editScope = confirmed.scope)
            if (TrackedField.TIME_LIMIT in failedFields) next = next.copy(editTimeLimit = confirmed.timeLimitMinutes)
            next
        }
    }
}
