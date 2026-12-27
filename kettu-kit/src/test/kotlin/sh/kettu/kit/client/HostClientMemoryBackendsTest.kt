package sh.kettu.kit.client

import kotlinx.coroutines.test.runTest
import kotlinx.serialization.decodeFromString
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.str
import sh.kettu.kit.model.BUILTIN_MEMORY_BACKEND_ID
import sh.kettu.kit.model.HostAdminEvent
import sh.kettu.kit.model.InstalledKettuPlugin
import sh.kettu.kit.model.MemoryLayer
import sh.kettu.kit.model.MemoryLayerOverrides
import sh.kettu.kit.model.MemoryOverview
import sh.kettu.kit.model.MemoryProvidersConfig
import sh.kettu.kit.model.MemoryRefusal
import sh.kettu.kit.model.MemoryScope
import sh.kettu.kit.model.ModelJson
import sh.kettu.kit.model.PluginMemoryBackendInfo
import sh.kettu.kit.model.PluginMemoryCapabilities
import sh.kettu.kit.model.buildDefaultProviderUpdate
import sh.kettu.kit.model.buildLayerOverrideUpdate
import sh.kettu.kit.model.buildResetLayerProviders
import sh.kettu.kit.model.isValidExternalMemoryUrl
import sh.kettu.kit.model.isValidMemoryBackendId
import sh.kettu.kit.model.memoryBackendDisplayName
import sh.kettu.kit.model.parsePluginMemoryBackendId

class HostClientMemoryBackendsTest {

    private val mem0BackendId = "plugin:p1234567890ab:mem0"
    private val notionBackendId = "plugin:pabcdef123456:notion-kb"

    @Test
    fun `decodes full MemoryOverview with providers, backends, layers, readOnly, externalUrl, and countUnknown`() {
        val raw = """
            {
              "enabled": true,
              "global": [
                {
                  "id": "mem0:item-1",
                  "title": "Prefer concise commit messages",
                  "description": "Use Conventional Commits.",
                  "body": "Keep commits concise and focused.",
                  "createdAt": 1700000000000,
                  "updatedAt": 1700000100000,
                  "source": { "agentId": null, "sessionId": null },
                  "readOnly": true,
                  "externalUrl": "https://app.mem0.ai/memories/item-1",
                  "futureField": "ignored"
                }
              ],
              "projects": [
                {
                  "path": "/repo/app",
                  "name": "app",
                  "count": 0,
                  "countUnknown": true
                }
              ],
              "importable": 3,
              "providers": {
                "defaultBackend": "$mem0BackendId",
                "layerOverrides": {
                  "global": "$notionBackendId",
                  "bot": "builtin"
                }
              },
              "availableBackends": [
                {
                  "id": "$mem0BackendId",
                  "pluginId": "p1234567890ab",
                  "backendId": "mem0",
                  "name": "Mem0 Cloud",
                  "description": "Semantic cloud memory",
                  "layers": ["global", "project", "bot"],
                  "capabilities": {
                    "semanticSearch": true,
                    "write": true,
                    "update": true,
                    "delete": true,
                    "sessionContext": true
                  },
                  "state": "ready",
                  "statusText": "Connected"
                },
                {
                  "id": "$notionBackendId",
                  "pluginId": "pabcdef123456",
                  "backendId": "notion-kb",
                  "name": "Notion KB",
                  "layers": ["global"],
                  "capabilities": {
                    "semanticSearch": false,
                    "write": false,
                    "update": false,
                    "delete": false,
                    "sessionContext": true
                  },
                  "state": "needs_setup"
                }
              ],
              "layers": {
                "global": {
                  "backendId": "$notionBackendId",
                  "overridden": true,
                  "state": "needs_setup",
                  "capabilities": {
                    "semanticSearch": false,
                    "write": false,
                    "update": false,
                    "delete": false,
                    "sessionContext": true
                  },
                  "error": null,
                  "statusText": "Missing API key"
                },
                "project": {
                  "backendId": "$mem0BackendId",
                  "overridden": false,
                  "state": "ready",
                  "capabilities": {
                    "semanticSearch": true,
                    "write": true,
                    "update": true,
                    "delete": true,
                    "sessionContext": true
                  }
                },
                "bot": {
                  "backendId": "builtin",
                  "overridden": true,
                  "state": "ready",
                  "capabilities": {
                    "semanticSearch": false,
                    "write": true,
                    "update": true,
                    "delete": true,
                    "sessionContext": true
                  }
                }
              }
            }
        """.trimIndent()

        val overview = ModelJson.decodeFromString<MemoryOverview>(raw)
        assertTrue(overview.enabled)
        assertEquals(1, overview.global.size)
        assertTrue(overview.global.first().isReadOnly)
        assertEquals("https://app.mem0.ai/memories/item-1", overview.global.first().externalUrl)
        assertEquals(true, overview.projects.first().countUnknown)

        assertEquals(mem0BackendId, overview.effectiveProviders.defaultBackend)
        assertEquals(notionBackendId, overview.effectiveProviders.layerOverrides?.global)
        assertNull(overview.effectiveProviders.layerOverrides?.project)
        assertEquals(BUILTIN_MEMORY_BACKEND_ID, overview.effectiveProviders.layerOverrides?.bot)
        assertEquals(2, overview.effectiveProviders.layerOverrides?.activeCount)

        assertEquals(2, overview.availableBackends?.size)
        assertTrue(overview.backendById(mem0BackendId)?.coversAllLayers == true)
        assertFalse(overview.backendById(notionBackendId)?.coversAllLayers == true)

        val globalStatus = overview.layerStatus(MemoryLayer.GLOBAL)
        assertTrue(globalStatus.isDegraded)
        assertFalse(globalStatus.canWrite)
        assertEquals("Missing API key", globalStatus.statusText)

        val projectStatus = overview.layerStatus(MemoryLayer.PROJECT)
        assertFalse(projectStatus.isBuiltin)
        assertTrue(projectStatus.isReady)
        assertTrue(projectStatus.supportsSemanticSearch)
        assertTrue(projectStatus.canWrite)

        val botStatus = overview.layerStatus(MemoryLayer.BOT)
        assertTrue(botStatus.isBuiltin)
        assertTrue(botStatus.overridden)
        assertFalse(botStatus.isDegraded)
    }

    @Test
    fun `decodes older-host MemoryOverview and plugin payloads without memoryBackend fields`() {
        val legacyOverview = ModelJson.decodeFromString<MemoryOverview>(
            """
            {
              "enabled": true,
              "global": [
                {
                  "id": "pref-1",
                  "title": "Use pnpm",
                  "description": "Prefer pnpm",
                  "body": "Always run pnpm."
                }
              ],
              "projects": [
                { "path": "/repo/demo", "name": "demo", "count": 4 }
              ],
              "importable": 0
            }
            """.trimIndent(),
        )

        assertNull(legacyOverview.providers)
        assertNull(legacyOverview.availableBackends)
        assertNull(legacyOverview.layers)
        assertEquals(BUILTIN_MEMORY_BACKEND_ID, legacyOverview.effectiveProviders.defaultBackend)
        assertNull(legacyOverview.effectiveProviders.layerOverrides)
        assertFalse(legacyOverview.global.first().isReadOnly)
        assertNull(legacyOverview.global.first().externalUrl)
        assertNull(legacyOverview.projects.first().countUnknown)

        val globalStatus = legacyOverview.layerStatus(MemoryLayer.GLOBAL)
        assertTrue(globalStatus.isBuiltin)
        assertTrue(globalStatus.isReady)
        assertTrue(globalStatus.canWrite)
        assertTrue(globalStatus.canUpdate)
        assertTrue(globalStatus.canDelete)
        assertFalse(globalStatus.supportsSemanticSearch)

        val legacyPlugin = ModelJson.decodeFromString<InstalledKettuPlugin>(
            """
            {
              "id": "p1234567890ab",
              "source": { "kind": "registry", "id": "demo" },
              "contents": { "name": "demo", "title": "Demo" }
            }
            """.trimIndent(),
        )
        assertNull(legacyPlugin.activeMemoryLayers)
        assertNull(legacyPlugin.contents.memoryBackend)
    }

    @Test
    fun `decodes PluginContents memoryBackend declaration and InstalledKettuPlugin activeMemoryLayers`() {
        val plugin = ModelJson.decodeFromString<InstalledKettuPlugin>(
            """
            {
              "id": "p1234567890ab",
              "source": { "kind": "registry", "id": "mem0" },
              "enabled": true,
              "activeMemoryLayers": ["global", "bot"],
              "contents": {
                "name": "mem0-memory",
                "title": "Mem0",
                "memoryBackend": {
                  "id": "mem0",
                  "title": { "en": "Mem0 Cloud", "zh-CN": "Mem0 云记忆" },
                  "description": { "en": "Semantic search memory backend", "zh-CN": "语义检索记忆后端" },
                  "layers": ["global", "project", "bot"],
                  "capabilities": {
                    "semanticSearch": true,
                    "write": true,
                    "update": false,
                    "delete": true,
                    "sessionContext": true
                  }
                }
              }
            }
            """.trimIndent(),
        )

        assertEquals(listOf("global", "bot"), plugin.activeMemoryLayers)
        val mb = plugin.contents.memoryBackend
        assertNotNull(mb)
        assertEquals("mem0", mb!!.id)
        assertEquals("Mem0 Cloud", mb.shownTitle("en"))
        assertEquals("Mem0 云记忆", mb.shownTitle("zh-CN"))
        assertEquals("语义检索记忆后端", mb.shownDescription("zh-CN"))
        assertEquals(listOf("global", "project", "bot"), mb.layers)
        assertTrue(mb.capabilities.semanticSearch)
        assertFalse(mb.capabilities.update)
        assertTrue(mb.supports(MemoryLayer.BOT))
    }

    @Test
    fun `memory query, get, setProviders, and backendStatus RPCs serialize exact wire params`() = runTest {
        val channel = FixtureChannel()
            .respondJson(
                "memory.query",
                """
                {
                  "items": [
                    {
                      "id": "ext-1",
                      "title": "Architecture rule",
                      "description": "Keep kit pure JVM",
                      "body": "Never import Android framework classes in kettu-kit.",
                      "readOnly": true,
                      "externalUrl": "https://memory.example.com/e/1"
                    }
                  ],
                  "hasMore": true,
                  "total": 42,
                  "mode": "semantic"
                }
                """.trimIndent(),
            )
            .handle("memory.get") { params ->
                val id = params.str("id")
                if (id == "missing") kotlinx.serialization.json.JsonNull
                else ModelJson.parseToJsonElement(
                    """{"id":"ext-1","title":"Architecture rule","description":"Keep kit pure JVM","body":"Full details."}""",
                )
            }
            .handle("memory.setProviders") { params -> params }
            .respondJson(
                "memory.backendStatus",
                """
                {
                  "backendId": "$mem0BackendId",
                  "state": "ready",
                  "healthy": true,
                  "summary": "18 entries synced",
                  "counts": { "global": 6, "project": 9, "bot": 3 },
                  "quota": { "used": 18, "limit": 1000 }
                }
                """.trimIndent(),
            )

        val client = HostClient(channel)

        // 1. memory.query with optional query/offset/limit omitted vs provided
        val page1 = client.queryMemory(scope = MemoryScope.Bot("bot-1"), limit = 30)
        assertEquals(1, page1.items.size)
        assertTrue(page1.hasMore)
        assertEquals(42, page1.total)
        assertEquals("semantic", page1.mode)
        assertEquals("memory.query", channel.lastRequest?.method)
        val q1Params = channel.lastRequest?.params
        assertNotNull(q1Params)
        assertFalse("query" in q1Params!!)
        assertFalse("offset" in q1Params)
        assertEquals(30, q1Params["limit"]?.jsonPrimitive?.int)
        assertEquals("bot", q1Params["scope"]?.jsonObject?.str("layer"))
        assertEquals("bot-1", q1Params["scope"]?.jsonObject?.str("botId"))

        client.queryMemory(scope = MemoryScope.Global, query = "commit style", offset = 30, limit = 30)
        val q2Params = channel.lastRequest?.params!!
        assertEquals("commit style", q2Params.str("query"))
        assertEquals(30, q2Params["offset"]?.jsonPrimitive?.int)
        assertEquals(30, q2Params["limit"]?.jsonPrimitive?.int)

        // 2. memory.get existing + null missing
        val found = client.memoryEntry(MemoryScope.Global, "ext-1")
        assertNotNull(found)
        assertEquals("Full details.", found!!.body)
        assertNull(client.memoryEntry(MemoryScope.Global, "missing"))

        // 3. memory.setProviders omits null/empty layerOverrides and serializes non-empty overrides
        val builtinOnly = client.setMemoryProviders(MemoryProvidersConfig(defaultBackend = BUILTIN_MEMORY_BACKEND_ID))
        assertEquals(BUILTIN_MEMORY_BACKEND_ID, builtinOnly.defaultBackend)
        assertNull(builtinOnly.layerOverrides)
        assertFalse("layerOverrides" in (channel.lastRequest?.params ?: JsonObject(emptyMap())))

        val withOverrides = client.setMemoryProviders(
            MemoryProvidersConfig(
                defaultBackend = BUILTIN_MEMORY_BACKEND_ID,
                layerOverrides = MemoryLayerOverrides(global = mem0BackendId, project = null, bot = null),
            ),
        )
        assertEquals(mem0BackendId, withOverrides.layerOverrides?.global)
        val overridesWire = channel.lastRequest?.params?.get("layerOverrides")?.jsonObject
        assertNotNull(overridesWire)
        assertEquals(mem0BackendId, overridesWire!!.str("global"))
        assertFalse("project" in overridesWire)
        assertFalse("bot" in overridesWire)

        // 4. memory.backendStatus
        val status = client.memoryBackendStatus(mem0BackendId)
        assertEquals(mem0BackendId, status.backendId)
        assertTrue(status.healthy)
        assertEquals("18 entries synced", status.summary)
        assertEquals(6, status.counts?.global)
        assertEquals(18, status.quota?.used)
        assertEquals(1000, status.quota?.limit)
    }

    @Test
    fun `queryMemory and memoryEntry degrade cleanly on older hosts returning unknown_method`() = runTest {
        val channel = FixtureChannel()
            .handle("memory.query") { throw HostRpcException("unknown_method", "Unknown method") }
            .handle("memory.get") { throw HostRpcException("unknown_method", "Unknown method") }
            .respondJson(
                "memory.list",
                """
                [
                  { "id": "m1", "title": "Gradle flags", "description": "Use max-workers", "body": "Run with --max-workers=4." },
                  { "id": "m2", "title": "Kotlin style", "description": "Prefer immutable data classes", "body": "Keep state pure." }
                ]
                """.trimIndent(),
            )

        val client = HostClient(channel)
        val filtered = client.queryMemory(MemoryScope.Global, query = "gradle", offset = 0, limit = 10)
        assertEquals(1, filtered.items.size)
        assertEquals("m1", filtered.items.first().id)
        assertFalse(filtered.hasMore)
        assertEquals("keyword", filtered.mode)
        assertNull(client.memoryEntry(MemoryScope.Global, "m1"))
    }

    @Test
    fun `routing helpers handle partial-layer plugins, overrides, and non-destructive layer reset`() {
        val fullBackend = PluginMemoryBackendInfo(
            id = mem0BackendId,
            pluginId = "p1234567890ab",
            backendId = "mem0",
            name = "Mem0",
            layers = listOf("global", "project", "bot"),
            capabilities = PluginMemoryCapabilities(semanticSearch = true, write = true, update = true, delete = true, sessionContext = true),
            state = "ready",
        )
        val globalOnlyBackend = PluginMemoryBackendInfo(
            id = notionBackendId,
            pluginId = "pabcdef123456",
            backendId = "notion-kb",
            name = "Notion KB",
            layers = listOf("global"),
            capabilities = PluginMemoryCapabilities(write = true, update = true, delete = true),
            state = "ready",
        )
        val backends = listOf(fullBackend, globalOnlyBackend)

        // Selecting a single-layer plugin as default routes it via layerOverrides instead of replacing defaultBackend
        val partialUpdate = buildDefaultProviderUpdate(
            current = MemoryProvidersConfig(defaultBackend = BUILTIN_MEMORY_BACKEND_ID),
            selected = notionBackendId,
            backends = backends,
        )
        assertEquals(BUILTIN_MEMORY_BACKEND_ID, partialUpdate.next.defaultBackend)
        assertEquals(notionBackendId, partialUpdate.next.layerOverrides?.global)
        assertNull(partialUpdate.next.layerOverrides?.project)
        assertEquals(listOf(MemoryLayer.GLOBAL), partialUpdate.routedPartial?.layers)

        // Selecting a full-layer plugin updates defaultBackend directly
        val fullUpdate = buildDefaultProviderUpdate(
            current = MemoryProvidersConfig(defaultBackend = BUILTIN_MEMORY_BACKEND_ID),
            selected = mem0BackendId,
            backends = backends,
        )
        assertEquals(mem0BackendId, fullUpdate.next.defaultBackend)
        assertNull(fullUpdate.routedPartial)

        // Per-layer override set and clear
        val overridden = buildLayerOverrideUpdate(fullUpdate.next, MemoryLayer.BOT, BUILTIN_MEMORY_BACKEND_ID)
        assertEquals(BUILTIN_MEMORY_BACKEND_ID, overridden.layerOverrides?.bot)
        val cleared = buildLayerOverrideUpdate(overridden, MemoryLayer.BOT, null)
        assertNull(cleared.layerOverrides)

        // Resetting one degraded layer to builtin preserves unrelated external layers
        val resetProject = buildResetLayerProviders(
            current = MemoryProvidersConfig(defaultBackend = mem0BackendId),
            layer = MemoryLayer.PROJECT,
            backends = backends,
        )
        assertEquals(mem0BackendId, resetProject.defaultBackend)
        assertEquals(BUILTIN_MEMORY_BACKEND_ID, resetProject.layerOverrides?.project)
        assertNull(resetProject.layerOverrides?.global)

        // Resetting the sole external override collapses cleanly to pure builtin
        val collapsed = buildResetLayerProviders(
            current = MemoryProvidersConfig(
                defaultBackend = BUILTIN_MEMORY_BACKEND_ID,
                layerOverrides = MemoryLayerOverrides(global = notionBackendId),
            ),
            layer = MemoryLayer.GLOBAL,
            backends = backends,
        )
        assertEquals(BUILTIN_MEMORY_BACKEND_ID, collapsed.defaultBackend)
        assertNull(collapsed.layerOverrides)

        // Display name fallback for missing plugin IDs
        assertEquals("Mem0", memoryBackendDisplayName(mem0BackendId, backends, "Built-in"))
        assertEquals("Built-in", memoryBackendDisplayName(BUILTIN_MEMORY_BACKEND_ID, backends, "Built-in"))
        assertEquals("custom-kb", memoryBackendDisplayName("plugin:p001122334455:custom-kb", backends, "Built-in"))
    }

    @Test
    fun `validates backend IDs, strict HTTPS externalUrl, readOnly refusal, and host events`() {
        assertTrue(isValidMemoryBackendId(BUILTIN_MEMORY_BACKEND_ID))
        assertTrue(isValidMemoryBackendId(mem0BackendId))
        assertEquals("p1234567890ab", parsePluginMemoryBackendId(mem0BackendId)?.pluginId)
        assertEquals("mem0", parsePluginMemoryBackendId(mem0BackendId)?.backendId)
        assertNull(parsePluginMemoryBackendId("plugin:bad:mem0"))
        assertNull(parsePluginMemoryBackendId("plugin:p1234567890ab:BAD_UPPER"))
        assertFalse(isValidMemoryBackendId("unknown"))

        assertTrue(isValidExternalMemoryUrl("https://app.mem0.ai/memories/123?tab=detail"))
        assertFalse(isValidExternalMemoryUrl("http://app.mem0.ai/memories/123"))
        assertFalse(isValidExternalMemoryUrl("javascript:alert(1)"))
        assertFalse(isValidExternalMemoryUrl("file:///etc/passwd"))
        assertFalse(isValidExternalMemoryUrl("https://user:pass@app.mem0.ai/memories/1"))
        assertFalse(isValidExternalMemoryUrl("https://app.mem0.ai/has space"))
        assertFalse(isValidExternalMemoryUrl("https://app.mem0.ai/${"a".repeat(2100)}"))
        assertFalse(isValidExternalMemoryUrl(null))
        assertFalse(isValidExternalMemoryUrl(""))

        assertEquals(
            MemoryRefusal.READ_ONLY,
            MemoryRefusal.fromError(HostRpcException("invalid_params", "Read-only memory", reason = "memory_read_only")),
        )
        assertEquals(
            HostAdminEvent.MemoryChanged,
            HostAdminEvent.fromJson(buildJsonObject { put("type", "memory.changed") }),
        )
        assertEquals(
            HostAdminEvent.PluginsChanged,
            HostAdminEvent.fromJson(buildJsonObject { put("type", "plugins.changed") }),
        )
    }
}
