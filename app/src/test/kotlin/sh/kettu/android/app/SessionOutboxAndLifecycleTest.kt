package cn.sparkon.tutti.app

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.str
import sh.kettu.kit.model.ConfigOption
import sh.kettu.kit.model.ConfigValue
import sh.kettu.kit.model.DraftStore
import sh.kettu.kit.model.HostModelProvider
import sh.kettu.kit.model.ProviderEndpoints
import sh.kettu.kit.model.ProviderModel
import sh.kettu.kit.model.ProviderProtocol
import sh.kettu.kit.model.SessionProviderView
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionView
import sh.kettu.kit.model.UnsentMessage
import sh.kettu.kit.model.UserContent
import sh.kettu.kit.remote.KnownHost
import java.io.File

class SessionOutboxAndLifecycleTest {

    private lateinit var prevLocale: String

    @BeforeEach
    fun setUp() {
        prevLocale = KettuStrings.currentLocale
        KettuStrings.currentLocale = "en"
    }

    @AfterEach
    fun tearDown() {
        KettuStrings.currentLocale = prevLocale
    }

    private fun sampleHost(
        channel: FixtureChannel,
        drafts: DraftStore? = null,
        nowMs: () -> Long = { 1_000L },
    ): HostModel = HostModel(
        knownHost = KnownHost(
            name = "WorkPC",
            publicKey = ByteArray(32) { 11 },
        ),
        channel = channel,
        deviceCache = null,
        dispatcher = Dispatchers.Unconfined,
        drafts = drafts,
        nowMs = nowMs,
    )

    private fun unsentText(id: String, text: String, createdAt: Long, failure: String? = null): UnsentMessage =
        UnsentMessage(
            id = id,
            text = text,
            content = listOf(UserContent.Text(text)),
            createdAt = createdAt,
            failure = failure,
        )

    private fun modelConfigOption(value: String): ConfigOption = ConfigOption(
        id = "model",
        name = "Model",
        category = ConfigOption.Category.MODEL,
        type = "select",
        value = ConfigValue.Text(value),
        choices = listOf(
            ConfigOption.Choice("claude-sonnet-4-6", "Sonnet 4.6"),
            ConfigOption.Choice("claude-opus-4-6", "Opus 4.6"),
            ConfigOption.Choice("claude-haiku-4-5", "Haiku 4.5"),
        ),
    )

    private fun sessionSnapshotJson(
        sessionId: String,
        seq: Int,
        modelValue: String,
        provider: SessionProviderView? = null,
    ): JsonObject {
        val view = SessionView(
            id = sessionId,
            agentId = "claude-code",
            projectPath = "/work/demo",
            status = SessionStatus.READY,
            title = "Model Switch Session",
            config = listOf(modelConfigOption(modelValue)),
            provider = provider,
        )
        return buildJsonObject {
            put("session", KettuJson.encodeToJsonElement(view))
            put("entries", buildJsonArray {})
            put("seq", seq)
        }
    }

    @Test
    fun `flushOfflineOutbox keeps persisted drafts until each RPC succeeds and preserves remaining items on cancellation`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val firstGate = CompletableDeferred<Unit>()
        val secondGate = CompletableDeferred<Unit>()
        var secondCancelled = false
        val sentOrder = mutableListOf<String>()

        val channel = FixtureChannel()
            .handle("sessions.queue") { params ->
                val text = params["content"]?.toString().orEmpty()
                sentOrder.add(text)
                when (sentOrder.size) {
                    1 -> firstGate.await()
                    2 -> try {
                        secondGate.await()
                    } catch (e: CancellationException) {
                        secondCancelled = true
                        throw e
                    }
                }
                buildJsonObject { put("id", "q-${sentOrder.size}") }
            }

        val drafts = DraftStore(tempDir, delayMillis = 0L)
        val host = sampleHost(channel, drafts = drafts)
        val session = host.sessionModel("s-outbox")
        val m1 = unsentText("m1", "first", 100L)
        val m2 = unsentText("m2", "second", 200L)
        val m3 = unsentText("m3", "third", 300L)
        session.adoptPreSessionDraft(text = "", attachments = emptyList(), unsent = listOf(m1, m2, m3))
        drafts.flushNow()

        session.flushOfflineOutbox()

        // While m1 is in flight, all three messages stay persisted on disk and concurrent flush/edit/remove are ignored.
        drafts.flushNow()
        val persistedDuringFirst = DraftStore(tempDir, delayMillis = 0L).read(host.id, "s-outbox")
        assertEquals(listOf("m1", "m2", "m3"), persistedDuringFirst?.unsent?.map { it.id })
        assertEquals(1, sentOrder.size)

        session.flushOfflineOutbox()
        session.retryUnsent("m1")
        session.editUnsent("m1")
        session.removeUnsent("m1")
        assertEquals(1, sentOrder.size)
        assertEquals(listOf("m1", "m2", "m3"), session.state.value.unsent.map { it.id })

        // Completing m1 dequeues only m1 on disk and begins sending m2.
        firstGate.complete(Unit)
        drafts.flushNow()
        val persistedDuringSecond = DraftStore(tempDir, delayMillis = 0L).read(host.id, "s-outbox")
        assertEquals(listOf("m2", "m3"), persistedDuringSecond?.unsent?.map { it.id })
        assertEquals(2, sentOrder.size)

        // Stopping the host cancels the in-flight flush without deleting or corrupting m2/m3 on disk.
        host.stop()
        assertTrue(secondCancelled)
        assertFalse(session.isScopeActive)
        drafts.flushNow()

        val persistedAfterStop = DraftStore(tempDir, delayMillis = 0L).read(host.id, "s-outbox")
        assertEquals(listOf("m2", "m3"), persistedAfterStop?.unsent?.map { it.id })
        assertTrue(persistedAfterStop!!.unsent.all { it.failure == null })

        // Re-opening on a fresh HostModel restores the unsent messages for the user instead of losing them.
        val reloadedHost = sampleHost(FixtureChannel(), drafts = DraftStore(tempDir, delayMillis = 0L))
        try {
            val reloadedSession = reloadedHost.sessionModel("s-outbox")
            assertEquals(listOf("m2", "m3"), reloadedSession.state.value.unsent.map { it.id })
            assertTrue(reloadedSession.state.value.unsent.all { it.failure == "Not sent yet" })
        } finally {
            reloadedHost.stop()
        }
    }

    @Test
    fun `flushOfflineOutbox marks failed item while continuing batch and deduplicates against in-flight retryUnsent`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val retryGate = CompletableDeferred<Unit>()
        var attempts = 0
        val channel = FixtureChannel()
            .handle("sessions.queue") {
                attempts += 1
                when (attempts) {
                    1 -> throw HostRpcException("invalid", "Server rejected first")
                    2 -> buildJsonObject { put("id", "q-2") }
                    else -> {
                        retryGate.await()
                        buildJsonObject { put("id", "q-retry") }
                    }
                }
            }

        val drafts = DraftStore(tempDir, delayMillis = 0L)
        val host = sampleHost(channel, drafts = drafts)
        try {
            val session = host.sessionModel("s-retry")
            session.adoptPreSessionDraft(
                text = "",
                attachments = emptyList(),
                unsent = listOf(
                    unsentText("m1", "first", 100L),
                    unsentText("m2", "second", 200L),
                ),
            )

            session.flushOfflineOutbox()
            drafts.flushNow()
            assertEquals(2, attempts)
            val afterFlush = DraftStore(tempDir, delayMillis = 0L).read(host.id, "s-retry")
            assertEquals(1, afterFlush?.unsent?.size)
            assertEquals("m1", afterFlush?.unsent?.single()?.id)
            assertEquals("Server rejected first", afterFlush?.unsent?.single()?.failure)

            // Retrying m1 keeps it persisted while in flight and blocks duplicate sends from flushOfflineOutbox.
            session.retryUnsent("m1")
            assertEquals(3, attempts)
            drafts.flushNow()
            val duringRetry = DraftStore(tempDir, delayMillis = 0L).read(host.id, "s-retry")
            assertEquals(listOf("m1"), duringRetry?.unsent?.map { it.id })

            session.flushOfflineOutbox()
            session.retryUnsent("m1")
            assertEquals(3, attempts)

            retryGate.complete(Unit)
            drafts.flushNow()
            val afterRetry = DraftStore(tempDir, delayMillis = 0L).read(host.id, "s-retry")
            assertNull(afterRetry)
            assertTrue(session.state.value.unsent.isEmpty())
        } finally {
            host.stop()
        }
    }

    @Test
    fun `flushOfflineOutbox stops batch on offline RPC error to preserve message order`(
        @TempDir tempDir: File,
    ) = runBlocking {
        var queueCalls = 0
        val channel = FixtureChannel()
            .handle("sessions.queue") {
                queueCalls += 1
                throw HostRpcException("offline", "Computer is offline")
            }

        val drafts = DraftStore(tempDir, delayMillis = 0L)
        val host = sampleHost(channel, drafts = drafts)
        try {
            val session = host.sessionModel("s-offline")
            session.adoptPreSessionDraft(
                text = "",
                attachments = emptyList(),
                unsent = listOf(
                    unsentText("m1", "first", 100L),
                    unsentText("m2", "second", 200L),
                ),
            )

            session.flushOfflineOutbox()
            drafts.flushNow()
            assertEquals(1, queueCalls)
            val persisted = DraftStore(tempDir, delayMillis = 0L).read(host.id, "s-offline")
            assertEquals(listOf("m1", "m2"), persisted?.unsent?.map { it.id })
            assertTrue(persisted!!.unsent.all { it.failure == null })
        } finally {
            host.stop()
        }
    }

    @Test
    fun `session removal via event, delta sync, and delete cancels SessionModel scope and in-flight coroutines`() = runBlocking {
        val gateEvent = CompletableDeferred<Unit>()
        val gateDelta = CompletableDeferred<Unit>()
        val gateDelete = CompletableDeferred<Unit>()
        var cancelledEvent = false
        var cancelledDelta = false
        var cancelledDelete = false
        var deltaStage = 0

        val channel = FixtureChannel(features = setOf("session-list-delta"))
            .handle("sessions.prompt") { params ->
                when (params.str("sessionId")) {
                    "s-event" -> try {
                        gateEvent.await()
                    } catch (e: CancellationException) {
                        cancelledEvent = true
                        throw e
                    }
                    "s-delta" -> try {
                        gateDelta.await()
                    } catch (e: CancellationException) {
                        cancelledDelta = true
                        throw e
                    }
                    "s-delete" -> try {
                        gateDelete.await()
                    } catch (e: CancellationException) {
                        cancelledDelete = true
                        throw e
                    }
                }
                JsonNull
            }
            .handle("sessions.list") {
                deltaStage += 1
                if (deltaStage == 1) {
                    buildJsonObject {
                        put("full", true)
                        put("revision", 1)
                        put(
                            "sessions",
                            buildJsonArray {
                                add(
                                    buildJsonObject {
                                        put("id", "s-delta")
                                        put("agentId", "claude-code")
                                        put("projectPath", "/work/demo")
                                        put("title", "Delta Session")
                                        put("status", "ready")
                                        put("attention", "none")
                                        put("createdAt", 1_000.0)
                                        put("updatedAt", 1_000.0)
                                    },
                                )
                            },
                        )
                    }
                } else {
                    buildJsonObject {
                        put("full", false)
                        put("revision", 2)
                        put("changed", buildJsonArray {})
                        put("removed", buildJsonArray { add(KettuJson.encodeToJsonElement("s-delta")) })
                    }
                }
            }
            .handle("projects.list") { buildJsonArray {} }
            .handle("projects.noProject") { JsonNull }
            .handle("agents.list") { buildJsonArray {} }
            .handle("agents.options") { buildJsonArray {} }
            .handle("tasks.list") { buildJsonArray {} }
            .handle("bots.list") { buildJsonArray {} }
            .handle("providers.list") { buildJsonArray {} }
            .handle("agentProviders.listAll") { buildJsonObject {} }

        val host = sampleHost(channel)
        try {
            // 1. Live session.removed event disposes the session model.
            val eventModel = host.sessionModel("s-event")
            eventModel.sendCommand("/compact")
            assertTrue(eventModel.isScopeActive)
            channel.emitEvent(
                "session.removed",
                buildJsonObject {
                    put("sessionId", "s-event")
                    put("rev", 10)
                },
            )
            assertFalse(eventModel.isScopeActive)
            assertTrue(cancelledEvent)

            // 2. Delta sessions.list removal disposes the session model.
            host.refreshAll()
            val deltaModel = host.sessionModel("s-delta")
            deltaModel.sendCommand("/compact")
            assertTrue(deltaModel.isScopeActive)
            host.refreshAll()
            assertFalse(deltaModel.isScopeActive)
            assertTrue(cancelledDelta)

            // 3. Optimistic local deleteSessionNow disposes the session model.
            val deleteModel = host.sessionModel("s-delete")
            deleteModel.sendCommand("/compact")
            assertTrue(deleteModel.isScopeActive)
            host.deleteSessionNow("s-delete")
            assertFalse(deleteModel.isScopeActive)
            assertTrue(cancelledDelete)
        } finally {
            host.stop()
        }
    }

    @Test
    fun `selectProvider back to official clears pendingConfigPicks on success so remote model updates apply`() = runBlocking {
        val customProvider = HostModelProvider(
            id = "prov-1",
            name = "Custom Proxy",
            endpoints = ProviderEndpoints(anthropic = "https://proxy.example.com"),
            models = listOf(ProviderModel(id = "custom-sonnet", name = "Custom Sonnet", enabled = true)),
        )
        var currentProvider: SessionProviderView? = SessionProviderView(
            providerId = customProvider.id,
            model = "custom-sonnet",
            protocol = ProviderProtocol.ANTHROPIC,
        )
        var currentModel = "claude-sonnet-4-6"
        var currentSeq = 1
        val setProviderGate = CompletableDeferred<Unit>()

        val channel = FixtureChannel()
            .handle("sessions.watch") { JsonNull }
            .handle("sessions.open") { sessionSnapshotJson("s-prov", currentSeq, currentModel, currentProvider) }
            .handle("sessions.snapshot") { sessionSnapshotJson("s-prov", currentSeq, currentModel, currentProvider) }
            .handle("sessions.setProvider") {
                setProviderGate.await()
                currentProvider = null
                currentSeq += 1
                buildJsonObject { put("applied", "in_place") }
            }
            .handle("sessions.setConfigOption") { params ->
                currentModel = params.str("value") ?: currentModel
                currentSeq += 1
                JsonNull
            }
            .handle("sessions.context") { JsonNull }
            .handle("workflows.suggestions") { buildJsonArray {} }
            .handle("browser.tabs") { buildJsonArray {} }

        val host = sampleHost(channel)
        try {
            val session = host.sessionModel("s-prov")
            session.open()

            // Switching back to official sets optimistic model pick while RPC is in flight.
            session.selectProvider(
                ModelPickerProviderSelection(
                    provider = null,
                    protocol = null,
                    modelId = "claude-opus-4-6",
                    modelName = "Opus 4.6",
                ),
            )
            assertTrue(session.state.value.hasOptimisticProvider)
            assertEquals(
                ConfigValue.Text("claude-opus-4-6"),
                session.state.value.pendingConfigPicks["model"],
            )

            // Once setSessionProvider, setConfigOption, and snapshot finish, optimistic state and pendingConfigPicks are cleared.
            setProviderGate.complete(Unit)
            assertFalse(session.state.value.hasOptimisticProvider)
            assertNull(session.state.value.optimisticProvider)
            assertTrue(session.state.value.pendingConfigPicks.isEmpty())
            assertEquals(
                ConfigValue.Text("claude-opus-4-6"),
                session.state.value.configOptions.first { it.id == "model" }.value,
            )
            assertNull(host.state.value.actionError)

            // Subsequent remote model updates are reflected immediately instead of being shadowed by stale pendingConfigPicks.
            currentSeq += 1
            channel.emitEvent(
                "session.patches",
                buildJsonObject {
                    put(
                        "batch",
                        buildJsonObject {
                            put("sessionId", "s-prov")
                            put("first", currentSeq)
                            put("seq", currentSeq)
                            put(
                                "patches",
                                buildJsonArray {
                                    add(
                                        buildJsonObject {
                                            put("op", "session.update")
                                            put(
                                                "changes",
                                                buildJsonObject {
                                                    put(
                                                        "config",
                                                        KettuJson.encodeToJsonElement(
                                                            listOf(modelConfigOption("claude-haiku-4-5")),
                                                        ),
                                                    )
                                                },
                                            )
                                        },
                                    )
                                },
                            )
                        },
                    )
                },
            )
            assertEquals(
                ConfigValue.Text("claude-haiku-4-5"),
                session.state.value.configOptions.first { it.id == "model" }.value,
            )
        } finally {
            host.stop()
        }
    }

    @Test
    fun `selectProvider surfaces setConfigOption failure and clears stale optimistic model pick`() = runBlocking {
        var currentProvider: SessionProviderView? = SessionProviderView(
            providerId = "prov-1",
            model = "custom-sonnet",
            protocol = ProviderProtocol.ANTHROPIC,
        )
        var currentSeq = 1

        val channel = FixtureChannel()
            .handle("sessions.watch") { JsonNull }
            .handle("sessions.open") { sessionSnapshotJson("s-prov-err", currentSeq, "claude-sonnet-4-6", currentProvider) }
            .handle("sessions.snapshot") { sessionSnapshotJson("s-prov-err", currentSeq, "claude-sonnet-4-6", currentProvider) }
            .handle("sessions.setProvider") {
                currentProvider = null
                currentSeq += 1
                buildJsonObject { put("applied", "in_place") }
            }
            .handle("sessions.setConfigOption") {
                throw HostRpcException("busy", "Model switch blocked by active turn")
            }
            .handle("sessions.context") { JsonNull }
            .handle("workflows.suggestions") { buildJsonArray {} }
            .handle("browser.tabs") { buildJsonArray {} }

        val host = sampleHost(channel)
        try {
            val session = host.sessionModel("s-prov-err")
            session.open()

            session.selectProvider(
                ModelPickerProviderSelection(
                    provider = null,
                    protocol = null,
                    modelId = "claude-opus-4-6",
                    modelName = "Opus 4.6",
                ),
            )

            assertFalse(session.state.value.hasOptimisticProvider)
            assertTrue(session.state.value.pendingConfigPicks.isEmpty())
            assertEquals(
                ConfigValue.Text("claude-sonnet-4-6"),
                session.state.value.configOptions.first { it.id == "model" }.value,
            )
            assertEquals("Model switch blocked by active turn", host.state.value.actionError)
        } finally {
            host.stop()
        }
    }

    @Test
    fun `selectProvider switching to custom provider clears superseded official model pick`() = runBlocking {
        val customProvider = HostModelProvider(
            id = "prov-2",
            name = "Second Proxy",
            endpoints = ProviderEndpoints(anthropic = "https://proxy2.example.com"),
            models = listOf(ProviderModel(id = "proxy-model", name = "Proxy Model", enabled = true)),
        )
        var currentProvider: SessionProviderView? = SessionProviderView(
            providerId = "prov-1",
            model = "custom-sonnet",
            protocol = ProviderProtocol.ANTHROPIC,
        )
        var currentSeq = 1
        val firstSwitchGate = CompletableDeferred<Unit>()
        var setProviderCalls = 0

        val channel = FixtureChannel()
            .handle("sessions.watch") { JsonNull }
            .handle("sessions.open") { sessionSnapshotJson("s-prov-race", currentSeq, "claude-sonnet-4-6", currentProvider) }
            .handle("sessions.snapshot") { sessionSnapshotJson("s-prov-race", currentSeq, "claude-sonnet-4-6", currentProvider) }
            .handle("sessions.setProvider") {
                setProviderCalls += 1
                if (setProviderCalls == 1) {
                    firstSwitchGate.await()
                } else {
                    currentProvider = SessionProviderView(
                        providerId = customProvider.id,
                        model = "proxy-model",
                        protocol = ProviderProtocol.ANTHROPIC,
                    )
                    currentSeq += 1
                }
                buildJsonObject { put("applied", "in_place") }
            }
            .handle("sessions.setConfigOption") { JsonNull }
            .handle("sessions.context") { JsonNull }
            .handle("workflows.suggestions") { buildJsonArray {} }
            .handle("browser.tabs") { buildJsonArray {} }

        val host = sampleHost(channel)
        try {
            val session = host.sessionModel("s-prov-race")
            session.open()

            // First pick: official model (suspends in flight with pendingConfigPicks["model"] set).
            session.selectProvider(
                ModelPickerProviderSelection(
                    provider = null,
                    protocol = null,
                    modelId = "claude-opus-4-6",
                    modelName = "Opus 4.6",
                ),
            )
            assertNotNull(session.state.value.pendingConfigPicks["model"])

            // Second pick before first finishes: custom provider supersedes the official model pick.
            session.selectProvider(
                ModelPickerProviderSelection(
                    provider = customProvider,
                    protocol = ProviderProtocol.ANTHROPIC,
                    modelId = "proxy-model",
                    modelName = "Proxy Model",
                ),
            )
            assertTrue(session.state.value.pendingConfigPicks.isEmpty())

            firstSwitchGate.complete(Unit)
            assertTrue(session.state.value.pendingConfigPicks.isEmpty())
            assertFalse(session.state.value.hasOptimisticProvider)
        } finally {
            host.stop()
        }
    }
}
