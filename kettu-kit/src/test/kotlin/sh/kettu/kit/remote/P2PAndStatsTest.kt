package sh.kettu.kit.remote

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.arr
import sh.kettu.kit.core.int
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.core.obj
import sh.kettu.kit.core.str
import java.time.Instant
import java.time.ZoneOffset
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicInteger

class P2PAndStatsTest {
    @Test
    fun `workspace peer failures and timeouts release the lane to the relay`() = runBlocking {
        assertEquals("direct", ClientDataLane.tryWorkspacePeer { "direct" })
        assertNull(ClientDataLane.tryWorkspacePeer<String> { throw UnsatisfiedLinkError("unsupported ABI") })
        assertNull(ClientDataLane.tryWorkspacePeer<String> { throw IllegalStateException("no welcome") })
        assertNull(ClientDataLane.tryWorkspacePeer(20L) { delay(250L); "late" })
        assertThrows(java.util.concurrent.CancellationException::class.java) {
            runBlocking {
                ClientDataLane.tryWorkspacePeer<String> { throw java.util.concurrent.CancellationException() }
            }
        }
        Unit
    }



    // ==================== SDP, Candidate, STUN & NAT Diagnostics ====================

    @Test
    fun `SDP validator requires single m=application section and rejects media or oversized SDPs`() {
        val validSdp = "v=0\r\no=- 1 2 IN IP4 127.0.0.1\r\ns=-\r\nt=0 0\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\nc=IN IP4 0.0.0.0\r\n"
        assertTrue(P2PValidation.onlyDataSection(validSdp))

        // Reject audio or video media sections.
        assertFalse(P2PValidation.onlyDataSection(validSdp + "m=audio 9 UDP/TLS/RTP/SAVPF 111\r\n"))
        assertFalse(P2PValidation.onlyDataSection(validSdp + "m=video 9 UDP/TLS/RTP/SAVPF 96\r\n"))

        // Reject duplicate m=application sections.
        assertFalse(P2PValidation.onlyDataSection(validSdp + "m=application 10 UDP/DTLS/SCTP webrtc-datachannel\r\n"))

        // Reject empty or missing m=application.
        assertFalse(P2PValidation.onlyDataSection(""))
        assertFalse(P2PValidation.onlyDataSection("v=0\r\ns=-\r\n"))

        // Enforce 16 KiB UTF-8 byte ceiling.
        val exactLimit = validSdp + "a=pad:" + "x".repeat(P2PConstants.MAX_SDP_BYTES - validSdp.length - 6)
        assertEquals(P2PConstants.MAX_SDP_BYTES, exactLimit.toByteArray(Charsets.UTF_8).size)
        assertTrue(P2PValidation.onlyDataSection(exactLimit))
        assertFalse(P2PValidation.onlyDataSection(exactLimit + "x"))
    }

    @Test
    fun `P2pMessage parser validates signaling types, ids, SDP, and candidate byte limits`() {
        val validSdp = "v=0\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\n"
        val offer = P2pMessage.fromJson(P2pMessage.Offer("abc_123-XYZ", validSdp).toJson())
        assertEquals(P2pMessage.Offer("abc_123-XYZ", validSdp), offer)

        val answer = P2pMessage.fromJson(P2pMessage.Answer("abc_123-XYZ", validSdp).toJson())
        assertEquals(P2pMessage.Answer("abc_123-XYZ", validSdp), answer)

        val cand = P2pMessage.fromJson(P2pMessage.Candidate("abc_123-XYZ", "candidate:1 1 udp 2122260223 192.168.1.5 50000 typ host", "0").toJson())
        assertTrue(cand is P2pMessage.Candidate)

        val close = P2pMessage.fromJson(P2pMessage.Close("abc_123-XYZ", P2pFailureReason.SYMMETRIC_NAT).toJson())
        assertEquals(P2pMessage.Close("abc_123-XYZ", P2pFailureReason.SYMMETRIC_NAT), close)

        // Reject candidate exceeding 512 bytes.
        val hugeCand = "candidate:" + "a".repeat(P2PConstants.MAX_CANDIDATE_BYTES)
        assertNull(P2pMessage.fromJson(jsonObj("type" to "p2p.candidate", "id" to "ok", "candidate" to hugeCand, "mid" to "0")))

        // Reject unsafe id or audio SDP.
        assertNull(P2pMessage.fromJson(jsonObj("type" to "p2p.offer", "id" to "bad id!", "sdp" to validSdp)))
        assertNull(P2pMessage.fromJson(jsonObj("type" to "p2p.offer", "id" to "ok", "sdp" to "v=0\r\nm=video 9 RTP/AVP 96\r\n")))
    }

    @Test
    fun `STUN selector normalizes bare host-port, strips all TURN servers, and mixes IPv4 and IPv6`() {
        assertEquals("stun:stun1.example.com:3478", P2PValidation.normalizeStunUrl("stun1.example.com:3478"))
        assertEquals("stun:[2001:db8::1]:3478", P2PValidation.normalizeStunUrl("[2001:db8::1]:3478"))
        assertEquals("stuns:stun2.example.com:5349", P2PValidation.normalizeStunUrl("STUNS:stun2.example.com:5349"))

        // Strictly reject TURN / TURNS / non-STUN schemes and credentials.
        assertNull(P2PValidation.normalizeStunUrl("turn:relay.example.com:3478"))
        assertNull(P2PValidation.normalizeStunUrl("turns:relay.example.com:5349"))
        assertNull(P2PValidation.normalizeStunUrl("https://relay.example.com"))
        assertNull(P2PValidation.normalizeStunUrl("stun:user@host.example.com:3478"))
        assertNull(P2PValidation.normalizeStunUrl("host.example.com:0"))
        assertNull(P2PValidation.normalizeStunUrl("host.example.com:70000"))

        val selected = P2PValidation.selectStunServers(
            urls = listOf(
                "turn:forbidden.example.com:3478",
                "turns:forbidden2.example.com:5349",
                "stun1.example.com:3478",
                "stun1.example.com:3478", // duplicate
                "stun2.example.com:3478",
                "stun3.example.com:3478",
                "[2001:db8::1]:3478",
            ),
            max = 3,
        )
        assertEquals(3, selected.size)
        assertTrue(selected.none { it.startsWith("turn:") || it.startsWith("turns:") })
        assertTrue(selected.any { it.contains("[2001:db8::1]") }, "Expected IPv6 STUN server to be included: $selected")
        assertEquals("stun:stun1.example.com:3478", selected[0])
    }

    @Test
    fun `multi-STUN NAT classification detects symmetric_nat, udp_blocked, and preserves fallback`() {
        // Endpoint-Dependent Mapping (two distinct external ports from the same local raddr:rport) -> SYMMETRIC_NAT
        val symmetric = listOf(
            "a=candidate:1 1 udp 2122260223 192.168.1.5 54321 typ host",
            "a=candidate:2 1 udp 1686052607 203.0.113.10 40001 typ srflx raddr 192.168.1.5 rport 54321",
            "candidate:3 1 udp 1686052606 203.0.113.10 40002 typ srflx raddr 192.168.1.5 rport 54321",
        )
        assertEquals(
            P2pFailureReason.SYMMETRIC_NAT,
            P2PValidation.diagnoseNatFromCandidates(symmetric, hadStunServers = true, fallback = P2pFailureReason.TIMEOUT),
        )

        // Zero srflx candidates while STUN servers were configured -> UDP_BLOCKED
        val hostOnly = listOf(
            "candidate:1 1 udp 2122260223 192.168.1.5 54321 typ host",
        )
        assertEquals(
            P2pFailureReason.UDP_BLOCKED,
            P2PValidation.diagnoseNatFromCandidates(hostOnly, hadStunServers = true, fallback = P2pFailureReason.TIMEOUT),
        )

        // Consistent srflx mapping across two STUN queries -> keeps fallback (TIMEOUT or ICE_FAILED)
        val coneNat = listOf(
            "candidate:2 1 udp 1686052607 203.0.113.10 40001 typ srflx raddr 192.168.1.5 rport 54321",
            "candidate:3 1 udp 1686052606 203.0.113.10 40001 typ srflx raddr 192.168.1.5 rport 54321",
        )
        assertEquals(
            P2pFailureReason.TIMEOUT,
            P2PValidation.diagnoseNatFromCandidates(coneNat, hadStunServers = true, fallback = P2pFailureReason.TIMEOUT),
        )
        assertEquals(
            P2pFailureReason.ICE_FAILED,
            P2PValidation.diagnoseNatFromCandidates(coneNat, hadStunServers = true, fallback = P2pFailureReason.ICE_FAILED),
        )

        // Candidate line normalization strips leading `a=`.
        assertEquals("candidate:1 1 udp 1 127.0.0.1 9 typ host", P2PValidation.normalizeCandidateLine("  a=candidate:1 1 udp 1 127.0.0.1 9 typ host "))
    }

    @Test
    fun `P2pBackoff escalates 15s to 30s to 60s to 120s and resets cleanly`() {
        var now = 1_000_000L
        val backoff = P2pBackoff(clockMs = { now })
        assertTrue(backoff.canAttempt())
        assertEquals(0, backoff.retryAfterMs())

        assertEquals(15_000, backoff.recordFailure(P2pFailureReason.TIMEOUT))
        assertFalse(backoff.canAttempt())
        assertEquals(15_000, backoff.retryAfterMs())

        now += 15_000L
        assertTrue(backoff.canAttempt())

        assertEquals(30_000, backoff.recordFailure(P2pFailureReason.TIMEOUT))
        assertEquals(60_000, backoff.recordFailure(P2pFailureReason.TIMEOUT))
        assertEquals(120_000, backoff.recordFailure(P2pFailureReason.TIMEOUT))
        assertEquals(120_000, backoff.recordFailure(P2pFailureReason.TIMEOUT))

        backoff.reset()
        assertTrue(backoff.canAttempt())
        assertEquals(0, backoff.retryAfterMs())

        // Rate-limited applies 2x multiplier (30s on first failure).
        assertEquals(30_000, backoff.recordFailure(P2pFailureReason.RATE_LIMITED))
        backoff.recordSuccess()
        assertTrue(backoff.canAttempt())
    }

    // ==================== In-Memory PeerOffer <-> PeerAnswers Loopback ====================

    @Test
    fun `PeerOffer and PeerAnswers complete loopback punch, transfer binary frames, and reuse PC for secondary channel`() = runBlocking {
        val bus = LoopbackPeerBus()
        val accepted = CopyOnWriteArrayList<Pair<P2pChannelLabel, DataChannelTransport>>()
        val secondChannelReady = CompletableDeferred<DataChannelTransport>()

        lateinit var answers: PeerAnswers
        lateinit var offer: PeerOffer

        answers = PeerAnswers(
            system = bus.hostSystem,
            sendMessage = { msg -> offer.signal(msg) },
            acceptChannel = { transport, label ->
                accepted.add(label to transport)
                if (label == P2pChannelLabel.CONTROL) {
                    secondChannelReady.complete(transport)
                }
            },
        )
        offer = PeerOffer(
            system = bus.clientSystem,
            label = P2pChannelLabel.DATA,
            sendMessage = { msg -> answers.signal(msg) },
        )

        val clientData = withTimeout(5_000L) { offer.waitForOpen() }
        assertTrue(offer.isReusable)
        assertEquals(1, accepted.size)
        assertEquals(P2pChannelLabel.DATA, accepted[0].first)
        val hostData = accepted[0].second

        val payload = byteArrayOf(1, 2, 3, 4, 5, 6, 7)
        clientData.send(payload)
        assertArrayEquals(payload, withTimeout(2_000L) { hostData.receive() })

        // Open secondary control channel on the exact same established PeerConnection.
        val clientControl = withTimeout(5_000L) { offer.openChannel(P2pChannelLabel.CONTROL) }
        val hostControl = withTimeout(5_000L) { secondChannelReady.await() }
        val controlBytes = "hello-secondary".toByteArray(Charsets.UTF_8)
        hostControl.send(controlBytes)
        assertArrayEquals(controlBytes, withTimeout(2_000L) { clientControl.receive() })

        clientData.close()
        clientControl.close()
        answers.close()
    }

    @Test
    fun `PeerAnswers enforces per-device rate limit and replies p2p close rate_limited`() {
        val bus = LoopbackPeerBus()
        val sent = CopyOnWriteArrayList<P2pMessage>()
        val answers = PeerAnswers(
            system = bus.hostSystem,
            maxOffersPerWindow = 2,
            rateLimitWindowMs = 60_000L,
            nowMs = { 10_000L },
            sendMessage = { sent.add(it) },
            acceptChannel = { tr, _ -> tr.close() },
        )
        val validSdp = "v=0\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\n"
        answers.signal(P2pMessage.Offer("id-1", validSdp))
        answers.signal(P2pMessage.Offer("id-2", validSdp))
        answers.signal(P2pMessage.Offer("id-3", validSdp))

        val rejected = sent.filterIsInstance<P2pMessage.Close>().firstOrNull { it.id == "id-3" }
        assertNotNull(rejected)
        assertEquals(P2pFailureReason.RATE_LIMITED, rejected!!.reason)
        answers.close()
    }

    // ==================== Signed RegionList.stun & RelayStats P2P Schema ====================

    @Test
    fun `signed RegionList parses valid STUN entries, filters TURN, and caps at MAX_STUN`() {
        val privateSeed = CryptoPrimitives.randomBytes(32)
        val publicKey = CryptoPrimitives.ed25519PublicKey(privateSeed)
        val keys = mapOf("test1" to Base64Url.encode(publicKey))

        val payloadJson = jsonObj(
            "v" to 1,
            "serial" to 42,
            "issuedAt" to 1_700_000_000_000L,
            "regions" to JsonArray(emptyList()),
            "stun" to JsonArray(
                listOf(
                    JsonPrimitive("stun1.kettu.sh:3478"),
                    JsonPrimitive("STUN1.kettu.sh:3478"), // case-insensitive dup
                    JsonPrimitive("[2001:db8::1]:3478"),
                    JsonPrimitive("turn:blocked.kettu.sh:3478"),
                    JsonPrimitive("https://not-stun.kettu.sh"),
                    JsonPrimitive("stun2.kettu.sh:3478"),
                    JsonPrimitive("stun3.kettu.sh:3478"),
                    JsonPrimitive("stun4.kettu.sh:3478"),
                    JsonPrimitive("stun5.kettu.sh:3478"),
                    JsonPrimitive("stun6.kettu.sh:3478"),
                    JsonPrimitive("stun7.kettu.sh:3478"),
                    JsonPrimitive("stun8.kettu.sh:3478"),
                    JsonPrimitive("stun9.kettu.sh:3478"),
                ),
            ),
        )
        val payloadB64 = Base64Url.encode(
            KettuJson.encodeToString(JsonObject.serializer(), payloadJson).toByteArray(Charsets.UTF_8),
        )
        val sig = CryptoPrimitives.ed25519Sign(
            privateSeed,
            (RelayRegions.CONTEXT + payloadB64).toByteArray(Charsets.UTF_8),
        )
        val signed = SignedRegionList(key = "test1", payload = payloadB64, signature = Base64Url.encode(sig))
        val verified = RelayRegions.verify(signed, main = Relay.MAIN, keys = keys)
        assertNotNull(verified)
        assertEquals(RelayRegions.MAX_STUN, verified!!.stun.size)
        assertEquals("stun1.kettu.sh:3478", verified.stun[0])
        assertEquals("[2001:db8::1]:3478", verified.stun[1])
        assertTrue(verified.stun.none { it.contains("turn:") || it.contains("https:") })
    }

    @Test
    fun `RelayStats tracks P2P punch buckets, enforces sum at most attempts, and emits when attempts positive`() {
        val zone = ZoneOffset.UTC
        val day1 = Instant.parse("2026-12-13T10:00:00Z").toEpochMilli()
        val day2 = Instant.parse("2026-12-14T10:00:00Z").toEpochMilli()

        val stats = RelayStats()
        stats.punched(opened = true, atMs = day1, zone = zone)
        stats.punched(opened = false, reason = P2pFailureReason.TIMEOUT, atMs = day1, zone = zone)
        stats.punched(opened = false, reason = P2pFailureReason.SYMMETRIC_NAT, atMs = day1, zone = zone)
        stats.punched(opened = false, reason = P2pFailureReason.UDP_BLOCKED, atMs = day1, zone = zone)
        stats.punched(opened = false, reason = P2pFailureReason.ICE_FAILED, atMs = day1, zone = zone)

        // Emits report on day 2 EVEN with zero regional stats because p2p.attempts > 0.
        val report = stats.due(atMs = day2, app = "android", zone = zone)
        assertNotNull(report)
        assertEquals("2026-12-13", report!!.str("day"))
        assertEquals("android", report.str("app"))
        assertEquals(0, report.arr("regions")!!.size)
        val p2p = report.obj("p2p")!!
        assertEquals(5, p2p.int("attempts"))
        assertEquals(1, p2p.int("opened"))
        assertEquals(1, p2p.int("failedTimeout"))
        assertEquals(1, p2p.int("failedSymmetricNat"))
        assertEquals(1, p2p.int("failedUdpBlocked"))

        // Normalization clamps overflowed sums to attempts and omits zero buckets.
        val overflowed = P2pDayStats(
            attempts = 3,
            opened = 2,
            failedTimeout = 2,
            failedSymmetricNat = 5,
            failedUdpBlocked = 0,
        ).normalized()
        assertEquals(3, overflowed.attempts)
        assertEquals(2, overflowed.opened)
        assertEquals(1, overflowed.failedTimeout)
        assertNull(overflowed.failedSymmetricNat)
        assertNull(overflowed.failedUdpBlocked)
        val normJson = overflowed.toJson()
        assertFalse("failedSymmetricNat" in normJson)
        assertFalse("failedUdpBlocked" in normJson)
    }

    @Test
    fun `DataChannelTransport enforces max Noise frame size and drained backpressure`() = runBlocking {
        val bus = LoopbackPeerBus()
        val (chA, chB) = bus.createDirectChannelPair("kettu-data")
        val transport = DataChannelTransport(chA)

        // Reject oversized Noise frame (> 65535 bytes).
        assertThrows(TransportException::class.java) {
            transport.send(ByteArray(MAX_NOISE_MESSAGE + 1))
        }

        // Verify drained() suspends while bufferedAmount >= below and resumes once drained.
        chA.simulatedBufferedAmount.set(128 * 1024)
        val drainedDone = CompletableDeferred<Unit>()
        val waiter = launch {
            transport.drained(64 * 1024)
            drainedDone.complete(Unit)
        }
        delay(30L)
        assertFalse(drainedDone.isCompleted)
        chA.simulatedBufferedAmount.set(0)
        chA.triggerBufferedAmountLow()
        withTimeout(2_000L) { drainedDone.await() }
        waiter.cancel()

        transport.close()
        chB.close()
    }
}

/**
 * Pure-JVM in-memory WebRTC PeerConnection & DataChannel loopback harness for deterministic
 * unit and integration tests (zero native/Android dependencies).
 */
internal class LoopbackPeerBus(
    private val stunList: List<String> = listOf("stun1.kettu.sh:3478", "stun2.kettu.sh:3478"),
    private val failWithCandidates: List<String>? = null,
) {
    private val lock = Any()
    private val connections = HashMap<String, LoopbackPeerConnection>()
    private val nextPcId = AtomicInteger(1)

    val clientSystem: P2PPeerSystem = object : P2PPeerSystem {
        override suspend fun stunServers(): List<String> = stunList
        override fun createPeerConnection(iceServers: List<String>): PeerConnection =
            LoopbackPeerConnection("c-${nextPcId.getAndIncrement()}", isClient = true)
    }

    val hostSystem: P2PPeerSystem = object : P2PPeerSystem {
        override suspend fun stunServers(): List<String> = stunList
        override fun createPeerConnection(iceServers: List<String>): PeerConnection =
            LoopbackPeerConnection("h-${nextPcId.getAndIncrement()}", isClient = false)
    }

    fun createDirectChannelPair(label: String): Pair<LoopbackDataChannel, LoopbackDataChannel> {
        val a = LoopbackDataChannel(label)
        val b = LoopbackDataChannel(label)
        a.peer = b
        b.peer = a
        a.markOpen()
        b.markOpen()
        return a to b
    }

    internal inner class LoopbackDataChannel(override val label: String) : PeerDataChannel {
        val simulatedBufferedAmount = AtomicInteger(0)
        var peer: LoopbackDataChannel? = null

        @Volatile
        private var open: Boolean = false
        @Volatile
        private var closed: Boolean = false
        private var onOpen: (() -> Unit)? = null
        private var onMessage: ((ByteArray) -> Unit)? = null
        private var onClose: (() -> Unit)? = null
        private var onError: ((String) -> Unit)? = null
        private var onBufferedAmountLow: (() -> Unit)? = null

        override val isOpen: Boolean get() = open && !closed
        override val isClosed: Boolean get() = closed
        override val bufferedAmount: Int get() = simulatedBufferedAmount.get()

        override fun setBufferedAmountLowThreshold(bytes: Int) = Unit

        override fun setCallbacks(
            onOpen: (() -> Unit)?,
            onMessage: ((ByteArray) -> Unit)?,
            onClose: (() -> Unit)?,
            onError: ((String) -> Unit)?,
            onBufferedAmountLow: (() -> Unit)?,
        ) {
            this.onOpen = onOpen
            this.onMessage = onMessage
            this.onClose = onClose
            this.onError = onError
            this.onBufferedAmountLow = onBufferedAmountLow
            if (open && !closed) onOpen?.invoke()
        }

        fun markOpen() {
            if (closed || open) return
            open = true
            onOpen?.invoke()
        }

        fun triggerBufferedAmountLow() {
            onBufferedAmountLow?.invoke()
        }

        override fun send(data: ByteArray) {
            check(isOpen) { "LoopbackDataChannel closed" }
            peer?.deliver(data.copyOf())
        }

        private fun deliver(data: ByteArray) {
            if (closed) return
            onMessage?.invoke(data)
        }

        override fun close() {
            if (closed) return
            closed = true
            open = false
            onClose?.invoke()
            peer?.closeFromRemote()
        }

        private fun closeFromRemote() {
            if (closed) return
            closed = true
            open = false
            onClose?.invoke()
        }
    }

    internal inner class LoopbackPeerConnection(
        private val id: String,
        private val isClient: Boolean,
    ) : PeerConnection {
        @Volatile
        override var connectionState: PeerConnectionState = PeerConnectionState.NEW
            private set

        @Volatile
        override var iceConnectionState: PeerIceState = PeerIceState.NEW
            private set

        @Volatile
        override var localDescription: PeerSessionDescription? = null
            private set

        private var onLocalDescription: ((PeerSessionDescription) -> Unit)? = null
        private var onIceCandidate: ((PeerIceCandidate) -> Unit)? = null
        private var onDataChannel: ((PeerDataChannel) -> Unit)? = null
        private var onConnectionStateChange: ((PeerConnectionState) -> Unit)? = null
        private var onIceStateChange: ((PeerIceState) -> Unit)? = null
        private val createdChannels = CopyOnWriteArrayList<LoopbackDataChannel>()
        private var remotePeer: LoopbackPeerConnection? = null

        init {
            synchronized(lock) { connections[id] = this }
        }

        override fun setCallbacks(
            onLocalDescription: ((PeerSessionDescription) -> Unit)?,
            onIceCandidate: ((PeerIceCandidate) -> Unit)?,
            onDataChannel: ((PeerDataChannel) -> Unit)?,
            onConnectionStateChange: ((PeerConnectionState) -> Unit)?,
            onIceStateChange: ((PeerIceState) -> Unit)?,
        ) {
            this.onLocalDescription = onLocalDescription
            this.onIceCandidate = onIceCandidate
            this.onDataChannel = onDataChannel
            this.onConnectionStateChange = onConnectionStateChange
            this.onIceStateChange = onIceStateChange
        }

        override fun createDataChannel(label: String, ordered: Boolean): PeerDataChannel {
            val ch = LoopbackDataChannel(label)
            createdChannels.add(ch)
            val peer = remotePeer
            if (peer != null && connectionState == PeerConnectionState.CONNECTED) {
                linkChannel(ch, peer)
            }
            return ch
        }

        override fun setLocalDescription(type: PeerSessionDescription.Kind) {
            val sdp = "v=0\r\no=- $id 1 IN IP4 127.0.0.1\r\ns=-\r\nt=0 0\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\na=mid:0\r\n"
            val desc = PeerSessionDescription(type = type, sdp = sdp)
            localDescription = desc
            onLocalDescription?.invoke(desc)
            if (isClient && failWithCandidates != null) {
                for (cand in failWithCandidates) {
                    onIceCandidate?.invoke(PeerIceCandidate(cand, "0"))
                }
                iceConnectionState = PeerIceState.FAILED
                connectionState = PeerConnectionState.FAILED
                onIceStateChange?.invoke(PeerIceState.FAILED)
                onConnectionStateChange?.invoke(PeerConnectionState.FAILED)
                return
            }
            onIceCandidate?.invoke(PeerIceCandidate("candidate:1 1 udp 2122260223 127.0.0.1 50000 typ host", "0"))
        }

        override fun setRemoteDescription(description: PeerSessionDescription) {
            val remoteId = Regex("""o=- (\S+) """).find(description.sdp)?.groupValues?.get(1) ?: return
            val remote = synchronized(lock) { connections[remoteId] } ?: return
            remotePeer = remote
            remote.remotePeer = this
            if (description.type == PeerSessionDescription.Kind.ANSWER) {
                connectPeers(this, remote)
            }
        }

        override fun addIceCandidate(candidate: PeerIceCandidate) = Unit

        override fun close() {
            if (connectionState == PeerConnectionState.CLOSED) return
            connectionState = PeerConnectionState.CLOSED
            iceConnectionState = PeerIceState.CLOSED
            synchronized(lock) { connections.remove(id) }
            for (ch in createdChannels) ch.close()
        }

        private fun connectPeers(offerer: LoopbackPeerConnection, answerer: LoopbackPeerConnection) {
            offerer.connectionState = PeerConnectionState.CONNECTED
            offerer.iceConnectionState = PeerIceState.CONNECTED
            answerer.connectionState = PeerConnectionState.CONNECTED
            answerer.iceConnectionState = PeerIceState.CONNECTED
            offerer.onConnectionStateChange?.invoke(PeerConnectionState.CONNECTED)
            answerer.onConnectionStateChange?.invoke(PeerConnectionState.CONNECTED)
            for (ch in offerer.createdChannels) {
                linkChannel(ch, answerer)
            }
        }

        private fun linkChannel(local: LoopbackDataChannel, remote: LoopbackPeerConnection) {
            if (local.peer != null) return
            val counterpart = LoopbackDataChannel(local.label)
            local.peer = counterpart
            counterpart.peer = local
            remote.onDataChannel?.invoke(counterpart)
            counterpart.markOpen()
            local.markOpen()
        }
    }
}
