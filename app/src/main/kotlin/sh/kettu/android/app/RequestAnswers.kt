package cn.sparkon.tutti.app

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.serialization.SerializationException
import sh.kettu.kit.client.HostClient
import sh.kettu.kit.client.answerBrowserOrigin
import sh.kettu.kit.client.answerBotChange
import sh.kettu.kit.client.answerBotChannelReply
import sh.kettu.kit.client.answerBotSshAccess
import sh.kettu.kit.client.answerBotTargetAccess
import sh.kettu.kit.client.answerComputerApp
import sh.kettu.kit.client.answerControlAsk
import sh.kettu.kit.client.answerDecision
import sh.kettu.kit.client.answerMcpChange
import sh.kettu.kit.client.answerMemory
import sh.kettu.kit.client.answerProjectHooks
import sh.kettu.kit.client.answerPublish
import sh.kettu.kit.client.answerReport
import sh.kettu.kit.client.answerRoutineChange
import sh.kettu.kit.client.answerSettingsChange
import sh.kettu.kit.client.answerSshAccess
import sh.kettu.kit.client.answerSshExec
import sh.kettu.kit.client.answerSshRollout
import sh.kettu.kit.client.answerSurfaceAccess
import sh.kettu.kit.client.answerWorkflowSuggestion
import sh.kettu.kit.client.botDeliveryAction
import sh.kettu.kit.client.declineComputerSetup
import sh.kettu.kit.client.declineFileAccess
import sh.kettu.kit.client.genUiDismiss
import sh.kettu.kit.client.respondWithValues
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.model.BotChangeEntry
import sh.kettu.kit.model.BotDeliveryAction
import sh.kettu.kit.model.BotGrantLevel
import sh.kettu.kit.model.BotHostProjectMode
import sh.kettu.kit.model.BotSshAccessDecision
import sh.kettu.kit.model.BotSshGrantLevel
import sh.kettu.kit.model.BotTargetAccessDecision
import sh.kettu.kit.model.ControlAskEntry
import sh.kettu.kit.model.DecisionAnswerKind
import sh.kettu.kit.model.DeviceAccessEntry
import sh.kettu.kit.model.FormValue
import sh.kettu.kit.model.HostRequestEntry
import sh.kettu.kit.model.MarketPublishEntry
import sh.kettu.kit.model.McpChangeEntry
import sh.kettu.kit.model.PendingPermission
import sh.kettu.kit.model.PermissionKind
import sh.kettu.kit.model.ProblemReportEntry
import sh.kettu.kit.model.ProjectHooksEntry
import sh.kettu.kit.model.ProjectMcpEntry
import sh.kettu.kit.model.QuestionAnswer
import sh.kettu.kit.model.RoutineChangeEntry
import sh.kettu.kit.model.SettingsChangeEntry
import sh.kettu.kit.model.SshAccessDecision
import sh.kettu.kit.model.SshExecDecision
import sh.kettu.kit.model.SshRolloutDecision
import sh.kettu.kit.model.SurfaceAccessEntry
import sh.kettu.kit.model.ThreadEntry
import sh.kettu.kit.model.ThreadRequest
import sh.kettu.kit.model.WorkflowSuggestion
import java.util.concurrent.ConcurrentHashMap

/** How long the computer may take to drop what [RequestAnswerer.givenHere] answered. */
private const val GIVEN_HERE_MS = 10_000L

/** What one session's requests look like after the answers given on this device. */
data class SessionAnswers(
    /** The requests whose answer went or is on its way, by [answerKey]. */
    val hidden: Set<String> = emptySet(),
    /** Why the last answer to a request failed, by [answerKey]. */
    val failures: Map<String, String> = emptyMap(),
) {
    fun hides(request: ThreadRequest): Boolean = request.answerKey in hidden

    fun failure(request: ThreadRequest): String? = failures[request.answerKey]

    /** The requests still to show, leaving out those answered here. */
    fun showing(waiting: List<ThreadRequest>): List<ThreadRequest> =
        if (hidden.isEmpty()) waiting else waiting.filterNot { hides(it) }
}

/**
 * Sends the answers to one computer's requests, wherever they are given: a session's dock, Home's
 * Needs you card or a notification. A request hides as soon as its answer goes and comes back,
 * with why, if the answer fails; one that was gone already stays gone, and [gone] says so.
 * The computer never asks twice under one request id, so a request answered here stays hidden.
 */
class RequestAnswerer(
    private val client: HostClient,
    private val scope: CoroutineScope,
    private val mayAllow: suspend () -> Boolean,
    private val computerName: () -> String,
    /** Once the computer took an answer in the session. */
    private val answered: (sessionId: String) -> Unit = {},
    /** Whenever what the session's requests look like changes. */
    private val changed: (sessionId: String, answers: SessionAnswers) -> Unit = { _, _ -> },
    private val now: () -> Long = System::currentTimeMillis,
    /** When the computer said that a request of the session no longer waits, so the answer did nothing. */
    private val gone: (sessionId: String) -> Unit = {},
) {
    private val _state = MutableStateFlow<Map<String, SessionAnswers>>(emptyMap())

    /** Each session's answers, by session id; a session with none is left out. */
    val state: StateFlow<Map<String, SessionAnswers>> = _state.asStateFlow()

    /** Answers on their way, a verification included, so a second tap sends nothing. */
    private val sending = mutableSetOf<Pair<String, String>>()

    /** Returns true while an answer for [requestId] in [sessionId] is already in flight. */
    fun isSending(sessionId: String, requestId: String): Boolean = (sessionId to requestId) in sending

    /** Until when an answer given outside [answer] counts as given here, by what it answers. */
    private val givenHere = ConcurrentHashMap<String, Long>()

    /**
     * Runs [send], which answers what [key] names by its own call rather than through [answer], so
     * that a page which sees it go knows it was not handled elsewhere. A failed one does not count.
     */
    suspend fun <T> givenHere(key: String, send: suspend () -> Result<T>): Result<T> {
        givenHere[key] = Long.MAX_VALUE
        var sent = false
        try {
            return send().also { sent = it.isSuccess }
        } finally {
            if (sent) givenHere[key] = now() + GIVEN_HERE_MS else givenHere.remove(key)
        }
    }

    /** Whether what [key] names has just been answered through [givenHere]. */
    fun wasGivenHere(key: String): Boolean = givenHere[key]?.let { now() < it } == true

    /** Whether this device answered [request], now that it no longer waits. */
    fun answeredHere(sessionId: String, request: ThreadRequest): Boolean =
        of(sessionId).hides(request) ||
            wasGivenHere(request.answerKey) ||
            (request is ThreadRequest.BotDelivery && wasGivenHere(request.entry.requestId)) ||
            (request is ThreadRequest.BotChannelReply && wasGivenHere(request.entry.replyId))

    fun of(sessionId: String): SessionAnswers = _state.value[sessionId] ?: SessionAnswers()

    /**
     * Answers [request] in [sessionId] as its card's [decision] says. [onAnswered] runs once the
     * computer took the answer, with what the call returned, and [onFailed] with why it did not.
     * False when nothing went: the answer names nothing the request offers, or one is on its way.
     */
    fun answer(
        sessionId: String,
        request: ThreadRequest,
        decision: String,
        payload: Map<String, Any?> = emptyMap(),
        skipVerification: Boolean = false,
        fallbackOnRestricted: (suspend () -> Any?)? = null,
        onRestrictedFailure: (() -> Unit)? = null,
        onAccepted: () -> Unit = {},
        onFailed: (String) -> Unit = {},
        onSettled: () -> Unit = {},
        onAnswered: (Any?) -> Unit = {},
    ): Boolean {
        val call = answerCall(sessionId, request, decision, payload) ?: return false
        return send(
            sessionId = sessionId,
            requestId = request.answerKey,
            allows = answerAllows(request, decision, payload),
            call = call,
            skipVerification = skipVerification,
            fallbackOnRestricted = fallbackOnRestricted,
            onRestrictedFailure = onRestrictedFailure,
            onAccepted = onAccepted,
            onFailed = onFailed,
            onSettled = onSettled,
            onAnswered = onAnswered,
        )
    }

    /**
     * Answers [request] while tracking optimistic hide/error state under [trackingSessionId]:
     * sends the RPC to [targetClient]/[targetSessionId], and if the host rejects with `restricted`
     * (older host predating `#4795`), transparently retries via [fallbackClient]/[fallbackSessionId]
     * or triggers [onRestrictedFailure] so the caller can show a one-tap Bot chat fallback banner.
     */
    fun answerWithFallback(
        trackingSessionId: String,
        targetSessionId: String,
        targetClient: HostClient = client,
        request: ThreadRequest,
        decision: String,
        payload: Map<String, Any?> = emptyMap(),
        fallbackClient: HostClient? = null,
        fallbackSessionId: String? = null,
        skipVerification: Boolean = false,
        onRestrictedFailure: (() -> Unit)? = null,
        onAccepted: () -> Unit = {},
        onFailed: (String) -> Unit = {},
        onSettled: () -> Unit = {},
        onAnswered: (Any?) -> Unit = {},
    ): Boolean {
        val primaryCall = answerCall(targetSessionId, request, decision, payload) ?: return false
        val fallbackCall = if (fallbackClient != null && !fallbackSessionId.isNullOrBlank()) {
            answerCall(fallbackSessionId, request, decision, payload)?.let { fn ->
                suspend { fn(fallbackClient) }
            }
        } else {
            null
        }
        return send(
            sessionId = trackingSessionId,
            requestId = request.answerKey,
            allows = answerAllows(request, decision, payload),
            call = { primaryCall(targetClient) },
            skipVerification = skipVerification,
            fallbackOnRestricted = fallbackCall,
            onRestrictedFailure = onRestrictedFailure,
            onAccepted = onAccepted,
            onFailed = onFailed,
            onSettled = onSettled,
            onAnswered = onAnswered,
        )
    }

    /** Sends [call] as the answer to the request [requestId] names, its [answerKey]. [onGone] takes the place of [gone]. */
    fun send(
        sessionId: String,
        requestId: String,
        allows: Boolean,
        call: suspend (HostClient) -> Any?,
        skipVerification: Boolean = false,
        fallbackOnRestricted: (suspend () -> Any?)? = null,
        onRestrictedFailure: (() -> Unit)? = null,
        onAccepted: () -> Unit = {},
        onFailed: (String) -> Unit = {},
        onGone: () -> Unit = { gone(sessionId) },
        onSettled: () -> Unit = {},
        onAnswered: (Any?) -> Unit = {},
    ): Boolean {
        val key = sessionId to requestId
        if (!sending.add(key)) return false
        onAccepted()
        scope.launch {
            try {
                if (allows && !skipVerification && !mayAllow()) return@launch
                edit(sessionId) { it.copy(hidden = it.hidden + requestId, failures = it.failures - requestId) }
                val result = try {
                    call(client)
                } catch (e: CancellationException) {
                    edit(sessionId) { it.copy(hidden = it.hidden - requestId) }
                    throw e
                } catch (e: Throwable) {
                    // Answered first on another device, or ended: nothing waits for this answer any more.
                    if (e is HostRpcException && e.code == "not_found") {
                        onGone()
                        return@launch
                    }
                    if (e is HostRpcException && e.code == "restricted") {
                        if (fallbackOnRestricted != null) {
                            try {
                                val fallbackResult = fallbackOnRestricted()
                                answered(sessionId)
                                onAnswered(fallbackResult)
                                return@launch
                            } catch (fe: CancellationException) {
                                edit(sessionId) { it.copy(hidden = it.hidden - requestId) }
                                throw fe
                            } catch (fe: Throwable) {
                                if (fe is HostRpcException && fe.code == "not_found") {
                                    onGone()
                                    return@launch
                                }
                                onRestrictedFailure?.invoke()
                                val words = failureWords(fe, computerName())
                                edit(sessionId) { it.copy(hidden = it.hidden - requestId, failures = it.failures + (requestId to words)) }
                                onFailed(words)
                                return@launch
                            }
                        } else {
                            onRestrictedFailure?.invoke()
                        }
                    }
                    val words = failureWords(e, computerName())
                    edit(sessionId) { it.copy(hidden = it.hidden - requestId, failures = it.failures + (requestId to words)) }
                    onFailed(words)
                    return@launch
                }
                answered(sessionId)
                onAnswered(result)
            } finally {
                sending.remove(key)
                onSettled()
            }
        }
        return true
    }

    private fun edit(sessionId: String, change: (SessionAnswers) -> SessionAnswers) {
        val before = of(sessionId)
        val after = change(before)
        if (after == before) return
        _state.update { all ->
            if (after.hidden.isEmpty() && after.failures.isEmpty()) all - sessionId else all + (sessionId to after)
        }
        changed(sessionId, after)
    }
}

/** What tells one ask apart: a permission's own request id, which a new ask on the same tool call does not share. */
val ThreadRequest.answerKey: String
    get() = when (this) {
        is ThreadRequest.Permission -> permission.requestId
        is ThreadRequest.Questions -> permission.requestId
        is ThreadRequest.PlanApproval -> permission.requestId
        is ThreadRequest.Elicitation -> permission.requestId
        is ThreadRequest.BotWorkRequest -> entry.permission?.requestId ?: id
        // 同一 ssh_exec 条目会先后经历 exec 审批与 rollout 试跑确认，必须使用不同键防止第二阶段被误隐藏
        is ThreadRequest.SshExec -> "${entry.id}:exec"
        is ThreadRequest.SshRollout -> "${entry.id}:rollout"
        is ThreadRequest.FileAccess -> "file_access:${entry.id}"
        else -> id
    }

/** The requests among [entries] that still wait for an answer, oldest first. */
internal fun waitingRequests(
    entries: List<ThreadEntry>,
    botRequests: List<sh.kettu.kit.model.BotRequest> = emptyList(),
): List<ThreadRequest> {
    if (botRequests.isEmpty()) return entries.mapNotNull { it.toPendingRequest() }
    val liveById = botRequests.associateBy { it.id }
    return entries.mapNotNull { entry ->
        entry.toPendingRequest { requestId -> liveById[requestId]?.delivery }
    }
}

/** The answer a request's card gives, as the call that sends it; null when it names nothing the request offers. */
internal fun answerCall(
    sessionId: String,
    request: ThreadRequest,
    decision: String,
    payload: Map<String, Any?>,
): (suspend (HostClient) -> Any?)? = when (request) {
    is ThreadRequest.Permission -> permissionCall(sessionId, request.permission, decision, payload)
    is ThreadRequest.PlanApproval -> permissionCall(sessionId, request.permission, decision, payload)
    is ThreadRequest.Questions -> {
        val answers = (payload["answers"] as? List<*>)?.filterIsInstance<QuestionAnswer>() ?: emptyList()
        val requestId = request.permission.requestId
        ({ client -> client.respondToQuestions(sessionId, requestId, answers) })
    }
    is ThreadRequest.Elicitation -> {
        @Suppress("UNCHECKED_CAST")
        val values = payload["values"] as? Map<String, FormValue>
        val requestId = request.permission.requestId
        if (values != null) {
            ({ client -> client.respondWithValues(sessionId, requestId, values) })
        } else {
            permissionOptionId(request.permission.options, decision, payload)?.let { optionId ->
                { client -> client.respondToPermission(sessionId, requestId, optionId) }
            }
        }
    }
    is ThreadRequest.DeviceAccess -> {
        val choice = deviceAccessChoice(decision)
        ({ client -> client.answerDeviceAccess(sessionId, request.entry.id, choice) })
    }
    is ThreadRequest.ProjectMcp -> {
        val choice = projectMcpChoice(decision)
        ({ client -> client.answerProjectMcp(sessionId, request.entry.id, choice) })
    }
    is ThreadRequest.McpChange -> {
        val mcpDecision = mcpChangeDecision(decision)
        ({ client -> client.answerMcpChange(sessionId, request.entry.id, mcpDecision) })
    }
    is ThreadRequest.HostAccess -> when (request.entry.subject) {
        is HostRequestEntry.Subject.Site -> {
            val choice = siteChoice(decision)
            ({ client -> client.answerBrowserOrigin(sessionId, request.entry.id, choice) })
        }
        is HostRequestEntry.Subject.App -> {
            val choice = appChoice(decision)
            ({ client -> client.answerComputerApp(sessionId, request.entry.id, choice) })
        }
        HostRequestEntry.Subject.ComputerSetup -> ({ client -> client.declineComputerSetup(sessionId, request.entry.id) })
    }
    is ThreadRequest.MemoryProposal -> {
        val remember = decision == "remember" || decision == "allow"
        ({ client -> client.answerMemory(sessionId, request.entry.id, remember) })
    }
    is ThreadRequest.ControlStep -> {
        val outcome = if (decision == "done") ControlAskEntry.Answer.DONE else ControlAskEntry.Answer.SKIPPED
        ({ client -> client.answerControlAsk(sessionId, request.entry.id, outcome) })
    }
    is ThreadRequest.ProjectHooks -> {
        val choice = projectHooksChoice(decision)
        ({ client -> client.answerProjectHooks(sessionId, request.entry.id, choice) })
    }
    is ThreadRequest.ProblemReport -> {
        val outcome = when (decision) {
            // 未获得服务端返回的报告编号时，绝不按已发送回填
            "sent" -> (payload["reportId"] as? String)?.takeIf { it.isNotBlank() }?.let { ProblemReportEntry.Outcome.Sent(it) }
            "saved" -> ProblemReportEntry.Outcome.Saved
            else -> ProblemReportEntry.Outcome.Skipped
        }
        outcome?.let { answered ->
            { client -> client.answerReport(sessionId, request.entry.id, answered) }
        }
    }
    is ThreadRequest.MarketPublish -> {
        val publishDecision = if (decision == "confirm" || decision == "publish") {
            MarketPublishEntry.Decision.CONFIRM
        } else {
            MarketPublishEntry.Decision.LATER
        }
        val visibility = payload["visibility"] as? MarketPublishEntry.Visibility
        val notes = payload["notes"] as? String
        val handle = payload["handle"] as? String
        ({ client ->
            client.answerPublish(
                sessionId = sessionId,
                entryId = request.entry.id,
                decision = publishDecision,
                visibility = visibility,
                notes = notes,
                handle = handle,
            )
        })
    }
    is ThreadRequest.SettingsChange -> {
        val settings = settingsDecision(decision)
        ({ client -> client.answerSettingsChange(sessionId, request.entry.id, settings) })
    }
    is ThreadRequest.SurfaceAccess -> {
        val choice = surfaceChoice(decision)
        ({ client -> client.answerSurfaceAccess(sessionId, request.entry.id, choice) })
    }
    is ThreadRequest.WorkflowProposal -> {
        val reply = WorkflowSuggestion.Reply.entries.firstOrNull { it.rawValue == decision }
            ?: WorkflowSuggestion.Reply.DECLINE
        val agentId = payload["agentId"] as? String
        ({ client -> client.answerWorkflowSuggestion(id = request.suggestion.id, reply = reply, agentId = agentId) })
    }
    is ThreadRequest.BotChange -> {
        val botDecision = if (decision == "confirm" || decision == "allow") {
            BotChangeEntry.Decision.CONFIRM
        } else {
            BotChangeEntry.Decision.DECLINE
        }
        val keepSessions = payload["keepSessions"] as? Boolean
        val createdBotId = payload["createdBotId"] as? String
        ({ client -> client.answerBotChange(sessionId, request.entry.id, botDecision, keepSessions, createdBotId) })
    }
    is ThreadRequest.BotTargetAccess -> {
        val targetDecision = BotTargetAccessDecision.fromRaw(decision) ?: BotTargetAccessDecision.DECLINE
        val projectMode = payload["projectMode"] as? BotHostProjectMode
        val projectPaths = (payload["projectPaths"] as? List<*>)?.filterIsInstance<String>()
        val level = payload["level"] as? BotGrantLevel
        val registerProject = payload["registerProject"] as? Boolean
        ({ client ->
            client.answerBotTargetAccess(
                sessionId = sessionId,
                entryId = request.entry.id,
                decision = targetDecision,
                projectMode = projectMode,
                projectPaths = projectPaths,
                level = level,
                registerProject = registerProject,
            )
        })
    }
    is ThreadRequest.BotSshAccess -> {
        val sshDecision = BotSshAccessDecision.fromRaw(decision) ?: BotSshAccessDecision.DECLINE
        val level = payload["level"] as? BotSshGrantLevel
        ({ client ->
            client.answerBotSshAccess(
                sessionId = sessionId,
                entryId = request.entry.id,
                decision = sshDecision,
                level = level,
            )
        })
    }
    is ThreadRequest.BotChannelReply -> {
        val send = decision == "send" || decision == "allow"
        val text = payload["text"] as? String
        ({ client -> client.answerBotChannelReply(request.entry.botId, request.entry.replyId, send, text) })
    }
    is ThreadRequest.BotWorkRequest -> {
        val permission = request.entry.permission
        if (permission != null && sessionId.isNotBlank()) {
            // 主机协议要求升级的工作会话权限必须提交至 Bot 主对话 sessionId，由主对话所属主机转发（含跨机）
            when {
                !permission.questions.isNullOrEmpty() -> {
                    val answers = (payload["answers"] as? List<*>)?.filterIsInstance<QuestionAnswer>() ?: emptyList()
                    ({ client -> client.respondToQuestions(sessionId, permission.requestId, answers) })
                }
                permission.elicitation != null -> {
                    @Suppress("UNCHECKED_CAST")
                    val values = payload["values"] as? Map<String, FormValue>
                    if (values != null) {
                        ({ client -> client.respondWithValues(sessionId, permission.requestId, values) })
                    } else {
                        permissionCall(sessionId, permission, decision, payload)
                    }
                }
                else -> permissionCall(sessionId, permission, decision, payload)
            }
        } else {
            null
        }
    }
    is ThreadRequest.BotDelivery -> {
        val action = BotDeliveryAction.fromRaw(decision)
        action?.let { chosen ->
            { client -> client.botDeliveryAction(request.entry.requestId, chosen) }
        }
    }
    is ThreadRequest.RoutineChange -> {
        val routineDecision = routineChangeDecision(decision)
        ({ client -> client.answerRoutineChange(sessionId, request.entry.id, routineDecision) })
    }
    is ThreadRequest.GenUi -> {
        if (decision == "dismiss") {
            ({ client -> client.genUiDismiss(sessionId, request.entry.id) })
        } else {
            null
        }
    }
    is ThreadRequest.SshAccess -> {
        val sshDecision = SshAccessDecision.fromRaw(decision) ?: SshAccessDecision.DENY
        val duration = (payload["durationMinutes"] as? Number)?.toInt()
        ({ client ->
            client.answerSshAccess(
                sessionId = sessionId,
                entryId = request.entry.id,
                decision = sshDecision,
                durationMinutes = if (sshDecision != SshAccessDecision.DENY) duration else null,
            )
        })
    }
    is ThreadRequest.SshExec -> {
        val execDecision = SshExecDecision.fromRaw(decision) ?: SshExecDecision.DENY
        val canary = payload["canary"] as? Boolean
        val canaryAlias = payload["canaryAlias"] as? String
        ({ client ->
            client.answerSshExec(
                sessionId = sessionId,
                entryId = request.entry.id,
                decision = execDecision,
                canary = if (execDecision == SshExecDecision.RUN) canary else null,
                canaryAlias = if (execDecision == SshExecDecision.RUN) canaryAlias else null,
            )
        })
    }
    is ThreadRequest.SshRollout -> {
        val rolloutDecision = SshRolloutDecision.fromRaw(decision) ?: SshRolloutDecision.STOP
        ({ client ->
            client.answerSshRollout(
                sessionId = sessionId,
                entryId = request.entry.id,
                decision = rolloutDecision,
            )
        })
    }
    is ThreadRequest.Decision -> {
        val kind = DecisionAnswerKind.fromRaw(decision)
        val optionId = (payload["optionId"] as? String)?.takeIf { it.isNotBlank() }
        val note = (payload["note"] as? String)?.trim()?.takeIf { it.isNotEmpty() }
        if (kind == DecisionAnswerKind.PICK && optionId == null) {
            null
        } else if (kind == DecisionAnswerKind.REVISE && note == null) {
            null
        } else {
            ({ client ->
                client.answerDecision(
                    sessionId = sessionId,
                    entryId = request.entry.id,
                    kind = kind,
                    optionId = optionId,
                    note = note,
                )
            })
        }
    }
    is ThreadRequest.FileAccess -> {
        ({ client -> client.declineFileAccess(sessionId, request.entry.id) })
    }
}

private fun permissionCall(
    sessionId: String,
    permission: PendingPermission,
    decision: String,
    payload: Map<String, Any?>,
): (suspend (HostClient) -> Any?)? {
    val optionId = permissionOptionId(permission.options, decision, payload) ?: return null
    val note = payload["note"] as? String
    return { client -> client.respondToPermission(sessionId, permission.requestId, optionId, note) }
}

/**
 * What went wrong with a request to [computer], as the page that asked says it: what happened and
 * what to do next for the failures this device meets on its own, the computer's own words for its
 * refusals.
 */
internal fun failureWords(
    error: Throwable,
    computer: String,
    appName: String = KettuStrings.t("Kettu"),
): String {
    if (error is SerializationException) {
        return KettuStrings.tf("%@ sent an answer this phone can't read. Updating %@ on both may fix it.", computer, appName)
    }
    if (error !is HostRpcException) return KettuStrings.t("Something went wrong on this phone. Try again.")
    return when {
        error.code == "offline" -> KettuStrings.tf("%@ isn't connected. Try again once it's back.", computer)
        error.code == "host_restarted" -> KettuStrings.tf("The connection to %@ dropped. Try again once it's back.", computer)
        error.code == "unknown_method" || error.code == "method_not_found" ->
            KettuStrings.tf("%@ can't do this yet. Update %@ on it, then try again.", computer, appName)
        error.code == "busy" && (error.message.isBlank() || error.message.equals("busy", ignoreCase = true)) ->
            KettuStrings.tf("%@ is busy with this right now. Try again in a moment.", computer)
        error.code == "restricted" && error.isOfficialRelayRestricted ->
            KettuStrings.t("Remote Desktop is not available over the Community Sponsored Pool or main relay. Connect on the same network, via VPN, peer-to-peer, Official Relay, or a self-hosted relay.")
        error.message.isNotBlank() -> error.message
        else -> KettuStrings.t("Something went wrong on this phone. Try again.")
    }
}

/**
 * Whether an answer lets the agent do something, which waits for verification when the user asked
 * for it. Denying, skipping and answering questions never wait.
 */
internal fun answerAllows(request: ThreadRequest, decision: String, payload: Map<String, Any?>): Boolean =
    when (request) {
        is ThreadRequest.Permission ->
            optionAllows(request.permission.options, permissionOptionId(request.permission.options, decision, payload))
        is ThreadRequest.PlanApproval ->
            optionAllows(request.permission.options, permissionOptionId(request.permission.options, decision, payload))
        is ThreadRequest.Elicitation ->
            payload["values"] != null ||
                optionAllows(request.permission.options, permissionOptionId(request.permission.options, decision, payload))
        is ThreadRequest.DeviceAccess -> deviceAccessChoice(decision) != DeviceAccessEntry.Choice.DENY
        is ThreadRequest.ProjectMcp -> projectMcpChoice(decision) != ProjectMcpEntry.Choice.SKIP
        is ThreadRequest.McpChange -> mcpChangeDecision(decision) == McpChangeEntry.Decision.CONFIRM
        is ThreadRequest.ProjectHooks -> projectHooksChoice(decision) != ProjectHooksEntry.Choice.SKIP
        is ThreadRequest.HostAccess -> when (request.entry.subject) {
            is HostRequestEntry.Subject.Site -> siteChoice(decision) != HostRequestEntry.SiteChoice.DENY
            is HostRequestEntry.Subject.App -> appChoice(decision) != HostRequestEntry.AppChoice.DENY
            HostRequestEntry.Subject.ComputerSetup -> false
        }
        is ThreadRequest.SettingsChange -> settingsDecision(decision) == SettingsChangeEntry.Decision.CHANGE
        is ThreadRequest.SurfaceAccess -> surfaceChoice(decision) == SurfaceAccessEntry.Choice.ALLOW
        is ThreadRequest.BotChange -> decision == "confirm" || decision == "allow"
        is ThreadRequest.BotTargetAccess -> decision == "allow_once" || decision == "allow_permanent"
        is ThreadRequest.BotSshAccess -> decision == "allow_once" || decision == "allow_permanent"
        is ThreadRequest.BotChannelReply -> decision == "send" || decision == "allow"
        is ThreadRequest.BotWorkRequest -> request.entry.permission?.let { perm ->
            when {
                !perm.questions.isNullOrEmpty() -> false
                perm.elicitation != null -> payload["values"] != null ||
                    optionAllows(perm.options, permissionOptionId(perm.options, decision, payload))
                else -> optionAllows(perm.options, permissionOptionId(perm.options, decision, payload))
            }
        } == true
        is ThreadRequest.RoutineChange -> routineChangeDecision(decision) == RoutineChangeEntry.Decision.CONFIRM
        is ThreadRequest.SshAccess -> decision == "allow" || decision == "allow_readonly"
        is ThreadRequest.SshExec -> decision == "run"
        is ThreadRequest.SshRollout -> decision == "continue"
        is ThreadRequest.BotDelivery,
        is ThreadRequest.Questions,
        is ThreadRequest.MemoryProposal,
        is ThreadRequest.ControlStep,
        is ThreadRequest.ProblemReport,
        is ThreadRequest.MarketPublish,
        is ThreadRequest.WorkflowProposal,
        is ThreadRequest.GenUi,
        is ThreadRequest.Decision,
        is ThreadRequest.FileAccess,
        -> false
    }

/** The option a permission answer picks: the one the card names, else the first of the decision's kind. */
internal fun permissionOptionId(
    options: List<PendingPermission.Option>,
    decision: String,
    payload: Map<String, Any?> = emptyMap(),
): String? = payload["optionId"] as? String ?: when (decision) {
    "allow_once" -> options.firstOrNull { it.kind == PermissionKind.ALLOW_ONCE }?.id
        ?: options.firstOrNull { it.kind.allows }?.id
    "allow_always" -> options.firstOrNull { it.kind == PermissionKind.ALLOW_ALWAYS }?.id
        ?: options.firstOrNull { it.kind.allows }?.id
    "reject_always" -> options.firstOrNull { it.kind == PermissionKind.REJECT_ALWAYS }?.id
        ?: options.firstOrNull { !it.kind.allows }?.id
    else -> options.firstOrNull { it.kind == PermissionKind.REJECT_ONCE }?.id
        ?: options.firstOrNull { !it.kind.allows }?.id
}

/** An option the request does not list counts as allowing, so it never goes unverified. */
internal fun optionAllows(options: List<PendingPermission.Option>, optionId: String?): Boolean =
    optionId != null && (options.firstOrNull { it.id == optionId }?.kind?.allows ?: true)

internal fun deviceAccessChoice(decision: String): DeviceAccessEntry.Choice = when (decision) {
    "session" -> DeviceAccessEntry.Choice.SESSION
    "always" -> DeviceAccessEntry.Choice.ALWAYS
    else -> DeviceAccessEntry.Choice.DENY
}

internal fun projectMcpChoice(decision: String): ProjectMcpEntry.Choice = when (decision) {
    "use" -> ProjectMcpEntry.Choice.USE
    "all" -> ProjectMcpEntry.Choice.ALL
    else -> ProjectMcpEntry.Choice.SKIP
}

internal fun projectHooksChoice(decision: String): ProjectHooksEntry.Choice = when (decision) {
    "use" -> ProjectHooksEntry.Choice.USE
    "all" -> ProjectHooksEntry.Choice.ALL
    else -> ProjectHooksEntry.Choice.SKIP
}

internal fun siteChoice(decision: String): HostRequestEntry.SiteChoice = when (decision) {
    "session" -> HostRequestEntry.SiteChoice.SESSION
    "project" -> HostRequestEntry.SiteChoice.PROJECT
    else -> HostRequestEntry.SiteChoice.DENY
}

internal fun appChoice(decision: String): HostRequestEntry.AppChoice = when (decision) {
    "session" -> HostRequestEntry.AppChoice.SESSION
    "always" -> HostRequestEntry.AppChoice.ALWAYS
    else -> HostRequestEntry.AppChoice.DENY
}

internal fun settingsDecision(decision: String): SettingsChangeEntry.Decision =
    if (decision == "change" || decision == "allow") SettingsChangeEntry.Decision.CHANGE else SettingsChangeEntry.Decision.KEEP

internal fun surfaceChoice(decision: String): SurfaceAccessEntry.Choice =
    if (decision == "allow") SurfaceAccessEntry.Choice.ALLOW else SurfaceAccessEntry.Choice.DENY

internal fun routineChangeDecision(decision: String): RoutineChangeEntry.Decision =
    if (decision == "confirm" || decision == "allow") {
        RoutineChangeEntry.Decision.CONFIRM
    } else {
        RoutineChangeEntry.Decision.DECLINE
    }

/**
 * Builds the exact decision and payload a permission card's Allow once or Deny button sends.
 */
internal fun batchPermissionAnswerSpec(
    permission: PendingPermission,
    allow: Boolean,
): Pair<String, Map<String, Any?>> {
    val options = permission.options
    if (allow) {
        val opt = options.firstOrNull { it.kind == PermissionKind.ALLOW_ONCE }
            ?: options.firstOrNull { it.kind.allows }
        val decision = opt?.kind?.rawValue ?: "allow_once"
        val payload = if (opt != null) mapOf<String, Any?>("optionId" to opt.id) else emptyMap()
        return decision to payload
    }
    val opt = options.firstOrNull { it.kind == PermissionKind.REJECT_ONCE }
        ?: options.firstOrNull { !it.kind.allows }
    val decision = opt?.kind?.rawValue ?: "reject_once"
    val payload = if (opt != null) mapOf<String, Any?>("optionId" to opt.id) else emptyMap()
    return decision to payload
}

/** One selected safe permission targeted by an Overview Inbox batch action. */
internal data class BatchPermissionTarget(
    val entryId: String,
    val sessionId: String,
    val request: ThreadRequest.Permission,
    val answerer: RequestAnswerer,
    val onAnswered: () -> Unit = {},
)

/** Outcome of dispatching a batch Allow once / Deny across selected permissions. */
internal data class BatchPermissionDispatch(
    val verified: Boolean,
    val dispatchedIds: List<String>,
    val failedIds: Map<String, String> = emptyMap(),
)

/**
 * Dispatches Allow once or Deny for every target in [targets] and awaits settlement.
 * When [allow] is true, [verifyBatchAllow] runs once before any request is sent and covers the
 * entire batch; denying never prompts. Each target uses its own host's [RequestAnswerer] so
 * failures stay in the list with their per-request error message.
 */
internal suspend fun executeBatchPermissionAnswers(
    targets: List<BatchPermissionTarget>,
    allow: Boolean,
    verifyBatchAllow: suspend () -> Boolean,
    onItemFailed: (entryId: String, reason: String) -> Unit = { _, _ -> },
): BatchPermissionDispatch {
    if (targets.isEmpty()) return BatchPermissionDispatch(verified = true, dispatchedIds = emptyList())
    if (allow && !verifyBatchAllow()) {
        return BatchPermissionDispatch(verified = false, dispatchedIds = emptyList())
    }
    val dispatched = mutableListOf<String>()
    val failed = java.util.concurrent.ConcurrentHashMap<String, String>()
    val pending = mutableListOf<CompletableDeferred<Unit>>()
    for (target in targets) {
        val (decision, payload) = batchPermissionAnswerSpec(target.request.permission, allow = allow)
        val done = CompletableDeferred<Unit>()
        val started = target.answerer.answer(
            sessionId = target.sessionId,
            request = target.request,
            decision = decision,
            payload = payload,
            skipVerification = allow,
            onFailed = { reason ->
                failed[target.entryId] = reason
                onItemFailed(target.entryId, reason)
            },
            onAnswered = { target.onAnswered() },
            onSettled = { done.complete(Unit) },
        )
        if (started) {
            dispatched += target.entryId
            pending += done
        }
    }
    pending.awaitAll()
    return BatchPermissionDispatch(
        verified = true,
        dispatchedIds = dispatched,
        failedIds = failed.toMap(),
    )
}

internal fun mcpChangeDecision(decision: String): McpChangeEntry.Decision =
    if (decision == "confirm" || decision == "allow") {
        McpChangeEntry.Decision.CONFIRM
    } else {
        McpChangeEntry.Decision.DECLINE
    }
