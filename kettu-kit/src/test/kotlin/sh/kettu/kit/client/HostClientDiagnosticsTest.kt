package sh.kettu.kit.client

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.HostChannel
import sh.kettu.kit.core.HostEvent
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.int
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.core.str
import sh.kettu.kit.remote.ClientInfo
import sh.kettu.kit.remote.ConnectionState
import sh.kettu.kit.remote.DirectAddress
import sh.kettu.kit.remote.KnownHost
import sh.kettu.kit.remote.MemoryTransport
import sh.kettu.kit.remote.NoiseChannel
import sh.kettu.kit.remote.NoiseHandshake
import sh.kettu.kit.remote.NoiseKeyPair
import sh.kettu.kit.remote.NoisePattern
import sh.kettu.kit.remote.PROTOCOL_VERSION
import sh.kettu.kit.remote.RemoteChannel
import sh.kettu.kit.remote.pongMessage
import java.util.Collections

/**
 * Protocol tests for `diagnostics.restartNormally` ensuring Android sends `null` params (never an
 * empty JSON object `{}`) so desktop `HostAdmin` accepts the request.
 */
class HostClientDiagnosticsTest {

    @Test
    fun `restartNormally invokes HostChannel requestNull instead of request with empty object params`() = runTest {
        val objectCalls = mutableListOf<Pair<String, JsonObject>>()
        val nullCalls = mutableListOf<String>()
        val strictChannel = object : HostChannel {
            override val events: Flow<HostEvent> = emptyFlow()

            override suspend fun request(method: String, params: JsonObject): JsonElement? {
                objectCalls += method to params
                throw HostRpcException("invalid_params", "$method takes no parameters")
            }

            override suspend fun requestNull(method: String): JsonElement? {
                nullCalls += method
                return JsonNull
            }
        }

        HostClient(strictChannel).restartNormally()

        assertEquals(listOf("diagnostics.restartNormally"), nullCalls)
        assertTrue(objectCalls.isEmpty(), "diagnostics.restartNormally must not send JsonObject params")
    }

    @Test
    fun `restartNormally records JsonNull rawParams on FixtureChannel and propagates RPC errors`() = runTest {
        val okChannel = FixtureChannel().respondOk("diagnostics.restartNormally")
        HostClient(okChannel).restartNormally()

        val recorded = okChannel.lastRequest
        assertNotNull(recorded)
        assertEquals("diagnostics.restartNormally", recorded!!.method)
        assertEquals(JsonNull, recorded.rawParams)

        val unavailableChannel = FixtureChannel().fail(
            method = "diagnostics.restartNormally",
            code = "unavailable",
            message = "Restart normally is unavailable",
        )
        val err = runCatching { HostClient(unavailableChannel).restartNormally() }.exceptionOrNull() as? HostRpcException
        assertNotNull(err)
        assertEquals("unavailable", err!!.code)
        assertEquals("Restart normally is unavailable", err.message)
    }

    @Test
    fun `restartNormally sends wire JSON params null over RemoteChannel matching desktop host validation`(): Unit = runBlocking {
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val addr = DirectAddress("192.168.10.2", 42420)
        val receivedRequest = CompletableDeferred<JsonObject>()
        val serverJobs = Collections.synchronizedList(mutableListOf<Job>())

        val channel = RemoteChannel(
            host = KnownHost(
                name = "Test Mac",
                publicKey = hostKey.publicKey,
                addresses = listOf(addr),
                platform = "darwin",
                version = "0.1.85",
            ),
            client = ClientInfo(
                kind = "android",
                version = "0.0.38",
                platform = "android 16",
                account = "acct_1",
            ),
            deviceKey = { deviceKey },
            connect = {
                val (clientMem, serverMem) = MemoryTransport.pair()
                val job = launch(Dispatchers.Default) {
                    try {
                        val hs = NoiseHandshake(
                            pattern = NoisePattern.IK,
                            role = NoiseHandshake.Role.Responder { true },
                            staticKey = hostKey,
                        )
                        hs.readMessage(serverMem.receive())
                        serverMem.send(hs.writeMessage())
                        val noise = NoiseChannel(hs.split())

                        val hello = noise.open(serverMem.receive()) as NoiseChannel.Message.Json
                        assertEquals("hello", hello.value.str("type"))
                        val welcome = JsonObject(
                            linkedMapOf(
                                "type" to JsonPrimitive("welcome"),
                                "protocol" to JsonPrimitive(PROTOCOL_VERSION),
                                "host" to jsonObj("name" to "Test Mac", "platform" to "darwin", "version" to "0.1.85"),
                                "features" to JsonArray(emptyList()),
                                "terminal" to JsonPrimitive(true),
                                "addresses" to JsonArray(emptyList()),
                                "account" to JsonPrimitive("acct_1"),
                                "resume" to JsonPrimitive("resume_tok_diag"),
                            ),
                        )
                        for (frame in noise.seal(NoiseChannel.Message.Json(welcome))) {
                            serverMem.send(frame)
                        }

                        while (true) {
                            when (val msg = noise.open(serverMem.receive())) {
                                is NoiseChannel.Message.Json -> {
                                    val obj = msg.value.jsonObject
                                    when (obj.str("type")) {
                                        "request" -> {
                                            receivedRequest.complete(obj)
                                            val id = obj.int("id")!!
                                            val method = obj.str("method")
                                            val params = obj["params"]
                                            // Mirror desktop host-admin.ts:
                                            // `if (params !== undefined && params !== null) throw invalid(...)`
                                            val reply = if (method == "diagnostics.restartNormally" && params != null && params !is JsonNull) {
                                                jsonObj(
                                                    "type" to "error",
                                                    "id" to id,
                                                    "error" to jsonObj(
                                                        "code" to "invalid_params",
                                                        "message" to "diagnostics.restartNormally takes no parameters",
                                                    ),
                                                )
                                            } else {
                                                JsonObject(
                                                    linkedMapOf(
                                                        "type" to JsonPrimitive("response"),
                                                        "id" to JsonPrimitive(id),
                                                        "result" to JsonNull,
                                                    ),
                                                )
                                            }
                                            for (frame in noise.seal(NoiseChannel.Message.Json(reply))) {
                                                serverMem.send(frame)
                                            }
                                        }
                                        "ping" -> {
                                            for (frame in noise.seal(NoiseChannel.Message.Json(pongMessage()))) {
                                                serverMem.send(frame)
                                            }
                                        }
                                    }
                                }
                                else -> Unit
                            }
                        }
                    } catch (_: Throwable) {
                    }
                }
                serverJobs.add(job)
                clientMem
            },
        )

        try {
            channel.start()
            withTimeout(3_000L) { channel.connectionState.first { it is ConnectionState.Online } }

            withTimeout(5_000L) {
                HostClient(channel).restartNormally()
            }

            val wireRequest = withTimeout(3_000L) { receivedRequest.await() }
            assertEquals("request", wireRequest.str("type"))
            assertEquals("diagnostics.restartNormally", wireRequest.str("method"))
            assertEquals(JsonNull, wireRequest["params"])
        } finally {
            channel.stop()
            serverJobs.forEach { it.cancel() }
        }
    }
}
