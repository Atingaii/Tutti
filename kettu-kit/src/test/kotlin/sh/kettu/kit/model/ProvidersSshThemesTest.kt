package sh.kettu.kit.model

import kotlinx.coroutines.test.runTest
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.client.HostClient
import sh.kettu.kit.client.setAgentOfficialDisabled
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.str
import kotlin.math.abs

class ProvidersSshThemesTest {

    // ------------------------------------------------------------------------
    // Model Providers (`providers.*` & `agentProviders.*`)
    // ------------------------------------------------------------------------

    @Test
    fun `HostModelProvider decodes full payload with balance, status, and models`() {
        val raw = """
            {
              "id": "prov-deepseek",
              "name": "DeepSeek",
              "icon": "deepseek",
              "kind": "preset",
              "presetId": "deepseek",
              "followPresetUpdates": true,
              "isLocal": false,
              "endpoints": {
                "anthropic": "https://api.deepseek.com/anthropic",
                "chat": "https://api.deepseek.com/v1"
              },
              "authKind": "bearer",
              "headers": {"X-App": "kettu"},
              "key": {"set": true, "last4": "9a1f"},
              "currency": "CNY",
              "balance": {"total": 42.5, "currency": "CNY", "fetchedAt": 1730000000000},
              "status": {"state": "connected", "checkedAt": 1730000000000, "latencyMs": 148.6},
              "models": [
                {
                  "id": "deepseek-chat",
                  "name": "DeepSeek V3",
                  "contextWindow": 128000,
                  "maxOutputTokens": 8192,
                  "reasoning": false,
                  "protocols": ["chat", "anthropic"],
                  "price": {"currency": "CNY", "input": 2.0, "output": 8.0},
                  "enabled": true,
                  "source": "preset"
                },
                {
                  "id": "deepseek-reasoner",
                  "enabled": false,
                  "source": "synced"
                }
              ],
              "createdAt": 1729990000000,
              "updatedAt": 1730000000000
            }
        """.trimIndent()
        val provider = ModelJson.decodeFromJsonElement<HostModelProvider>(KettuJson.parseToJsonElement(raw))
        assertEquals("prov-deepseek", provider.id)
        assertEquals(ProviderKind.PRESET, provider.kind)
        assertEquals(ProviderAuthKind.BEARER, provider.authKind)
        assertEquals(ProviderConnectionState.CONNECTED, provider.status.state)
        assertEquals(149, provider.status.latencyMs)
        assertEquals("api.deepseek.com", provider.endpoints.primaryHost)
        assertEquals(listOf(ProviderProtocol.ANTHROPIC, ProviderProtocol.CHAT), provider.endpoints.availableProtocols)
        assertTrue(provider.key.set)
        assertEquals("9a1f", provider.key.last4)
        assertEquals(1, provider.enabledModelsCount)
        assertEquals("DeepSeek V3", provider.models[0].displayName)
        assertEquals("deepseek-reasoner", provider.models[1].displayName)
        assertEquals("¥42.50", ProviderFormat.balance(provider.balance))
        assertEquals("128K", ProviderFormat.contextTokens(128_000))
        assertEquals("1M", ProviderFormat.contextTokens(1_000_000))
        assertEquals("¥2", ProviderFormat.compactPriceAmount(2.0, "CNY"))
    }

    @Test
    fun `ProviderModel encodes explicit null for contextWindow and price`() {
        val model = ProviderModel(id = "custom-1", enabled = true, source = ProviderModelSource.CUSTOM)
        val encoded = KettuJson.parseToJsonElement(ModelJson.encodeToString(model)) as JsonObject
        assertEquals(JsonNull, encoded["contextWindow"])
        assertEquals(JsonNull, encoded["price"])
        assertEquals("\"custom-1\"", encoded["id"].toString())
    }

    @Test
    fun `ProviderCreateInput, ProviderTestResult and DiscoveredConfigProvider round-trip`() {
        val input = ProviderCreateInput(
            name = "My Proxy",
            endpoints = ProviderEndpoints(chat = "https://proxy.example.com/v1"),
            authKind = ProviderAuthKind.X_API_KEY,
            apiKey = "sk-test",
            models = listOf(ProviderModel(id = "gpt-4.1", contextWindow = 200_000)),
        )
        val json = input.toJson()
        assertEquals("\"My Proxy\"", json["name"].toString())
        assertEquals("\"x-api-key\"", json["authKind"].toString())
        assertEquals("\"sk-test\"", json["apiKey"].toString())

        val testResult = ModelJson.decodeFromJsonElement<ProviderTestResult>(
            KettuJson.parseToJsonElement(
                """{"outcome":"ok","isLocal":false,"latencyMs":92.4,"models":[{"id":"m1","name":"Model 1"}]}""",
            ),
        )
        assertEquals(ProviderTestOutcome.OK, testResult.outcome)
        assertEquals(92, testResult.latencyMs)
        assertEquals(1, testResult.models.size)

        val discovered = ModelJson.decodeFromJsonElement<DiscoveredConfigProvider>(
            KettuJson.parseToJsonElement(
                """{"id":"disc-1","agentId":"claude-code","protocol":"anthropic","baseUrl":"https://api.example.com","keyFound":true,"keyLast4":"7788"}""",
            ),
        )
        assertEquals(ProviderProtocol.ANTHROPIC, discovered.protocolKind)
        assertEquals("claude-code", discovered.effectiveHarnessId)
        assertEquals("https://api.example.com", discovered.effectiveHostLabel)
    }

    @Test
    fun `SessionSummary, SessionView, AgentProvidersConfig, and HostEventMessage decode provider fields`() {
        val summary = ModelJson.decodeFromJsonElement<SessionSummary>(
            KettuJson.parseToJsonElement(
                """
                {
                  "id": "s1",
                  "agentId": "codex",
                  "projectPath": "/tmp/p",
                  "status": "ready",
                  "model": "gpt-6.3-astra",
                  "provider": {"providerId": "prov_magpie", "model": "gpt-6.3-astra", "protocol": "responses"}
                }
                """.trimIndent(),
            ),
        )
        assertEquals("prov_magpie", summary.provider?.providerId)
        assertEquals("gpt-6.3-astra", summary.provider?.model)
        assertEquals(ProviderProtocol.RESPONSES, summary.provider?.protocol)

        val view = ModelJson.decodeFromJsonElement<SessionView>(
            KettuJson.parseToJsonElement(
                """
                {
                  "id": "s1",
                  "agentId": "codex",
                  "projectPath": "/tmp/p",
                  "status": "running",
                  "provider": {"providerId": "prov_magpie", "model": "gpt-6.3-astra", "protocol": "responses"},
                  "pendingProvider": {
                    "provider": {"providerId": "prov_deepseek", "model": "deepseek-chat", "protocol": "chat"},
                    "sameProtocol": true
                  }
                }
                """.trimIndent(),
            ),
        )
        assertEquals("prov_magpie", view.provider?.providerId)
        assertEquals("prov_deepseek", view.pendingProvider?.provider?.providerId)
        assertEquals(true, view.pendingProvider?.sameProtocol)

        val cfg = ModelJson.decodeFromJsonElement<AgentProvidersConfig>(
            KettuJson.parseToJsonElement(
                """
                {
                  "bindings": [{"providerId": "prov_magpie", "convert": true}],
                  "defaultSelection": {"kind": "provider", "providerId": "prov_magpie", "model": "gpt-6.3-astra"}
                }
                """.trimIndent(),
            ),
        )
        assertEquals(1, cfg.bindings.size)
        assertEquals("", cfg.bindings[0].mainModel)
        assertEquals(true, cfg.bindings[0].convert)
        assertTrue(cfg.defaultSelection?.isProvider == true)
        assertEquals("gpt-6.3-astra", cfg.defaultSelection?.model)

        assertEquals(
            HostEventMessage.ProvidersChanged,
            HostEventMessage.fromJson(KettuJson.parseToJsonElement("""{"type":"providers.changed"}""")),
        )
        assertEquals(
            HostEventMessage.AgentProvidersChanged("codex"),
            HostEventMessage.fromJson(
                KettuJson.parseToJsonElement("""{"type":"agentProviders.changed","agentId":"codex"}"""),
            ),
        )
        assertEquals(JsonNull, SessionProviderArg.Official.toJsonElement())
    }

    @Test
    fun `AgentProviderRouting resolves routes, switch classification, decision policy, and effort`() {
        val magpie = HostModelProvider(
            id = "prov_magpie",
            name = "Magpie",
            endpoints = ProviderEndpoints(responses = "http://127.0.0.1:8317/v1"),
            models = listOf(
                ProviderModel(id = "gpt-6.3-astra", contextWindow = 200_000, enabled = true, source = ProviderModelSource.SYNCED),
                ProviderModel(id = "fast-no-think", reasoning = false, enabled = true, source = ProviderModelSource.CUSTOM),
                ProviderModel(id = "custom-tiers", reasoning = true, reasoningLevels = listOf("low", "high"), enabled = true),
            ),
        )
        val chatOnly = HostModelProvider(
            id = "prov_chat",
            name = "ChatOnly",
            endpoints = ProviderEndpoints(chat = "https://api.example.com/v1"),
        )

        assertEquals(
            ProviderRoute.Direct(ProviderProtocol.RESPONSES),
            AgentProviderRouting.resolveRoute("codex", magpie),
        )
        assertEquals(
            ProviderRoute.Convert(ProviderProtocol.RESPONSES, ProviderProtocol.CHAT),
            AgentProviderRouting.resolveRoute("codex", chatOnly),
        )
        assertEquals(
            ProviderRoute.Unavailable(ProviderRoute.UnavailableReason.CONVERSION_DISABLED),
            AgentProviderRouting.resolveRoute(
                "codex",
                chatOnly,
                binding = AgentProviderBinding(providerId = "prov_chat", convert = false),
            ),
        )

        val provTarget = SessionProviderTarget.Provider("prov_magpie", ProviderProtocol.RESPONSES, "gpt-6.3-astra")
        val otherProv = SessionProviderTarget.Provider("prov_chat", ProviderProtocol.CHAT, "deepseek-chat")
        assertEquals(
            ProviderSwitchMode.InPlace,
            AgentProviderRouting.classifySwitch("codex", hasTurns = false, current = provTarget, next = SessionProviderTarget.Official),
        )
        assertEquals(
            ProviderSwitchMode.Handoff(ProviderHandoffReason.OFFICIAL_BOUNDARY),
            AgentProviderRouting.classifySwitch("codex", hasTurns = true, current = provTarget, next = SessionProviderTarget.Official),
        )
        assertEquals(
            ProviderSwitchMode.SameProtocol,
            AgentProviderRouting.classifySwitch("opencode", hasTurns = true, current = provTarget, next = SessionProviderTarget.Official),
        )
        assertEquals(
            ProviderSwitchMode.SameProtocol,
            AgentProviderRouting.classifySwitch("codex", hasTurns = true, current = SessionProviderTarget.Official, next = provTarget),
        )
        assertEquals(
            ProviderSwitchMode.SameProtocol,
            AgentProviderRouting.classifySwitch("codex", hasTurns = true, current = provTarget, next = otherProv),
        )
        assertEquals(
            ProviderSelectionDecision.BlockHandoff(ProviderHandoffReason.OFFICIAL_BOUNDARY),
            AgentProviderRouting.decideSelection(
                turnBusy = true,
                sessionProvider = SessionProviderView("prov_magpie", "gpt-6.3-astra", ProviderProtocol.RESPONSES),
                nextProvider = null,
                mode = ProviderSwitchMode.Handoff(ProviderHandoffReason.OFFICIAL_BOUNDARY),
            ),
        )

        val codexEffort = AgentProviderRouting.resolveEffortOption(
            agentId = "codex",
            providerView = SessionProviderView("prov_magpie", "gpt-6.3-astra", ProviderProtocol.RESPONSES),
            providerRecord = magpie,
        )
        assertEquals("reasoning_effort", codexEffort?.id)
        assertEquals(listOf("low", "medium", "high", "xhigh"), codexEffort?.choices?.map { it.value })

        val customEffort = AgentProviderRouting.resolveEffortOption(
            agentId = "codex",
            providerView = SessionProviderView("prov_magpie", "custom-tiers", ProviderProtocol.RESPONSES),
            providerRecord = magpie,
            pickedValue = "xhigh",
        )
        assertEquals(listOf("low", "high"), customEffort?.choices?.map { it.value })
        assertEquals("high", customEffort?.stringValue)

        val noThinkEffort = AgentProviderRouting.resolveEffortOption(
            agentId = "codex",
            providerView = SessionProviderView("prov_magpie", "fast-no-think", ProviderProtocol.RESPONSES),
            providerRecord = magpie,
        )
        assertNull(noThinkEffort)

        val encoded = AgentProviderRouting.encodeProviderModelChoice("prov/a", "gpt-6.3-astra")
        val decoded = AgentProviderRouting.decodeProviderModelChoice(encoded)
        assertEquals("prov/a" to "gpt-6.3-astra", decoded)
    }

    @Test
    fun `AgentProviderRouting aligns Pi custom provider thinking levels with desktop`() {
        val piProvider = HostModelProvider(
            id = "prov_relay",
            name = "Relay",
            endpoints = ProviderEndpoints(anthropic = "https://relay.example.com/anthropic"),
            models = listOf(
                ProviderModel(id = "relay-unspecified", reasoning = null, enabled = true),
                ProviderModel(id = "relay-reasoning", reasoning = true, enabled = true),
                ProviderModel(id = "relay-no-think", reasoning = false, enabled = true),
                ProviderModel(
                    id = "relay-max-tiers",
                    reasoning = true,
                    reasoningLevels = listOf("low", "high", "max"),
                    enabled = true,
                ),
                ProviderModel(
                    id = "relay-full-tiers",
                    reasoning = null,
                    reasoningLevels = listOf("none", "low", "xhigh", "max"),
                    enabled = true,
                ),
                ProviderModel(
                    id = "relay-unknown-tiers",
                    reasoning = null,
                    reasoningLevels = listOf("unsupported"),
                    enabled = true,
                ),
            ),
        )
        val expectedDefaults = listOf("off", "minimal", "low", "medium", "high")

        // reasoning == null falls back to Pi default levels (off..high)
        assertEquals(
            expectedDefaults,
            AgentProviderRouting.effortLevels("pi", piProvider.models[0]),
        )
        assertEquals(
            expectedDefaults,
            AgentProviderRouting.effortLevels("pi", null),
        )
        val unspecifiedOption = AgentProviderRouting.resolveEffortOption(
            agentId = "pi",
            providerView = SessionProviderView("prov_relay", "relay-unspecified", ProviderProtocol.ANTHROPIC),
            providerRecord = piProvider,
        )
        assertEquals("thought_level", unspecifiedOption?.id)
        assertEquals("Thinking", unspecifiedOption?.name)
        assertEquals("medium", unspecifiedOption?.stringValue)
        assertEquals(expectedDefaults, unspecifiedOption?.choices?.map { it.value })
        assertEquals("Thinking: minimal", unspecifiedOption?.choices?.get(1)?.name)

        // reasoning == true resolves to Pi default levels (off..high)
        assertEquals(
            expectedDefaults,
            AgentProviderRouting.effortLevels("pi", piProvider.models[1]),
        )
        val reasoningOption = AgentProviderRouting.resolveEffortOption(
            agentId = "pi~custom",
            providerView = SessionProviderView("prov_relay", "relay-reasoning", ProviderProtocol.ANTHROPIC),
            providerRecord = piProvider,
        )
        assertEquals(expectedDefaults, reasoningOption?.choices?.map { it.value })
        assertEquals("medium", reasoningOption?.stringValue)

        // reasoning == false returns empty levels and null effort option
        assertEquals(
            emptyList<String>(),
            AgentProviderRouting.effortLevels("pi", piProvider.models[2]),
        )
        val usableCached = ConfigOption(
            id = "thought_level",
            name = "Thinking",
            category = ConfigOption.Category.THOUGHT_LEVEL,
            type = "select",
            value = ConfigValue.Text("high"),
            choices = listOf(
                ConfigOption.Choice("off", "Thinking: off"),
                ConfigOption.Choice("low", "Thinking: low"),
                ConfigOption.Choice("high", "Thinking: high"),
            ),
        )
        assertNull(
            AgentProviderRouting.resolveEffortOption(
                agentId = "pi",
                providerView = SessionProviderView("prov_relay", "relay-no-think", ProviderProtocol.ANTHROPIC),
                providerRecord = piProvider,
                knownLevels = mapOf("relay-no-think" to usableCached),
                fallbackOption = usableCached,
            ),
        )

        // Explicit reasoningLevels preserve max without remapping to xhigh, and remap none -> off
        assertEquals(
            listOf("low", "high", "max"),
            AgentProviderRouting.effortLevels("pi", piProvider.models[3]),
        )
        val maxTierOption = AgentProviderRouting.resolveEffortOption(
            agentId = "pi",
            providerView = SessionProviderView("prov_relay", "relay-max-tiers", ProviderProtocol.ANTHROPIC),
            providerRecord = piProvider,
            pickedValue = "max",
        )
        assertEquals(listOf("low", "high", "max"), maxTierOption?.choices?.map { it.value })
        assertEquals("max", maxTierOption?.stringValue)

        assertEquals(
            listOf("off", "low", "xhigh", "max"),
            AgentProviderRouting.effortLevels("pi", piProvider.models[4]),
        )
        val fullTierOption = AgentProviderRouting.resolveEffortOption(
            agentId = "pi",
            providerView = SessionProviderView("prov_relay", "relay-full-tiers", ProviderProtocol.ANTHROPIC),
            providerRecord = piProvider,
            pickedValue = "xhigh",
        )
        assertEquals(listOf("off", "low", "xhigh", "max"), fullTierOption?.choices?.map { it.value })
        assertEquals("xhigh", fullTierOption?.stringValue)

        // Unrecognized reasoningLevels fall back to Pi defaults
        assertEquals(
            expectedDefaults,
            AgentProviderRouting.effortLevels("pi", piProvider.models[5]),
        )
    }

    @Test
    fun `keeps Codex's modes above the levels a provider lists`() {
        val listed = listOf("low", "medium", "high", "xhigh", "max")
        val own = listed + listOf("ultra", "persistent")
        fun levels(marks: String = "", list: List<String> = listed, known: List<String> = own): List<String>? {
            val levels = list.joinToString { "\"$it\"" }
            val model = ModelJson.decodeFromJsonElement<ProviderModel>(
                KettuJson.parseToJsonElement(
                    """{"id":"gpt","enabled":true,"source":"synced","reasoning":true,"reasoningLevels":[$levels]$marks}""",
                ),
            )
            val option = ConfigOption(
                id = "reasoning_effort",
                name = "Reasoning effort",
                category = ConfigOption.Category.THOUGHT_LEVEL,
                type = "select",
                value = ConfigValue.Text("medium"),
                choices = known.map { ConfigOption.Choice(it, it) },
            )
            return AgentProviderRouting.resolveEffortOption(
                agentId = "codex",
                providerView = SessionProviderView("relay", "gpt", ProviderProtocol.RESPONSES),
                providerRecord = HostModelProvider(
                    id = "relay",
                    name = "Relay",
                    endpoints = ProviderEndpoints(responses = "https://relay.example.com/v1"),
                    models = listOf(model),
                ),
                knownLevels = if (known.isEmpty()) emptyMap() else mapOf("gpt" to option),
            )?.choices?.map { it.value }
        }

        assertEquals(own, levels())
        assertEquals(own, levels(""","userModified":true,"onlyTicked":true"""))
        assertEquals(own, levels(""","userModified":true,"edits":{"name":true}"""))
        // Levels the user set, a list that ends below them, and a model Codex does not know.
        assertEquals(listed, levels(""","userModified":true,"edits":{"reasoning":true}"""))
        assertEquals(listed, levels(""","userModified":true,"edits":{"reasoning":"maybe"}"""))
        assertEquals(listed, levels(""","userModified":true"""))
        assertEquals(listOf("low", "high"), levels(list = listOf("low", "high")))
        assertEquals(listed, levels(known = emptyList()))
    }

    @Test
    fun `leaves out a length Codex does not go by`() {
        fun length(agentId: String, marks: String = ""): Int? = ModelJson.decodeFromJsonElement<ProviderModel>(
            KettuJson.parseToJsonElement("""{"id":"gpt","source":"synced","contextWindow":1050000$marks}"""),
        ).contextWindow(agentId)

        assertEquals(null, length("codex~work", ""","codexKeepsWindow":true"""))
        assertEquals(1_050_000, length("claude-code", ""","codexKeepsWindow":true"""))
        assertEquals(1_050_000, length("codex"))
    }

    @Test
    fun `AgentProviderRouting ignores degenerate cached knownLevels and fallbackOption choices`() {
        val piProvider = HostModelProvider(
            id = "prov_relay",
            name = "Relay",
            endpoints = ProviderEndpoints(anthropic = "https://relay.example.com/anthropic"),
            models = listOf(
                ProviderModel(id = "relay-model", reasoning = null, enabled = true),
            ),
        )
        val providerView = SessionProviderView("prov_relay", "relay-model", ProviderProtocol.ANTHROPIC)
        val expectedDefaults = listOf("off", "minimal", "low", "medium", "high")

        val degenerateOff = ConfigOption(
            id = "thought_level",
            name = "Thinking",
            category = ConfigOption.Category.THOUGHT_LEVEL,
            type = "select",
            value = ConfigValue.Text("off"),
            choices = listOf(ConfigOption.Choice("off", "Thinking: off")),
        )
        val degenerateNone = ConfigOption(
            id = "thought_level",
            name = "Thinking",
            category = ConfigOption.Category.THOUGHT_LEVEL,
            type = "select",
            value = ConfigValue.Text("none"),
            choices = listOf(
                ConfigOption.Choice(" NONE ", "None"),
                ConfigOption.Choice("Default", "Default"),
                ConfigOption.Choice("", "Empty"),
            ),
        )
        val nonSelectOption = ConfigOption(
            id = "thought_level",
            name = "Thinking",
            category = ConfigOption.Category.THOUGHT_LEVEL,
            type = "boolean",
            value = ConfigValue.Bool(true),
            choices = listOf(ConfigOption.Choice("high", "High")),
        )
        val usableCached = ConfigOption(
            id = "thought_level",
            name = "Thinking",
            category = ConfigOption.Category.THOUGHT_LEVEL,
            type = "select",
            value = ConfigValue.Text("high"),
            choices = listOf(
                ConfigOption.Choice("off", "Thinking: off"),
                ConfigOption.Choice("low", "Thinking: low"),
                ConfigOption.Choice("high", "Thinking: high"),
            ),
        )

        assertFalse(AgentProviderRouting.hasUsableEffortChoices(null))
        assertFalse(AgentProviderRouting.hasUsableEffortChoices(degenerateOff))
        assertFalse(AgentProviderRouting.hasUsableEffortChoices(degenerateNone))
        assertFalse(AgentProviderRouting.hasUsableEffortChoices(nonSelectOption))
        assertTrue(AgentProviderRouting.hasUsableEffortChoices(usableCached))

        // Degenerate cached ["off"] and degenerate fallbackOption are ignored; defaults to medium
        val resolvedFromDegenerateOff = AgentProviderRouting.resolveEffortOption(
            agentId = "pi",
            providerView = providerView,
            providerRecord = piProvider,
            knownLevels = mapOf("relay-model" to degenerateOff),
            fallbackOption = degenerateOff,
        )
        assertEquals(expectedDefaults, resolvedFromDegenerateOff?.choices?.map { it.value })
        assertEquals("medium", resolvedFromDegenerateOff?.stringValue)

        // Degenerate cached [" NONE ", "Default", ""] is ignored
        val resolvedFromDegenerateNone = AgentProviderRouting.resolveEffortOption(
            agentId = "pi",
            providerView = providerView,
            providerRecord = piProvider,
            knownLevels = mapOf("relay-model" to degenerateNone),
        )
        assertEquals(expectedDefaults, resolvedFromDegenerateNone?.choices?.map { it.value })
        assertEquals("medium", resolvedFromDegenerateNone?.stringValue)

        // Explicit pickedValue is still respected when fallbackOption is degenerate
        val resolvedWithExplicitPick = AgentProviderRouting.resolveEffortOption(
            agentId = "pi",
            providerView = providerView,
            providerRecord = piProvider,
            knownLevels = mapOf("relay-model" to degenerateOff),
            fallbackOption = degenerateOff,
            pickedValue = "off",
        )
        assertEquals(expectedDefaults, resolvedWithExplicitPick?.choices?.map { it.value })
        assertEquals("off", resolvedWithExplicitPick?.stringValue)

        // Usable fallbackOption value carries over into synthesized levels
        val resolvedWithUsableFallback = AgentProviderRouting.resolveEffortOption(
            agentId = "pi",
            providerView = providerView,
            providerRecord = piProvider,
            knownLevels = mapOf("relay-model" to degenerateOff),
            fallbackOption = usableCached,
        )
        assertEquals(expectedDefaults, resolvedWithUsableFallback?.choices?.map { it.value })
        assertEquals("high", resolvedWithUsableFallback?.stringValue)

        // Usable cached knownLevels is reused when model declares no explicit reasoningLevels
        val resolvedFromUsableCache = AgentProviderRouting.resolveEffortOption(
            agentId = "pi",
            providerView = providerView,
            providerRecord = piProvider,
            knownLevels = mapOf("relay-model" to usableCached),
        )
        assertEquals(listOf("off", "low", "high"), resolvedFromUsableCache?.choices?.map { it.value })
        assertEquals("high", resolvedFromUsableCache?.stringValue)
    }

    @Test
    fun `AgentProvidersConfig decodes and encodes officialDisabled with backward compatibility`() {
        val legacy = ModelJson.decodeFromJsonElement<AgentProvidersConfig>(
            KettuJson.parseToJsonElement("""{"bindings":[{"providerId":"prov_1"}]}"""),
        )
        assertNull(legacy.officialDisabled)
        assertFalse(legacy.isOfficialDisabled)

        val disabledFalse = ModelJson.decodeFromJsonElement<AgentProvidersConfig>(
            KettuJson.parseToJsonElement("""{"bindings":[],"officialDisabled":false}"""),
        )
        assertEquals(false, disabledFalse.officialDisabled)
        assertFalse(disabledFalse.isOfficialDisabled)

        val disabledTrue = ModelJson.decodeFromJsonElement<AgentProvidersConfig>(
            KettuJson.parseToJsonElement(
                """
                {
                  "bindings": [{"providerId": "prov_deepseek", "mainModel": "deepseek-chat"}],
                  "defaultSelection": {"kind": "provider", "providerId": "prov_deepseek", "model": "deepseek-chat"},
                  "officialDisabled": true
                }
                """.trimIndent(),
            ),
        )
        assertEquals(true, disabledTrue.officialDisabled)
        assertTrue(disabledTrue.isOfficialDisabled)
        assertEquals("prov_deepseek", disabledTrue.bindings.single().providerId)
        assertEquals("deepseek-chat", disabledTrue.defaultSelection?.model)

        val reencoded = KettuJson.parseToJsonElement(ModelJson.encodeToString(disabledTrue)) as JsonObject
        assertEquals(true, reencoded.bool("officialDisabled"))
        val roundTripped = ModelJson.decodeFromJsonElement<AgentProvidersConfig>(reencoded)
        assertEquals(disabledTrue, roundTripped)
        assertTrue(roundTripped.isOfficialDisabled)
    }

    @Test
    fun `HostClient setAgentOfficialDisabled sends agentProviders setOfficialDisabled and handles legacy hosts`() = runTest {
        val channel = FixtureChannel()
        val client = HostClient(channel)

        channel.respondJson(
            "agentProviders.setOfficialDisabled",
            """
            {
              "bindings": [{"providerId": "prov_deepseek", "mainModel": "deepseek-chat"}],
              "defaultSelection": {"kind": "provider", "providerId": "prov_deepseek", "model": "deepseek-chat"},
              "officialDisabled": true
            }
            """.trimIndent(),
        )
        val disabledCfg = client.setAgentOfficialDisabled("claude-code", true)
        assertNotNull(disabledCfg)
        assertTrue(disabledCfg!!.isOfficialDisabled)
        assertEquals("prov_deepseek", disabledCfg.defaultSelection?.providerId)
        assertEquals("agentProviders.setOfficialDisabled", channel.lastRequest?.method)
        assertEquals("claude-code", channel.lastRequest?.params?.str("agentId"))
        assertEquals(true, channel.lastRequest?.params?.bool("disabled"))

        channel.respondJson(
            "agentProviders.setOfficialDisabled",
            """
            {
              "bindings": [{"providerId": "prov_deepseek", "mainModel": "deepseek-chat"}]
            }
            """.trimIndent(),
        )
        val reenabledCfg = client.setAgentOfficialDisabled("claude-code", false)
        assertNotNull(reenabledCfg)
        assertFalse(reenabledCfg!!.isOfficialDisabled)
        assertEquals(false, channel.lastRequest?.params?.bool("disabled"))

        channel.fail("agentProviders.setOfficialDisabled", "method_not_found")
        val legacyResult = client.setAgentOfficialDisabled("claude-code", true)
        assertNull(legacyResult)
    }

    // ------------------------------------------------------------------------
    // Managed SSH Vault (`sshVault.*` & `ssh.*`)
    // ------------------------------------------------------------------------

    @Test
    fun `SshVaultFullSnapshot decodes active servers, credentials, host keys, and tombstones`() {
        val raw = """
            {
              "enabled": true,
              "plainTextSecrets": false,
              "servers": [
                {
                  "id": "srv-1",
                  "alias": "prod-web-1",
                  "host": "10.0.1.15",
                  "port": 2222,
                  "username": "deploy",
                  "groups": ["prod", "eu"],
                  "tier": "production",
                  "note": "Primary web node",
                  "credentialId": "cred-1",
                  "hostKey": {"algorithm": "ssh-ed25519", "fingerprint": "SHA256:abc123", "verifiedAt": 1730000000000}
                },
                {
                  "id": "srv-deleted",
                  "alias": "old-box",
                  "host": "10.0.1.99",
                  "username": "root",
                  "deletedAt": 1730000001000
                }
              ],
              "credentials": [
                {
                  "id": "cred-1",
                  "name": "Prod Ed25519",
                  "authType": "managed_key",
                  "keyAlgorithm": "ssh-ed25519",
                  "keyFingerprint": "SHA256:key999",
                  "hasPassphrase": true
                }
              ]
            }
        """.trimIndent()
        val snap = ModelJson.decodeFromJsonElement<SshVaultFullSnapshot>(KettuJson.parseToJsonElement(raw))
        assertTrue(snap.enabled)
        assertEquals(1, snap.activeServers.size)
        val srv = snap.activeServers.first()
        assertEquals("deploy@10.0.1.15:2222", srv.endpoint)
        assertEquals(SshServerTier.PRODUCTION, srv.tier)
        assertEquals("SHA256:abc123", srv.hostKey?.fingerprint)
        assertEquals(1, snap.activeCredentials.size)
        assertEquals(SshAuthType.MANAGED_KEY, snap.activeCredentials.first().authType)

        val upsertJson = SshServerUpsertInput(
            alias = "staging",
            host = "staging.internal",
            username = "ops",
            jumpServerId = null,
            credentialId = "cred-1",
        ).toJson()
        assertEquals(JsonNull, upsertJson["jumpServerId"])
        assertEquals("\"cred-1\"", upsertJson["credentialId"].toString())
    }

    @Test
    fun `SshProbeResult and SshAuditRecord decode mismatch, latency and exitCodes`() {
        val probe = ModelJson.decodeFromJsonElement<SshProbeResult>(
            KettuJson.parseToJsonElement(
                """
                {
                  "serverId": "srv-1",
                  "alias": "prod-web-1",
                  "host": "10.0.1.15",
                  "port": 22,
                  "username": "deploy",
                  "status": "mismatch",
                  "algorithm": "ssh-ed25519",
                  "fingerprint": "SHA256:newfp",
                  "expectedAlgorithm": "ssh-ed25519",
                  "expectedFingerprint": "SHA256:oldfp",
                  "latencyMs": 31.7
                }
                """.trimIndent(),
            ),
        )
        assertEquals(SshProbeStatus.MISMATCH, probe.status)
        assertEquals(32, probe.latencyMs)
        assertEquals("SHA256:oldfp", probe.expectedFingerprint)
        assertEquals("SHA256:newfp", probe.fingerprint)

        val audit = ModelJson.decodeFromJsonElement<SshAuditRecord>(
            KettuJson.parseToJsonElement(
                """
                {
                  "id": "aud-1",
                  "timestamp": 1730000000000,
                  "action": "exec",
                  "servers": ["prod-web-1"],
                  "tier": "production",
                  "command": "systemctl status nginx",
                  "exitCodes": {"prod-web-1": 0, "prod-web-2": null},
                  "ok": true
                }
                """.trimIndent(),
            ),
        )
        assertEquals(SshAuditAction.EXEC, audit.action)
        assertEquals(0, audit.exitCodes?.get("prod-web-1"))
        assertNull(audit.exitCodes?.get("prod-web-2"))
    }

    // ------------------------------------------------------------------------
    // Dynamic Themes (`themes.*`) & CSS Color Parser
    // ------------------------------------------------------------------------

    @Test
    fun `KettuThemeVariant resolves desktop fallback inheritance order`() {
        val variant = KettuThemeVariant(
            colors = mapOf(
                "bg-surface" to "#faf9f5",
                "border-default" to "#d0cec7",
                "attention" to "#3c85e9",
                "success" to "#16a34a",
                "danger" to "#dc2626",
                "text-primary" to "#171717",
            ),
        )
        val resolved = variant.resolvedColors()
        assertEquals("#faf9f5", resolved["primary-foreground"])
        assertEquals("#faf9f5", resolved["bg-raised"])
        assertEquals("#d0cec7", resolved["track"])
        assertEquals("#3c85e9", resolved["control-on"])
        assertEquals("#3c85e9", resolved["switch-on"])
        assertEquals("#3c85e9", resolved["send"])
        assertEquals("#16a34a", resolved["code-success"])
        assertEquals("#dc2626", resolved["code-danger"])
        assertEquals("#171717", resolved["code-inline"])
    }

    @Test
    fun `ThemeColorRGBA parses hex, rgb, hsl, oklch, oklab and transparent accurately`() {
        val hex3 = ThemeColorRGBA.parse("#f0a")
        assertNotNull(hex3)
        assertEquals(1.0, hex3!!.r, 1e-3)
        assertEquals(0.0, hex3.g, 1e-3)
        assertEquals(0xAA / 255.0, hex3.b, 1e-3)
        assertEquals(1.0, hex3.a, 1e-3)

        val hex8 = ThemeColorRGBA.parse("#3C85E980")
        assertNotNull(hex8)
        assertEquals(0x3C / 255.0, hex8!!.r, 1e-3)
        assertEquals(0x85 / 255.0, hex8.g, 1e-3)
        assertEquals(0xE9 / 255.0, hex8.b, 1e-3)
        assertEquals(0x80 / 255.0, hex8.a, 1e-3)

        val rgbModern = ThemeColorRGBA.parse("rgb(60 133 233 / 50%)")
        assertNotNull(rgbModern)
        assertEquals(60.0 / 255.0, rgbModern!!.r, 1e-3)
        assertEquals(0.5, rgbModern.a, 1e-3)

        val hslRed = ThemeColorRGBA.parse("hsl(0deg 100% 50%)")
        assertNotNull(hslRed)
        assertEquals(1.0, hslRed!!.r, 1e-3)
        assertEquals(0.0, hslRed.g, 1e-3)
        assertEquals(0.0, hslRed.b, 1e-3)

        val oklchWhite = ThemeColorRGBA.parse("oklch(1 0 0)")
        assertNotNull(oklchWhite)
        assertTrue(abs(oklchWhite!!.r - 1.0) < 1e-2)
        assertTrue(abs(oklchWhite.g - 1.0) < 1e-2)
        assertTrue(abs(oklchWhite.b - 1.0) < 1e-2)

        val oklabBlack = ThemeColorRGBA.parse("oklab(0 0 0 / 0.75)")
        assertNotNull(oklabBlack)
        assertEquals(0.0, oklabBlack!!.r, 1e-3)
        assertEquals(0.75, oklabBlack.a, 1e-3)

        val transparent = ThemeColorRGBA.parse("transparent")
        assertNotNull(transparent)
        assertEquals(0.0, transparent!!.a, 1e-6)

        assertNull(ThemeColorRGBA.parse("not-a-color"))
        assertNull(ThemeColorRGBA.parse("rgb(1, 2, 3 / 0.5)"))
    }

    @Test
    fun `HostThemes, MarketThemeSummary and ThemeInstallResponse decode cleanly`() {
        val hostThemes = ModelJson.decodeFromJsonElement<HostThemes>(
            KettuJson.parseToJsonElement(
                """
                {
                  "installed": [
                    {
                      "id": "catppuccin",
                      "theme": {
                        "kettuTheme": 2,
                        "name": "Catppuccin",
                        "author": "Catppuccin",
                        "version": "2.0.0",
                        "dark": { "colors": { "bg-app": "#1e1e2e", "text-primary": "#cdd6f4" } }
                      },
                      "marketplace": { "listingId": "listing-catppuccin", "version": "2.0.0" },
                      "hasCss": true,
                      "assets": ["assets/bg.png"]
                    }
                  ],
                  "failed": [
                    { "id": "broken-theme", "failure": { "code": "invalid", "error": { "code": "not-json", "file": "broken.json", "line": 4 } } }
                  ],
                  "failedPlugins": [
                    {
                      "id": "plugin:acme-pack:neon",
                      "plugin": { "id": "acme-pack", "title": "Acme Pack" },
                      "failure": { "code": "invalid", "error": { "code": "missing-asset", "asset": "assets/bg.png" } }
                    }
                  ]
                }
                """.trimIndent(),
            ),
        )
        assertEquals(1, hostThemes.installed.size)
        val installed = hostThemes.installed.first()
        assertEquals("catppuccin", installed.id)
        assertEquals("listing-catppuccin", installed.marketplace?.listingId)
        assertEquals(true, installed.hasCss)
        assertEquals(listOf("assets/bg.png"), installed.assets)
        assertEquals(KettuThemeMode.DARK, installed.theme.pinnedMode)
        assertEquals(1, hostThemes.failed.size)
        assertEquals("broken-theme", hostThemes.failed.first().id)
        assertEquals(1, hostThemes.failedPlugins.size)
        assertEquals("acme-pack", hostThemes.failedPlugins.first().plugin.id)

        val summary = ModelJson.decodeFromJsonElement<MarketThemeSummary>(
            KettuJson.parseToJsonElement(
                """
                {
                  "modes": ["dark"],
                  "preview": { "dark": { "bg-app": "#1e1e2e", "text-primary": "#cdd6f4" } },
                  "parts": ["colors", "fonts", "background", "sounds", "future-part"],
                  "contrast": { "dark": 2 },
                  "css": true
                }
                """.trimIndent(),
            ),
        )
        assertEquals(KettuThemeMode.DARK, summary.pinnedMode)
        assertEquals(2, summary.totalContrastIssues)
        assertTrue(summary.css)
        assertEquals(
            listOf(
                MarketThemePart.COLORS,
                MarketThemePart.FONTS,
                MarketThemePart.BACKGROUND,
                MarketThemePart.SOUNDS,
            ),
            summary.knownParts,
        )

        val conflict = ModelJson.decodeFromJsonElement<ThemeInstallResponse>(
            KettuJson.parseToJsonElement(
                """{"status":"conflict","token":"tok-1","name":"Catppuccin","installedName":"Catppuccin Old","file":"catppuccin.zip"}""",
            ),
        )
        assertEquals("conflict", conflict.status)
        assertEquals("tok-1", conflict.token)
        assertEquals("Catppuccin Old", conflict.installedName)
    }
}
