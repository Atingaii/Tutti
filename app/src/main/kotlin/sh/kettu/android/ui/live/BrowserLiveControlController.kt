package cn.sparkon.tutti.ui.live

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.KettuStrings
import sh.kettu.kit.client.HostClient
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.model.SessionBrowserTab
import sh.kettu.kit.model.browserCloseTab
import sh.kettu.kit.model.browserHandBack
import sh.kettu.kit.model.browserRevokeAccess
import sh.kettu.kit.model.browserTabs
import sh.kettu.kit.model.browserTakeOver

/**
 * Immutable control and RPC state for [BrowserLiveScreen], scoped to one `(host, sessionId)`.
 *
 * Local takeover state is only committed after the corresponding host RPC succeeds, preventing
 * busy short-circuits or failed RPCs from stranding a tab in fake `YOU` control or dropping
 * active takeover control when hand-back fails.
 */
internal data class BrowserLiveControlState(
    val localTakeOverTabId: String? = null,
    val takeOverStartedAtMs: Long = 0L,
    val hostConfirmedTakeOver: Boolean = false,
    val busy: Boolean = false,
) {
    /** Resolves effective control state for [tab], honoring confirmed local takeover until released. */
    fun resolveControl(tab: SessionBrowserTab): SurfaceControlState {
        if (tab.id == localTakeOverTabId) return SurfaceControlState.YOU
        return when (tab.control) {
            SessionBrowserTab.Control.AGENT -> SurfaceControlState.AGENT
            SessionBrowserTab.Control.ASKS -> SurfaceControlState.ASKS
            SessionBrowserTab.Control.YOU -> SurfaceControlState.YOU
            else -> if (tab.asks != null) SurfaceControlState.ASKS else SurfaceControlState.IDLE
        }
    }
}

/** Computes non-negative, Int-bounded takeover duration for `browser.handedBack`. */
internal fun computeTakeOverDurationMs(
    localTakeOverTabId: String?,
    takeOverStartedAtMs: Long,
    targetTabId: String,
    nowMs: Long,
): Int {
    if (localTakeOverTabId != targetTabId || takeOverStartedAtMs <= 0L) return 0
    return (nowMs - takeOverStartedAtMs).coerceIn(0L, Int.MAX_VALUE.toLong()).toInt()
}

/** Minimal browser control RPC surface used by [BrowserLiveControlController]. */
internal interface BrowserLiveControlApi {
    suspend fun takeOver(tabId: String)
    suspend fun handBack(durationMs: Int)
    suspend fun revokeAccess(tabId: String)
    suspend fun closeTab(tabId: String)
    suspend fun fetchTabs(): List<SessionBrowserTab>
}

internal class HostClientBrowserLiveControlApi(
    private val client: HostClient,
    private val sessionId: String,
) : BrowserLiveControlApi {
    override suspend fun takeOver(tabId: String) {
        client.browserTakeOver(sessionId, tabId)
    }

    override suspend fun handBack(durationMs: Int) {
        client.browserHandBack(sessionId, durationMs = durationMs)
    }

    override suspend fun revokeAccess(tabId: String) {
        client.browserRevokeAccess(sessionId, tabId)
    }

    override suspend fun closeTab(tabId: String) {
        client.browserCloseTab(sessionId, tabId)
    }

    override suspend fun fetchTabs(): List<SessionBrowserTab> =
        client.browserTabs(sessionId)
}

/**
 * Serialized browser control state machine for [BrowserLiveScreen].
 *
 * Guarantees:
 * - No optimistic mutation of [BrowserLiveControlState.localTakeOverTabId] before RPC success.
 * - Busy short-circuits leave all takeover state intact and issue no duplicate RPC.
 * - Non-cancellation RPC errors (`unknown_method`, rejections, timeouts, transport errors) keep
 *   state rolled back to the last confirmed value and surface a user-facing error message.
 * - External cancellations and [dispose] propagate cleanly without spurious error toasts.
 */
internal class BrowserLiveControlController(
    private val scope: CoroutineScope,
    private val api: BrowserLiveControlApi,
    private val onTabsRefreshed: (List<SessionBrowserTab>) -> Unit = {},
    private val onError: (String) -> Unit = {},
    private val clockMs: () -> Long = System::currentTimeMillis,
    private val unknownMethodMessage: () -> String = {
        KettuStrings.t("Update Kettu on your computer to control the browser from here.")
    },
    private val fallbackErrorMessage: () -> String = {
        KettuStrings.t("Action failed")
    },
) {
    private val _state = MutableStateFlow(BrowserLiveControlState())
    val state: StateFlow<BrowserLiveControlState> = _state.asStateFlow()

    private val jobLock = Any()

    @Volatile
    private var disposed: Boolean = false
    private var activeJob: Job? = null

    fun resolveControl(tab: SessionBrowserTab): SurfaceControlState =
        _state.value.resolveControl(tab)

    /** Refreshes open tabs without taking the operator-action [BrowserLiveControlState.busy] lock. */
    suspend fun refreshTabs() {
        val refreshed = fetchTabsSafely()
        if (!disposed && refreshed != null) {
            onTabsRefreshed(refreshed)
        }
    }

    /**
     * Requests interactive takeover of [tabId].
     * Commits local takeover state only after [BrowserLiveControlApi.takeOver] succeeds.
     */
    fun takeOver(tabId: String): Boolean = launchRpc(
        action = { api.takeOver(tabId) },
        onSuccess = {
            _state.update {
                it.copy(
                    localTakeOverTabId = tabId,
                    takeOverStartedAtMs = clockMs(),
                    hostConfirmedTakeOver = false,
                )
            }
        },
    )

    /**
     * Releases interactive browser control back to the agent.
     * Clears local takeover state only after [BrowserLiveControlApi.handBack] succeeds.
     */
    fun handBack(tabId: String): Boolean {
        val snapshot = _state.value
        if (disposed || snapshot.busy) return false
        val elapsedMs = computeTakeOverDurationMs(
            localTakeOverTabId = snapshot.localTakeOverTabId,
            takeOverStartedAtMs = snapshot.takeOverStartedAtMs,
            targetTabId = tabId,
            nowMs = clockMs(),
        )
        return launchRpc(
            action = { api.handBack(elapsedMs) },
            onSuccess = {
                _state.update {
                    it.copy(
                        localTakeOverTabId = null,
                        takeOverStartedAtMs = 0L,
                        hostConfirmedTakeOver = false,
                    )
                }
            },
        )
    }

    /** Revokes agent access on [tabId], clearing local takeover on that tab once confirmed. */
    fun revokeAccess(tabId: String): Boolean = launchRpc(
        action = { api.revokeAccess(tabId) },
        onSuccess = { clearLocalTakeOverIfMatching(tabId) },
    )

    /** Closes [tabId], clearing local takeover on that tab once confirmed. */
    fun closeTab(tabId: String): Boolean = launchRpc(
        action = { api.closeTab(tabId) },
        onSuccess = { clearLocalTakeOverIfMatching(tabId) },
    )

    /** Runs any other serialized browser control RPC and refreshes tabs on success. */
    fun runRpc(block: suspend () -> Unit): Boolean = launchRpc(action = block)

    /**
     * Reconciles confirmed local takeover state against the latest authoritative tab list:
     * - Clears stale local takeover if the taken-over tab disappeared from [tabs].
     * - Records host confirmation once the host reports `control == YOU`, and clears local
     *   takeover if the host later transitions that tab out of `YOU` (e.g. desktop hand-back).
     */
    fun reconcileTabs(tabs: List<SessionBrowserTab>) {
        if (disposed) return
        _state.update { current ->
            val takenTabId = current.localTakeOverTabId ?: return@update current
            val tab = tabs.firstOrNull { it.id == takenTabId }
            when {
                tab == null -> current.copy(
                    localTakeOverTabId = null,
                    takeOverStartedAtMs = 0L,
                    hostConfirmedTakeOver = false,
                )
                tab.control == SessionBrowserTab.Control.YOU -> current.copy(
                    hostConfirmedTakeOver = true,
                )
                current.hostConfirmedTakeOver -> current.copy(
                    localTakeOverTabId = null,
                    takeOverStartedAtMs = 0L,
                    hostConfirmedTakeOver = false,
                )
                else -> current
            }
        }
    }

    /** Cancels any in-flight RPC and suppresses late state/error callbacks for this session. */
    fun dispose() {
        val toCancel = synchronized(jobLock) {
            disposed = true
            val job = activeJob
            activeJob = null
            _state.update { it.copy(busy = false) }
            job
        }
        toCancel?.cancel()
    }

    private fun clearLocalTakeOverIfMatching(tabId: String) {
        _state.update { current ->
            if (current.localTakeOverTabId == tabId) {
                current.copy(
                    localTakeOverTabId = null,
                    takeOverStartedAtMs = 0L,
                    hostConfirmedTakeOver = false,
                )
            } else {
                current
            }
        }
    }

    private fun launchRpc(
        action: suspend () -> Unit,
        onSuccess: () -> Unit = {},
    ): Boolean {
        val job = synchronized(jobLock) {
            if (disposed || activeJob != null || !scope.isActive) return false
            val created = scope.launch(start = CoroutineStart.LAZY) {
                try {
                    action()
                    if (!disposed) {
                        onSuccess()
                        val refreshed = fetchTabsSafely()
                        if (!disposed && refreshed != null) {
                            onTabsRefreshed(refreshed)
                        }
                    }
                } catch (e: TimeoutCancellationException) {
                    currentCoroutineContext().ensureActive()
                    if (!disposed) {
                        onError(formatThrowableError(e))
                    }
                } catch (e: CancellationException) {
                    throw e
                } catch (e: HostRpcException) {
                    if (!disposed) {
                        onError(formatRpcError(e))
                    }
                } catch (e: Throwable) {
                    if (!disposed) {
                        onError(formatThrowableError(e))
                    }
                }
            }
            if (created.isCancelled) return false
            activeJob = created
            _state.update { it.copy(busy = true) }
            created
        }

        job.invokeOnCompletion {
            synchronized(jobLock) {
                if (activeJob === job) {
                    activeJob = null
                    _state.update { it.copy(busy = false) }
                }
            }
        }
        job.start()
        return true
    }

    private suspend fun fetchTabsSafely(): List<SessionBrowserTab>? =
        try {
            api.fetchTabs()
        } catch (e: TimeoutCancellationException) {
            currentCoroutineContext().ensureActive()
            null
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            null
        }

    private fun formatRpcError(error: HostRpcException): String =
        if (error.code == "unknown_method") {
            unknownMethodMessage()
        } else {
            error.message.takeIf { it.isNotBlank() } ?: fallbackErrorMessage()
        }

    private fun formatThrowableError(error: Throwable): String =
        error.message?.takeIf { it.isNotBlank() } ?: fallbackErrorMessage()
}
