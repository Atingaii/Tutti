package cn.sparkon.tutti.app

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.encodeToJsonElement
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.HostChannel
import sh.kettu.kit.core.HostEvent
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.model.AgentOptions
import sh.kettu.kit.model.AgentStatus
import sh.kettu.kit.model.Project
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.TaskSummary
import sh.kettu.kit.remote.ChannelMessage
import sh.kettu.kit.remote.ConnectionState
import sh.kettu.kit.remote.KnownHost
import java.util.UUID

class DeviceListWatchHostModelTest {

    private class RecordingHostChannel(
        private val legacyUnknownDeviceWatch: Boolean = false,
    ) : HostChannel {
        private val _events = MutableSharedFlow<HostEvent>(replay = 0, extraBufferCapacity = 32)
        override val events: Flow<HostEvent> = _events
        val deviceWatchCalls = mutableListOf<String>()

        suspend fun emitEvent(name: String, payload: JsonObject) {
            _events.emit(HostEvent(name = name, payload = payload))
        }

        override suspend fun request(method: String, params: JsonObject): JsonElement? = when (method) {
            "devices.watchList",
            "devices.unwatchList",
            -> {
                deviceWatchCalls += method
                if (legacyUnknownDeviceWatch) {
                    throw HostRpcException("unknown_method", "Unknown method: $method")
                }
                JsonNull
            }
            "sessions.list" -> KettuJson.encodeToJsonElement(emptyList<SessionSummary>())
            "projects.list" -> KettuJson.encodeToJsonElement(emptyList<Project>())
            "agents.list" -> KettuJson.encodeToJsonElement(emptyList<AgentStatus>())
            "agents.options" -> KettuJson.encodeToJsonElement(emptyList<AgentOptions>())
            "tasks.list" -> KettuJson.encodeToJsonElement(emptyList<TaskSummary>())
            else -> null
        }
    }

    private fun testKnownHost() = KnownHost(
        name = "Studio",
        publicKey = ByteArray(32) { 0x23 },
    )

    @Test
    fun `HostModel re-sends devices watchList on devices restarted and non-resume reconnect, not resume`() = runBlocking {
        val channel = RecordingHostChannel()
        val host = HostModel(
            knownHost = testKnownHost(),
            channel = channel,
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
        )
        try {
            val token = UUID.randomUUID()

            // No watch call until a screen retains the device list.
            host.deviceListWatcher.flush()
            assertEquals(emptyList<String>(), channel.deviceWatchCalls)

            // Retaining sends devices.watchList.
            host.deviceListWatcher.retain(token)
            host.deviceListWatcher.flush()
            assertEquals(listOf("devices.watchList"), channel.deviceWatchCalls)

            // Host emitting devices.restarted re-sends devices.watchList while watched.
            channel.emitEvent("devices.restarted", jsonObj("type" to "devices.restarted"))
            host.deviceListWatcher.flush()
            assertEquals(listOf("devices.watchList", "devices.watchList"), channel.deviceWatchCalls)

            // Resumed connection does not re-send devices.watchList redundantly.
            host.handleChannelMessage(ChannelMessage.State(ConnectionState.Reconnecting))
            host.handleChannelMessage(ChannelMessage.Resumed)
            host.handleChannelMessage(ChannelMessage.State(ConnectionState.Online))
            host.deviceListWatcher.flush()
            assertEquals(listOf("devices.watchList", "devices.watchList"), channel.deviceWatchCalls)

            // Non-resume reconnect re-sends devices.watchList.
            host.handleChannelMessage(ChannelMessage.State(ConnectionState.Reconnecting))
            host.handleChannelMessage(ChannelMessage.State(ConnectionState.Online))
            host.deviceListWatcher.flush()
            assertEquals(
                listOf("devices.watchList", "devices.watchList", "devices.watchList"),
                channel.deviceWatchCalls,
            )

            // Leaving sends devices.unwatchList, and subsequent restarts send nothing.
            host.deviceListWatcher.release(token)
            host.deviceListWatcher.flush()
            channel.emitEvent("devices.restarted", jsonObj("type" to "devices.restarted"))
            host.deviceListWatcher.flush()
            assertEquals(
                listOf("devices.watchList", "devices.watchList", "devices.watchList", "devices.unwatchList"),
                channel.deviceWatchCalls,
            )
        } finally {
            host.stop()
        }
    }

    @Test
    fun `HostModel tolerates unknown_method on older hosts for device list watch`() = runBlocking {
        val channel = RecordingHostChannel(legacyUnknownDeviceWatch = true)
        val host = HostModel(
            knownHost = testKnownHost(),
            channel = channel,
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
        )
        try {
            val token = UUID.randomUUID()
            host.deviceListWatcher.retain(token)
            host.deviceListWatcher.flush()
            host.deviceListWatcher.release(token)
            host.deviceListWatcher.flush()
            assertEquals(listOf("devices.watchList", "devices.unwatchList"), channel.deviceWatchCalls)
        } finally {
            host.stop()
        }
    }
}
