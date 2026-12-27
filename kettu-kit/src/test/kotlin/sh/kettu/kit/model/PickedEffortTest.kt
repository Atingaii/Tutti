package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Test

/** The effort shown and sent is the one picked, whatever a model was last seen at. */
class PickedEffortTest {

    private fun select(id: String, category: ConfigOption.Category, value: String, vararg values: String) =
        ConfigOption(
            id = id,
            name = id,
            category = category,
            type = "select",
            value = ConfigValue.Text(value),
            choices = values.map { ConfigOption.Choice(value = it, name = it) },
        )

    private fun model(value: String, vararg values: String) =
        select("model", ConfigOption.Category.MODEL, value, *values)

    private fun effort(value: String, vararg values: String) =
        select("effort", ConfigOption.Category.THOUGHT_LEVEL, value, *values)

    private fun List<ConfigOption>.level() = firstOrNull { it.category == ConfigOption.Category.THOUGHT_LEVEL }

    private fun pick(id: String, value: String) = mapOf<String, ConfigValue>(id to ConfigValue.Text(value))

    private val gateway = HostModelProvider(
        id = "gateway",
        name = "Gateway",
        models = listOf(
            ProviderModel(id = "sol", reasoning = true, reasoningLevels = listOf("low", "high", "max"), enabled = true),
            ProviderModel(id = "plain", reasoning = false, enabled = true),
        ),
    )

    private fun on(model: String) = SessionProviderView("gateway", model, ProviderProtocol.ANTHROPIC)

    @Test
    fun `the host's answer for the model in use stands over the level it was last seen at`() {
        val config = listOf(model("opus", "opus", "sonnet"), effort("high", "low", "high", "max"))
        val levels = mapOf(
            "opus" to effort("max", "low", "high", "max"),
            "sonnet" to effort("medium", "low", "medium"),
        )

        assertEquals("high", config.showing(emptyMap(), levels).level()?.stringValue)
        assertEquals("high", config.showing(emptyMap(), levels, listOf("opus")).level()?.stringValue)
        assertEquals("high", config.showing(pick("model", "opus"), levels).level()?.stringValue)
        assertEquals("low", config.showing(pick("effort", "low"), levels).level()?.stringValue)
        assertEquals(
            ConfigValue.Text("high"),
            config.showing(emptyMap(), levels).startValues(emptyMap())["effort"],
        )

        // Another model shows the levels it was last seen with until the host answers for it.
        val sonnet = config.showing(pick("model", "sonnet"), levels).level()
        assertEquals(listOf("low", "medium"), sonnet?.choices?.map { it.value })
        assertEquals("medium", sonnet?.stringValue)
        assertNull(config.showing(pick("model", "sonnet"), levels, listOf("sonnet")).level())
    }

    @Test
    fun `a level only the provider's model offers can be picked and is sent`() {
        val config = listOf(model("opus", "opus"), effort("high", "low", "high"))
        val picks = pick("effort", "max")
        fun served(model: String, picks: Map<String, ConfigValue>) =
            config.showing(picks).served(on(model), "claude-code", gateway, null, picks)

        val picked = served("sol", picks)
        assertEquals(listOf("low", "high", "max"), picked.level()?.choices?.map { it.value })
        assertEquals("max", picked.level()?.stringValue)
        assertEquals(ConfigValue.Text("max"), picked.startValues(picks)["effort"])
        assertEquals("high", served("sol", emptyMap()).level()?.stringValue)
        assertNull(served("plain", picks).level())
        assertEquals(config, config.served(null, "claude-code", null, null, picks))

        // Also before the agent's own options are known.
        val alone = emptyList<ConfigOption>().served(on("sol"), "claude-code", gateway, null, picks)
        assertEquals(listOf("max"), alone.map { it.stringValue })
    }

    @Test
    fun `a session shows the levels it reported until another model is picked`() {
        val config = listOf(model("sol", "sol"), effort("high", "low", "high"))
        fun shown(reportedOn: SessionProviderView?, options: List<ConfigOption> = config) =
            options.served(on("sol"), "claude-code", gateway, null, emptyMap(), reportedOn).level()

        assertEquals(listOf("low", "high"), shown(on("sol"))?.choices?.map { it.value })
        assertEquals(listOf("low", "high", "max"), shown(on("plain"))?.choices?.map { it.value })
        assertEquals(listOf("low", "high", "max"), shown(on("sol"), emptyList())?.choices?.map { it.value })
    }

    @Test
    fun `a relay's Claude model has the levels its name stands for`() {
        val all = listOf("low", "medium", "high", "xhigh", "max")
        val usual = listOf("low", "medium", "high", "max")
        fun levels(id: String, listed: List<String>? = null) =
            AgentProviderRouting.effortLevels("claude-code", ProviderModel(id = id, reasoningLevels = listed, enabled = true))

        listOf("claude-opus-5-6", "anthropic/claude-sonnet-5.6", "claude-haiku-5-5", "claude-fable-5-2", "claude-opus-4-7")
            .forEach { assertEquals(all, levels(it), it) }
        listOf("claude-opus-4-6", "claude-haiku-4-5-20251001", "claude-sonnet-4-20250514", "claude-3-5-sonnet-20241022", "sol")
            .forEach { assertEquals(usual, levels(it), it) }
        // What the provider lists goes first.
        assertEquals(listOf("low", "high"), levels("claude-opus-5-6", listOf("low", "high")))
    }

    @Test
    fun `on a provider the agent's own models keep the user's names`() {
        fun named(name: String) = ConfigOption(
            id = "model",
            name = "Model",
            category = ConfigOption.Category.MODEL,
            type = "select",
            value = ConfigValue.Text("opus"),
            choices = listOf(ConfigOption.Choice(value = "opus", name = name)),
        )
        val session = listOf(named("gpt-6.3-astra"))
        val agent = AgentOptions(agentId = "claude-code", config = listOf(named("My Opus")))

        assertEquals(listOf("My Opus"), session.officialModels(agent, onProvider = true).map { it.name })
        assertEquals(listOf("gpt-6.3-astra"), session.officialModels(null, onProvider = true).map { it.name })
        assertEquals(listOf("gpt-6.3-astra"), session.officialModels(agent, onProvider = false).map { it.name })
        assertFalse(session.officialModels(AgentOptions("claude-code"), onProvider = true).isEmpty())
    }
}
