package cn.sparkon.tutti.app

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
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
import sh.kettu.kit.model.BotStatus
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

/** The Bot that owns a waiting `bot_main` or `bot_work` session, resolved on its home computer. */
data class NeedBot(
    val hostId: String,
    val botId: String,
    val bot: BotView?,
    val name: String,
    val chatId: String? = null,
)

/**
 * A pending request awaiting user action across any paired computer: a regular/subagent/bot_work/
 * bot_main session, a waiting Bot main session reported by `bots.list`, a workflow task needing
 * review/input/unstuck, or a waiting routine run.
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
        data class BotMain(
            val bot: BotView,
            val sessionId: String?,
            val chatId: String?,
        ) : Kind()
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
            is Kind.BotMain -> "${host.id}/bot_main/${kind.bot.id}"
            is Kind.Task -> "${host.id}/task/${kind.task.id}"
            is Kind.Run -> "${host.id}/run/${kind.run.id}"
        }

    val sessionId: String?
        get() = when (kind) {
            is Kind.Session -> kind.summary.id
            is Kind.BotMain -> kind.sessionId
            is Kind.Run -> kind.sessionId
            is Kind.Task -> null
        }

    val folder: String?
        get() = when (kind) {
            is Kind.Session -> kind.summary.projectPath
            is Kind.BotMain -> null
            is Kind.Run -> kind.routine.projectPath
            is Kind.Task -> null
        }

    val title: String
        get() = when (kind) {
            is Kind.Session -> kind.summary.displayTitle
            is Kind.BotMain -> kind.bot.name
            is Kind.Task -> kind.task.title.ifBlank { kind.task.workflowName }
            is Kind.Run -> kind.routine.name
        }

    val agentIds: List<String>
        get() = when (kind) {
            is Kind.Session -> listOf(kind.summary.agentId)
            is Kind.BotMain -> listOf(kind.bot.agentId)
            is Kind.Task -> kind.task.steps.filter { it.state == StepState.NEEDS_YOU }.mapNotNull { it.agentId }
            is Kind.Run -> listOf(kind.routine.agentId)
        }

    /** Resolves the owning Bot when this request comes from a `bot_main` or `bot_work` session. */
    fun bot(hostStatesById: Map<String, HostUiState>): NeedBot? {
        if (kind is Kind.BotMain) {
            return NeedBot(
                hostId = host.id,
                botId = kind.bot.id,
                bot = kind.bot,
                name = kind.bot.name,
                chatId = kind.chatId ?: kind.bot.defaultChat?.id,
            )
        }
        val summary = (kind as? Kind.Session)?.summary ?: return null
        if (!summary.isBotWork && !summary.isBotMain) return null
        val ref = summary.bot
        if (ref != null) {
            val homeId = ref.homeHostId ?: host.id
            val bot = hostStatesById[homeId]?.bot(ref.botId) ?: hostState.bot(ref.botId)
            val displayName = bot?.name ?: ref.botName ?: KettuStrings.t("Bot")
            val chatId = if (summary.isBotMain) {
                bot?.chatForSessionId(summary.id)?.id ?: bot?.defaultChat?.id
            } else {
                null
            }
            return NeedBot(hostId = homeId, botId = ref.botId, bot = bot, name = displayName, chatId = chatId)
        }
        if (summary.isBotMain) {
            val matched = hostState.bots.firstOrNull { b ->
                b.mainSessionId == summary.id || b.chatForSessionId(summary.id) != null
            } ?: return null
            val chatId = matched.chatForSessionId(summary.id)?.id ?: matched.defaultChat?.id
            return NeedBot(hostId = host.id, botId = matched.id, bot = matched, name = matched.name, chatId = chatId)
        }
        return null
    }

    /** Display name shown in the RequestBar and sheet header (uses Bot name for Bot sessions). */
    fun name(hostStatesById: Map<String, HostUiState>): String =
        bot(hostStatesById)?.name ?: title

    /** Destination route for "Open session" / "Open <Bot>" / "Open run" / "Open task" / step reply session. */
    fun openRoute(
        hostStatesById: Map<String, HostUiState>,
        taskView: TaskView? = null,
    ): AppRoute = when (kind) {
        is Kind.BotMain -> AppRoute.BotChat(
            hostId = host.id,
            botId = kind.bot.id,
            chatId = kind.chatId ?: kind.bot.defaultChat?.id ?: "main",
        )
        is Kind.Session -> {
            val needBot = bot(hostStatesById)
            when {
                kind.summary.isBotMain && needBot != null -> AppRoute.BotChat(
                    hostId = needBot.hostId,
                    botId = needBot.botId,
                    chatId = needBot.chatId ?: needBot.bot?.defaultChat?.id ?: "main",
                )
                needBot != null && hostStatesById.containsKey(needBot.hostId) ->
                    AppRoute.BotPage(needBot.hostId, needBot.botId)
                else -> AppRoute.Session(SessionRef(host.id, kind.summary.id))
            }
        }
        is Kind.Task -> {
            val replySession = resolveTaskQuestionSessionTarget(
                hostId = host.id,
                task = kind.task,
                view = taskView,
                knownHostIds = hostStatesById.keys,
            )
            if (replySession != null) {
                AppRoute.Session(replySession)
            } else {
                AppRoute.Task(TaskRef(host.id, kind.task.id))
            }
        }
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

    /** Selects the actionable human-facing [TaskNeed] (including a step's own `Asking` question). */
    fun taskNeed(view: TaskView?): TaskNeed? =
        view?.needs?.lastOrNull { need -> need.isOwnTaskNeed }
}

/**
 * Resolves the step session to open when a workflow task's active need is a step waiting for the
 * user's reply to its own question (from host 0.1.103+); returns null for other needs or when the
 * step's remote host is not paired on this device.
 */
internal fun resolveTaskQuestionSessionTarget(
    hostId: String,
    task: TaskSummary,
    view: TaskView?,
    knownHostIds: Set<String>,
): SessionRef? {
    if (view != null) {
        val primaryNeed = view.needs.lastOrNull { it.isOwnTaskNeed } as? TaskNeed.Asking ?: return null
        if (primaryNeed.question.isNullOrBlank() || primaryNeed.sessionId.isBlank()) return null
        val remoteHostId = primaryNeed.hostId?.takeIf { it.isNotBlank() }
        val resolvedHostId = when {
            remoteHostId == null -> hostId
            remoteHostId in knownHostIds -> remoteHostId
            else -> return null
        }
        return SessionRef(resolvedHostId, primaryNeed.sessionId)
    }
    val step = task.askingQuestionStep ?: return null
    val sid = step.sessionId?.takeIf { it.isNotBlank() } ?: return null
    val remoteHostId = step.hostId?.takeIf { it.isNotBlank() }
    val resolvedHostId = when {
        remoteHostId == null -> hostId
        remoteHostId in knownHostIds -> remoteHostId
        else -> return null
    }
    return SessionRef(resolvedHostId, sid)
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

    /** Whether this only stands in for a request that has not been read yet. */
    val isPlaceholder: Boolean get() = id.endsWith("::pending") || id.endsWith("::bot")

    /** Whether this device gave the answer, now that the entry no longer waits. */
    fun answeredHere(): Boolean {
        val answers = host.answers
        val sid = sessionId
        return answers.wasGivenHere(id) || (sid != null && request != null && answers.answeredHere(sid, request))
    }
}

/** Identifies a request within its session so a Bot's work and its chat can be matched. */
internal fun passedOnBotWorkToken(hostId: String, sessionId: String, request: ThreadRequest): String =
    "$hostId/$sessionId/${request.answerKey}"

/**
 * Tokens of requests that a Bot's work asked for and that the Bot passed on to one of its active
 * waiting chats, where they are answered. [waitingRequests] must include requests answered on this
 * device a moment ago so answering in the chat does not bring the work row back before refresh.
 */
internal fun collectPassedOnBotWorkTokens(
    activeBotChats: Iterable<Pair<String, String>>,
    waitingRequests: (hostId: String, sessionId: String) -> List<ThreadRequest>,
): Set<String> = buildSet {
    for ((hostId, sessionId) in activeBotChats) {
        for (request in waitingRequests(hostId, sessionId)) {
            if (request !is ThreadRequest.BotWorkRequest) continue
            val work = request.entry
            add(passedOnBotWorkToken(work.workHostId ?: hostId, work.workSessionId, request))
        }
    }
}

/** Returns requests of a Bot's work session not already passed on to one of its active chats. */
internal fun unpassedBotWorkRequests(
    hostId: String,
    sessionId: String,
    requests: List<ThreadRequest>,
    passedOn: Set<String>,
): List<ThreadRequest> = requests.filterNot { passedOnBotWorkToken(hostId, sessionId, it) in passedOn }

/**
 * Expands session/task/run [NeedItem]s into one [WaitingRequestEntry] per individual waiting
 * request using the `sessions.requests` snapshot and local optimistic answers.
 */
internal fun expandWaitingRequestEntries(
    needItems: List<NeedItem>,
    answersByHost: Map<String, Map<String, SessionAnswers>>,
    snapshot: RequestStore.Snapshot,
    passedOn: Set<String> = emptySet(),
): List<WaitingRequestEntry> {
    val out = mutableListOf<WaitingRequestEntry>()
    val seenIds = HashSet<String>()

    for (item in needItems) {
        val sid = item.sessionId
        if (sid == null) {
            // Workflow task need or unhydrated Bot main wait without a sessionId yet.
            val suffix = if (item.kind is NeedItem.Kind.BotMain) "bot" else "task"
            val id = "${item.id}::$suffix"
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

        val liveBotRequests = item.host.state.value.botRequests
        val visibleWaiting = snapshot.waitingRequestsFor(item.host.id, sid, sessionAnswers, liveBotRequests)
        val isBotWork = (item.kind as? NeedItem.Kind.Session)?.summary?.isBotWork == true
        val waiting = if (isBotWork && passedOn.isNotEmpty()) {
            unpassedBotWorkRequests(item.host.id, sid, visibleWaiting, passedOn)
        } else {
            visibleWaiting
        }
        val waitingSuggestions = open.suggestions
            ?.filter {
                it.purpose != WorkflowSuggestion.Purpose.UNKNOWN &&
                    it.answer is WorkflowSuggestion.Answer.Waiting &&
                    !sessionAnswers.hides(ThreadRequest.WorkflowProposal(it))
            }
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

        if (!addedAny && !snapshot.allAnsweredHere(item.host.id, sid, sessionAnswers, liveBotRequests)) {
            val rawWaiting = waitingRequests(open.entries.map { ThreadEntry.fromJson(it) }, liveBotRequests)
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
 * Whether [requestId], shown outside the app's own pages, is not among the requests read as
 * [waiting]. False while none were made out, as then the number of requests decides.
 */
internal fun isRequestGone(requestId: String?, waiting: List<ThreadRequest>): Boolean =
    !requestId.isNullOrBlank() && waiting.isNotEmpty() &&
        waiting.none { it.answerKey == requestId || it.id == requestId }

/**
 * App-wide store of pending requests across ALL paired computers (regardless of active computer
 * filter), backing the floating [RequestBar], swipeable [RequestSheet], Overview Inbox, and Project
 * page waiting-row previews.
 */
class RequestStore(
    private val scope: CoroutineScope,
    /** Once what a session waits for was read, for what is shown outside the app's own pages. */
    private val onAsksRead: (hostId: String, sessionId: String) -> Unit = { _, _ -> },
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
            botRequests: List<sh.kettu.kit.model.BotRequest> = emptyList(),
        ): List<ThreadRequest> {
            val open = asksByKey["$hostId/$sessionId"] ?: return emptyList()
            val parsed = waitingRequests(open.entries.map { ThreadEntry.fromJson(it) }, botRequests)
            return answers.showing(parsed)
        }

        fun suggestionFor(hostId: String, sessionId: String): WorkflowSuggestion? =
            asksByKey["$hostId/$sessionId"]?.suggestions
                ?.firstOrNull {
                    it.purpose != WorkflowSuggestion.Purpose.UNKNOWN &&
                        it.answer is WorkflowSuggestion.Answer.Waiting
                }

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
        fun allAnsweredHere(
            hostId: String,
            sessionId: String,
            answers: SessionAnswers,
            botRequests: List<sh.kettu.kit.model.BotRequest> = emptyList(),
        ): Boolean {
            if (answers.hidden.isEmpty()) return false
            val open = asksByKey["$hostId/$sessionId"] ?: return false
            val rawSuggestions = open.suggestions
                .orEmpty()
                .filter {
                    it.purpose != WorkflowSuggestion.Purpose.UNKNOWN &&
                        it.answer is WorkflowSuggestion.Answer.Waiting
                }
                .map { ThreadRequest.WorkflowProposal(it) }
            val raw = waitingRequests(open.entries.map { ThreadEntry.fromJson(it) }, botRequests) + rawSuggestions
            return raw.isNotEmpty() && answers.showing(raw).isEmpty()
        }
    }

    private val _state = MutableStateFlow(Snapshot())
    val state: StateFlow<Snapshot> = _state.asStateFlow()

    private val askReads = WaitingReads()

    /** How many requests each session was last said to wait on, by a `session.summary` event. */
    private val waitingCounts = ConcurrentHashMap<String, Int>()
    private val taskReads = WaitingReads()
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
                host.recordSessionOutputs(sessionId, outputs, stamp)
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
        askReads.forget(key)
    }

    /**
     * Evicts or invalidates a cached [TaskView] when its live [TaskSummary] changes.
     * Archiving a workflow on desktop does not bump `updatedAt`, so closed/archived tasks must
     * be evicted immediately instead of remaining cached under the old stamp.
     */
    fun onTaskChanged(hostId: String, task: TaskSummary) {
        val key = "$hostId/${task.id}"
        if (!task.isActiveWorkflowTask || !task.needsYou) {
            evictTask(hostId, task.id)
        } else {
            taskReads.forget(key)
        }
    }

    /** Evicts a cached [TaskView] and its fetch stamp (e.g. when a task is archived, closed, or removed). */
    fun evictTask(hostId: String, taskId: String) {
        val key = "$hostId/$taskId"
        taskReads.forget(key)
        _state.update { cur ->
            if (!cur.taskViewsByKey.containsKey(key)) cur
            else cur.copy(taskViewsByKey = cur.taskViewsByKey - key)
        }
    }

    /** Reconciles cached [TaskView] snapshots for [hostId] against an authoritative `tasks.list`. */
    fun reconcileHostTasks(hostId: String, liveTasks: Map<String, TaskSummary>) {
        val prefix = "$hostId/"
        val staleKeys = HashSet<String>()
        for (key in _state.value.taskViewsByKey.keys) {
            if (!key.startsWith(prefix)) continue
            val taskId = key.removePrefix(prefix)
            val live = liveTasks[taskId]
            if (live == null || !live.isActiveWorkflowTask || !live.needsYou) {
                staleKeys.add(key)
            }
        }
        taskReads.forgetIf { key ->
            if (!key.startsWith(prefix)) return@forgetIf false
            val live = liveTasks[key.removePrefix(prefix)]
            live == null || !live.isActiveWorkflowTask || !live.needsYou
        }
        if (staleKeys.isNotEmpty()) {
            _state.update { cur ->
                cur.copy(taskViewsByKey = cur.taskViewsByKey - staleKeys)
            }
        }
    }

    /**
     * Fetches `sessions.requests` for waiting sessions not yet read at their `updatedAt` and number
     * of requests over the computer's current connection. Computers that are not online are skipped
     * and keep what they show.
     */
    internal fun refreshSessionAsks(targets: List<AskTarget>) {
        readWaiting(
            targets = targets,
            reads = askReads,
            hasValue = { it in _state.value.asksByKey },
            read = { host, sessionId -> host.client.requests(sessionId) },
            store = { host, sessionId, open ->
                _state.update { cur -> cur.copy(asksByKey = cur.asksByKey + ("${host.id}/$sessionId" to open)) }
                onAsksRead(host.id, sessionId)
            },
        )
    }

    /** Reads [targets] again even if nothing says they changed; what is shown stays until then. */
    internal fun rereadSessionAsks(targets: List<AskTarget>) {
        targets.forEach { askReads.redo("${it.host.id}/${it.sessionId}") }
        refreshSessionAsks(targets)
    }

    /** [rereadSessionAsks] for one session, as after the computer said a request of it is gone. */
    fun rereadSession(host: HostModel, sessionId: String) {
        val summary = host.sessionSummary(sessionId)
        rereadSessionAsks(
            listOf(AskTarget(host, sessionId, summary?.updatedAt ?: 0.0, summary?.permissionCount ?: 0)),
        )
    }

    /** Reads what one session waits for, for a page that needs it now and says when that fails. */
    suspend fun readSession(host: HostModel, sessionId: String) {
        val key = "${host.id}/$sessionId"
        val before = _state.value.asksByKey[key]
        val open = host.client.requests(sessionId)
        // What another read stored meanwhile is newer than this one may be.
        _state.update { cur ->
            if (cur.asksByKey[key] !== before) cur else cur.copy(asksByKey = cur.asksByKey + (key to open))
        }
        onAsksRead(host.id, sessionId)
    }

    /**
     * Follows each `session.summary` event, before events that come together become one state: a
     * request replaced by another takes the count to none and back, and leaves `updatedAt` alone.
     */
    fun onSessionSummary(host: HostModel, summary: SessionSummary) {
        val key = "${host.id}/${summary.id}"
        val count = if (summary.archivedAt == null) summary.permissionCount else 0
        val before = waitingCounts.put(key, count)
        if (before == count) return
        // A Bot's main chat can wait on what its own count leaves out.
        if (count == 0 && summary.origin != SessionOrigin.BOT_MAIN) {
            askReads.redo(key)
            _state.update { cur -> if (key in cur.asksByKey) cur.copy(asksByKey = cur.asksByKey - key) else cur }
            return
        }
        if (count == 0 && key !in _state.value.asksByKey) return
        if (before != null) askReads.redo(key)
        refreshSessionAsks(listOf(AskTarget(host, summary.id, summary.updatedAt, count)))
    }

    /** Fetches `tasks.get` for workflow tasks waiting on human review/input, by the rules of [refreshSessionAsks]. */
    fun refreshTaskViews(targets: List<Triple<HostModel, String, Double>>) {
        readWaiting(
            targets = targets.map { (host, taskId, stamp) -> AskTarget(host, taskId, stamp) },
            reads = taskReads,
            hasValue = { it in _state.value.taskViewsByKey },
            read = { host, taskId -> host.client.task(taskId) },
            store = { host, taskId, view ->
                _state.update { cur -> cur.copy(taskViewsByKey = cur.taskViewsByKey + ("${host.id}/$taskId" to view)) }
            },
        )
    }

    private fun <T> readWaiting(
        targets: List<AskTarget>,
        reads: WaitingReads,
        hasValue: (key: String) -> Boolean,
        read: suspend (host: HostModel, id: String) -> T,
        store: (host: HostModel, id: String, value: T) -> Unit,
    ) {
        for ((host, id, stamp, count) in targets) {
            if (!host.isOnline) continue
            val key = "${host.id}/$id"
            val mark = WaitingReads.Mark(stamp, host.state.value.connectionEpoch, count)
            if (!reads.begin(key, mark, hasValue(key))) continue
            scope.launch {
                var next: WaitingReads.Mark? = mark
                try {
                    while (next != null) {
                        val current: WaitingReads.Mark = next
                        val ok = try {
                            val value = read(host, id)
                            // What came may be from before the change that asked for another read.
                            if (!reads.isOutdated(key)) store(host, id, value)
                            true
                        } catch (e: CancellationException) {
                            throw e
                        } catch (_: Throwable) {
                            // Keep the previous snapshot; a later change or connection reads again.
                            false
                        }
                        next = reads.finish(key, current, ok)
                    }
                } finally {
                    if (next != null) reads.abandon(key)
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
        askReads.forgetIf { it.startsWith(prefix) }
        waitingCounts.keys.removeAll { it.startsWith(prefix) }
        taskReads.forgetIf { it.startsWith(prefix) }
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
        val passedOn = collectPassedOnTokens(hosts, hostStates, snapshot)
        val raw = collectAllRawItems(hosts, hostStates, snapshot, passedOn = passedOn)
        return raw.filter { item ->
            val sid = item.sessionId ?: return@filter true
            val ans = answersByHost[item.host.id]?.get(sid) ?: SessionAnswers()
            val liveBotReqs = hostStates[item.host.id]?.botRequests.orEmpty()
            if (snapshot.allAnsweredHere(item.host.id, sid, ans, liveBotReqs)) return@filter false
            val isBotWork = (item.kind as? NeedItem.Kind.Session)?.summary?.isBotWork == true
            if (isBotWork && passedOn.isNotEmpty()) {
                val all = snapshot.waitingRequestsFor(item.host.id, sid, botRequests = liveBotReqs)
                val own = unpassedBotWorkRequests(item.host.id, sid, all, passedOn)
                if (own.isNotEmpty() && ans.showing(own).isEmpty()) return@filter false
            }
            true
        }
    }

    /** Builds the expanded list of individual waiting requests across [hosts] (one per request). */
    internal fun collectEntries(
        hosts: List<HostModel>,
        hostStates: Map<String, HostUiState>,
        answersByHost: Map<String, Map<String, SessionAnswers>>,
        snapshot: Snapshot = _state.value,
    ): List<WaitingRequestEntry> {
        val passedOn = collectPassedOnTokens(hosts, hostStates, snapshot)
        return expandWaitingRequestEntries(
            needItems = collectItems(hosts, hostStates, answersByHost, snapshot),
            answersByHost = answersByHost,
            snapshot = snapshot,
            passedOn = passedOn,
        )
    }

    /** Returns every session whose open requests should be fetched. */
    internal fun collectAskTargets(
        hosts: List<HostModel>,
        hostStates: Map<String, HostUiState>,
        snapshot: Snapshot = _state.value,
    ): List<AskTarget> =
        collectAllRawItems(hosts, hostStates, snapshot, passedOn = null).mapNotNull { item ->
            when (val kind = item.kind) {
                is NeedItem.Kind.Session -> AskTarget(
                    item.host,
                    kind.summary.id,
                    kind.summary.updatedAt,
                    kind.summary.permissionCount,
                )
                is NeedItem.Kind.BotMain -> kind.sessionId?.let { sid ->
                    AskTarget(item.host, sid, kind.bot.sortTimestamp, kind.bot.needsYouCount)
                }
                is NeedItem.Kind.Run -> AskTarget(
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

    private fun collectPassedOnTokens(
        hosts: List<HostModel>,
        hostStates: Map<String, HostUiState>,
        snapshot: Snapshot,
    ): Set<String> {
        val activeBotChats = buildList {
            for (host in hosts) {
                val st = hostStates[host.id] ?: continue
                for (botMainSession in st.waitingBotMainSessions) {
                    val matchedBot = botMainSession.bot?.botId?.let { st.bot(it) }
                        ?: st.bots.firstOrNull { b ->
                            b.mainSessionId == botMainSession.id || b.chatForSessionId(botMainSession.id) != null
                        }
                    if (matchedBot?.chatForSessionId(botMainSession.id)?.archived == true) continue
                    add(host.id to botMainSession.id)
                }
                for (bot in st.bots) {
                    val isWaitingBot = bot.needsYouCount > 0 || bot.effectiveStatus == BotStatus.NEEDS_YOU
                    if (!isWaitingBot) continue
                    val mainChat = bot.defaultChat
                    if (mainChat?.archived == true) continue
                    val mainSid = mainChat?.sessionId ?: bot.mainSessionId ?: continue
                    if (st.isSessionArchived(mainSid)) continue
                    add(host.id to mainSid)
                }
            }
        }
        return collectPassedOnBotWorkTokens(activeBotChats) { hostId, sessionId ->
            snapshot.waitingRequestsFor(
                hostId = hostId,
                sessionId = sessionId,
                botRequests = hostStates[hostId]?.botRequests.orEmpty(),
            )
        }
    }

    private fun collectAllRawItems(
        hosts: List<HostModel>,
        hostStates: Map<String, HostUiState>,
        snapshot: Snapshot,
        passedOn: Set<String>? = collectPassedOnTokens(hosts, hostStates, snapshot),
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
            val waitingWorkCountByBot = HashMap<String, Int>()
            for (botSession in st.waitingBotWorkSessions) {
                if (passedOn != null && passedOn.isNotEmpty()) {
                    val asks = snapshot.waitingRequestsFor(host.id, botSession.id, botRequests = st.botRequests)
                    if (asks.isNotEmpty() && unpassedBotWorkRequests(host.id, botSession.id, asks, passedOn).isEmpty()) {
                        continue
                    }
                }
                addSession(host, st, node = null, summary = botSession, parentTitle = null)
                botSession.bot?.botId?.let { bid ->
                    waitingWorkCountByBot[bid] = (waitingWorkCountByBot[bid] ?: 0) + 1
                }
            }

            // Active waiting bot_main sessions hydrated in `sessions`
            val coveredBotMainIds = HashSet<String>()
            for (botMainSession in st.waitingBotMainSessions) {
                val matchedBot = botMainSession.bot?.botId?.let { st.bot(it) }
                    ?: st.bots.firstOrNull { b ->
                        b.mainSessionId == botMainSession.id || b.chatForSessionId(botMainSession.id) != null
                    }
                if (matchedBot?.chatForSessionId(botMainSession.id)?.archived == true) continue
                addSession(host, st, node = null, summary = botMainSession, parentTitle = null)
                (botMainSession.bot?.botId ?: matchedBot?.id)?.let { coveredBotMainIds.add(it) }
            }

            // Waiting Bot main sessions reported by `bots.list` (`needsYouCount > 0` / `NEEDS_YOU`)
            // even when `bot_main` is not yet hydrated in `sessions` (e.g. entered waiting while offline).
            for (bot in st.bots) {
                val isWaitingBot = bot.needsYouCount > 0 || bot.effectiveStatus == BotStatus.NEEDS_YOU
                if (!isWaitingBot) continue
                if (bot.id in coveredBotMainIds) continue
                val mainChat = bot.defaultChat
                if (mainChat?.archived == true) continue
                val mainSid = mainChat?.sessionId ?: bot.mainSessionId
                if (mainSid != null && "${host.id}/$mainSid" in seenIds) continue
                val workCovered = waitingWorkCountByBot[bot.id] ?: 0
                if (workCovered > 0 && workCovered >= bot.needsYouCount) continue
                val botKey = "${host.id}/bot_main/${bot.id}"
                if (!seenIds.add(botKey)) continue
                val askedAt = mainSid?.let { snapshot.askedAtFor(host.id, it) } ?: bot.sortTimestamp
                out.add(
                    NeedItem(
                        host = host,
                        hostState = st,
                        node = null,
                        kind = NeedItem.Kind.BotMain(
                            bot = bot,
                            sessionId = mainSid,
                            chatId = mainChat?.id,
                        ),
                        parentTitle = null,
                        askedAt = askedAt,
                    ),
                )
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

/** A session to read the requests of, as it was when that was asked for. */
internal data class AskTarget(
    val host: HostModel,
    val sessionId: String,
    val updatedAt: Double,
    /** How many requests it says it waits on. */
    val waiting: Int = 0,
)

/**
 * Which waiting items were read, so each is read once per change and once per connection.
 *
 * A change or a new connection that arrives while an item is being read makes [finish] return what
 * to read next, instead of being dropped: a read that dies with its connection would otherwise
 * swallow the one the new connection asked for.
 */
internal class WaitingReads {
    /**
     * What a read answers for: the item's `updatedAt`, the connection it went over, and how many
     * requests waited, which can change while `updatedAt` does not.
     */
    data class Mark(val stamp: Double, val connectionEpoch: Long, val waiting: Int = 0)

    private val done = HashMap<String, Mark>()
    private val running = HashMap<String, Mark>()

    /** Being read, but from before something that asks for another read. */
    private val outdated = HashSet<String>()

    /** True when the caller has to read [key] now; false when it was read or is being read. */
    @Synchronized
    fun begin(key: String, mark: Mark, hasValue: Boolean): Boolean {
        if (key in running) {
            running[key] = mark
            return false
        }
        if (hasValue && done[key] == mark) return false
        running[key] = mark
        return true
    }

    /** Ends a read of [mark]. Returns what was asked for meanwhile and must be read next, if anything. */
    @Synchronized
    fun finish(key: String, mark: Mark, ok: Boolean): Mark? {
        if (outdated.remove(key)) return running[key]
        if (ok) done[key] = mark
        val wanted = running[key]?.takeIf { it != mark }
        if (wanted == null) running.remove(key)
        return wanted
    }

    @Synchronized
    fun abandon(key: String) {
        running.remove(key)
        outdated.remove(key)
    }

    /** Has the next [begin] read [key] whatever its mark, and a read on its way go again. */
    @Synchronized
    fun redo(key: String) {
        done.remove(key)
        if (key in running) outdated.add(key)
    }

    @Synchronized
    fun isOutdated(key: String): Boolean = key in outdated

    @Synchronized
    fun forget(key: String) {
        done.remove(key)
    }

    @Synchronized
    fun forgetIf(matches: (key: String) -> Boolean) {
        done.keys.removeAll { matches(it) }
    }
}
