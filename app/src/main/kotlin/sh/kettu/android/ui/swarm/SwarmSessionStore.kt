package cn.sparkon.tutti.ui.swarm

import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AskTarget
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionAnswers
import cn.sparkon.tutti.app.answerKey
import cn.sparkon.tutti.ui.bots.botWorkPermission
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.requests.buildPermissionRequestPresentation
import sh.kettu.kit.client.sessionSwarmState
import sh.kettu.kit.core.HostEvent
import sh.kettu.kit.model.PermissionKind
import sh.kettu.kit.model.PendingPermission
import sh.kettu.kit.model.SessionAttention
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.SwarmActivityCount
import sh.kettu.kit.model.SwarmBadgeSummary
import sh.kettu.kit.model.SwarmPendingApproval
import sh.kettu.kit.model.SwarmSnapshot
import sh.kettu.kit.model.ThreadRequest
import sh.kettu.kit.model.countSwarmActivity
import sh.kettu.kit.model.resolveSwarmMemberSessionId
import java.util.Locale
import java.util.UUID
import java.util.concurrent.atomic.AtomicLong
import cn.sparkon.tutti.ui.requests.AllowStep
import cn.sparkon.tutti.ui.requests.allowStep

/** One-shot request from the thread-end approval row to pop open a specific waiting approval block. */
data class SwarmApprovalOpenRequest(
    val swarmId: String,
    val sessionId: String,
    val entryId: String? = null,
    val nonce: Long,
)

/**
 * Process-scoped Swarm UI coordinator shared across the session header, thread approval row,
 * Swarm lanes/board panel, and session list member rows.
 */
@Stable
object SwarmUiCoordinator {
    private val openNonce = AtomicLong(0L)

    /** Shared "who am I looking at" focused member id per Swarm (`null` = Everyone). */
    val focusBySwarm = mutableStateMapOf<String, String?>()

    /** One-shot approval popover open request emitted by the thread's `Open` button. */
    var approvalOpenRequest by mutableStateOf<SwarmApprovalOpenRequest?>(null)
        private set

    /** Live loaded snapshots keyed by `"$hostId/$coordinatorSessionId"` for session-list parity. */
    val snapshotCache = mutableStateMapOf<String, SwarmSnapshot>()

    fun focusOf(swarmId: String): String? = focusBySwarm[swarmId]

    fun setFocus(swarmId: String, memberId: String?) {
        if (focusBySwarm[swarmId] != memberId) {
            focusBySwarm[swarmId] = memberId
        }
    }

    fun requestApprovalOpen(swarmId: String, sessionId: String, entryId: String? = null) {
        approvalOpenRequest = SwarmApprovalOpenRequest(
            swarmId = swarmId,
            sessionId = sessionId,
            entryId = entryId,
            nonce = openNonce.incrementAndGet(),
        )
    }

    fun clearApprovalOpen(nonce: Long) {
        if (approvalOpenRequest?.nonce == nonce) {
            approvalOpenRequest = null
        }
    }

    fun cacheKey(hostId: String, coordinatorSessionId: String): String = "$hostId/$coordinatorSessionId"

    fun cachedSnapshot(hostId: String, coordinatorSessionId: String): SwarmSnapshot? =
        snapshotCache[cacheKey(hostId, coordinatorSessionId)]

    fun putSnapshot(hostId: String, coordinatorSessionId: String, snapshot: SwarmSnapshot) {
        snapshotCache[cacheKey(hostId, coordinatorSessionId)] = snapshot
    }

    fun removeSnapshot(hostId: String, coordinatorSessionId: String) {
        snapshotCache.remove(cacheKey(hostId, coordinatorSessionId))
    }
}

/** Resolved live Swarm state, pending approvals, and activity counts for a session. */
@Stable
data class SwarmContextState(
    val sessionId: String,
    val coordinatorSessionId: String?,
    val snapshot: SwarmSnapshot?,
    val badge: SwarmBadgeSummary?,
    val hasSwarm: Boolean,
    val loading: Boolean,
    val approvals: List<SwarmPendingApproval>,
    val memberTurnStartedAt: Map<String, Long>,
    /** How far this phone's clock is ahead of the computer's, whose times the lanes hold. */
    val clockOffsetMs: Long,
) {
    val swarmId: String
        get() = snapshot?.id?.takeIf { it.isNotBlank() } ?: coordinatorSessionId ?: sessionId

    val activity: SwarmActivityCount
        get() = countSwarmActivity(snapshot, approvals, badge)
}

private data class SwarmMemberSessionBinding(
    val memberName: String,
    val sessionId: String,
    val summary: SessionSummary,
)

private fun resolveSwarmCoordinatorId(
    sessionId: String,
    sessionsById: Map<String, SessionSummary>,
    directSwarm: SwarmSnapshot?,
    directCoordId: String?,
    sessionParentId: String?,
): String? {
    if (directSwarm != null || sessionsById[sessionId]?.swarm != null) return sessionId
    if (!directCoordId.isNullOrBlank()) return directCoordId

    val visited = HashSet<String>().apply { add(sessionId) }
    var cursor = sessionsById[sessionId]?.parentId ?: sessionParentId
    repeat(12) {
        val next = cursor ?: return null
        if (!visited.add(next)) return null
        val ancestor = sessionsById[next]
        if (ancestor?.swarm != null) return next
        cursor = ancestor?.parentId
    }
    return null
}

private fun pickAllowOption(options: List<PendingPermission.Option>): PendingPermission.Option? =
    options.firstOrNull { it.kind == PermissionKind.ALLOW_ONCE }
        ?: options.firstOrNull { it.kind == PermissionKind.ALLOW_ALWAYS }

private fun pickRejectOption(options: List<PendingPermission.Option>): PendingPermission.Option? =
    options.firstOrNull { it.kind == PermissionKind.REJECT_ONCE }
        ?: options.firstOrNull { it.kind == PermissionKind.REJECT_ALWAYS }

/** A member's permission request, titled by what it would do. */
internal fun permissionApproval(
    request: ThreadRequest.Permission,
    entryId: String,
    memberName: String,
    sessionId: String,
    requestedAt: Long,
): SwarmPendingApproval = SwarmPendingApproval(
    memberName = memberName,
    sessionId = sessionId,
    entryId = entryId,
    requestId = request.permission.requestId,
    title = buildPermissionRequestPresentation(request).headline,
    requestedAt = requestedAt,
    // With no text to decide on, the dialog opens the member's session instead.
    approveOptionId = pickAllowOption(request.permission.options)?.id?.takeIf {
        allowStep(buildPermissionRequestPresentation(request), inOwnSession = false) == AllowStep.ANSWER
    },
    rejectOptionId = pickRejectOption(request.permission.options)?.id,
    permission = request,
)

private fun extractSwarmApproval(
    request: ThreadRequest,
    binding: SwarmMemberSessionBinding,
    askedAtMs: Long?,
    fallbackTitle: String,
): SwarmPendingApproval {
    val requestedAt = askedAtMs
        ?: binding.summary.updatedAt.takeIf { it.isFinite() && it > 0.0 }?.toLong()
        ?: System.currentTimeMillis()
    return when (request) {
        is ThreadRequest.Permission ->
            permissionApproval(request, request.id, binding.memberName, binding.sessionId, requestedAt)
        is ThreadRequest.BotWorkRequest -> {
            val permission = botWorkPermission(request.entry)
            if (permission != null) {
                permissionApproval(permission, request.id, binding.memberName, binding.sessionId, requestedAt)
            } else {
                SwarmPendingApproval(
                    memberName = binding.memberName,
                    sessionId = binding.sessionId,
                    entryId = request.id,
                    requestId = request.entry.permission?.requestId,
                    title = request.entry.toolTitle.trim().ifEmpty { fallbackTitle },
                    ask = request.entry.reason?.trim()?.takeIf { it.isNotEmpty() },
                    requestedAt = requestedAt,
                )
            }
        }
        is ThreadRequest.PlanApproval -> SwarmPendingApproval(
            memberName = binding.memberName,
            sessionId = binding.sessionId,
            entryId = request.id,
            requestId = request.permission.requestId,
            title = request.tool.title.trim().ifEmpty { fallbackTitle },
            requestedAt = requestedAt,
        )
        is ThreadRequest.Questions -> SwarmPendingApproval(
            memberName = binding.memberName,
            sessionId = binding.sessionId,
            entryId = request.id,
            requestId = request.permission.requestId,
            title = request.questions.firstOrNull()?.header?.trim()?.takeIf { it.isNotEmpty() }
                ?: request.tool.title.trim().ifEmpty { fallbackTitle },
            ask = request.questions.firstOrNull()?.question?.trim()?.takeIf { it.isNotEmpty() },
            requestedAt = requestedAt,
        )
        else -> SwarmPendingApproval(
            memberName = binding.memberName,
            sessionId = binding.sessionId,
            entryId = request.id,
            requestId = null,
            title = fallbackTitle,
            requestedAt = requestedAt,
        )
    }
}

/** Snapshot state owned by [SwarmSessionObserver] for a single `(host, sessionId)` view. */
internal data class SwarmObserverState(
    val fetchedSnapshot: SwarmSnapshot? = null,
    val fetchedCoordinatorId: String? = null,
    val loading: Boolean = true,
    val cleared: Boolean = false,
)

/**
 * Lifecycle-managed live Swarm observer for a single `(host, sessionId)` view.
 *
 * - Maintains a reference-counted `sessions.watch` claim on the resolved coordinator session via
 *   [HostModel.sessionWatches] and releases it when the coordinator changes or [stop] is called.
 * - Parses desktop `session.patches` batches (and legacy swarm events) in real time and mirrors
 *   snapshot updates and clears into [SwarmUiCoordinator.snapshotCache].
 * - Reloads snapshots on fresh host reconnects (`connectionEpoch`), `resync` (`resyncEpoch`), and
 *   offline-to-online recovery after a failed fetch, awaiting any pending coordinator watch first
 *   so live patches arriving right after the snapshot are never missed.
 */
internal class SwarmSessionObserver(
    private val host: HostModel,
    private val sessionId: String,
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob(host.scopeJob) + host.dispatcher),
    private val ownsScope: Boolean = true,
) {
    private val watchToken = UUID.randomUUID()
    private val _state = MutableStateFlow(SwarmObserverState())
    val state: StateFlow<SwarmObserverState> = _state.asStateFlow()

    private var started = false
    private var stopped = false
    private var externalCoordinatorId: String? = null
    private var discoveredCoordinatorId: String? = null
    private var watchedCoordinatorId: String? = null
    private var liveThreadSwarm: SwarmSnapshot? = null
    private var lastFetchFailed = false
    private var liveEventVersion = 0L
    private var fetchGeneration = 0L
    private var fetchJob: Job? = null
    private var eventsJob: Job? = null
    private var hostStateJob: Job? = null

    /** Current coordinator session ID being watched on [HostModel.sessionWatches], if any. */
    val activeWatchedCoordinatorId: String?
        get() = watchedCoordinatorId

    fun start(
        coordinatorSessionId: String? = null,
        liveThreadSwarm: SwarmSnapshot? = null,
    ) {
        if (started || stopped) return
        started = true
        externalCoordinatorId = coordinatorSessionId?.takeIf { it.isNotBlank() }
        this.liveThreadSwarm = liveThreadSwarm
        syncWatchTarget()

        eventsJob = scope.launch {
            host.channel.events.collect { raw ->
                handleRawEvent(raw)
            }
        }

        var lastConnectionEpoch = host.state.value.connectionEpoch
        var lastResyncEpoch = host.state.value.resyncEpoch
        var wasOnline = host.state.value.linkVisual == HostLinkVisual.Online
        hostStateJob = scope.launch {
            host.state.collect { ui ->
                val isOnline = ui.linkVisual == HostLinkVisual.Online
                val reconnected = ui.connectionEpoch != lastConnectionEpoch
                val resynced = ui.resyncEpoch != lastResyncEpoch
                val cameOnline = isOnline && !wasOnline
                lastConnectionEpoch = ui.connectionEpoch
                lastResyncEpoch = ui.resyncEpoch
                wasOnline = isOnline

                if (!isOnline) return@collect
                if (this@SwarmSessionObserver.liveThreadSwarm == null &&
                    (reconnected || resynced || (cameOnline && lastFetchFailed))
                ) {
                    scheduleRefresh(showLoading = _state.value.fetchedSnapshot == null)
                }
            }
        }

        if (liveThreadSwarm != null) {
            applyLiveThreadSwarm(liveThreadSwarm)
        } else {
            scheduleRefresh(showLoading = _state.value.fetchedSnapshot == null)
        }
    }

    fun updateContext(
        coordinatorSessionId: String?,
        liveThreadSwarm: SwarmSnapshot?,
    ) {
        if (stopped) return
        val normalizedExternal = coordinatorSessionId?.takeIf { it.isNotBlank() }
        val prevTarget = effectiveWatchTarget()
        val prevLive = this.liveThreadSwarm
        externalCoordinatorId = normalizedExternal
        this.liveThreadSwarm = liveThreadSwarm
        val nextTarget = effectiveWatchTarget()
        val targetChanged = nextTarget != prevTarget

        if (started) {
            syncWatchTarget()
        }

        if (liveThreadSwarm != null) {
            fetchGeneration += 1L
            fetchJob?.cancel()
            fetchJob = null
            if (liveThreadSwarm != prevLive || targetChanged) {
                applyLiveThreadSwarm(liveThreadSwarm)
            }
        } else if (started) {
            if (prevLive != null || (targetChanged && nextTarget != null)) {
                scheduleRefresh(showLoading = _state.value.fetchedSnapshot == null)
            }
        }
    }

    fun stop() {
        if (stopped) return
        stopped = true
        fetchGeneration += 1L
        fetchJob?.cancel()
        fetchJob = null
        eventsJob?.cancel()
        eventsJob = null
        hostStateJob?.cancel()
        hostStateJob = null
        val prevWatched = watchedCoordinatorId
        watchedCoordinatorId = null
        if (prevWatched != null) {
            host.sessionWatches.release(watchToken, prevWatched)
        }
        if (ownsScope) {
            scope.cancel()
        }
    }

    private fun effectiveWatchTarget(): String? = externalCoordinatorId ?: discoveredCoordinatorId

    private fun syncWatchTarget() {
        if (stopped) return
        val desired = effectiveWatchTarget()
        val previous = watchedCoordinatorId
        if (desired == previous) return
        if (previous != null) {
            host.sessionWatches.release(watchToken, previous)
        }
        watchedCoordinatorId = desired
        if (desired != null) {
            host.sessionWatches.retain(watchToken, desired)
        }
    }

    private fun applyLiveThreadSwarm(swarm: SwarmSnapshot) {
        val coord = effectiveWatchTarget() ?: swarm.coordinatorSessionId ?: sessionId
        discoveredCoordinatorId = coord
        syncWatchTarget()
        _state.value = SwarmObserverState(
            fetchedSnapshot = swarm,
            fetchedCoordinatorId = coord,
            loading = false,
            cleared = false,
        )
        SwarmUiCoordinator.putSnapshot(host.id, coord, swarm)
    }

    private fun handleRawEvent(raw: HostEvent) {
        if (stopped) return
        val watchId = effectiveWatchTarget() ?: sessionId
        val cleared = SwarmSnapshot.isClearedInEvent(raw.payload, watchId, raw.name) ||
            (watchId != sessionId && SwarmSnapshot.isClearedInEvent(raw.payload, sessionId, raw.name))
        if (cleared) {
            liveEventVersion += 1L
            discoveredCoordinatorId = null
            _state.value = SwarmObserverState(
                fetchedSnapshot = null,
                fetchedCoordinatorId = null,
                loading = false,
                cleared = true,
            )
            SwarmUiCoordinator.removeSnapshot(host.id, watchId)
            if (watchId != sessionId) {
                SwarmUiCoordinator.removeSnapshot(host.id, sessionId)
            }
            return
        }
        val patched = SwarmSnapshot.fromEvent(raw.payload, watchId, raw.name)
            ?: if (watchId != sessionId) SwarmSnapshot.fromEvent(raw.payload, sessionId, raw.name) else null
        if (patched != null) {
            liveEventVersion += 1L
            val resolvedCoord = effectiveWatchTarget() ?: patched.coordinatorSessionId ?: sessionId
            discoveredCoordinatorId = resolvedCoord
            syncWatchTarget()
            _state.value = SwarmObserverState(
                fetchedSnapshot = patched,
                fetchedCoordinatorId = resolvedCoord,
                loading = false,
                cleared = false,
            )
            SwarmUiCoordinator.putSnapshot(host.id, resolvedCoord, patched)
        }
    }

    private fun scheduleRefresh(showLoading: Boolean) {
        if (stopped) return
        fetchGeneration += 1L
        val generation = fetchGeneration
        fetchJob?.cancel()
        if (showLoading) {
            _state.update { it.copy(loading = true) }
        }
        fetchJob = scope.launch {
            val startEventVersion = liveEventVersion
            val initialTarget = effectiveWatchTarget()
            if (initialTarget != null) {
                host.sessionWatches.flush(initialTarget)
            }
            if (stopped || generation != fetchGeneration) return@launch

            val fetchSessionId = initialTarget ?: sessionId
            val result = runCatching { host.client.sessionSwarmState(fetchSessionId) }
            if (stopped || generation != fetchGeneration) return@launch

            result.onSuccess { fetched ->
                lastFetchFailed = false
                val hasSwarmRelation = fetched.swarm != null || fetched.memberInfo != null
                val resolvedCoord = if (hasSwarmRelation) {
                    fetched.resolvedCoordinatorSessionId
                        ?: fetched.swarm?.coordinatorSessionId
                        ?: fetchSessionId
                } else {
                    null
                }
                val previousCoord = discoveredCoordinatorId ?: externalCoordinatorId
                discoveredCoordinatorId = resolvedCoord

                val wasWatchingResolved = resolvedCoord != null && watchedCoordinatorId == resolvedCoord
                syncWatchTarget()

                if (liveEventVersion == startEventVersion) {
                    val snap = fetched.swarm
                    _state.value = SwarmObserverState(
                        fetchedSnapshot = snap,
                        fetchedCoordinatorId = resolvedCoord,
                        loading = false,
                        cleared = snap == null,
                    )
                    if (snap != null && resolvedCoord != null) {
                        SwarmUiCoordinator.putSnapshot(host.id, resolvedCoord, snap)
                    } else {
                        SwarmUiCoordinator.removeSnapshot(host.id, sessionId)
                        if (previousCoord != null && previousCoord != sessionId) {
                            SwarmUiCoordinator.removeSnapshot(host.id, previousCoord)
                        }
                    }
                } else {
                    _state.update { it.copy(loading = false) }
                }

                // If the coordinator was just discovered and was not yet watched when we fetched,
                // wait for the newly registered watch and do one catch-up fetch so patches emitted
                // in the discovery-to-watch window are never missed.
                if (resolvedCoord != null && !wasWatchingResolved) {
                    host.sessionWatches.flush(resolvedCoord)
                    if (stopped || generation != fetchGeneration) return@onSuccess
                    if (liveEventVersion == startEventVersion) {
                        val catchUp = runCatching { host.client.sessionSwarmState(resolvedCoord) }.getOrNull()
                        if (stopped || generation != fetchGeneration) return@onSuccess
                        if (catchUp != null && liveEventVersion == startEventVersion) {
                            val snap = catchUp.swarm
                            _state.value = SwarmObserverState(
                                fetchedSnapshot = snap,
                                fetchedCoordinatorId = resolvedCoord,
                                loading = false,
                                cleared = snap == null,
                            )
                            if (snap != null) {
                                SwarmUiCoordinator.putSnapshot(host.id, resolvedCoord, snap)
                            } else {
                                SwarmUiCoordinator.removeSnapshot(host.id, resolvedCoord)
                            }
                        }
                    }
                }
            }.onFailure { err ->
                if (err is CancellationException) throw err
                lastFetchFailed = true
                _state.update { it.copy(loading = false) }
            }
        }
    }
}

/**
 * Remembers and live-syncs the Swarm context (root coordinator snapshot, pending member approvals,
 * and unified working/needs-you counts) for `(host, sessionId)` whether viewing the Coordinator
 * session or any Worker sub-session.
 */
@Composable
fun rememberSwarmContext(
    app: AppModel,
    host: HostModel,
    sessionId: String,
): SwarmContextState {
    val hostUi by host.state.collectAsState()
    val requestStoreState by app.requests.state.collectAsState()
    val answersBySession by host.answers.state.collectAsState()
    val sessionModel = remember(host.id, sessionId) { host.sessionModel(sessionId) }
    val sessionUi by sessionModel.state.collectAsState()

    val sessionsById = remember(hostUi.sessions) {
        hostUi.sessions.associateBy { it.id }
    }

    val observer = remember(host.id, sessionId) {
        SwarmSessionObserver(host = host, sessionId = sessionId)
    }
    val observerState by observer.state.collectAsState()

    val liveThreadSwarm = if (sessionUi.isThreadLive) {
        sessionUi.thread?.swarm ?: sessionUi.sessionView?.swarm
    } else {
        null
    }
    val hintThreadSwarm = if (observerState.cleared) {
        null
    } else {
        sessionUi.thread?.swarm ?: sessionUi.sessionView?.swarm
    }
    val memberCoordId = sessionUi.sessionView?.subagent?.swarmMember?.coordinatorSessionId

    val coordinatorSessionId = remember(
        sessionId,
        sessionsById,
        liveThreadSwarm,
        hintThreadSwarm,
        memberCoordId,
        observerState.fetchedCoordinatorId,
        sessionUi.sessionView?.parentId,
    ) {
        resolveSwarmCoordinatorId(
            sessionId = sessionId,
            sessionsById = sessionsById,
            directSwarm = liveThreadSwarm ?: hintThreadSwarm,
            directCoordId = memberCoordId ?: observerState.fetchedCoordinatorId,
            sessionParentId = sessionUi.sessionView?.parentId,
        )
    }

    DisposableEffect(observer) {
        observer.start(
            coordinatorSessionId = coordinatorSessionId,
            liveThreadSwarm = liveThreadSwarm,
        )
        onDispose {
            observer.stop()
        }
    }

    LaunchedEffect(observer, coordinatorSessionId, liveThreadSwarm) {
        observer.updateContext(
            coordinatorSessionId = coordinatorSessionId,
            liveThreadSwarm = liveThreadSwarm,
        )
    }

    val cachedCoordSnapshot = coordinatorSessionId?.let { SwarmUiCoordinator.cachedSnapshot(host.id, it) }
    val snapshot = liveThreadSwarm ?: observerState.fetchedSnapshot ?: cachedCoordSnapshot
    val badge = coordinatorSessionId?.let { sessionsById[it]?.swarm }
    val hasSwarm = coordinatorSessionId != null && (
        snapshot != null || (!observerState.cleared && (badge != null || memberCoordId != null))
    )
    val loading = observerState.loading

    // Bind every active Swarm member to its Kettu SessionSummary.
    val bindings = remember(coordinatorSessionId, snapshot, sessionsById) {
        if (coordinatorSessionId == null) return@remember emptyList()
        val out = mutableListOf<SwarmMemberSessionBinding>()
        val seenSessionIds = HashSet<String>()

        fun addBinding(memberName: String, sid: String) {
            if (!seenSessionIds.add(sid)) return
            val summary = sessionsById[sid] ?: return
            if (summary.archivedAt != null) return
            out.add(SwarmMemberSessionBinding(memberName = memberName, sessionId = sid, summary = summary))
        }

        if (snapshot != null) {
            for (member in snapshot.members) {
                val sid = resolveSwarmMemberSessionId(member, coordinatorSessionId, sessionsById)
                if (sid != null) addBinding(member.name, sid)
            }
        } else {
            addBinding("coordinator", coordinatorSessionId)
            for (summary in sessionsById.values) {
                if (summary.origin != SessionOrigin.SUBAGENT) continue
                if (summary.parentId != coordinatorSessionId) continue
                val rawName = summary.title?.trim()?.trimStart('@')?.takeIf { it.isNotEmpty() } ?: summary.id
                addBinding(rawName, summary.id)
            }
        }
        out
    }

    val waitingBindings = remember(bindings) {
        bindings.filter { it.summary.permissionCount > 0 || it.summary.attention == SessionAttention.PERMISSION }
    }

    // Refresh `sessions.requests` through the app's existing RequestStore for any waiting member session.
    val waitingRefreshKey = remember(waitingBindings) {
        waitingBindings.joinToString("|") { "${it.sessionId}:${it.summary.permissionCount}:${it.summary.updatedAt}" }
    }
    LaunchedEffect(host.id, waitingRefreshKey, hostUi.onlineEpoch) {
        if (waitingBindings.isNotEmpty()) {
            app.requests.refreshSessionAsks(
                waitingBindings.map { binding ->
                    AskTarget(host, binding.sessionId, binding.summary.updatedAt, binding.summary.permissionCount)
                },
            )
        }
    }

    val fallbackTitle = KettuStrings.t("Approval requested")
    val approvals = remember(waitingBindings, requestStoreState, answersBySession, host.id, fallbackTitle) {
        val out = mutableListOf<SwarmPendingApproval>()
        for (binding in waitingBindings) {
            val sessionAnswers = answersBySession[binding.sessionId] ?: SessionAnswers()
            val hostKey = "${host.id}/${binding.sessionId}"
            val open = requestStoreState.asksByKey[hostKey]
            val waiting = requestStoreState.waitingRequestsFor(host.id, binding.sessionId, sessionAnswers)
            val askedAtMap = open?.askedAt.orEmpty()

            if (waiting.isNotEmpty()) {
                for (req in waiting) {
                    val askedAtMs = (askedAtMap[req.id] ?: askedAtMap[req.answerKey])?.toLong()
                    out.add(extractSwarmApproval(req, binding, askedAtMs, fallbackTitle))
                }
            } else if (!requestStoreState.allAnsweredHere(host.id, binding.sessionId, sessionAnswers)) {
                out.add(
                    SwarmPendingApproval(
                        memberName = binding.memberName,
                        sessionId = binding.sessionId,
                        entryId = "pending",
                        requestId = null,
                        title = fallbackTitle,
                        requestedAt = binding.summary.updatedAt.takeIf { it.isFinite() && it > 0.0 }?.toLong()
                            ?: System.currentTimeMillis(),
                    ),
                )
            }
        }
        out
    }

    val memberTurnStartedAt = remember(bindings) {
        val map = LinkedHashMap<String, Long>()
        for (binding in bindings) {
            val ts = binding.summary.turnStartedAt?.takeIf { it.isFinite() && it > 0.0 }?.toLong()
            if (ts != null) {
                map[binding.memberName.trim().lowercase(Locale.ROOT)] = ts
            }
        }
        map
    }

    return SwarmContextState(
        sessionId = sessionId,
        coordinatorSessionId = coordinatorSessionId,
        snapshot = snapshot,
        badge = badge,
        hasSwarm = hasSwarm,
        loading = loading,
        approvals = approvals,
        memberTurnStartedAt = memberTurnStartedAt,
        clockOffsetMs = hostUi.clockOffsetMs,
    )
}

/**
 * Answers a pending Swarm member approval inline via Kettu's existing `host.answers` /
 * `permissions.respond` pipeline (preserving biometric approval verification and optimistic updates).
 * Falls back to opening the member session when the request has no simple allow/reject option.
 */
fun answerSwarmApproval(
    app: AppModel,
    host: HostModel,
    approval: SwarmPendingApproval,
    approve: Boolean,
    onOpenMemberFallback: () -> Unit,
) {
    val optionId = if (approve) approval.approveOptionId else approval.rejectOptionId
    val requestId = approval.requestId
    if (requestId.isNullOrBlank() || optionId.isNullOrBlank()) {
        onOpenMemberFallback()
        return
    }
    host.answers.send(
        sessionId = approval.sessionId,
        requestId = requestId,
        allows = approve,
        call = { client -> client.respondToPermission(approval.sessionId, requestId, optionId) },
        onFailed = { message -> app.showToast(message) },
        onAnswered = {
            app.requests.invalidateSession(host.id, approval.sessionId)
        },
    )
}
