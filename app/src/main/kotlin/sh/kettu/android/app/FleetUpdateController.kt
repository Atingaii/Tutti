package cn.sparkon.tutti.app

import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicLong
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import cn.sparkon.tutti.ui.common.HostLinkVisual
import sh.kettu.kit.model.FleetHostInput
import sh.kettu.kit.model.FleetHostPhase
import sh.kettu.kit.model.FleetUpdateCoordinator
import sh.kettu.kit.model.FleetUpdateStrategy
import sh.kettu.kit.model.FleetUpdateSummary
import sh.kettu.kit.model.HostUpdateStatus
import sh.kettu.kit.model.UpdateConfirmationAction

/** UI state owned by [FleetUpdateController]. */
data class FleetControllerState(
    val strategy: FleetUpdateStrategy = FleetUpdateStrategy.WhenIdle,
    val checkingAll: Boolean = false,
    val batchActive: Boolean = false,
    val batchHostIds: Set<String> = emptySet(),
    val skippedHostIds: Set<String> = emptySet(),
    val localErrors: Map<String, String> = emptyMap(),
)

/**
 * Coordinates one-click client updates across all paired computers from Android.
 * Reuses each host's existing [HostModel] update RPCs and [HostUpdateTracker], automatically
 * applies the chosen restart strategy (while hard-blocking hosts with unsaved files), and keeps
 * Android's own APK installer last so remote dispatches are never interrupted prematurely.
 */
class FleetUpdateController internal constructor(
    private val hostsProvider: () -> List<HostModel>,
    private val checkLocalUpdate: () -> Unit,
    private val scope: CoroutineScope,
) {
    constructor(app: AppModel) : this(
        hostsProvider = { app.state.value.hosts },
        checkLocalUpdate = { app.updater.checkForUpdates(manual = false) },
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate),
    )

    private val _state = MutableStateFlow(FleetControllerState())
    val state: StateFlow<FleetControllerState> = _state.asStateFlow()

    private val batchGeneration = AtomicLong(0L)
    private val autoConfirmedRequestIds = ConcurrentHashMap.newKeySet<String>()
    private val autoRestartedVersions = ConcurrentHashMap<String, String>()
    private val inFlightHostOps = ConcurrentHashMap<String, Int>()
    private val boundHosts = ConcurrentHashMap<String, HostModel>()

    /** Selects the restart timing strategy used for the next or active fleet batch. */
    fun setStrategy(strategy: FleetUpdateStrategy) {
        _state.update { it.copy(strategy = strategy) }
        reconcileBatchCompletion()
    }

    /** Attaches status callbacks on all paired hosts so batch policies react immediately. */
    fun bind(hosts: List<HostModel>) {
        for (host in hosts) {
            boundHosts[host.id] = host
            host.onUpdateStatusChanged = { status ->
                handleStatusUpdate(host, status)
            }
        }
    }

    /** Builds the current fleet-wide summary from live [HostModel] states. */
    fun summary(
        hosts: List<HostModel>,
        controllerState: FleetControllerState = _state.value,
        nowMs: Long = System.currentTimeMillis(),
    ): FleetUpdateSummary {
        val inputs = hosts.map { host ->
            val hostUi = host.state.value
            val isConnected = hostUi.linkVisual == HostLinkVisual.Online
            FleetHostInput(
                id = host.id,
                name = hostUi.name,
                platform = hostUi.platform,
                currentVersion = hostUi.effectiveVersion,
                isConnected = isConnected,
                supportsUpdates = hostUi.hostDetails?.updates,
                tracker = hostUi.updateTracker,
                runningSessions = hostUi.openTurnCount,
                localError = controllerState.localErrors[host.id],
                inBatch = controllerState.batchActive &&
                    host.id in controllerState.batchHostIds &&
                    host.id !in controllerState.skippedHostIds,
                batchSkipped = host.id in controllerState.skippedHostIds,
            )
        }
        return FleetUpdateCoordinator.summarize(
            inputs = inputs,
            checkingAll = controllerState.checkingAll,
            nowMs = nowMs,
        )
    }

    /** Checks every online computer for updates in parallel, and quietly checks Android's own release. */
    fun checkAll(hosts: List<HostModel> = hostsProvider()) {
        if (_state.value.checkingAll) return
        scope.launch {
            _state.update { it.copy(checkingAll = true) }
            bind(hosts)
            try {
                // Trigger a quiet self-update check without popping the standalone dialog.
                checkLocalUpdate()
                val online = hosts.filter { it.state.value.linkVisual == HostLinkVisual.Online }
                coroutineScope {
                    online.map { host ->
                        async {
                            if (host.state.value.hostDetails?.updates == false) return@async
                            _state.update { it.copy(localErrors = it.localErrors - host.id) }
                            val result = host.checkForUpdate()
                            result.exceptionOrNull()?.let { err ->
                                _state.update { cur ->
                                    cur.copy(localErrors = cur.localErrors + (host.id to (err.message ?: KettuStrings.t("Update check failed"))))
                                }
                            }
                        }
                    }.awaitAll()
                }
            } finally {
                _state.update { it.copy(checkingAll = false) }
            }
        }
    }

    /** Starts a coordinated batch update across every currently triggerable online computer. */
    fun startUpdateAll(hosts: List<HostModel> = hostsProvider()) {
        bind(hosts)
        val snap = summary(hosts)
        val targetIds = snap.primaryHosts.filter { it.canTrigger }.map { it.id }.toSet()
        val targets = hosts.filter { it.id in targetIds }
        if (targets.isEmpty()) return

        val activeIds = targets.map { it.id }.toSet()
        autoConfirmedRequestIds.clear()
        autoRestartedVersions.clear()
        val gen = batchGeneration.incrementAndGet()
        _state.update { cur ->
            cur.copy(
                batchActive = true,
                batchHostIds = cur.batchHostIds + activeIds,
                skippedHostIds = cur.skippedHostIds - activeIds,
                localErrors = cur.localErrors - activeIds,
            )
        }

        val pendingIds = ConcurrentHashMap.newKeySet<String>().apply { addAll(activeIds) }
        for (id in activeIds) {
            beginHostOp(id)
        }
        scope.launch {
            try {
                coroutineScope {
                    targets.map { host ->
                        async {
                            try {
                                updateOneInternal(
                                    host = host,
                                    joinBatch = true,
                                    expectedGeneration = gen,
                                )
                            } finally {
                                if (pendingIds.remove(host.id)) {
                                    endHostOp(host.id)
                                }
                            }
                        }
                    }.awaitAll()
                }
            } finally {
                val remaining = pendingIds.toList()
                pendingIds.clear()
                for (id in remaining) {
                    endHostOp(id)
                }
                reconcileBatchCompletion(extraHosts = hosts)
            }
        }
    }

    /** Triggers download or restart on a single computer. */
    fun updateOne(host: HostModel, joinBatch: Boolean = false) {
        bind(listOf(host))
        val gen = batchGeneration.get()
        if (joinBatch) {
            autoRestartedVersions.remove(host.id)
            _state.update { cur ->
                cur.copy(
                    batchActive = true,
                    batchHostIds = cur.batchHostIds + host.id,
                    skippedHostIds = cur.skippedHostIds - host.id,
                    localErrors = cur.localErrors - host.id,
                )
            }
        } else {
            _state.update { it.copy(localErrors = it.localErrors - host.id) }
        }
        beginHostOp(host.id)
        scope.launch {
            try {
                updateOneInternal(
                    host = host,
                    joinBatch = joinBatch,
                    expectedGeneration = if (joinBatch) gen else null,
                )
            } finally {
                endHostOp(host.id)
                reconcileBatchCompletion(extraHosts = listOf(host))
            }
        }
    }

    private suspend fun updateOneInternal(
        host: HostModel,
        joinBatch: Boolean,
        expectedGeneration: Long?,
    ) {
        if (expectedGeneration != null && expectedGeneration != batchGeneration.get()) {
            return
        }
        if (joinBatch) {
            val cur = _state.value
            if (!cur.batchActive || host.id !in cur.batchHostIds || host.id in cur.skippedHostIds) {
                return
            }
        }

        val currentStatus = host.state.value.updateStatus
        val readyState = currentStatus?.state as? HostUpdateStatus.State.Ready
        val result = if (readyState != null) {
            if (_state.value.strategy == FleetUpdateStrategy.DownloadOnly && joinBatch) {
                return
            }
            if (joinBatch) {
                autoRestartedVersions[host.id] = readyState.version
            }
            host.restartToUpdate()
        } else {
            host.downloadUpdate()
        }

        result.onFailure { err ->
            _state.update { cur ->
                cur.copy(localErrors = cur.localErrors + (host.id to (err.message ?: KettuStrings.t("Update failed"))))
            }
        }

        host.state.value.updateStatus?.let { latest ->
            handleStatusUpdate(host, latest)
        }
    }

    /** Answers a host's pending timing confirmation in place. */
    fun confirm(host: HostModel, requestId: String, action: UpdateConfirmationAction) {
        boundHosts[host.id] = host
        if (action == UpdateConfirmationAction.CANCEL) {
            _state.update { cur ->
                cur.copy(
                    batchHostIds = cur.batchHostIds - host.id,
                    skippedHostIds = cur.skippedHostIds + host.id,
                    localErrors = cur.localErrors - host.id,
                )
            }
            reconcileBatchCompletion(extraHosts = listOf(host))
        } else {
            _state.update { it.copy(localErrors = it.localErrors - host.id) }
        }
        beginHostOp(host.id)
        scope.launch {
            try {
                host.confirmUpdate(requestId, action).onFailure { err ->
                    if (action != UpdateConfirmationAction.CANCEL) {
                        _state.update { cur ->
                            cur.copy(localErrors = cur.localErrors + (host.id to (err.message ?: KettuStrings.t("Confirmation failed"))))
                        }
                    }
                }
            } finally {
                endHostOp(host.id)
                reconcileBatchCompletion(extraHosts = listOf(host))
            }
        }
    }

    /** Forces an immediate restart on a host that is waiting for idle or ready. */
    fun restartNow(host: HostModel) {
        boundHosts[host.id] = host
        _state.update { it.copy(localErrors = it.localErrors - host.id) }
        beginHostOp(host.id)
        scope.launch {
            try {
                val result = host.restartToUpdate()
                result.onFailure { err ->
                    _state.update { cur ->
                        cur.copy(localErrors = cur.localErrors + (host.id to (err.message ?: KettuStrings.t("Restart failed"))))
                    }
                }
                if (result.isSuccess) {
                    host.state.value.updateStatus?.let { latest ->
                        handleStatusUpdate(host, latest)
                    }
                }
            } finally {
                endHostOp(host.id)
                reconcileBatchCompletion(extraHosts = listOf(host))
            }
        }
    }

    /** Skips a single computer (for example, when unsaved files block automatic restart). */
    fun skip(host: HostModel) {
        boundHosts[host.id] = host
        val conf = host.state.value.updateStatus?.confirmation
        _state.update { cur ->
            cur.copy(
                batchHostIds = cur.batchHostIds - host.id,
                skippedHostIds = cur.skippedHostIds + host.id,
                localErrors = cur.localErrors - host.id,
            )
        }
        reconcileBatchCompletion(extraHosts = listOf(host))
        if (conf != null) {
            scope.launch {
                host.confirmUpdate(conf.requestId, UpdateConfirmationAction.CANCEL)
            }
        }
    }

    /** Cancels every non-restarting computer in the current batch. */
    fun cancelRemaining(hosts: List<HostModel> = hostsProvider()) {
        val snap = summary(hosts)
        val cancellable = snap.primaryHosts.mapNotNull { item ->
            when (item.phase) {
                is FleetHostPhase.Downloading,
                is FleetHostPhase.WaitingForIdle,
                is FleetHostPhase.AwaitingConfirmation,
                -> item.id
                else -> null
            }
        }.toSet()

        // Close the batch gate immediately before awaiting any cancel RPC so other hosts finishing
        // downloads mid-cancellation can never be auto-confirmed or auto-restarted.
        batchGeneration.incrementAndGet()
        autoConfirmedRequestIds.clear()
        autoRestartedVersions.clear()
        _state.update {
            it.copy(
                batchActive = false,
                batchHostIds = emptySet(),
            )
        }

        val targets = hosts.filter { it.id in cancellable }
        if (targets.isEmpty()) return

        scope.launch {
            coroutineScope {
                targets.map { host ->
                    async { host.cancelUpdate() }
                }.awaitAll()
            }
        }
    }

    /** Retries all failed computers without affecting those that already succeeded. */
    fun retryFailed(hosts: List<HostModel> = hostsProvider()) {
        bind(hosts)
        val snap = summary(hosts)
        val failedIds = snap.primaryHosts.filter { it.phase == FleetHostPhase.Failed }.map { it.id }.toSet()
        val targets = hosts.filter { it.id in failedIds }
        if (targets.isEmpty()) return

        val activeIds = targets.map { it.id }.toSet()
        for (id in activeIds) {
            autoRestartedVersions.remove(id)
        }
        val gen = batchGeneration.get()
        _state.update { cur ->
            cur.copy(
                batchActive = true,
                batchHostIds = cur.batchHostIds + activeIds,
                skippedHostIds = cur.skippedHostIds - activeIds,
                localErrors = cur.localErrors - activeIds,
            )
        }

        val pendingIds = ConcurrentHashMap.newKeySet<String>().apply { addAll(activeIds) }
        for (id in activeIds) {
            beginHostOp(id)
        }
        scope.launch {
            try {
                coroutineScope {
                    targets.map { host ->
                        async {
                            try {
                                updateOneInternal(
                                    host = host,
                                    joinBatch = true,
                                    expectedGeneration = gen,
                                )
                            } finally {
                                if (pendingIds.remove(host.id)) {
                                    endHostOp(host.id)
                                }
                            }
                        }
                    }.awaitAll()
                }
            } finally {
                val remaining = pendingIds.toList()
                pendingIds.clear()
                for (id in remaining) {
                    endHostOp(id)
                }
                reconcileBatchCompletion(extraHosts = hosts)
            }
        }
    }

    /** Clears completed banners and resets batch tracking. */
    fun dismissCompleted(hosts: List<HostModel> = hostsProvider()) {
        for (host in hosts) {
            host.dismissCompletedUpdate()
        }
        batchGeneration.incrementAndGet()
        autoConfirmedRequestIds.clear()
        autoRestartedVersions.clear()
        _state.update {
            it.copy(
                batchActive = false,
                batchHostIds = emptySet(),
                skippedHostIds = emptySet(),
                localErrors = emptyMap(),
            )
        }
    }

    private fun handleStatusUpdate(host: HostModel, status: HostUpdateStatus) {
        boundHosts[host.id] = host
        val cur = _state.value
        val inBatch = cur.batchActive &&
            host.id in cur.batchHostIds &&
            host.id !in cur.skippedHostIds
        if (!inBatch) return

        // If the host update was cancelled (for example directly on desktop), drop it from the
        // active batch immediately so a subsequent Ready status cannot auto-restart it.
        if (status.effectivePhase == HostUpdateStatus.Phase.Cancelled) {
            _state.update { state ->
                state.copy(batchHostIds = state.batchHostIds - host.id)
            }
            reconcileBatchCompletion(extraHosts = listOf(host), statusOverride = host.id to status)
            return
        }

        val conf = status.confirmation
        if (status.effectivePhase == HostUpdateStatus.Phase.AwaitingConfirmation && conf != null) {
            val action = FleetUpdateCoordinator.autoConfirmAction(
                confirmation = conf,
                strategy = cur.strategy,
                inBatch = true,
            )
            if (action != null && autoConfirmedRequestIds.add(conf.requestId)) {
                confirm(host, conf.requestId, action)
            }
            return
        }

        val readyState = status.state as? HostUpdateStatus.State.Ready
        if (cur.strategy != FleetUpdateStrategy.DownloadOnly &&
            readyState != null &&
            status.effectivePhase == HostUpdateStatus.Phase.Ready &&
            status.restartWhenIdle == null &&
            status.confirmation == null &&
            status.hostConfirmation == null &&
            autoRestartedVersions[host.id] != readyState.version
        ) {
            autoRestartedVersions[host.id] = readyState.version
            restartNow(host)
            return
        }

        reconcileBatchCompletion(extraHosts = listOf(host), statusOverride = host.id to status)
    }

    private fun beginHostOp(hostId: String) {
        inFlightHostOps.compute(hostId) { _, count -> (count ?: 0) + 1 }
    }

    private fun endHostOp(hostId: String) {
        inFlightHostOps.compute(hostId) { _, count ->
            val next = (count ?: 0) - 1
            if (next > 0) next else null
        }
    }

    /**
     * Prunes hosts that have reached a terminal state from [FleetControllerState.batchHostIds] and
     * automatically deactivates [FleetControllerState.batchActive] once no active batch host remains.
     * Completed host banners remain visible via [HostUpdateTracker.completedUpdate].
     */
    private fun reconcileBatchCompletion(
        extraHosts: List<HostModel> = emptyList(),
        statusOverride: Pair<String, HostUpdateStatus>? = null,
    ) {
        val cur = _state.value
        if (!cur.batchActive && cur.batchHostIds.isEmpty()) return

        val hostsById = LinkedHashMap<String, HostModel>()
        val liveHosts = hostsProvider()
        if (liveHosts.isNotEmpty()) {
            for (host in liveHosts) hostsById[host.id] = host
        } else {
            hostsById.putAll(boundHosts)
        }
        for (host in extraHosts) {
            hostsById[host.id] = host
        }

        val remaining = cur.batchHostIds.filterNot { hostId ->
            isHostTerminalForBatch(
                hostId = hostId,
                cur = cur,
                hostsById = hostsById,
                statusOverride = statusOverride?.takeIf { it.first == hostId }?.second,
            )
        }.toSet()

        if (remaining == cur.batchHostIds && (remaining.isNotEmpty() || !cur.batchActive)) {
            return
        }

        val removed = cur.batchHostIds - remaining
        _state.update { state ->
            val nextBatchIds = state.batchHostIds - removed
            val nextActive = state.batchActive && nextBatchIds.isNotEmpty()
            state.copy(
                batchActive = nextActive,
                batchHostIds = if (nextActive) nextBatchIds else emptySet(),
            )
        }
        if (!_state.value.batchActive) {
            autoConfirmedRequestIds.clear()
            autoRestartedVersions.clear()
        }
    }

    private fun isHostTerminalForBatch(
        hostId: String,
        cur: FleetControllerState,
        hostsById: Map<String, HostModel>,
        statusOverride: HostUpdateStatus? = null,
    ): Boolean {
        if (hostId in cur.skippedHostIds) return true
        if ((inFlightHostOps[hostId] ?: 0) > 0) return false
        val host = hostsById[hostId] ?: return true
        if (!cur.localErrors[hostId].isNullOrBlank()) return true

        val hostUi = host.state.value
        val tracker = hostUi.updateTracker
        if (tracker.pendingAction != null) return false

        val status = statusOverride ?: tracker.status
        val effectivePhase = status?.effectivePhase
        if (effectivePhase == HostUpdateStatus.Phase.Restarting) return false
        if (tracker.restartSession != null && statusOverride == null) return false
        if (tracker.restartSession != null && effectivePhase == HostUpdateStatus.Phase.Accepted) {
            return false
        }
        if (tracker.completedUpdate != null) return true

        if (hostUi.linkVisual != HostLinkVisual.Online) return true
        if (hostUi.hostDetails?.updates == false) return true
        if (status == null) return true

        if (status.state is HostUpdateStatus.State.Error) return true
        val availableState = status.state as? HostUpdateStatus.State.Available
        if (availableState != null && availableState.mode == "link") return true

        return when (effectivePhase) {
            HostUpdateStatus.Phase.Checking,
            HostUpdateStatus.Phase.Available,
            HostUpdateStatus.Phase.Moving,
            HostUpdateStatus.Phase.Accepted,
            HostUpdateStatus.Phase.Downloading,
            HostUpdateStatus.Phase.WaitingForIdle,
            HostUpdateStatus.Phase.AwaitingConfirmation,
            HostUpdateStatus.Phase.AwaitingHostConfirmation,
            HostUpdateStatus.Phase.Restarting,
            -> false

            HostUpdateStatus.Phase.Off,
            HostUpdateStatus.Phase.Idle,
            HostUpdateStatus.Phase.Cancelled,
            HostUpdateStatus.Phase.Failed,
            -> true

            HostUpdateStatus.Phase.Ready -> {
                val readyState = status.state as? HostUpdateStatus.State.Ready
                cur.strategy == FleetUpdateStrategy.DownloadOnly ||
                    (readyState != null && autoRestartedVersions[hostId] == readyState.version)
            }

            is HostUpdateStatus.Phase.Unknown, null -> {
                status.confirmation == null &&
                    status.hostConfirmation == null &&
                    status.restartWhenIdle == null &&
                    status.state !is HostUpdateStatus.State.Downloading &&
                    status.state !is HostUpdateStatus.State.Moving &&
                    status.state !is HostUpdateStatus.State.Checking &&
                    status.state !is HostUpdateStatus.State.Available
            }
        }
    }
}
