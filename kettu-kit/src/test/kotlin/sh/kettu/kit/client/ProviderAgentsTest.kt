package sh.kettu.kit.client

import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.assertThrows
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.str
import sh.kettu.kit.model.AgentProviderRouting
import sh.kettu.kit.model.HostModelProvider
import sh.kettu.kit.model.ProviderEndpoints
import sh.kettu.kit.model.ProviderModel
import sh.kettu.kit.model.ProviderProtocol
import sh.kettu.kit.model.ProviderRoute

class ProviderAgentsTest {
    /** A host that keeps what each agent uses, and turns requests of `refuses` away. */
    private fun host(agents: Map<String, String>, refuses: Set<String> = emptySet()): FixtureChannel {
        val kept = agents.mapValues { (_, raw) -> KettuJson.parseToJsonElement(raw).jsonArray }.toMutableMap()
        fun refuse(name: String) {
            if (name in refuses) throw HostRpcException("refused", "No")
        }
        fun config(bindings: JsonArray): JsonElement = buildJsonObject { put("bindings", bindings) }
        return FixtureChannel()
            .handle("agentProviders.listAll") {
                refuse("agentProviders.listAll")
                JsonObject(kept.mapValues { (_, bindings) -> config(bindings) })
            }
            .handle("agentProviders.setSelected") { params ->
                val agent = params.str("agentId").orEmpty().also { refuse(it) }
                kept[agent] = params.getValue("selections").jsonArray
                config(kept.getValue(agent))
            }
            .handle("agentProviders.disconnect") { params ->
                val agent = params.str("agentId").orEmpty().also { refuse(it) }
                val left = kept[agent].orEmpty().filter { it.jsonObject.str("providerId") != params.str("providerId") }
                kept[agent] = JsonArray(left)
                config(kept.getValue(agent))
            }
    }

    @Test
    fun `keeps the agent's other providers`() = runTest {
        val own = """[{"providerId":"own","mainModel":"m1","fastModel":"m2","contextWindow":64000}]"""
        val client = HostClient(host(mapOf("codex" to own)))

        val on = client.setProviderForAgents("relay", true, listOf("codex", "pi"))
        assertTrue(on.failures.isEmpty())
        val codex = on.configs.getValue("codex").bindings
        assertEquals(listOf("own", "relay"), codex.map { it.providerId })
        assertEquals("m2", codex.first().fastModel)
        assertEquals(64000, codex.first().contextWindow)
        assertEquals(listOf("relay"), on.configs.getValue("pi").bindings.map { it.providerId })

        val off = client.setProviderForAgents("relay", false, listOf("codex", "pi"))
        assertEquals(listOf("own"), off.configs.getValue("codex").bindings.map { it.providerId })
        assertTrue(off.configs.getValue("pi").bindings.isEmpty())
    }

    @Test
    fun `writes nothing when the lists cannot be read`() = runTest {
        val channel = host(mapOf("codex" to """[{"providerId":"own"}]"""), refuses = setOf("agentProviders.listAll"))
        assertThrows<HostRpcException> { HostClient(channel).setProviderForAgents("relay", true, listOf("codex")) }
        assertEquals(listOf("agentProviders.listAll"), channel.recorded.map { it.method })
    }

    @Test
    fun `names the agents it did not work for`() = runTest {
        val change = HostClient(host(emptyMap(), refuses = setOf("codex")))
            .setProviderForAgents("relay", true, listOf("codex", "pi"))
        assertEquals(setOf("pi"), change.configs.keys)
        assertEquals(mapOf("codex" to "No"), change.failures)
    }

    @Test
    fun `turns conversion on again in place`() = runTest {
        val kept = """[{"providerId":"relay","convert":false},{"providerId":"own"}]"""
        val change = HostClient(host(mapOf("codex" to kept))).setProviderForAgents("relay", true, listOf("codex"))
        val bindings = change.configs.getValue("codex").bindings
        assertEquals(listOf("relay", "own"), bindings.map { it.providerId })
        assertEquals(true, bindings.first().convert)
    }

    @Test
    fun `routes every agent the host does`() {
        fun route(agent: String, endpoints: ProviderEndpoints, model: String? = null) = AgentProviderRouting.resolveRoute(
            agentId = agent,
            provider = HostModelProvider(id = "p", name = "P", endpoints = endpoints),
            model = model?.let { ProviderModel(id = it, enabled = true) },
        )
        val chat = ProviderEndpoints(chat = "https://relay.example.com/v1")
        val anthropic = ProviderEndpoints(anthropic = "https://relay.example.com/anthropic")
        val gemini = ProviderEndpoints(gemini = "https://relay.example.com/v1beta")
        assertEquals(ProviderRoute.Direct(ProviderProtocol.CHAT), route("kimi~work", chat))
        assertEquals(ProviderRoute.Convert(ProviderProtocol.ANTHROPIC, ProviderProtocol.CHAT), route("claude-code", chat))
        assertEquals(ProviderRoute.Convert(ProviderProtocol.CHAT, ProviderProtocol.ANTHROPIC), route("hermes", anthropic))
        assertEquals(ProviderRoute.Convert(ProviderProtocol.CHAT, ProviderProtocol.CHAT), route("glm", chat))
        assertEquals(
            ProviderRoute.Unavailable(ProviderRoute.UnavailableReason.NO_COMPATIBLE_PROTOCOL),
            route("pi", gemini),
        )
        assertEquals(ProviderRoute.Unavailable(ProviderRoute.UnavailableReason.UNSUPPORTED_AGENT), route("cursor", chat))
        assertEquals(
            ProviderRoute.Convert(ProviderProtocol.ANTHROPIC, ProviderProtocol.CHAT),
            route("stakpak", chat, model = "claude-opus"),
        )
        assertFalse(AgentProviderRouting.takesModel("deepseek-chat", "stakpak"))
    }
}
