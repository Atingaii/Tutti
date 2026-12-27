package sh.kettu.kit.client

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonPrimitive
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.arr
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.core.str
import sh.kettu.kit.core.strVal
import sh.kettu.kit.remote.ClientInfo
import sh.kettu.kit.remote.ConnectionState
import sh.kettu.kit.remote.DEVICE_LIST_WATCH_FEATURE
import sh.kettu.kit.remote.DirectAddress
import sh.kettu.kit.remote.KnownHost
import sh.kettu.kit.remote.MemoryTransport
import sh.kettu.kit.remote.NoiseChannel
import sh.kettu.kit.remote.NoiseHandshake
import sh.kettu.kit.remote.NoiseKeyPair
import sh.kettu.kit.remote.NoisePattern
import sh.kettu.kit.remote.PROTOCOL_VERSION
import sh.kettu.kit.remote.RemoteChannel
import sh.kettu.kit.remote.STANDBY_FEATURE
import sh.kettu.kit.remote.helloMessage
import java.util.UUID

class MobileDeviceListWatcherTest {

    @Test
    fun `helloMessage declares device-list-watch when enabled and omits it by default`() {
        val client = ClientInfo(kind = "android", version = "0.0.30", platform = "android")

        val defaultFeatures = helloMessage(client)["features"]!!.jsonArray.map { it.jsonPrimitive.content }
        assertFalse(DEVICE_LIST_WATCH_FEATURE in defaultFeatures)

        val enabledFeatures = helloMessage(
            client = client,
            toolOutputAppend = true,
            responseStream = true,
            deviceListWatch = true,
        )["features"]!!.jsonArray.map { it.jsonPrimitive.content }
        assertTrue(DEVICE_LIST_WATCH_FEATURE in enabledFeatures)
    }

    @Test
    fun `RemoteChannel advertises device-list-watch in hello features`() = runBlocking<Unit> {
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val (clientTransport, serverTransport) = MemoryTransport.pair()
        val host = KnownHost(
            name = "Test Mac",
            publicKey = hostKey.publicKey,
            addresses = listOf(DirectAddress("127.0.0.1", 47123)),
            platform = "darwin",
            version = "0.1.71",
        )
        val receivedHello = CompletableDeferred<JsonObject>()

        val serverJob = async(Dispatchers.Default) {
            val hs = NoiseHandshake(
                pattern = NoisePattern.IK,
                role = NoiseHandshake.Role.Responder { true },
                staticKey = hostKey,
            )
            hs.readMessage(serverTransport.receive())
            serverTransport.send(hs.writeMessage())
            val ch = NoiseChannel(hs.split())
            val helloMsg = ch.open(serverTransport.receive()) as NoiseChannel.Message.Json
            receivedHello.complete(helloMsg.value as JsonObject)
            val welcome = JsonObject(
                mapOf(
                    "type" to JsonPrimitive("welcome"),
                    "protocol" to JsonPrimitive(PROTOCOL_VERSION),
                    "host" to jsonObj("name" to "Test Mac", "platform" to "darwin", "version" to "0.1.71"),
                    "features" to JsonArray(listOf(JsonPrimitive(STANDBY_FEATURE), JsonPrimitive(DEVICE_LIST_WATCH_FEATURE))),
                    "terminal" to JsonPrimitive(true),
                    "addresses" to JsonArray(emptyList()),
                ),
            )
            for (frame in ch.seal(NoiseChannel.Message.Json(welcome))) {
                serverTransport.send(frame)
            }
        }

        val remote = RemoteChannel(
            host = host,
            client = ClientInfo(kind = "android", version = "0.0.30", platform = "android"),
            deviceKey = { deviceKey },
            connect = { clientTransport },
        )
        try {
            remote.start()
            val hello = withTimeout(5_000L) { receivedHello.await() }
            assertEquals("hello", hello.str("type"))
            val features = hello.arr("features")?.mapNotNull { it.strVal() }.orEmpty()
            assertTrue(DEVICE_LIST_WATCH_FEATURE in features)
            withTimeout(5_000L) {
                remote.connectionState.first { it is ConnectionState.Online }
            }
        } finally {
            remote.stop()
            serverJob.cancel()
        }
    }

    @Test
    fun `MobileDeviceClient watchList and unwatchList send empty params and tolerate unknown_method`() = runBlocking {
        val okChannel = FixtureChannel()
            .respondOk("devices.watchList")
            .respondOk("devices.unwatchList")
        val client = MobileDeviceClient(okChannel)

        client.watchList()
        client.unwatchList()

        assertEquals(listOf("devices.watchList", "devices.unwatchList"), okChannel.recorded.map { it.method })
        assertTrue(okChannel.recorded.all { it.params.isEmpty() })

        val legacyChannel = FixtureChannel()
            .fail("devices.watchList", "unknown_method", "Unknown method")
            .fail("devices.unwatchList", "unknown_method", "Unknown method")
        val legacyClient = MobileDeviceClient(legacyChannel)

        // Older hosts answering unknown_method are silently tolerated.
        legacyClient.watchList()
        legacyClient.unwatchList()
        assertEquals(listOf("devices.watchList", "devices.unwatchList"), legacyChannel.recorded.map { it.method })

        val forbiddenChannel = FixtureChannel()
            .fail("devices.watchList", "forbidden", "Devices are disabled")
        val forbiddenClient = MobileDeviceClient(forbiddenChannel)
        val err = assertThrows(HostRpcException::class.java) {
            runBlocking { forbiddenClient.watchList() }
        }
        assertEquals("forbidden", err.code)
    }

    @Test
    fun `MobileDeviceListWatcher ref-counts consumers and sends watchList and unwatchList only on edges`() = runBlocking {
        val channel = FixtureChannel()
            .respondOk("devices.watchList")
            .respondOk("devices.unwatchList")
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
        try {
            val watcher = MobileDeviceListWatcher(MobileDeviceClient(channel), scope)
            watcher.reconnected()
            watcher.flush()
            assertTrue(channel.recorded.isEmpty())

            val token1 = UUID.randomUUID()
            val token2 = UUID.randomUUID()

            watcher.retain(token1)
            watcher.retain(token2)
            watcher.flush()
            assertTrue(watcher.isWatching)
            assertEquals(listOf("devices.watchList"), channel.recorded.map { it.method })

            watcher.release(token1)
            watcher.flush()
            assertTrue(watcher.isWatching)
            assertEquals(listOf("devices.watchList"), channel.recorded.map { it.method })

            watcher.release(token2)
            watcher.flush()
            assertFalse(watcher.isWatching)
            assertEquals(listOf("devices.watchList", "devices.unwatchList"), channel.recorded.map { it.method })

            // Releasing an unknown token when already unwatched sends nothing.
            watcher.release(UUID.randomUUID())
            watcher.flush()
            assertEquals(listOf("devices.watchList", "devices.unwatchList"), channel.recorded.map { it.method })
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `MobileDeviceListWatcher re-sends watchList after devices restarted and non-resume reconnect, not resume`() = runBlocking {
        val channel = FixtureChannel()
            .respondOk("devices.watchList")
            .respondOk("devices.unwatchList")
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
        try {
            val watcher = MobileDeviceListWatcher(MobileDeviceClient(channel), scope)
            watcher.reconnected()

            // Restart while nobody watches sends nothing.
            watcher.onDevicesRestarted()
            watcher.flush()
            assertTrue(channel.recorded.isEmpty())

            val token = UUID.randomUUID()
            watcher.retain(token)
            watcher.flush()
            assertEquals(listOf("devices.watchList"), channel.recorded.map { it.method })

            // devices.restarted while watching must re-send devices.watchList.
            watcher.onDevicesRestarted()
            watcher.flush()
            assertEquals(listOf("devices.watchList", "devices.watchList"), channel.recorded.map { it.method })

            // Resumed connection preserves watch registration without redundant RPC.
            watcher.disconnected()
            watcher.resumed()
            watcher.flush()
            assertEquals(listOf("devices.watchList", "devices.watchList"), channel.recorded.map { it.method })

            // New non-resume connection resets host state and must re-send devices.watchList.
            watcher.disconnected()
            watcher.reconnected()
            watcher.flush()
            assertEquals(
                listOf("devices.watchList", "devices.watchList", "devices.watchList"),
                channel.recorded.map { it.method },
            )

            // Leaving while offline and then resuming must send devices.unwatchList.
            watcher.disconnected()
            watcher.release(token)
            watcher.flush()
            assertEquals(3, channel.recorded.size)

            watcher.resumed()
            watcher.flush()
            assertEquals(
                listOf("devices.watchList", "devices.watchList", "devices.watchList", "devices.unwatchList"),
                channel.recorded.map { it.method },
            )

            // New non-resume connection while unwatched sends nothing.
            watcher.disconnected()
            watcher.reconnected()
            watcher.flush()
            assertEquals(4, channel.recorded.size)
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `MobileDeviceListWatcher retries after transient error and ignores unknown_method`() = runBlocking {
        var watchAttempts = 0
        val transientChannel = FixtureChannel()
            .handle("devices.watchList") {
                watchAttempts += 1
                if (watchAttempts == 1) throw HostRpcException("unavailable", "device host starting")
                JsonNull
            }
            .respondOk("devices.unwatchList")
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
        try {
            val watcher = MobileDeviceListWatcher(MobileDeviceClient(transientChannel), scope)
            watcher.reconnected()
            val token = UUID.randomUUID()

            watcher.retain(token)
            watcher.flush()
            assertEquals(1, watchAttempts)

            // Because the first watchList failed transiently, resuming retries it.
            watcher.disconnected()
            watcher.resumed()
            watcher.flush()
            assertEquals(2, watchAttempts)

            // Older host replying unknown_method settles without failing or retrying on resume.
            val legacyChannel = FixtureChannel()
                .fail("devices.watchList", "unknown_method", "Unknown method")
                .fail("devices.unwatchList", "unknown_method", "Unknown method")
            val legacyWatcher = MobileDeviceListWatcher(MobileDeviceClient(legacyChannel), scope)
            legacyWatcher.reconnected()
            legacyWatcher.retain(token)
            legacyWatcher.flush()
            legacyWatcher.disconnected()
            legacyWatcher.resumed()
            legacyWatcher.flush()
            assertEquals(listOf("devices.watchList"), legacyChannel.recorded.map { it.method })

            legacyWatcher.release(token)
            legacyWatcher.flush()
            assertEquals(listOf("devices.watchList", "devices.unwatchList"), legacyChannel.recorded.map { it.method })
        } finally {
            scope.cancel()
        }
    }
}
