package cn.sparkon.tutti.app

import android.util.Log
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import sh.kettu.kit.client.HostClient
import sh.kettu.kit.model.ConfigOption
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionProviderView
import sh.kettu.kit.model.SessionSnapshot
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.SessionView
import sh.kettu.kit.model.SubagentProgress
import sh.kettu.kit.model.SubagentRan
import sh.kettu.kit.model.ThreadEntry
import sh.kettu.kit.model.ran
import sh.kettu.kit.model.subagentProgress
import sh.kettu.kit.model.subagentRunning

/** What a session offers and runs on, for the names of its models. */
data class ModelMenus(
    val agentId: String,
    val provider: SessionProviderView? = null,
    val config: List<ConfigOption> = emptyList(),
)

/** What a sub-agent or sub-session runs on, by the ids its host told; [HostUiState.names] names it. */
data class RunsOn(
    /** Those of the session a sub-agent works for, and a sub-session's own. */
    val menus: ModelMenus,
    /** What a sub-agent ran; null for a sub-session, whose own options say it. */
    val ran: SubagentRan? = null,
)

/** What the row of a sub-agent or sub-session shows beyond its summary. */
data class SubagentRead(
    /** The state of the summary it was read for. */
    val stamp: String,
    val runsOn: RunsOn,
    val progress: SubagentProgress,
    /** The agent's own word for how it ended. */
    val stopReason: String? = null,
)

/**
 * Reads the sessions behind the sub-agent rows on the screen. The session list has neither their
 * model nor their tool calls, so a few are read at a time, and again when their summary changes.
 */
class SubagentReads internal constructor(
    private val client: HostClient,
    private val scope: CoroutineScope,
    private val state: () -> HostUiState,
    /** A session that is open in the app, which needs no read. */
    private val openView: (String) -> SessionView?,
) {
    private companion object {
        const val TAG = "SubagentReads"
        const val AT_ONCE = 3
        const val KEPT = 100

        /** A longer thread is not read from its start, so its tools are not counted. */
        const val LONGEST_THREAD = 600
        const val TAIL = 30

        /** A running one changes all the time. */
        const val REREAD_AFTER_MS = 4_000L

        /** Claude Code's effort follows about a second after the reply. */
        const val SETTLES_IN_MS = 3_000L
        const val MODEL_MENU_LEVELS = 8
    }

    /** Counts a thread's tools on from the entries already seen. */
    private class Count(val entries: Int, val progress: SubagentProgress)

    private val _reads = MutableStateFlow<Map<String, SubagentRead>>(emptyMap())
    val reads: StateFlow<Map<String, SubagentRead>> = _reads.asStateFlow()

    private val gate = Semaphore(AT_ONCE)
    private val running = HashMap<String, Deferred<Boolean>>()
    private val counts = HashMap<String, Count>()
    private val readAt = HashMap<String, Long>()

    private var menusEpoch = -1L
    private val menus = HashMap<String, ModelMenus>()

    private fun stampOf(session: SessionSummary): String =
        "${session.status.rawValue}:${session.updatedAt}:${session.lastTurn?.endedAt}"

    /** Brings the read of [session] up to its summary; returns when it is, or when that failed. */
    suspend fun follow(session: SessionSummary) {
        val stamp = stampOf(session)
        val kept = _reads.value[session.id]
        if (kept?.stamp != stamp) {
            if (kept != null && session.subagentRunning) {
                delay((readAt[session.id] ?: 0L) + REREAD_AFTER_MS - System.currentTimeMillis())
            }
            // One that is under way may have begun before this change.
            running[session.id]?.await()
            if (!start(session, stamp).await()) return
        }
        if (session.subagentRunning || _reads.value[session.id]?.let { state().names(it.runsOn).effort } != null) return
        val settlesIn = session.updatedAt + SETTLES_IN_MS - state().hostNow()
        if (settlesIn <= 0.0) return
        delay(settlesIn.toLong())
        start(session, stamp).await()
    }

    /** The read goes on when the row that asked for it is gone or changed. */
    private fun start(session: SessionSummary, stamp: String): Deferred<Boolean> =
        running[session.id] ?: scope.async {
            try {
                gate.withPermit { read(session, stamp) }
                true
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Log.w(TAG, "Could not read a sub-agent: ${e.javaClass.simpleName}")
                false
            } finally {
                running.remove(session.id)
            }
        }.also { if (it.isActive) running[session.id] = it }

    private suspend fun read(session: SessionSummary, stamp: String) {
        val id = session.id
        val isSubagent = session.origin == SessionOrigin.SUBAGENT
        val before = counts[id]
        // Asked from past its end, a snapshot has the session and how many entries there are.
        val head = client.snapshot(id, from = before?.entries ?: Int.MAX_VALUE)
        val view = head.view()
        val count = when {
            before != null && head.older == before.entries -> before.plus(head)
            else -> {
                val total = (head.older ?: 0) + head.entries.size
                val from = if (isSubagent && total <= LONGEST_THREAD) 0 else (total - TAIL).coerceAtLeast(0)
                val whole = if (head.older == null) head else client.snapshot(id, from = from)
                val start = whole.older ?: 0
                Count(start + whole.entries.size, subagentProgress(parse(whole), complete = whole.older == null))
            }
        }
        val runsOn = if (isSubagent) RunsOn(menusFor(session), view.subagent.ran) else RunsOn(view.menus)
        val named = state().names(runsOn).model != null
        counts[id] = count
        readAt[id] = System.currentTimeMillis()
        _reads.update { cur ->
            val next = LinkedHashMap(cur)
            // The last read goes to the end, so the first is the one longest not read.
            val kept = next.remove(id)
            next[id] = SubagentRead(
                stamp = stamp,
                // A name that was there stays until another takes its place.
                runsOn = if (!named && kept != null) kept.runsOn else runsOn,
                progress = count.progress,
                stopReason = view.subagent?.stopReason,
            )
            while (next.size > KEPT) next.remove(next.keys.first())
            next
        }
        counts.keys.retainAll(_reads.value.keys)
        readAt.keys.retainAll(_reads.value.keys)
    }

    private suspend fun parse(snapshot: SessionSnapshot): List<ThreadEntry> =
        withContext(Dispatchers.Default) { snapshot.entries.map { ThreadEntry.fromJson(it) } }

    private suspend fun Count.plus(more: SessionSnapshot): Count {
        val added = subagentProgress(parse(more), complete = true)
        return Count(
            entries = entries + more.entries.size,
            progress = SubagentProgress(
                tools = progress.tools?.plus(added.tools ?: 0),
                durationMs = added.durationMs ?: progress.durationMs,
                stopReason = added.stopReason ?: progress.stopReason,
            ),
        )
    }

    private val SessionView.menus: ModelMenus get() = ModelMenus(agentId, provider, config)

    /** The menus a sub-agent's model is named by: its parent's, or those of the session above. */
    suspend fun menusFor(session: SessionSummary): ModelMenus = menusFrom(session.parentId, session.agentId)

    /** The menus of a session that is open in the app. */
    fun openMenus(sessionId: String): ModelMenus? =
        openView(sessionId)?.menus?.takeIf { it.config.isNotEmpty() }

    /** The menus of session [first], or of the next one above it that has models; none are of [agentId]. */
    suspend fun menusFrom(first: String?, agentId: String): ModelMenus {
        val epoch = state().connectionEpoch
        if (epoch != menusEpoch) {
            menusEpoch = epoch
            menus.clear()
        }
        var parent = first
        repeat(MODEL_MENU_LEVELS) {
            val id = parent ?: return ModelMenus(agentId)
            val above = openMenus(id) ?: menus[id] ?: run {
                client.snapshot(id, from = Int.MAX_VALUE).view().menus.also { menus[id] = it }
            }
            if (above.config.any { it.category == ConfigOption.Category.MODEL }) return above
            parent = state().session(id)?.parentId
        }
        return ModelMenus(agentId)
    }
}
