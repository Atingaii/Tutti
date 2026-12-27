package cn.sparkon.tutti.ui.newsession

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.ui.common.HostLinkVisual
import sh.kettu.kit.model.AgentDefaultProviderChoice
import sh.kettu.kit.model.AgentOptions
import sh.kettu.kit.model.AgentProviderBinding
import sh.kettu.kit.model.AgentProvidersConfig
import sh.kettu.kit.model.AgentStatus
import sh.kettu.kit.model.ConfigOption
import sh.kettu.kit.model.ConfigValue
import sh.kettu.kit.model.HostModelProvider
import sh.kettu.kit.model.PreparedInfo
import sh.kettu.kit.model.ProviderEndpoints
import sh.kettu.kit.model.ProviderModel
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionSummary

class NewSessionModelDisplayTest {

    private fun codexOptions(
        baseModel: String = "gpt-6-luna",
        remembered: Map<String, ConfigValue> = emptyMap(),
    ): AgentOptions {
        val modelOpt = ConfigOption(
            id = "model",
            name = "Model",
            category = ConfigOption.Category.MODEL,
            type = "select",
            value = ConfigValue.Text(baseModel),
            choices = listOf(
                ConfigOption.Choice(value = "gpt-6-luna", name = "6 Luna"),
                ConfigOption.Choice(value = "gpt-6.3-astra", name = "6.3 Astra"),
            ),
        )
        val astraEffort = ConfigOption(
            id = "thought_level",
            name = "Reasoning",
            category = ConfigOption.Category.THOUGHT_LEVEL,
            type = "select",
            value = ConfigValue.Text("medium"),
            choices = listOf(
                ConfigOption.Choice(value = "low", name = "Low"),
                ConfigOption.Choice(value = "medium", name = "Medium"),
                ConfigOption.Choice(value = "high", name = "High"),
            ),
        )
        return AgentOptions(
            agentId = "codex",
            config = listOf(modelOpt),
            levels = mapOf("gpt-6.3-astra" to astraEffort),
            remembered = remembered,
        )
    }

    private fun hostState(
        id: String = "host-a",
        agents: List<AgentStatus> = listOf(
            AgentStatus(id = "codex", name = "Codex", state = "ready", isDefault = true),
            AgentStatus(id = "claude-code", name = "Claude Code", state = "ready", isDefault = true),
        ),
        defaultAgentId: String? = "codex",
        agentOptions: List<AgentOptions> = emptyList(),
        providers: List<HostModelProvider> = emptyList(),
        agentProviders: Map<String, AgentProvidersConfig> = emptyMap(),
        prepared: SessionSummary? = null,
    ): HostUiState = HostUiState(
        id = id,
        name = "Host $id",
        linkVisual = HostLinkVisual.Online,
        agents = agents,
        defaultAgentId = defaultAgentId,
        agentOptions = agentOptions,
        providers = providers,
        agentProviders = agentProviders,
        prepared = prepared,
        loaded = true,
    )

    @Test
    fun entryBadgeAndNewSessionComposerAgreeOnRememberedModelAndEffort() {
        val state = hostState(
            agentOptions = listOf(
                codexOptions(
                    baseModel = "gpt-6-luna",
                    remembered = mapOf(
                        "model" to ConfigValue.Text("gpt-6.3-astra"),
                        "thought_level" to ConfigValue.Text("medium"),
                    ),
                ),
            ),
        )

        val entryBadge = resolveNewSessionEntryBadge(state, projectPath = "/work/app", noSourcesLabel = "No sources")
        assertEquals("codex" to "6.3 Astra Medium", entryBadge)

        val expectedKey = newSessionStartKey(state.id, "codex", "/work/app")
        val provider = newSessionProvider(null, state, "codex")
        val composerOptions = resolveNewSessionOptions(
            prepared = state.prepared,
            preparedForKey = null,
            expectedKey = expectedKey,
            agentId = "codex",
            agentOptions = state.agentOptions,
            picks = emptyMap(),
            provider = provider,
            providers = state.providers,
        )
        val composerDisplay = resolveNewSessionModelDisplay(
            hostState = state,
            agentId = "codex",
            options = composerOptions,
            provider = provider,
            noSourcesLabel = "No sources",
        )
        assertTrue(composerDisplay.hasResolvedModel)
        assertEquals("6.3 Astra", composerDisplay.modelName)
        assertEquals("Medium", composerDisplay.effortLabel)
        assertEquals(entryBadge?.second, composerDisplay.compactLabel)
    }

    @Test
    fun entryBadgeFallsBackToAgentNameWhenOptionsAreNotLoadedYet() {
        val state = hostState(agentOptions = emptyList())
        val entryBadge = resolveNewSessionEntryBadge(state, projectPath = "/work/app", noSourcesLabel = "No sources")
        assertEquals("codex" to "Codex", entryBadge)

        val display = resolveNewSessionModelDisplay(
            hostState = state,
            agentId = "codex",
            options = emptyList(),
            provider = null,
            noSourcesLabel = "No sources",
        )
        assertFalse(display.hasResolvedModel)
        assertEquals("Codex", display.compactLabel)
    }

    @Test
    fun entryBadgeTracksHostProjectAgentAndProviderSwitches() {
        val provider = HostModelProvider(
            id = "prov-1",
            name = "Relay",
            endpoints = ProviderEndpoints(anthropic = "https://example.test/v1"),
            models = listOf(ProviderModel(id = "relay/astra-pro", name = "Astra Pro")),
        )
        val preparedForProjectA = SessionSummary(
            id = "prep-a",
            agentId = "codex",
            projectPath = "/work/proj-a",
            title = "",
            status = SessionStatus.READY,
            prepared = PreparedInfo(
                config = listOf(
                    ConfigOption(
                        id = "model",
                        name = "Model",
                        category = ConfigOption.Category.MODEL,
                        type = "select",
                        value = ConfigValue.Text("gpt-6.3-astra"),
                        choices = listOf(
                            ConfigOption.Choice(value = "gpt-6-luna", name = "6 Luna"),
                            ConfigOption.Choice(value = "gpt-6.3-astra", name = "6.3 Astra"),
                        ),
                    ),
                ),
                openedAt = 1_000.0,
            ),
        )

        val stateA = hostState(
            id = "host-a",
            agentOptions = listOf(codexOptions(baseModel = "gpt-6-luna")),
            prepared = preparedForProjectA,
        )
        // Project A matches live prepared session.
        assertEquals(
            "codex" to "6.3 Astra",
            resolveNewSessionEntryBadge(stateA, projectPath = "/work/proj-a", noSourcesLabel = "No sources"),
        )
        // Switching to Project B must not leak Project A's prepared session.
        assertEquals(
            "codex" to "6 Luna",
            resolveNewSessionEntryBadge(stateA, projectPath = "/work/proj-b", noSourcesLabel = "No sources"),
        )

        // Switching to another host/agent with a default custom provider resolves the provider model.
        val stateB = hostState(
            id = "host-b",
            defaultAgentId = "claude-code",
            providers = listOf(provider),
            agentProviders = mapOf(
                "claude-code" to AgentProvidersConfig(
                    bindings = listOf(
                        AgentProviderBinding(
                            providerId = "prov-1",
                            mainModel = "relay/astra-pro",
                        ),
                    ),
                    defaultSelection = AgentDefaultProviderChoice(
                        kind = "provider",
                        providerId = "prov-1",
                        model = "relay/astra-pro",
                    ),
                ),
            ),
        )
        val providerBadge = resolveNewSessionEntryBadge(stateB, projectPath = null, noSourcesLabel = "No sources")
        val providerForComposer = newSessionProvider(null, stateB, "claude-code")
        val providerOptions = resolveNewSessionOptions(
            prepared = stateB.prepared,
            preparedForKey = null,
            expectedKey = newSessionStartKey(stateB.id, "claude-code", null),
            agentId = "claude-code",
            agentOptions = stateB.agentOptions,
            picks = emptyMap(),
            provider = providerForComposer,
            providers = stateB.providers,
        )
        val providerComposerDisplay = resolveNewSessionModelDisplay(
            hostState = stateB,
            agentId = "claude-code",
            options = providerOptions,
            provider = providerForComposer,
            noSourcesLabel = "No sources",
        )
        assertEquals("claude-code" to providerComposerDisplay.compactLabel, providerBadge)
        assertEquals("Astra Pro", providerComposerDisplay.modelName)

        // Official disabled without a configured provider matches New Session ("No sources").
        val stateDisabledOfficial = hostState(
            id = "host-c",
            defaultAgentId = "codex",
            agentOptions = listOf(codexOptions(baseModel = "gpt-6-luna")),
            agentProviders = mapOf(
                "codex" to AgentProvidersConfig(officialDisabled = true),
            ),
        )
        assertEquals(
            "codex" to "No sources",
            resolveNewSessionEntryBadge(stateDisabledOfficial, projectPath = "/work/app", noSourcesLabel = "No sources"),
        )
    }
}
