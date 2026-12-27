package sh.kettu.kit.model

import sh.kettu.kit.core.obj
import sh.kettu.kit.core.str

private val WORKFLOW_CARD_ID_REGEX = Regex("\\bwfs-[a-z2-7]{12}\\b")

/**
 * Extracts the host-assigned workflow suggestion card id (`wfs-...`) emitted by this tool call,
 * preferring structured output and falling back to the card id referenced in markdown output.
 */
fun ToolEntry.workflowSuggestionCardId(): String? {
    val structuredId = structured.obj("suggestion").str("id")?.takeIf { it.isNotBlank() }
    if (structuredId != null) return structuredId
    for (item in content) {
        val text = (item as? ToolContent.Markdown)?.markdown ?: continue
        if (!text.contains("wfs-")) continue
        val match = WORKFLOW_CARD_ID_REGEX.find(text)
        if (match != null) return match.value
    }
    return null
}

/**
 * Pure session-level workflow state synchronization helpers.
 *
 * Host `workflows.suggestions` returns a session's full historical suggestion log, including:
 * - `Started(taskId)` cards whose task was later stopped, cancelled, finished, archived, or deleted
 * - `Waiting` / `Failed` cards that a subsequent user turn moved past (host `passedAt` is omitted on wire)
 * - `Superseded`, `Revoked`, `Declined`, `Saved`, and `NotSaved` terminal cards
 *
 * Reconciling against thread entries and authoritative host tasks clears stale or archived workflow
 * bindings so they never remain stuck in the session timeline or block the composer with a stale dock.
 */
object WorkflowSessionSync {

    private fun isUserTurnBoundary(entry: ThreadEntry): Boolean =
        entry is ThreadEntry.User &&
            entry.entry.approval != true &&
            entry.entry.kettuEvent?.isKettuDivider != true

    /**
     * Returns true when a subsequent user turn in [entries] has moved past [suggestion],
     * mirroring desktop `openSuggestion` and host `turnStarted` semantics.
     */
    fun isPassedByUserTurn(
        suggestion: WorkflowSuggestion,
        entries: List<ThreadEntry>,
        hasOlder: Boolean = false,
    ): Boolean {
        if (entries.isEmpty()) return false

        val toolIdx = entries.indexOfLast { entry ->
            entry is ThreadEntry.Tool && entry.entry.workflowSuggestionCardId() == suggestion.id
        }
        if (toolIdx >= 0) {
            for (i in (toolIdx + 1) until entries.size) {
                if (isUserTurnBoundary(entries[i])) return true
            }
            return false
        }

        val lastUserIdx = entries.indexOfLast(::isUserTurnBoundary)
        if (lastUserIdx < 0) return false

        // If any user turn timestamp is strictly newer than the suggestion's creation time, it moved on.
        if (suggestion.createdAt > 0.0) {
            for (entry in entries) {
                if (isUserTurnBoundary(entry)) {
                    val userAt = (entry as ThreadEntry.User).entry.at
                    if (userAt != null && userAt > suggestion.createdAt) return true
                }
            }
        }

        var hasToolAfterLastUser = false
        var hasDigestedToolAfterLastUser = false
        for (i in (lastUserIdx + 1) until entries.size) {
            val entry = entries[i]
            if (entry is ThreadEntry.Tool) {
                hasToolAfterLastUser = true
                if (entry.entry.isDigested) {
                    hasDigestedToolAfterLastUser = true
                }
            }
        }

        // If earlier pages are unloaded and no digested tool in the current turn could own this card,
        // the card originated on an older page before the latest user turn.
        if (hasOlder && !hasDigestedToolAfterLastUser) return true

        // If the latest user turn produced no tool calls at all, it could not have created this card.
        return !hasToolAfterLastUser
    }

    /**
     * Filters [suggestions] down to cards currently awaiting user action in the request dock.
     */
    fun activeWaitingSuggestions(
        suggestions: List<WorkflowSuggestion>,
        entries: List<ThreadEntry>,
        hasOlder: Boolean = false,
    ): List<WorkflowSuggestion> {
        if (suggestions.isEmpty()) return emptyList()
        return suggestions.filter { suggestion ->
            suggestion.purpose != WorkflowSuggestion.Purpose.UNKNOWN &&
                suggestion.answer is WorkflowSuggestion.Answer.Waiting &&
                !isPassedByUserTurn(suggestion, entries, hasOlder)
        }
    }

    /**
     * Filters raw host [suggestions] down to active workflow bindings that belong in the session:
     * - `Waiting` / `Starting` / `Failed`: kept only while purpose is known and not passed by a later user turn.
     * - `Started(taskId)`: kept only while the bound task is still active (running, unended, unarchived),
     *   not delivered in [entries], not in [removedTaskIds], and (when [tasksAuthoritative]) still present in [tasksById].
     * - `Declined` / `Saved` / `NotSaved` / `Superseded` / `Revoked` / `Unknown`: terminal/invalidated, cleared.
     */
    fun activeSessionSuggestions(
        suggestions: List<WorkflowSuggestion>,
        entries: List<ThreadEntry>,
        hasOlder: Boolean = false,
        tasksById: Map<String, TaskSummary> = emptyMap(),
        tasksAuthoritative: Boolean = false,
        removedTaskIds: Set<String> = emptySet(),
    ): List<WorkflowSuggestion> {
        if (suggestions.isEmpty()) return emptyList()
        val deliveredTaskIds = HashSet<String>()
        for (entry in entries) {
            if (entry is ThreadEntry.TaskDelivery && entry.entry.taskId.isNotBlank()) {
                deliveredTaskIds.add(entry.entry.taskId)
            }
        }
        return suggestions.filter { suggestion ->
            when (val answer = suggestion.answer) {
                WorkflowSuggestion.Answer.Waiting,
                is WorkflowSuggestion.Answer.Starting,
                is WorkflowSuggestion.Answer.Failed,
                -> suggestion.purpose != WorkflowSuggestion.Purpose.UNKNOWN &&
                    !isPassedByUserTurn(suggestion, entries, hasOlder)

                is WorkflowSuggestion.Answer.Started -> {
                    val taskId = answer.taskId
                    if (taskId.isBlank()) return@filter false
                    if (taskId in deliveredTaskIds || taskId in removedTaskIds) return@filter false
                    val task = tasksById[taskId]
                    if (task != null) {
                        task.isActiveWorkflowTask
                    } else {
                        !tasksAuthoritative
                    }
                }

                WorkflowSuggestion.Answer.Declined,
                is WorkflowSuggestion.Answer.Saved,
                WorkflowSuggestion.Answer.NotSaved,
                is WorkflowSuggestion.Answer.Superseded,
                is WorkflowSuggestion.Answer.Revoked,
                WorkflowSuggestion.Answer.Unknown,
                -> false
            }
        }
    }
}
