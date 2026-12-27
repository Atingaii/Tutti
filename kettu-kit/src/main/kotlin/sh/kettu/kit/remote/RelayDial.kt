// Adapted from https://github.com/KettuAI/android/tree/v0.0.36
package sh.kettu.kit.remote

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/** 中继错峰并发拨号的结果。 */
sealed class RelayDialResult {
    /** 成功接入目标主机，返回已就绪的 WebSocket 及所经中继源地址。 */
    data class Joined(val socket: RelaySocket, val relay: String) : RelayDialResult()

    /** 所有响应的中继均表明主机当前离线。 */
    data object Offline : RelayDialResult()

    /** 中继拒绝当前账号（令牌无效或与主机账号不一致）。 */
    data object Forbidden : RelayDialResult()

    /** Relay refused the connection for another reason (e.g. rate limit, timeout, malformed). */
    data class Refused(val refusal: RelayRefusal) : RelayDialResult()

    /** Pinned relay certificate SPKI fingerprint did not match the server certificate. */
    data object PinMismatch : RelayDialResult()

    /** No relay could be reached or all attempts timed out. */
    data object Unreachable : RelayDialResult()
}

/** 单次中继拨号尝试结果（供每日统计上报计数）。 */
enum class RelayAttempt {
    /** 成功与主机对接。 */
    JOINED,

    /** 无法连通该中继。 */
    UNREACHABLE,

    /** 中继已响应但未接通主机（如主机未登录）。 */
    ANSWERED,
}

/**
 * 中继错峰并发拨号器（对照 iOS `Remote/RelayDial.swift`）：
 * 按优先级依次启动各中继连接；若前一个在 [staggerMs] 内未接通或提前失败则立即启动下一个，
 * 取首个返回 `joined` 的连接并取消关闭其余所有尝试。
 */
object RelayDial {
    private sealed class DialEvent {
        data class Joined(val socket: RelaySocket, val relay: String, val attemptId: Int) : DialEvent()
        data class Settled(
            val refusal: RelayRefusal?,
            val outcome: RelayAttempt?,
            val pinMismatch: Boolean = false,
            val sendsToken: Boolean = true,
            val tierIndex: Int = -1,
            val attemptId: Int = -1,
        ) : DialEvent()
        data class Stagger(val marker: Int) : DialEvent()
        data object Timeout : DialEvent()
    }

    private fun isPinFailure(pin: String?, error: Throwable?): Boolean {
        if (pin == null) return false
        var current: Throwable? = error
        var depth = 0
        while (current != null && depth < 12) {
            if (current is java.security.cert.CertificateException ||
                current is javax.net.ssl.SSLPeerUnverifiedException ||
                current is javax.net.ssl.SSLHandshakeException
            ) {
                return true
            }
            current = current.cause
            depth++
        }
        return false
    }

    private fun refusalFromHttpStatus(status: Int?): RelayRefusal? = when (status) {
        401 -> RelayRefusal.UNAUTHORIZED
        403 -> RelayRefusal.FORBIDDEN
        404 -> RelayRefusal.OFFLINE
        408 -> RelayRefusal.TIMEOUT
        429 -> RelayRefusal.TOO_MANY
        else -> null
    }

    suspend fun dial(
        relays: List<RelayEndpoint>,
        id: String,
        token: String?,
        timeoutMs: Long,
        staggerMs: Long = Relay.STAGGER_MS,
        mode: RelayRoutingMode = RelayRoutingMode.AUTO,
        tierStaggerMs: Long = Relay.PRIORITY_TIER_STAGGER_MS,
        isCoolingDown: (origin: String) -> Boolean = { false },
        open: (url: String, pin: String?) -> RelaySocket = { url, pin -> OkHttpRelaySocket(url, pin) },
        attempted: (origin: String, attempt: RelayAttempt) -> Unit = { _, _ -> },
    ): RelayDialResult {
        if (relays.isEmpty()) return RelayDialResult.Unreachable

        val priorityTiers: List<List<RelayEndpoint>>? = if (mode == RelayRoutingMode.PRIORITY) {
            buildPriorityTiers(relays, isCoolingDown)
        } else {
            null
        }

        var completedResult: RelayDialResult? = null
        try {
            coroutineScope {
                val events = Channel<DialEvent>(Channel.UNLIMITED) { undelivered ->
                    if (undelivered is DialEvent.Joined) {
                        undelivered.socket.close()
                    }
                }
                val jobs = ArrayList<Job>()
                var nextAttemptId = 0
                val inFlight = LinkedHashMap<Int, String>()
                var nextIndex = 0
                var nextTierIdx = 0
                var frontierTierIdx = -1
                var frontierRemaining = 0
                var unsettled = if (priorityTiers != null) priorityTiers.sumOf { it.size } else relays.size
                val officialRefusals = ArrayList<RelayRefusal>()
                val ownRefusals = ArrayList<RelayRefusal>()
                var sawPinMismatch = false

                fun verdict(): RelayDialResult {
                    if (RelayRefusal.FORBIDDEN in officialRefusals) return RelayDialResult.Forbidden
                    if (RelayRefusal.UNAUTHORIZED in officialRefusals) {
                        return RelayDialResult.Refused(RelayRefusal.UNAUTHORIZED)
                    }
                    val allRefusals = officialRefusals + ownRefusals
                    val other = allRefusals.firstOrNull {
                        it != RelayRefusal.OFFLINE && it != RelayRefusal.FORBIDDEN && it != RelayRefusal.UNAUTHORIZED
                    }
                    if (other != null) return RelayDialResult.Refused(other)
                    if (RelayRefusal.OFFLINE in allRefusals) return RelayDialResult.Offline
                    if (ownRefusals.isNotEmpty()) return RelayDialResult.Unreachable
                    if (sawPinMismatch) return RelayDialResult.PinMismatch
                    return RelayDialResult.Unreachable
                }

                fun launchAttempt(endpoint: RelayEndpoint, tierIndex: Int = -1): Job {
                    val attemptId = nextAttemptId++
                    inFlight[attemptId] = endpoint.origin
                    return launch {
                        val relayOrigin = endpoint.origin
                        val url = Relay.socketUrl(relayOrigin, Relay.connectPath(id))
                        val socket = if (url != null) {
                            try {
                                open(url, endpoint.pin)
                            } catch (_: Throwable) {
                                null
                            }
                        } else {
                            null
                        }
                        if (socket == null) {
                            val outcome = if (currentCoroutineContext().isActive) RelayAttempt.UNREACHABLE else null
                            events.trySend(
                                DialEvent.Settled(
                                    null,
                                    outcome = outcome,
                                    sendsToken = endpoint.sendsToken,
                                    tierIndex = tierIndex,
                                    attemptId = attemptId,
                                ),
                            )
                            return@launch
                        }
                        try {
                            currentCoroutineContext().ensureActive()
                            socket.open()
                            currentCoroutineContext().ensureActive()
                            // Security invariant: NEVER send Kettu tokens to self-hosted relays (`sendsToken == false`).
                            val effectiveToken = endpoint.credential(token)
                            socket.send(RelaySocketMessage.Text(Relay.connectMessage(effectiveToken)))
                        } catch (e: CancellationException) {
                            socket.close()
                            throw e
                        } catch (e: RelaySocketClosedException) {
                            socket.close()
                            val httpRefusal = refusalFromHttpStatus(e.httpStatus)
                            val active = currentCoroutineContext().isActive
                            if (httpRefusal != null) {
                                events.trySend(
                                    DialEvent.Settled(
                                        httpRefusal,
                                        outcome = if (active) RelayAttempt.ANSWERED else null,
                                        sendsToken = endpoint.sendsToken,
                                        tierIndex = tierIndex,
                                        attemptId = attemptId,
                                    ),
                                )
                            } else {
                                events.trySend(
                                    DialEvent.Settled(
                                        null,
                                        outcome = if (active) RelayAttempt.UNREACHABLE else null,
                                        pinMismatch = isPinFailure(endpoint.pin, e),
                                        sendsToken = endpoint.sendsToken,
                                        tierIndex = tierIndex,
                                        attemptId = attemptId,
                                    ),
                                )
                            }
                            return@launch
                        } catch (e: Throwable) {
                            socket.close()
                            val outcome = if (currentCoroutineContext().isActive) RelayAttempt.UNREACHABLE else null
                            events.trySend(
                                DialEvent.Settled(
                                    null,
                                    outcome = outcome,
                                    pinMismatch = isPinFailure(endpoint.pin, e),
                                    sendsToken = endpoint.sendsToken,
                                    tierIndex = tierIndex,
                                    attemptId = attemptId,
                                ),
                            )
                            return@launch
                        }
                        try {
                            while (true) {
                                currentCoroutineContext().ensureActive()
                                val msg = socket.receive()
                                if (msg is RelaySocketMessage.Text && Relay.isJoined(msg.text)) {
                                    if (!events.trySend(DialEvent.Joined(socket, relayOrigin, attemptId)).isSuccess) {
                                        socket.close()
                                    }
                                    return@launch
                                }
                            }
                        } catch (e: CancellationException) {
                            socket.close()
                            throw e
                        } catch (e: RelaySocketClosedException) {
                            socket.close()
                            val httpRefusal = refusalFromHttpStatus(e.httpStatus)
                            val active = currentCoroutineContext().isActive
                            if (e.code == null && e.cause != null && httpRefusal == null) {
                                // A transport failure without a WebSocket close code means the network
                                // dropped, not that the relay reported the computer as offline.
                                events.trySend(
                                    DialEvent.Settled(
                                        null,
                                        outcome = if (active) RelayAttempt.UNREACHABLE else null,
                                        pinMismatch = isPinFailure(endpoint.pin, e),
                                        sendsToken = endpoint.sendsToken,
                                        tierIndex = tierIndex,
                                        attemptId = attemptId,
                                    ),
                                )
                            } else {
                                val refusal = RelayRefusal.fromCloseCode(e.code) ?: httpRefusal ?: RelayRefusal.OFFLINE
                                events.trySend(
                                    DialEvent.Settled(
                                        refusal,
                                        outcome = if (active) RelayAttempt.ANSWERED else null,
                                        sendsToken = endpoint.sendsToken,
                                        tierIndex = tierIndex,
                                        attemptId = attemptId,
                                    ),
                                )
                            }
                        } catch (e: Throwable) {
                            socket.close()
                            val outcome = if (currentCoroutineContext().isActive) RelayAttempt.UNREACHABLE else null
                            events.trySend(
                                DialEvent.Settled(
                                    null,
                                    outcome = outcome,
                                    pinMismatch = isPinFailure(endpoint.pin, e),
                                    sendsToken = endpoint.sendsToken,
                                    tierIndex = tierIndex,
                                    attemptId = attemptId,
                                ),
                            )
                        }
                    }
                }

                fun startNextAuto() {
                    if (nextIndex >= relays.size) return
                    val endpoint = relays[nextIndex++]
                    val startedCount = nextIndex
                    jobs.add(launchAttempt(endpoint))
                    if (nextIndex < relays.size) {
                        jobs.add(launch {
                            delay(staggerMs)
                            events.trySend(DialEvent.Stagger(startedCount))
                        })
                    }
                }

                fun startNextTier() {
                    val tiers = priorityTiers ?: return
                    if (nextTierIdx >= tiers.size) return
                    val tierIdx = nextTierIdx++
                    val tierEndpoints = tiers[tierIdx]
                    frontierTierIdx = tierIdx
                    frontierRemaining = tierEndpoints.size
                    for (endpoint in tierEndpoints) {
                        jobs.add(launchAttempt(endpoint, tierIndex = tierIdx))
                    }
                    if (nextTierIdx < tiers.size) {
                        jobs.add(launch {
                            delay(tierStaggerMs)
                            events.trySend(DialEvent.Stagger(tierIdx))
                        })
                    }
                }

                jobs.add(launch {
                    delay(timeoutMs)
                    events.trySend(DialEvent.Timeout)
                })
                if (priorityTiers != null) {
                    startNextTier()
                } else {
                    startNextAuto()
                }

                var chosen: RelayDialResult? = null
                try {
                    while (chosen == null) {
                        when (val event = events.receive()) {
                            is DialEvent.Joined -> {
                                if (inFlight.remove(event.attemptId) != null) {
                                    attempted(event.relay, RelayAttempt.JOINED)
                                }
                                chosen = RelayDialResult.Joined(event.socket, event.relay)
                                completedResult = chosen
                            }
                            is DialEvent.Settled -> {
                                val origin = inFlight.remove(event.attemptId)
                                if (origin != null && event.outcome != null) {
                                    attempted(origin, event.outcome)
                                }
                                unsettled -= 1
                                if (event.refusal != null) {
                                    if (event.sendsToken) {
                                        officialRefusals.add(event.refusal)
                                    } else {
                                        ownRefusals.add(event.refusal)
                                    }
                                }
                                if (event.pinMismatch) sawPinMismatch = true
                                if (unsettled == 0) {
                                    chosen = verdict()
                                } else if (priorityTiers != null) {
                                    if (event.tierIndex == frontierTierIdx) {
                                        frontierRemaining -= 1
                                        if (frontierRemaining <= 0) {
                                            // Entire frontier tier explicitly failed/refused: advance at 0 ms!
                                            startNextTier()
                                        }
                                    }
                                } else {
                                    // Previous attempt failed; start the next relay immediately.
                                    startNextAuto()
                                }
                            }
                            is DialEvent.Stagger -> {
                                if (priorityTiers != null) {
                                    if (event.marker == frontierTierIdx) {
                                        startNextTier()
                                    }
                                } else if (event.marker == nextIndex) {
                                    startNextAuto()
                                }
                            }
                            DialEvent.Timeout -> {
                                // Started relays that never answered still count as failed on round
                                // timeout, so the next round moves past them instead of repeating them.
                                if (currentCoroutineContext().isActive) {
                                    for (origin in inFlight.values.toList()) {
                                        attempted(origin, RelayAttempt.UNREACHABLE)
                                    }
                                    inFlight.clear()
                                }
                                chosen = verdict()
                            }
                        }
                    }
                } finally {
                    for (job in jobs) job.cancel()
                    events.close()
                    // 清理在取消窗口内迟到但已接通的其他连接，避免泄露套接字。
                    while (true) {
                        val leftover = events.tryReceive().getOrNull() ?: break
                        if (leftover is DialEvent.Joined) {
                            leftover.socket.close()
                        }
                    }
                }
                completedResult = chosen ?: verdict()
            }
        } catch (e: CancellationException) {
            (completedResult as? RelayDialResult.Joined)?.socket?.close()
            throw e
        }
        return completedResult ?: RelayDialResult.Unreachable
    }

    /**
     * Groups endpoints into priority tiers for [RelayRoutingMode.PRIORITY]:
     * healthy endpoints grouped by ascending `tier` first, followed by cooling-down/drained
     * endpoints grouped by ascending `tier`, so unhealthy higher tiers never delay healthy failover.
     */
    private fun buildPriorityTiers(
        relays: List<RelayEndpoint>,
        isCoolingDown: (String) -> Boolean,
    ): List<List<RelayEndpoint>> {
        val healthy = LinkedHashMap<Int, MutableList<RelayEndpoint>>()
        val deferred = LinkedHashMap<Int, MutableList<RelayEndpoint>>()
        relays.forEachIndexed { idx, ep ->
            val tierKey = ep.tier ?: idx
            val cooling = ep.coolingDown || isCoolingDown(ep.origin)
            val target = if (cooling) deferred else healthy
            target.getOrPut(tierKey) { ArrayList() }.add(ep)
        }
        val out = ArrayList<List<RelayEndpoint>>(healthy.size + deferred.size)
        for (key in healthy.keys.sorted()) {
            out.add(healthy.getValue(key))
        }
        for (key in deferred.keys.sorted()) {
            out.add(deferred.getValue(key))
        }
        return out
    }
}

/**
 * 封装已 `joined` 的中继 [RelaySocket] 为 [Transport]：
 * 透传二进制 Noise 帧，跳过中继自身文本消息（如 `pong`），收到 `drain` 时回调 [onDrained]。
 */
class RelayTransport(
    private val socket: RelaySocket,
    private val onDrained: () -> Unit = {},
) : Transport {
    override fun send(message: ByteArray) {
        if (message.size > MAX_NOISE_MESSAGE) {
            throw TransportException(TransportException.Reason.TOO_LONG, "Noise 消息超过 65535 字节")
        }
        socket.send(RelaySocketMessage.Data(message))
    }

    override suspend fun receive(): ByteArray {
        while (true) {
            val msg = try {
                socket.receive()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                throw TransportException(TransportException.Reason.CLOSED, "中继连接已关闭", e)
            }
            when (msg) {
                is RelaySocketMessage.Text -> {
                    if (Relay.isDrain(msg.text)) onDrained()
                }
                is RelaySocketMessage.Data -> {
                    if (msg.data.size > MAX_NOISE_MESSAGE) {
                        socket.close()
                        throw TransportException(TransportException.Reason.TOO_LONG, "中继二进制消息超过 65535 字节")
                    }
                    return msg.data
                }
            }
        }
    }

    override fun close() {
        socket.close()
    }

    override suspend fun drained(below: Int) {
        socket.drained(below)
    }
}
