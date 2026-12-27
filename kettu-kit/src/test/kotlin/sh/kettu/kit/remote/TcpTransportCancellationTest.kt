package sh.kettu.kit.remote

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Runnable
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlin.coroutines.CoroutineContext
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.int
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.core.str
import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketAddress
import java.net.SocketException
import java.nio.file.Files
import java.util.Collections
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

/**
 * 针对 KettuAI/Kettu#2667 的回归测试：
 * 覆盖 TCP 建连/读取取消、RemoteChannel 直连与中继握手竞争、扫码配对竞争及 OkHttpRelaySocket 打开竞态。
 */
class TcpTransportCancellationTest {

    @Test
    fun `TcpTransport connect 在阻塞建连期间被协程取消应在 500ms 内关闭 socket 并立即返回`() = runBlocking {
        val enteredConnect = CountDownLatch(1)
        val socketClosed = CountDownLatch(1)
        val connectUnblocked = CountDownLatch(1)

        // 模拟向黑洞/防火墙 IP 发起阻塞 10s 的 socket.connect()，只有在 close() 被调用时才立即解除阻塞并抛 SocketException
        val stallingSocket = object : Socket() {
            private val closedFlag = AtomicBoolean(false)

            override fun connect(endpoint: SocketAddress?, timeout: Int) {
                enteredConnect.countDown()
                try {
                    val closedEarly = socketClosed.await(timeout.toLong().coerceAtLeast(1_000L), TimeUnit.MILLISECONDS)
                    if (closedEarly || closedFlag.get()) {
                        throw SocketException("Socket closed")
                    }
                    throw java.net.SocketTimeoutException("connect timed out")
                } finally {
                    connectUnblocked.countDown()
                }
            }

            override fun close() {
                closedFlag.set(true)
                socketClosed.countDown()
                super.close()
            }

            override fun isClosed(): Boolean = closedFlag.get()
        }

        val job = launch(Dispatchers.Default) {
            TcpTransport.connect(
                address = DirectAddress("127.0.0.1", 47821),
                timeoutMs = 10_000,
                socketFactory = { stallingSocket },
            )
        }

        assertTrue(enteredConnect.await(2, TimeUnit.SECONDS), "应进入底层 socket.connect()")

        val startNs = System.nanoTime()
        job.cancel()
        withTimeout(15_000L) {
            job.join()
        }
        val elapsedMs = (System.nanoTime() - startNs) / 1_000_000L

        assertTrue(elapsedMs < 500L, "取消阻塞中的 TcpTransport.connect() 耗时过长: ${elapsedMs}ms")
        assertTrue(stallingSocket.isClosed, "取消后必须立即关闭底层 socket")
        assertTrue(connectUnblocked.await(1, TimeUnit.SECONDS), "底层阻塞 connect 线程必须因 close() 立即解除阻塞")
    }

    @Test
    fun `TcpTransport connect 在协程取消后才建连成功时必须立即关闭 socket 避免 FD 泄漏`() = runBlocking {
        val enteredConnect = CountDownLatch(1)
        val allowReturnSuccess = CountDownLatch(1)
        val closedCount = AtomicInteger(0)

        // 模拟极端竞态：socket.connect() 忽略首次 close 并在取消之后竟然正常返回，验证不会泄漏 socket
        val lateSuccessSocket = object : Socket() {
            override fun connect(endpoint: SocketAddress?, timeout: Int) {
                enteredConnect.countDown()
                allowReturnSuccess.await(3, TimeUnit.SECONDS)
            }

            override fun getInputStream(): InputStream = java.io.ByteArrayInputStream(ByteArray(0))
            override fun getOutputStream(): OutputStream = java.io.ByteArrayOutputStream()

            override fun close() {
                closedCount.incrementAndGet()
                super.close()
            }
        }

        val job = launch(Dispatchers.Default) {
            TcpTransport.connect(
                address = DirectAddress("127.0.0.1", 47821),
                timeoutMs = 10_000,
                socketFactory = { lateSuccessSocket },
            )
        }

        assertTrue(enteredConnect.await(2, TimeUnit.SECONDS))
        job.cancel()
        withTimeout(15_000L) { job.join() }

        // 让底层 connect 延迟成功返回
        allowReturnSuccess.countDown()
        withTimeout(15_000L) {
            while (closedCount.get() < 2) {
                delay(10L)
            }
        }
        assertTrue(closedCount.get() >= 2, "取消时以及迟到建连返回后均应关闭 socket，实际 close 次数=${closedCount.get()}")
    }

    @Test
    fun `TcpTransport receive 在阻塞等待数据时协程取消应在 500ms 内解除阻塞并关闭连接`() = runBlocking {
        ServerSocket(0, 4, InetAddress.getLoopbackAddress()).use { server ->
            val accepted = CompletableDeferred<java.net.Socket>()
            val acceptThread = Thread {
                runCatching { server.accept() }.onSuccess { accepted.complete(it) }
            }.apply {
                isDaemon = true
                start()
            }

            val transport = TcpTransport.connect(DirectAddress("127.0.0.1", server.localPort), timeoutMs = 3_000)
            val peerSocket = withTimeout(15_000L) { accepted.await() }
            try {
                val readJob = launch(Dispatchers.Default) {
                    transport.receive()
                }
                // 给读协程足够时间进入底层 blocking input.read()
                delay(120L)

                val startNs = System.nanoTime()
                readJob.cancel()
                withTimeout(15_000L) {
                    readJob.join()
                }
                val elapsedMs = (System.nanoTime() - startNs) / 1_000_000L
                assertTrue(elapsedMs < 500L, "取消阻塞中的 TcpTransport.receive() 耗时过长: ${elapsedMs}ms")
                assertTrue(readJob.isCancelled)
            } finally {
                transport.close()
                runCatching { peerSocket.close() }
                acceptThread.join(500)
            }
        }
    }

    @Test
    fun `RemoteChannel 已知主机在慢直连与快速中继竞争时应在远低于 attemptMs 内进入 Online 且关闭迟到直连`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-race-online").toFile()
        val storeFile = File(dir, "known-hosts.json")
        val directConnectBlockLatch = CountDownLatch(1)
        try {
            val hostKey = NoiseKeyPair.generate()
            val deviceKey = NoiseKeyPair.generate()
            val relayId = Relay.hostId(ByteArray(32) { 0x33 })
            val relayOrigin = "https://relay.kettu.sh"
            val hostRelay = HostRelay(id = relayId, urls = listOf(relayOrigin))
            val blackholeAddr = DirectAddress("192.0.2.10", 47821)

            val knownHost = KnownHost(
                name = "WorkMac",
                publicKey = hostKey.publicKey,
                addresses = listOf(blackholeAddr),
                relay = hostRelay,
            )

            // 模拟一个既无法及时响应取消、又在数秒后才返回的“卡死直连/慢 DNS”连接，
            // 验证 raceHandshakes 不会被败者阻塞，且迟到的直连传输会被及时关闭。
            val lateDirectReturned = CompletableDeferred<MemoryTransport>()

            var activeHostEnd: MemoryTransport? = null
            val hostServeJobs = Collections.synchronizedList(mutableListOf<kotlinx.coroutines.Job>())

            val relayAccess = RemoteChannel.RelayAccess(
                main = Relay.MAIN,
                token = { "test-access-token" },
                allowed = { true },
                staggerMs = 20L,
                open = { _, _ ->
                    val (devEnd, hostEnd) = MemoryTransport.pair()
                    activeHostEnd = hostEnd
                    hostServeJobs.add(launch { serveMockHost(hostEnd, hostKey, secret = null, relay = hostRelay) })
                    InstantJoinedRelaySocket(devEnd)
                },
            )

            val timing = RemoteChannel.Timing(
                attemptMs = 2_500L,
                pairingMs = 4_000L,
                reconnectingMs = 1_500L,
                backoffMs = 100L,
                maxBackoffMs = 300L,
                quietMs = 5_000L,
                answerMs = 2_000L,
            )

            val channel = RemoteChannel(
                host = knownHost,
                client = ClientInfo(version = "0.0.8", platform = "android"),
                deviceKey = { deviceKey },
                store = KnownHostStore(storeFile),
                relay = relayAccess,
                timing = timing,
            ) { _ ->
                // 故意用不可响应协程取消的阻塞等待模拟慢 DNS / 卡死直连（3.5 秒 > attemptMs）
                directConnectBlockLatch.await(3_500L, TimeUnit.MILLISECONDS)
                val (lateClient, lateServer) = MemoryTransport.pair()
                lateServer.close()
                lateDirectReturned.complete(lateClient)
                lateClient
            }

            val startNs = System.nanoTime()
            channel.start()
            withTimeout(15_000L) {
                channel.connectionState.first { it is ConnectionState.Online }
            }
            val elapsedMs = (System.nanoTime() - startNs) / 1_000_000L
            assertTrue(elapsedMs < 1_500L, "慢直连存在时通过中继上线耗时过长: ${elapsedMs}ms")
            assertTrue(channel.reachState.value is HostReach.Relay, "预期走中继上线，实际: ${channel.reachState.value}")

            // 验证 RPC 可用
            val echoed = withTimeout(15_000L) {
                channel.request("echo", jsonObj("ping" to "ok"))
            }
            assertEquals("ok", echoed.str("ping"))

            // 放行迟到的败者连接，确认 raceHandshakes 在取消后会自动关闭它，不产生连接泄漏
            directConnectBlockLatch.countDown()
            val lateTransport = withTimeout(15_000L) { lateDirectReturned.await() }
            withTimeout(15_000L) {
                while (!lateTransport.isClosed) {
                    delay(10L)
                }
            }
            assertTrue(lateTransport.isClosed, "迟到的败者直连传输必须被关闭")

            channel.stop()
            activeHostEnd?.close()
            for (j in hostServeJobs) j.cancel()
        } finally {
            directConnectBlockLatch.countDown()
            dir.deleteRecursively()
        }
    }

    @Test
    fun `RemoteChannel pair 扫码配对在慢直连与快速中继竞争时应迅速触发 confirming 并完成配对`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-race-pair").toFile()
        val storeFile = File(dir, "known-hosts.json")
        val directConnectBlockLatch = CountDownLatch(1)
        try {
            val hostKey = NoiseKeyPair.generate()
            val deviceKey = NoiseKeyPair.generate()
            val secret = ByteArray(32) { (it + 7).toByte() }
            val relayId = Relay.hostId(ByteArray(32) { 0x55 })
            val hostRelay = HostRelay(id = relayId, urls = listOf(Relay.MAIN))
            val blackholeAddr = DirectAddress("198.51.100.42", 47821)

            val code = PairingCode.create(
                hostKey = hostKey.publicKey,
                secret = secret,
                addresses = listOf(blackholeAddr),
                relay = hostRelay,
            )

            val hostJobs = Collections.synchronizedList(mutableListOf<kotlinx.coroutines.Job>())
            val relayAccess = RemoteChannel.RelayAccess(
                main = Relay.MAIN,
                token = { "pair-token" },
                allowed = { true },
                staggerMs = 20L,
                open = { _, _ ->
                    val (devEnd, hostEnd) = MemoryTransport.pair()
                    hostJobs.add(launch { serveMockHost(hostEnd, hostKey, secret = secret, relay = hostRelay) })
                    InstantJoinedRelaySocket(devEnd)
                },
            )

            val timing = RemoteChannel.Timing(
                attemptMs = 2_500L,
                pairingMs = 5_000L,
                reconnectingMs = 1_500L,
                backoffMs = 100L,
                maxBackoffMs = 300L,
                quietMs = 5_000L,
                answerMs = 2_000L,
            )

            val channel = RemoteChannel(
                pairingCode = code,
                device = PairingDevice("Pixel", "Android"),
                client = ClientInfo(version = "0.0.8", platform = "android"),
                deviceKey = { deviceKey },
                store = KnownHostStore(storeFile),
                relay = relayAccess,
                timing = timing,
            ) { _ ->
                // 模拟卡住超过 attemptMs 的直连尝试
                directConnectBlockLatch.await(3_500L, TimeUnit.MILLISECONDS)
                throw TransportException(TransportException.Reason.CLOSED, "模拟直连超时")
            }

            val confirmingTriggered = AtomicBoolean(false)
            val startNs = System.nanoTime()
            val paired = withTimeout(15_000L) {
                channel.pair { confirmingTriggered.set(true) }
            }
            val elapsedMs = (System.nanoTime() - startNs) / 1_000_000L

            assertTrue(confirmingTriggered.get(), "扫码配对应触发 confirming 回调")
            assertEquals("WorkMac", paired.name)
            assertEquals(ConnectionState.Online, channel.connectionState.value)
            assertTrue(elapsedMs < 1_500L, "慢直连存在时扫码配对耗时过长: ${elapsedMs}ms")

            channel.stop()
            for (j in hostJobs) j.cancel()
        } finally {
            directConnectBlockLatch.countDown()
            dir.deleteRecursively()
        }
    }

    @Test
    fun `RemoteChannel 竞争中若两条路径同时握手成功且通道被停止时应关闭败者与胜者传输避免泄漏`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-race-cleanup").toFile()
        val storeFile = File(dir, "known-hosts.json")
        try {
            val hostKey = NoiseKeyPair.generate()
            val deviceKey = NoiseKeyPair.generate()
            val relayId = Relay.hostId(ByteArray(32) { 0x66 })
            val hostRelay = HostRelay(id = relayId, urls = listOf(Relay.MAIN))
            val directAddr = DirectAddress("127.0.0.1", 47821)

            val knownHost = KnownHost(
                name = "WorkMac",
                publicKey = hostKey.publicKey,
                addresses = listOf(directAddr),
                relay = hostRelay,
            )

            // 两条路径都能完成 Noise 握手，但主机端故意不回 welcome：
            // 用确定性屏障确保直连与中继两条路径都进入握手阶段再同时回复握手消息，
            // 等胜者实际发出 hello 后立即 stop() 通道，验证胜者与败者传输全部关闭且不依赖固定 sleep。
            val openedClients = CopyOnWriteArrayList<MemoryTransport>()
            val enteredHandshakeCount = AtomicInteger(0)
            val releaseHandshakeReply = CompletableDeferred<Unit>()
            val helloReceived = CompletableDeferred<Unit>()
            val hostJobs = CopyOnWriteArrayList<kotlinx.coroutines.Job>()

            suspend fun handshakeOnlyHost(hostEnd: MemoryTransport) {
                try {
                    val hs = NoiseHandshake(
                        pattern = NoisePattern.IK,
                        role = NoiseHandshake.Role.Responder { true },
                        staticKey = hostKey,
                    )
                    hs.readMessage(hostEnd.receive())
                    if (enteredHandshakeCount.incrementAndGet() >= 2) {
                        releaseHandshakeReply.complete(Unit)
                    }
                    releaseHandshakeReply.await()
                    hostEnd.send(hs.writeMessage())
                    // 只有选出的 winner 会在握手后发送 hello；收到后再挂起等待客户端 stop() 关闭。
                    hostEnd.receive()
                    helloReceived.complete(Unit)
                    hostEnd.receive()
                } catch (_: Throwable) {
                }
            }

            val relayAccess = RemoteChannel.RelayAccess(
                main = Relay.MAIN,
                token = { "tok" },
                allowed = { true },
                staggerMs = 10L,
                open = { _, _ ->
                    val (devEnd, hostEnd) = MemoryTransport.pair()
                    openedClients.add(devEnd)
                    hostJobs.add(launch(Dispatchers.Default) { handshakeOnlyHost(hostEnd) })
                    InstantJoinedRelaySocket(devEnd)
                },
            )

            val channel = RemoteChannel(
                host = knownHost,
                client = ClientInfo(version = "0.0.8", platform = "android"),
                deviceKey = { deviceKey },
                store = KnownHostStore(storeFile),
                relay = relayAccess,
                timing = RemoteChannel.Timing(attemptMs = 15_000L),
            ) { _ ->
                val (devEnd, hostEnd) = MemoryTransport.pair()
                openedClients.add(devEnd)
                hostJobs.add(launch(Dispatchers.Default) { handshakeOnlyHost(hostEnd) })
                devEnd
            }

            try {
                channel.start()
                // 等待两条路径都进入握手并选出 winner 发出 hello（进入等待 welcome 状态）
                withTimeout(15_000L) {
                    helloReceived.await()
                }
                channel.stop()

                withTimeout(15_000L) {
                    while (openedClients.any { !it.isClosed }) {
                        delay(10L)
                    }
                }
                assertTrue(openedClients.size >= 2, "应同时打开直连与中继两条传输连接，实际=${openedClients.size}")
                assertTrue(
                    openedClients.all { it.isClosed },
                    "通道停止后所有胜者与败者传输均应关闭，未关闭数=${openedClients.count { !it.isClosed }}",
                )
            } finally {
                releaseHandshakeReply.complete(Unit)
                channel.stop()
                for (j in hostJobs) j.cancel()
            }
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun `RelayDial dial 在 joined 事件刚移交接收方时被取消也必须关闭 socket 避免泄漏`() = runBlocking {
        val queue = ArrayDeque<Runnable>()
        val manualDispatcher = object : CoroutineDispatcher() {
            override fun dispatch(context: CoroutineContext, block: Runnable) {
                queue.addLast(block)
            }
        }
        fun drainQueue() {
            while (queue.isNotEmpty()) queue.removeFirst().run()
        }

        val allowJoined = CompletableDeferred<Unit>()
        val closed = AtomicBoolean(false)
        val fakeSocket = object : RelaySocket {
            override suspend fun open() = Unit
            override fun send(message: RelaySocketMessage) = Unit
            override suspend fun receive(): RelaySocketMessage {
                allowJoined.await()
                return RelaySocketMessage.Text("""{"type":"joined"}""")
            }

            override suspend fun drained(below: Int) = Unit
            override fun close() {
                closed.set(true)
            }
        }

        val dialJob = launch(manualDispatcher) {
            RelayDial.dial(
                relays = listOf(RelayEndpoint(origin = Relay.MAIN, pin = null, sendsToken = true)),
                id = Relay.hostId(ByteArray(32) { 0x77 }),
                token = "tok",
                timeoutMs = 10_000L,
                open = { _, _ -> fakeSocket },
            )
        }
        // 排空队列：此时 RelayDial.dial 挂起在 events.receive()，launchAttempt 挂起在 socket.receive()
        drainQueue()

        // 放行 joined 并只执行 launchAttempt 这一步：
        // launchAttempt 调用 events.trySend(DialEvent.Joined(fakeSocket)) 把事件直接移交给挂起中的
        // events.receive() 续体并将 dialJob 的恢复任务入队。
        allowJoined.complete(Unit)
        assertTrue(queue.isNotEmpty(), "放行 joined 后应入队 launchAttempt 续体")
        queue.removeFirst().run()

        // 在 dialJob 的恢复续体真正执行前取消 dialJob，精确命中 Channel onUndeliveredElement 窗口。
        dialJob.cancel()
        drainQueue()

        assertTrue(closed.get(), "RelayDial.dial 在 joined 移交窗口被取消时必须关闭已接通的 RelaySocket")
    }

    @Test
    fun `OkHttpRelaySocket 在 newWebSocket 返回前触发 onOpen 时首条 send 帧绝不丢失且已关闭时立即取消`() = runBlocking {
        // 场景 1：模拟 OkHttp 后台线程在 client.newWebSocket() 返回并赋值 webSocket 之前就先回调 onOpen()
        val sentTexts = Collections.synchronizedList(mutableListOf<String>())
        val openCallbackInvoked = CountDownLatch(1)
        val allowNewWebSocketReturn = CountDownLatch(1)
        val cancelledCount = AtomicInteger(0)

        val fakeClient = object : OkHttpClient() {
            override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
                val fakeWs = object : WebSocket {
                    override fun request(): Request = request
                    override fun queueSize(): Long = 0L
                    override fun send(text: String): Boolean {
                        sentTexts.add(text)
                        return true
                    }

                    override fun send(bytes: ByteString): Boolean = true
                    override fun close(code: Int, reason: String?): Boolean = true
                    override fun cancel() {
                        cancelledCount.incrementAndGet()
                    }
                }
                val response = Response.Builder()
                    .request(request)
                    .protocol(Protocol.HTTP_1_1)
                    .code(101)
                    .message("Switching Protocols")
                    .build()

                // 另起线程在 newWebSocket 返回之前触发 onOpen，强行放大初始化竞态窗口
                Thread {
                    listener.onOpen(fakeWs, response)
                    openCallbackInvoked.countDown()
                }.start()

                assertTrue(openCallbackInvoked.await(2, TimeUnit.SECONDS))
                // 延迟返回，确保 open() 恢复后的第一次 send() 发生在 newWebSocket() 返回之前
                allowNewWebSocketReturn.await(500, TimeUnit.MILLISECONDS)
                return fakeWs
            }
        }

        val relaySocket = OkHttpRelaySocket(
            url = "wss://relay.kettu.sh/v1/connect/test",
            pin = null,
            baseClient = fakeClient,
        )

        val opener = async(Dispatchers.IO) {
            relaySocket.open()
        }
        // 另起协程等待 open() 释放后立即发送 connect 帧，再放行 newWebSocket() 返回
        // 注意：若 open() 在调用线程阻塞在 newWebSocket() 上，需要由第二个并发协程/或异步触发 open()，
        // 这里用第二个等待方在 onOpen 触发后立刻验证 open() 或直接在一个独立线程里调用 send！
        assertTrue(openCallbackInvoked.await(2, TimeUnit.SECONDS))
        // 在 newWebSocket() 尚未返回时，直接调用 send() —— 修复前此时 webSocket 仍为 null 会静默丢帧！
        relaySocket.send(RelaySocketMessage.Text("""{"type":"connect","token":"abc"}"""))
        allowNewWebSocketReturn.countDown()
        withTimeout(15_000L) { opener.await() }

        assertEquals(
            listOf("""{"type":"connect","token":"abc"}"""),
            sentTexts,
            "onOpen 触发后首条 send() 帧不应因为 webSocket 尚未赋值而被丢弃",
        )
        relaySocket.close()

        // 场景 2：在 onOpen 回调到达前已经 close()，onOpen 应立即 cancel(webSocket) 且不让 open() 成功返回
        val closedCancelled = AtomicInteger(0)
        val listenerReady = CompletableDeferred<Pair<WebSocket, WebSocketListener>>()
        val capturedRequest = CompletableDeferred<Request>()
        val clientForCloseRace = object : OkHttpClient() {
            override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
                capturedRequest.complete(request)
                val ws = object : WebSocket {
                    override fun request(): Request = request
                    override fun queueSize(): Long = 0L
                    override fun send(text: String): Boolean = true
                    override fun send(bytes: ByteString): Boolean = true
                    override fun close(code: Int, reason: String?): Boolean = true
                    override fun cancel() {
                        closedCancelled.incrementAndGet()
                    }
                }
                listenerReady.complete(ws to listener)
                return ws
            }
        }
        val socket2 = OkHttpRelaySocket(
            url = "wss://relay.kettu.sh/v1/connect/test2",
            pin = null,
            baseClient = clientForCloseRace,
        )
        val openJob = launch(Dispatchers.IO) {
            try {
                socket2.open()
            } catch (_: Throwable) {
            }
        }
        val (ws2, listener2) = withTimeout(15_000L) { listenerReady.await() }
        socket2.close()
        val resp2 = Response.Builder()
            .request(capturedRequest.await())
            .protocol(Protocol.HTTP_1_1)
            .code(101)
            .message("Switching Protocols")
            .build()
        listener2.onOpen(ws2, resp2)
        withTimeout(15_000L) { openJob.join() }
        assertTrue(closedCancelled.get() >= 1, "已关闭后再回调 onOpen 必须立即 cancel WebSocket")
    }

    private class InstantJoinedRelaySocket(
        private val mem: MemoryTransport,
    ) : RelaySocket {
        private var joinedDelivered = false

        override suspend fun open() = Unit

        override fun send(message: RelaySocketMessage) {
            when (message) {
                is RelaySocketMessage.Text -> Unit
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

    private suspend fun serveMockHost(
        transport: MemoryTransport,
        hostKey: NoiseKeyPair,
        secret: ByteArray?,
        relay: HostRelay,
    ) {
        val hs = NoiseHandshake(
            pattern = if (secret != null) NoisePattern.IKpsk1 else NoisePattern.IK,
            role = NoiseHandshake.Role.Responder { true },
            staticKey = hostKey,
            psk = secret,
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
            "id" to relay.id,
            "urls" to JsonArray(relay.urls.map { JsonPrimitive(it) }),
        )
        sendJson(
            jsonObj(
                "type" to "welcome",
                "protocol" to 4,
                "host" to jsonObj("name" to "WorkMac", "platform" to "darwin", "version" to "0.1.25"),
                "features" to JsonArray(listOf(JsonPrimitive("bytes"))),
                "terminal" to false,
                "addresses" to JsonArray(listOf(jsonObj("host" to "192.0.2.10", "port" to 47821))),
                "relay" to relayJson,
                "device" to jsonObj("id" to "dev-test", "name" to "Pixel"),
            ),
        )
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
}
