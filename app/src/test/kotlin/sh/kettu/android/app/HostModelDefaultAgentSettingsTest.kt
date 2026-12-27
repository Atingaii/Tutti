package cn.sparkon.tutti.app

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.encodeToJsonElement
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.ui.newsession.reconcileNewSessionAgent
import cn.sparkon.tutti.ui.newsession.resolveCrossComputerSwitch
import cn.sparkon.tutti.ui.newsession.resolveNewSessionAgentId
import sh.kettu.kit.core.HostChannel
import sh.kettu.kit.core.HostEvent
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.model.AgentOptions
import sh.kettu.kit.model.AgentStatus
import sh.kettu.kit.model.Project
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.TaskSummary
import sh.kettu.kit.model.menuAgents
import sh.kettu.kit.remote.KnownHost

class HostModelDefaultAgentSettingsTest {

    private class SettingsHostChannel(
        var settingsJson: String,
        private val agents: List<AgentStatus> = emptyList(),
        private val projects: List<Project> = emptyList(),
    ) : HostChannel {
        private val _events = MutableSharedFlow<HostEvent>(replay = 0, extraBufferCapacity = 32)
        override val events: Flow<HostEvent> = _events

        suspend fun emitSettingsChanged(settingsPayloadJson: String) {
            val payload = KettuJson.parseToJsonElement(
                """{"type":"settings.changed","settings":$settingsPayloadJson}""",
            ) as JsonObject
            _events.emit(HostEvent(name = "settings.changed", payload = payload))
        }

        override suspend fun request(method: String, params: JsonObject): JsonElement? = when (method) {
            "settings.get" -> KettuJson.parseToJsonElement(settingsJson)
            "sessions.list" -> KettuJson.encodeToJsonElement(emptyList<SessionSummary>())
            "projects.list" -> KettuJson.encodeToJsonElement(projects)
            "agents.list" -> KettuJson.encodeToJsonElement(agents)
            "agents.options" -> KettuJson.encodeToJsonElement(emptyList<AgentOptions>())
            "tasks.list" -> KettuJson.encodeToJsonElement(emptyList<TaskSummary>())
            else -> null
        }
    }

    private fun testKnownHost(name: String, keyByte: Byte) = KnownHost(
        name = name,
        publicKey = ByteArray(32) { keyByte },
    )

    private fun readyAgent(id: String, name: String, isDefault: Boolean = true) = AgentStatus(
        id = id,
        name = name,
        state = "ready",
        isDefault = isDefault,
    )

    @Test
    fun `HostModel loads general defaultAgent on connect and updates live on settings changed`() = runBlocking {
        val agents = listOf(
            readyAgent("claude-code", "Claude Code", isDefault = true),
            readyAgent("codex", "Codex", isDefault = true),
            readyAgent("antigravity", "Google Antigravity", isDefault = true),
        )
        val channel = SettingsHostChannel(
            settingsJson = """
                {
                  "general": { "sessionTitles": true, "defaultAgent": "antigravity" },
                  "disabledAgents": [],
                  "remote": { "enabled": true, "name": "Studio" },
                  "cloud": { "enabled": true }
                }
            """.trimIndent(),
            agents = agents,
            projects = listOf(Project(path = "/Users/dev/app", name = "app", lastOpenedAt = 100.0)),
        )
        val host = HostModel(
            knownHost = testKnownHost("Studio", 0x11),
            channel = channel,
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
        )
        try {
            val initialState = host.state.value
            assertTrue(initialState.hostSettingsLoaded)
            assertEquals("antigravity", initialState.defaultAgentId)
            assertEquals(emptySet<String>(), initialState.disabledAgentIds)
            assertEquals(
                "antigravity",
                resolveNewSessionAgentId(
                    usableAgents = initialState.agents.menuAgents(),
                    configuredDefaultAgentId = initialState.defaultAgentId,
                    disabledAgentIds = initialState.disabledAgentIds,
                ),
            )

            // Live settings.changed disabling antigravity forces a safe fallback.
            channel.emitSettingsChanged(
                """
                {
                  "general": { "sessionTitles": true, "defaultAgent": "antigravity" },
                  "disabledAgents": ["antigravity"],
                  "remote": { "enabled": true, "name": "Studio" },
                  "cloud": { "enabled": false }
                }
                """.trimIndent(),
            )
            val afterDisable = host.state.value
            assertFalse(afterDisable.cloudEnabled)
            assertEquals("antigravity", afterDisable.defaultAgentId)
            assertEquals(setOf("antigravity"), afterDisable.disabledAgentIds)
            val reconciledDisable = reconcileNewSessionAgent(
                currentAgentId = "antigravity",
                agentNeedsChoice = false,
                agentUserSelected = false,
                usableAgents = afterDisable.agents.menuAgents(),
                configuredDefaultAgentId = afterDisable.defaultAgentId,
                disabledAgentIds = afterDisable.disabledAgentIds,
            )
            assertEquals("claude-code", reconciledDisable.agentId)
            assertTrue(reconciledDisable.agentChanged)

            // Live settings.changed switching defaultAgent to codex updates HostUiState immediately.
            channel.emitSettingsChanged(
                """
                {
                  "general": { "sessionTitles": true, "defaultAgent": "codex" },
                  "disabledAgents": [],
                  "remote": { "enabled": true, "name": "Studio" },
                  "cloud": { "enabled": true }
                }
                """.trimIndent(),
            )
            val afterSwitch = host.state.value
            assertTrue(afterSwitch.cloudEnabled)
            assertEquals("codex", afterSwitch.defaultAgentId)
            assertEquals(emptySet<String>(), afterSwitch.disabledAgentIds)

            // Clearing defaultAgent back to null ("Ask each time") clears defaultAgentId cleanly.
            channel.emitSettingsChanged(
                """
                {
                  "general": { "sessionTitles": true, "defaultAgent": null },
                  "disabledAgents": [],
                  "remote": { "enabled": true, "name": "Studio" },
                  "cloud": { "enabled": true }
                }
                """.trimIndent(),
            )
            assertNull(host.state.value.defaultAgentId)
        } finally {
            host.stop()
        }
    }

    @Test
    fun `switching between two HostModels resolves each host default agent and project match`() = runBlocking {
        val agentsA = listOf(
            readyAgent("claude-code", "Claude Code"),
            readyAgent("antigravity", "Google Antigravity"),
        )
        val agentsB = listOf(
            readyAgent("claude-code", "Claude Code"),
            readyAgent("antigravity", "Google Antigravity"),
            readyAgent("antigravity~skauto", "skauto", isDefault = false),
        )
        val hostA = HostModel(
            knownHost = testKnownHost("MacBook", 0x21),
            channel = SettingsHostChannel(
                settingsJson = """{"general":{"defaultAgent":"claude-code"}}""",
                agents = agentsA,
                projects = listOf(Project(path = "/Users/me/repo", name = "repo", lastOpenedAt = 10.0)),
            ),
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
        )
        val hostB = HostModel(
            knownHost = testKnownHost("Workstation", 0x22),
            channel = SettingsHostChannel(
                settingsJson = """{"general":{"defaultAgent":"antigravity~skauto"}}""",
                agents = agentsB,
                projects = listOf(Project(path = "/srv/work/repo", name = "repo", lastOpenedAt = 20.0)),
            ),
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
        )
        try {
            val stateA = hostA.state.value
            val stateB = hostB.state.value
            assertEquals("claude-code", stateA.defaultAgentId)
            assertEquals("antigravity~skauto", stateB.defaultAgentId)

            val initialAgentA = resolveNewSessionAgentId(
                usableAgents = stateA.agents.menuAgents(),
                configuredDefaultAgentId = stateA.defaultAgentId,
                disabledAgentIds = stateA.disabledAgentIds,
            )
            assertEquals("claude-code", initialAgentA)

            // Switching from hostA (auto-selected default) to hostB picks hostB's default agent
            // and matches the project across hosts by name.
            val switched = resolveCrossComputerSwitch(
                prevNoProject = false,
                prevProjectPath = "/Users/me/repo",
                prevProjectName = "repo",
                prevAgentId = initialAgentA,
                prevAgentName = "Claude Code",
                targetHostName = stateB.name,
                targetProjects = stateB.projects,
                targetUsableAgents = stateB.agents.menuAgents(),
                prevAgentExplicit = false,
                targetDefaultAgentId = stateB.defaultAgentId,
                targetDisabledAgentIds = stateB.disabledAgentIds,
                formatProjectMissing = { p, h -> "$p missing on $h" },
                formatAgentMissing = { a, h -> "$a missing on $h" },
            )
            assertEquals("/srv/work/repo", switched.projectPath)
            assertEquals("antigravity~skauto", switched.agentId)
            assertFalse(switched.agentNeedsChoice)
            assertFalse(switched.agentUserSelected)
        } finally {
            hostA.stop()
            hostB.stop()
        }
    }
}
