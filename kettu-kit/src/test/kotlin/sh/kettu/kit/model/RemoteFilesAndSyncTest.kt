package sh.kettu.kit.model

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

class RemoteFilesAndSyncTest {

    @Test
    fun `MediaKind decodes document and FilePath detects document extensions`() {
        val media = ModelJson.decodeFromJsonElement<MediaFile>(
            KettuJson.parseToJsonElement(
                """{"name":"spec.pdf","kind":"document","mimeType":"application/pdf","size":1024}""",
            ),
        )
        assertEquals(MediaKind.DOCUMENT, media.kind)
        assertTrue(FilePath.isDocument("docs/spec.pdf"))
        assertTrue(FilePath.isDocument("report.docx"))
        assertFalse(FilePath.isDocument("main.kt"))
    }

    @Test
    fun `HostDetails decodes remoteDataControl and configSync flags`() {
        val details = ModelJson.decodeFromJsonElement<HostDetails>(
            KettuJson.parseToJsonElement(
                """{"name":"Dev Mac","version":"0.1.60","system":"darwin","remoteDataControl":true,"configSync":true}""",
            ),
        )
        assertEquals(true, details.remoteDataControl)
        assertEquals(true, details.configSync)
    }

    @Test
    fun `HostAdminEvent decodes sync, forwards, inbox, themes, and sshVault events`() {
        val syncEvent = HostAdminEvent.fromJson(
            KettuJson.parseToJsonElement(
                """
                {
                  "type": "sync.changed",
                  "state": {
                    "enabled": true,
                    "status": "synced",
                    "plan": "pro",
                    "cloudOff": false,
                    "keyInitialized": true,
                    "keyFingerprint": "AB12-CD34",
                    "lastSyncAt": 1730000000000,
                    "vaultGeneration": 3,
                    "objectCount": 14,
                    "syncedDomainCount": 5,
                    "usedBytes": 2048,
                    "quotaBytes": 1073741824,
                    "coreDomains": {"settings": true, "memory": true},
                    "optionalDomains": {"themes": true},
                    "backendId": "kettu-cloud",
                    "availableBackends": [{"id": "kettu-cloud", "name": "Kettu Cloud", "kind": "kettu-cloud", "requiresPro": false}],
                    "relayPushEnabled": true,
                    "autoTrustPairedKeyHandoff": true,
                    "requireExecutableGate": false,
                    "pendingApprovals": [
                      {
                        "id": "gate-1",
                        "kind": "mcp_server",
                        "domain": "mcp",
                        "itemId": "mcp:fs",
                        "summary": "Filesystem MCP",
                        "command": "npx",
                        "args": ["-y", "@modelcontextprotocol/server-filesystem"],
                        "checksum": "sha256:abc",
                        "status": "pending",
                        "createdAt": 1730000000000,
                        "updatedAt": 1730000000000
                      }
                    ],
                    "conflicts": [],
                    "handoff": {
                      "requestId": "req-9",
                      "direction": "incoming",
                      "peerDeviceId": "host-2",
                      "peerDeviceName": "Mac Studio",
                      "viaLabel": "Kettu relay",
                      "sasCode": "482910",
                      "status": "pending"
                    },
                    "onlinePeers": [{"hostId": "host-2", "name": "Mac Studio", "platform": "darwin"}]
                  }
                }
                """.trimIndent(),
            ) as JsonObject,
        )
        assertTrue(syncEvent is HostAdminEvent.SyncChanged)
        val state = (syncEvent as HostAdminEvent.SyncChanged).state
        assertTrue(state.enabled)
        assertTrue(state.keyInitialized)
        assertEquals("kettu-cloud", state.backendId)
        assertTrue(state.effectiveAutoTrustHandoff)
        assertFalse(state.effectiveRequireExecutableGate)
        assertEquals(1, state.activePendingApprovals.size)
        assertEquals("npx -y @modelcontextprotocol/server-filesystem", state.activePendingApprovals.first().fullCommandLine)
        assertNotNull(state.activeHandoff)
        assertTrue(state.activeHandoff!!.isIncoming)
        assertFalse(state.activeHandoff!!.isOutgoing)
        assertEquals("482910", state.activeHandoff?.sasCode)
        assertEquals(2, state.pendingAttentionCount)

        val forwardsEvent = HostAdminEvent.fromJson(
            KettuJson.parseToJsonElement(
                """{"type":"forwards.changed","status":{"allowed":true,"allowLan":false,"activeTunnels":[]}}""",
            ) as JsonObject,
        )
        assertTrue(forwardsEvent is HostAdminEvent.ForwardsChanged)
        assertTrue((forwardsEvent as HostAdminEvent.ForwardsChanged).status.allowed)

        val inboxEvent = HostAdminEvent.fromJson(
            KettuJson.parseToJsonElement(
                """{"type":"inbox.changed","status":{"dir":"/tmp/inbox","isDefaultDir":true,"requireConfirm":false,"minFreeBytes":536870912,"activeTransfers":0,"recent":[]}}""",
            ) as JsonObject,
        )
        assertTrue(inboxEvent is HostAdminEvent.InboxChanged)

        val themesEvent = HostAdminEvent.fromJson(
            KettuJson.parseToJsonElement(
                """{"type":"themes.changed","themes":{"installed":[{"id":"nord","theme":{"name":"Nord","light":{"colors":{"bg-app":"#ffffff"}},"dark":{"colors":{"bg-app":"#2e3440"}}}}],"failed":[]}}""",
            ) as JsonObject,
        )
        assertTrue(themesEvent is HostAdminEvent.ThemesChanged)
        assertEquals("nord", (themesEvent as HostAdminEvent.ThemesChanged).themes.installed.first().id)

        val sshVaultEvent = HostAdminEvent.fromJson(
            KettuJson.parseToJsonElement(
                """{"type":"sshVault.changed","snapshot":{"enabled":true,"servers":[],"credentials":[],"plainTextSecrets":false}}""",
            ) as JsonObject,
        )
        assertTrue(sshVaultEvent is HostAdminEvent.SshVaultChanged)
        assertTrue((sshVaultEvent as HostAdminEvent.SshVaultChanged).snapshot.enabled)
    }

    @Test
    fun `HostSettingsPatch builds remote, defaultAgent, directWeb and preventSleep patches`() {
        val patch = HostSettingsPatch()
            .defaultAgent("claude-code")
            .allowUserForwards(true)
            .allowLanForwards(false)
            .inboxRequireConfirm(true)
            .directWeb(true)
            .preventSleep("ac")
        val general = patch.json["general"] as JsonObject
        assertEquals("\"claude-code\"", general["defaultAgent"].toString())
        val remote = patch.json["remote"] as JsonObject
        assertEquals("true", remote["allowUserForwards"].toString())
        assertEquals("false", remote["allowLanForwards"].toString())
        assertEquals("\"ac\"", remote["preventSleep"].toString())
        val inbox = remote["inbox"] as JsonObject
        assertEquals("true", inbox["requireConfirm"].toString())
        val direct = remote["direct"] as JsonObject
        assertEquals("true", direct["web"].toString())

        val clearDefault = HostSettingsPatch().defaultAgent(null)
        assertEquals(JsonNull, (clearDefault.json["general"] as JsonObject)["defaultAgent"])
    }

    @Test
    fun `HostConfigSyncState distinguishes outgoing handoffs and excludes non-pending items from attention count`() {
        val outgoingPending = ModelJson.decodeFromJsonElement<HostConfigSyncState>(
            KettuJson.parseToJsonElement(
                """
                {
                  "enabled": false,
                  "keyInitialized": false,
                  "pendingApprovals": [
                    {"id": "g1", "kind": "mcp_server", "domain": "mcp", "itemId": "mcp:1", "status": "pending"},
                    {"id": "g2", "kind": "workflow", "domain": "workflows", "itemId": "wf:1", "status": "approved"},
                    {"id": "g3", "kind": "native_plugin", "domain": "plugins", "itemId": "pl:1", "status": "rejected"}
                  ],
                  "handoff": {
                    "requestId": "req-out-1",
                    "direction": "outgoing",
                    "peerDeviceId": "host-source",
                    "peerDeviceName": "Mac Studio",
                    "viaLabel": "Kettu relay",
                    "sasCode": "654321",
                    "status": "pending"
                  }
                }
                """.trimIndent(),
            ),
        )
        assertEquals(listOf("g1"), outgoingPending.activePendingApprovals.map { it.id })
        assertNotNull(outgoingPending.activeHandoff)
        assertTrue(outgoingPending.activeHandoff!!.isOutgoing)
        assertFalse(outgoingPending.activeHandoff!!.isIncoming)
        assertEquals(2, outgoingPending.pendingAttentionCount)

        for (terminalStatus in listOf("approved", "rejected", "expired", "completed", "failed")) {
            val resolved = outgoingPending.copy(
                pendingApprovals = emptyList(),
                handoff = outgoingPending.handoff!!.copy(status = terminalStatus),
            )
            assertNull(resolved.activeHandoff, "Terminal handoff status '$terminalStatus' should not be active")
            assertEquals(0, resolved.pendingAttentionCount)
        }
    }
}
