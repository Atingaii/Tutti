package sh.kettu.kit.model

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
import sh.kettu.kit.core.KettuJson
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
    fun `HostThemes, ThemeCatalogState and ThemeInstallResponse decode cleanly`() {
        val catalog = ModelJson.decodeFromJsonElement<ThemeCatalogState>(
            KettuJson.parseToJsonElement(
                """
                {
                  "status": "ok",
                  "themes": [
                    {
                      "id": "catppuccin",
                      "name": "Catppuccin",
                      "author": "Catppuccin",
                      "version": "1.2.0",
                      "license": "MIT",
                      "preview": {"light": {"bg-app": "#eff1f5"}, "dark": {"bg-app": "#1e1e2e"}},
                      "action": "install"
                    }
                  ]
                }
                """.trimIndent(),
            ),
        )
        assertTrue(catalog.isOk)
        assertEquals("catppuccin", catalog.themes.first().id)

        val conflict = ModelJson.decodeFromJsonElement<ThemeInstallResponse>(
            KettuJson.parseToJsonElement(
                """{"status":"conflict","token":"tok-1","name":"Catppuccin","installedName":"Catppuccin Old","file":"catppuccin.json"}""",
            ),
        )
        assertEquals("conflict", conflict.status)
        assertEquals("tok-1", conflict.token)
        assertEquals("Catppuccin Old", conflict.installedName)
    }
}
