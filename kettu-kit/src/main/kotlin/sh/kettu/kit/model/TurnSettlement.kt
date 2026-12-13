package sh.kettu.kit.model

/**
 * Run state of a turn used when deciding whether closing items (`ChangesCard` and
 * `Worked for …` footer / normal `TurnEnd`) may settle and display.
 */
enum class TurnRunState {
    /** Historical turn or idle session (`ready`, `closed`, `failed`, `starting`, `auth_required`). */
    IDLE,

    /** Main turn is idle while waiting only for a background task (`running && waitingBackground == true`). */
    WAITING_BACKGROUND,

    /** Main turn is actively executing or waiting for user approval. */
    RUNNING,
}

/**
 * Turn settlement predicate matching iOS `TurnSettlement.allowsClosingItems`:
 * - While actively [TurnRunState.RUNNING], closing items stay deferred even if an intermediate
 *   `TurnEnd` arrived earlier in the same user turn.
 * - Without any `TurnEnd` entry in the turn, closing items never appear.
 * - If any entry after the last `TurnEnd` is still ongoing (pending/in-progress/awaiting permission
 *   tool, or streaming thought/agent reply), closing items stay deferred.
 * - While [TurnRunState.WAITING_BACKGROUND], if continuation activity appeared after the last
 *   `TurnEnd` without a newer `TurnEnd`, closing items stay deferred until the follow-up finishes.
 */
object TurnSettlement {

    fun allowsClosingItems(
        entries: List<ThreadEntry>,
        runState: TurnRunState,
    ): Boolean {
        if (runState == TurnRunState.RUNNING) return false
        val lastEndIndex = entries.indexOfLast { it is ThreadEntry.TurnEnd }
        if (lastEndIndex < 0) return false
        val afterEnd = entries.subList(lastEndIndex + 1, entries.size)
        if (afterEnd.any(::isOngoingActivity)) return false
        if (runState == TurnRunState.WAITING_BACKGROUND && afterEnd.any(::isContinuationActivity)) {
            return false
        }
        return true
    }

    private fun isOngoingActivity(entry: ThreadEntry): Boolean = when (entry) {
        is ThreadEntry.Tool -> entry.entry.status == ToolEntry.Status.PENDING ||
            entry.entry.status == ToolEntry.Status.IN_PROGRESS ||
            entry.entry.permission != null
        is ThreadEntry.Thought -> entry.entry.streaming
        is ThreadEntry.Agent -> entry.entry.streaming
        is ThreadEntry.SshAccess -> entry.entry.outcome == null
        is ThreadEntry.SshExec -> entry.entry.phase != SshExecPhase.SETTLED
        is ThreadEntry.Decision -> entry.entry.isWaiting
        else -> false
    }

    private fun isContinuationActivity(entry: ThreadEntry): Boolean = when (entry) {
        is ThreadEntry.Tool,
        is ThreadEntry.Thought,
        is ThreadEntry.Agent,
        is ThreadEntry.Subagent,
        is ThreadEntry.Compaction,
        -> true
        is ThreadEntry.Memory -> entry.entry.status == MemoryWriteEntry.Status.WRITTEN ||
            entry.entry.status == MemoryWriteEntry.Status.UNDONE ||
            entry.entry.layer == MemoryWriteEntry.Layer.PROJECT
        else -> false
    }
}
