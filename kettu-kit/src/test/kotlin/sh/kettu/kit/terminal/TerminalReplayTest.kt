package sh.kettu.kit.terminal

import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.flow.take
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.async
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test
import org.junit.jupiter.params.ParameterizedTest
import org.junit.jupiter.params.provider.ValueSource
import sh.kettu.kit.client.TerminalClient
import sh.kettu.kit.core.int
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.core.str
import sh.kettu.kit.model.TerminalEvent
import sh.kettu.kit.remote.ClientInfo
import sh.kettu.kit.remote.DirectAddress
import sh.kettu.kit.remote.KnownHost
import sh.kettu.kit.remote.MemoryTransport
import sh.kettu.kit.remote.NoiseChannel
import sh.kettu.kit.remote.NoiseHandshake
import sh.kettu.kit.remote.NoiseKeyPair
import sh.kettu.kit.remote.NoisePattern
import sh.kettu.kit.remote.PROTOCOL_VERSION
import sh.kettu.kit.remote.RemoteChannel
import sh.kettu.kit.remote.Transport

/** A terminal's replay and the output around its answer (`docs/terminals.md`), with the data the iOS and HarmonyOS tests use. */
class TerminalReplayTest {
    private val replay = "$ ls\r\n"

    private fun printed(data: String): JsonObject =
        jsonObj("type" to "event", "event" to jsonObj("type" to "terminal.data", "id" to "t1", "data" to data))

    private fun Transport.send(channel: NoiseChannel, message: NoiseChannel.Message) {
        for (frame in channel.seal(message)) send(frame)
    }

    private fun Transport.send(channel: NoiseChannel, value: JsonObject) = send(channel, NoiseChannel.Message.Json(value))

    private fun Transport.answerAttach(channel: NoiseChannel, id: Int, split: Boolean) {
        val result = jsonObj("replay" to replay, "cols" to 80, "rows" to 24)
        send(channel, printed("$ "))
        send(channel, printed("ls\r\n"))
        if (split) {
            val bytes = result.toString().toByteArray()
            send(channel, jsonObj("type" to "response.stream", "id" to id, "stream" to 2, "size" to bytes.size))
            send(channel, NoiseChannel.Message.Bytes(2u, bytes.copyOfRange(0, bytes.size / 2)))
            send(channel, printed("a.txt\r\n"))
            send(channel, NoiseChannel.Message.Bytes(2u, bytes.copyOfRange(bytes.size / 2, bytes.size)))
            send(channel, jsonObj("type" to "stream.end", "stream" to 2))
        } else {
            send(channel, jsonObj("type" to "response", "id" to id, "result" to result))
            send(channel, printed("a.txt\r\n"))
        }
        send(channel, printed("b.txt\r\n"))
        send(channel, printed("$ "))
    }

    /** A host over the encrypted channel, in this process, that answers `terminals.attach`. */
    private suspend fun serve(transport: Transport, key: NoiseKeyPair, split: Boolean) {
        val handshake = NoiseHandshake(NoisePattern.IK, NoiseHandshake.Role.Responder { true }, key)
        handshake.readMessage(transport.receive())
        transport.send(handshake.writeMessage())
        val channel = NoiseChannel(handshake.split())
        while (true) {
            val message = channel.open(transport.receive()) as? NoiseChannel.Message.Json ?: continue
            when (message.value.str("type")) {
                "hello" -> transport.send(
                    channel,
                    JsonObject(
                        mapOf(
                            "type" to JsonPrimitive("welcome"),
                            "protocol" to JsonPrimitive(PROTOCOL_VERSION),
                            "host" to jsonObj("name" to "Studio", "platform" to "darwin", "version" to "1"),
                            "features" to JsonArray(listOf(JsonPrimitive("bytes"), JsonPrimitive("response-stream"))),
                            "terminal" to JsonPrimitive(true),
                        ),
                    ),
                )
                "request" -> transport.answerAttach(channel, message.value.int("id")!!, split)
            }
        }
    }

    /**
     * The host's own order: output before the answer is in the replay, output while the replay's
     * parts come and after it is not. The screen is the same wherever the request returns among
     * the events.
     */
    @ParameterizedTest
    @ValueSource(booleans = [false, true])
    fun `draws output before, during and after the answer once`(split: Boolean): Unit = runBlocking {
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val (near, far) = MemoryTransport.pair()
        val host = launch(Dispatchers.Default) { runCatching { serve(far, hostKey, split) } }
        val channel = RemoteChannel(
            host = KnownHost(
                name = "Studio",
                publicKey = hostKey.publicKey,
                addresses = listOf(DirectAddress("203.0.113.7", 42420)),
                platform = "darwin",
                version = "1",
            ),
            client = ClientInfo(kind = "android", version = "1", platform = "android"),
            deviceKey = { deviceKey },
            connect = { near },
        )
        try {
            withTimeout(5_000) {
                val events = async(start = CoroutineStart.UNDISPATCHED) { channel.events.take(5).toList() }
                val answer = TerminalClient(channel).attach("t1")
                assertEquals(replay, answer.text)
                val read = events.await()
                for (returned in 0..read.size) {
                    val coord = TerminalStreamCoordinator(40, 10)
                    val generation = coord.tryBeginAttach()!!
                    for (index in 0..read.size) {
                        if (index == returned) coord.completeAttach(generation, answer.text, answer.place)
                        val event = read.getOrNull(index) ?: break
                        val data = TerminalEvent.fromJson(event.payload as JsonObject) as TerminalEvent.Data
                        coord.enqueueData(data.data, event.order)
                    }
                    coord.flushPending()
                    val lines = coord.emulator.plainLines().take(4).map { it.trimEnd() }
                    assertEquals(listOf("$ ls", "a.txt", "b.txt", "$"), lines, "returned at $returned")
                    assertEquals("a.txt\r\nb.txt\r\n$ ".length, coord.currentUnackedChars, "returned at $returned")
                }
            }
        } finally {
            channel.stop()
            host.cancelAndJoin()
        }
    }

    private fun screen(coord: TerminalStreamCoordinator): List<String> {
        coord.flushPending()
        return coord.emulator.plainLines().map { it.trimEnd() }.dropLastWhile { it.isEmpty() }
    }

    /** The same text again is new output, not a repeat: only its place tells. */
    @Test
    fun `keeps output that reads like the replay`() {
        val coord = TerminalStreamCoordinator(40, 10)
        val generation = coord.tryBeginAttach()!!
        coord.enqueueData("y\r\n", order = 1)
        coord.enqueueData("y\r\n", order = 2)
        coord.completeAttach(generation, "y\r\n", place = 1)
        coord.enqueueData("y\r\n", order = 3)
        assertEquals(listOf("y", "y", "y"), screen(coord))
    }

    /** A channel that does not count: what came before the request returned is taken to be in the replay. */
    @Test
    fun `takes the return as the place without one`() {
        val coord = TerminalStreamCoordinator(40, 10)
        val generation = coord.tryBeginAttach()!!
        coord.enqueueData("a")
        coord.completeAttach(generation, "a")
        coord.enqueueData("b")
        assertEquals(listOf("ab"), screen(coord))
    }

    @Test
    fun `a later attach replaces an earlier one`() {
        val coord = TerminalStreamCoordinator(40, 10)
        val first = coord.beginReattach()
        val second = coord.beginReattach()
        coord.enqueueData("a", order = 1)
        coord.completeAttach(first, "", place = 0)
        coord.failAttach(first)
        coord.completeAttach(second, "a", place = 1)
        coord.enqueueData("b", order = 2)
        assertEquals(listOf("ab"), screen(coord))
    }

    /** The host's own replay for a device that fell behind: older than the attach's before its answer, newer after it. */
    @Test
    fun `takes the newest replay`() {
        val coord = TerminalStreamCoordinator(40, 10)
        val generation = coord.tryBeginAttach()!!
        coord.applyReplay("old", order = 1)
        coord.enqueueData("lost", order = 2)
        coord.applyReplay("a, b", order = 3)
        coord.enqueueData(", c", order = 4)
        coord.completeAttach(generation, "a", place = 1)
        assertEquals(listOf("a, b, c"), screen(coord))
        assertEquals(", c".length, coord.currentUnackedChars)
        coord.applyReplay("a, b, c, d", order = 5)
        assertEquals(listOf("a, b, c, d"), screen(coord))
    }

    @Test
    fun `shows what came when the attach fails`() {
        val coord = TerminalStreamCoordinator(40, 10)
        val generation = coord.tryBeginAttach()!!
        coord.enqueueData("a", order = 1)
        coord.failAttach(generation)
        coord.enqueueData("b", order = 2)
        assertEquals(listOf("ab"), screen(coord))
    }
}
