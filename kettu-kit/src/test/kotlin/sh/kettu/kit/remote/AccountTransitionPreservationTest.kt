package sh.kettu.kit.remote

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.int
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.core.str
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.util.Base64
import java.util.Collections
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

/**
 * Unit tests verifying lossless preservation of local host aliases, self-hosted relay configs,
 * and account isolation across anonymous -> signed-in, re-pair, sign-out, and account-switch flows.
 */
class AccountTransitionPreservationTest {

    private class MemoryRelaySocket(
        private val mem: MemoryTransport,
    ) : RelaySocket {
        private var joinedSent = false
        val closed = AtomicBoolean(false)

        override suspend fun open() = Unit

        override fun send(message: RelaySocketMessage) {
            if (message is RelaySocketMessage.Data) {
                mem.send(message.data)
            }
        }

        override suspend fun receive(): RelaySocketMessage {
            if (!joinedSent) {
                joinedSent = true
                return RelaySocketMessage.Text("""{"type":"joined"}""")
            }
            return try {
                RelaySocketMessage.Data(mem.receive())
            } catch (_: Throwable) {
                throw RelaySocketClosedException(1000)
            }
        }

        override suspend fun drained(below: Int) = mem.drained(below)

        override fun close() {
            closed.set(true)
            mem.close()
        }
    }

    private suspend fun acceptHostHandshake(
        serverTransport: Transport,
        hostKey: NoiseKeyPair,
    ): NoiseChannel {
        val hs = NoiseHandshake(
            pattern = NoisePattern.IK,
            role = NoiseHandshake.Role.Responder { true },
            staticKey = hostKey,
        )
        hs.readMessage(serverTransport.receive())
        serverTransport.send(hs.writeMessage())
        return NoiseChannel(hs.split())
    }

    private fun sendJson(transport: Transport, channel: NoiseChannel, payload: JsonObject) {
        for (frame in channel.seal(NoiseChannel.Message.Json(payload))) {
            transport.send(frame)
        }
    }

    private fun buildWelcomeJson(
        hostName: String,
        platform: String = "linux",
        deviceName: String? = null,
        account: String? = null,
        relay: HostRelay? = null,
        resumeToken: String? = "resume_tok_1",
    ): JsonObject {
        val map = LinkedHashMap<String, JsonElement>()
        map["type"] = JsonPrimitive("welcome")
        map["protocol"] = JsonPrimitive(PROTOCOL_VERSION)
        map["host"] = jsonObj("name" to hostName, "platform" to platform, "version" to "0.1.88")
        map["features"] = JsonArray(emptyList())
        map["terminal"] = JsonPrimitive(true)
        map["addresses"] = JsonArray(emptyList())
        if (deviceName != null) {
            map["device"] = jsonObj("id" to "dev_1", "name" to deviceName)
        }
        if (relay != null) {
            val relayMap = LinkedHashMap<String, JsonElement>()
            relayMap["id"] = JsonPrimitive(relay.id)
            relayMap["urls"] = JsonArray(relay.urls.map { JsonPrimitive(it) })
            relay.own?.let { own ->
                val ownMap = LinkedHashMap<String, JsonElement>()
                ownMap["url"] = JsonPrimitive(own.url)
                own.pin?.let { ownMap["pin"] = JsonPrimitive(it) }
                relayMap["own"] = JsonObject(ownMap)
            }
            map["relay"] = JsonObject(relayMap)
        }
        if (account != null) map["account"] = JsonPrimitive(account)
        if (resumeToken != null) map["resume"] = JsonPrimitive(resumeToken)
        return JsonObject(map)
    }

    @Test
    fun `KnownHost displayName is backward-compatible, persists, and survives preservingLocalStateFrom`() {
        val dir = Files.createTempDirectory("kettu-known-alias").toFile()
        val file = File(dir, "known_hosts.json")
        try {
            val key = NoiseKeyPair.generate().publicKey
            val signingKey = ByteArray(32) { (it + 1).toByte() }
            val ownPin = Base64Url.encode(ByteArray(32) { 0x5a })
            val ownOrigin = "https://203.0.113.55:7443"
            val relayId = Relay.hostId(key)
            val encodedPub = Base64.getEncoder().encodeToString(key)

            // 1. Legacy JSON without `displayName` deserializes cleanly.
            file.writeText(
                """{"version":1,"hosts":[{"name":"localhost.localdomain","publicKey":"$encodedPub","platform":"linux"}]}""",
                Charsets.UTF_8,
            )
            val store = KnownHostStore(file)
            val legacy = store.hosts.single()
            assertNull(legacy.displayName)
            assertEquals("localhost.localdomain", legacy.effectiveName)

            // 2. Setting local displayName persists across reloads and overrides raw hostname.
            val existing = legacy.copy(
                deviceName = "Kaison Pixel",
                signingKey = signingKey,
                relay = HostRelay(
                    id = relayId,
                    urls = emptyList(),
                    own = OwnRelayEndpoint(url = ownOrigin, pin = ownPin),
                ),
                relayRoutePreference = HostRelayPreference.PreferOwn(ownOrigin),
            )
            store.save(existing)
            val aliased = store.setDisplayName(existing.id, "  Prod Linux Box  ")
            assertNotNull(aliased)
            assertEquals("Prod Linux Box", aliased!!.displayName)
            assertEquals("Prod Linux Box", aliased.effectiveName)

            val reopened = KnownHostStore(file)
            assertEquals("Prod Linux Box", reopened.find(existing.id)?.effectiveName)

            // 3. Re-pair / account merge preserves displayName, deviceName, signingKey, preference, and own relay pin.
            val incoming = KnownHost(
                name = "localhost.localdomain",
                publicKey = key,
                platform = "linux",
                relay = HostRelay(id = relayId, urls = listOf(Relay.MAIN)),
                accountId = "acct_A",
            )
            val merged = incoming.preservingLocalStateFrom(
                existing = reopened.find(existing.id)!!,
                preserveExistingOwnRelays = true,
            )
            assertEquals("localhost.localdomain", merged.name)
            assertEquals("Prod Linux Box", merged.displayName)
            assertEquals("Prod Linux Box", merged.effectiveName)
            assertEquals("Kaison Pixel", merged.deviceName)
            assertArrayEquals(signingKey, merged.signingKey)
            assertEquals(HostRelayPreference.PreferOwn(ownOrigin), merged.relayRoutePreference)
            assertEquals("acct_A", merged.accountId)
            assertEquals(listOf(Relay.MAIN), merged.relay?.urls)
            assertEquals(OwnRelayEndpoint(url = ownOrigin, pin = ownPin), merged.relay?.own)

            // 4. Clearing displayName reverts effectiveName back to canonical hostname.
            reopened.save(merged)
            reopened.setDisplayName(existing.id, "   ")
            assertNull(reopened.find(existing.id)?.displayName)
            assertEquals("localhost.localdomain", reopened.find(existing.id)?.effectiveName)
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun `resolveWelcomeRelay preserves own relay and pin on relay welcome while honoring direct-only removal`() {
        val ownPin = Base64Url.encode(ByteArray(32) { 0x2b })
        val ownOrigin = "https://203.0.113.77:7443"
        val existingOwn = OwnRelayEndpoint(url = ownOrigin, pin = ownPin)
        val existingRelay = HostRelay(id = "hid_1", urls = emptyList(), own = existingOwn)
        val ownReach = HostReach.Relay(origin = ownOrigin, region = null, own = true)

        // 1. Reconnect over own relay when welcome omits `relay` keeps existing relay + pin.
        val keptOnNullWelcome = RemoteChannel.resolveWelcomeRelay(
            welcomeRelay = null,
            pairingRelay = null,
            existingRelay = existingRelay,
            reach = ownReach,
            onKettuRelay = false,
        )
        assertEquals(existingRelay, keptOnNullWelcome)

        // 2. Reconnect over own relay when welcome announces official URLs without active own endpoint
        //    retains the active own relay endpoint + verified SPKI pin alongside official URLs.
        val officialOnlyWelcome = HostRelay(id = "hid_1", urls = listOf(Relay.MAIN))
        val mergedWithActiveOwn = RemoteChannel.resolveWelcomeRelay(
            welcomeRelay = officialOnlyWelcome,
            pairingRelay = null,
            existingRelay = existingRelay,
            reach = ownReach,
            onKettuRelay = false,
        )
        assertEquals(listOf(Relay.MAIN), mergedWithActiveOwn?.urls)
        assertEquals(existingOwn, mergedWithActiveOwn?.own)

        // 3. Direct LAN reconnect with welcome.relay == null (not pairing) still clears relay to direct-only.
        val directRemoved = RemoteChannel.resolveWelcomeRelay(
            welcomeRelay = null,
            pairingRelay = null,
            existingRelay = existingRelay,
            reach = HostReach.Direct(DirectAddress("192.168.1.20", 42420)),
            onKettuRelay = false,
        )
        assertNull(directRemoved)
    }

    @Test
    fun `RemoteChannel preserves local alias and self-hosted relay across first sign-in and sends live hello account`(): Unit = runBlocking {
        val dir = Files.createTempDirectory("kettu-signin-own-relay").toFile()
        val storeFile = File(dir, "known_hosts.json")
        val serverJobs = Collections.synchronizedList(mutableListOf<kotlinx.coroutines.Job>())
        val sockets = Collections.synchronizedList(mutableListOf<MemoryRelaySocket>())
        val channelRef = AtomicReference<RemoteChannel?>(null)
        try {
            val hostKey = NoiseKeyPair.generate()
            val deviceKey = NoiseKeyPair.generate()
            val relayId = Relay.hostId(hostKey.publicKey)
            val ownOrigin = "https://203.0.113.55:7443"
            val ownPin = Base64Url.encode(ByteArray(32) { 0x6d })
            val ownEndpoint = OwnRelayEndpoint(url = ownOrigin, pin = ownPin)
            val initialHost = KnownHost(
                name = "localhost.localdomain",
                publicKey = hostKey.publicKey,
                platform = "linux",
                deviceName = "Kaison Phone",
                relay = HostRelay(id = relayId, urls = emptyList(), own = ownEndpoint),
                accountId = null,
                displayName = "Linux Build Server",
            )
            val store = KnownHostStore(storeFile)
            store.save(initialHost)

            val activeAccount = AtomicReference<String?>(null)
            val observedHelloAccounts = CopyOnWriteArrayList<String?>()
            val connectionNumber = AtomicInteger(0)
            val firstServerTransport = CompletableDeferred<MemoryTransport>()
            val secondWelcomeDone = CompletableDeferred<Unit>()

            val channel = RemoteChannel(
                host = initialHost,
                clientProvider = {
                    ClientInfo(
                        kind = "android",
                        version = "0.0.38",
                        platform = "android 17",
                        account = activeAccount.get(),
                    )
                },
                deviceKey = { deviceKey },
                store = store,
                relay = RemoteChannel.RelayAccess(
                    token = { null },
                    isSignedIn = { activeAccount.get() != null },
                    open = { url, pin ->
                        assertEquals(ownPin, pin, "Self-hosted relay must retain SPKI pin on every dial")
                        assertTrue(
                            url.startsWith("wss://203.0.113.55:7443"),
                            "Expected self-hosted WebSocket URL, got $url",
                        )
                        val (cMem, sMem) = MemoryTransport.pair()
                        val sock = MemoryRelaySocket(cMem)
                        sockets.add(sock)
                        val connIdx = connectionNumber.incrementAndGet()
                        val job = launch(Dispatchers.Default) {
                            try {
                                val ch = acceptHostHandshake(sMem, hostKey)
                                val hello = ch.open(sMem.receive()) as NoiseChannel.Message.Json
                                assertEquals("hello", hello.value.str("type"))
                                observedHelloAccounts.add(hello.value.str("account"))
                                if (connIdx == 1) {
                                    // First welcome (anonymous) returns raw system hostname and omits `relay`.
                                    sendJson(
                                        sMem,
                                        ch,
                                        buildWelcomeJson(
                                            hostName = "localhost.localdomain",
                                            deviceName = "Kaison Phone",
                                            account = null,
                                            relay = null,
                                            resumeToken = "r1",
                                        ),
                                    )
                                    firstServerTransport.complete(sMem)
                                    while (true) {
                                        val msg = ch.open(sMem.receive()) as NoiseChannel.Message.Json
                                        when (msg.value.str("type")) {
                                            "request" -> {
                                                val id = msg.value.int("id")!!
                                                sendJson(sMem, ch, jsonObj("type" to "response", "id" to id, "result" to jsonObj("ok" to true)))
                                            }
                                            "ping" -> sendJson(sMem, ch, pongMessage())
                                        }
                                    }
                                } else {
                                    // Second welcome (after sign-in) returns official relay without listing own relay.
                                    sendJson(
                                        sMem,
                                        ch,
                                        buildWelcomeJson(
                                            hostName = "localhost.localdomain",
                                            deviceName = "Kaison Phone",
                                            account = "acct_A",
                                            relay = HostRelay(id = relayId, urls = listOf(Relay.MAIN)),
                                            resumeToken = "r2",
                                        ),
                                    )
                                    secondWelcomeDone.complete(Unit)
                                    while (true) {
                                        val msg = ch.open(sMem.receive()) as NoiseChannel.Message.Json
                                        if (msg.value.str("type") == "ping") sendJson(sMem, ch, pongMessage())
                                    }
                                }
                            } catch (_: Throwable) {
                            }
                        }
                        serverJobs.add(job)
                        sock
                    },
                ),
                timing = RemoteChannel.Timing(attemptMs = 3_000L, backoffMs = 50L, maxBackoffMs = 200L),
                connect = { throw IOException("no LAN") },
            )
            channelRef.set(channel)
            channel.start()

            withTimeout(10_000L) {
                channel.connectionState.first { it is ConnectionState.Online }
            }
            assertEquals(listOf<String?>(null), observedHelloAccounts)
            // Alias & self-hosted relay + SPKI pin survived raw-hostname welcome with null relay.
            assertEquals("Linux Build Server", channel.host.effectiveName)
            assertEquals("Linux Build Server", channel.host.displayName)
            assertEquals(ownEndpoint, channel.host.relay?.own)
            assertEquals("Linux Build Server", store.find(initialHost.id)?.effectiveName)

            // Transition anonymous -> signed in to Account A.
            activeAccount.set("acct_A")
            channel.accountChanged()

            // Self-hosted relay session must stay connected undisturbed (no disconnect, RPC works).
            assertFalse(sockets[0].closed.get(), "First sign-in must not drop an active self-hosted relay session")
            val rpcResult = withTimeout(5_000L) { channel.request("ping.test", jsonObj()) }
            assertEquals("true", rpcResult?.jsonObject?.get("ok")?.toString())

            // Simulate transport drop and reconnect: next hello must carry live `account = acct_A`,
            // and alias + own relay + SPKI pin must remain intact even if welcome omits own relay.
            firstServerTransport.await().close()
            withTimeout(10_000L) { secondWelcomeDone.await() }
            withTimeout(10_000L) {
                // Online can persist during a quiet reconnect. Wait for the client to apply the second welcome.
                channel.routeLog.first { it.size >= 2 }
                channel.connectionState.first { it is ConnectionState.Online }
            }
            assertEquals(listOf(null, "acct_A"), observedHelloAccounts)
            assertEquals("Linux Build Server", channel.host.effectiveName)
            assertEquals("Linux Build Server", store.find(initialHost.id)?.effectiveName)
            assertEquals("acct_A", channel.host.accountId)
            assertEquals(ownEndpoint, channel.host.relay?.own)
            assertEquals(listOf(Relay.MAIN), channel.host.relay?.urls)
        } finally {
            channelRef.get()?.stop()
            serverJobs.forEach { it.cancel() }
            dir.deleteRecursively()
        }
    }

    @Test
    fun `AccountPairing preserves existing local alias, signingKey, route preference, and own relays on merge`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-pair-merge").toFile()
        val storeFile = File(dir, "known_hosts.json")
        try {
            val hostKey = NoiseKeyPair.generate()
            val deviceKey = NoiseKeyPair.generate()
            val signingKey = ByteArray(32) { 0x11 }
            val ownOrigin = "https://203.0.113.88:7443"
            val ownPin = Base64Url.encode(ByteArray(32) { 0x4c })
            val ownEndpoint = OwnRelayEndpoint(url = ownOrigin, pin = ownPin)
            val relayId = Relay.hostId(hostKey.publicKey)

            val store = KnownHostStore(storeFile)
            val preExisting = KnownHost(
                name = "MacMiniM4",
                publicKey = hostKey.publicKey,
                platform = "darwin",
                deviceName = "My Pixel",
                relay = HostRelay(id = relayId, urls = emptyList(), own = ownEndpoint),
                signingKey = signingKey,
                accountId = null,
                relayRoutePreference = HostRelayPreference.PreferOwn(ownOrigin),
                displayName = "Office Mac Mini",
            )
            store.save(preExisting)

            val (deviceEnd, hostEnd) = MemoryTransport.pair()
            val hostJob = launch {
                val hs = NoiseHandshake(
                    pattern = NoisePattern.IK,
                    role = NoiseHandshake.Role.Responder { true },
                    staticKey = hostKey,
                    prologue = Discovery.PROLOGUE,
                )
                hs.readMessage(hostEnd.receive())
                hostEnd.send(hs.writeMessage())
                val ch = NoiseChannel(hs.split())
                suspend fun nextJson(): JsonObject {
                    while (true) {
                        val msg = ch.open(hostEnd.receive())
                        if (msg is NoiseChannel.Message.Json) return msg.value.jsonObject
                    }
                }
                fun send(obj: JsonObject) {
                    for (f in ch.seal(NoiseChannel.Message.Json(obj))) hostEnd.send(f)
                }

                nextJson() // pair-commit
                send(jsonObj("type" to "pair-nonce", "nonce" to Base64Url.encode(ByteArray(32) { 0x22 })))
                nextJson() // pair-reveal
                nextJson() // hello
                nextJson() // pair-confirm
                // Welcome omits `relay` and `device.name` while reporting canonical name.
                send(
                    jsonObj(
                        "type" to "welcome",
                        "protocol" to PROTOCOL_VERSION,
                        "host" to jsonObj("name" to "MacMiniM4", "platform" to "darwin", "version" to "0.1.86"),
                        "features" to JsonArray(emptyList()),
                        "terminal" to true,
                        "addresses" to JsonArray(emptyList()),
                    ),
                )
            }

            val accountHost = AccountHost(
                relayId = relayId,
                publicKey = hostKey.publicKey,
                name = "MacMiniM4",
                platform = "darwin",
                relays = listOf(Relay.MAIN),
            )
            val pairing = AccountPairing(
                host = accountHost,
                device = PairingDevice(name = "My Pixel", model = "Pixel 10"),
                client = ClientInfo(version = "0.0.38", account = "acct_A"),
                deviceKey = { deviceKey },
                store = store,
                accountId = "acct_A",
            ) {
                deviceEnd to Relay.MAIN
            }

            val collected = ArrayList<AccountPairing.Step>()
            val collectJob = launch {
                pairing.steps().collect { step ->
                    collected.add(step)
                    if (step is AccountPairing.Step.Compare && !step.matched) {
                        pairing.match(true)
                    }
                    if (step is AccountPairing.Step.Added || step is AccountPairing.Step.Failed) {
                        throw kotlinx.coroutines.CancellationException("done")
                    }
                }
            }
            hostJob.join()
            collectJob.join()

            val added = collected.last() as AccountPairing.Step.Added
            assertEquals("Office Mac Mini", added.host.displayName)
            assertEquals("Office Mac Mini", added.host.effectiveName)
            assertEquals("My Pixel", added.host.deviceName)
            assertArrayEquals(signingKey, added.host.signingKey)
            assertEquals(HostRelayPreference.PreferOwn(ownOrigin), added.host.relayRoutePreference)
            assertEquals("acct_A", added.host.accountId)
            assertEquals(listOf(Relay.MAIN), added.host.relay?.urls)
            assertEquals(ownEndpoint, added.host.relay?.own)
            assertEquals(added.host, store.find(preExisting.id))
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun `RemoteChannel accountChanged drops official relay and other-account sessions on switch and sign-out`(): Unit = runBlocking {
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val relayId = Relay.hostId(hostKey.publicKey)
        val officialRelay = HostRelay(id = relayId, urls = listOf(Relay.MAIN))
        val activeAccount = AtomicReference<String?>("acct_A")
        val observedHelloAccounts = CopyOnWriteArrayList<String?>()
        val sockets = Collections.synchronizedList(mutableListOf<MemoryRelaySocket>())
        val serverJobs = Collections.synchronizedList(mutableListOf<kotlinx.coroutines.Job>())
        val secondOnline = CompletableDeferred<Unit>()
        val connCounter = AtomicInteger(0)

        val channel = RemoteChannel(
            host = KnownHost(
                name = "Shared Box",
                publicKey = hostKey.publicKey,
                platform = "darwin",
                relay = officialRelay,
                accountId = null,
            ),
            clientProvider = {
                ClientInfo(version = "0.0.38", account = activeAccount.get())
            },
            deviceKey = { deviceKey },
            relay = RemoteChannel.RelayAccess(
                token = { "tok_${activeAccount.get()}" },
                isSignedIn = { activeAccount.get() != null },
                open = { _, _ ->
                    val (cMem, sMem) = MemoryTransport.pair()
                    val sock = MemoryRelaySocket(cMem)
                    sockets.add(sock)
                    val idx = connCounter.incrementAndGet()
                    val job = launch(Dispatchers.Default) {
                        try {
                            val ch = acceptHostHandshake(sMem, hostKey)
                            val hello = ch.open(sMem.receive()) as NoiseChannel.Message.Json
                            observedHelloAccounts.add(hello.value.str("account"))
                            sendJson(
                                sMem,
                                ch,
                                buildWelcomeJson(
                                    hostName = "Shared Box",
                                    account = null,
                                    relay = officialRelay,
                                    resumeToken = "tok_$idx",
                                ),
                            )
                            if (idx == 2) secondOnline.complete(Unit)
                            while (true) {
                                val msg = ch.open(sMem.receive()) as NoiseChannel.Message.Json
                                if (msg.value.str("type") == "ping") sendJson(sMem, ch, pongMessage())
                            }
                        } catch (_: Throwable) {
                        }
                    }
                    serverJobs.add(job)
                    sock
                },
            ),
            timing = RemoteChannel.Timing(attemptMs = 3_000L, backoffMs = 50L, maxBackoffMs = 200L),
            connect = { throw IOException("no LAN") },
        )

        try {
            channel.start()
            withTimeout(10_000L) {
                channel.connectionState.first { it is ConnectionState.Online }
            }
            assertEquals(listOf("acct_A"), observedHelloAccounts)

            // Switching Account A -> Account B must drop the old official Kettu relay socket
            // and redial with Account B (never leaking Account A in `hello.account`).
            activeAccount.set("acct_B")
            channel.accountChanged()

            withTimeout(10_000L) { secondOnline.await() }
            withTimeout(10_000L) {
                channel.connectionState.first { it is ConnectionState.Online }
            }
            assertTrue(sockets[0].closed.get(), "Official relay socket for Account A must close on switch to Account B")
            assertEquals(listOf("acct_A", "acct_B"), observedHelloAccounts)

            // Signing out must immediately close Account B's official Kettu relay socket (whether already
            // accepted as session or still settling in-flight welcome).
            activeAccount.set(null)
            channel.accountChanged()
            withTimeout(5_000L) {
                while (!sockets[1].closed.get()) {
                    kotlinx.coroutines.delay(10L)
                }
            }
            assertTrue(sockets[1].closed.get(), "Official relay socket must close immediately on sign-out")
        } finally {
            channel.stop()
            serverJobs.forEach { it.cancel() }
        }
    }

    @Test
    fun `RemoteChannel accountChanged closes direct LAN session belonging to another account`(): Unit = runBlocking {
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val directAddr = DirectAddress("192.168.1.99", 42420)
        val activeAccount = AtomicReference<String?>("acct_A")
        val clientTransportRef = AtomicReference<MemoryTransport?>(null)
        val serverJobRef = AtomicReference<kotlinx.coroutines.Job?>(null)

        val channel = RemoteChannel(
            host = KnownHost(
                name = "Account A Mac",
                publicKey = hostKey.publicKey,
                addresses = listOf(directAddr),
                platform = "darwin",
                accountId = "acct_A",
            ),
            clientProvider = {
                ClientInfo(version = "0.0.38", account = activeAccount.get())
            },
            deviceKey = { deviceKey },
            timing = RemoteChannel.Timing(attemptMs = 3_000L, backoffMs = 500L, maxBackoffMs = 1_000L),
            connect = {
                if (activeAccount.get() != "acct_A") throw IOException("stop after switch")
                val (cMem, sMem) = MemoryTransport.pair()
                clientTransportRef.set(cMem)
                serverJobRef.set(
                    launch(Dispatchers.Default) {
                        try {
                            val ch = acceptHostHandshake(sMem, hostKey)
                            ch.open(sMem.receive())
                            sendJson(
                                sMem,
                                ch,
                                buildWelcomeJson(
                                    hostName = "Account A Mac",
                                    account = "acct_A",
                                    relay = null,
                                ),
                            )
                            while (true) {
                                sMem.receive()
                            }
                        } catch (_: Throwable) {
                        }
                    },
                )
                cMem
            },
        )

        try {
            channel.start()
            withTimeout(10_000L) {
                channel.connectionState.first { it is ConnectionState.Online }
            }
            assertFalse(clientTransportRef.get()!!.isClosed)

            // Switching to Account B must close the direct LAN session owned by Account A.
            activeAccount.set("acct_B")
            channel.accountChanged()
            assertTrue(clientTransportRef.get()!!.isClosed, "Direct session of Account A must close on switch to Account B")
        } finally {
            channel.stop()
            serverJobRef.get()?.cancel()
        }
    }

    @Test
    fun `unsigned phone keeps self-hosted relay host visible and connected after desktop signs in`(): Unit = runBlocking {
        val dir = Files.createTempDirectory("kettu-unsigned-own-relay").toFile()
        val storeFile = File(dir, "known-hosts.json")
        val hostStore = KnownHostStore(storeFile)
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val relayId = Relay.hostId(hostKey.publicKey)
        val ownOrigin = "https://relay.example.com"
        val ownRelay = HostRelay(
            id = relayId,
            urls = listOf(ownOrigin),
            own = OwnRelayEndpoint(url = ownOrigin),
        )
        val desktopDualRelay = HostRelay(
            id = relayId,
            urls = listOf(Relay.MAIN),
            own = OwnRelayEndpoint(url = ownOrigin),
            owns = listOf(OwnRelayEndpoint(url = ownOrigin)),
            groups = listOf(RelayGroup.COMMUNITY),
        )
        val initialHost = KnownHost(
            name = "Dev Desktop",
            publicKey = hostKey.publicKey,
            platform = "darwin",
            relay = ownRelay,
            accountId = null,
        )
        hostStore.save(initialHost)

        val sockets = Collections.synchronizedList(mutableListOf<MemoryRelaySocket>())
        val dialedUrls = CopyOnWriteArrayList<String>()
        val serverJobs = Collections.synchronizedList(mutableListOf<kotlinx.coroutines.Job>())
        val observedHelloAccounts = CopyOnWriteArrayList<String?>()
        val connCounter = AtomicInteger(0)
        val secondOnline = CompletableDeferred<Unit>()
        val channel = RemoteChannel(
            host = initialHost,
            clientProvider = { ClientInfo(version = "0.0.45", account = null) },
            deviceKey = { deviceKey },
            store = hostStore,
            relay = RemoteChannel.RelayAccess(
                main = Relay.MAIN,
                token = { null },
                allowed = { true },
                isSignedIn = { false },
                open = { url, _ ->
                    dialedUrls.add(url)
                    val (cMem, sMem) = MemoryTransport.pair()
                    val sock = MemoryRelaySocket(cMem)
                    sockets.add(sock)
                    val idx = connCounter.incrementAndGet()
                    serverJobs.add(
                        launch(Dispatchers.Default) {
                            try {
                                val ch = acceptHostHandshake(sMem, hostKey)
                                val helloMsg = ch.open(sMem.receive()) as NoiseChannel.Message.Json
                                observedHelloAccounts.add(helloMsg.value.str("account"))
                                sendJson(
                                    sMem,
                                    ch,
                                    buildWelcomeJson(
                                        hostName = "Dev Desktop",
                                        platform = "darwin",
                                        account = "acct_desktop",
                                        relay = desktopDualRelay,
                                        resumeToken = "tok_own_$idx",
                                    ),
                                )
                                if (idx == 2) secondOnline.complete(Unit)
                                while (true) {
                                    val msg = ch.open(sMem.receive()) as NoiseChannel.Message.Json
                                    if (msg.value.str("type") == "ping") sendJson(sMem, ch, pongMessage())
                                }
                            } catch (_: Throwable) {
                            }
                        },
                    )
                    sock
                },
            ),
            timing = RemoteChannel.Timing(attemptMs = 3_000L, backoffMs = 50L, maxBackoffMs = 200L),
            connect = { throw IOException("no LAN") },
        )

        try {
            channel.start()
            withTimeout(10_000L) {
                channel.connectionState.first { it is ConnectionState.Online }
            }
            assertEquals(listOf<String?>(null), observedHelloAccounts)
            assertEquals("acct_desktop", channel.host.accountId)
            assertTrue(
                dialedUrls.isNotEmpty() && dialedUrls.all { it.startsWith("wss://relay.example.com") },
                "Unsigned phone must dial only the self-hosted relay, got: $dialedUrls",
            )

            // Even after welcome stamps the desktop's accountId, unsigned phone keeps it visible.
            val groups = hostStore.accountGroups(null)
            assertEquals(listOf(initialHost.id), groups.current.map { it.id })
            assertTrue(groups.otherAccounts.isEmpty())

            // Re-evaluating account state while signed out must keep the self-hosted relay open.
            channel.accountChanged()
            assertFalse(sockets[0].closed.get(), "Self-hosted relay session must stay open while phone is signed out")

            // Dropping the socket after desktopDualRelay (cloud + own) is stored must still reconnect
            // cleanly via the self-hosted relay while the phone stays signed out.
            sockets[0].close()
            withTimeout(10_000L) { secondOnline.await() }
            withTimeout(10_000L) {
                channel.connectionState.first { it is ConnectionState.Online }
            }
            assertTrue(
                dialedUrls.all { it.startsWith("wss://relay.example.com") },
                "Reconnect with dual-relay metadata while signed out must still dial only self-hosted relay: $dialedUrls",
            )
        } finally {
            channel.stop()
            serverJobs.forEach { it.cancel() }
            dir.deleteRecursively()
        }
    }
}
