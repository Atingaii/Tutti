package cn.sparkon.tutti.app

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.model.AgentDefaultProviderChoice
import sh.kettu.kit.model.AgentOptions
import sh.kettu.kit.model.AgentProviderBinding
import sh.kettu.kit.model.AgentProviderRouting
import sh.kettu.kit.model.AgentProvidersConfig
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.ConfigOption
import sh.kettu.kit.model.ConfigValue
import sh.kettu.kit.model.HostModelProvider
import sh.kettu.kit.model.ProviderEndpoints
import sh.kettu.kit.model.ProviderModel
import sh.kettu.kit.model.ProviderProtocol
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionProviderArg
import sh.kettu.kit.model.SessionProviderView
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionView
import sh.kettu.kit.remote.KnownHost

class AgentOfficialDisabledRoutingTest {

    private fun deepSeekProvider(): HostModelProvider = HostModelProvider(
        id = "prov-deepseek",
        name = "DeepSeek",
        endpoints = ProviderEndpoints(
            anthropic = "https://api.deepseek.com/anthropic",
            chat = "https://api.deepseek.com/v1",
        ),
        models = listOf(
            ProviderModel(id = "deepseek-disabled", enabled = false),
            ProviderModel(id = "deepseek-missing", enabled = true, missingUpstream = true),
            ProviderModel(id = "deepseek-chat", name = "DeepSeek V3", enabled = true),
            ProviderModel(id = "deepseek-reasoner", name = "DeepSeek R1", enabled = true),
        ),
    )

    private fun fallbackOnlyDisabledModelsProvider(): HostModelProvider = HostModelProvider(
        id = "prov-fallback",
        name = "Fallback",
        endpoints = ProviderEndpoints(anthropic = "https://fallback.example/anthropic"),
        models = listOf(
            ProviderModel(id = "model-first", enabled = false),
            ProviderModel(id = "model-second", enabled = false),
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
        ),
    )

    private fun baseState(
        providers: List<HostModelProvider> = listOf(deepSeekProvider()),
        agentProviders: Map<String, AgentProvidersConfig> = emptyMap(),
        agentOptions: List<AgentOptions> = listOf(claudeOptions()),
    ): HostUiState = HostUiState(
        id = "host-1",
        name = "Studio",
        providers = providers,
        agentProviders = agentProviders,
        agentOptions = agentOptions,
    )

    @Test
    fun `isOfficialDisabled requires provider-capable harness and flag`() {
        val state = baseState(
            agentProviders = mapOf(
                "claude-code" to AgentProvidersConfig(officialDisabled = true),
                "claude-code~work" to AgentProvidersConfig(officialDisabled = true),
                "codex" to AgentProvidersConfig(officialDisabled = false),
                "cursor" to AgentProvidersConfig(officialDisabled = true),
            ),
        )

        assertTrue(state.isOfficialDisabled("claude-code"))
        assertTrue(state.isOfficialDisabled("claude-code~work"))
        assertFalse(state.isOfficialDisabled("codex"))
        assertFalse(state.isOfficialDisabled("opencode"))
        assertFalse(state.isOfficialDisabled("cursor"))
    }

    @Test
    fun `defaultProviderView falls back to first usable bound provider when officialDisabled is true`() {
        val deepSeek = deepSeekProvider()

        // 1. officialDisabled=true with null defaultSelection -> uses binding.mainModel first
        val withMainModel = baseState(
            providers = listOf(deepSeek),
            agentProviders = mapOf(
                "claude-code" to AgentProvidersConfig(
                    bindings = listOf(AgentProviderBinding(providerId = deepSeek.id, mainModel = "deepseek-reasoner")),
                    defaultSelection = null,
                    officialDisabled = true,
                ),
            ),
        )
        assertEquals(
            SessionProviderView(deepSeek.id, "deepseek-reasoner", ProviderProtocol.ANTHROPIC),
            withMainModel.defaultProviderView("claude-code"),
        )

        // 2. officialDisabled=true with official defaultSelection & empty mainModel -> first enabled non-missing model
        val withOfficialDefault = baseState(
            providers = listOf(deepSeek),
            agentProviders = mapOf(
                "claude-code" to AgentProvidersConfig(
                    bindings = listOf(AgentProviderBinding(providerId = deepSeek.id, mainModel = "")),
                    defaultSelection = AgentDefaultProviderChoice.official("claude-sonnet-4-6"),
                    officialDisabled = true,
                ),
            ),
        )
        assertEquals(
            SessionProviderView(deepSeek.id, "deepseek-chat", ProviderProtocol.ANTHROPIC),
            withOfficialDefault.defaultProviderView("claude-code"),
        )

        // 3. officialDisabled=true with stale provider default -> falls back to first usable bound provider
        val withStaleDefault = baseState(
            providers = listOf(fallbackOnlyDisabledModelsProvider()),
            agentProviders = mapOf(
                "claude-code" to AgentProvidersConfig(
                    bindings = listOf(AgentProviderBinding(providerId = "prov-fallback")),
                    defaultSelection = AgentDefaultProviderChoice.provider("prov-removed", "m1"),
                    officialDisabled = true,
                ),
            ),
        )
        assertEquals(
            SessionProviderView("prov-fallback", "model-first", ProviderProtocol.ANTHROPIC),
            withStaleDefault.defaultProviderView("claude-code"),
        )

        // 4. officialDisabled=false with official default -> returns null (official)
        val officialEnabled = baseState(
            providers = listOf(deepSeek),
            agentProviders = mapOf(
                "claude-code" to AgentProvidersConfig(
                    bindings = listOf(AgentProviderBinding(providerId = deepSeek.id, mainModel = "deepseek-chat")),
                    defaultSelection = AgentDefaultProviderChoice.official("claude-sonnet-4-6"),
                    officialDisabled = false,
                ),
            ),
        )
        assertNull(officialEnabled.defaultProviderView("claude-code"))

        // 5. officialDisabled=true with zero bindings -> returns null
        val noBindings = baseState(
            providers = listOf(deepSeek),
            agentProviders = mapOf(
                "claude-code" to AgentProvidersConfig(bindings = emptyList(), officialDisabled = true),
            ),
        )
        assertNull(noBindings.defaultProviderView("claude-code"))
    }

    @Test
    fun `selectableModels hides official models when officialDisabled and formats provider labels`() {
        val deepSeek = deepSeekProvider()
        val state = baseState(
            providers = listOf(deepSeek),
            agentProviders = mapOf(
                "claude-code" to AgentProvidersConfig(
                    bindings = listOf(AgentProviderBinding(providerId = deepSeek.id)),
                    officialDisabled = true,
                ),
            ),
        )

        val choices = state.selectableModels("claude-code")
        assertTrue(choices.isNotEmpty())
        assertTrue(choices.none { it.value == "claude-sonnet-4-6" || it.value == "claude-opus-4-6" })
        val encodedChat = AgentProviderRouting.encodeProviderModelChoice(deepSeek.id, "deepseek-chat")
        assertTrue(choices.any { it.value == encodedChat })
        assertEquals("DeepSeek · DeepSeek V3", state.formatModelChoiceLabel("claude-code", encodedChat))
    }

    @Test
    fun `buildBotChatStart encodes provider choice into BotChatStart model`() {
        val bot = BotView(id = "bot-1", name = "Dev", handle = "dev", agentId = "claude-code")
        val plan = buildBotChatStart(
            bot = bot,
            effectiveAgentId = "claude-code",
            preSessionPicks = emptyMap(),
            agentOptions = listOf(claudeOptions()),
            preSessionProvider = SessionProviderArg.Provider(
                SessionProviderView("prov-deepseek", "deepseek-chat", ProviderProtocol.ANTHROPIC),
            ),
        )
        assertNotNull(plan.start)
        assertEquals(
            AgentProviderRouting.encodeProviderModelChoice("prov-deepseek", "deepseek-chat"),
            plan.start?.model,
        )
    }

    @Test
    fun `HostModel and SessionModel never switch or persist official when officialDisabled is true`() = runBlocking {
        val deepSeek = deepSeekProvider()
        val providerView = SessionProviderView(deepSeek.id, "deepseek-chat", ProviderProtocol.ANTHROPIC)
        val channel = FixtureChannel()
            .handle("providers.list") { KettuJson.encodeToJsonElement(listOf(deepSeek)) }
            .handle("agentProviders.listAll") {
                KettuJson.encodeToJsonElement(
                    mapOf(
                        "claude-code" to AgentProvidersConfig(
                            bindings = listOf(AgentProviderBinding(providerId = deepSeek.id, mainModel = "deepseek-chat")),
                            officialDisabled = true,
                        ),
                    ),
                )
            }
            .handle("agents.options") { KettuJson.encodeToJsonElement(listOf(claudeOptions())) }
            .respondOk("agentProviders.setDefault")
            .respondJson("sessions.setProvider", """{"applied":"in_place"}""")
            .handle("sessions.open") {
                val view = SessionView(
                    id = "sess-1",
                    agentId = "claude-code",
                    projectPath = "/work/demo",
                    status = SessionStatus.READY,
                    title = "Provider Session",
                    provider = providerView,
                    config = claudeOptions().config,
                    origin = SessionOrigin.USER,
                )
                buildJsonObject {
                    put("session", KettuJson.encodeToJsonElement(view))
                    put("entries", buildJsonArray {})
                    put("seq", 1)
                }
            }
            .handle("sessions.watch") { JsonNull }
            .respondOk("sessions.unwatch")
            .handle("sessions.context") { JsonNull }
            .handle("workflows.suggestions") { buildJsonArray {} }
            .handle("browser.tabs") { buildJsonArray {} }

        val host = HostModel(
            knownHost = KnownHost(name = "Studio", publicKey = ByteArray(32) { 9 }),
            channel = channel,
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
        )
        try {
            host.refreshProviders()
            host.refreshAgentProviders()
            host.refreshAgentOptions()
            assertTrue(host.isOfficialDisabled("claude-code"))
            assertEquals(providerView, host.defaultProviderView("claude-code"))

            channel.clearRecorded()
            host.rememberAgentModelSelection("claude-code", AgentDefaultProviderChoice.official("claude-sonnet-4-6"))
            assertTrue(channel.recorded.none { it.method == "agentProviders.setDefault" })

            val session = host.sessionModel("sess-1")
            session.open()
            channel.clearRecorded()

            // Attempting to switch a provider session back to official while officialDisabled=true is ignored.
            session.selectProvider(
                ModelPickerProviderSelection(
                    provider = null,
                    protocol = null,
                    modelId = "claude-sonnet-4-6",
                    modelName = "Sonnet 4.6",
                ),
            )
            assertTrue(channel.recorded.none { it.method == "sessions.setProvider" })
            assertTrue(channel.recorded.none { it.method == "agentProviders.setDefault" })

            // Staging an agent switch to an officialDisabled agent seeds pendingSwitchProvider automatically.
            val codexSession = host.sessionModel("sess-codex")
            codexSession.stageAgentSwitch("claude-code")
            assertEquals(
                SessionProviderArg.Provider(providerView),
                codexSession.state.value.pendingSwitchProvider,
            )
            assertEquals(providerView, codexSession.state.value.effectiveProvider)
        } finally {
            host.stop()
        }
    }
}
