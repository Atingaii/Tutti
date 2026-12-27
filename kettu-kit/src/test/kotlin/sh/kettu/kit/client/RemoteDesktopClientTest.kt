package sh.kettu.kit.client

import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.HostChannel
import sh.kettu.kit.core.HostEvent
import sh.kettu.kit.core.arr
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.double
import sh.kettu.kit.core.int
import sh.kettu.kit.core.obj
import sh.kettu.kit.core.str
import sh.kettu.kit.model.RemoteDesktopAckCoalescer
import sh.kettu.kit.model.RemoteDesktopCodec
import sh.kettu.kit.model.RemoteDesktopEvent
import sh.kettu.kit.model.RemoteDesktopFrame
import sh.kettu.kit.model.RemoteDesktopFrameGate
import sh.kettu.kit.model.RemoteDesktopFrameKind
import sh.kettu.kit.model.RemoteDesktopHostStatus
import sh.kettu.kit.model.RemoteDesktopInputEvent
import sh.kettu.kit.model.RemoteDesktopKeyAction
import sh.kettu.kit.model.RemoteDesktopMode
import sh.kettu.kit.model.RemoteDesktopModifier
import sh.kettu.kit.model.RemoteDesktopMouseAction
import sh.kettu.kit.model.RemoteDesktopMouseButton
import sh.kettu.kit.model.RemoteDesktopOpenEventBuffer
import sh.kettu.kit.model.RemoteDesktopPermissions
import sh.kettu.kit.model.RemoteDesktopQuality
import java.util.Base64

class RemoteDesktopClientTest {
    private class FakeHostChannel : HostChannel {
        val calls = mutableListOf<Pair<String, JsonObject>>()
        var responder: (String, JsonObject) -> JsonElement? = { _, _ -> buildJsonObject { put("ok", true) } }
        private val eventFlow = MutableSharedFlow<HostEvent>(extraBufferCapacity = 16)

        override val events: Flow<HostEvent> = eventFlow

        override suspend fun request(method: String, params: JsonObject): JsonElement? {
            calls.add(method to params)
            return responder(method, params)
        }

        suspend fun emit(name: String, payload: JsonObject) {
            eventFlow.emit(HostEvent(name, payload))
        }
    }

    @Test
    fun `status and open serialize parameters and parse host responses accurately`() = runTest {
        val channel = FakeHostChannel()
        val client = RemoteDesktopClient(channel)

        channel.responder = { method, _ ->
            when (method) {
                "remoteDesktop.status" -> buildJsonObject {
                    put("supported", true)
                    put("installed", true)
                    put("enabled", true)
                    put(
                        "permissions",
                        buildJsonObject {
                            put("screenRecording", true)
                            put("accessibility", true)
                        },
                    )
                    put("permissionsReady", true)
                    put("hardwareEncoder", true)
                    put(
                        "displays",
                        buildJsonArray {
                            add(
                                buildJsonObject {
                                    put("id", 1)
                                    put("index", 0)
                                    put("name", "Built-in Retina Display")
                                    put("width", 2560)
                                    put("height", 1440)
                                    put("scaleFactor", 2.0)
                                    put("primary", true)
                                },
                            )
                        },
                    )
                    put(
                        "activeController",
                        buildJsonObject {
                            put("viewerId", "v-prev")
                            put("deviceId", "dev-1")
                            put("deviceName", "Pixel 9")
                            put("via", "direct")
                        },
                    )
                    put("viewerCount", 1)
                    put(
                        "agentOperator",
                        buildJsonObject {
                            put("sessionId", "sess-1")
                            put("agentName", "Claude")
                        },
                    )
                }

                "remoteDesktop.open" -> buildJsonObject {
                    put("viewerId", "v-42")
                    put("mode", "view")
                    put(
                        "displays",
                        buildJsonArray {
                            add(
                                buildJsonObject {
                                    put("id", 1)
                                    put("index", 0)
                                    put("name", "Primary")
                                    put("width", 1920)
                                    put("height", 1080)
                                    put("scaleFactor", 1.0)
                                    put("primary", true)
                                },
                            )
                        },
                    )
                    put("activeDisplayIndex", 0)
                    put("codec", "h264")
                    put("hardwareEncoder", true)
                    put("width", 1920)
                    put("height", 1080)
                    put(
                        "activeController",
                        buildJsonObject {
                            put("viewerId", "v-prev")
                            put("deviceId", "dev-1")
                            put("deviceName", "MacBook Pro")
                            put("via", "relay")
                        },
                    )
                }

                else -> buildJsonObject { put("ok", true) }
            }
        }

        val status = client.status()
        assertTrue(status.isReady)
        assertTrue(status.hardwareEncoder)
        assertEquals(1, status.displays.size)
        assertEquals("Built-in Retina Display", status.displays[0].name)
        assertEquals("Pixel 9", status.activeController?.deviceName)
        assertEquals("Claude", status.agentOperator?.agentName)

        val opened = client.open(
            mode = RemoteDesktopMode.CONTROL,
            takeOver = false,
            quality = RemoteDesktopQuality.CRISP,
            codec = RemoteDesktopCodec.H264,
            displayIndex = 0,
            mapPrimaryModifier = true,
        )
        assertEquals("v-42", opened.viewerId)
        assertEquals(RemoteDesktopMode.VIEW, opened.mode)
        assertEquals(RemoteDesktopCodec.H264, opened.codec)
        assertEquals(1920, opened.width)
        assertEquals(1080, opened.height)
        assertEquals("MacBook Pro", opened.activeController?.deviceName)

        val (openMethod, openParams) = channel.calls[1]
        assertEquals("remoteDesktop.open", openMethod)
        assertEquals("control", openParams.str("mode"))
        assertEquals(false, openParams.bool("takeOver"))
        assertEquals("crisp", openParams.str("quality"))
        assertEquals("h264", openParams.str("codec"))
        assertEquals(0, openParams.int("displayIndex"))
        assertEquals(true, openParams.bool("mapPrimaryModifier"))
    }

    @Test
    fun `control RPC methods send exact method names and payloads`() = runTest {
        val channel = FakeHostChannel()
        val client = RemoteDesktopClient(channel)

        channel.responder = { method, _ ->
            when (method) {
                "remoteDesktop.takeOver" -> buildJsonObject {
                    put("mode", "control")
                    put(
                        "activeController",
                        buildJsonObject {
                            put("viewerId", "v-1")
                            put("deviceId", "dev-me")
                            put("deviceName", "My Phone")
                            put("via", "direct")
                        },
                    )
                }

                "remoteDesktop.setMode" -> buildJsonObject {
                    put("mode", "view")
                }

                "remoteDesktop.selectDisplay" -> buildJsonObject {
                    put("activeDisplayIndex", 1)
                    put(
                        "display",
                        buildJsonObject {
                            put("id", 2)
                            put("index", 1)
                            put("name", "Studio Display")
                            put("width", 5120)
                            put("height", 2880)
                            put("scaleFactor", 2.0)
                            put("primary", false)
                        },
                    )
                }

                "remoteDesktop.setQuality" -> buildJsonObject { put("quality", "native") }
                "remoteDesktop.pause" -> buildJsonObject { put("paused", true) }
                else -> buildJsonObject { put("ok", true) }
            }
        }

        val taken = client.takeOver("v-1")
        assertEquals(RemoteDesktopMode.CONTROL, taken.mode)
        assertEquals("My Phone", taken.activeController?.deviceName)

        val demoted = client.setMode("v-1", RemoteDesktopMode.VIEW)
        assertEquals(RemoteDesktopMode.VIEW, demoted.mode)
        assertNull(demoted.activeController)

        val disp = client.selectDisplay("v-1", 1)
        assertEquals(1, disp.activeDisplayIndex)
        assertEquals("Studio Display", disp.display?.name)

        val quality = client.setQuality("v-1", RemoteDesktopQuality.NATIVE)
        assertEquals(RemoteDesktopQuality.NATIVE, quality)

        val paused = client.pause("v-1", true)
        assertTrue(paused)

        client.ack("v-1", seq = 77, decodeMs = 4.25)
        client.close("v-1")

        val ackCall = channel.calls.first { it.first == "remoteDesktop.ack" }.second
        assertEquals("v-1", ackCall.str("viewerId"))
        assertEquals(77, ackCall.int("seq"))
        assertEquals(4.25, ackCall.double("decodeMs"))

        val closeCall = channel.calls.first { it.first == "remoteDesktop.close" }.second
        assertEquals("v-1", closeCall.str("viewerId"))
    }

    @Test
    fun `input serializes all 6 RemoteDesktopInputEvent variants with clamping`() = runTest {
        val channel = FakeHostChannel()
        val client = RemoteDesktopClient(channel)

        client.input("v-1", RemoteDesktopInputEvent.MouseMove(x = 1.5, y = -0.25))
        client.input("v-1", RemoteDesktopInputEvent.MouseMoveRel(dx = 14.0, dy = -6.5))
        client.input(
            "v-1",
            RemoteDesktopInputEvent.MouseButton(
                button = RemoteDesktopMouseButton.RIGHT,
                action = RemoteDesktopMouseAction.CLICK,
                x = 0.4,
                y = 0.6,
                modifiers = listOf(RemoteDesktopModifier.META, RemoteDesktopModifier.SHIFT),
            ),
        )
        client.input("v-1", RemoteDesktopInputEvent.Wheel(deltaX = 0.0, deltaY = -40.0, x = 0.5, y = 0.5))
        client.input(
            "v-1",
            RemoteDesktopInputEvent.Key(
                code = "KeyC",
                action = RemoteDesktopKeyAction.PRESS,
                modifiers = listOf(RemoteDesktopModifier.CTRL),
            ),
        )
        client.input("v-1", RemoteDesktopInputEvent.Text("你好世界"))

        assertEquals(6, channel.calls.size)

        val move = channel.calls[0].second.obj("event")!!
        assertEquals("mouseMove", move.str("kind"))
        assertEquals(1.0, move.double("x"))
        assertEquals(0.0, move.double("y"))

        val moveRel = channel.calls[1].second.obj("event")!!
        assertEquals("mouseMoveRel", moveRel.str("kind"))
        assertEquals(14.0, moveRel.double("dx"))
        assertEquals(-6.5, moveRel.double("dy"))

        val btn = channel.calls[2].second.obj("event")!!
        assertEquals("mouseButton", btn.str("kind"))
        assertEquals("right", btn.str("button"))
        assertEquals("click", btn.str("action"))
        assertEquals(
            listOf("meta", "shift"),
            btn.arr("modifiers")?.map { (it as JsonPrimitive).content },
        )

        val wheel = channel.calls[3].second.obj("event")!!
        assertEquals("wheel", wheel.str("kind"))
        assertEquals(-40.0, wheel.double("deltaY"))

        val key = channel.calls[4].second.obj("event")!!
        assertEquals("key", key.str("kind"))
        assertEquals("KeyC", key.str("code"))
        assertEquals("press", key.str("action"))
        assertEquals(listOf("ctrl"), key.arr("modifiers")?.map { (it as JsonPrimitive).content })

        val text = channel.calls[5].second.obj("event")!!
        assertEquals("text", text.str("kind"))
        assertEquals("你好世界", text.str("text"))
    }

    @Test
    fun `frame event decodes both $bytes stream objects and standard base64 strings`() = runTest {
        val rawPayload = byteArrayOf(0x00, 0x00, 0x00, 0x04, 0x65, 0x88.toByte(), 0xFB.toByte(), 0xFF.toByte())
        val base64Url = Base64.getUrlEncoder().withoutPadding().encodeToString(rawPayload)
        val base64Std = Base64.getEncoder().encodeToString(rawPayload)

        val streamBytesJson = buildJsonObject {
            put("type", "remoteDesktop.frame")
            put("viewerId", "v-1")
            put("kind", "key")
            put("displayIndex", 0)
            put("seq", 10)
            put("timestampUs", 1234567L)
            put("width", 1920)
            put("height", 1080)
            put("cursorIncluded", false)
            put("hardwareEncoded", true)
            put(
                "data",
                buildJsonObject {
                    put("\$bytes", base64Url)
                    put("size", rawPayload.size)
                },
            )
        }

        val base64Json = buildJsonObject {
            put("type", "remoteDesktop.frame")
            put("viewerId", "v-1")
            put("kind", "delta")
            put("displayIndex", 0)
            put("seq", 11)
            put("timestampUs", 1251234L)
            put("width", 1920)
            put("height", 1080)
            put("cursorIncluded", true)
            put("hardwareEncoded", true)
            put("data", base64Std)
        }

        val ev1 = RemoteDesktopEvent.fromJson(streamBytesJson) as? RemoteDesktopEvent.Frame
        assertNotNull(ev1)
        assertEquals(RemoteDesktopFrameKind.KEY, ev1!!.frame.kind)
        assertEquals(10, ev1.frame.seq)
        assertEquals(1234567L, ev1.frame.timestampUs)
        assertArrayEquals(rawPayload, ev1.frame.data)

        val ev2 = RemoteDesktopEvent.fromJson(base64Json) as? RemoteDesktopEvent.Frame
        assertNotNull(ev2)
        assertEquals(RemoteDesktopFrameKind.DELTA, ev2!!.frame.kind)
        assertEquals(11, ev2.frame.seq)
        assertTrue(ev2.frame.cursorIncluded)
        assertArrayEquals(rawPayload, ev2.frame.data)
    }

    @Test
    fun `parses all pushed event types from channel events flow`() = runTest {
        val channel = FakeHostChannel()
        val client = RemoteDesktopClient(channel)

        val received = mutableListOf<RemoteDesktopEvent>()
        val collectJob = launch {
            client.events.collect { received.add(it) }
        }
        testScheduler.runCurrent()

        channel.emit(
            "remoteDesktop.cursor",
            buildJsonObject {
                put("type", "remoteDesktop.cursor")
                put("viewerId", "v-1")
                put("x", 0.25)
                put("y", 0.75)
                put("visible", true)
                put("shape", "ibeam")
            },
        )
        channel.emit(
            "remoteDesktop.modeChanged",
            buildJsonObject {
                put("type", "remoteDesktop.modeChanged")
                put("viewerId", "v-1")
                put("mode", "view")
                put(
                    "activeController",
                    buildJsonObject {
                        put("viewerId", "v-2")
                        put("deviceId", "dev-2")
                        put("deviceName", "iPad Pro")
                        put("via", "direct")
                    },
                )
            },
        )
        channel.emit(
            "remoteDesktop.notice",
            buildJsonObject {
                put("type", "remoteDesktop.notice")
                put("viewerId", "v-1")
                put("code", "uipi_blocked")
                put("message", "Elevated window")
            },
        )
        channel.emit(
            "remoteDesktop.closed",
            buildJsonObject {
                put("type", "remoteDesktop.closed")
                put("viewerId", "v-1")
                put("reason", "kicked_by_owner")
            },
        )
        testScheduler.runCurrent()
        collectJob.cancel()

        assertEquals(4, received.size)
        val cursor = received[0] as RemoteDesktopEvent.Cursor
        assertEquals(0.25, cursor.cursor.x)
        assertEquals("ibeam", cursor.cursor.shape)

        val modeEv = received[1] as RemoteDesktopEvent.ModeChanged
        assertEquals(RemoteDesktopMode.VIEW, modeEv.mode)
        assertEquals("iPad Pro", modeEv.activeController?.deviceName)

        val notice = received[2] as RemoteDesktopEvent.Notice
        assertEquals("uipi_blocked", notice.code)

        val closed = received[3] as RemoteDesktopEvent.Closed
        assertEquals("kicked_by_owner", closed.reason)
    }

    @Test
    fun `ack coalescer keeps newest seq and frame gate blocks deltas until keyframe`() {
        val acks = RemoteDesktopAckCoalescer()
        assertTrue(acks.record(seq = 1, decodeMs = 3.2))
        assertFalse(acks.record(seq = 2, decodeMs = 4.1))
        assertFalse(acks.record(seq = 5, decodeMs = 2.8))
        val taken = acks.take()
        assertNotNull(taken)
        assertEquals(5, taken!!.seq)
        assertEquals(2.8, taken.decodeMs)
        assertNull(acks.take())

        val gate = RemoteDesktopFrameGate()
        assertTrue(gate.awaitingKeyFrame)
        assertFalse(gate.shouldDecode(RemoteDesktopFrameKind.DELTA))
        assertFalse(gate.shouldDecode(RemoteDesktopFrameKind.KEY))
        assertTrue(gate.shouldDecode(RemoteDesktopFrameKind.JPEG))

        gate.onConfigReceived()
        assertFalse(gate.shouldDecode(RemoteDesktopFrameKind.DELTA))
        assertTrue(gate.shouldDecode(RemoteDesktopFrameKind.KEY))
        assertFalse(gate.awaitingKeyFrame)
        assertTrue(gate.shouldDecode(RemoteDesktopFrameKind.DELTA))

        gate.onSurfaceOrCodecReset(preserveConfig = true)
        assertTrue(gate.awaitingKeyFrame)
        assertFalse(gate.shouldDecode(RemoteDesktopFrameKind.DELTA))
        assertTrue(gate.shouldDecode(RemoteDesktopFrameKind.KEY))
    }

    @Test
    fun `requestKeyframe sends viewerId and open event buffer replays matching pre-open events`() = runTest {
        val channel = FakeHostChannel()
        val client = RemoteDesktopClient(channel)

        client.requestKeyframe("v-42")
        assertEquals(1, channel.calls.size)
        assertEquals("remoteDesktop.requestKeyframe", channel.calls[0].first)
        assertEquals("v-42", channel.calls[0].second.str("viewerId"))

        val buffer = RemoteDesktopOpenEventBuffer(maxBuffered = 4)
        val delivered = mutableListOf<RemoteDesktopEvent>()

        val status = RemoteDesktopEvent.Status(
            RemoteDesktopHostStatus(
                supported = true,
                installed = true,
                enabled = true,
                permissions = RemoteDesktopPermissions(screenRecording = true, accessibility = true),
                permissionsReady = true,
                hardwareEncoder = true,
                displays = emptyList(),
                activeController = null,
                viewerCount = 0,
                agentOperator = null,
            ),
        )
        buffer.push(status) { delivered.add(it) }
        assertEquals(1, delivered.size)
        assertEquals(0, buffer.pendingCount)

        val cfg = RemoteDesktopEvent.Frame(
            RemoteDesktopFrame(
                viewerId = "v-1",
                kind = RemoteDesktopFrameKind.CONFIG,
                displayIndex = 0,
                seq = 1,
                timestampUs = 100L,
                width = 64,
                height = 48,
                cursorIncluded = true,
                hardwareEncoded = true,
                data = byteArrayOf(1, 2, 3),
            ),
        )
        val other = RemoteDesktopEvent.Frame(
            RemoteDesktopFrame(
                viewerId = "v-other",
                kind = RemoteDesktopFrameKind.KEY,
                displayIndex = 0,
                seq = 1,
                timestampUs = 150L,
                width = 64,
                height = 48,
                cursorIncluded = true,
                hardwareEncoded = true,
                data = byteArrayOf(4, 5),
            ),
        )
        val key = RemoteDesktopEvent.Frame(
            RemoteDesktopFrame(
                viewerId = "v-1",
                kind = RemoteDesktopFrameKind.KEY,
                displayIndex = 0,
                seq = 2,
                timestampUs = 200L,
                width = 64,
                height = 48,
                cursorIncluded = true,
                hardwareEncoded = true,
                data = byteArrayOf(6, 7),
            ),
        )
        buffer.push(cfg) { delivered.add(it) }
        buffer.push(other) { delivered.add(it) }
        buffer.push(key) { delivered.add(it) }
        assertEquals(1, delivered.size)
        assertEquals(3, buffer.pendingCount)

        val replayed = buffer.resolve("v-1") { delivered.add(it) }
        assertEquals(2, replayed)
        assertEquals(0, buffer.pendingCount)
        assertEquals(listOf(status, cfg, key), delivered)

        val delta = RemoteDesktopEvent.Frame(
            RemoteDesktopFrame(
                viewerId = "v-1",
                kind = RemoteDesktopFrameKind.DELTA,
                displayIndex = 0,
                seq = 3,
                timestampUs = 300L,
                width = 64,
                height = 48,
                cursorIncluded = true,
                hardwareEncoded = true,
                data = byteArrayOf(8),
            ),
        )
        buffer.push(delta) { delivered.add(it) }
        buffer.push(other) { delivered.add(it) }
        assertEquals(listOf(status, cfg, key, delta), delivered)

        buffer.clear()
        buffer.push(delta) { delivered.add(it) }
        assertEquals(4, delivered.size)

        buffer.reset()
        buffer.push(cfg) { delivered.add(it) }
        assertEquals(1, buffer.pendingCount)
        assertEquals(1, buffer.resolve("v-1") { delivered.add(it) })
        assertEquals(5, delivered.size)
    }
}
