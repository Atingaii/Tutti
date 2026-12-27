package cn.sparkon.tutti.app

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.jsonObject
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
import sh.kettu.kit.core.obj
import sh.kettu.kit.core.str
import sh.kettu.kit.model.AgentDefaultProviderChoice
import sh.kettu.kit.model.AgentOptions
import sh.kettu.kit.model.AgentProviderBinding
import sh.kettu.kit.model.AgentProvidersConfig
import sh.kettu.kit.model.ConfigOption
import sh.kettu.kit.model.ConfigValue
import sh.kettu.kit.model.DraftStore
import sh.kettu.kit.model.HostModelProvider
import sh.kettu.kit.model.ProviderEndpoints
import sh.kettu.kit.model.ProviderModel
import sh.kettu.kit.model.ProviderProtocol
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionProviderArg
import sh.kettu.kit.model.SessionProviderView
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionView
import sh.kettu.kit.model.UnsentMessage
import sh.kettu.kit.model.UserContent
import sh.kettu.kit.remote.KnownHost
import java.io.File

class SessionEditUnsentSwitchProviderTest {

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

    private fun openRouterProvider(): HostModelProvider = HostModelProvider(
        id = "prov-openrouter",
        name = "OpenRouter",
        endpoints = ProviderEndpoints(
            anthropic = "https://openrouter.ai/api/anthropic",
            chat = "https://openrouter.ai/api/v1",
        ),
        models = listOf(
            ProviderModel(id = "anthropic/claude-sonnet-4-6", name = "Claude Sonnet 4.6", enabled = true),
            ProviderModel(id = "openai/gpt-5.4", name = "GPT-5.4", enabled = true),
        ),
    )

    private fun deepSeekProvider(): HostModelProvider = HostModelProvider(
        id = "prov-deepseek",
        name = "DeepSeek",
        endpoints = ProviderEndpoints(
            anthropic = "https://api.deepseek.com/anthropic",
        ),
        models = listOf(
            ProviderModel(id = "deepseek-chat", name = "DeepSeek V3", enabled = true),
        ),
    )

    private fun claudeOptions(): AgentOptions = AgentOptions(
        agentId = "claude-code",
        config = listOf(
            ConfigOption(
                id = "model",
                name = "Model",
                category = ConfigOption.Category.MODEL,
                type = "select",
                value = ConfigValue.Text("claude-sonnet-4-6"),
                choices = listOf(
                    ConfigOption.Choice("claude-sonnet-4-6", "Sonnet 4.6"),
                    ConfigOption.Choice("claude-opus-4-6", "Opus 4.6"),
                ),
            ),
            ConfigOption(
                id = "effort",
                name = "Effort",
                category = ConfigOption.Category.THOUGHT_LEVEL,
                type = "select",
                value = ConfigValue.Text("medium"),
                choices = listOf(
                    ConfigOption.Choice("medium", "Medium"),
                    ConfigOption.Choice("high", "High"),
                ),
            ),
        ),
    )

    private fun geminiOptions(): AgentOptions = AgentOptions(
        agentId = "gemini",
        config = listOf(
            ConfigOption(
                id = "model",
                name = "Model",
                category = ConfigOption.Category.MODEL,
                type = "select",
                value = ConfigValue.Text("gemini-2.5-pro"),
                choices = listOf(
                    ConfigOption.Choice("gemini-2.5-pro", "Gemini 2.5 Pro"),
                ),
            ),
        ),
    )

    private fun sampleHost(
        channel: FixtureChannel,
        drafts: DraftStore,
    ): HostModel = HostModel(
        knownHost = KnownHost(
            name = "WorkMac",
            publicKey = ByteArray(32) { 33 },
        ),
        channel = channel,
        deviceCache = null,
        dispatcher = Dispatchers.Unconfined,
        drafts = drafts,
    )

    private fun sessionSnapshotJson(
        sessionId: String,
        agentId: String,
        provider: SessionProviderView? = null,
        withUserTurn: Boolean = false,
    ): JsonObject {
        val view = SessionView(
            id = sessionId,
            agentId = agentId,
            projectPath = "/work/kettu",
            status = SessionStatus.READY,
            title = "Edit Unsent Switch Provider",
            provider = provider,
            config = claudeOptions().config,
            origin = SessionOrigin.USER,
        )
        val entries: JsonArray = if (withUserTurn) {
            buildJsonArray {
                add(
                    buildJsonObject {
                        put("kind", "user")
                        put("id", "u-1")
                        put("at", 1_000.0)
                        put(
                            "content",
                            buildJsonArray {
                                add(buildJsonObject { put("type", "text"); put("text", "Earlier turn") })
                            },
                        )
                    },
                )
            }
        } else {
            buildJsonArray {}
        }
        return buildJsonObject {
            put("session", KettuJson.encodeToJsonElement(view))
            put("entries", entries)
            put("seq", 1)
        }
    }

    private fun baseChannel(
        sessionId: String,
        agentId: String,
        provider: SessionProviderView? = null,
        withUserTurn: Boolean = false,
        providers: List<HostModelProvider> = listOf(openRouterProvider(), deepSeekProvider()),
        agentProviders: Map<String, AgentProvidersConfig> = emptyMap(),
        onSwitchAgent: (JsonObject) -> Unit = {},
    ): FixtureChannel = FixtureChannel()
        .handle("providers.list") { KettuJson.encodeToJsonElement(providers) }
        .handle("agentProviders.listAll") { KettuJson.encodeToJsonElement(agentProviders) }
        .handle("agents.options") { KettuJson.encodeToJsonElement(listOf(claudeOptions(), geminiOptions())) }
        .handle("sessions.open") {
            sessionSnapshotJson(
                sessionId = sessionId,
                agentId = agentId,
                provider = provider,
                withUserTurn = withUserTurn,
            )
        }
        .handle("sessions.snapshot") {
            sessionSnapshotJson(
                sessionId = sessionId,
                agentId = agentId,
                provider = provider,
                withUserTurn = withUserTurn,
            )
        }
        .handle("sessions.watch") { JsonNull }
        .respondOk("sessions.unwatch")
        .respondOk("sessions.attachEarly")
        .respondOk("agentProviders.setDefault")
        .respondJson("sessions.setProvider", """{"applied":"in_place"}""")
        .handle("sessions.switchAgent") { params ->
            onSwitchAgent(params)
            JsonNull
        }
        .handle("sessions.context") { JsonNull }
        .handle("workflows.suggestions") { buildJsonArray {} }
        .handle("browser.tabs") { buildJsonArray {} }

    @Test
    fun `editUnsent restores custom switch provider, persists across cold start, and resends intact`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val openRouter = openRouterProvider()
        val deepSeek = deepSeekProvider()
        val expectedProvider = SessionProviderView(
            providerId = openRouter.id,
            model = "anthropic/claude-sonnet-4-6",
            protocol = ProviderProtocol.ANTHROPIC,
        )
        val agentProviders = mapOf(
            "claude-code" to AgentProvidersConfig(
                bindings = listOf(
                    AgentProviderBinding(providerId = deepSeek.id, mainModel = "deepseek-chat"),
                    AgentProviderBinding(providerId = openRouter.id, mainModel = "anthropic/claude-sonnet-4-6"),
                ),
                defaultSelection = AgentDefaultProviderChoice.provider(deepSeek.id, "deepseek-chat"),
            ),
        )

        val drafts = DraftStore(folder = tempDir, delayMillis = 0L)
        var switchAttempts = 0
        val host = sampleHost(
            channel = baseChannel(
                sessionId = "sess-edit-custom",
                agentId = "codex",
                agentProviders = agentProviders,
                onSwitchAgent = {
                    switchAttempts += 1
                    throw HostRpcException("internal", "Temporary host error")
                },
            ),
            drafts = drafts,
        )
        try {
            host.refreshProviders()
            host.refreshAgentProviders()
            host.refreshAgentOptions()

            val session = host.sessionModel("sess-edit-custom")
            session.open()
            session.updateDraft("Original switch prompt")
            session.stageAgentSwitch("claude-code")
            session.setPendingSwitchOption("effort", ConfigValue.Text("high"))
            session.setSummarizeBeforeSwitch(false)
            session.selectProvider(
                ModelPickerProviderSelection(
                    provider = openRouter,
                    protocol = ProviderProtocol.ANTHROPIC,
                    modelId = "anthropic/claude-sonnet-4-6",
                    modelName = "Claude Sonnet 4.6",
                ),
            )

            // First send fails and lands in unsent with the selected custom provider preserved.
            session.send()
            assertEquals(1, switchAttempts)
            val failed = session.state.value.unsent.single()
            assertEquals("claude-code", failed.switchAgentId)
            assertEquals(expectedProvider, failed.switchProvider)
            assertFalse(failed.switchProviderOfficial)
            assertNull(session.state.value.pendingSwitchAgentId)
            assertNull(session.state.value.pendingSwitchProvider)

            // Edit puts the failed message and its selected custom provider back into composer and draft.
            session.editUnsent(failed.id)
            val edited = session.state.value
            assertTrue(edited.unsent.isEmpty())
            assertEquals("Original switch prompt", edited.draft)
            assertEquals("claude-code", edited.pendingSwitchAgentId)
            assertEquals(ConfigValue.Text("high"), edited.pendingSwitchOptions["effort"])
            assertEquals(SessionProviderArg.Provider(expectedProvider), edited.pendingSwitchProvider)
            assertEquals(expectedProvider, edited.effectiveProvider)
            assertFalse(edited.summarizeBeforeSwitch)

            drafts.flushNow()
            val persisted = DraftStore(folder = tempDir, delayMillis = 0L).read(host.id, "sess-edit-custom")
            assertNotNull(persisted)
            assertTrue(persisted!!.unsent.isEmpty())
            assertEquals("claude-code", persisted.switchAgentId)
            assertEquals(expectedProvider, persisted.switchProvider)
            assertFalse(persisted.switchProviderOfficial)
            assertEquals(SessionProviderArg.Provider(expectedProvider), persisted.resolveSwitchProviderArg())
        } finally {
            host.stop()
            drafts.flushNow()
        }

        // Cold-start after editing still retains the restored provider and sends it intact on resend.
        var resentParams: JsonObject? = null
        val coldDrafts = DraftStore(folder = tempDir, delayMillis = 0L)
        val coldHost = sampleHost(
            channel = baseChannel(
                sessionId = "sess-edit-custom",
                agentId = "codex",
                agentProviders = agentProviders,
                onSwitchAgent = { resentParams = it },
            ),
            drafts = coldDrafts,
        )
        try {
            val restored = coldHost.sessionModel("sess-edit-custom")
            assertEquals("claude-code", restored.state.value.pendingSwitchAgentId)
            assertEquals(SessionProviderArg.Provider(expectedProvider), restored.state.value.pendingSwitchProvider)
            assertEquals(expectedProvider, restored.state.value.effectiveProvider)

            restored.updateDraft("Edited switch prompt")
            restored.send()
            assertNotNull(resentParams)
            val params = resentParams!!
            assertEquals("claude-code", params.str("agentId"))
            assertEquals("high", params.obj("options")?.str("effort"))
            assertNull(params["summarize"])
            val providerObj = params["provider"]?.jsonObject
            assertNotNull(providerObj)
            assertEquals(openRouter.id, providerObj!!.str("providerId"))
            assertEquals("anthropic/claude-sonnet-4-6", providerObj.str("model"))
            assertEquals("anthropic", providerObj.str("protocol"))
        } finally {
            coldHost.stop()
            coldDrafts.flushNow()
        }
    }

    @Test
    fun `editUnsent restores explicit Official switch provider and emits JSON null provider on resend`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val deepSeek = deepSeekProvider()
        val agentProviders = mapOf(
            "claude-code" to AgentProvidersConfig(
                bindings = listOf(AgentProviderBinding(providerId = deepSeek.id, mainModel = "deepseek-chat")),
                defaultSelection = AgentDefaultProviderChoice.provider(deepSeek.id, "deepseek-chat"),
            ),
        )

        var failNext = true
        var resentParams: JsonObject? = null
        val drafts = DraftStore(folder = tempDir, delayMillis = 0L)
        val host = sampleHost(
            channel = baseChannel(
                sessionId = "sess-edit-official",
                agentId = "codex",
                agentProviders = agentProviders,
                onSwitchAgent = { params ->
                    if (failNext) {
                        failNext = false
                        throw HostRpcException("internal", "Host rejected first send")
                    }
                    resentParams = params
                },
            ),
            drafts = drafts,
        )
        try {
            host.refreshProviders()
            host.refreshAgentProviders()
            host.refreshAgentOptions()

            val session = host.sessionModel("sess-edit-official")
            session.open()
            session.updateDraft("Switch using official account")
            session.stageAgentSwitch("claude-code")
            session.selectProvider(
                ModelPickerProviderSelection(
                    provider = null,
                    protocol = null,
                    modelId = "claude-opus-4-6",
                    modelName = "Opus 4.6",
                ),
            )
            assertEquals(SessionProviderArg.Official, session.state.value.pendingSwitchProvider)

            session.send()
            val failed = session.state.value.unsent.single()
            assertNull(failed.switchProvider)
            assertTrue(failed.switchProviderOfficial)

            session.editUnsent(failed.id)
            assertEquals("claude-code", session.state.value.pendingSwitchAgentId)
            assertEquals(SessionProviderArg.Official, session.state.value.pendingSwitchProvider)
            assertNull(session.state.value.effectiveProvider)
            assertEquals(ConfigValue.Text("claude-opus-4-6"), session.state.value.pendingSwitchOptions["model"])

            drafts.flushNow()
            val persisted = DraftStore(folder = tempDir, delayMillis = 0L).read(host.id, "sess-edit-official")
            assertNotNull(persisted)
            assertNull(persisted!!.switchProvider)
            assertTrue(persisted.switchProviderOfficial)
            assertEquals(SessionProviderArg.Official, persisted.resolveSwitchProviderArg())

            session.updateDraft("Switch using official account (edited)")
            session.send()
            assertNotNull(resentParams)
            assertTrue(resentParams!!.containsKey("provider"))
            assertEquals(JsonNull, resentParams!!["provider"])
            assertEquals("claude-opus-4-6", resentParams!!.obj("options")?.str("model"))
        } finally {
            host.stop()
            drafts.flushNow()
        }
    }

    @Test
    fun `editUnsent restores default unspecified switch provider and omits provider param on resend`(
        @TempDir tempDir: File,
    ) = runBlocking {
        var failNext = true
        var resentParams: JsonObject? = null
        val drafts = DraftStore(folder = tempDir, delayMillis = 0L)
        val host = sampleHost(
            channel = baseChannel(
                sessionId = "sess-edit-default",
                agentId = "codex",
                agentProviders = emptyMap(),
                onSwitchAgent = { params ->
                    if (failNext) {
                        failNext = false
                        throw HostRpcException("internal", "Temporary error")
                    }
                    resentParams = params
                },
            ),
            drafts = drafts,
        )
        try {
            host.refreshProviders()
            host.refreshAgentProviders()
            host.refreshAgentOptions()

            val session = host.sessionModel("sess-edit-default")
            session.open()
            session.updateDraft("Switch with default provider")
            session.stageAgentSwitch("claude-code")
            assertNull(session.state.value.pendingSwitchProvider)

            session.send()
            val failed = session.state.value.unsent.single()
            assertNull(failed.switchProvider)
            assertFalse(failed.switchProviderOfficial)

            session.editUnsent(failed.id)
            assertEquals("claude-code", session.state.value.pendingSwitchAgentId)
            assertNull(session.state.value.pendingSwitchProvider)
            assertNull(session.state.value.effectiveProvider)

            drafts.flushNow()
            val persisted = DraftStore(folder = tempDir, delayMillis = 0L).read(host.id, "sess-edit-default")
            assertNotNull(persisted)
            assertEquals("claude-code", persisted!!.switchAgentId)
            assertNull(persisted.switchProvider)
            assertFalse(persisted.switchProviderOfficial)

            session.send()
            assertNotNull(resentParams)
            assertEquals("claude-code", resentParams!!.str("agentId"))
            assertFalse(resentParams!!.containsKey("provider"))
        } finally {
            host.stop()
            drafts.flushNow()
        }
    }

    @Test
    fun `editUnsent restores same-agent provider handoff after failure and resends with explicit provider`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val deepSeek = deepSeekProvider()
        val initialProvider = SessionProviderView(deepSeek.id, "deepseek-chat", ProviderProtocol.ANTHROPIC)
        var failNext = true
        var resentParams: JsonObject? = null
        val drafts = DraftStore(folder = tempDir, delayMillis = 0L)
        val host = sampleHost(
            channel = baseChannel(
                sessionId = "sess-edit-handoff",
                agentId = "claude-code",
                provider = initialProvider,
                withUserTurn = true,
                onSwitchAgent = { params ->
                    if (failNext) {
                        failNext = false
                        throw HostRpcException("internal", "Handoff failed")
                    }
                    resentParams = params
                },
            ),
            drafts = drafts,
        )
        try {
            host.refreshProviders()
            host.refreshAgentOptions()

            val session = host.sessionModel("sess-edit-handoff")
            session.open()
            session.updateDraft("Handoff back to official")
            session.selectProvider(
                ModelPickerProviderSelection(
                    provider = null,
                    protocol = null,
                    modelId = "claude-sonnet-4-6",
                    modelName = "Sonnet 4.6",
                ),
            )
            assertEquals("claude-code", session.state.value.pendingSwitchAgentId)
            assertEquals(SessionProviderArg.Official, session.state.value.pendingSwitchProvider)

            session.send()
            val failed = session.state.value.unsent.single()
            assertEquals("claude-code", failed.switchAgentId)
            assertTrue(failed.switchProviderOfficial)

            session.editUnsent(failed.id)
            assertEquals("claude-code", session.state.value.pendingSwitchAgentId)
            assertEquals(SessionProviderArg.Official, session.state.value.pendingSwitchProvider)
            assertNull(session.state.value.effectiveProvider)
            assertNull(session.state.value.providerSwitchNotice)

            session.send()
            assertNotNull(resentParams)
            assertEquals("claude-code", resentParams!!.str("agentId"))
            assertTrue(resentParams!!.containsKey("provider"))
            assertEquals(JsonNull, resentParams!!["provider"])
        } finally {
            host.stop()
            drafts.flushNow()
        }
    }

    @Test
    fun `editUnsent does not overwrite an already staged switch provider in the composer`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val openRouter = openRouterProvider()
        val deepSeek = deepSeekProvider()
        val openRouterView = SessionProviderView(openRouter.id, "openai/gpt-5.4", ProviderProtocol.CHAT)
        val deepSeekView = SessionProviderView(deepSeek.id, "deepseek-chat", ProviderProtocol.ANTHROPIC)

        val drafts = DraftStore(folder = tempDir, delayMillis = 0L)
        val host = sampleHost(
            channel = baseChannel(
                sessionId = "sess-edit-preserve-staged",
                agentId = "codex",
                onSwitchAgent = { throw HostRpcException("internal", "Failed first send") },
            ),
            drafts = drafts,
        )
        try {
            host.refreshProviders()
            host.refreshAgentOptions()

            val session = host.sessionModel("sess-edit-preserve-staged")
            session.open()

            // First failed switch to claude-code with DeepSeek.
            session.updateDraft("Failed claude message")
            session.stageAgentSwitch("claude-code")
            session.setSummarizeBeforeSwitch(true)
            session.selectProvider(
                ModelPickerProviderSelection(
                    provider = deepSeek,
                    protocol = ProviderProtocol.ANTHROPIC,
                    modelId = "deepseek-chat",
                    modelName = "DeepSeek V3",
                ),
            )
            session.send()
            val failed = session.state.value.unsent.single()
            assertEquals(deepSeekView, failed.switchProvider)

            // User stages a new switch to gemini with OpenRouter before editing the older failed item.
            session.updateDraft("New gemini draft")
            session.stageAgentSwitch("gemini")
            session.setSummarizeBeforeSwitch(false)
            session.selectProvider(
                ModelPickerProviderSelection(
                    provider = openRouter,
                    protocol = ProviderProtocol.CHAT,
                    modelId = "openai/gpt-5.4",
                    modelName = "GPT-5.4",
                ),
            )

            session.editUnsent(failed.id)
            assertTrue(session.state.value.unsent.isEmpty())
            assertEquals("Failed claude message\nNew gemini draft", session.state.value.draft)
            assertEquals("gemini", session.state.value.pendingSwitchAgentId)
            assertEquals(SessionProviderArg.Provider(openRouterView), session.state.value.pendingSwitchProvider)
            assertEquals(openRouterView, session.state.value.effectiveProvider)
            assertFalse(session.state.value.summarizeBeforeSwitch)
        } finally {
            host.stop()
            drafts.flushNow()
        }
    }

    @Test
    fun `editUnsent ignores blank switchAgentId orphan provider and clears stale same-protocol notice`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val openRouter = openRouterProvider()
        val deepSeek = deepSeekProvider()
        val openRouterView = SessionProviderView(
            openRouter.id,
            "anthropic/claude-sonnet-4-6",
            ProviderProtocol.ANTHROPIC,
        )
        val deepSeekView = SessionProviderView(deepSeek.id, "deepseek-chat", ProviderProtocol.ANTHROPIC)

        val drafts = DraftStore(folder = tempDir, delayMillis = 0L)
        val host = sampleHost(
            channel = baseChannel(
                sessionId = "sess-edit-sanitize",
                agentId = "claude-code",
                provider = deepSeekView,
                withUserTurn = true,
            ),
            drafts = drafts,
        )
        try {
            host.refreshProviders()
            host.refreshAgentOptions()

            val session = host.sessionModel("sess-edit-sanitize")
            session.open()

            // Part A: orphan provider with blank switchAgentId must not pollute pendingSwitch*.
            val orphanMsg = UnsentMessage(
                id = "u-blank-agent",
                text = "orphan text",
                content = listOf(UserContent.Text("orphan text")),
                createdAt = 100L,
                switchAgentId = "   ",
                switchOptions = mapOf("effort" to ConfigValue.Text("high")),
                switchProvider = openRouterView,
                switchProviderOfficial = true,
                summarize = false,
                failure = "Not sent yet",
            )
            session.adoptPreSessionDraft(text = "", attachments = emptyList(), unsent = listOf(orphanMsg))
            session.editUnsent(orphanMsg.id)
            assertEquals("orphan text", session.state.value.draft)
            assertNull(session.state.value.pendingSwitchAgentId)
            assertNull(session.state.value.pendingSwitchProvider)
            assertTrue(session.state.value.pendingSwitchOptions.isEmpty())

            // Part B: active SAME_PROTOCOL notice is cleared when restoring a real failed switch message.
            session.selectProvider(
                ModelPickerProviderSelection(
                    provider = openRouter,
                    protocol = ProviderProtocol.ANTHROPIC,
                    modelId = "anthropic/claude-sonnet-4-6",
                    modelName = "Claude Sonnet 4.6",
                ),
            )
            assertEquals(SessionProviderNotice.Mode.SAME_PROTOCOL, session.state.value.providerSwitchNotice?.mode)

            val validSwitchMsg = UnsentMessage(
                id = "u-valid-switch",
                text = "switch prompt",
                content = listOf(UserContent.Text("switch prompt")),
                createdAt = 200L,
                switchAgentId = "gemini",
                switchProvider = openRouterView,
                switchProviderOfficial = false,
                summarize = false,
                failure = "Temporary failure",
            )
            session.adoptPreSessionDraft(text = "", attachments = emptyList(), unsent = listOf(validSwitchMsg))
            session.editUnsent(validSwitchMsg.id)
            assertEquals("gemini", session.state.value.pendingSwitchAgentId)
            assertEquals(SessionProviderArg.Provider(openRouterView), session.state.value.pendingSwitchProvider)
            assertNull(session.state.value.providerSwitchNotice)
        } finally {
            host.stop()
            drafts.flushNow()
        }
    }

    @Test
    fun `cold start before editUnsent preserves failed switch provider and resends intact`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val openRouter = openRouterProvider()
        val expectedProvider = SessionProviderView(
            providerId = openRouter.id,
            model = "anthropic/claude-sonnet-4-6",
            protocol = ProviderProtocol.ANTHROPIC,
        )

        val firstDrafts = DraftStore(folder = tempDir, delayMillis = 0L)
        val firstHost = sampleHost(
            channel = baseChannel(
                sessionId = "sess-cold-unsent",
                agentId = "codex",
                onSwitchAgent = { throw HostRpcException("internal", "Host offline during switch") },
            ),
            drafts = firstDrafts,
        )
        try {
            firstHost.refreshProviders()
            firstHost.refreshAgentOptions()

            val session = firstHost.sessionModel("sess-cold-unsent")
            session.open()
            session.updateDraft("Persist while unsent")
            session.stageAgentSwitch("claude-code")
            session.selectProvider(
                ModelPickerProviderSelection(
                    provider = openRouter,
                    protocol = ProviderProtocol.ANTHROPIC,
                    modelId = "anthropic/claude-sonnet-4-6",
                    modelName = "Claude Sonnet 4.6",
                ),
            )
            session.send()
            assertEquals(1, session.state.value.unsent.size)
            firstDrafts.flushNow()
        } finally {
            firstHost.stop()
            firstDrafts.flushNow()
        }

        // Cold start while message is still in unsent, then click Edit and resend.
        var resentParams: JsonObject? = null
        val coldDrafts = DraftStore(folder = tempDir, delayMillis = 0L)
        val coldHost = sampleHost(
            channel = baseChannel(
                sessionId = "sess-cold-unsent",
                agentId = "codex",
                onSwitchAgent = { resentParams = it },
            ),
            drafts = coldDrafts,
        )
        try {
            val session = coldHost.sessionModel("sess-cold-unsent")
            val unsent = session.state.value.unsent.single()
            assertEquals(expectedProvider, unsent.switchProvider)

            session.editUnsent(unsent.id)
            assertEquals("claude-code", session.state.value.pendingSwitchAgentId)
            assertEquals(SessionProviderArg.Provider(expectedProvider), session.state.value.pendingSwitchProvider)
            assertEquals(expectedProvider, session.state.value.effectiveProvider)

            session.send()
            assertNotNull(resentParams)
            val providerObj = resentParams!!["provider"]?.jsonObject
            assertNotNull(providerObj)
            assertEquals(openRouter.id, providerObj!!.str("providerId"))
            assertEquals("anthropic/claude-sonnet-4-6", providerObj.str("model"))
            assertEquals("anthropic", providerObj.str("protocol"))
        } finally {
            coldHost.stop()
            coldDrafts.flushNow()
        }
    }
}
