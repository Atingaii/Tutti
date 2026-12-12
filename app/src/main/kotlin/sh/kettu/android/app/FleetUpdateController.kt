package cn.sparkon.tutti.app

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
class FleetUpdateController(
    private val app: AppModel,
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    private val _state = MutableStateFlow(FleetControllerState())
    val state: StateFlow<FleetControllerState> = _state.asStateFlow()

    private val autoConfirmedRequestIds = HashSet<String>()
    private val autoRestartedVersions = HashMap<String, String>()

    /** Selects the restart timing strategy used for the next or active fleet batch. */
    fun setStrategy(strategy: FleetUpdateStrategy) {
        _state.update { it.copy(strategy = strategy) }
    }

    /** Attaches status callbacks on all paired hosts so batch policies react immediately. */
    fun bind(hosts: List<HostModel>) {
        for (host in hosts) {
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
                runningSessions = hostUi.runningCount,
                localError = controllerState.localErrors[host.id],
                inBatch = controllerState.batchActive && host.id in controllerState.batchHostIds,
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
    fun checkAll(hosts: List<HostModel> = app.state.value.hosts) {
        if (_state.value.checkingAll) return
        scope.launch {
            _state.update { it.copy(checkingAll = true) }
            bind(hosts)
            try {
                // Trigger a quiet self-update check without popping the standalone dialog.
                app.updater.checkForUpdates(manual = false)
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
    fun startUpdateAll(hosts: List<HostModel> = app.state.value.hosts) {
        scope.launch {
            bind(hosts)
            val snap = summary(hosts)
            val targetIds = snap.primaryHosts.filter { it.canTrigger }.map { it.id }.toSet()
            if (targetIds.isEmpty()) return@launch

            autoConfirmedRequestIds.clear()
            autoRestartedVersions.clear()
            _state.update { cur ->
                cur.copy(
                    batchActive = true,
                    batchHostIds = cur.batchHostIds + targetIds,
                    skippedHostIds = cur.skippedHostIds - targetIds,
                )
            }

            val targets = hosts.filter { it.id in targetIds }
            coroutineScope {
                targets.map { host ->
                    async { updateOneInternal(host, joinBatch = true) }
                }.awaitAll()
            }
        }
    }

    /** Triggers download or restart on a single computer. */
    fun updateOne(host: HostModel, joinBatch: Boolean = false) {
        scope.launch {
            bind(listOf(host))
            updateOneInternal(host, joinBatch = joinBatch)
        }
    }

    private suspend fun updateOneInternal(host: HostModel, joinBatch: Boolean) {
        if (joinBatch) {
            _state.update { cur ->
                cur.copy(
                    batchActive = true,
                    batchHostIds = cur.batchHostIds + host.id,
                    skippedHostIds = cur.skippedHostIds - host.id,
                )
            }
        }
        _state.update { it.copy(localErrors = it.localErrors - host.id) }

        val currentStatus = host.state.value.updateStatus
        val result = if (currentStatus?.state is HostUpdateStatus.State.Ready) {
            if (_state.value.strategy == FleetUpdateStrategy.DownloadOnly && joinBatch) {
                return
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
        scope.launch {
            _state.update { it.copy(localErrors = it.localErrors - host.id) }
            host.confirmUpdate(requestId, action).onFailure { err ->
                _state.update { cur ->
                    cur.copy(localErrors = cur.localErrors + (host.id to (err.message ?: KettuStrings.t("Confirmation failed"))))
                }
            }
        }
    }

    /** Forces an immediate restart on a host that is waiting for idle or ready. */
    fun restartNow(host: HostModel) {
        scope.launch {
            _state.update { it.copy(localErrors = it.localErrors - host.id) }
            host.restartToUpdate().onFailure { err ->
                _state.update { cur ->
                    cur.copy(localErrors = cur.localErrors + (host.id to (err.message ?: KettuStrings.t("Restart failed"))))
                }
            }
        }
    }

    /** Skips a single computer (for example, when unsaved files block automatic restart). */
    fun skip(host: HostModel) {
        scope.launch {
            val conf = host.state.value.updateStatus?.confirmation
            if (conf != null) {
                host.confirmUpdate(conf.requestId, UpdateConfirmationAction.CANCEL)
            }
            _state.update { cur ->
                cur.copy(skippedHostIds = cur.skippedHostIds + host.id)
            }
        }
    }

    /** Cancels every non-restarting computer in the current batch. */
    fun cancelRemaining(hosts: List<HostModel> = app.state.value.hosts) {
        scope.launch {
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
            for (host in hosts) {
                if (host.id in cancellable) {
                    host.cancelUpdate()
                }
            }
            _state.update { it.copy(batchActive = false) }
        }
    }

    /** Retries all failed computers without affecting those that already succeeded. */
    fun retryFailed(hosts: List<HostModel> = app.state.value.hosts) {
        scope.launch {
            val snap = summary(hosts)
            val failedIds = snap.primaryHosts.filter { it.phase == FleetHostPhase.Failed }.map { it.id }.toSet()
            val targets = hosts.filter { it.id in failedIds }
            coroutineScope {
                targets.map { host ->
                    async { updateOneInternal(host, joinBatch = true) }
                }.awaitAll()
            }
        }
    }

    /** Clears completed banners and resets batch tracking. */
    fun dismissCompleted(hosts: List<HostModel> = app.state.value.hosts) {
        for (host in hosts) {
            host.dismissCompletedUpdate()
        }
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
        val cur = _state.value
        val inBatch = cur.batchActive && host.id in cur.batchHostIds
        if (!inBatch) return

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
        }
    }
}
