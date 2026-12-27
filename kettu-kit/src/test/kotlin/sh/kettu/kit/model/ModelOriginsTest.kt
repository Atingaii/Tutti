package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test

/** The cases of [resolveModelOrigins] are those of Kettu's own `provider-model-display.test.ts`. */
class ModelOriginsTest {
    private fun row(source: String, modelId: String, name: String, sourceId: String = source, hint: String = "") =
        ModelOriginItem("$sourceId:$modelId", name, modelId, sourceId, source, hint)

    private fun read(vararg items: ModelOriginItem): List<String> =
        resolveModelOrigins(items.toList()).values.map { it.text }

    @Test
    fun `names the source and the upstream of every model of a gateway with several`() {
        val items = arrayOf(
            row("Magpie", "opencode/deepseek-v4.1-flash", "DeepSeek V4.1 Flash"),
            row("Magpie", "workbuddy/deepseek-v4.1-flash", "DeepSeek V4.1 Flash"),
            row("Magpie", "workbuddy/minimax-m4", "MiniMax-M4"),
            row("Magpie", "auto", "Auto"),
            row("DeepSeek", "deepseek-v4.1-flash", "DeepSeek V4.1 Flash"),
        )
        assertEquals(
            listOf("Magpie · opencode", "Magpie · workbuddy", "Magpie · workbuddy", "Magpie", "DeepSeek"),
            read(*items),
        )
        // A model reads the same whichever others are listed.
        assertEquals(listOf("Magpie · workbuddy", "Magpie", "DeepSeek"), read(*items.drop(2).toTypedArray()))
    }

    @Test
    fun `leaves out the upstream of a source with one`() {
        assertEquals(
            listOf("Fireworks", "Fireworks", "Claude Ultra", "OpenRouter · anthropic", "OpenRouter · z-ai"),
            read(
                row("Fireworks", "accounts/fireworks/models/glm-5", "GLM-5"),
                row("Fireworks", "accounts/fireworks/models/kimi-k3", "Kimi K3"),
                row("Claude Ultra", "claude-opus-5-6", "Opus 5.6", ""),
                row("OpenRouter", "openrouter/anthropic/claude-opus-5.6", "Opus 5.6"),
                row("OpenRouter", "openrouter/z-ai/glm-5", "GLM-5"),
            ),
        )
    }

    @Test
    fun `tells apart models of one name and one upstream or source`() {
        assertEquals(
            listOf(
                "Magpie · qoder/m4-fast", "Magpie · qoder/m4-pro", "Magpie · wb",
                "Proxy · a.example.com", "proxy · b.example.com", "Relay · r1", "Relay · r2",
            ),
            read(
                row("Magpie", "qoder/m4-fast", "MiniMax-M4"),
                row("Magpie", "qoder/m4-pro", "MiniMax-M4"),
                row("Magpie", "wb/m4", "MiniMax-M4"),
                row("Proxy", "glm-5", "GLM-5", "p1", "a.example.com"),
                row("proxy", "glm-5", "GLM-5", "p2", "b.example.com"),
                row("Relay", "glm-5", "GLM-5", "r1", "c.example.com"),
                row("Relay", "glm-5", "GLM-5", "r2", "c.example.com"),
            ),
        )
    }

    private fun provider(id: String, name: String, vararg models: ProviderModel, host: String = "$id.example.com") =
        HostModelProvider(
            id = id, name = name, models = models.toList(), endpoints = ProviderEndpoints(chat = "https://$host/v1"),
        )

    @Test
    fun `a chosen model reads as it does in the menu, also when the menu has left it out`() {
        val magpie = provider(
            "p1", "Magpie",
            ProviderModel(id = "opencode/glm-5"),
            ProviderModel(id = "workbuddy/glm-5", missingUpstream = true),
            ProviderModel(id = "qoder/glm-5", enabled = false),
        )
        assertEquals("Magpie", listOf(magpie).originOf("p1", "opencode/glm-5")?.text)
        assertEquals("Magpie · qoder", listOf(magpie).originOf("p1", "qoder/glm-5")?.text)
        val twin = provider("p2", "Magpie", ProviderModel(id = "glm-5"))
        assertEquals("Magpie · p2.example.com", listOf(magpie, twin).originOf("p2", "glm-5")?.text)
        assertEquals(null, listOf(twin).originOf("p3", "glm-5"))
    }

    private fun choice(value: String, name: String, description: String? = null, modelId: String? = null) =
        ConfigOption.Choice(value = value, name = name, description = description, modelId = modelId)

    @Test
    fun `a gateway in the agent's own settings reads like one added as a provider`() {
        val flash = choice(
            "opencode/deepseek-v4.1-flash[1m]", "DeepSeek V4.1 Flash · opencode", "via magpie",
            modelId = "opencode/deepseek-v4.1-flash[1m]",
        )
        val glm = choice("workbuddy/glm-5.4", "GLM-5.4 · workbuddy (beta)", "Fast · via magpie", "workbuddy/glm-5.4")
        val own = OwnModels(listOf(flash, glm), AgentAccount(kind = "gateway", label = "Gateway"), "Official")
        assertEquals(ModelName("DeepSeek V4.1 Flash", "DeepSeek V4.1 Flash", ""), flash.modelName)
        assertEquals(ModelName("GLM-5.4 (beta)", "GLM-5.4", "beta"), glm.modelName)
        assertEquals(ModelOrigin("Magpie", "opencode"), own.before(flash))
        val origins = resolveModelOrigins(own.items)
        assertEquals(
            listOf("Magpie · opencode · 1M", "Magpie · workbuddy · Beta"),
            listOf(flash, glm).map { own.line(it, origins.getValue(it.value), severalSources = false) },
        )
        assertEquals("opencode/deepseek-v4.1-flash[1m]", own.about(flash))
        assertEquals("workbuddy/glm-5.4 · Fast", own.about(glm))
    }

    @Test
    fun `a gateway is read from its models while the account is not known, and never against it`() {
        val flash = choice("opencode/deepseek-v4.1-flash", "DeepSeek V4.1 Flash · opencode", "via magpie")
        val glm = choice("workbuddy/glm-5.4", "GLM-5.4 · workbuddy", "via magpie")
        val unread = OwnModels(listOf(flash, glm), account = null, fallback = "Official")
        assertEquals("Magpie", unread.sourceName)
        assertEquals(listOf("Magpie · opencode", "Magpie · workbuddy"), listOf(flash, glm).map { unread.before(it)?.text })
        val opus = choice("opus", "Opus 5.6", "For complex work")
        assertEquals("Official", OwnModels(listOf(opus), account = null, fallback = "Official").sourceName)
        assertEquals("Pro", OwnModels(listOf(flash), AgentAccount("account", "Pro"), "Official").sourceName)
        val unnamed = OwnModels(
            listOf(flash, glm).map { it.copy(description = null) }, AgentAccount("gateway", "Gateway"), "Official",
        )
        assertEquals(ModelOrigin("", "opencode"), unnamed.before(flash))
    }

    @Test
    fun `a model of the agent's account needs no origin, and one of its several providers does`() {
        val opus = choice("opus", "Opus 5.6 (1M context)", "For complex work · $5 / $25", "claude-opus-5-6")
        val plan = OwnModels(listOf(opus), AgentAccount("account", "Claude Max", tier = "20x"), "Official")
        assertEquals(null, plan.before(opus))
        assertEquals("Claude Ultra", plan.items.single().sourceName)
        val origin = resolveModelOrigins(plan.items).getValue("opus")
        assertEquals("1M context", plan.line(opus, origin, severalSources = false))
        assertEquals("Claude Ultra · 1M context", plan.line(opus, origin, severalSources = true))
        assertEquals("For complex work", plan.about(opus))

        val several = listOf(
            choice("anthropic/claude-opus-5-6", "Anthropic/Claude Opus 5.6"),
            choice("openrouter/z-ai/glm-5", "OpenRouter/GLM-5"),
        )
        val own = OwnModels(several, null, "Official")
        assertEquals(listOf("Claude Opus 5.6", "GLM-5"), several.map { it.modelName.full })
        assertEquals(listOf("Anthropic", "OpenRouter"), several.map { own.before(it)?.text })
    }
}
