package cn.sparkon.tutti.ui.newsession

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.HostModel
import sh.kettu.kit.core.HostChannel
import sh.kettu.kit.core.HostEvent
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.model.AgentOptions
import sh.kettu.kit.model.ConfigOption
import sh.kettu.kit.model.ConfigValue
import sh.kettu.kit.model.PreparedInfo
import sh.kettu.kit.model.ProviderProtocol
import sh.kettu.kit.model.SessionProviderArg
import sh.kettu.kit.model.SessionProviderView
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.remote.KnownHost

class NewSessionPreparedSessionControllerTest {

    private data class SetOptionCall(
        val sessionId: String,
        val optionId: String,
        val value: String,
    )

    private data class PrepareCall(
        val agentId: String,
        val projectPath: String?,
        val options: Map<String, String>,
        val providerId: String?,
    )

    private fun modelOption(current: String): ConfigOption = ConfigOption(
        id = "model",
        name = "Model",
        category = ConfigOption.Category.MODEL,
        type = "select",
        value = ConfigValue.Text(current),
        choices = listOf(
            ConfigOption.Choice(value = "sonnet", name = "Claude Sonnet"),
            ConfigOption.Choice(value = "opus", name = "Claude Opus"),
            ConfigOption.Choice(value = "haiku", name = "Claude Haiku"),
        ),
    )

    private fun preparedSummary(
        id: String,
        modelValue: String,
        openedAt: Double = 1_000.0,
    ): SessionSummary = SessionSummary(
        id = id,
        agentId = "claude-code",
        projectPath = "/work/repo",
        title = "",
        status = SessionStatus.READY,
        prepared = PreparedInfo(
            config = listOf(modelOption(modelValue)),
            openedAt = openedAt,
        ),
    )

    private fun testKnownHost(): KnownHost = KnownHost(
        name = "Studio",
        publicKey = ByteArray(32) { 0x42 },
    )

    private inner class FakePreparedChannel(
        private val onPrepare: (PrepareCall, Int) -> SessionSummary,
        private val onSetConfigOption: (SetOptionCall) -> Unit = {},
        private val onSetProvider: (sessionId: String, providerId: String?) -> Unit = { _, _ -> },
    ) : HostChannel {
        private val _events = MutableSharedFlow<HostEvent>(replay = 0, extraBufferCapacity = 32)
        override val events: Flow<HostEvent> = _events

        val prepareCalls = mutableListOf<PrepareCall>()
        val setOptionCalls = mutableListOf<SetOptionCall>()
        val setProviderCalls = mutableListOf<Pair<String, String?>>()
        val discardCalls = mutableListOf<String>()

        suspend fun emitSessionRemoved(sessionId: String) {
            _events.emit(
                HostEvent(
                    name = "session.removed",
                    payload = jsonObj("type" to "session.removed", "sessionId" to sessionId),
                ),
            )
        }

        suspend fun emitPreparedSummary(summary: SessionSummary) {
            _events.emit(
                HostEvent(
                    name = "session.summary",
                    payload = JsonObject(
                        mapOf(
                            "type" to kotlinx.serialization.json.JsonPrimitive("session.summary"),
                            "summary" to KettuJson.encodeToJsonElement(summary),
                        ),
                    ),
                ),
            )
        }

        override suspend fun request(method: String, params: JsonObject): JsonElement? = when (method) {
            "sessions.prepare" -> {
                val opts = params["options"]?.jsonObject?.mapValues { (_, v) ->
                    v.jsonPrimitive.content
                }.orEmpty()
                val provId = params["provider"]?.jsonObject?.get("providerId")?.jsonPrimitive?.content
                val call = PrepareCall(
                    agentId = params["agentId"]?.jsonPrimitive?.content.orEmpty(),
                    projectPath = params["projectPath"]?.let { el ->
                        if (el is JsonNull) null else el.jsonPrimitive.content
                    },
                    options = opts,
                    providerId = provId,
                )
                prepareCalls += call
                val summary = onPrepare(call, prepareCalls.size)
                KettuJson.encodeToJsonElement(summary)
            }
            "sessions.setConfigOption" -> {
                val call = SetOptionCall(
                    sessionId = params["sessionId"]?.jsonPrimitive?.content.orEmpty(),
                    optionId = params["optionId"]?.jsonPrimitive?.content.orEmpty(),
                    value = params["value"]?.jsonPrimitive?.content.orEmpty(),
                )
                setOptionCalls += call
                onSetConfigOption(call)
                JsonNull
            }
            "sessions.setProvider" -> {
                val sid = params["sessionId"]?.jsonPrimitive?.content.orEmpty()
                val provId = params["provider"]?.let { el ->
                    if (el is JsonNull) null else el.jsonObject["providerId"]?.jsonPrimitive?.content
                }
                setProviderCalls += (sid to provId)
                onSetProvider(sid, provId)
                JsonNull
            }
            "sessions.discard" -> {
                discardCalls += params["sessionId"]?.jsonPrimitive?.content.orEmpty()
                JsonNull
            }
            "agents.options" -> KettuJson.encodeToJsonElement(
                listOf(
                    AgentOptions(
                        agentId = "claude-code",
                        config = listOf(modelOption("sonnet")),
                    ),
                ),
            )
            else -> null
        }
    }

    private fun currentModelValue(
        host: HostModel,
        controller: NewSessionPreparedSessionController,
        key: String,
    ): String? {
        val opts = resolveNewSessionOptions(
            prepared = host.state.value.prepared,
            preparedForKey = controller.state.value.preparedForKey,
            expectedKey = key,
            agentId = "claude-code",
            agentOptions = listOf(AgentOptions(agentId = "claude-code", config = listOf(modelOption("sonnet")))),
            picks = controller.state.value.optionPicks,
        )
        return (opts.firstOrNull { it.id == "model" }?.value as? ConfigValue.Text)?.value
    }

    @Test
    fun `setConfigOption not_found invalidates stale prepared session, re-prepares, and preserves pick`() = runBlocking {
        val droppedIds = mutableSetOf("prep-1")
        lateinit var channel: FakePreparedChannel
        channel = FakePreparedChannel(
            onPrepare = { call, attempt ->
                val id = "prep-$attempt"
                // Simulate host honoring options passed to sessions.prepare on recovery.
                val model = call.options["model"] ?: "sonnet"
                preparedSummary(id = id, modelValue = model, openedAt = attempt * 1_000.0)
            },
            onSetConfigOption = { call ->
                if (call.sessionId in droppedIds) {
                    throw HostRpcException("not_found", "Session not found")
                }
            },
        )
        val host = HostModel(
            knownHost = testKnownHost(),
            channel = channel,
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
        )
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
        val controller = NewSessionPreparedSessionController(scope)
        try {
            val key = newSessionStartKey(host.id, "claude-code", "/work/repo")!!
            controller.syncTarget(
                host = host,
                agentId = "claude-code",
                projectPath = "/work/repo",
                isOnline = true,
                connectionEpoch = 1L,
            )
            assertEquals("prep-1", controller.state.value.preparedSessionId)
            assertEquals("sonnet", currentModelValue(host, controller, key))

            // User taps Claude Opus while prep-1 has already been dropped on the host.
            controller.pickOption(host, "claude-code", "model", ConfigValue.Text("opus"))
            controller.awaitSettled()

            // Controller invalidated prep-1, re-prepared prep-2 with model=opus, and never reverted.
            assertEquals(2, channel.prepareCalls.size)
            assertEquals("opus", channel.prepareCalls[1].options["model"])
            assertEquals("prep-2", controller.state.value.preparedSessionId)
            assertEquals(key, controller.state.value.preparedForKey)
            assertEquals("prep-2", host.state.value.prepared?.id)
            assertNull(controller.state.value.error)
            assertEquals("opus", currentModelValue(host, controller, key))

            // Next tap targets the fresh prep-2 session instead of looping on prep-1.
            controller.pickOption(host, "claude-code", "model", ConfigValue.Text("haiku"))
            controller.awaitSettled()
            assertEquals(2, channel.setOptionCalls.size)
            assertEquals(SetOptionCall("prep-1", "model", "opus"), channel.setOptionCalls[0])
            assertEquals(SetOptionCall("prep-2", "model", "haiku"), channel.setOptionCalls[1])
            assertEquals("haiku", currentModelValue(host, controller, key))
        } finally {
            controller.dispose()
            scope.cancel()
            host.stop()
        }
    }

    @Test
    fun `SessionRemoved for active prepared session invalidates, preserves committed pick, and re-prepares`() = runBlocking {
        val channel = FakePreparedChannel(
            onPrepare = { call, attempt ->
                val model = call.options["model"] ?: "sonnet"
                preparedSummary(id = "prep-$attempt", modelValue = model, openedAt = attempt * 1_000.0)
            },
        )
        val host = HostModel(
            knownHost = testKnownHost(),
            channel = channel,
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
        )
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
        val controller = NewSessionPreparedSessionController(scope)
        try {
            val key = newSessionStartKey(host.id, "claude-code", "/work/repo")!!
            controller.syncTarget(
                host = host,
                agentId = "claude-code",
                projectPath = "/work/repo",
                isOnline = true,
                connectionEpoch = 1L,
            )
            assertEquals("prep-1", controller.state.value.preparedSessionId)

            // User picks opus on prep-1 and host confirms it in prepared summary (clearing optionPicks).
            controller.pickOption(host, "claude-code", "model", ConfigValue.Text("opus"))
            channel.emitPreparedSummary(preparedSummary("prep-1", modelValue = "opus", openedAt = 1_500.0))
            controller.awaitSettled()
            assertEquals("opus", currentModelValue(host, controller, key))

            // Host drops prep-1 asynchronously via SessionRemoved.
            channel.emitSessionRemoved("prep-1")
            controller.awaitSettled()

            // Controller detected SessionRemoved, re-prepared prep-2 with opus preserved, and did not revert.
            assertEquals(2, channel.prepareCalls.size)
            assertEquals("opus", channel.prepareCalls[1].options["model"])
            assertEquals("prep-2", controller.state.value.preparedSessionId)
            assertEquals("prep-2", host.state.value.prepared?.id)
            assertEquals("opus", currentModelValue(host, controller, key))
            assertNull(controller.state.value.error)
        } finally {
            controller.dispose()
            scope.cancel()
            host.stop()
        }
    }

    @Test
    fun `repeated not_found errors stop at bounded retry cap, keep user pick, and surface error`() = runBlocking {
        val channel = FakePreparedChannel(
            onPrepare = { _, attempt ->
                // Return sonnet so controller must call setConfigOption to apply opus, triggering not_found again.
                preparedSummary(id = "prep-$attempt", modelValue = "sonnet", openedAt = attempt * 1_000.0)
            },
            onSetConfigOption = {
                throw HostRpcException("not_found", "Prepared session expired")
            },
        )
        val host = HostModel(
            knownHost = testKnownHost(),
            channel = channel,
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
        )
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
        val controller = NewSessionPreparedSessionController(scope, maxReprepareAttempts = 2)
        try {
            val key = newSessionStartKey(host.id, "claude-code", "/work/repo")!!
            controller.syncTarget(
                host = host,
                agentId = "claude-code",
                projectPath = "/work/repo",
                isOnline = true,
                connectionEpoch = 1L,
            )
            assertEquals("prep-1", controller.state.value.preparedSessionId)

            controller.pickOption(host, "claude-code", "model", ConfigValue.Text("opus"))
            controller.awaitSettled()

            // Initial prepare + 2 bounded recovery attempts = 3 total prepare calls (no infinite loop).
            assertEquals(3, channel.prepareCalls.size)
            assertEquals(3, channel.setOptionCalls.size)
            assertNull(controller.state.value.preparedSessionId)
            assertNull(controller.state.value.preparedForKey)
            assertFalse(controller.state.value.preparing)
            assertEquals("Prepared session expired", controller.state.value.error)
            // User pick is preserved in fallback startConfig instead of silently reverting.
            assertEquals(ConfigValue.Text("opus"), controller.state.value.optionPicks["model"])
            assertEquals("opus", currentModelValue(host, controller, key))
        } finally {
            controller.dispose()
            scope.cancel()
            host.stop()
        }
    }

    @Test
    fun `re-prepare failure surfaces error and preserves user pick`() = runBlocking {
        val channel = FakePreparedChannel(
            onPrepare = { _, attempt ->
                if (attempt == 1) {
                    preparedSummary(id = "prep-1", modelValue = "sonnet", openedAt = 1_000.0)
                } else {
                    throw HostRpcException("internal", "Host busy")
                }
            },
            onSetConfigOption = {
                throw HostRpcException("not_found", "Session not found")
            },
        )
        val host = HostModel(
            knownHost = testKnownHost(),
            channel = channel,
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
        )
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
        val controller = NewSessionPreparedSessionController(scope)
        try {
            val key = newSessionStartKey(host.id, "claude-code", "/work/repo")!!
            controller.syncTarget(
                host = host,
                agentId = "claude-code",
                projectPath = "/work/repo",
                isOnline = true,
                connectionEpoch = 1L,
            )
            controller.pickOption(host, "claude-code", "model", ConfigValue.Text("opus"))
            controller.awaitSettled()

            assertEquals(2, channel.prepareCalls.size)
            assertNull(controller.state.value.preparedSessionId)
            assertFalse(controller.state.value.preparing)
            assertEquals("Host busy", controller.state.value.error)
            assertEquals(ConfigValue.Text("opus"), controller.state.value.optionPicks["model"])
            assertEquals("opus", currentModelValue(host, controller, key))
        } finally {
            controller.dispose()
            scope.cancel()
            host.stop()
        }
    }

    @Test
    fun `setProvider not_found invalidates stale prepared session and re-prepares with selected provider`() = runBlocking {
        val channel = FakePreparedChannel(
            onPrepare = { _, attempt ->
                preparedSummary(id = "prep-$attempt", modelValue = "sonnet", openedAt = attempt * 1_000.0)
            },
            onSetProvider = { sessionId, _ ->
                if (sessionId == "prep-1") {
                    throw HostRpcException("not_found", "Session not found")
                }
            },
        )
        val host = HostModel(
            knownHost = testKnownHost(),
            channel = channel,
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
        )
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
        val controller = NewSessionPreparedSessionController(scope)
        try {
            controller.syncTarget(
                host = host,
                agentId = "claude-code",
                projectPath = "/work/repo",
                isOnline = true,
                connectionEpoch = 1L,
            )
            val provider = SessionProviderArg.Provider(
                SessionProviderView(
                    providerId = "prov-custom",
                    model = "claude-opus-4",
                    protocol = ProviderProtocol.ANTHROPIC,
                ),
            )
            controller.setProvider(host, provider)
            controller.awaitSettled()

            assertEquals(2, channel.prepareCalls.size)
            assertEquals("prov-custom", channel.prepareCalls[1].providerId)
            assertEquals("prep-2", controller.state.value.preparedSessionId)
            assertTrue(channel.setProviderCalls.single().first == "prep-1")
            assertNotNull(host.state.value.prepared)
            assertNull(controller.state.value.error)
        } finally {
            controller.dispose()
            scope.cancel()
            host.stop()
        }
    }
}
