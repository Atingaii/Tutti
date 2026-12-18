// Adapted from https://github.com/KettuAI/android/tree/v0.0.36
package sh.kettu.kit.remote

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.str
import java.util.concurrent.atomic.AtomicInteger

// Independent client Data Lane (`Noise_IK` + `hello.role = "data"` + `StreamMux`) with strict
// relay policy enforcement (`NO_OFFICIAL` for Remote Desktop), automatic direct LAN/VPN &
// self-hosted relay dialing, WebRTC P2P (`kettu-data`) fallback, keepalive, and 60s idle close.

/**
 * Thread-safe Noise-encrypted transport adapter for [StreamMux].
 * Seals and writes frames atomically under a lock so Noise send nonces stay strictly ordered
 * across concurrent streams while the receive loop decrypts independently using its own [NoiseChannel].
 */
class NoiseStreamMuxTransport(
    private val transport: Transport,
    private val sendChannel: NoiseChannel,
) : StreamMuxTransport {
    private val sendLock = Any()
    private var closed: Boolean = false

    override fun sendJson(message: DataLaneControlMessage) {
        sendRawJson(message.toJson())
    }

    fun sendRawJson(value: JsonElement) {
        send(NoiseChannel.Message.Json(value))
    }

    override fun sendBytes(stream: UInt, data: ByteArray) {
        send(NoiseChannel.Message.Bytes(stream, data))
    }

    override fun bufferedBytes(): Int =
        (transport as? DataChannelTransport)?.bufferedBytes ?: 0

    override suspend fun drained(below: Int) {
        transport.drained(below)
    }

    internal fun markClosed() {
        synchronized(sendLock) { closed = true }
    }

    private fun send(message: NoiseChannel.Message) {
        synchronized(sendLock) {
            if (closed) throw TransportException(TransportException.Reason.CLOSED, "Data lane transport closed")
            val frames = sendChannel.seal(message)
            for (frame in frames) {
                transport.send(frame)
            }
        }
    }
}

/** Active client-side independent Data Lane (`role: "data"`). */
class ClientDataLane(
    private val transport: Transport,
    sendChannel: NoiseChannel,
    receiveChannel: NoiseChannel,
    val routeKind: DataLaneRouteKind,
    val welcomeVersion: Int,
    val welcomeFeatures: Set<String>,
    private val idleTimeoutMs: Long = DataLaneConstants.IDLE_TIMEOUT_MS,
    private val quietIntervalMs: Long = 10_000L,
    private val answerTimeoutMs: Long = 5_000L,
    private val nowMonotonicMs: () -> Long = { System.nanoTime() / 1_000_000L },
    private val onEnded: (() -> Unit)? = null,
) {
    /** Stage reported while dialing a new Data Lane. */
    enum class DialStage {
        DIALING_DIRECT,
        PUNCHING_P2P,
    }

    private val lock = Any()
    private val muxTransport = NoiseStreamMuxTransport(transport = transport, sendChannel = sendChannel)
    private var _closed: Boolean = false
    private var _closingReason: ClosingReason? = null
    private var heardAtMs: Long = nowMonotonicMs()
    private var pingedAtMs: Long? = null
    private var idleTimerJob: Job? = null
    private var keepaliveJob: Job? = null
    private var readJob: Job? = null

    val mux: StreamMux = StreamMux(
        role = StreamMuxRole.INITIATOR,
        transport = muxTransport,
        onActiveCountChange = { count -> handleActiveCountChange(count) },
    )

    init {
        val reader = dataLaneScope.launch {
            readLoop(receiveChannel)
        }
        synchronized(lock) { readJob = reader }

        if (welcomeVersion >= KEEPALIVE_VERSION) {
            startKeepalive()
        }
        armIdleTimerIfNeeded()
    }

    val isClosed: Boolean
        get() = synchronized(lock) { _closed }

    val activeStreams: Int
        get() = mux.activeCount

    val closingReason: ClosingReason?
        get() = synchronized(lock) { _closingReason }

    /** Opens a logical stream over this Data Lane. */
    suspend fun openStream(
        target: LaneTarget,
        initWindow: Int? = null,
        meta: JsonObject? = null,
        timeoutMs: Long = DataLaneConstants.DEFAULT_OPEN_TIMEOUT_MS,
    ): MuxStream {
        if (isClosed) {
            throw HostRpcException("unavailable", "Data lane is closed")
        }
        return mux.openStream(target = target, initWindow = initWindow, meta = meta, timeoutMs = timeoutMs)
    }

    /** Closes the Data Lane, cancelling all streams and tearing down the underlying transport. */
    fun close() {
        end()
    }

    // ==================== Read loop, Keepalive & Idle Cleanup ====================

    private suspend fun readLoop(receiveChannel: NoiseChannel) {
        while (!isClosed) {
            val frame = try {
                transport.receive()
            } catch (_: Throwable) {
                break
            }
            synchronized(lock) {
                heardAtMs = nowMonotonicMs()
                pingedAtMs = null
            }
            val message = try {
                receiveChannel.open(frame)
            } catch (_: Throwable) {
                break
            }
            when (message) {
                is NoiseChannel.Message.Bytes -> mux.handleBytes(message.stream, message.data)
                is NoiseChannel.Message.Json -> handleInboundJson(message.value)
                null -> continue
            }
        }
        end()
    }

    private fun handleInboundJson(value: JsonElement) {
        when (value.str("type")) {
            "ping" -> runCatching { muxTransport.sendRawJson(pongMessage()) }
            "pong" -> Unit
            "closing" -> {
                val reason = ClosingReason.fromRawValue(value.str("reason"))
                synchronized(lock) { _closingReason = reason }
                end()
            }
            else -> mux.handleJson(value)
        }
    }

    private fun startKeepalive() {
        val job = dataLaneScope.launch {
            while (true) {
                delay(1_000L)
                if (isClosed) return@launch
                val now = nowMonotonicMs()
                val action = synchronized(lock) {
                    if (_closed) return@synchronized 0
                    val pinged = pingedAtMs
                    when {
                        pinged != null && heardAtMs < pinged ->
                            if ((now - pinged) >= answerTimeoutMs) 2 else 0
                        (now - heardAtMs) >= quietIntervalMs -> {
                            pingedAtMs = now
                            1
                        }
                        else -> 0
                    }
                }
                when (action) {
                    1 -> {
                        val ok = runCatching { muxTransport.sendRawJson(pingMessage()) }.isSuccess
                        if (!ok) {
                            end()
                            return@launch
                        }
                    }
                    2 -> {
                        end()
                        return@launch
                    }
                }
            }
        }
        val cancelNow = synchronized(lock) {
            if (_closed) true else {
                keepaliveJob = job
                false
            }
        }
        if (cancelNow) job.cancel()
    }

    private fun handleActiveCountChange(count: Int) {
        if (isClosed) return
        if (count > 0) {
            cancelIdleTimer()
        } else {
            armIdleTimerIfNeeded()
        }
    }

    private fun armIdleTimerIfNeeded() {
        val timer = dataLaneScope.launch {
            delay(idleTimeoutMs)
            if (!isClosed && mux.activeCount == 0) {
                end()
            }
        }
        val replaced = synchronized(lock) {
            if (_closed || idleTimerJob != null || mux.activeCount != 0) {
                timer
            } else {
                idleTimerJob = timer
                null
            }
        }
        replaced?.cancel()
    }

    private fun cancelIdleTimer() {
        val timer = synchronized(lock) {
            val t = idleTimerJob
            idleTimerJob = null
            t
        }
        timer?.cancel()
    }

    private fun end() {
        val teardown = synchronized(lock) {
            if (_closed) return@synchronized null
            _closed = true
            val info = Teardown(_closingReason, idleTimerJob, keepaliveJob, readJob)
            idleTimerJob = null
            keepaliveJob = null
            readJob = null
            info
        } ?: return

        teardown.idle?.cancel()
        teardown.keepalive?.cancel()
        teardown.read?.cancel()
        muxTransport.markClosed()
        val code = if (teardown.reason == ClosingReason.REMOVED || teardown.reason == ClosingReason.OTHER_ACCOUNT) {
            "forbidden"
        } else {
            "unavailable"
        }
        val msg = teardown.reason?.let { "Data lane closed by host (${it.rawValue})" } ?: "Data lane closed"
        mux.close(HostRpcException(code, msg))
        runCatching { transport.close() }
        runCatching { onEnded?.invoke() }
    }

    private data class Teardown(
        val reason: ClosingReason?,
        val idle: Job?,
        val keepalive: Job?,
        val read: Job?,
    )

    companion object {
        /**
         * Runs a `Noise_IK` handshake + `hello { role: "data" }` + `welcome` over an already-connected [transport].
         */
        suspend fun handshake(
            transport: Transport,
            hostKey: ByteArray,
            deviceKey: NoiseKeyPair,
            client: ClientInfo,
            routeKind: DataLaneRouteKind,
            p2pFeature: Boolean = true,
            welcomeTimeoutMs: Long = DataLaneConstants.WELCOME_TIMEOUT_MS,
            idleTimeoutMs: Long = DataLaneConstants.IDLE_TIMEOUT_MS,
            onEnded: (() -> Unit)? = null,
        ): ClientDataLane {
            val deadline = dataLaneScope.launch {
                delay(welcomeTimeoutMs)
                runCatching { transport.close() }
            }
            try {
                val handshake = NoiseHandshake(
                    pattern = NoisePattern.IK,
                    role = NoiseHandshake.Role.Initiator(hostKey),
                    staticKey = deviceKey,
                )
                transport.send(handshake.writeMessage())
                val reply = transport.receive()
                handshake.readMessage(reply)
                val ciphers = handshake.split()

                // Independent NoiseChannel wrappers sharing separate send/receive cipher states.
                val sendChannel = NoiseChannel(ciphers)
                val receiveChannel = NoiseChannel(ciphers)
                val hello = helloMessage(
                    client = client,
                    role = HelloRole.DATA,
                    p2p = p2pFeature,
                )
                for (frame in sendChannel.seal(NoiseChannel.Message.Json(hello))) {
                    transport.send(frame)
                }

                while (true) {
                    currentCoroutineContext().ensureActive()
                    val msg = receiveChannel.open(transport.receive()) as? NoiseChannel.Message.Json ?: continue
                    val value = msg.value
                    val welcome = Welcome.fromJson(value)
                    if (welcome != null) {
                        if (DATA_LANE_FEATURE !in welcome.features) {
                            transport.close()
                            throw HostRpcException("unavailable", "Host does not support binary data lanes")
                        }
                        return ClientDataLane(
                            transport = transport,
                            sendChannel = sendChannel,
                            receiveChannel = receiveChannel,
                            routeKind = routeKind,
                            welcomeVersion = welcome.version,
                            welcomeFeatures = welcome.features,
                            idleTimeoutMs = idleTimeoutMs,
                            onEnded = onEnded,
                        )
                    }
                    when (value.str("type")) {
                        "closing" -> {
                            val reason = ClosingReason.fromRawValue(value.str("reason"))
                            transport.close()
                            val code = if (reason == ClosingReason.REMOVED || reason == ClosingReason.OTHER_ACCOUNT) {
                                "forbidden"
                            } else {
                                "host_offline"
                            }
                            val text = reason?.let { "Host closed data lane (${it.rawValue})" } ?: "Host closed data lane"
                            throw HostRpcException(code, text)
                        }
                        "ping" -> {
                            for (frame in sendChannel.seal(NoiseChannel.Message.Json(pongMessage()))) {
                                transport.send(frame)
                            }
                        }
                        "pong" -> continue
                        else -> {
                            transport.close()
                            throw HostRpcException("unavailable", "Unexpected message before data lane welcome")
                        }
                    }
                }
            } catch (e: Throwable) {
                runCatching { transport.close() }
                throw e
            } finally {
                deadline.cancel()
            }
        }

        // Include the encrypted welcome in the deadline. A connected ICE socket may still stall.
        internal suspend fun <T : Any> tryWorkspacePeer(
            timeoutMs: Long = 2500L,
            onTimeout: () -> Unit = {},
            open: suspend () -> T,
        ): T? = try {
            withTimeoutOrNull(timeoutMs) { open() } ?: run {
                onTimeout()
                null
            }
        } catch (e: CancellationException) {
            throw e
        } catch (_: LinkageError) {
            null
        } catch (_: Exception) {
            currentCoroutineContext().ensureActive()
            null
        }

        suspend fun workspaceFile(via: RemoteChannel): ClientDataLane? {
            val ctx = via.dataLaneContext()
            val access = ctx.relay ?: return null
            val host = ctx.host.relay ?: return null
            val regions = access.regions?.takeIf { it.workspace } ?: return null
            if (!ctx.isConnected || !access.allowed() || !access.isSignedIn() || access.main !in host.urls) return null
            if (ctx.supportsP2p) {
                val key = ctx.deviceKey()
                tryWorkspacePeer(onTimeout = via::peerTimedOut) {
                    handshake(via.openP2pDataTransport(), ctx.host.publicKey, key, ctx.client, DataLaneRouteKind.P2P)
                }?.let { return it }
            }
            currentCoroutineContext().ensureActive()
            var token=access.token(null)?:return null
            for(attempt in 0..1){
                val endpoints=regions.workspaceEndpoints(host.id,token,null,null,bulk=true)
                if(endpoints.isEmpty())return null
                val dial=RelayDial.dial(relays=endpoints,id=host.id,token=token,timeoutMs=7000L,
                    mode=RelayRoutingMode.PRIORITY,open=access.open)
                if(dial is RelayDialResult.Joined){
                    val kind=if(dial.relay==access.main)DataLaneRouteKind.MAIN_RELAY else DataLaneRouteKind.OFFICIAL_RELAY
                    return handshake(RelayTransport(dial.socket),ctx.host.publicKey,ctx.deviceKey(),ctx.client,kind)
                }
                if(attempt==1 || (dial !is RelayDialResult.Forbidden &&
                    (dial !is RelayDialResult.Refused || dial.refusal!=RelayRefusal.UNAUTHORIZED)))return null
                token=access.token(token)?:return null
            }
            return null
        }

        /**
         * Dials an independent `role: "data"` lane to the host of [via], strictly enforcing [policy].
         *
         * For Remote Desktop policies ([DataLaneRelayPolicy.NO_COMMUNITY] / [DataLaneRelayPolicy.NO_OFFICIAL]),
         * enforces strict staged order:
         * 1. Direct LAN/VPN addresses
         * 2. WebRTC P2P NAT Traversal (`kettu-data`)
         * 3. Permitted relays in effective chain order (`own-relay` & paid `official-relay` ONLY under
         *    `NO_COMMUNITY`; `own-relay` ONLY under `NO_OFFICIAL`; strictly excluding `community-relay`
         *    and `main-relay`, and never sending Kettu tokens to self-hosted relays).
         */
        suspend fun dial(
            via: RemoteChannel,
            policy: DataLaneRelayPolicy = DataLaneRelayPolicy.NO_COMMUNITY,
            bypassP2pBackoff: Boolean = false,
            timeoutMs: Long = 10_000L,
            onStage: ((DialStage) -> Unit)? = null,
            onEnded: (() -> Unit)? = null,
        ): ClientDataLane {
            val ctx = via.dataLaneContext()
            val key = ctx.deviceKey()
            val hostKey = ctx.host.publicKey

            val mainOrigin = ctx.relay?.main ?: Relay.MAIN
            val hostRelay = ctx.host.relay
            val relaySelection = resolveDataLaneRelays(ctx = ctx, policy = policy, mainOrigin = mainOrigin)
            val hasPermittedRelays = relaySelection.endpoints.isNotEmpty() && hostRelay != null && ctx.relay != null
            val hasBlockedCloudFallback = relaySelection.excludedBlockedRelay ||
                ctx.isOnBlockedRdRelay ||
                (policy == DataLaneRelayPolicy.NO_OFFICIAL && ctx.isOnOfficialRelay)

            // Stage 1: Direct LAN / VPN addresses first.
            if (ctx.addresses.isNotEmpty()) {
                onStage?.invoke(DialStage.DIALING_DIRECT)
                val directTimeoutMs = if (ctx.supportsP2p || hasPermittedRelays) {
                    minOf(timeoutMs, DataLaneConstants.OFFICIAL_RELAY_DIRECT_TIMEOUT_MS)
                } else {
                    timeoutMs
                }
                try {
                    val (transport, routeKind) = dialDirectTransport(
                        addresses = ctx.addresses,
                        connect = ctx.connect,
                        timeoutMs = directTimeoutMs,
                    )
                    if (!routeKind.satisfies(policy)) {
                        transport.close()
                        throw officialRelayRestrictedError(p2pReason = P2pFailureReason.UNSUPPORTED)
                    }
                    return handshake(
                        transport = transport,
                        hostKey = hostKey,
                        deviceKey = key,
                        client = ctx.client,
                        routeKind = routeKind,
                        p2pFeature = ctx.hasLocalPeers,
                        onEnded = onEnded,
                    )
                } catch (e: CancellationException) {
                    throw e
                } catch (e: HostRpcException) {
                    if (e.code == "unavailable" || e.code == "forbidden" || e.isOfficialRelayRestricted) {
                        throw e
                    }
                } catch (_: Throwable) {
                    // Direct path unreachable; proceed to Stage 2 (P2P) and Stage 3 (permitted relays).
                }
            }

            // Stage 2: WebRTC P2P NAT Traversal (`kettu-data`).
            var p2pError: HostRpcException? = null
            if (ctx.isConnected && ctx.supportsP2p) {
                try {
                    return dialP2p(
                        via = via,
                        ctx = ctx,
                        hostKey = hostKey,
                        deviceKey = key,
                        bypassBackoff = bypassP2pBackoff,
                        onStage = onStage,
                        onEnded = onEnded,
                    )
                } catch (e: CancellationException) {
                    throw e
                } catch (e: HostRpcException) {
                    if (e.code == "unavailable" || e.code == "forbidden") throw e
                    p2pError = e
                }
            }

            // Stage 3: Permitted relays in effective chain order (own / paid official-relay ONLY for RD).
            val relayAccess = ctx.relay
            if (relaySelection.endpoints.isNotEmpty() && hostRelay != null && relayAccess != null) {
                val needsToken = relaySelection.endpoints.any { it.sendsToken }
                val token: String? = if (needsToken) relayAccess.token(null) else null
                val dialList = if (token != null) {
                    relaySelection.endpoints
                } else {
                    relaySelection.endpoints.filter { !it.sendsToken }
                }
                if (dialList.isNotEmpty()) {
                    onStage?.invoke(DialStage.DIALING_DIRECT)
                    val dialRes = try {
                        RelayDial.dial(
                            relays = dialList,
                            id = hostRelay.id,
                            token = token,
                            timeoutMs = timeoutMs,
                            staggerMs = relayAccess.staggerMs,
                            mode = relaySelection.mode,
                            open = relayAccess.open,
                        )
                    } catch (e: CancellationException) {
                        throw e
                    } catch (_: Throwable) {
                        RelayDialResult.Unreachable
                    }
                    if (dialRes is RelayDialResult.Joined) {
                        val joinedEp = dialList.firstOrNull { it.origin == dialRes.relay }
                        val routeKind = classifyJoinedRelayRoute(
                            origin = dialRes.relay,
                            endpoint = joinedEp,
                            regions = relayAccess.regions,
                            mainOrigin = mainOrigin,
                        )
                        // Defense-in-depth fail-closed policy assertion.
                        if (!routeKind.satisfies(policy)) {
                            dialRes.socket.close()
                            throw officialRelayRestrictedError(p2pReason = P2pFailureReason.UNSUPPORTED)
                        }
                        val transport = RelayTransport(dialRes.socket)
                        return handshake(
                            transport = transport,
                            hostKey = hostKey,
                            deviceKey = key,
                            client = ctx.client,
                            routeKind = routeKind,
                            p2pFeature = ctx.hasLocalPeers,
                            onEnded = onEnded,
                        )
                    }
                    if (dialRes is RelayDialResult.Forbidden) {
                        throw HostRpcException("forbidden", "Relay rejected this account for data lane.")
                    }
                }
            }

            if (p2pError != null) throw p2pError
            if (hasBlockedCloudFallback) {
                throw officialRelayRestrictedError(
                    p2pReason = if (ctx.isConnected) P2pFailureReason.UNSUPPORTED else P2pFailureReason.CLOSED,
                )
            }
            throw HostRpcException("host_offline", "The host is unreachable.")
        }

        private suspend fun resolveDataLaneRelays(
            ctx: RemoteChannel.DataLaneContext,
            policy: DataLaneRelayPolicy,
            mainOrigin: String,
        ): DataLaneRelaySelection {
            val hostRelay = ctx.host.relay ?: return DataLaneRelaySelection(emptyList(), RelayRoutingMode.AUTO, false)
            val relayAccess = ctx.relay ?: return DataLaneRelaySelection(emptyList(), RelayRoutingMode.AUTO, false)
            val regions = relayAccess.regions
            if (regions != null) {
                val includeOfficial = relayAccess.allowed() && relayAccess.isSignedIn()
                val sel = regions.rankedDataLaneEndpoints(
                    hostId = ctx.host.id,
                    hostRelay = hostRelay,
                    includeOfficial = includeOfficial,
                    policy = policy,
                    routePreference = ctx.routePreference,
                )
                // Defense-in-depth filter on returned endpoints.
                val safe = sel.endpoints.filter { ep ->
                    val kind = classifyJoinedRelayRoute(ep.origin, ep, regions, mainOrigin)
                    kind.satisfies(policy)
                }
                return sel.copy(endpoints = safe)
            }
            // Without a verified region list, cloud nodes cannot be verified as paid `official`;
            // fail closed by permitting only self-hosted own relays (`sendsToken == false`).
            val ownEndpoints = ctx.ownRelays.filter { !it.sendsToken }
            val hasCloud = hostRelay.hasCloudRelays(mainOrigin)
            val excludedBlocked = hasCloud && (policy == DataLaneRelayPolicy.NO_OFFICIAL || policy == DataLaneRelayPolicy.NO_COMMUNITY)
            val mode = hostRelay.policy?.mode ?: RelayRoutingMode.AUTO
            return DataLaneRelaySelection(
                endpoints = ownEndpoints,
                mode = mode,
                excludedBlockedRelay = excludedBlocked,
            )
        }

        private fun classifyJoinedRelayRoute(
            origin: String,
            endpoint: RelayEndpoint?,
            regions: RelayRegionService?,
            mainOrigin: String,
        ): DataLaneRouteKind {
            if (endpoint != null && !endpoint.sendsToken) return DataLaneRouteKind.OWN_RELAY
            val norm = Relay.origin(origin) ?: origin
            val normMain = Relay.origin(mainOrigin) ?: mainOrigin
            if (norm == normMain) return DataLaneRouteKind.MAIN_RELAY
            if (endpoint?.group == RelayGroup.OFFICIAL) return DataLaneRouteKind.OFFICIAL_RELAY
            if (endpoint?.group == RelayGroup.COMMUNITY) return DataLaneRouteKind.COMMUNITY_RELAY
            if (regions != null) {
                return when (regions.cloudRelayTier(norm)) {
                    CloudRelayTier.OFFICIAL -> DataLaneRouteKind.OFFICIAL_RELAY
                    CloudRelayTier.COMMUNITY -> DataLaneRouteKind.COMMUNITY_RELAY
                    CloudRelayTier.MAIN -> DataLaneRouteKind.MAIN_RELAY
                }
            }
            return DataLaneRouteKind.COMMUNITY_RELAY
        }

        /** Builds the canonical fail-closed relay restriction error with optional NAT diagnostics. */
        fun officialRelayRestrictedError(
            p2pReason: P2pFailureReason? = null,
            retryAfterMs: Int? = null,
        ): HostRpcException = HostRpcException(
            code = "restricted",
            message = "Remote Desktop is not available over the Community Sponsored Pool or main relay. Connect on the same network, via VPN, peer-to-peer, Official Relay (Pro), or a self-hosted relay.",
            key = HostRpcException.OFFICIAL_RELAY_RESTRICTED_KEY,
            officialRelayRestricted = true,
            p2pReason = p2pReason,
            retryAfterMs = retryAfterMs,
        )

        private suspend fun dialP2p(
            via: RemoteChannel,
            ctx: RemoteChannel.DataLaneContext,
            hostKey: ByteArray,
            deviceKey: NoiseKeyPair,
            bypassBackoff: Boolean,
            onStage: ((DialStage) -> Unit)?,
            onEnded: (() -> Unit)?,
        ): ClientDataLane {
            if (!ctx.isConnected) {
                throw officialRelayRestrictedError(p2pReason = P2pFailureReason.CLOSED)
            }
            if (!ctx.supportsP2p) {
                throw officialRelayRestrictedError(p2pReason = P2pFailureReason.UNSUPPORTED)
            }
            onStage?.invoke(DialStage.PUNCHING_P2P)

            val transport = try {
                via.openP2pDataTransport(bypassBackoff = bypassBackoff)
            } catch (e: CancellationException) {
                throw e
            } catch (e: P2pPunchException) {
                throw officialRelayRestrictedError(p2pReason = e.reason, retryAfterMs = e.retryAfterMs)
            } catch (_: Throwable) {
                throw officialRelayRestrictedError(p2pReason = P2pFailureReason.ICE_FAILED)
            }

            return try {
                handshake(
                    transport = transport,
                    hostKey = hostKey,
                    deviceKey = deviceKey,
                    client = ctx.client,
                    routeKind = DataLaneRouteKind.P2P,
                    p2pFeature = ctx.hasLocalPeers,
                    onEnded = onEnded,
                )
            } catch (e: CancellationException) {
                transport.close()
                throw e
            } catch (e: HostRpcException) {
                transport.close()
                if (e.code == "unavailable" || e.code == "forbidden" || e.isOfficialRelayRestricted) {
                    throw e
                }
                throw officialRelayRestrictedError(p2pReason = P2pFailureReason.CLOSED)
            } catch (_: Throwable) {
                transport.close()
                throw officialRelayRestrictedError(p2pReason = P2pFailureReason.ICE_FAILED)
            }
        }

        /**
         * Races direct LAN/VPN TCP addresses concurrently and returns the fastest open transport.
         */
        private suspend fun dialDirectTransport(
            addresses: List<DirectAddress>,
            connect: suspend (DirectAddress) -> Transport,
            timeoutMs: Long,
        ): Pair<Transport, DataLaneRouteKind> {
            val total = addresses.size
            if (total <= 0) {
                throw TransportException(TransportException.Reason.CLOSED, "No direct addresses available")
            }

            val results = Channel<Pair<Transport, DataLaneRouteKind>?>(Channel.UNLIMITED) { undelivered ->
                undelivered?.first?.close()
            }
            val raceJob = SupervisorJob(currentCoroutineContext()[Job])
            val raceScope = CoroutineScope(raceJob + Dispatchers.IO)

            for (address in addresses) {
                raceScope.launch {
                    val outcome: Pair<Transport, DataLaneRouteKind>? = try {
                        val tr = connect(address)
                        if (!raceJob.isActive) {
                            tr.close()
                            null
                        } else {
                            val kind = if (isPrivateDirectHost(address.host)) {
                                DataLaneRouteKind.LAN_DIRECT
                            } else {
                                DataLaneRouteKind.DIRECT
                            }
                            tr to kind
                        }
                    } catch (_: Throwable) {
                        null
                    }
                    if (!results.trySend(outcome).isSuccess) {
                        outcome?.first?.close()
                    }
                }
            }

            var winner: Pair<Transport, DataLaneRouteKind>? = null
            var handedOff = false
            try {
                winner = withTimeoutOrNull(timeoutMs) {
                    var pending = total
                    while (pending > 0) {
                        val next = results.receive()
                        pending -= 1
                        if (next != null) return@withTimeoutOrNull next
                    }
                    null
                }
                val chosen = winner
                    ?: throw TransportException(TransportException.Reason.CLOSED, "Direct Data Lane timed out")
                currentCoroutineContext().ensureActive()
                handedOff = true
                return chosen
            } finally {
                raceJob.cancel()
                results.close()
                while (true) {
                    val late = results.tryReceive().getOrNull() ?: break
                    late.first.close()
                }
                if (!handedOff) {
                    winner?.first?.close()
                }
            }
        }
    }
}

private val dataLaneScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
