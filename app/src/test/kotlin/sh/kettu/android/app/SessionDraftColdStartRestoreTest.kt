package cn.sparkon.tutti.app

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.jsonArray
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
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.str
import sh.kettu.kit.model.AgentOptions
import sh.kettu.kit.model.AgentProviderBinding
import sh.kettu.kit.model.AgentProvidersConfig
import sh.kettu.kit.model.ConfigOption
import sh.kettu.kit.model.ConfigValue
import sh.kettu.kit.model.ContentRef
import sh.kettu.kit.model.DraftStore
import sh.kettu.kit.model.HostModelProvider
import sh.kettu.kit.model.PluginMentionRef
import sh.kettu.kit.model.ProviderEndpoints
import sh.kettu.kit.model.ProviderModel
import sh.kettu.kit.model.ProviderProtocol
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionProviderArg
import sh.kettu.kit.model.SessionProviderView
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionView
import sh.kettu.kit.remote.KnownHost
import java.io.File

class SessionDraftColdStartRestoreTest {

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

    private fun sampleHost(
        channel: FixtureChannel,
        drafts: DraftStore,
    ): HostModel = HostModel(
        knownHost = KnownHost(
            name = "WorkMac",
            publicKey = ByteArray(32) { 21 },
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
            title = "Draft Restore Session",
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
                                add(buildJsonObject { put("type", "text"); put("text", "Earlier message") })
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
        onSwitchAgent: ((JsonObject) -> Unit)? = null,
    ): FixtureChannel = FixtureChannel()
        .handle("providers.list") { KettuJson.encodeToJsonElement(providers) }
        .handle("agentProviders.listAll") { KettuJson.encodeToJsonElement(agentProviders) }
        .handle("agents.options") { KettuJson.encodeToJsonElement(listOf(claudeOptions())) }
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
            onSwitchAgent?.invoke(params)
            JsonNull
        }
        .handle("sessions.context") { JsonNull }
        .handle("workflows.suggestions") { buildJsonArray {} }
        .handle("browser.tabs") { buildJsonArray {} }

    @Test
    fun `cold start restores staged cross-agent switch provider and plugin mentions and sends them intact`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val openRouter = openRouterProvider()
        val deepSeek = deepSeekProvider()
        val expectedProvider = SessionProviderView(
            providerId = openRouter.id,
            model = "anthropic/claude-sonnet-4-6",
            protocol = ProviderProtocol.ANTHROPIC,
        )
        val linearRef = PluginMentionRef(
            pluginId = "linear",
            source = "issues",
            item = "ENG-396",
            word = "ENG-396",
            name = "Cold-start composer draft restore",
        )
        val githubRef = PluginMentionRef(
            pluginId = "github",
            source = "prs",
            item = "410",
            word = "pr-410",
            name = "Fix draft persistence",
        )
        val pageRef = ContentRef.Page(tabId = "tab-3", name = "Issue #396")
        val agentProviders = mapOf(
            "claude-code" to AgentProvidersConfig(
                bindings = listOf(
                    AgentProviderBinding(providerId = deepSeek.id, mainModel = "deepseek-chat"),
                    AgentProviderBinding(providerId = openRouter.id, mainModel = "anthropic/claude-sonnet-4-6"),
                ),
                defaultSelection = null,
            ),
        )

        // First run: compose draft with plugin mentions, page ref, file ref, and cross-agent non-default provider.
        val firstDrafts = DraftStore(folder = tempDir, delayMillis = 0L)
        val firstHost = sampleHost(
            channel = baseChannel(
                sessionId = "sess-cross",
                agentId = "codex",
                agentProviders = agentProviders,
            ),
            drafts = firstDrafts,
        )
        try {
            firstHost.refreshProviders()
            firstHost.refreshAgentProviders()
            firstHost.refreshAgentOptions()

            val session = firstHost.sessionModel("sess-cross")
            session.open()
            session.updateDraft("@ENG-396 @pr-410 inspect this")
            session.addPluginMention(linearRef)
            session.addPluginMention(githubRef)
            session.addPageRef(pageRef)
            session.addSharedFile("app/SessionModel.kt")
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
            firstDrafts.flushNow()
        } finally {
            firstHost.stop()
            firstDrafts.flushNow()
        }

        // Cold start: brand-new DraftStore + HostModel + SessionModel reading persisted JSON from disk.
        var switchParams: JsonObject? = null
        val coldDrafts = DraftStore(folder = tempDir, delayMillis = 0L)
        val coldHost = sampleHost(
            channel = baseChannel(
                sessionId = "sess-cross",
                agentId = "codex",
                agentProviders = agentProviders,
                onSwitchAgent = { switchParams = it },
            ),
            drafts = coldDrafts,
        )
        try {
            val restoredSession = coldHost.sessionModel("sess-cross")
            val restored = restoredSession.state.value
            assertEquals("@ENG-396 @pr-410 inspect this", restored.draft)
            assertEquals(listOf(linearRef, githubRef), restored.pendingPluginMentions)
            assertEquals(listOf(pageRef), restored.pendingPages)
            assertEquals(listOf("app/SessionModel.kt"), restored.pendingFiles)
            assertEquals("claude-code", restored.pendingSwitchAgentId)
            assertEquals(ConfigValue.Text("high"), restored.pendingSwitchOptions["effort"])
            assertEquals(SessionProviderArg.Provider(expectedProvider), restored.pendingSwitchProvider)
            assertEquals(expectedProvider, restored.effectiveProvider)
            assertFalse(restored.summarizeBeforeSwitch)

            // Sending after cold start preserves structured ContentRef.Plugin entries and target provider.
            restoredSession.send()
            assertNotNull(switchParams)
            val params = switchParams!!
            assertEquals("claude-code", params.str("agentId"))
            assertNull(params["summarize"])

            val providerObj = params["provider"]?.jsonObject
            assertNotNull(providerObj)
            assertEquals(openRouter.id, providerObj!!.str("providerId"))
            assertEquals("anthropic/claude-sonnet-4-6", providerObj.str("model"))
            assertEquals("anthropic", providerObj.str("protocol"))

            val contentArr = params["content"]!!.jsonArray
            val pluginRefs = contentArr
                .map { it.jsonObject }
                .filter { it.str("type") == "ref" }
                .mapNotNull { it["ref"]?.jsonObject }
                .filter { it.str("kind") == "plugin" }
            assertEquals(2, pluginRefs.size)
            assertEquals("linear", pluginRefs[0].str("pluginId"))
            assertEquals("issues", pluginRefs[0].str("source"))
            assertEquals("ENG-396", pluginRefs[0].str("item"))
            assertEquals("ENG-396", pluginRefs[0].str("word"))
            assertEquals("Cold-start composer draft restore", pluginRefs[0].str("name"))
            assertEquals("github", pluginRefs[1].str("pluginId"))
            assertEquals("410", pluginRefs[1].str("item"))

            // Draft file is removed once sent.
            coldDrafts.flushNow()
            assertNull(DraftStore(folder = tempDir, delayMillis = 0L).read(coldHost.id, "sess-cross"))
        } finally {
            coldHost.stop()
            coldDrafts.flushNow()
        }
    }

    @Test
    fun `cold start restores explicit Official pendingSwitchProvider and emits null provider on send`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val deepSeek = deepSeekProvider()
        val agentProviders = mapOf(
            "claude-code" to AgentProvidersConfig(
                bindings = listOf(AgentProviderBinding(providerId = deepSeek.id, mainModel = "deepseek-chat")),
                defaultSelection = sh.kettu.kit.model.AgentDefaultProviderChoice.provider(deepSeek.id, "deepseek-chat"),
            ),
        )

        val firstDrafts = DraftStore(folder = tempDir, delayMillis = 0L)
        val firstHost = sampleHost(
            channel = baseChannel(
                sessionId = "sess-official",
                agentId = "codex",
                agentProviders = agentProviders,
            ),
            drafts = firstDrafts,
        )
        try {
            firstHost.refreshProviders()
            firstHost.refreshAgentProviders()
            firstHost.refreshAgentOptions()

            val session = firstHost.sessionModel("sess-official")
            session.open()
            session.updateDraft("switch to official claude")
            session.stageAgentSwitch("claude-code")
            assertEquals(
                SessionProviderArg.Provider(SessionProviderView(deepSeek.id, "deepseek-chat", ProviderProtocol.ANTHROPIC)),
                session.state.value.pendingSwitchProvider,
            )
            // Explicitly override back to Official login.
            session.selectProvider(
                ModelPickerProviderSelection(
                    provider = null,
                    protocol = null,
                    modelId = "claude-opus-4-6",
                    modelName = "Opus 4.6",
                ),
            )
            assertEquals(SessionProviderArg.Official, session.state.value.pendingSwitchProvider)
            firstDrafts.flushNow()
        } finally {
            firstHost.stop()
            firstDrafts.flushNow()
        }

        var switchParams: JsonObject? = null
        val coldDrafts = DraftStore(folder = tempDir, delayMillis = 0L)
        val coldHost = sampleHost(
            channel = baseChannel(
                sessionId = "sess-official",
                agentId = "codex",
                agentProviders = agentProviders,
                onSwitchAgent = { switchParams = it },
            ),
            drafts = coldDrafts,
        )
        try {
            val restored = coldHost.sessionModel("sess-official")
            assertEquals("claude-code", restored.state.value.pendingSwitchAgentId)
            assertEquals(SessionProviderArg.Official, restored.state.value.pendingSwitchProvider)
            assertNull(restored.state.value.effectiveProvider)
            assertEquals(ConfigValue.Text("claude-opus-4-6"), restored.state.value.pendingSwitchOptions["model"])

            restored.send()
            assertNotNull(switchParams)
            assertTrue(switchParams!!.containsKey("provider"))
            assertEquals(JsonNull, switchParams!!["provider"])
        } finally {
            coldHost.stop()
            coldDrafts.flushNow()
        }
    }

    @Test
    fun `cold start restores same-agent provider handoff and does not resurrect it after in-place cancel`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val deepSeek = deepSeekProvider()
        val initialProvider = SessionProviderView(deepSeek.id, "deepseek-chat", ProviderProtocol.ANTHROPIC)

        val firstDrafts = DraftStore(folder = tempDir, delayMillis = 0L)
        val firstHost = sampleHost(
            channel = baseChannel(
                sessionId = "sess-handoff",
                agentId = "claude-code",
                provider = initialProvider,
                withUserTurn = true,
            ),
            drafts = firstDrafts,
        )
        try {
            firstHost.refreshProviders()
            val session = firstHost.sessionModel("sess-handoff")
            session.open()
            session.updateDraft("handoff to official")
            // Existing turns on custom provider -> selecting Official stages a same-agent handoff.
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
            firstDrafts.flushNow()
        } finally {
            firstHost.stop()
            firstDrafts.flushNow()
        }

        // Cold start #1: same-agent handoff survives restart.
        val secondDrafts = DraftStore(folder = tempDir, delayMillis = 0L)
        val secondHost = sampleHost(
            channel = baseChannel(
                sessionId = "sess-handoff",
                agentId = "claude-code",
                provider = initialProvider,
                withUserTurn = true,
            ),
            drafts = secondDrafts,
        )
        try {
            val session = secondHost.sessionModel("sess-handoff")
            session.open()
            assertEquals("claude-code", session.state.value.pendingSwitchAgentId)
            assertEquals(SessionProviderArg.Official, session.state.value.pendingSwitchProvider)
            assertNull(session.state.value.effectiveProvider)

            // User switches back to the original provider (in-place / cancel staged handoff).
            session.selectProvider(
                ModelPickerProviderSelection(
                    provider = deepSeek,
                    protocol = ProviderProtocol.ANTHROPIC,
                    modelId = "deepseek-chat",
                    modelName = "DeepSeek V3",
                ),
            )
            assertNull(session.state.value.pendingSwitchAgentId)
            assertNull(session.state.value.pendingSwitchProvider)
            secondDrafts.flushNow()
        } finally {
            secondHost.stop()
            secondDrafts.flushNow()
        }

        // Cold start #2: cancelled handoff stays cleared on disk while text draft remains.
        val thirdDrafts = DraftStore(folder = tempDir, delayMillis = 0L)
        val thirdHost = sampleHost(
            channel = baseChannel(
                sessionId = "sess-handoff",
                agentId = "claude-code",
                provider = initialProvider,
                withUserTurn = true,
            ),
            drafts = thirdDrafts,
        )
        try {
            val session = thirdHost.sessionModel("sess-handoff")
            assertEquals("handoff to official", session.state.value.draft)
            assertNull(session.state.value.pendingSwitchAgentId)
            assertNull(session.state.value.pendingSwitchProvider)
            assertTrue(session.state.value.pendingSwitchOptions.isEmpty())
        } finally {
            thirdHost.stop()
            thirdDrafts.flushNow()
        }
    }

    @Test
    fun `cold start restores plugin-mention-only draft and cleans up disk file when removed`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val mention = PluginMentionRef(
            pluginId = "linear",
            source = "issues",
            item = "ENG-7",
            word = "ENG-7",
            name = "Plugin only",
        )
        val firstDrafts = DraftStore(folder = tempDir, delayMillis = 0L)
        val firstHost = sampleHost(baseChannel("sess-plugin-only", "claude-code"), firstDrafts)
        try {
            val session = firstHost.sessionModel("sess-plugin-only")
            session.addPluginMention(mention)
            firstDrafts.flushNow()
        } finally {
            firstHost.stop()
            firstDrafts.flushNow()
        }

        val secondDrafts = DraftStore(folder = tempDir, delayMillis = 0L)
        val secondHost = sampleHost(baseChannel("sess-plugin-only", "claude-code"), secondDrafts)
        try {
            val session = secondHost.sessionModel("sess-plugin-only")
            assertEquals("", session.state.value.draft)
            assertEquals(listOf(mention), session.state.value.pendingPluginMentions)
            assertTrue(session.state.value.hasDraftPayload)

            session.removePluginMention(mention)
            secondDrafts.flushNow()
            assertNull(DraftStore(folder = tempDir, delayMillis = 0L).read(secondHost.id, "sess-plugin-only"))
        } finally {
            secondHost.stop()
            secondDrafts.flushNow()
        }
    }

    @Test
    fun `cold start restores legacy v1 draft JSON and sanitizes orphan switch provider or duplicate mentions`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val seedDrafts = DraftStore(folder = tempDir, delayMillis = 0L)
        val seedHost = sampleHost(baseChannel("sess-legacy", "codex"), seedDrafts)
        try {
            seedHost.sessionModel("sess-legacy").updateDraft("seed-legacy")
            seedHost.sessionModel("sess-dirty").updateDraft("seed-dirty")
            seedDrafts.flushNow()
        } finally {
            seedHost.stop()
            seedDrafts.flushNow()
        }

        // Overwrite persisted files with raw legacy v1 JSON and dirty JSON to verify safe cold-start decode.
        val files = tempDir.walkTopDown().filter { it.isFile && it.extension == "json" }.toList()
        assertEquals(2, files.size)
        val legacyFile = files.single { it.readText().contains("seed-legacy") }
        val dirtyFile = files.single { it.readText().contains("seed-dirty") }
        legacyFile.writeText(
            """
            {
              "version": 1,
              "draft": {
                "text": "from v0.0.37",
                "files": ["README.md"],
                "pages": [{"tabId": "tab-1", "name": "Home"}],
                "switchAgentId": "claude-code",
                "switchOptions": {"effort": "high"},
                "summarize": false
              }
            }
            """.trimIndent(),
            Charsets.UTF_8,
        )
        dirtyFile.writeText(
            """
            {
              "version": 1,
              "draft": {
                "text": "orphan switch",
                "pluginMentions": [
                  {"pluginId": "linear", "source": "issues", "item": "ENG-1", "word": "ENG-1", "name": "First"},
                  {"pluginId": "linear", "source": "issues", "item": "ENG-1", "word": "ENG-1", "name": "Duplicate"}
                ],
                "switchAgentId": "   ",
                "switchOptions": {"model": "claude-opus-4-6"},
                "switchProvider": {"providerId": "prov-openrouter", "model": "openai/gpt-5.4", "protocol": "chat"},
                "switchProviderOfficial": true
              }
            }
            """.trimIndent(),
            Charsets.UTF_8,
        )

        val coldDrafts = DraftStore(folder = tempDir, delayMillis = 0L)
        val coldHost = sampleHost(baseChannel("sess-legacy", "codex"), coldDrafts)
        try {
            val legacyState = coldHost.sessionModel("sess-legacy").state.value
            assertEquals("from v0.0.37", legacyState.draft)
            assertEquals(listOf("README.md"), legacyState.pendingFiles)
            assertEquals(listOf(ContentRef.Page("tab-1", "Home")), legacyState.pendingPages)
            assertTrue(legacyState.pendingPluginMentions.isEmpty())
            assertEquals("claude-code", legacyState.pendingSwitchAgentId)
            assertEquals(ConfigValue.Text("high"), legacyState.pendingSwitchOptions["effort"])
            assertNull(legacyState.pendingSwitchProvider)
            assertFalse(legacyState.summarizeBeforeSwitch)

            val dirtyState = coldHost.sessionModel("sess-dirty").state.value
            assertEquals("orphan switch", dirtyState.draft)
            assertEquals(1, dirtyState.pendingPluginMentions.size)
            assertEquals("ENG-1", dirtyState.pendingPluginMentions.single().item)
            assertNull(dirtyState.pendingSwitchAgentId)
            assertTrue(dirtyState.pendingSwitchOptions.isEmpty())
            assertNull(dirtyState.pendingSwitchProvider)
        } finally {
            coldHost.stop()
            coldDrafts.flushNow()
        }
    }
}
