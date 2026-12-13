package sh.kettu.kit.remote

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.client.HostClient
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.int
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.core.str
import sh.kettu.kit.model.ThreadState
import java.util.Collections

/**
 * 验证 Android 端超过 64 KiB 大 JSON 响应的流式分块传输（`response-stream`）：
 * 1. `hello.features` 正确声明 `response-stream`；
 * 2. 压缩（raw deflate）与未压缩 `response.stream` + 多片 `bytes` + `stream.end` 还原完整 JSON 结果；
 * 3. 主机取消流或流数据损坏时及时向调用方报错而不挂起。
 */
class ResponseStreamTest {

    private val testClient = ClientInfo(kind = "android", version = "0.0.12", platform = "android 15")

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

    private fun sendBytesChunked(transport: Transport, channel: NoiseChannel, stream: UInt, data: ByteArray, chunkSize: Int) {
        var offset = 0
        while (offset < data.size) {
            val end = minOf(offset + chunkSize, data.size)
            val part = data.copyOfRange(offset, end)
            for (frame in channel.seal(NoiseChannel.Message.Bytes(stream, part))) {
                transport.send(frame)
            }
            offset = end
        }
    }

    @Test
    fun `RemoteChannel 声明 response-stream 并正确重组解压流式 JSON 回答与处理取消报错`(): Unit = runBlocking {
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val addr = DirectAddress("203.0.113.55", 42420)
        val host = KnownHost(
            name = "Test Studio",
            publicKey = hostKey.publicKey,
            addresses = listOf(addr),
            platform = "darwin",
            version = "0.1.33",
        )

        val capturedFeatures = CompletableDeferred<List<String>>()
        val serverJobs = Collections.synchronizedList(mutableListOf<kotlinx.coroutines.Job>())

        val channel = RemoteChannel(
            host = host,
            client = testClient,
            deviceKey = { deviceKey },
            timing = RemoteChannel.Timing(attemptMs = 2_000L, backoffMs = 50L),
            connect = {
                val (cMem, sMem) = MemoryTransport.pair()
                val job = launch(Dispatchers.Default) {
                    try {
                        val ch = acceptHostHandshake(sMem, hostKey)
                        val hello = ch.open(sMem.receive()) as NoiseChannel.Message.Json
                        val feats = (hello.value as JsonObject)["features"]!!.jsonArray.map { it.toString().trim('"') }
                        capturedFeatures.complete(feats)
                        val welcome = JsonObject(
                            mapOf(
                                "type" to JsonPrimitive("welcome"),
                                "protocol" to JsonPrimitive(PROTOCOL_VERSION),
                                "host" to jsonObj("name" to "Test Studio", "platform" to "darwin", "version" to "0.1.33"),
                                "features" to JsonArray(listOf(JsonPrimitive(RESPONSE_STREAM_FEATURE), JsonPrimitive(BYTES_FEATURE))),
                                "terminal" to JsonPrimitive(true),
                                "addresses" to JsonArray(listOf(jsonObj("host" to addr.host, "port" to addr.port))),
                                "resume" to JsonPrimitive("tok_rs"),
                            ),
                        )
                        sendJson(sMem, ch, welcome)
                        var nextStream = 2U
                        while (true) {
                            val msg = ch.open(sMem.receive()) as? NoiseChannel.Message.Json ?: continue
                            when (msg.value.str("type")) {
                                "ping" -> sendJson(sMem, ch, pongMessage())
                                "request" -> {
                                    val reqId = msg.value.int("id") ?: continue
                                    val method = msg.value.str("method") ?: continue
                                    val params = (msg.value as JsonObject)["params"] ?: jsonObj()
                                    val sid = nextStream
                                    nextStream += 2U
                                    when (method) {
                                        "streamed.deflate" -> {
                                            val raw = KettuJson.encodeToString<JsonElement>(params).toByteArray(Charsets.UTF_8)
                                            val compressed = RawDeflate.deflate(raw)
                                            sendJson(
                                                sMem,
                                                ch,
                                                jsonObj(
                                                    "type" to "response.stream",
                                                    "id" to reqId,
                                                    "stream" to sid.toLong(),
                                                    "size" to compressed.size,
                                                    "encoding" to "deflate",
                                                ),
                                            )
                                            sendBytesChunked(sMem, ch, sid, compressed, chunkSize = 1024)
                                            sendJson(sMem, ch, streamEndMessage(sid))
                                        }
                                        "streamed.plain" -> {
                                            val raw = KettuJson.encodeToString<JsonElement>(params).toByteArray(Charsets.UTF_8)
                                            sendJson(
                                                sMem,
                                                ch,
                                                jsonObj(
                                                    "type" to "response.stream",
                                                    "id" to reqId,
                                                    "stream" to sid.toLong(),
                                                    "size" to raw.size,
                                                ),
                                            )
                                            sendBytesChunked(sMem, ch, sid, raw, chunkSize = 16)
                                            sendJson(sMem, ch, streamEndMessage(sid))
                                        }
                                        "streamed.cancel" -> {
                                            sendJson(
                                                sMem,
                                                ch,
                                                jsonObj(
                                                    "type" to "response.stream",
                                                    "id" to reqId,
                                                    "stream" to sid.toLong(),
                                                    "size" to 4096,
                                                    "encoding" to "deflate",
                                                ),
                                            )
                                            sendJson(
                                                sMem,
                                                ch,
                                                JsonObject(
                                                    mapOf(
                                                        "type" to JsonPrimitive("stream.cancel"),
                                                        "stream" to JsonPrimitive(sid.toLong()),
                                                        "error" to jsonObj("code" to "internal", "message" to "Stream aborted"),
                                                    ),
                                                ),
                                            )
                                        }
                                        "streamed.corrupt" -> {
                                            val bad = byteArrayOf(0x01, 0x02, 0x03, 0x04)
                                            sendJson(
                                                sMem,
                                                ch,
                                                jsonObj(
                                                    "type" to "response.stream",
                                                    "id" to reqId,
                                                    "stream" to sid.toLong(),
                                                    "size" to bad.size,
                                                    "encoding" to "deflate",
                                                ),
                                            )
                                            sendBytesChunked(sMem, ch, sid, bad, chunkSize = 4)
                                            sendJson(sMem, ch, streamEndMessage(sid))
                                        }
                                    }
                                }
                            }
                        }
                    } catch (_: Throwable) {
                    }
                }
                serverJobs.add(job)
                cMem
            },
        )

        try {
            channel.start()
            withTimeout(3_000L) { channel.connectionState.first { it is ConnectionState.Online } }

            // 1. 确认 hello.features 声明 response-stream
            val feats = withTimeout(2_000L) { capturedFeatures.await() }
            assertTrue(RESPONSE_STREAM_FEATURE in feats, "hello.features 必须声明 response-stream")

            // 2. 超过 64 KiB 的 raw deflate 流式 JSON 回答分片重组并还原
            val bigPayload = jsonObj(
                "ok" to true,
                "content" to "android-streamed-response-0123456789\n".repeat(2500),
                "count" to 2500,
            )
            val gotBig = withTimeout(3_000L) { channel.request("streamed.deflate", bigPayload) }
            assertEquals(bigPayload, gotBig)

            // 3. 未压缩 UTF-8 流式 JSON 回答分片还原
            val plainPayload = jsonObj("ok" to true, "note" to "简体中文未压缩流式内容")
            val gotPlain = withTimeout(3_000L) { channel.request("streamed.plain", plainPayload) }
            assertEquals(plainPayload, gotPlain)

            // 4. 流被主机取消时透传错误
            val cancelledErr = assertThrows(HostRpcException::class.java) {
                runBlocking { withTimeout(3_000L) { channel.request("streamed.cancel", jsonObj()) } }
            }
            assertEquals("internal", cancelledErr.code)

            // 5. 损坏的 deflate 流返回错误而不挂起
            assertThrows(HostRpcException::class.java) {
                runBlocking { withTimeout(3_000L) { channel.request("streamed.corrupt", jsonObj()) } }
            }
        } finally {
            channel.stop()
            serverJobs.forEach { it.cancel() }
        }
    }

    @Test
    fun `decodes multi-MiB deflated response stream for sessions open with 64-bit token counters`(): Unit = runBlocking {
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val addr = DirectAddress("203.0.113.56", 42421)
        val host = KnownHost(
            name = "Long Session Host",
            publicKey = hostKey.publicKey,
            addresses = listOf(addr),
            platform = "darwin",
            version = "0.1.35",
        )

        val entries = (0 until 320).map { i ->
            buildJsonObject {
                put("id", "turn-$i")
                put("kind", "agent")
                put("markdown", "Turn $i content: " + "0123456789abcdef".repeat(250))
                put("streaming", false)
            }
        }
        val snapshotPayload = buildJsonObject {
            put(
                "session",
                KettuJson.parseToJsonElement(
                    """
                    {
                      "id": "sess-big",
                      "agentId": "claude-code",
                      "projectPath": "/work/repo",
                      "status": "ready",
                      "usage": {
                        "used": 180000,
                        "size": 200000,
                        "tokens": {
                          "total": 3900000000,
                          "input": 2500000000,
                          "output": 45000000,
                          "cacheRead": 3100000000
                        }
                      },
                      "createdAt": 1000,
                      "updatedAt": 900000
                    }
                    """.trimIndent(),
                ),
            )
            put("entries", JsonArray(entries))
            put("seq", 999)
            put("older", 680)
        }
        val rawBytes = KettuJson.encodeToString<JsonElement>(snapshotPayload).toByteArray(Charsets.UTF_8)
        assertTrue(rawBytes.size > 1_200_000, "Expected snapshot JSON > 1.2 MiB, got ${rawBytes.size}")
        val compressed = RawDeflate.deflate(rawBytes)

        val serverJobs = Collections.synchronizedList(mutableListOf<kotlinx.coroutines.Job>())
        val channel = RemoteChannel(
            host = host,
            client = testClient,
            deviceKey = { deviceKey },
            timing = RemoteChannel.Timing(attemptMs = 2_000L, backoffMs = 50L),
            connect = {
                val (cMem, sMem) = MemoryTransport.pair()
                val job = launch(Dispatchers.Default) {
                    try {
                        val ch = acceptHostHandshake(sMem, hostKey)
                        ch.open(sMem.receive())
                        val welcome = JsonObject(
                            mapOf(
                                "type" to JsonPrimitive("welcome"),
                                "protocol" to JsonPrimitive(PROTOCOL_VERSION),
                                "host" to jsonObj("name" to "Long Session Host", "platform" to "darwin", "version" to "0.1.35"),
                                "features" to JsonArray(listOf(JsonPrimitive(RESPONSE_STREAM_FEATURE), JsonPrimitive(BYTES_FEATURE))),
                                "terminal" to JsonPrimitive(true),
                                "addresses" to JsonArray(listOf(jsonObj("host" to addr.host, "port" to addr.port))),
                                "resume" to JsonPrimitive("tok_big"),
                            ),
                        )
                        sendJson(sMem, ch, welcome)
                        var nextStream = 2U
                        while (true) {
                            val msg = ch.open(sMem.receive()) as? NoiseChannel.Message.Json ?: continue
                            when (msg.value.str("type")) {
                                "ping" -> sendJson(sMem, ch, pongMessage())
                                "request" -> {
                                    val reqId = msg.value.int("id") ?: continue
                                    when (msg.value.str("method")) {
                                        "sessions.watch" -> sendJson(
                                            sMem,
                                            ch,
                                            jsonObj("type" to "response", "id" to reqId, "result" to jsonObj("ok" to true)),
                                        )
                                        "sessions.open" -> {
                                            val sid = nextStream
                                            nextStream += 2U
                                            sendJson(
                                                sMem,
                                                ch,
                                                jsonObj(
                                                    "type" to "response.stream",
                                                    "id" to reqId,
                                                    "stream" to sid.toLong(),
                                                    "size" to compressed.size,
                                                    "encoding" to "deflate",
                                                ),
                                            )
                                            sendBytesChunked(sMem, ch, sid, compressed, chunkSize = 16_384)
                                            sendJson(sMem, ch, streamEndMessage(sid))
                                        }
                                    }
                                }
                            }
                        }
                    } catch (_: Throwable) {
                    }
                }
                serverJobs.add(job)
                cMem
            },
        )

        try {
            channel.start()
            withTimeout(3_000L) { channel.connectionState.first { it is ConnectionState.Online } }
            val client = HostClient(channel)
            val snapshot = withTimeout(5_000L) { client.watchAndOpen("sess-big") }
            val thread = ThreadState.fromSnapshot(snapshot)

            assertEquals(999, thread.seq)
            assertEquals(680, thread.older)
            assertEquals(320, thread.entries.size)
            assertEquals("turn-319", thread.entries.last().id)
            assertEquals(3_900_000_000L, thread.session.usage?.tokens?.total)
            assertEquals(2_500_000_000L, thread.session.usage?.tokens?.input)
            assertEquals(45_000_000L, thread.session.usage?.tokens?.output)
            assertEquals(3_100_000_000L, thread.session.usage?.tokens?.cacheRead)
        } finally {
            channel.stop()
            serverJobs.forEach { it.cancel() }
        }
    }
}
