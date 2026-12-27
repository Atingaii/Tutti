package sh.kettu.kit.remote

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.onSubscription
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.HostEvent
import sh.kettu.kit.core.arr
import sh.kettu.kit.core.int
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.core.obj
import sh.kettu.kit.core.str
import sh.kettu.kit.model.HostSettings
import sh.kettu.kit.model.ModelJson
import sh.kettu.kit.model.PairedDevice
import sh.kettu.kit.model.RelayReport
import sh.kettu.kit.model.RemoteAccessStatus
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.net.InetAddress
import java.nio.file.Files
import java.security.KeyStore
import java.security.cert.X509Certificate
import java.time.Instant
import java.time.ZoneOffset
import java.util.concurrent.TimeUnit
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLServerSocket
import kotlinx.serialization.decodeFromString

class RelayAndChannelFlowTest {

    @Test
    fun `relay-vectors 完整协议、签名区域列表、规则过滤、排序、统计与自建中继向量验证`() {
        val root = loadTestResourceJson("relay-vectors.json")
        assertTrue(root.str("source")!!.startsWith("KettuAI/Kettu "))

        // 1. 主机 ID 与 Base32 往返
        val keyObj = root.obj("key")!!
        val pubKey = Base64Url.decode(keyObj.str("publicKey")!!)!!
        val hostId = keyObj.str("id")!!
        assertEquals(hostId, Relay.hostId(pubKey))
        assertTrue(Relay.isHostId(hostId))
        assertEquals(hostId, Relay.base32(Relay.idBytes(hostId)!!))
        assertNull(Relay.idBytes("NOT-AN-ID"))
        assertNull(Relay.idBytes(hostId.dropLast(1) + "7"))

        // 2. 路径与 WebSocket URL
        val connectPath = root.obj("paths")!!.str("connect")!!
        assertEquals(connectPath, Relay.connectPath(hostId))
        assertEquals("wss://relay.kettu.sh$connectPath", Relay.socketUrl("https://relay.kettu.sh", connectPath))
        assertEquals("ws://localhost:8798/v1", Relay.socketUrl("http://localhost:8798", "/v1"))

        // 3. 关闭码映射
        val closes = root.obj("closes")!!
        assertEquals(RelayRefusal.entries.size, closes.size)
        for ((codeStr, reason) in closes) {
            assertEquals(reason.jsonPrimitive.content, RelayRefusal.fromCloseCode(codeStr.toInt())?.rawValue)
        }
        assertNull(RelayRefusal.fromCloseCode(1000))
        assertNull(RelayRefusal.fromCloseCode(1006))

        // 4. connect / joined / drain 消息
        val drain = root.obj("drain")!!
        val deviceMessages = root.obj("deviceMessages")!!
        val validDevice = deviceMessages.arr("valid")!!.map { it.jsonPrimitive.content }
        assertEquals(drain.str("connect"), Relay.connectMessage("access-token"))
        assertTrue(Relay.connectMessage("access-token") in validDevice)
        assertTrue(Relay.connectMessage(null) in validDevice)
        assertFalse(Relay.connectMessage(null).contains("token"))
        assertTrue(Relay.isJoined("""{"type":"joined"}"""))
        assertFalse(Relay.isJoined("pong"))
        assertTrue(Relay.isDrain(drain.str("message")!!))
        assertFalse(Relay.isDrain("""{"type":"joined"}"""))

        // 5. origin 与 isTrusted
        assertEquals("https://relay.kettu.sh", Relay.origin("https://relay.kettu.sh/"))
        assertEquals("https://relay.kettu.sh", Relay.origin("https://Relay.Kettu.sh:443/v1"))
        assertEquals("http://localhost:8798", Relay.origin("http://localhost:8798"))
        assertNull(Relay.origin("wss://relay.kettu.sh"))
        assertNull(Relay.origin("https://user:pass@relay.kettu.sh"))
        assertTrue(Relay.isTrusted("https://hk.relay.kettu.sh", Relay.MAIN))
        assertFalse(Relay.isTrusted("http://relay.kettu.sh", Relay.MAIN))
        assertFalse(Relay.isTrusted("https://evilkettu.sh", Relay.MAIN))
        assertTrue(Relay.isTrusted("http://localhost:8798", "http://localhost:8798"))
        assertFalse(Relay.isTrusted("http://localhost:8799", "http://localhost:8798"))
        assertFalse(Relay.isTrusted("http://evil.localhost:8798", "http://localhost:8798"))
        assertFalse(Relay.isTrusted("http://10.0.0.2:8798", "http://10.0.0.1:8798"))

        // 6. 签名区域列表验签与规则过滤
        val regionsObj = root.obj("regions")!!
        val testKey = regionsObj.obj("key")!!
        val testKeys = mapOf(testKey.str("id")!! to testKey.str("publicKey")!!)
        val main = regionsObj.str("main")!!

        val signed = SignedRegionList.fromJson(regionsObj.obj("signed"))!!
        val verified = RelayRegions.verify(signed, main, testKeys)!!
        assertEquals(42, verified.serial)
        assertEquals(listOf("hk-1", "sh-1", "tyo-2", "main"), verified.regions.map { it.id })
        assertEquals("A1l5acSz3nk-OfVkdXoabfGkc-1e1RuvNnxBpGujxxw", verified.regionById("sh-1")?.pin)
        assertEquals(ListedRegion.State.PROBE, verified.regionById("tyo-2")?.state)

        // 规则过滤向量 regionRules
        val rulesObj = regionsObj.obj("regionRules")!!
        val rulesVerified = RelayRegions.verify(SignedRegionList.fromJson(rulesObj.obj("signed"))!!, main, testKeys)!!
        assertEquals(rulesObj.arr("kept")!!.map { it.jsonPrimitive.content }, rulesVerified.regions.map { it.id })

        // 拒绝向量（未知密钥 / 篡改负载 / 错误签名）
        val refusedRegions = regionsObj.obj("refused")!!
        for (k in listOf("unknownKey", "tampered", "badSignature")) {
            val badSigned = SignedRegionList.fromJson(refusedRegions.obj(k))!!
            assertNull(RelayRegions.verify(badSigned, main, testKeys), "应拒绝 $k")
        }

        // 7. 通道消息 relay.regions 与全路径排序
        val channelObj = root.obj("channel")!!
        val chanRegions = channelObj.obj("regions")!!
        for (v in chanRegions.arr("valid")!!) {
            assertNotNull(RelayRegionsMessage.fromJson(v))
        }
        for (inv in chanRegions.arr("invalid")!!) {
            assertNull(RelayRegionsMessage.fromJson(inv))
        }
        val firstValidMsg = RelayRegionsMessage.fromJson(chanRegions.arr("valid")!![0])!!
        val rankedObj = chanRegions.obj("ranked")!!
        val deviceRtts = rankedObj.obj("device")!!.mapValues { it.value.jsonPrimitive.intOrNull!! }
        val hostLegs = firstValidMsg.regions.mapNotNull { entry ->
            verified.regionById(entry.id)?.let { HostLegRegion(it, entry.rtt) }
        }
        val ranked = RelayRegions.rank(hostLegs) { deviceRtts[it.origin] }
        assertEquals(rankedObj.arr("order")!!.map { it.jsonPrimitive.content }, ranked.map { it.id })

        // 8. 每日统计分位数与上报格式
        val reportObj = root.obj("report")!!
        val rtts = reportObj.arr("rtts")!!.map { it.jsonPrimitive.intOrNull!! }
        assertEquals(50 to 90, RelayRegions.percentiles(rtts))
        val stats = RelayStats()
        val day1 = Instant.parse("2026-11-14T12:00:00Z").toEpochMilli()
        val day2 = Instant.parse("2026-11-15T08:00:00Z").toEpochMilli()
        for (sample in rtts) stats.sample("hk-1", sample, day1, ZoneOffset.UTC)
        repeat(12) { stats.connected("hk-1", true, day1, ZoneOffset.UTC) }
        stats.connected("hk-1", false, day1, ZoneOffset.UTC)
        repeat(3) { stats.connected("sh-1", false, day1, ZoneOffset.UTC) }
        val dueBody = stats.due(day2, app = "desktop", zone = ZoneOffset.UTC)
        assertEquals(reportObj.obj("body"), dueBody)

        // 9. 自建中继（ownRelay）向量校验
        val own = root.obj("ownRelay")!!
        val accessKey = own.str("accessKey")!!
        val pin = own.str("pin")!!
        val ownInfo = RelayInfo.fromJson(own.obj("info"))!!
        assertTrue(Relay.ACCESS_KEY_FEATURE in ownInfo.features)
        assertEquals("dev", ownInfo.version)
        assertEquals(
            OwnRelay.Link("https://203.0.113.7:7443", accessKey, pin),
            OwnRelay.parse(" https://203.0.113.7:7443/#key=$accessKey&pin=$pin\n"),
        )
        for (badLink in own.arr("invalidLinks")!!) {
            assertNull(OwnRelay.parse(badLink.jsonPrimitive.content))
        }
        assertNull(OwnRelay.problem("https://relay.example.com"))
        assertNull(OwnRelay.problem("http://127.0.0.1:7080"))
        assertEquals(OwnRelay.AddressProblem.HTTP, OwnRelay.problem("http://relay.example.com"))
        assertEquals(OwnRelay.AddressProblem.KETTU, OwnRelay.problem("https://relay.kettu.sh"))

        val ownPairing = own.obj("pairing")!!
        val parsedOwnCode = PairingCode.parseFragment(ownPairing.str("text")!!)!!
        assertEquals(PairingCode.PINNED_VERSION, parsedOwnCode.version)
        assertEquals(pin, parsedOwnCode.relay?.pin)
        assertFalse(parsedOwnCode.needsAccount(Relay.MAIN))
    }

    @Test
    fun `PathTimes 直连优先、明显更快切换与失败惩罚算法测试`() {
        var now = 1_000L
        val times = PathTimes(nowMs = { now })
        val direct = PathRef("direct 192.168.1.8 47821", relay = false)
        val relay = PathRef("relay https://relay.kettu.sh", relay = true)

        // Direct 110ms (score 38.5 / 1.2 = 32.08) vs relay 100ms (score 35.0): direct ranks first.
        times.sample(direct.key, 110.0)
        times.sample(relay.key, 100.0)
        assertEquals(listOf(direct, relay), times.rank(listOf(relay, direct)))
        // Composite score gain is too small (35.0 - 32.08 < 25.0) -> do not churn.
        assertFalse(times.shouldMove(from = relay, to = direct, failing = false))

        // Direct 60ms (score 21.0 / 1.2 = 17.5) still has gain 17.5 < MIN_MOVE_GAIN (25.0) -> hold.
        repeat(5) { times.sample(direct.key, 60.0) }
        assertFalse(times.shouldMove(from = relay, to = direct, failing = false))

        // Direct 10ms (score 3.5 / 1.2 = 2.92): ratio <= 0.7 and gain 32.08 >= 25.0 -> switch.
        repeat(5) { times.sample(direct.key, 10.0) }
        assertTrue(times.shouldMove(from = relay, to = direct, failing = false))

        // Sudden slow ping (> 2x median) triggers a re-compare signal.
        assertTrue(times.sample(direct.key, 50.0))

        // Two recent failures add fixed-step penalty (+240) so relay overtakes direct.
        times.failed(direct.key, atMs = now)
        times.failed(direct.key, atMs = now)
        assertEquals(listOf(relay, direct), times.rank(listOf(direct, relay), atMs = now))
        // After the 10-minute failure window expires, direct ranks ahead again.
        now += PathTimes.FAILURE_WINDOW_MS + 1
        assertEquals(listOf(direct, relay), times.rank(listOf(direct, relay), atMs = now))
    }

    @Test
    fun `RemoteChannel 完整扫码配对、RPC、事件流、断线重连与协议 v2 会话恢复测试`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-remote-ch").toFile()
        val storeFile = File(dir, "known-hosts.json")
        try {
            val hostKey = NoiseKeyPair.generate()
            val deviceKey = NoiseKeyPair.generate()
            val secret = ByteArray(32) { it.toByte() }
            val store = KnownHostStore(storeFile)
            val addr = DirectAddress("127.0.0.1", 47123)

            // 简易模拟主机端：支持首次配对（IKpsk1）以及后续断线恢复（IK + resume）
            var connectionCount = 0
            val receivedHellos = mutableListOf<JsonObject>()
            var currentHostTransport: MemoryTransport? = null
            var hostReceivedEventsCount = 0
            val resumeTokenValue = "tok_resume_v2_test"

            suspend fun serveHostConnection(transport: MemoryTransport, isFirstPairing: Boolean) {
                val hs = NoiseHandshake(
                    pattern = if (isFirstPairing) NoisePattern.IKpsk1 else NoisePattern.IK,
                    role = NoiseHandshake.Role.Responder { true },
                    staticKey = hostKey,
                    psk = if (isFirstPairing) secret else null,
                )
                hs.readMessage(transport.receive())
                transport.send(hs.writeMessage())
                val ch = NoiseChannel(hs.split())

                fun sendJson(obj: JsonObject) {
                    for (f in ch.seal(NoiseChannel.Message.Json(obj))) transport.send(f)
                }

                // 读取 hello
                var hello: JsonObject? = null
                while (hello == null) {
                    val m = ch.open(transport.receive())
                    if (m is NoiseChannel.Message.Json) hello = m.value.jsonObject
                }
                receivedHellos.add(hello)
                val resumeObj = hello.obj("resume")
                val isResumed = resumeObj?.str("token") == resumeTokenValue

                val welcome = LinkedHashMap<String, kotlinx.serialization.json.JsonElement>()
                welcome["type"] = JsonPrimitive("welcome")
                welcome["protocol"] = JsonPrimitive(4)
                welcome["host"] = jsonObj("name" to "Studio", "platform" to "darwin", "version" to "0.3.0")
                welcome["features"] = kotlinx.serialization.json.JsonArray(listOf(JsonPrimitive("bytes"), JsonPrimitive("standby")))
                welcome["terminal"] = JsonPrimitive(true)
                welcome["addresses"] = kotlinx.serialization.json.JsonArray(listOf(jsonObj("host" to "192.168.1.20", "port" to 47123)))
                welcome["device"] = jsonObj("id" to "dev-1", "name" to "Pixel")
                welcome["resume"] = JsonPrimitive(resumeTokenValue)
                if (isResumed) {
                    welcome["resumed"] = jsonObj("request" to hostReceivedEventsCount)
                }
                sendJson(JsonObject(welcome))

                // 推一条事件给客户端
                if (isFirstPairing) {
                    sendJson(jsonObj("type" to "event", "event" to jsonObj("type" to "session.updated", "id" to "s-1")))
                }

                // 处理请求循环
                try {
                    while (true) {
                        val m = ch.open(transport.receive()) as? NoiseChannel.Message.Json ?: continue
                        when (m.value.str("type")) {
                            "request" -> {
                                val id = m.value.int("id")!!
                                hostReceivedEventsCount = maxOf(hostReceivedEventsCount, id)
                                val method = m.value.str("method")
                                val params = m.value.jsonObject["params"]
                                if (method == "echo") {
                                    sendJson(jsonObj("type" to "response", "id" to id, "result" to params))
                                }
                            }
                            "ping" -> sendJson(pongMessage())
                        }
                    }
                } catch (_: Throwable) {
                }
            }

            val fastTiming = RemoteChannel.Timing(
                attemptMs = 5_000L,
                pairingMs = 8_000L,
                reconnectingMs = 5_000L,
                backoffMs = 50L,
                maxBackoffMs = 200L,
                quietMs = 10_000L,
                answerMs = 5_000L,
            )

            val code = PairingCode.create(hostKey.publicKey, secret, listOf(addr))
            val channel = RemoteChannel(
                pairingCode = code,
                device = PairingDevice("Pixel", "Android"),
                client = ClientInfo(version = "0.1.0", platform = "android"),
                deviceKey = { deviceKey },
                store = store,
                timing = fastTiming,
            ) { target ->
                if (target != addr) throw TransportException(TransportException.Reason.CLOSED)
                val (devEnd, hostEnd) = MemoryTransport.pair()
                currentHostTransport = hostEnd
                val first = (connectionCount++ == 0)
                launch { serveHostConnection(hostEnd, first) }
                devEnd
            }

            val firstEventSubscribed = CompletableDeferred<Unit>()
            val firstEventDeferred = async {
                withTimeout(3_000L) {
                    (channel.events as SharedFlow<HostEvent>)
                        .onSubscription { firstEventSubscribed.complete(Unit) }
                        .first()
                }
            }
            withTimeout(3_000L) { firstEventSubscribed.await() }

            // 1. 完成首次扫码配对
            var confirmingCalled = false
            val pairedHost = channel.pair { confirmingCalled = true }
            assertTrue(confirmingCalled)
            assertEquals("Studio", pairedHost.name)
            assertEquals(ConnectionState.Online, channel.connectionState.value)
            assertTrue(channel.hasFeature("bytes"))
            assertTrue(channel.hasFeature("standby"))
            assertEquals(1, KnownHostStore(storeFile).hosts.size)

            // 2. 验证事件流 HostEvent
            val event: HostEvent = firstEventDeferred.await()
            assertEquals("session.updated", event.name)
            assertEquals("s-1", event.payload.str("id"))

            // 3. 验证 RPC 往返
            val echoed = channel.request("echo", jsonObj("msg" to "你好 Kettu"))
            assertEquals("你好 Kettu", echoed.str("msg"))

            // 4. 模拟服务端断线，验证自动重连并通过 v2 resume 恢复会话
            val resumedSubscribed = CompletableDeferred<Unit>()
            val resumedSignal = async {
                withTimeout(5_000L) {
                    (channel.messages as SharedFlow<ChannelMessage>)
                        .onSubscription { resumedSubscribed.complete(Unit) }
                        .first { it is ChannelMessage.Resumed }
                }
            }
            withTimeout(5_000L) { resumedSubscribed.await() }
            currentHostTransport?.close()
            resumedSignal.await()
            // RemoteChannel emits Resumed just before transitioning connectionState to Online.
            withTimeout(5_000L) {
                channel.connectionState.first { it == ConnectionState.Online }
            }
            assertEquals(ConnectionState.Online, channel.connectionState.value)
            assertEquals(2, receivedHellos.size)
            assertNull(receivedHellos[1]["device"])
            assertEquals(resumeTokenValue, receivedHellos[1].obj("resume")?.str("token"))

            // 恢复后继续正常 RPC
            val echoed2 = channel.request("echo", jsonObj("after" to "resume"))
            assertEquals("resume", echoed2.str("after"))

            channel.stop()
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun `RelayPin DER 证书 SPKI 提取与 RelayDial 错峰并发拨号测试`() = runBlocking {
        // 1. 构造最小合法 X.509 DER 结构测试 RelayPin.subjectPublicKeyInfo 与 pin 计算
        fun derWrap(tag: Int, content: ByteArray): ByteArray {
            val lenBytes = if (content.size < 128) {
                byteArrayOf(content.size.toByte())
            } else {
                byteArrayOf(0x81.toByte(), content.size.toByte())
            }
            return CryptoPrimitives.concat(byteArrayOf(tag.toByte()), lenBytes, content)
        }
        val dummySpki = derWrap(0x30, byteArrayOf(1, 2, 3, 4, 5, 6, 7, 8))
        val version = derWrap(0xa0, byteArrayOf(0x02, 0x01, 0x02))
        val skipped = derWrap(0x02, byteArrayOf(0x01))
        val tbs = derWrap(0x30, CryptoPrimitives.concat(version, skipped, skipped, skipped, skipped, skipped, dummySpki))
        val fakeCertDer = derWrap(0x30, tbs)
        assertEquals(Base64Url.encode(CryptoPrimitives.sha256(dummySpki)), RelayPin.pin(fakeCertDer))
        assertNull(RelayPin.pin(byteArrayOf(0x01, 0x02)))

        // 2. RelayDial 错峰拨号：首个返回 offline(4404)，第二个成功 joined
        class StubSocket(
            private val mode: String,
        ) : RelaySocket {
            var closed = false
            private var sent = false
            override suspend fun open() {
                if (mode == "down") throw RuntimeException("network unreachable")
            }

            override fun send(message: RelaySocketMessage) {
                sent = true
            }

            override suspend fun receive(): RelaySocketMessage {
                return when (mode) {
                    "offline" -> throw RelaySocketClosedException(RelayRefusal.OFFLINE.closeCode)
                    "forbidden" -> throw RelaySocketClosedException(RelayRefusal.FORBIDDEN.closeCode)
                    "joined" -> RelaySocketMessage.Text("""{"type":"joined"}""")
                    else -> {
                        delay(5_000L)
                        throw RelaySocketClosedException(null)
                    }
                }
            }

            override suspend fun drained(below: Int) = Unit
            override fun close() {
                closed = true
            }
        }

        val hostId = Relay.hostId(ByteArray(32) { 5 })
        val result = RelayDial.dial(
            relays = listOf(
                RelayEndpoint("https://a.relay.kettu.sh"),
                RelayEndpoint("https://b.relay.kettu.sh"),
            ),
            id = hostId,
            token = "tok",
            timeoutMs = 2_000L,
            staggerMs = 50L,
            open = { url, _ ->
                if ("a.relay" in url) StubSocket("offline") else StubSocket("joined")
            },
        )
        assertTrue(result is RelayDialResult.Joined)
        assertEquals("https://b.relay.kettu.sh", (result as RelayDialResult.Joined).relay)

        // 全部被拒绝且包含 4403 时返回 Forbidden
        val first = RelayEndpoint("https://a.relay.kettu.sh", tier = 10)
        val backup = RelayEndpoint("https://b.relay.kettu.sh", tier = 50)
        suspend fun tiered(mode: String, cooling: Boolean = false, delayMs: Long = 3000L): String {
            val route = RelayDial.dial(
                relays = listOf(backup, first), id = hostId, token = "tok",
                timeoutMs = 1000L, mode = RelayRoutingMode.PRIORITY, tierStaggerMs = delayMs,
                isCoolingDown = { it == first.origin && cooling },
                open = { url, _ -> StubSocket(if ("a.relay" in url) mode else "joined") },
            )
            return (route as RelayDialResult.Joined).relay
        }
        assertEquals(first.origin, tiered("joined"))
        assertEquals(backup.origin, tiered("offline"))
        assertEquals(backup.origin, tiered("joined", cooling = true))
        assertEquals(backup.origin, tiered("stalled", delayMs = 20L))

        val forbidden = RelayDial.dial(
            relays = listOf(
                RelayEndpoint("https://a.relay.kettu.sh"),
                RelayEndpoint("https://b.relay.kettu.sh"),
            ),
            id = hostId,
            token = "tok",
            timeoutMs = 1_000L,
            staggerMs = 20L,
            open = { url, _ ->
                if ("a.relay" in url) StubSocket("offline") else StubSocket("forbidden")
            },
        )
        assertEquals(RelayDialResult.Forbidden, forbidden)
    }

    @Test
    fun `RemoteChannel 自建中继配对、无令牌直拨、忽略官方开关与运行时切换中继跟迁测试`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-own-relay-ch").toFile()
        val storeFile = File(dir, "known-hosts.json")
        try {
            val hostKey = NoiseKeyPair.generate()
            val deviceKey = NoiseKeyPair.generate()
            val secret = ByteArray(32) { (it + 11).toByte() }
            val store = KnownHostStore(storeFile)
            val relayId = Relay.hostId(ByteArray(32) { 0x42 })
            val originA = "https://198.51.100.10:7443"
            val pinA = Base64Url.encode(ByteArray(32) { 0x1a })
            val originB = "https://203.0.113.20:8443"
            val pinB = Base64Url.encode(ByteArray(32) { 0x2b })

            val relayA = HostRelay(id = relayId, urls = listOf(originA), pin = pinA)
            val relayB = HostRelay(id = relayId, urls = listOf(originB), pin = pinB)

            // 记录每次拨号参数与设备发出的 connect 文本消息
            val dialedCalls = java.util.Collections.synchronizedList(mutableListOf<Triple<String, String?, String>>())
            var currentHostTransport: MemoryTransport? = null
            var sendRelayMove: ((HostRelay?) -> Unit)? = null
            var modeB = "online" // 可切换 online / offline / down

            // 将 MemoryTransport 包装成支持 joined 握手的内存 RelaySocket
            class BridgedRelaySocket(
                private val url: String,
                private val pin: String?,
                private val onConnectText: (String) -> Unit,
                private val mem: MemoryTransport,
            ) : RelaySocket {
                private var joinedDelivered = false
                override suspend fun open() = Unit
                override fun send(message: RelaySocketMessage) {
                    when (message) {
                        is RelaySocketMessage.Text -> onConnectText(message.text)
                        is RelaySocketMessage.Data -> mem.send(message.data)
                    }
                }

                override suspend fun receive(): RelaySocketMessage {
                    if (!joinedDelivered) {
                        joinedDelivered = true
                        return RelaySocketMessage.Text("""{"type":"joined"}""")
                    }
                    return try {
                        RelaySocketMessage.Data(mem.receive())
                    } catch (_: Throwable) {
                        throw RelaySocketClosedException(1000)
                    }
                }

                override suspend fun drained(below: Int) = mem.drained(below)
                override fun close() = mem.close()
            }

            class FailingRelaySocket(private val closeCode: Int?) : RelaySocket {
                override suspend fun open() {
                    if (closeCode == null) throw RuntimeException("unreachable")
                }
                override fun send(message: RelaySocketMessage) = Unit
                override suspend fun receive(): RelaySocketMessage = throw RelaySocketClosedException(closeCode)
                override suspend fun drained(below: Int) = Unit
                override fun close() = Unit
            }

            suspend fun serveHost(transport: MemoryTransport, isPairing: Boolean, advertised: HostRelay) {
                val hs = NoiseHandshake(
                    pattern = if (isPairing) NoisePattern.IKpsk1 else NoisePattern.IK,
                    role = NoiseHandshake.Role.Responder { true },
                    staticKey = hostKey,
                    psk = if (isPairing) secret else null,
                )
                hs.readMessage(transport.receive())
                transport.send(hs.writeMessage())
                val ch = NoiseChannel(hs.split())
                fun sendJson(obj: JsonObject) {
                    for (f in ch.seal(NoiseChannel.Message.Json(obj))) transport.send(f)
                }
                while (true) {
                    val m = ch.open(transport.receive())
                    if (m is NoiseChannel.Message.Json) break
                }
                val relayJson = jsonObj(
                    "id" to advertised.id,
                    "urls" to kotlinx.serialization.json.JsonArray(advertised.urls.map { JsonPrimitive(it) }),
                    "pin" to advertised.pin,
                )
                sendJson(
                    jsonObj(
                        "type" to "welcome",
                        "protocol" to 4,
                        "host" to jsonObj("name" to "OwnRelayMac", "platform" to "darwin", "version" to "0.2.0"),
                        "features" to kotlinx.serialization.json.JsonArray(listOf(JsonPrimitive("bytes"))),
                        "terminal" to false,
                        "addresses" to kotlinx.serialization.json.JsonArray(emptyList()),
                        "relay" to relayJson,
                        "device" to jsonObj("id" to "dev-own", "name" to "Pixel"),
                    ),
                )
                sendRelayMove = { next ->
                    val nextJson = if (next == null) {
                        kotlinx.serialization.json.JsonNull
                    } else {
                        jsonObj(
                            "id" to next.id,
                            "urls" to kotlinx.serialization.json.JsonArray(next.urls.map { JsonPrimitive(it) }),
                            "pin" to next.pin,
                        )
                    }
                    sendJson(jsonObj("type" to "relay", "relay" to nextJson))
                }
                try {
                    while (true) {
                        val m = ch.open(transport.receive()) as? NoiseChannel.Message.Json ?: continue
                        when (m.value.str("type")) {
                            "request" -> {
                                val id = m.value.int("id")!!
                                val params = m.value.jsonObject["params"]
                                sendJson(jsonObj("type" to "response", "id" to id, "result" to params))
                            }
                            "ping" -> sendJson(pongMessage())
                        }
                    }
                } catch (_: Throwable) {
                }
            }

            var hostSessionCount = 0
            val fastTiming = RemoteChannel.Timing(
                attemptMs = 2_000L,
                pairingMs = 4_000L,
                reconnectingMs = 100L,
                backoffMs = 40L,
                maxBackoffMs = 120L,
                quietMs = 1_000L,
                answerMs = 500L,
            )

            // 刻意把 official relay 设为禁用（allowed = { false }），且调用 token() 直接失败，
            // 验证自建中继完全不依赖账号登录与官方中继开关。
            val relayAccess = RemoteChannel.RelayAccess(
                main = Relay.MAIN,
                token = { throw AssertionError("自建中继绝不应请求账号令牌") },
                allowed = { false },
                staggerMs = 30L,
                open = { url, pin ->
                    when {
                        url.startsWith("wss://198.51.100.10:7443/") -> {
                            val (devEnd, hostEnd) = MemoryTransport.pair()
                            currentHostTransport = hostEnd
                            val first = (hostSessionCount++ == 0)
                            launch { serveHost(hostEnd, first, relayA) }
                            BridgedRelaySocket(url, pin, { text -> dialedCalls.add(Triple(url, pin, text)) }, devEnd)
                        }
                        url.startsWith("wss://203.0.113.20:8443/") -> {
                            when (modeB) {
                                "offline" -> FailingRelaySocket(RelayRefusal.OFFLINE.closeCode)
                                "down" -> FailingRelaySocket(null)
                                else -> {
                                    val (devEnd, hostEnd) = MemoryTransport.pair()
                                    currentHostTransport = hostEnd
                                    hostSessionCount++
                                    launch { serveHost(hostEnd, false, relayB) }
                                    BridgedRelaySocket(url, pin, { text -> dialedCalls.add(Triple(url, pin, text)) }, devEnd)
                                }
                            }
                        }
                        else -> FailingRelaySocket(null)
                    }
                },
            )

            // 1. 使用 v3 带 pin 的配对码通过自建中继 A 配对（无直连地址）
            val code = PairingCode.create(hostKey.publicKey, secret, emptyList(), relayA)
            assertEquals(PairingCode.PINNED_VERSION, code.version)
            assertFalse(code.needsAccount(Relay.MAIN))

            val channel = RemoteChannel(
                pairingCode = code,
                device = PairingDevice("Pixel", "Android"),
                client = ClientInfo(version = "0.1.0", platform = "android"),
                deviceKey = { deviceKey },
                store = store,
                relay = relayAccess,
                timing = fastTiming,
            ) { throw TransportException(TransportException.Reason.CLOSED) }

            val paired = channel.pair()
            assertEquals("OwnRelayMac", paired.name)
            assertEquals(relayA, paired.relay)
            assertEquals(HostReach.Relay(originA, null, own = true), channel.reachState.value)
            assertEquals(1, dialedCalls.size)
            assertEquals(pinA, dialedCalls[0].second)
            assertFalse(dialedCalls[0].third.contains("token"), "自建中继 connect 消息绝不能携带 token")

            // 2. 调用 relayChanged()（官方中继关闭）不影响自建中继在线状态与 RPC
            channel.relayChanged()
            val echo1 = channel.request("echo", jsonObj("step" to "on-relay-A"))
            assertEquals("on-relay-A", echo1.str("step"))

            // 3. 主机下发 relay 切换到自建中继 B 并断开旧连接，验证客户端持久化并自动跟迁到 B
            val hostMoved = async {
                withTimeout(4_000L) {
                    channel.hostState.first { it.relay == relayB }
                }
            }
            sendRelayMove?.invoke(relayB)
            hostMoved.await()
            assertEquals(relayB, KnownHostStore(storeFile).hosts.single().relay)

            val reachedB = async {
                withTimeout(4_000L) {
                    channel.reachState.first { it == HostReach.Relay(originB, null, own = true) }
                }
            }
            currentHostTransport?.close()
            reachedB.await()
            assertEquals(pinB, dialedCalls.last().second)
            val echo2 = channel.request("echo", jsonObj("step" to "migrated-to-B"))
            assertEquals("migrated-to-B", echo2.str("step"))

            // 4. 模拟自建中继 B 返回 4404（主机未在线），验证状态变为 Offline 且 reach 为 HOST_OFFLINE
            modeB = "offline"
            val offlineReached = async {
                withTimeout(4_000L) {
                    channel.reachState.first { it == HostReach.Missed(RelayProblem.HOST_OFFLINE) }
                }
            }
            currentHostTransport?.close()
            offlineReached.await()
            withTimeout(4_000L) {
                channel.connectionState.first { it is ConnectionState.Offline }
            }

            // 5. 模拟自建中继 B 不可达，验证 reach 为 UNREACHABLE 且状态转为 Failed(UNREACHABLE)
            modeB = "down"
            val downReached = async {
                withTimeout(4_000L) {
                    channel.reachState.first { it == HostReach.Missed(RelayProblem.UNREACHABLE) }
                }
            }
            channel.retry()
            downReached.await()
            withTimeout(4_000L) {
                channel.connectionState.first {
                    it is ConnectionState.Failed && it.problem == RelayProblem.UNREACHABLE
                }
            }

            channel.stop()
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun `RemoteAccessStatus 与 HostSettings 自建中继模型解码验证`() {
        val statusJson = """
            {
              "state": "on",
              "hostName": "Mac Studio",
              "systemName": "Mac Studio",
              "devices": [
                {"id": "d1", "name": "Pixel", "kind": "android", "platform": "android 16", "account": "acc-1"},
                {"id": "d2", "name": "Other", "kind": "ios", "platform": "ios 26", "account": "acc-2"}
              ],
              "online": ["d1"],
              "plainTextKey": false,
              "service": true,
              "account": "acc-1",
              "direct": {"state": "off"},
              "relay": {
                "state": "on",
                "own": {
                  "url": "https://203.0.113.7:7443",
                  "pinned": true,
                  "version": "0.1.2",
                  "rtt": 23.6,
                  "web": false,
                  "keyEnd": "ab12"
                },
                "relays": [
                  {"id": "own", "url": "https://203.0.113.7:7443", "connection": {"state": "connected"}}
                ]
              }
            }
        """.trimIndent()
        val status = ModelJson.decodeFromString<RemoteAccessStatus>(statusJson)
        assertEquals("on", status.state)
        assertEquals("acc-1", status.account)
        assertEquals("ab12", status.ownRelayKeyEnd)
        assertEquals("https://203.0.113.7:7443", status.ownRelay?.url)
        assertEquals(true, status.ownRelay?.pinned)
        assertEquals(24, status.ownRelay?.rtt)
        assertEquals("0.1.2", status.ownRelay?.version)
        assertEquals("connected", (status.relay as RelayReport.On).summary)
        assertFalse(status.isOtherAccount(status.devices[0]))
        assertTrue(status.isOtherAccount(status.devices[1]))

        val remoteJson = """
            {
              "enabled": true,
              "name": "Mac Studio",
              "direct": {"enabled": false, "port": 47821, "addresses": []},
              "terminal": true,
              "relay": false,
              "relayChoice": "own",
              "ownRelay": {"url": "https://203.0.113.7:7443", "pin": "A1l5acSz3nk-OfVkdXoabfGkc-1e1RuvNnxBpGujxxw"},
              "discoverable": false
            }
        """.trimIndent()
        val remote = ModelJson.decodeFromString<HostSettings.Remote>(remoteJson)
        assertEquals(HostSettings.RelayChoice.OWN, remote.choice)
        assertEquals("https://203.0.113.7:7443", remote.ownRelay?.url)
        assertEquals("A1l5acSz3nk-OfVkdXoabfGkc-1e1RuvNnxBpGujxxw", remote.ownRelay?.pin)
    }

    @Test
    fun `RelayPin 真实自签名 ECDSA TLS 证书匹配与错误指纹拒绝测试`() {
        val dir = Files.createTempDirectory("kettu-tls-pin-test").toFile()
        val ksFile = File(dir, "relay.p12")
        val password = "testpassword".toCharArray()
        try {
            // 使用 JDK 自带 keytool 生成裸 IP 自签名 ECDSA P-256 证书，模拟 kettu-relay IP 模式
            val proc = ProcessBuilder(
                "keytool", "-genkeypair",
                "-alias", "relay",
                "-keyalg", "EC", "-groupname", "secp256r1",
                "-sigalg", "SHA256withECDSA",
                "-dname", "CN=127.0.0.1",
                "-validity", "7",
                "-storetype", "PKCS12",
                "-keystore", ksFile.absolutePath,
                "-storepass", String(password),
            ).redirectErrorStream(true).start()
            assertEquals(0, proc.waitFor(), "keytool 生成测试证书失败: ${proc.inputStream.bufferedReader().readText()}")

            val keyStore = KeyStore.getInstance("PKCS12").apply {
                ksFile.inputStream().use { load(it, password) }
            }
            val cert = keyStore.getCertificate("relay") as X509Certificate
            val expectedPin = RelayPin.pin(cert)
            assertEquals(expectedPin, RelayPin.pin(cert.encoded))
            assertTrue(HostRelay.isPin(expectedPin))

            val kmf = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm()).apply {
                init(keyStore, password)
            }
            val serverCtx = SSLContext.getInstance("TLS").apply { init(kmf.keyManagers, null, null) }
            val serverSocket = serverCtx.serverSocketFactory.createServerSocket(0, 10, InetAddress.getByName("127.0.0.1")) as SSLServerSocket
            val port = serverSocket.localPort
            val serverThread = Thread {
                try {
                    repeat(2) {
                        val client = serverSocket.accept()
                        try {
                            val input = client.getInputStream().bufferedReader()
                            while (true) {
                                val line = input.readLine() ?: break
                                if (line.isEmpty()) break
                            }
                            val body = """{"relay":"kettu","features":["access-key"],"version":"test"}"""
                            val resp = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: ${body.length}\r\nConnection: close\r\n\r\n$body"
                            client.getOutputStream().write(resp.toByteArray(Charsets.UTF_8))
                            client.getOutputStream().flush()
                        } catch (_: Throwable) {
                        } finally {
                            runCatching { client.close() }
                        }
                    }
                } catch (_: Throwable) {
                }
            }.apply { isDaemon = true; start() }

            try {
                val base = OkHttpClient.Builder()
                    .connectTimeout(3, TimeUnit.SECONDS)
                    .readTimeout(3, TimeUnit.SECONDS)
                    .build()

                // 1. 正确 SPKI pin 应允许连接裸 IP 自签名证书
                val pinnedClient = RelayPin.applyPin(base, expectedPin)
                val okReq = Request.Builder().url("https://127.0.0.1:$port/v1").build()
                pinnedClient.newCall(okReq).execute().use { resp ->
                    assertEquals(200, resp.code)
                    val info = RelayInfo.fromJsonBytes(resp.body!!.bytes())
                    assertEquals("test", info?.version)
                }

                // 2. 错误 SPKI pin 必须被 TLS 拒绝
                val wrongPin = Base64Url.encode(ByteArray(32) { 0x7f })
                val wrongClient = RelayPin.applyPin(base, wrongPin)
                val failed = runCatching {
                    wrongClient.newCall(okReq).execute().close()
                }.isFailure
                assertTrue(failed, "错误 SPKI pin 应拒绝 TLS 握手")
            } finally {
                runCatching { serverSocket.close() }
                serverThread.join(1_000L)
            }
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun `多语言区域名称解析校验与按界面语言回退测试`() {
        val validPin = Base64Url.encode(ByteArray(32) { (it + 1).toByte() })
        val payload = Json.parseToJsonElement(
            """
            {
              "v": 1,
              "serial": 12,
              "issuedAt": 1000,
              "regions": [
                {
                  "id": "sh-1",
                  "name": "Shanghai",
                  "names": { "en": "Shanghai", "zh-CN": "上海" },
                  "url": "https://203.0.113.7:24443",
                  "pin": "$validPin",
                  "state": "active"
                },
                {
                  "id": "bad-1",
                  "name": "Bad",
                  "names": { "bad_locale": "非法" },
                  "url": "https://hk-1.relay.kettu.sh",
                  "state": "active"
                }
              ]
            }
            """.trimIndent(),
        )
        val parsed = RelayRegions.parseList(payload, Relay.MAIN)!!
        assertEquals(1, parsed.regions.size)
        val sh = parsed.regionById("sh-1")!!
        assertEquals("上海", sh.localizedName("zh-CN"))
        assertEquals("上海", sh.localizedName("zh-Hans"))
        assertEquals("上海", sh.localizedName("zh-TW"))
        assertEquals("Shanghai", sh.localizedName("en-US"))
        assertEquals("Shanghai", sh.localizedName("ja-JP"))
        assertEquals(
            "Shanghai",
            RelayRegions.localizedName("Shanghai", emptyMap(), "zh-CN"),
        )
    }
}
