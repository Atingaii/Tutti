package cn.sparkon.tutti.app

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.ui.newsession.resolveNewSessionOptions
import sh.kettu.kit.model.AgentOptions
import sh.kettu.kit.model.ConfigOption
import sh.kettu.kit.model.ConfigValue
import sh.kettu.kit.model.HostModelProvider
import sh.kettu.kit.model.PreparedInfo
import sh.kettu.kit.model.ProviderModel
import sh.kettu.kit.model.ProviderProtocol
import sh.kettu.kit.model.SessionProviderView
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.SessionView
import sh.kettu.kit.model.startValues

/** What New session and an open session show and send for the effort that was picked. */
class PickedEffortOptionsTest {

    private fun select(id: String, category: ConfigOption.Category, value: String, vararg values: String) =
        ConfigOption(
            id = id,
            name = id,
            category = category,
            type = "select",
            value = ConfigValue.Text(value),
            choices = values.map { ConfigOption.Choice(value = it, name = it) },
        )

    private fun config(effort: String, vararg levels: String) = listOf(
        select("model", ConfigOption.Category.MODEL, "opus", "opus", "sonnet"),
        select("effort", ConfigOption.Category.THOUGHT_LEVEL, effort, *levels),
    )

    private fun prepared(config: List<ConfigOption>) = SessionSummary(
        id = "p1",
        agentId = "claude-code",
        projectPath = "/work/demo",
        title = "",
        status = SessionStatus.READY,
        prepared = PreparedInfo(config = config, openedAt = 1_000.0),
    )

    private val gateway = HostModelProvider(
        id = "gateway",
        name = "Gateway",
        models = listOf(ProviderModel(id = "sol", reasoning = true, reasoningLevels = listOf("low", "high", "max"))),
    )
    private val sol = SessionProviderView("gateway", "sol", ProviderProtocol.ANTHROPIC)

    private fun List<ConfigOption>.effort() = first { it.id == "effort" }

    @Test
    fun `new session keeps the host's level over the one the model was last seen at`() {
        val lastSeen = select("effort", ConfigOption.Category.THOUGHT_LEVEL, "max", "low", "high", "max")
        val options = resolveNewSessionOptions(
            prepared = prepared(config("high", "low", "high", "max")),
            preparedForKey = "k",
            expectedKey = "k",
            agentId = "claude-code",
            agentOptions = listOf(AgentOptions(agentId = "claude-code", levels = mapOf("opus" to lastSeen))),
            picks = emptyMap(),
        )
        assertEquals("high", options.effort().stringValue)
        assertEquals(ConfigValue.Text("high"), options.startValues(emptyMap())["effort"])
    }

    @Test
    fun `new session takes a level only the provider's model has, before and after the agent is ready`() {
        val own = config("high", "low", "high")
        val picks = mapOf<String, ConfigValue>("effort" to ConfigValue.Text("max"))
        for (ready in listOf(false, true)) {
            val options = resolveNewSessionOptions(
                prepared = if (ready) prepared(own) else null,
                preparedForKey = if (ready) "k" else null,
                expectedKey = "k",
                agentId = "claude-code",
                agentOptions = listOf(AgentOptions(agentId = "claude-code", config = own)),
                picks = picks,
                provider = sol,
                providers = listOf(gateway),
            )
            assertEquals("max", options.effort().stringValue, "ready=$ready")
            assertEquals(ConfigValue.Text("max"), options.startValues(picks)["effort"], "ready=$ready")
        }
    }

    @Test
    fun `new session shows the levels its prepared session reported on the provider's model`() {
        val opus = SessionProviderView("relay", "claude-opus-5-6", ProviderProtocol.ANTHROPIC)
        val relay = HostModelProvider(
            id = "relay",
            name = "Relay",
            models = listOf(ProviderModel(id = opus.model), ProviderModel(id = "house")),
        )
        fun levels(provider: SessionProviderView, on: SessionProviderView?) = resolveNewSessionOptions(
            prepared = on?.let { prepared(config("low", "low", "xhigh")).copy(provider = it) },
            preparedForKey = "k",
            expectedKey = "k",
            agentId = "claude-code",
            agentOptions = listOf(AgentOptions(agentId = "claude-code", config = config("high", "low", "high"))),
            picks = emptyMap(),
            provider = provider,
            providers = listOf(relay),
        ).effort().choices?.map { it.value }

        val house = opus.copy(model = "house")
        assertEquals(listOf("low", "xhigh"), levels(house, on = house))
        // Until it has answered for the model, the name tells.
        assertEquals(listOf("low", "medium", "high", "xhigh", "max"), levels(opus, on = null))
        assertEquals(listOf("low", "medium", "high", "xhigh", "max"), levels(opus, on = house))
    }

    @Test
    fun `an open session on a provider shows the levels it reported`() {
        val state = SessionUiState(
            ref = SessionRef("h1", "s1"),
            sessionView = SessionView(
                id = "s1",
                agentId = "claude-code",
                projectPath = "/work/demo",
                status = SessionStatus.READY,
                title = "Demo",
                config = config("high", "low", "high"),
                provider = sol,
            ),
        )
        fun levels(of: SessionUiState) =
            of.resolvedConfigOptions(listOf(gateway), emptyList()).effort().choices?.map { it.value }

        assertEquals(listOf("low", "high"), levels(state))
        // Another model of the provider was picked and the host has not answered yet.
        val switching = state.copy(
            hasOptimisticProvider = true,
            optimisticProvider = sol,
            sessionView = state.sessionView?.copy(provider = sol.copy(model = "other")),
        )
        assertEquals(listOf("low", "high", "max"), levels(switching))
    }

    @Test
    fun `a handoff to another account passes on the level it shows`() {
        val agents = listOf(AgentOptions(agentId = "claude-code", config = config("high", "low", "high")))
        fun handoff(provider: SessionProviderView?, model: String, staged: Map<String, ConfigValue> = emptyMap()) =
            providerHandoffOptions("claude-code", provider, "model" to model, staged, agents, listOf(gateway))

        // To its own sign-in, with a level that account has.
        assertEquals(
            mapOf<String, ConfigValue>("model" to ConfigValue.Text("sonnet"), "effort" to ConfigValue.Text("high")),
            handoff(null, "sonnet", staged = mapOf("effort" to ConfigValue.Text("max"))),
        )
        // To a provider, which names the model itself, and keeps a level only its model has.
        assertEquals(mapOf<String, ConfigValue>("effort" to ConfigValue.Text("high")), handoff(sol, "sol"))
        assertEquals(
            mapOf<String, ConfigValue>("effort" to ConfigValue.Text("max")),
            handoff(sol, "sol", staged = mapOf("model" to ConfigValue.Text("sonnet"), "effort" to ConfigValue.Text("max"))),
        )
        // The host has not listed the agent's options yet.
        assertEquals(
            mapOf<String, ConfigValue>("model" to ConfigValue.Text("sonnet")),
            providerHandoffOptions("claude-code", null, "model" to "sonnet", emptyMap(), emptyList(), emptyList()),
        )
    }

    @Test
    fun `new session names the agent's own models once it is back on its own account`() {
        fun named(vararg names: String) = select("model", ConfigOption.Category.MODEL, "opus")
            .copy(choices = listOf("opus", "sonnet").zip(names.toList()) { value, name -> ConfigOption.Choice(value, name) })
        fun shown(provider: SessionProviderView?) = resolveNewSessionOptions(
            prepared = prepared(listOf(named("sol", "sol"))),
            preparedForKey = "k",
            expectedKey = "k",
            agentId = "claude-code",
            agentOptions = listOf(AgentOptions(agentId = "claude-code", config = listOf(named("My Opus", "Sonnet")))),
            picks = emptyMap(),
            provider = provider,
            providers = listOf(gateway),
        ).first { it.id == "model" }.choices?.map { it.name }

        assertEquals(listOf("My Opus", "Sonnet"), shown(null))
        assertEquals(listOf("sol", "sol"), shown(sol))
    }
}
