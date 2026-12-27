package sh.kettu.kit.remote

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.int
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.core.str
import sh.kettu.kit.model.RemoteDesktopBinaryCodec
import sh.kettu.kit.model.RemoteDesktopBinaryConstants
import sh.kettu.kit.model.RemoteDesktopBinaryException
import sh.kettu.kit.model.RemoteDesktopBinaryInbound
import sh.kettu.kit.model.RemoteDesktopBinaryOpenParams
import sh.kettu.kit.model.RemoteDesktopBinarySession
import sh.kettu.kit.model.RemoteDesktopCodec
import sh.kettu.kit.model.RemoteDesktopControlDecoder
import sh.kettu.kit.model.RemoteDesktopFrameKind
import sh.kettu.kit.model.RemoteDesktopHostToViewerControl
import sh.kettu.kit.model.RemoteDesktopInputCoalescer
import sh.kettu.kit.model.RemoteDesktopInputEvent
import sh.kettu.kit.model.RemoteDesktopKeyAction
import sh.kettu.kit.model.RemoteDesktopMode
import sh.kettu.kit.model.RemoteDesktopMouseAction
import sh.kettu.kit.model.RemoteDesktopMouseButton
import sh.kettu.kit.model.RemoteDesktopQuality
import sh.kettu.kit.model.RemoteDesktopReceiveAckScheduler
import sh.kettu.kit.model.RemoteDesktopRouteKind
import sh.kettu.kit.model.RemoteDesktopVideoPacket
import sh.kettu.kit.model.RemoteDesktopVideoStreamDecoder
import sh.kettu.kit.model.RemoteDesktopViewerToHostControl
import java.io.ByteArrayOutputStream
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

class DataLaneAndRemoteDesktopBinaryTest {

    // ==================== StreamMux Framing, Flow Control & Errors ====================

    @Test
    fun `StreamMux enforces odd-even parity, 25 percent credit replenishment, half-close, and window overflow cancel`() = runBlocking {
        lateinit var clientMux: StreamMux
        lateinit var hostMux: StreamMux

        val clientTransport = object : StreamMuxTransport {
            override fun sendJson(message: DataLaneControlMessage) = hostMux.handleJson(message.toJson())
            override fun sendBytes(stream: UInt, data: ByteArray) = hostMux.handleBytes(stream, data)
        }
        val hostTransport = object : StreamMuxTransport {
            override fun sendJson(message: DataLaneControlMessage) = clientMux.handleJson(message.toJson())
            override fun sendBytes(stream: UInt, data: ByteArray) = clientMux.handleBytes(stream, data)
        }

        val acceptedStreams = Channel<MuxStream>(Channel.UNLIMITED)
        clientMux = StreamMux(role = StreamMuxRole.INITIATOR, transport = clientTransport)
        hostMux = StreamMux(
            role = StreamMuxRole.RESPONDER,
            transport = hostTransport,
            onIncoming = { req ->
                acceptedStreams.trySend(req.accept(initWindow = 1024))
            },
        )

        val clientStream = clientMux.openStream(
            target = LaneTarget.Plugin("sh.kettu.remote-desktop", "rd/video"),
            initWindow = 1024,
        )
        assertEquals(1u, clientStream.id) // Initiator allocates odd IDs.
        val hostStream = withTimeout(2_000L) { acceptedStreams.receive() }
        assertEquals(1u, hostStream.id)

        // Write 2560 bytes (> 1024 window) concurrently while host consumes and triggers 25% credits.
        val payload = ByteArray(2560) { (it and 0xff).toByte() }
        val writer = launch {
            clientStream.write(payload)
            clientStream.end()
        }

        val received = ByteArrayOutputStream()
        var sawEnd = false
        withTimeout(3_000L) {
            for (ev in hostStream.events) {
                when (ev) {
                    is MuxStreamEvent.Data -> {
                        received.write(ev.data)
                        hostStream.consume(ev.data.size)
                    }
                    MuxStreamEvent.End -> {
                        sawEnd = true
                        hostStream.end()
                    }
                    is MuxStreamEvent.Closed -> break
                }
            }
        }
        writer.join()
        assertTrue(sawEnd)
        assertArrayEquals(payload, received.toByteArray())
        assertTrue(clientStream.isClosed)
        assertTrue(hostStream.isClosed)
        assertEquals(0, clientMux.activeCount)
        assertEquals(0, hostMux.activeCount)

        // Invalid lane.open gets rejected cleanly.
        val badRejects = CopyOnWriteArrayList<DataLaneControlMessage>()
        val probeMux = StreamMux(
            role = StreamMuxRole.RESPONDER,
            transport = object : StreamMuxTransport {
                override fun sendJson(message: DataLaneControlMessage) { badRejects.add(message) }
                override fun sendBytes(stream: UInt, data: ByteArray) = Unit
            },
        )
        probeMux.handleJson(jsonObj("type" to "lane.open", "stream" to 3, "target" to jsonObj("kind" to "bogus"), "initWindow" to 1024))
        val reject = badRejects.single() as DataLaneControlMessage.AckReject
        assertEquals(3u, reject.stream)
        assertEquals("unsupported", reject.error?.code)

        // Receive window overflow triggers immediate stream.cancel (host2 receiveWindow is 1024).
        val stream2 = clientMux.openStream(LaneTarget.Core(CoreLaneService.SYNC), initWindow = 64)
        val host2 = withTimeout(2_000L) { acceptedStreams.receive() }
        assertEquals(3u, stream2.id)
        assertEquals(1024, host2.receiveWindow)
        hostMux.handleBytes(3u, ByteArray(1025)) // > 1024 receive window
        assertTrue(host2.isClosed)
        assertTrue(stream2.isClosed)

        clientMux.close()
        hostMux.close()
    }

    // ==================== Binary 24-Byte rd/video & 4-Byte rd/control Framing ====================

    @Test
    fun `rd-video 24-byte Big-Endian header encodes exact wire bytes and reassembles across arbitrary chunks`() {
        val rawNalu = byteArrayOf(0x00, 0x00, 0x00, 0x02, 0x65, 0x88.toByte())
        val packet = RemoteDesktopVideoPacket(
            kind = RemoteDesktopFrameKind.KEY,
            displayIndex = 2,
            cursorIncluded = false,
            hardwareEncoded = true,
            seq = 0x01020304u,
            timestampUs = 0x0011223344556677uL,
            width = 2560,
            height = 1440,
            payload = rawNalu,
        )
        val encoded = RemoteDesktopBinaryCodec.encodeVideoPacket(packet)
        assertEquals(24 + rawNalu.size, encoded.size)
        assertEquals(24 + rawNalu.size, packet.wireByteCount)

        // Byte-for-byte wire verification.
        assertEquals(1, encoded[0].toInt() and 0xff) // version
        assertEquals(0x02, encoded[1].toInt() and 0xff) // frameKind = KEY
        assertEquals(2, encoded[2].toInt() and 0xff) // displayIndex
        assertEquals(0x02, encoded[3].toInt() and 0xff) // flags: hardwareEncoded only (cursorIncluded = false)
        assertEquals(0x01, encoded[4].toInt() and 0xff)
        assertEquals(0x02, encoded[5].toInt() and 0xff)
        assertEquals(0x03, encoded[6].toInt() and 0xff)
        assertEquals(0x04, encoded[7].toInt() and 0xff)
        assertEquals(0x00, encoded[8].toInt() and 0xff)
        assertEquals(0x11, encoded[9].toInt() and 0xff)
        assertEquals(0x77, encoded[15].toInt() and 0xff)
        assertEquals(0x0A, encoded[16].toInt() and 0xff) // 2560 = 0x0A00
        assertEquals(0x00, encoded[17].toInt() and 0xff)
        assertEquals(0x05, encoded[18].toInt() and 0xff) // 1440 = 0x05A0
        assertEquals(0xA0, encoded[19].toInt() and 0xff)
        assertEquals(rawNalu.size, encoded[23].toInt() and 0xff)

        assertEquals(packet, RemoteDesktopBinaryCodec.decodeVideoPacket(encoded))

        // Chunked reassembly (split 1 byte at a time across 2 packets).
        val jpegPacket = RemoteDesktopVideoPacket(
            kind = RemoteDesktopFrameKind.JPEG,
            displayIndex = 0,
            cursorIncluded = true,
            hardwareEncoded = false,
            seq = 5u,
            timestampUs = 999uL,
            width = 1280,
            height = 720,
            payload = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte(), 0xD9.toByte()),
        )
        val combined = encoded + RemoteDesktopBinaryCodec.encodeVideoPacket(jpegPacket)
        val streamDecoder = RemoteDesktopVideoStreamDecoder()
        val decoded = ArrayList<RemoteDesktopVideoPacket>()
        for (b in combined) {
            decoded.addAll(streamDecoder.push(byteArrayOf(b)))
        }
        assertEquals(listOf(packet, jpegPacket), decoded)

        // Reject invalid version & unknown frameKind.
        val badVersion = encoded.copyOf().also { it[0] = 2 }
        assertThrows(RemoteDesktopBinaryException::class.java) {
            RemoteDesktopBinaryCodec.decodeVideoPacket(badVersion)
        }
        val badKind = encoded.copyOf().also { it[1] = 0x7f }
        assertThrows(RemoteDesktopBinaryException::class.java) {
            RemoteDesktopBinaryCodec.decodeVideoPacket(badKind)
        }
    }

    @Test
    fun `rd-control 4-byte BE framing encodes and decodes all control message types`() {
        val ack = RemoteDesktopViewerToHostControl.VideoAck(seq = 42, recvAtUs = 987654321L, bytes = 1234, decodeMs = 2.5)
        val ping = RemoteDesktopViewerToHostControl.SessionPing(id = 7, sentAtMs = 55555L)
        val localCursor = RemoteDesktopViewerToHostControl.SessionSetLocalCursor(true)

        val stream = RemoteDesktopBinaryCodec.encodeControlMessage(ack.toJson()) +
            RemoteDesktopBinaryCodec.encodeControlMessage(ping.toJson()) +
            RemoteDesktopBinaryCodec.encodeControlMessage(localCursor.toJson())

        val decoder = RemoteDesktopControlDecoder()
        val part1 = decoder.push(stream.copyOfRange(0, 11))
        val part2 = decoder.push(stream.copyOfRange(11, stream.size))
        val all = part1 + part2
        assertEquals(3, all.size)
        assertEquals("video.ack", all[0].str("type"))
        assertEquals(42, all[0].int("seq"))
        assertEquals(1234, all[0].int("bytes"))
        assertEquals("session.ping", all[1].str("type"))
        assertEquals("session.setLocalCursor", all[2].str("type"))
        assertEquals(true, all[2].bool("localCursor"))

        // Reject zero-length or > 65536 control frames.
        assertThrows(RemoteDesktopBinaryException::class.java) {
            RemoteDesktopControlDecoder().push(byteArrayOf(0, 0, 0, 0))
        }
        assertThrows(RemoteDesktopBinaryException::class.java) {
            RemoteDesktopControlDecoder().push(byteArrayOf(0, 1, 0, 1)) // 65537
        }

        // Parse rich session.stats (plugins#36 v1.1.0 fields).
        val statsJson = buildJsonObject {
            put("type", "session.stats")
            put("fps", 59.8)
            put("bitrateBps", 6_500_000.0)
            put("estimatedBandwidthBps", 12_000_000.0)
            put("width", 1920)
            put("height", 1080)
            put("rttMs", 14.2)
            put("minRttMs", 11.0)
            put("queueDelayMs", 1.8)
            put("decodeMs", 3.4)
            put("inFlightFrames", 1)
            put("inFlightBytes", 48_000)
            put("droppedFrames", 2)
            put("keyframesLastMinute", 3)
            put("idrReasons", jsonObj("initial" to 1, "reconfigure" to 1, "viewerRequest" to 1, "postEncodeDrop" to 0))
            put("timing", jsonObj("captureToEncodeMs" to 1.2, "encodeMs" to 4.5, "encodeToSendMs" to 0.4, "sendMs" to 0.6))
            put("hardware", true)
            put("localCursor", true)
        }
        val parsed = RemoteDesktopHostToViewerControl.fromJson(statsJson) as RemoteDesktopHostToViewerControl.SessionStats
        assertEquals(59.8, parsed.stats.fps, 0.01)
        assertEquals(12_000_000.0, parsed.stats.estimatedBandwidthBps, 0.1)
        assertEquals(4.5, parsed.stats.timing.encodeMs, 0.01)
        assertEquals(1, parsed.stats.idrReasons.viewerRequest)
        assertTrue(parsed.stats.hardware)
        assertTrue(parsed.stats.localCursor)
    }

    // ==================== Immediate Ack, Coalescer & Restriction Parsing ====================

    @Test
    fun `RemoteDesktopReceiveAckScheduler acks immediately up to queue depth 2 and defers above 2`() {
        val scheduler = RemoteDesktopReceiveAckScheduler(maxQueueDepth = 2)
        val ack1 = scheduler.onPacketReceived(seq = 1, recvAtUs = 100L, bytes = 500, decoderQueueDepth = 0)
        assertEquals(listOf(RemoteDesktopReceiveAckScheduler.Ack(1, 100L, 500)), ack1)

        val ack2 = scheduler.onPacketReceived(seq = 2, recvAtUs = 200L, bytes = 600, decoderQueueDepth = 2)
        assertEquals(listOf(RemoteDesktopReceiveAckScheduler.Ack(2, 200L, 600)), ack2)

        // Backlog > 2 defers acks.
        assertTrue(scheduler.onPacketReceived(seq = 3, recvAtUs = 300L, bytes = 700, decoderQueueDepth = 3).isEmpty())
        assertTrue(scheduler.onPacketReceived(seq = 4, recvAtUs = 400L, bytes = 800, decoderQueueDepth = 4).isEmpty())
        assertEquals(2, scheduler.deferredCount)

        // Draining back to <= 2 flushes deferred acks in monotonic order.
        assertTrue(scheduler.onDecoderQueueDrained(decoderQueueDepth = 3).isEmpty())
        val flushed = scheduler.onDecoderQueueDrained(decoderQueueDepth = 2)
        assertEquals(
            listOf(
                RemoteDesktopReceiveAckScheduler.Ack(3, 300L, 700),
                RemoteDesktopReceiveAckScheduler.Ack(4, 400L, 800),
            ),
            flushed,
        )
        assertEquals(0, scheduler.deferredCount)
    }

    @Test
    fun `RemoteDesktopInputCoalescer coalesces continuous motion and flushes before discrete button or key edges`() {
        val coalescer = RemoteDesktopInputCoalescer()
        assertTrue(coalescer.push(RemoteDesktopInputEvent.MouseMove(0.1, 0.2)).isEmpty())
        assertTrue(coalescer.push(RemoteDesktopInputEvent.MouseMove(0.5, 0.6)).isEmpty())
        assertTrue(coalescer.push(RemoteDesktopInputEvent.MouseMoveRel(3.0, -2.0)).isEmpty())
        assertTrue(coalescer.push(RemoteDesktopInputEvent.MouseMoveRel(4.0, 5.0)).isEmpty())
        assertTrue(coalescer.push(RemoteDesktopInputEvent.Wheel(1.0, 2.0)).isEmpty())
        assertTrue(coalescer.push(RemoteDesktopInputEvent.Wheel(-0.5, 3.0)).isEmpty())
        assertTrue(coalescer.hasPending)

        // Discrete click flushes coalesced continuous events first without dropping click edge.
        val click = RemoteDesktopInputEvent.MouseButton(RemoteDesktopMouseButton.LEFT, RemoteDesktopMouseAction.DOWN)
        val emitted = coalescer.push(click)
        assertFalse(coalescer.hasPending)
        assertEquals(
            listOf(
                RemoteDesktopInputEvent.MouseMove(0.5, 0.6),
                RemoteDesktopInputEvent.MouseMoveRel(7.0, 3.0),
                RemoteDesktopInputEvent.Wheel(0.5, 5.0),
                click,
            ),
            emitted,
        )

        val key = RemoteDesktopInputEvent.Key("KeyA", RemoteDesktopKeyAction.PRESS)
        assertEquals(listOf(key), coalescer.push(key))
    }

    @Test
    fun `HostRpcException parses officialRelayRestricted and legacy mainRelayRestricted keys`() {
        val official = HostRpcException.fromHostError(
            jsonObj(
                "code" to "restricted",
                "message" to "Blocked",
                "key" to "remoteDesktop.officialRelayRestricted",
                "data" to jsonObj("officialRelayRestricted" to true, "p2pReason" to "symmetric_nat", "retryAfterMs" to 15000),
            ),
            fallbackMessage = "fallback",
        )
        assertEquals("restricted", official.code)
        assertEquals(HostRpcException.OFFICIAL_RELAY_RESTRICTED_KEY, official.key)
        assertTrue(official.isOfficialRelayRestricted)
        assertEquals(P2pFailureReason.SYMMETRIC_NAT, official.p2pReason)
        assertEquals(15000, official.retryAfterMs)

        val legacy = HostRpcException.fromHostError(
            jsonObj(
                "code" to "restricted",
                "message" to "Legacy blocked",
                "key" to "remoteDesktop.mainRelayRestricted",
            ),
            fallbackMessage = "fallback",
        )
        assertTrue(legacy.isOfficialRelayRestricted)
        assertTrue(legacy.officialRelayRestricted)
    }

    // ==================== Fail-Closed Official Relay Hard Ban & Full P2P Integration ====================

    @Test
    fun `NO_OFFICIAL policy never dials official relay and fails closed with NAT diagnostics`() = runBlocking {
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val officialRelayDialCount = AtomicInteger(0)

        // Control Lane connected over official relay, host lacks P2P -> fail closed with UNSUPPORTED.
        val controlPipe = InMemoryTransportPair()
        val hostScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val hostTask = launchFakeControlHost(
            scope = hostScope,
            transport = controlPipe.right,
            hostKey = hostKey,
            features = setOf(DATA_LANE_FEATURE), // No p2p / p2p-data
        )

        val fakeRelaySocket = FakeRelaySocket(controlPipe.left)
        val channel = RemoteChannel(
            host = KnownHost(
                name = "Workstation",
                publicKey = hostKey.publicKey,
                addresses = emptyList(),
                relay = HostRelay(id = "host123", urls = listOf(Relay.MAIN)),
            ),
            client = ClientInfo(version = "0.0.31"),
            deviceKey = { deviceKey },
            relay = RemoteChannel.RelayAccess(
                main = Relay.MAIN,
                token = { "relay-token" },
                open = { _, _ ->
                    if (officialRelayDialCount.incrementAndGet() == 1) {
                        fakeRelaySocket
                    } else {
                        throw AssertionError("Data Lane MUST NEVER dial official relay under NO_OFFICIAL!")
                    }
                },
            ),
            peers = LoopbackPeerBus().clientSystem,
        )
        channel.start()
        withTimeout(5_000L) {
            while (channel.connectionState.value != ConnectionState.Online) delay(10L)
        }
        assertEquals(1, officialRelayDialCount.get())
        assertTrue(channel.isOnOfficialRelay())

        val restricted = try {
            ClientDataLane.dial(via = channel, policy = DataLaneRelayPolicy.NO_OFFICIAL)
            null
        } catch (e: HostRpcException) {
            e
        }
        assertNotNull(restricted)
        assertEquals("restricted", restricted!!.code)
        assertEquals(HostRpcException.OFFICIAL_RELAY_RESTRICTED_KEY, restricted.key)
        assertTrue(restricted.isOfficialRelayRestricted)
        assertEquals(P2pFailureReason.UNSUPPORTED, restricted.p2pReason)
        // Confirm ZERO Data Lane dials ever touched the official relay.
        assertEquals(1, officialRelayDialCount.get())

        channel.stop()
        hostTask.cancel()
        hostScope.cancel()
    }

    @Test
    fun `full in-memory P2P DataChannel to Noise_IK to StreamMux to RemoteDesktopBinarySession integration`() = runBlocking {
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val officialRelayDialCount = AtomicInteger(0)

        val peerBus = LoopbackPeerBus()
        val controlPipe = InMemoryTransportPair()
        val hostScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

        val openedChannels = CopyOnWriteArrayList<String>()
        val receivedControlMeta = CompletableDeferred<JsonObject>()
        val receivedVideoMeta = CompletableDeferred<JsonObject>()
        val receivedAck = CompletableDeferred<JsonObject>()
        val receivedPing = CompletableDeferred<JsonObject>()
        val receivedLocalCursor = CompletableDeferred<JsonObject>()

        val hostJob = launchFakeControlHost(
            scope = hostScope,
            transport = controlPipe.right,
            hostKey = hostKey,
            features = setOf(DATA_LANE_FEATURE, P2PConstants.FEATURE, P2PConstants.DATA_FEATURE),
            peerSystem = peerBus.hostSystem,
            onDataChannelAccepted = { dataTransport ->
                hostScope.launch {
                    runFakeRemoteDesktopDataHost(
                        scope = hostScope,
                        transport = dataTransport,
                        hostKey = hostKey,
                        openedChannels = openedChannels,
                        receivedControlMeta = receivedControlMeta,
                        receivedVideoMeta = receivedVideoMeta,
                        receivedAck = receivedAck,
                        receivedPing = receivedPing,
                        receivedLocalCursor = receivedLocalCursor,
                    )
                }
            },
        )

        val fakeRelaySocket = FakeRelaySocket(controlPipe.left)
        val channel = RemoteChannel(
            host = KnownHost(
                name = "Studio Mac",
                publicKey = hostKey.publicKey,
                addresses = emptyList(),
                relay = HostRelay(id = "host123", urls = listOf(Relay.MAIN)),
            ),
            client = ClientInfo(version = "0.0.31"),
            deviceKey = { deviceKey },
            relay = RemoteChannel.RelayAccess(
                main = Relay.MAIN,
                token = { "relay-token" },
                open = { _, _ ->
                    if (officialRelayDialCount.incrementAndGet() == 1) {
                        fakeRelaySocket
                    } else {
                        throw AssertionError("Data Lane MUST NEVER dial official relay!")
                    }
                },
            ),
            peers = peerBus.clientSystem,
        )
        channel.start()
        withTimeout(5_000L) {
            while (channel.connectionState.value != ConnectionState.Online) delay(10L)
        }
        assertTrue(channel.isOnOfficialRelay())

        // Open binary Remote Desktop session over P2P while Control Lane is on official relay!
        val rdSession = RemoteDesktopBinarySession.open(
            via = channel,
            params = RemoteDesktopBinaryOpenParams(
                mode = RemoteDesktopMode.CONTROL,
                quality = RemoteDesktopQuality.AUTO,
                codec = RemoteDesktopCodec.H264,
                localCursor = true,
            ),
        )

        var sawLiveP2p = false
        var sawReady = false
        var sawVideoPacket: RemoteDesktopVideoPacket? = null
        var sawPong = false

        withTimeout(8_000L) {
            for (event in rdSession.events) {
                when (event) {
                    is RemoteDesktopBinaryInbound.PhaseChanged -> {
                        if (event.phase == RemoteDesktopBinaryInbound.Phase.LIVE) {
                            sawLiveP2p = event.routeKind == RemoteDesktopRouteKind.P2P
                            rdSession.send(RemoteDesktopViewerToHostControl.SessionPing(id = 1, sentAtMs = 12345L))
                            rdSession.send(RemoteDesktopViewerToHostControl.SessionSetLocalCursor(false))
                        }
                    }
                    is RemoteDesktopBinaryInbound.Control -> {
                        when (val msg = event.message) {
                            is RemoteDesktopHostToViewerControl.SessionReady -> {
                                sawReady = msg.viewerId == rdSession.viewerId && msg.hardware
                            }
                            is RemoteDesktopHostToViewerControl.SessionPong -> {
                                sawPong = msg.id == 1 && msg.sentAtMs == 12345L
                            }
                            else -> Unit
                        }
                    }
                    is RemoteDesktopBinaryInbound.Video -> {
                        sawVideoPacket = event.packet
                        rdSession.send(
                            RemoteDesktopViewerToHostControl.VideoAck(
                                seq = event.packet.seq.toInt(),
                                recvAtUs = 500_000L,
                                bytes = event.packet.wireByteCount,
                            ),
                        )
                    }
                    is RemoteDesktopBinaryInbound.Error -> throw AssertionError("Unexpected RD error: ${event.error}")
                    else -> Unit
                }
                if (sawLiveP2p && sawReady && sawVideoPacket != null && sawPong) break
            }
        }

        // Verify strict rd/control FIRST then rd/video SECOND open order and matching viewerId.
        assertEquals(listOf("rd/control", "rd/video"), openedChannels.toList())
        val ctrlMeta = withTimeout(2_000L) { receivedControlMeta.await() }
        val vidMeta = withTimeout(2_000L) { receivedVideoMeta.await() }
        assertEquals(rdSession.viewerId, ctrlMeta.str("viewerId"))
        assertEquals(rdSession.viewerId, vidMeta.str("viewerId"))
        assertEquals(true, ctrlMeta.bool("localCursor"))

        // Verify binary video frame flags & raw payload (zero base64).
        val pkt = sawVideoPacket!!
        assertEquals(RemoteDesktopFrameKind.KEY, pkt.kind)
        assertFalse(pkt.cursorIncluded)
        assertTrue(pkt.hardwareEncoded)
        assertArrayEquals(byteArrayOf(0x00, 0x00, 0x00, 0x02, 0x65, 0x01), pkt.payload)

        // Verify immediate receive-ack with full 24 + payloadLen wire bytes reached host.
        val ackJson = withTimeout(2_000L) { receivedAck.await() }
        assertEquals(1, ackJson.int("seq"))
        assertEquals(24 + 6, ackJson.int("bytes"))

        val pingJson = withTimeout(2_000L) { receivedPing.await() }
        assertEquals(1, pingJson.int("id"))

        val localCursorJson = withTimeout(2_000L) { receivedLocalCursor.await() }
        assertEquals(false, localCursorJson.bool("localCursor"))

        // Zero additional official relay dials (only the initial Control Lane).
        assertEquals(1, officialRelayDialCount.get())

        rdSession.close()
        channel.stop()
        hostJob.cancel()
        hostScope.cancel()
    }

    // ==================== Control Decoder Bounds, Fail-Closed Session & Start/Stop Races ====================

    @Test
    fun `RemoteDesktopControlDecoder advances past malformed payloads, resets on bad length, and caps buffer size`() {
        val decoder = RemoteDesktopControlDecoder()

        // 1. Invalid UTF-8 payload throws INVALID_CONTROL_JSON, advances readOffset, and compacts.
        val badUtf8Frame = byteArrayOf(0, 0, 0, 2, 0xFF.toByte(), 0xFE.toByte())
        val utf8Err = assertThrows(RemoteDesktopBinaryException::class.java) {
            decoder.push(badUtf8Frame)
        }
        assertEquals(RemoteDesktopBinaryException.Reason.INVALID_CONTROL_JSON, utf8Err.reason)
        assertEquals(0, decoder.bufferedBytes)

        // Subsequent valid frame decodes cleanly instead of wedging on the prior malformed bytes.
        val validPing = RemoteDesktopBinaryCodec.encodeControlMessage(
            RemoteDesktopViewerToHostControl.SessionPing(id = 9, sentAtMs = 123L).toJson(),
        )
        val afterUtf8 = decoder.push(validPing)
        assertEquals(1, afterUtf8.size)
        assertEquals("session.ping", afterUtf8[0].str("type"))
        assertEquals(9, afterUtf8[0].int("id"))

        // 2. Invalid JSON payload (valid UTF-8, not a JSON object) throws and does not wedge readOffset.
        val arrayBytes = "[1,2,3]".toByteArray(Charsets.UTF_8)
        val badJsonFrame = ByteArray(4 + arrayBytes.size).also {
            it[3] = arrayBytes.size.toByte()
            arrayBytes.copyInto(it, destinationOffset = 4)
        }
        val jsonErr = assertThrows(RemoteDesktopBinaryException::class.java) {
            decoder.push(badJsonFrame)
        }
        assertEquals(RemoteDesktopBinaryException.Reason.INVALID_CONTROL_JSON, jsonErr.reason)
        assertEquals(0, decoder.bufferedBytes)
        assertEquals(1, decoder.push(validPing).size)

        // 3. Invalid frame length resets buffer so repeated pushes cannot accumulate memory.
        val lengthErr = assertThrows(RemoteDesktopBinaryException::class.java) {
            decoder.push(byteArrayOf(0, 0, 0, 0, 1, 2, 3, 4))
        }
        assertEquals(RemoteDesktopBinaryException.Reason.INVALID_CONTROL_LENGTH, lengthErr.reason)
        assertEquals(0, decoder.bufferedBytes)
        assertEquals(0, decoder.bufferCapacity)

        // 4. Hard buffer cap rejects oversized input with PAYLOAD_TOO_LARGE and resets buffer.
        val capped = RemoteDesktopControlDecoder(maxBufferBytes = 1024)
        // Declare a valid 600-byte frame, feed partial 500 bytes, then push 600 more (> 1024 cap).
        val partialHeaderAndBody = ByteArray(500).also {
            it[2] = 0x02 // 0x0258 = 600
            it[3] = 0x58
        }
        assertTrue(capped.push(partialHeaderAndBody).isEmpty())
        assertEquals(500, capped.bufferedBytes)
        val capErr = assertThrows(RemoteDesktopBinaryException::class.java) {
            capped.push(ByteArray(600))
        }
        assertEquals(RemoteDesktopBinaryException.Reason.PAYLOAD_TOO_LARGE, capErr.reason)
        assertEquals(0, capped.bufferedBytes)
        assertEquals(0, capped.bufferCapacity)

        // 5. Video stream decoder enforces its hard buffer cap and resets on overflow.
        val cappedVideo = RemoteDesktopVideoStreamDecoder(maxBufferBytes = 1024)
        val videoCapErr = assertThrows(RemoteDesktopBinaryException::class.java) {
            cappedVideo.push(ByteArray(1025))
        }
        assertEquals(RemoteDesktopBinaryException.Reason.PAYLOAD_TOO_LARGE, videoCapErr.reason)
    }

    @Test
    fun `readControlLoop fails closed on invalid UTF-8 and invalid frame length without leaking memory`() = runBlocking {
        for (badPayload in listOf(
            // Invalid UTF-8 bytes with valid frame length 2
            byteArrayOf(0, 0, 0, 2, 0xFF.toByte(), 0xFE.toByte()),
            // Invalid control frame length (0)
            byteArrayOf(0, 0, 0, 0),
            // Invalid control frame length (65537 > MAX_CONTROL_MESSAGE_BYTES)
            byteArrayOf(0, 1, 0, 1),
            // Invalid JSON object (valid UTF-8)
            byteArrayOf(0, 0, 0, 7) + "notjson".toByteArray(Charsets.UTF_8),
        )) {
            val hostScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
            val controlStreamDeferred = CompletableDeferred<MuxStream>()
            val videoStreamDeferred = CompletableDeferred<MuxStream>()
            val harness = createInMemoryDataLaneHarness(
                scope = hostScope,
                onIncoming = { req ->
                    val plugin = req.target as LaneTarget.Plugin
                    val stream = req.accept(initWindow = req.initWindow)
                    when (plugin.channel) {
                        RemoteDesktopBinaryConstants.CONTROL_CHANNEL -> controlStreamDeferred.complete(stream)
                        RemoteDesktopBinaryConstants.VIDEO_CHANNEL -> videoStreamDeferred.complete(stream)
                    }
                },
            )

            val session = RemoteDesktopBinarySession.attach(harness.lane, ownsLane = true)
            val hostControl = withTimeout(2_000L) { controlStreamDeferred.await() }
            val hostVideo = withTimeout(2_000L) { videoStreamDeferred.await() }

            // Wait for LIVE phase so both loops are active.
            withTimeout(2_000L) {
                for (ev in session.events) {
                    if (ev is RemoteDesktopBinaryInbound.PhaseChanged && ev.phase == RemoteDesktopBinaryInbound.Phase.LIVE) {
                        break
                    }
                }
            }

            // Inject malformed bytes on rd/control.
            hostControl.write(badPayload)

            // Session must immediately emit Error("internal") and close (never swallow and hang).
            val terminalEvents = ArrayList<RemoteDesktopBinaryInbound>()
            withTimeout(2_000L) {
                for (ev in session.events) {
                    terminalEvents.add(ev)
                }
            }

            val errEvent = terminalEvents.filterIsInstance<RemoteDesktopBinaryInbound.Error>().singleOrNull()
            assertNotNull(errEvent, "Expected a single Error event for malformed rd/control payload")
            assertEquals("internal", errEvent!!.error.code)
            assertTrue(session.isClosed)

            // Owned lane and both host streams must tear down promptly.
            withTimeout(2_000L) {
                while (!harness.lane.isClosed || !hostControl.isClosed || !hostVideo.isClosed || harness.hostMux.activeCount != 0) {
                    delay(10L)
                }
            }
            assertTrue(harness.lane.isClosed)
            assertEquals(0, harness.hostMux.activeCount)

            harness.close()
            hostScope.cancel()
        }
    }

    @Test
    fun `readVideoLoop emits Closed and tears down session when rd-video closes independently`() = runBlocking {
        val hostScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val controlStreamDeferred = CompletableDeferred<MuxStream>()
        val videoStreamDeferred = CompletableDeferred<MuxStream>()
        val harness = createInMemoryDataLaneHarness(
            scope = hostScope,
            onIncoming = { req ->
                val plugin = req.target as LaneTarget.Plugin
                val stream = req.accept(initWindow = req.initWindow)
                when (plugin.channel) {
                    RemoteDesktopBinaryConstants.CONTROL_CHANNEL -> controlStreamDeferred.complete(stream)
                    RemoteDesktopBinaryConstants.VIDEO_CHANNEL -> videoStreamDeferred.complete(stream)
                }
            },
        )

        val session = RemoteDesktopBinarySession.attach(harness.lane, ownsLane = false)
        val hostControl = withTimeout(2_000L) { controlStreamDeferred.await() }
        val hostVideo = withTimeout(2_000L) { videoStreamDeferred.await() }

        withTimeout(2_000L) {
            for (ev in session.events) {
                if (ev is RemoteDesktopBinaryInbound.PhaseChanged && ev.phase == RemoteDesktopBinaryInbound.Phase.LIVE) {
                    break
                }
            }
        }

        // Cancel rd/video independently while rd/control remains open.
        hostVideo.cancel()

        val remaining = ArrayList<RemoteDesktopBinaryInbound>()
        withTimeout(2_000L) {
            for (ev in session.events) {
                remaining.add(ev)
            }
        }

        val closedEvent = remaining.filterIsInstance<RemoteDesktopBinaryInbound.Closed>().singleOrNull()
        assertNotNull(closedEvent, "Expected Closed event when rd/video drops independently")
        assertTrue(closedEvent!!.transportDropped)
        assertEquals(RemoteDesktopRouteKind.P2P, closedEvent.routeKind)
        assertTrue(session.isClosed)

        withTimeout(2_000L) {
            while (!hostControl.isClosed || harness.lane.activeStreams != 0 || harness.hostMux.activeCount != 0) {
                delay(10L)
            }
        }
        assertFalse(harness.lane.isClosed)
        assertEquals(0, harness.lane.activeStreams)
        assertEquals(0, harness.hostMux.activeCount)

        harness.close()
        hostScope.cancel()
    }

    @Test
    fun `readVideoLoop does not emit duplicate Closed after server session-closed on rd-control`() = runBlocking {
        val hostScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val controlStreamDeferred = CompletableDeferred<MuxStream>()
        val videoStreamDeferred = CompletableDeferred<MuxStream>()
        val harness = createInMemoryDataLaneHarness(
            scope = hostScope,
            onIncoming = { req ->
                val plugin = req.target as LaneTarget.Plugin
                val stream = req.accept(initWindow = req.initWindow)
                when (plugin.channel) {
                    RemoteDesktopBinaryConstants.CONTROL_CHANNEL -> controlStreamDeferred.complete(stream)
                    RemoteDesktopBinaryConstants.VIDEO_CHANNEL -> videoStreamDeferred.complete(stream)
                }
            },
        )

        val session = RemoteDesktopBinarySession.attach(harness.lane, ownsLane = false)
        val hostControl = withTimeout(2_000L) { controlStreamDeferred.await() }
        val hostVideo = withTimeout(2_000L) { videoStreamDeferred.await() }

        withTimeout(2_000L) {
            for (ev in session.events) {
                if (ev is RemoteDesktopBinaryInbound.PhaseChanged && ev.phase == RemoteDesktopBinaryInbound.Phase.LIVE) {
                    break
                }
            }
        }

        // Send graceful session.closed on rd/control, wait until viewer observes it, then cancel rd/video.
        val closedJson = jsonObj(
            "type" to "session.closed",
            "viewerId" to session.viewerId,
            "reason" to "host_stopped",
        )
        hostControl.write(RemoteDesktopBinaryCodec.encodeControlMessage(closedJson))

        var sawServerClosed = false
        val postServerEvents = ArrayList<RemoteDesktopBinaryInbound>()
        withTimeout(2_000L) {
            for (ev in session.events) {
                if (!sawServerClosed) {
                    if (ev is RemoteDesktopBinaryInbound.Control &&
                        ev.message is RemoteDesktopHostToViewerControl.SessionClosed
                    ) {
                        sawServerClosed = true
                        hostVideo.cancel()
                        hostControl.cancel()
                    }
                } else {
                    postServerEvents.add(ev)
                }
            }
        }
        assertTrue(sawServerClosed)
        assertTrue(
            postServerEvents.filterIsInstance<RemoteDesktopBinaryInbound.Closed>().isEmpty(),
            "Should not emit transport-dropped Closed after server session.closed",
        )
        assertTrue(session.isClosed)

        harness.close()
        hostScope.cancel()
    }

    @Test
    fun `concurrent attach and close never leaks owned lane or streams on shared lane`() = runBlocking {
        // Part 1: ownsLane = true — immediate close and raced close during control/video open must always close the lane.
        repeat(20) { iteration ->
            val hostScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
            val gateControl = CompletableDeferred<Unit>()
            val sawControlOpen = CompletableDeferred<Unit>()
            val gateVideo = CompletableDeferred<Unit>()
            val sawVideoOpen = CompletableDeferred<Unit>()

            val harness = createInMemoryDataLaneHarness(
                scope = hostScope,
                onIncoming = { req ->
                    val plugin = req.target as LaneTarget.Plugin
                    when (plugin.channel) {
                        RemoteDesktopBinaryConstants.CONTROL_CHANNEL -> {
                            sawControlOpen.complete(Unit)
                            hostScope.launch {
                                gateControl.await()
                                runCatching { req.accept(initWindow = req.initWindow) }
                            }
                        }
                        RemoteDesktopBinaryConstants.VIDEO_CHANNEL -> {
                            sawVideoOpen.complete(Unit)
                            hostScope.launch {
                                gateVideo.await()
                                runCatching { req.accept(initWindow = req.initWindow) }
                            }
                        }
                    }
                },
            )

            val session = RemoteDesktopBinarySession.attach(harness.lane, ownsLane = true)
            when (iteration % 3) {
                0 -> {
                    // Close immediately before runAttached may even start.
                    session.close()
                    gateControl.complete(Unit)
                    gateVideo.complete(Unit)
                }
                1 -> {
                    // Close concurrently as rd/control lane.ack is sent.
                    withTimeout(2_000L) { sawControlOpen.await() }
                    gateControl.complete(Unit)
                    session.close()
                    gateVideo.complete(Unit)
                }
                else -> {
                    // Allow rd/control, then close concurrently as rd/video lane.ack is sent.
                    gateControl.complete(Unit)
                    withTimeout(2_000L) { sawVideoOpen.await() }
                    gateVideo.complete(Unit)
                    session.close()
                }
            }

            assertSettles("Owned lane or host stream leaked on iteration $iteration") {
                harness.lane.isClosed && harness.hostMux.activeCount == 0
            }
            assertTrue(session.isClosed)

            harness.close()
            hostScope.cancel()
        }

        // Part 2: ownsLane = false (shared lane) — racing close during rd/control and rd/video open must leak zero streams.
        val sharedHostScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val currentControlSaw = AtomicReference<CompletableDeferred<Unit>?>(null)
        val currentControlGate = AtomicReference<CompletableDeferred<Unit>?>(null)
        val currentVideoSaw = AtomicReference<CompletableDeferred<Unit>?>(null)
        val currentVideoGate = AtomicReference<CompletableDeferred<Unit>?>(null)

        val sharedHarness = createInMemoryDataLaneHarness(
            scope = sharedHostScope,
            onIncoming = { req ->
                val plugin = req.target as LaneTarget.Plugin
                when (plugin.channel) {
                    RemoteDesktopBinaryConstants.CONTROL_CHANNEL -> {
                        val saw = currentControlSaw.get()
                        val gate = currentControlGate.get()
                        saw?.complete(Unit)
                        sharedHostScope.launch {
                            gate?.await()
                            runCatching { req.accept(initWindow = req.initWindow) }
                        }
                    }
                    RemoteDesktopBinaryConstants.VIDEO_CHANNEL -> {
                        val saw = currentVideoSaw.get()
                        val gate = currentVideoGate.get()
                        saw?.complete(Unit)
                        sharedHostScope.launch {
                            gate?.await()
                            runCatching { req.accept(initWindow = req.initWindow) }
                        }
                    }
                }
            },
        )

        repeat(20) { iteration ->
            val sawCtrl = CompletableDeferred<Unit>()
            val gateCtrl = CompletableDeferred<Unit>()
            val sawVid = CompletableDeferred<Unit>()
            val gateVid = CompletableDeferred<Unit>()
            currentControlSaw.set(sawCtrl)
            currentControlGate.set(gateCtrl)
            currentVideoSaw.set(sawVid)
            currentVideoGate.set(gateVid)

            val session = RemoteDesktopBinarySession.attach(sharedHarness.lane, ownsLane = false)
            when (iteration % 3) {
                0 -> {
                    session.close()
                    gateCtrl.complete(Unit)
                    gateVid.complete(Unit)
                }
                1 -> {
                    withTimeout(2_000L) { sawCtrl.await() }
                    gateCtrl.complete(Unit)
                    session.close()
                    gateVid.complete(Unit)
                }
                else -> {
                    gateCtrl.complete(Unit)
                    withTimeout(2_000L) { sawVid.await() }
                    gateVid.complete(Unit)
                    session.close()
                }
            }

            assertSettles("Stream leaked on iteration $iteration") {
                sharedHarness.lane.activeStreams == 0 && sharedHarness.hostMux.activeCount == 0
            }
            assertTrue(session.isClosed)
            assertFalse(sharedHarness.lane.isClosed, "Shared lane must remain open when ownsLane=false")
        }

        sharedHarness.close()
        sharedHostScope.cancel()
    }
}

// ==================== Test Helpers ====================

/**
 * Waits until [settled] holds and keeps holding. A host that accepts a stream just after the viewer
 * gave it up counts it until the viewer's cancel arrives, so a count can be 0, then 1, then 0 for good.
 */
private suspend fun assertSettles(message: String, settled: () -> Boolean) {
    var held = 0
    val done = withTimeoutOrNull(5_000L) {
        while (held < 5) {
            held = if (settled()) held + 1 else 0
            delay(5L)
        }
        true
    }
    assertTrue(done == true, message)
}

private class InMemoryDataLaneHarness(
    val lane: ClientDataLane,
    val hostMux: StreamMux,
    private val closeFn: () -> Unit,
) {
    fun close() = closeFn()
}

private suspend fun createInMemoryDataLaneHarness(
    scope: CoroutineScope,
    routeKind: DataLaneRouteKind = DataLaneRouteKind.P2P,
    onIncoming: (MuxIncomingRequest) -> Unit,
): InMemoryDataLaneHarness {
    val hostKey = NoiseKeyPair.generate()
    val deviceKey = NoiseKeyPair.generate()
    val pipe = InMemoryTransportPair()
    val hostMuxDeferred = CompletableDeferred<StreamMux>()

    val hostJob = scope.launch {
        try {
            val hs = NoiseHandshake(
                pattern = NoisePattern.IK,
                role = NoiseHandshake.Role.Responder { true },
                staticKey = hostKey,
            )
            hs.readMessage(pipe.right.receive())
            pipe.right.send(hs.writeMessage())
            val ciphers = hs.split()
            val sendCh = NoiseChannel(ciphers)
            val recvCh = NoiseChannel(ciphers)

            recvCh.open(pipe.right.receive()) as NoiseChannel.Message.Json
            val muxTransport = NoiseStreamMuxTransport(pipe.right, sendCh)
            muxTransport.sendRawJson(
                jsonObj(
                    "type" to "welcome",
                    "protocol" to PROTOCOL_VERSION,
                    "host" to jsonObj("name" to "Test Host", "platform" to "darwin", "version" to "1.0.0"),
                    "features" to JsonArray(listOf(JsonPrimitive(DATA_LANE_FEATURE))),
                    "terminal" to false,
                    "addresses" to JsonArray(emptyList()),
                ),
            )
            val mux = StreamMux(
                role = StreamMuxRole.RESPONDER,
                transport = muxTransport,
                onIncoming = onIncoming,
            )
            hostMuxDeferred.complete(mux)
            try {
                while (true) {
                    val message = recvCh.open(pipe.right.receive()) ?: continue
                    when (message) {
                        is NoiseChannel.Message.Bytes -> mux.handleBytes(message.stream, message.data)
                        is NoiseChannel.Message.Json -> mux.handleJson(message.value)
                    }
                }
            } finally {
                mux.close()
            }
        } catch (_: Throwable) {
            if (!hostMuxDeferred.isCompleted) {
                hostMuxDeferred.cancel()
            }
        }
    }

    val lane = ClientDataLane.handshake(
        transport = pipe.left,
        hostKey = hostKey.publicKey,
        deviceKey = deviceKey,
        client = ClientInfo(version = "0.0.36"),
        routeKind = routeKind,
    )
    val hostMux = withTimeout(2_000L) { hostMuxDeferred.await() }
    return InMemoryDataLaneHarness(
        lane = lane,
        hostMux = hostMux,
        closeFn = {
            lane.close()
            pipe.left.close()
            pipe.right.close()
            hostMux.close()
            hostJob.cancel()
        },
    )
}

private class InMemoryTransportPair {
    private val leftToRight = Channel<ByteArray>(Channel.UNLIMITED)
    private val rightToLeft = Channel<ByteArray>(Channel.UNLIMITED)

    val left: Transport = PipeTransport(sendCh = leftToRight, recvCh = rightToLeft)
    val right: Transport = PipeTransport(sendCh = rightToLeft, recvCh = leftToRight)

    private class PipeTransport(
        private val sendCh: Channel<ByteArray>,
        private val recvCh: Channel<ByteArray>,
    ) : Transport {
        @Volatile
        private var closed = false
        override fun send(message: ByteArray) {
            if (closed || !sendCh.trySend(message.copyOf()).isSuccess) {
                throw TransportException(TransportException.Reason.CLOSED, "Pipe closed")
            }
        }
        override suspend fun receive(): ByteArray {
            val res = recvCh.receiveCatching()
            return res.getOrNull() ?: throw TransportException(TransportException.Reason.CLOSED, "Pipe closed")
        }
        override fun close() {
            closed = true
            sendCh.close()
            recvCh.close()
        }
    }
}

/** Fake RelaySocket that immediately joins the host pipe without network I/O. */
private class FakeRelaySocket(
    private val pipe: Transport,
) : RelaySocket {
    private val recvCh = Channel<RelaySocketMessage>(Channel.UNLIMITED)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private var started = false

    override suspend fun open() = Unit

    override fun send(message: RelaySocketMessage) {
        when (message) {
            is RelaySocketMessage.Text -> {
                if (!started) {
                    started = true
                    recvCh.trySend(RelaySocketMessage.Text("""{"type":"joined"}"""))
                    scope.launch {
                        while (true) {
                            val data = try { pipe.receive() } catch (_: Throwable) { break }
                            recvCh.trySend(RelaySocketMessage.Data(data))
                        }
                        recvCh.close()
                    }
                }
            }
            is RelaySocketMessage.Data -> pipe.send(message.data)
        }
    }

    override suspend fun receive(): RelaySocketMessage =
        recvCh.receiveCatching().getOrNull() ?: throw RelaySocketClosedException(1000)

    override suspend fun drained(below: Int) = Unit

    override fun close() {
        pipe.close()
        scope.cancel()
        recvCh.close()
    }
}

private fun launchFakeControlHost(
    scope: CoroutineScope,
    transport: Transport,
    hostKey: NoiseKeyPair,
    features: Set<String>,
    peerSystem: P2PPeerSystem? = null,
    onDataChannelAccepted: ((DataChannelTransport) -> Unit)? = null,
) = scope.launch {
    val hs = NoiseHandshake(
        pattern = NoisePattern.IK,
        role = NoiseHandshake.Role.Responder { true },
        staticKey = hostKey,
    )
    hs.readMessage(transport.receive())
    transport.send(hs.writeMessage())
    val ciphers = hs.split()
    val sendCh = NoiseChannel(ciphers)
    val recvCh = NoiseChannel(ciphers)
    val sendLock = Any()

    fun sendJson(obj: JsonObject) {
        synchronized(sendLock) {
            for (frame in sendCh.seal(NoiseChannel.Message.Json(obj))) {
                transport.send(frame)
            }
        }
    }

    val answers = peerSystem?.let { sys ->
        PeerAnswers(
            system = sys,
            sendMessage = { msg -> runCatching { sendJson(msg.toJson()) } },
            acceptChannel = { tr, label ->
                if (label == P2pChannelLabel.DATA) {
                    onDataChannelAccepted?.invoke(tr)
                }
            },
        )
    }

    try {
        while (true) {
            val frame = transport.receive()
            val msg = recvCh.open(frame) as? NoiseChannel.Message.Json ?: continue
            val value = msg.value
            when (value.str("type")) {
                "hello" -> {
                    sendJson(
                        jsonObj(
                            "type" to "welcome",
                            "protocol" to PROTOCOL_VERSION,
                            "host" to jsonObj("name" to "Test Host", "platform" to "darwin", "version" to "1.0.0"),
                            "features" to JsonArray(features.map { JsonPrimitive(it) }),
                            "terminal" to false,
                            "addresses" to JsonArray(emptyList()),
                        ),
                    )
                }
                "ping" -> sendJson(pongMessage())
                else -> {
                    if (P2pMessage.isP2pMessage(value)) {
                        P2pMessage.fromJson(value)?.let { answers?.signal(it) }
                    }
                }
            }
        }
    } catch (_: Throwable) {
    } finally {
        answers?.close()
    }
}

private suspend fun runFakeRemoteDesktopDataHost(
    scope: CoroutineScope,
    transport: Transport,
    hostKey: NoiseKeyPair,
    openedChannels: CopyOnWriteArrayList<String>,
    receivedControlMeta: CompletableDeferred<JsonObject>,
    receivedVideoMeta: CompletableDeferred<JsonObject>,
    receivedAck: CompletableDeferred<JsonObject>,
    receivedPing: CompletableDeferred<JsonObject>,
    receivedLocalCursor: CompletableDeferred<JsonObject>,
) {
    val hs = NoiseHandshake(
        pattern = NoisePattern.IK,
        role = NoiseHandshake.Role.Responder { true },
        staticKey = hostKey,
    )
    hs.readMessage(transport.receive())
    transport.send(hs.writeMessage())
    val ciphers = hs.split()
    val sendCh = NoiseChannel(ciphers)
    val recvCh = NoiseChannel(ciphers)

    // Expect hello { role: "data" } and reply welcome with data-lane feature.
    val helloFrame = recvCh.open(transport.receive()) as NoiseChannel.Message.Json
    assertEquals("data", helloFrame.value.str("role"))

    val muxTransport = NoiseStreamMuxTransport(transport, sendCh)
    muxTransport.sendRawJson(
        jsonObj(
            "type" to "welcome",
            "protocol" to PROTOCOL_VERSION,
            "host" to jsonObj("name" to "Studio Mac", "platform" to "darwin", "version" to "1.0.0"),
            "features" to JsonArray(listOf(JsonPrimitive(DATA_LANE_FEATURE))),
            "terminal" to false,
            "addresses" to JsonArray(emptyList()),
        ),
    )

    val mux = StreamMux(
        role = StreamMuxRole.RESPONDER,
        transport = muxTransport,
        onIncoming = { req ->
            val pluginTarget = req.target as LaneTarget.Plugin
            assertEquals(RemoteDesktopBinaryConstants.PLUGIN_ID, pluginTarget.pluginId)
            openedChannels.add(pluginTarget.channel)
            val stream = req.accept(initWindow = req.initWindow)
            when (pluginTarget.channel) {
                RemoteDesktopBinaryConstants.CONTROL_CHANNEL -> {
                    assertEquals(RemoteDesktopBinaryConstants.CONTROL_INIT_WINDOW, req.initWindow)
                    val meta = req.meta!!
                    receivedControlMeta.complete(meta)
                    val viewerId = meta.str("viewerId")!!
                    scope.launch {
                        // Send session.ready immediately.
                        val ready = jsonObj(
                            "type" to "session.ready",
                            "viewerId" to viewerId,
                            "mode" to "control",
                            "displays" to JsonArray(emptyList()),
                            "activeDisplayIndex" to 0,
                            "codec" to "h264",
                            "hardware" to true,
                            "width" to 1920,
                            "height" to 1080,
                        )
                        stream.write(RemoteDesktopBinaryCodec.encodeControlMessage(ready))

                        val ctrlDecoder = RemoteDesktopControlDecoder()
                        for (ev in stream.events) {
                            if (ev is MuxStreamEvent.Data) {
                                stream.consume(ev.data.size)
                                for (msg in ctrlDecoder.push(ev.data)) {
                                    when (msg.str("type")) {
                                        "video.ack" -> receivedAck.complete(msg)
                                        "session.setLocalCursor" -> receivedLocalCursor.complete(msg)
                                        "session.ping" -> {
                                            receivedPing.complete(msg)
                                            val pong = jsonObj(
                                                "type" to "session.pong",
                                                "id" to (msg.int("id") ?: 0),
                                                "sentAtMs" to (msg["sentAtMs"] ?: JsonPrimitive(0)),
                                                "hostTimeMs" to 99999L,
                                            )
                                            stream.write(RemoteDesktopBinaryCodec.encodeControlMessage(pong))
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                RemoteDesktopBinaryConstants.VIDEO_CHANNEL -> {
                    assertEquals(RemoteDesktopBinaryConstants.VIDEO_INIT_WINDOW, req.initWindow)
                    receivedVideoMeta.complete(req.meta!!)
                    scope.launch {
                        val packet = RemoteDesktopVideoPacket(
                            kind = RemoteDesktopFrameKind.KEY,
                            displayIndex = 0,
                            cursorIncluded = false,
                            hardwareEncoded = true,
                            seq = 1u,
                            timestampUs = 1_000_000uL,
                            width = 1920,
                            height = 1080,
                            payload = byteArrayOf(0x00, 0x00, 0x00, 0x02, 0x65, 0x01),
                        )
                        stream.write(RemoteDesktopBinaryCodec.encodeVideoPacket(packet))
                    }
                }
            }
        },
    )

    try {
        while (true) {
            val message = recvCh.open(transport.receive()) ?: continue
            when (message) {
                is NoiseChannel.Message.Bytes -> mux.handleBytes(message.stream, message.data)
                is NoiseChannel.Message.Json -> mux.handleJson(message.value)
            }
        }
    } catch (_: Throwable) {
    } finally {
        mux.close()
    }
}
