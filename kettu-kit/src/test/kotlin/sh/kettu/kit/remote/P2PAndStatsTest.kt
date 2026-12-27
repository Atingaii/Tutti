package sh.kettu.kit.remote

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import java.util.concurrent.atomic.AtomicBoolean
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
import java.util.concurrent.CompletableFuture
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.TimeUnit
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

        val (answers, offer) = loopbackPeers(bus) { transport, label ->
            accepted.add(label to transport)
            if (label == P2pChannelLabel.CONTROL) {
                secondChannelReady.complete(transport)
            }
        }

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

    @Test
    fun `PeerOffer openChannel with async onOpen preserves DataChannelTransport callbacks and releases PC on close`() = runBlocking {
        val pendingSecondary = CompletableDeferred<Pair<LoopbackPeerBus.LoopbackDataChannel, LoopbackPeerBus.LoopbackDataChannel>>()
        val bus = LoopbackPeerBus(
            deferSecondaryChannelOpen = true,
            onSecondaryChannelCreated = { clientCh, hostCh ->
                pendingSecondary.complete(clientCh to hostCh)
            },
        )
        val secondHostReady = CompletableDeferred<DataChannelTransport>()

        val (answers, offer) = loopbackPeers(bus) { transport, label ->
            if (label == P2pChannelLabel.CONTROL) {
                secondHostReady.complete(transport)
            }
        }

        val clientInitial = withTimeout(5_000L) { offer.waitForOpen() }
        assertEquals(1, offer.activeTransportCount)

        // Start openChannel while the secondary DataChannel is still CONNECTING (isOpen == false).
        val secondaryDeferred = async {
            offer.openChannel(P2pChannelLabel.CONTROL, timeoutMs = 5_000L)
        }
        val (clientCh, hostCh) = withTimeout(2_000L) { pendingSecondary.await() }
        // Give suspendCancellableCoroutine time to install its temporary open/close/error callbacks.
        delay(30L)
        assertFalse(secondaryDeferred.isCompleted)

        // Open asynchronously; DataChannelTransport callbacks must NOT be cleared after attach().
        hostCh.markOpen()
        clientCh.markOpen()

        val clientSecondary = withTimeout(2_000L) { secondaryDeferred.await() }
        val hostSecondary = withTimeout(2_000L) { secondHostReady.await() }
        assertEquals(2, offer.activeTransportCount)

        // Inbound onMessage must deliver frames instead of silently dropping them.
        val inboundPayload = "async-secondary-inbound".toByteArray(Charsets.UTF_8)
        hostSecondary.send(inboundPayload)
        assertArrayEquals(inboundPayload, withTimeout(2_000L) { clientSecondary.receive() })

        // Outbound send must also work.
        val outboundPayload = "async-secondary-outbound".toByteArray(Charsets.UTF_8)
        clientSecondary.send(outboundPayload)
        assertArrayEquals(outboundPayload, withTimeout(2_000L) { hostSecondary.receive() })

        // onBufferedAmountLow callback must still be wired.
        clientCh.simulatedBufferedAmount.set(128 * 1024)
        val drainedDone = CompletableDeferred<Unit>()
        val drainJob = launch {
            clientSecondary.drained(64 * 1024)
            drainedDone.complete(Unit)
        }
        delay(30L)
        assertFalse(drainedDone.isCompleted)
        clientCh.simulatedBufferedAmount.set(0)
        clientCh.triggerBufferedAmountLow()
        withTimeout(2_000L) { drainedDone.await() }
        drainJob.cancel()

        // Remote onClose callback must propagate and wake a waiting receive().
        val receiveFailed = CompletableDeferred<Throwable>()
        val readerJob = launch {
            try {
                clientSecondary.receive()
            } catch (t: Throwable) {
                receiveFailed.complete(t)
            }
        }
        delay(20L)
        hostSecondary.close()
        val closeError = withTimeout(2_000L) { receiveFailed.await() }
        assertTrue(closeError is TransportException)
        assertTrue(clientSecondary.isClosed)
        readerJob.cancel()

        assertEquals(1, offer.activeTransportCount)
        assertTrue(offer.isReusable)

        clientInitial.close()
        assertEquals(0, offer.activeTransportCount)
        assertFalse(offer.isReusable)
        answers.close()
    }

    @Test
    fun `PeerOffer openChannel with synchronous onOpen inside setCallbacks attaches once and keeps callbacks`() = runBlocking {
        // Simulates AndroidWebRtcDataChannel.setCallbacks() replaying onOpen synchronously when the channel
        // transitions to OPEN between openChannel()'s initial isOpen check and setCallbacks().
        val secondaryCreated = CompletableDeferred<Pair<PeerDataChannel, LoopbackPeerBus.LoopbackDataChannel>>()
        val bus = LoopbackPeerBus(
            deferSecondaryChannelOpen = true,
            secondaryChannelWrapper = { rawClient, rawHost ->
                val wrapper = object : PeerDataChannel {
                    private val firstCheckDone = AtomicBoolean(false)
                    override val label: String get() = rawClient.label
                    override val isOpen: Boolean
                        get() {
                            // First check in openChannel() returns false so we enter suspendCancellableCoroutine;
                            // right afterward the channel is open so setCallbacks() fires onOpen synchronously
                            // AND the trailing `if (channel.isOpen)` check also sees true.
                            if (firstCheckDone.compareAndSet(false, true)) return false
                            rawClient.markOpen()
                            return rawClient.isOpen
                        }
                    override val isClosed: Boolean get() = rawClient.isClosed
                    override val bufferedAmount: Int get() = rawClient.bufferedAmount
                    override fun setBufferedAmountLowThreshold(bytes: Int) = rawClient.setBufferedAmountLowThreshold(bytes)
                    override fun setCallbacks(
                        onOpen: (() -> Unit)?,
                        onMessage: ((ByteArray) -> Unit)?,
                        onClose: (() -> Unit)?,
                        onError: ((String) -> Unit)?,
                        onBufferedAmountLow: (() -> Unit)?,
                    ) {
                        rawClient.markOpen()
                        rawClient.setCallbacks(onOpen, onMessage, onClose, onError, onBufferedAmountLow)
                    }
                    override fun send(data: ByteArray) = rawClient.send(data)
                    override fun close() = rawClient.close()
                }
                rawHost.markOpen()
                secondaryCreated.complete(wrapper to rawHost)
                wrapper
            },
        )
        val secondHostReady = CompletableDeferred<DataChannelTransport>()

        val (answers, offer) = loopbackPeers(bus) { transport, label ->
            if (label == P2pChannelLabel.CONTROL) {
                secondHostReady.complete(transport)
            }
        }

        val clientInitial = withTimeout(5_000L) { offer.waitForOpen() }
        val clientSecondary = withTimeout(5_000L) { offer.openChannel(P2pChannelLabel.CONTROL) }
        val hostSecondary = withTimeout(5_000L) { secondHostReady.await() }
        withTimeout(2_000L) { secondaryCreated.await() }

        // Must attach exactly once (initial + 1 secondary = 2), with no duplicate orphan transport.
        assertEquals(2, offer.activeTransportCount)

        // Callbacks must remain intact after synchronous onOpen + trailing isOpen check.
        val payload = "sync-onopen-payload".toByteArray(Charsets.UTF_8)
        hostSecondary.send(payload)
        assertArrayEquals(payload, withTimeout(2_000L) { clientSecondary.receive() })

        // Closing both transports must release the PeerConnection cleanly (proving zero leaked transports).
        clientSecondary.close()
        assertEquals(1, offer.activeTransportCount)
        clientInitial.close()
        assertEquals(0, offer.activeTransportCount)
        assertFalse(offer.isReusable)
        answers.close()
    }

    @Test
    fun `PeerOffer openChannel cancellation, timeout, and pre-closed race close channel without leaking`() = runBlocking {
        val createdChannels = CopyOnWriteArrayList<LoopbackPeerBus.LoopbackDataChannel>()
        val bus = LoopbackPeerBus(
            deferSecondaryChannelOpen = true,
            onSecondaryChannelCreated = { clientCh, _ -> createdChannels.add(clientCh) },
        )

        val (answers, offer) = loopbackPeers(bus) { _, _ -> }

        val clientInitial = withTimeout(5_000L) { offer.waitForOpen() }
        assertEquals(1, offer.activeTransportCount)

        // 1. Cancellation before onOpen closes the channel and ignores late onOpen.
        val cancelledJob = async {
            offer.openChannel(P2pChannelLabel.CONTROL, timeoutMs = 5_000L)
        }
        withTimeout(5_000L) { while (createdChannels.isEmpty()) delay(5L) }
        delay(30L)
        assertEquals(1, createdChannels.size)
        val ch1 = createdChannels[0]
        cancelledJob.cancel()
        assertThrows(CancellationException::class.java) {
            runBlocking { cancelledJob.await() }
        }
        assertTrue(ch1.isClosed)
        // Late markOpen must not attach anything.
        ch1.markOpen()
        assertEquals(1, offer.activeTransportCount)

        // 2. Timeout closes the channel and throws P2pPunchException(TIMEOUT).
        val timeoutErr = assertThrows(P2pPunchException::class.java) {
            runBlocking {
                offer.openChannel(P2pChannelLabel.CONTROL, timeoutMs = 50L)
            }
        }
        assertEquals(P2pFailureReason.TIMEOUT, timeoutErr.reason)
        assertEquals(2, createdChannels.size)
        assertTrue(createdChannels[1].isClosed)
        assertEquals(1, offer.activeTransportCount)

        // 3. Channel closing immediately before setCallbacks() fails fast with CLOSED instead of timing out.
        val closedBeforeCallbacksErr = assertThrows(P2pPunchException::class.java) {
            runBlocking {
                val closedBeforeCallbacksBus = LoopbackPeerBus(
                    deferSecondaryChannelOpen = true,
                    secondaryChannelWrapper = { rawClient, _ ->
                        val isClosedChecks = AtomicInteger(0)
                        object : PeerDataChannel {
                            override val label: String get() = rawClient.label
                            override val isOpen: Boolean get() = false
                            override val isClosed: Boolean
                                get() = if (isClosedChecks.getAndIncrement() == 0) {
                                    false
                                } else {
                                    rawClient.close()
                                    true
                                }
                            override val bufferedAmount: Int get() = 0
                            override fun setBufferedAmountLowThreshold(bytes: Int) = Unit
                            override fun setCallbacks(
                                onOpen: (() -> Unit)?,
                                onMessage: ((ByteArray) -> Unit)?,
                                onClose: (() -> Unit)?,
                                onError: ((String) -> Unit)?,
                                onBufferedAmountLow: (() -> Unit)?,
                            ) = Unit
                            override fun send(data: ByteArray) = throw IllegalStateException("closed")
                            override fun close() = rawClient.close()
                        }
                    },
                )
                val (ans2, off2) = loopbackPeers(closedBeforeCallbacksBus) { _, _ -> }
                val init2 = withTimeout(5_000L) { off2.waitForOpen() }
                try {
                    withTimeout(1_000L) { off2.openChannel(P2pChannelLabel.CONTROL, timeoutMs = 5_000L) }
                } finally {
                    init2.close()
                    ans2.close()
                }
            }
        }
        assertEquals(P2pFailureReason.CLOSED, closedBeforeCallbacksErr.reason)

        // 4. Closing initial transport still shuts down the PeerConnection cleanly.
        clientInitial.close()
        assertEquals(0, offer.activeTransportCount)
        assertFalse(offer.isReusable)
        answers.close()
    }

    @Test
    fun `SharedPeerConnection attach does not leak already-closed or concurrently-closing channels`() {
        val bus = LoopbackPeerBus()

        // Case 1: Already-closed channel attached alongside an active transport does not leak or close PC.
        val pc1 = bus.clientSystem.createPeerConnection(emptyList())
        val shared1 = SharedPeerConnection(pc = pc1)
        val (liveA, liveB) = bus.createDirectChannelPair("kettu")
        val liveTransport = shared1.attach(liveA)
        assertEquals(1, shared1.activeTransportCount)

        val (deadA, deadB) = bus.createDirectChannelPair("kettu-data")
        deadA.close()
        val deadTransport = shared1.attach(deadA)
        assertTrue(deadTransport.isClosed)
        assertEquals(1, shared1.activeTransportCount)
        assertFalse(shared1.isClosed)

        liveTransport.close()
        assertEquals(0, shared1.activeTransportCount)
        assertTrue(shared1.isClosed)
        assertEquals(PeerConnectionState.CLOSED, pc1.connectionState)
        liveB.close()
        deadB.close()

        // Case 2: Already-closed channel attached onto an empty SharedPeerConnection closes PC immediately.
        val pc2 = bus.clientSystem.createPeerConnection(emptyList())
        val shared2 = SharedPeerConnection(pc = pc2)
        val (dead2A, dead2B) = bus.createDirectChannelPair("kettu")
        dead2A.close()
        val dead2Transport = shared2.attach(dead2A)
        assertTrue(dead2Transport.isClosed)
        assertEquals(0, shared2.activeTransportCount)
        assertTrue(shared2.isClosed)
        assertEquals(PeerConnectionState.CLOSED, pc2.connectionState)
        dead2B.close()

        // Case 3: Channel that fires onClose synchronously inside DataChannelTransport.init does not throw
        // UninitializedPropertyAccessException and does not leak into SharedPeerConnection.transports.
        val pc3 = bus.clientSystem.createPeerConnection(emptyList())
        val shared3 = SharedPeerConnection(pc = pc3)
        val (live3A, live3B) = bus.createDirectChannelPair("kettu")
        val live3Transport = shared3.attach(live3A)
        assertEquals(1, shared3.activeTransportCount)

        val closingInInitChannel = object : PeerDataChannel {
            @Volatile
            private var closedFlag = false
            override val label: String = "kettu-data"
            override val isOpen: Boolean get() = !closedFlag
            override val isClosed: Boolean get() = closedFlag
            override val bufferedAmount: Int = 0
            override fun setBufferedAmountLowThreshold(bytes: Int) = Unit
            override fun setCallbacks(
                onOpen: (() -> Unit)?,
                onMessage: ((ByteArray) -> Unit)?,
                onClose: (() -> Unit)?,
                onError: ((String) -> Unit)?,
                onBufferedAmountLow: (() -> Unit)?,
            ) {
                if (onClose != null && !closedFlag) {
                    closedFlag = true
                    onClose.invoke()
                }
            }
            override fun send(data: ByteArray) = throw IllegalStateException("closed")
            override fun close() {
                closedFlag = true
            }
        }
        val racedTransport = shared3.attach(closingInInitChannel)
        assertTrue(racedTransport.isClosed)
        assertEquals(1, shared3.activeTransportCount)
        assertFalse(shared3.isClosed)

        live3Transport.close()
        assertEquals(0, shared3.activeTransportCount)
        assertTrue(shared3.isClosed)
        assertEquals(PeerConnectionState.CLOSED, pc3.connectionState)
        live3B.close()

        // Case 4: Channel that closes between DataChannelTransport's initial isClosed check and setCallbacks()
        // without firing onClose is still marked closed and not leaked in SharedPeerConnection.
        val pc4 = bus.clientSystem.createPeerConnection(emptyList())
        val shared4 = SharedPeerConnection(pc = pc4)
        val (live4A, live4B) = bus.createDirectChannelPair("kettu")
        val live4Transport = shared4.attach(live4A)

        val silentCloseChannel = object : PeerDataChannel {
            private val checks = AtomicInteger(0)
            override val label: String = "kettu-data"
            override val isOpen: Boolean get() = false
            override val isClosed: Boolean get() = checks.getAndIncrement() >= 1
            override val bufferedAmount: Int = 0
            override fun setBufferedAmountLowThreshold(bytes: Int) = Unit
            override fun setCallbacks(
                onOpen: (() -> Unit)?,
                onMessage: ((ByteArray) -> Unit)?,
                onClose: (() -> Unit)?,
                onError: ((String) -> Unit)?,
                onBufferedAmountLow: (() -> Unit)?,
            ) = Unit
            override fun send(data: ByteArray) = throw IllegalStateException("closed")
            override fun close() = Unit
        }
        val silentTransport = shared4.attach(silentCloseChannel)
        assertTrue(silentTransport.isClosed)
        assertEquals(1, shared4.activeTransportCount)

        live4Transport.close()
        assertEquals(0, shared4.activeTransportCount)
        assertTrue(shared4.isClosed)
        live4B.close()
    }

    @Test
    fun `PeerOffer start closes initialChannel if offer was already settled concurrently`() = runBlocking {
        val channelClosed = CompletableDeferred<Unit>()
        val callbacksClearedCount = AtomicInteger(0)
        // The offer starts in the background as it is made, so what it runs waits until it is assigned.
        val made = CompletableFuture<PeerOffer>()

        val system = object : P2PPeerSystem {
            override suspend fun stunServers(): List<String> = emptyList()
            override fun createPeerConnection(iceServers: List<String>): PeerConnection = object : PeerConnection {
                override var connectionState: PeerConnectionState = PeerConnectionState.NEW
                override var iceConnectionState: PeerIceState = PeerIceState.NEW
                override val localDescription: PeerSessionDescription? = null
                override fun setCallbacks(
                    onLocalDescription: ((PeerSessionDescription) -> Unit)?,
                    onIceCandidate: ((PeerIceCandidate) -> Unit)?,
                    onDataChannel: ((PeerDataChannel) -> Unit)?,
                    onConnectionStateChange: ((PeerConnectionState) -> Unit)?,
                    onIceStateChange: ((PeerIceState) -> Unit)?,
                ) = Unit
                override fun createDataChannel(label: String, ordered: Boolean): PeerDataChannel {
                    // Simulate concurrent PeerOffer.close() racing with createDataChannel().
                    made.get(10, TimeUnit.SECONDS).close()
                    return object : PeerDataChannel {
                        @Volatile
                        private var closed = false
                        override val label: String = label
                        override val isOpen: Boolean get() = false
                        override val isClosed: Boolean get() = closed
                        override val bufferedAmount: Int = 0
                        override fun setBufferedAmountLowThreshold(bytes: Int) = Unit
                        override fun setCallbacks(
                            onOpen: (() -> Unit)?,
                            onMessage: ((ByteArray) -> Unit)?,
                            onClose: (() -> Unit)?,
                            onError: ((String) -> Unit)?,
                            onBufferedAmountLow: (() -> Unit)?,
                        ) {
                            if (onOpen == null && onMessage == null && onClose == null && onError == null && onBufferedAmountLow == null) {
                                callbacksClearedCount.incrementAndGet()
                            }
                        }
                        override fun send(data: ByteArray) = Unit
                        override fun close() {
                            closed = true
                            channelClosed.complete(Unit)
                        }
                    }
                }
                override fun setLocalDescription(type: PeerSessionDescription.Kind) = Unit
                override fun setRemoteDescription(description: PeerSessionDescription) = Unit
                override fun addIceCandidate(candidate: PeerIceCandidate) = Unit
                override fun close() {
                    connectionState = PeerConnectionState.CLOSED
                    iceConnectionState = PeerIceState.CLOSED
                }
            }
        }

        val offer = PeerOffer(system = system, label = P2pChannelLabel.DATA, sendMessage = {})
        made.complete(offer)
        val err = assertThrows(P2pPunchException::class.java) {
            runBlocking { offer.waitForOpen() }
        }
        assertEquals(P2pFailureReason.CLOSED, err.reason)
        withTimeout(2_000L) { channelClosed.await() }
        assertTrue(callbacksClearedCount.get() >= 1)
    }
}

/**
 * Both ends of a punch over [bus]. An offer starts in the background as it is made, so an answer can
 * come before the caller holds the offer; the answer waits for it here instead of finding nothing.
 */
private fun loopbackPeers(
    bus: LoopbackPeerBus,
    acceptChannel: (DataChannelTransport, P2pChannelLabel) -> Unit,
): Pair<PeerAnswers, PeerOffer> {
    val made = CompletableFuture<PeerOffer>()
    val answers = PeerAnswers(
        system = bus.hostSystem,
        sendMessage = { msg -> made.get(10, TimeUnit.SECONDS).signal(msg) },
        acceptChannel = acceptChannel,
    )
    val offer = PeerOffer(
        system = bus.clientSystem,
        label = P2pChannelLabel.DATA,
        sendMessage = { msg -> answers.signal(msg) },
    )
    made.complete(offer)
    return answers to offer
}

/**
 * Pure-JVM in-memory WebRTC PeerConnection & DataChannel loopback harness for deterministic
 * unit and integration tests (zero native/Android dependencies).
 */
internal class LoopbackPeerBus(
    private val stunList: List<String> = listOf("stun1.kettu.sh:3478", "stun2.kettu.sh:3478"),
    private val failWithCandidates: List<String>? = null,
    private val deferSecondaryChannelOpen: Boolean = false,
    private val onSecondaryChannelCreated: ((LoopbackDataChannel, LoopbackDataChannel) -> Unit)? = null,
    private val secondaryChannelWrapper: ((LoopbackDataChannel, LoopbackDataChannel) -> PeerDataChannel)? = null,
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
                val counterpart = linkChannel(ch, peer, autoOpen = !deferSecondaryChannelOpen)
                if (counterpart != null) {
                    onSecondaryChannelCreated?.invoke(ch, counterpart)
                    secondaryChannelWrapper?.let { wrap ->
                        return wrap(ch, counterpart)
                    }
                }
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

        private fun linkChannel(
            local: LoopbackDataChannel,
            remote: LoopbackPeerConnection,
            autoOpen: Boolean = true,
        ): LoopbackDataChannel? {
            if (local.peer != null) return null
            val counterpart = LoopbackDataChannel(local.label)
            local.peer = counterpart
            counterpart.peer = local
            remote.onDataChannel?.invoke(counterpart)
            if (autoOpen) {
                counterpart.markOpen()
                local.markOpen()
            }
            return counterpart
        }
    }
}
