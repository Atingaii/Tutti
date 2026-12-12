package cn.sparkon.tutti.app

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.serialization.json.decodeFromJsonElement
import cn.sparkon.tutti.ui.home.HomeNode
import cn.sparkon.tutti.ui.home.buildHostHomeTree
import cn.sparkon.tutti.ui.home.displayTitle
import cn.sparkon.tutti.ui.home.isWaitingUser
import sh.kettu.kit.client.routines
import sh.kettu.kit.client.sessionOutputs
import sh.kettu.kit.client.task
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.obj
import sh.kettu.kit.core.str
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.OpenRequests
import sh.kettu.kit.model.Routine
import sh.kettu.kit.model.RoutineRun
import sh.kettu.kit.model.RunStatus
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.StepState
import sh.kettu.kit.model.TaskNeed
import sh.kettu.kit.model.TaskSummary
import sh.kettu.kit.model.TaskView
import sh.kettu.kit.model.ThreadEntry
import sh.kettu.kit.model.ThreadRequest
import sh.kettu.kit.model.WorkflowSuggestion
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.abs

/** The Bot that owns a waiting `bot_work` session, resolved on its home computer. */
data class NeedBot(
    val hostId: String,
    val botId: String,
    val bot: BotView?,
    val name: String,
)

/**
 * A pending request awaiting user action across any paired computer: a regular/subagent/bot_work
 * session, a workflow task needing review/input/unstuck, or a waiting routine run.
 */
internal data class NeedItem(
    val host: HostModel,
    val hostState: HostUiState,
    val node: HomeNode?,
    val kind: Kind,
    val parentTitle: String?,
    val askedAt: Double,
) {
    sealed class Kind {
        data class Session(val summary: SessionSummary) : Kind()
        data class Task(val task: TaskSummary) : Kind()
        data class Run(
            val routine: Routine,
            val run: RoutineRun,
            val sessionId: String,
        ) : Kind()
    }

    val id: String
        get() = when (kind) {
            is Kind.Session -> "${host.id}/${kind.summary.id}"
            is Kind.Task -> "${host.id}/task/${kind.task.id}"
            is Kind.Run -> "${host.id}/run/${kind.run.id}"
        }

    val sessionId: String?
        get() = when (kind) {
            is Kind.Session -> kind.summary.id
            is Kind.Run -> kind.sessionId
            is Kind.Task -> null
        }

    val folder: String?
        get() = when (kind) {
            is Kind.Session -> kind.summary.projectPath
            is Kind.Run -> kind.routine.projectPath
            is Kind.Task -> null
        }

    val title: String
        get() = when (kind) {
            is Kind.Session -> kind.summary.displayTitle
            is Kind.Task -> kind.task.title.ifBlank { kind.task.workflowName }
            is Kind.Run -> kind.routine.name
        }

    val agentIds: List<String>
        get() = when (kind) {
            is Kind.Session -> listOf(kind.summary.agentId)
            is Kind.Task -> kind.task.steps.filter { it.state == StepState.NEEDS_YOU }.mapNotNull { it.agentId }
            is Kind.Run -> listOf(kind.routine.agentId)
        }

    /** Resolves the owning Bot when this request comes from a `bot_work` session. */
    fun bot(hostStatesById: Map<String, HostUiState>): NeedBot? {
        val summary = (kind as? Kind.Session)?.summary ?: return null
        if (!summary.isBotWork) return null
        val ref = summary.bot ?: return null
        val homeId = ref.homeHostId ?: host.id
        val bot = hostStatesById[homeId]?.bot(ref.botId) ?: hostState.bot(ref.botId)
        val displayName = bot?.name ?: ref.botName ?: KettuStrings.t("Bot")
        return NeedBot(hostId = homeId, botId = ref.botId, bot = bot, name = displayName)
    }

    /** Display name shown in the RequestBar and sheet header (uses Bot name for Bot work). */
    fun name(hostStatesById: Map<String, HostUiState>): String =
        bot(hostStatesById)?.name ?: title

    /** Destination route for "Open session" / "Open <Bot>" / "Open run". */
    fun openRoute(hostStatesById: Map<String, HostUiState>): AppRoute = when (kind) {
        is Kind.Session -> {
            val needBot = bot(hostStatesById)
            if (needBot != null && hostStatesById.containsKey(needBot.hostId)) {
                AppRoute.BotPage(needBot.hostId, needBot.botId)
            } else {
                AppRoute.Session(SessionRef(host.id, kind.summary.id))
            }
        }
        is Kind.Task -> AppRoute.Task(TaskRef(host.id, kind.task.id))
        is Kind.Run -> AppRoute.RoutineRun(
            RoutineRunRef(
                hostId = host.id,
                routineId = kind.routine.id,
                sessionId = kind.sessionId,
                routineName = kind.routine.name,
                runTime = kind.run.time,
                level = kind.routine.scope.level,
            ),
        )
    }

    /** Selects the actionable human-facing [TaskNeed] (review, person, stuck, blocked, end_merge). */
    fun taskNeed(view: TaskView?): TaskNeed? =
        view?.needs?.lastOrNull { need ->
            need !is TaskNeed.Asking && need !is TaskNeed.Unknown
        }
}

/**
 * One individual waiting request fanned out from [RequestStore]: one row in Overview Inbox, one
 * page in the shared request sheet, and one unit counted by the request bar and Overview badge.
 */
internal data class WaitingRequestEntry(
    val id: String,
    val needItem: NeedItem,
    val request: ThreadRequest? = null,
    val suggestion: WorkflowSuggestion? = null,
    val askedAt: Double,
) {
    val host: HostModel get() = needItem.host
    val hostState: HostUiState get() = needItem.hostState
    val sessionId: String? get() = needItem.sessionId
}

/**
 * Expands session/task/run [NeedItem]s into one [WaitingRequestEntry] per individual waiting
 * request using the `sessions.requests` snapshot and local optimistic answers.
 */
internal fun expandWaitingRequestEntries(
    needItems: List<NeedItem>,
    answersByHost: Map<String, Map<String, SessionAnswers>>,
    snapshot: RequestStore.Snapshot,
): List<WaitingRequestEntry> {
    val out = mutableListOf<WaitingRequestEntry>()
    val seenIds = HashSet<String>()

    for (item in needItems) {
        val sid = item.sessionId
        if (sid == null) {
            // Workflow task need (review / stuck / person / blocked / end_merge).
            val id = "${item.id}::task"
            if (seenIds.add(id)) {
                out.add(
                    WaitingRequestEntry(
                        id = id,
                        needItem = item,
                        request = null,
                        suggestion = null,
                        askedAt = item.askedAt,
                    ),
                )
            }
            continue
        }

        val hostKey = "${item.host.id}/$sid"
        val open = snapshot.asksByKey[hostKey]
        val sessionAnswers = answersByHost[item.host.id]?.get(sid) ?: SessionAnswers()

        if (open == null) {
            // `sessions.requests` has not returned yet; keep one placeholder row until it arrives.
            val id = "${item.id}::pending"
            if (seenIds.add(id)) {
                out.add(
                    WaitingRequestEntry(
                        id = id,
                        needItem = item,
                        request = null,
                        suggestion = null,
                        askedAt = item.askedAt,
                    ),
                )
            }
            continue
        }

        val waiting = snapshot.waitingRequestsFor(item.host.id, sid, sessionAnswers)
        val waitingSuggestions = open.suggestions
            ?.filter { it.answer is WorkflowSuggestion.Answer.Waiting }
            .orEmpty()
        val requestSuggestionIds = waiting
            .filterIsInstance<ThreadRequest.WorkflowProposal>()
            .mapTo(HashSet()) { it.suggestion.id }

        var addedAny = false
        for (req in waiting) {
            val id = "${item.id}::req::${req.answerKey}"
            if (seenIds.add(id)) {
                val ts = open.askedAt?.get(req.id)
                    ?: open.askedAt?.get(req.answerKey)
                    ?: item.askedAt
                out.add(
                    WaitingRequestEntry(
                        id = id,
                        needItem = item,
                        request = req,
                        suggestion = null,
                        askedAt = ts,
                    ),
                )
                addedAny = true
            }
        }
        for (sug in waitingSuggestions) {
            if (sug.id in requestSuggestionIds) continue
            val id = "${item.id}::sug::${sug.id}"
            if (seenIds.add(id)) {
                val ts = open.askedAt?.get(sug.id) ?: item.askedAt
                out.add(
                    WaitingRequestEntry(
                        id = id,
                        needItem = item,
                        request = null,
                        suggestion = sug,
                        askedAt = ts,
                    ),
                )
                addedAny = true
            }
        }

        if (!addedAny && !snapshot.allAnsweredHere(item.host.id, sid, sessionAnswers)) {
            val rawWaiting = waitingRequests(open.entries.map { ThreadEntry.fromJson(it) })
            if (rawWaiting.isEmpty() && waitingSuggestions.isEmpty()) {
                val id = "${item.id}::pending"
                if (seenIds.add(id)) {
                    out.add(
                        WaitingRequestEntry(
                            id = id,
                            needItem = item,
                            request = null,
                            suggestion = null,
                            askedAt = item.askedAt,
                        ),
                    )
                }
            }
        }
    }

    return out.sortedByDescending { it.askedAt }
}

/**
 * App-wide store of pending requests across ALL paired computers (regardless of active computer
 * filter), backing the floating [RequestBar], swipeable [RequestSheet], Overview Inbox, and Project
 * page waiting-row previews.
 */
class RequestStore(
    private val scope: CoroutineScope,
) {
    data class Snapshot(
        val asksByKey: Map<String, OpenRequests> = emptyMap(),
        val taskViewsByKey: Map<String, TaskView> = emptyMap(),
        val routinesByHost: Map<String, List<Routine>> = emptyMap(),
        val lastAgentByKey: Map<String, String> = emptyMap(),
        val sheetOpen: Boolean = false,
        val sheetTargetEntryId: String? = null,
        val sheetOrderIds: List<String>? = null,
        val sheetOpenNonce: Int = 0,
        val barHeightDp: Float = 0f,
    ) {
        fun waitingRequestsFor(
            hostId: String,
            sessionId: String,
            answers: SessionAnswers = SessionAnswers(),
        ): List<ThreadRequest> {
            val open = asksByKey["$hostId/$sessionId"] ?: return emptyList()
            val parsed = waitingRequests(open.entries.map { ThreadEntry.fromJson(it) })
            return answers.showing(parsed)
        }

        fun suggestionFor(hostId: String, sessionId: String): WorkflowSuggestion? =
            asksByKey["$hostId/$sessionId"]?.suggestions
                ?.firstOrNull { it.answer is WorkflowSuggestion.Answer.Waiting }

        fun askedAtFor(hostId: String, sessionId: String): Double? {
            val open = asksByKey["$hostId/$sessionId"] ?: return null
            return open.askedAt?.values?.minOrNull()
        }

        fun taskViewFor(hostId: String, taskId: String): TaskView? =
            taskViewsByKey["$hostId/$taskId"]

        fun lastAgentTextFor(hostId: String, sessionId: String): String? =
            lastAgentByKey["$hostId/$sessionId"]?.takeIf { it.isNotBlank() }

        /**
         * True when we have already read this session's requests and every waiting request on it
         * was optimistically answered from this device.
         */
        fun allAnsweredHere(hostId: String, sessionId: String, answers: SessionAnswers): Boolean {
            if (answers.hidden.isEmpty()) return false
            val open = asksByKey["$hostId/$sessionId"] ?: return false
            if (open.suggestions?.any { it.answer is WorkflowSuggestion.Answer.Waiting } == true) return false
            val raw = waitingRequests(open.entries.map { ThreadEntry.fromJson(it) })
            return raw.isNotEmpty() && answers.showing(raw).isEmpty()
        }
    }

    private val _state = MutableStateFlow(Snapshot())
    val state: StateFlow<Snapshot> = _state.asStateFlow()

    private val fetchedAskStamp = ConcurrentHashMap<String, Double>()
    private val inFlightAsks = ConcurrentHashMap.newKeySet<String>()
    private val fetchedTaskStamp = ConcurrentHashMap<String, Double>()
    private val inFlightTasks = ConcurrentHashMap.newKeySet<String>()
    private val fetchedLastAgentStamp = ConcurrentHashMap<String, Double>()
    private val inFlightLastAgent = ConcurrentHashMap.newKeySet<String>()
    private val routineFollowJobs = HashMap<String, Job>()

    fun openSheet(entryId: String? = null, orderedIds: List<String>? = null) {
        _state.update {
            it.copy(
                sheetOpen = true,
                sheetTargetEntryId = entryId,
                sheetOrderIds = orderedIds,
                sheetOpenNonce = it.sheetOpenNonce + 1,
            )
        }
    }

    fun closeSheet() {
        _state.update {
            it.copy(
                sheetOpen = false,
                sheetTargetEntryId = null,
                sheetOrderIds = null,
            )
        }
    }

    /** Records a known last agent reply for `(hostId, sessionId)` so permission sheets can show it immediately. */
    fun recordLastAgentText(hostId: String, sessionId: String, text: String?) {
        val trimmed = text?.trim()?.takeIf { it.isNotEmpty() } ?: return
        val key = "$hostId/$sessionId"
        if (_state.value.lastAgentByKey[key] == trimmed) return
        _state.update { cur -> cur.copy(lastAgentByKey = cur.lastAgentByKey + (key to trimmed)) }
    }

    /** Loads the session's last agent message on demand when a permission sheet opens without cached text. */
    fun ensureLastAgentText(host: HostModel, sessionId: String, stamp: Double) {
        val key = "${host.id}/$sessionId"
        host.cachedLastAgentMessage(sessionId)?.let { local ->
            recordLastAgentText(host.id, sessionId, local)
            fetchedLastAgentStamp[key] = stamp
            return
        }
        if (!host.isOnline) return
        if (fetchedLastAgentStamp[key] == stamp) return
        if (!inFlightLastAgent.add(key)) return
        scope.launch {
            try {
                val outputs = host.client.sessionOutputs(sessionId)
                fetchedLastAgentStamp[key] = stamp
                val reply = outputs.reply?.trim()?.takeIf { it.isNotEmpty() }
                if (reply != null) {
                    _state.update { cur -> cur.copy(lastAgentByKey = cur.lastAgentByKey + (key to reply)) }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Throwable) {
                // Leave omitted when unavailable.
            } finally {
                inFlightLastAgent.remove(key)
            }
        }
    }

    fun setBarHeightDp(heightDp: Float) {
        val safe = if (heightDp.isFinite() && heightDp >= 0f) heightDp else 0f
        _state.update { cur ->
            if (abs(cur.barHeightDp - safe) > 0.5f) cur.copy(barHeightDp = safe) else cur
        }
    }

    /** Clears cached request payload for one session so the next poll reloads fresh asks. */
    fun invalidateSession(hostId: String, sessionId: String) {
        val key = "$hostId/$sessionId"
        fetchedAskStamp.remove(key)
    }

    /** Fetches `sessions.requests` for waiting sessions that haven't been loaded at [updatedAt]. */
    fun refreshSessionAsks(targets: List<Triple<HostModel, String, Double>>) {
        val online = targets.filter { it.first.isOnline }
        if (online.isEmpty()) return
        scope.launch {
            coroutineScope {
                for ((host, sessionId, stamp) in online) {
                    val key = "${host.id}/$sessionId"
                    if (fetchedAskStamp[key] == stamp && _state.value.asksByKey.containsKey(key)) continue
                    if (!inFlightAsks.add(key)) continue
                    async {
                        try {
                            val open = host.client.requests(sessionId)
                            fetchedAskStamp[key] = stamp
                            _state.update { cur -> cur.copy(asksByKey = cur.asksByKey + (key to open)) }
                        } catch (e: CancellationException) {
                            throw e
                        } catch (_: Throwable) {
                            // Transient network failure; keep previous snapshot and allow retry next cycle.
                        } finally {
                            inFlightAsks.remove(key)
                        }
                    }
                }
            }
        }
    }

    /** Fetches `tasks.get` for workflow tasks waiting on human review/input. */
    fun refreshTaskViews(targets: List<Triple<HostModel, String, Double>>) {
        val online = targets.filter { it.first.isOnline }
        if (online.isEmpty()) return
        scope.launch {
            coroutineScope {
                for ((host, taskId, stamp) in online) {
                    val key = "${host.id}/$taskId"
                    if (fetchedTaskStamp[key] == stamp && _state.value.taskViewsByKey.containsKey(key)) continue
                    if (!inFlightTasks.add(key)) continue
                    async {
                        try {
                            val view = host.client.task(taskId)
                            fetchedTaskStamp[key] = stamp
                            _state.update { cur -> cur.copy(taskViewsByKey = cur.taskViewsByKey + (key to view)) }
                        } catch (e: CancellationException) {
                            throw e
                        } catch (_: Throwable) {
                            // Ignore transient error; next poll retries.
                        } finally {
                            inFlightTasks.remove(key)
                        }
                    }
                }
            }
        }
    }

    /** Keeps routine lists loaded and live-subscribed for every online host so waiting runs surface globally. */
    fun syncRoutineHosts(hosts: List<HostModel>) {
        val onlineById = hosts.filter { it.isOnline }.associateBy { it.id }
        val toStop = routineFollowJobs.keys.filter { it !in onlineById }
        for (hostId in toStop) {
            routineFollowJobs.remove(hostId)?.cancel()
        }
        for ((hostId, host) in onlineById) {
            if (routineFollowJobs[hostId]?.isActive == true) continue
            routineFollowJobs[hostId] = scope.launch {
                runCatching { host.client.routines() }.onSuccess { list ->
                    _state.update { cur ->
                        cur.copy(routinesByHost = cur.routinesByHost + (hostId to list.routines))
                    }
                }
                host.channel.events.collect { ev ->
                    when (ev.name) {
                        "routine.changed" -> {
                            val updated = ev.payload.obj("routine")?.let {
                                runCatching { KettuJson.decodeFromJsonElement<Routine>(it) }.getOrNull()
                            } ?: return@collect
                            _state.update { cur ->
                                val list = cur.routinesByHost[hostId].orEmpty().toMutableList()
                                val idx = list.indexOfFirst { it.id == updated.id }
                                if (idx >= 0) list[idx] = updated else list.add(0, updated)
                                cur.copy(routinesByHost = cur.routinesByHost + (hostId to list))
                            }
                        }
                        "routine.removed" -> {
                            val removedId = ev.payload.str("routineId") ?: return@collect
                            _state.update { cur ->
                                val next = cur.routinesByHost[hostId].orEmpty().filterNot { it.id == removedId }
                                cur.copy(routinesByHost = cur.routinesByHost + (hostId to next))
                            }
                        }
                        "routine.run" -> {
                            val run = ev.payload.obj("run")?.let {
                                runCatching { KettuJson.decodeFromJsonElement<RoutineRun>(it) }.getOrNull()
                            } ?: return@collect
                            _state.update { cur ->
                                val next = cur.routinesByHost[hostId].orEmpty().map { r ->
                                    if (r.id != run.routineId) {
                                        r
                                    } else if (run.status.isActive) {
                                        r.copy(activeRun = run)
                                    } else {
                                        r.copy(
                                            activeRun = if (r.activeRun?.id == run.id) null else r.activeRun,
                                            lastRun = run,
                                        )
                                    }
                                }
                                cur.copy(routinesByHost = cur.routinesByHost + (hostId to next))
                            }
                        }
                    }
                }
            }
        }
    }

    /** Clears all tracking jobs and cached entries for a removed host. */
    fun removeHost(hostId: String) {
        routineFollowJobs.remove(hostId)?.cancel()
        val prefix = "$hostId/"
        fetchedAskStamp.keys.removeAll { it.startsWith(prefix) }
        fetchedTaskStamp.keys.removeAll { it.startsWith(prefix) }
        fetchedLastAgentStamp.keys.removeAll { it.startsWith(prefix) }
        _state.update { cur ->
            cur.copy(
                asksByKey = cur.asksByKey.filterKeys { !it.startsWith(prefix) },
                taskViewsByKey = cur.taskViewsByKey.filterKeys { !it.startsWith(prefix) },
                lastAgentByKey = cur.lastAgentByKey.filterKeys { !it.startsWith(prefix) },
                routinesByHost = cur.routinesByHost - hostId,
            )
        }
    }

    /** Builds the global ordered list of pending requests across [hosts]. */
    internal fun collectItems(
        hosts: List<HostModel>,
        hostStates: Map<String, HostUiState>,
        answersByHost: Map<String, Map<String, SessionAnswers>>,
        snapshot: Snapshot = _state.value,
    ): List<NeedItem> {
        val raw = collectAllRawItems(hosts, hostStates, snapshot)
        return raw.filter { item ->
            val sid = item.sessionId ?: return@filter true
            val ans = answersByHost[item.host.id]?.get(sid) ?: SessionAnswers()
            !snapshot.allAnsweredHere(item.host.id, sid, ans)
        }
    }

    /** Builds the expanded list of individual waiting requests across [hosts] (one per request). */
    internal fun collectEntries(
        hosts: List<HostModel>,
        hostStates: Map<String, HostUiState>,
        answersByHost: Map<String, Map<String, SessionAnswers>>,
        snapshot: Snapshot = _state.value,
    ): List<WaitingRequestEntry> = expandWaitingRequestEntries(
        needItems = collectItems(hosts, hostStates, answersByHost, snapshot),
        answersByHost = answersByHost,
        snapshot = snapshot,
    )

    /** Returns every `(host, sessionId, updatedAt)` source whose open requests should be fetched. */
    internal fun collectAskTargets(
        hosts: List<HostModel>,
        hostStates: Map<String, HostUiState>,
        snapshot: Snapshot = _state.value,
    ): List<Triple<HostModel, String, Double>> =
        collectAllRawItems(hosts, hostStates, snapshot).mapNotNull { item ->
            when (val kind = item.kind) {
                is NeedItem.Kind.Session -> Triple(item.host, kind.summary.id, kind.summary.updatedAt)
                is NeedItem.Kind.Run -> Triple(
                    item.host,
                    kind.sessionId,
                    kind.run.startedAt?.let { it + kind.run.workingMs } ?: kind.run.startedAt ?: 0.0,
                )
                is NeedItem.Kind.Task -> null
            }
        }

    /** Returns every `(host, taskId, updatedAt)` source whose [TaskView] should be fetched. */
    internal fun collectTaskTargets(
        hosts: List<HostModel>,
        hostStates: Map<String, HostUiState>,
    ): List<Triple<HostModel, String, Double>> = buildList {
        for (host in hosts) {
            val st = hostStates[host.id] ?: continue
            val nodes = buildHostHomeTree(host, st)
            for (node in nodes) {
                val task = node.task
                if (task != null && node.ownWaits) {
                    add(Triple(host, task.id, task.updatedAt))
                }
            }
        }
    }

    private fun collectAllRawItems(
        hosts: List<HostModel>,
        hostStates: Map<String, HostUiState>,
        snapshot: Snapshot,
    ): List<NeedItem> {
        val out = mutableListOf<NeedItem>()
        val seenIds = HashSet<String>()

        fun addSession(
            host: HostModel,
            hostState: HostUiState,
            node: HomeNode?,
            summary: SessionSummary,
            parentTitle: String?,
        ) {
            val id = "${host.id}/${summary.id}"
            if (!seenIds.add(id)) return
            val askedAt = snapshot.askedAtFor(host.id, summary.id) ?: summary.updatedAt
            out.add(
                NeedItem(
                    host = host,
                    hostState = hostState,
                    node = node,
                    kind = NeedItem.Kind.Session(summary),
                    parentTitle = parentTitle,
                    askedAt = askedAt,
                ),
            )
        }

        for (host in hosts) {
            val st = hostStates[host.id] ?: continue
            val nodes = buildHostHomeTree(host, st).filter { it.needsYou }
            for (node in nodes) {
                val nodeTitle = node.session?.displayTitle ?: node.task?.title
                if (node.session != null && node.session.isWaitingUser) {
                    addSession(host, st, node, node.session, parentTitle = null)
                } else if (node.task != null && node.ownWaits) {
                    val taskId = "${host.id}/task/${node.task.id}"
                    if (seenIds.add(taskId)) {
                        out.add(
                            NeedItem(
                                host = host,
                                hostState = st,
                                node = node,
                                kind = NeedItem.Kind.Task(node.task),
                                parentTitle = null,
                                askedAt = node.task.updatedAt,
                            ),
                        )
                    }
                }
                for (sub in node.subagents) {
                    if (sub.isWaitingUser) {
                        addSession(host, st, node, sub, parentTitle = nodeTitle)
                    }
                }
                for (child in node.children) {
                    val asking = child.asking ?: continue
                    val parent = if (child.session?.id == asking.id) nodeTitle else child.session?.displayTitle
                    addSession(host, st, node, asking, parentTitle = parent)
                }
            }

            // Active waiting bot_work sessions across every paired computer
            for (botSession in st.waitingBotWorkSessions) {
                addSession(host, st, node = null, summary = botSession, parentTitle = null)
            }

            // Waiting routine runs
            val routines = snapshot.routinesByHost[host.id].orEmpty()
            for (routine in routines) {
                val run = routine.activeRun ?: continue
                if (run.status != RunStatus.Waiting) continue
                val sid = run.sessionId ?: continue
                val runKey = "${host.id}/run/${run.id}"
                if (!seenIds.add(runKey)) continue
                val since = run.startedAt?.let { it + run.workingMs } ?: run.startedAt ?: 0.0
                val askedAt = snapshot.askedAtFor(host.id, sid) ?: since
                out.add(
                    NeedItem(
                        host = host,
                        hostState = st,
                        node = null,
                        kind = NeedItem.Kind.Run(routine = routine, run = run, sessionId = sid),
                        parentTitle = null,
                        askedAt = askedAt,
                    ),
                )
            }
        }

        return out.sortedByDescending { it.askedAt }
    }
}
