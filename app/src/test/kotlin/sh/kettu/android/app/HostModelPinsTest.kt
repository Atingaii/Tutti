package cn.sparkon.tutti.app

import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.str
import sh.kettu.kit.model.PinScope
import sh.kettu.kit.remote.KnownHost

@OptIn(ExperimentalCoroutinesApi::class)
class HostModelPinsTest {

    private fun baseChannel(sidebarPins: Boolean): FixtureChannel {
        val channel = FixtureChannel(fallback = { _, _ -> JsonNull })
        channel.respondJson(
            "host.info",
            """{"name":"Studio","version":"0.1.22","system":"macOS"}""",
        )
        channel.respondJson("agents.list", "[]")
        channel.respondJson("agents.options", "[]")
        channel.respondJson(
            "projects.list",
            """[{"path":"/work/app","name":"App","missing":false,"lastOpenedAt":1000.0}]""",
        )
        channel.respondJson(
            "projects.noProject",
            if (sidebarPins) """{"sidebarPins":true}""" else """{}""",
        )
        channel.respondJson(
            "sessions.list",
            """
            [
              {
                "id":"s1","agentId":"claude-code","projectPath":"/work/app","scratch":false,
                "title":"Build pins","status":"ready","createdAt":100.0,"updatedAt":200.0,"origin":"user"
              }
            ]
            """.trimIndent(),
        )
        channel.respondJson(
            "tasks.list",
            """
            [
              {
                "id":"t1","title":"Ship pins","status":"running","workflowId":"wf","workflowName":"WF",
                "projectPath":"/work/app","createdAt":100.0,"updatedAt":200.0
              }
            ]
            """.trimIndent(),
        )
        channel.respondJson("bots.list", """{"bots":[],"requests":[],"channels":[]}""")
        if (sidebarPins) {
            channel.respondJson("bots.groups", """{"groups":[],"pins":{}}""")
        } else {
            channel.fail("bots.groups", "unknown_method", "Unknown method")
        }
        return channel
    }

    private fun TestScope.makeHost(channel: FixtureChannel, toasts: MutableList<String> = mutableListOf()): HostModel =
        HostModel(
            knownHost = KnownHost(name = "Studio", publicKey = ByteArray(32) { 7 }),
            channel = channel,
            deviceCache = null,
            dispatcher = StandardTestDispatcher(testScheduler),
            nowMs = { 5_000L },
            onToast = { toasts += it },
        ).also { runCurrent() }

    @Test
    fun `optimistic pin updates immediately and rolls back when host refuses`() {
        runTest {
            val channel = baseChannel(sidebarPins = true)
            channel.fail("sessions.pin", "invalid_params", "Refused by host")
            channel.fail("projects.pin", "invalid_params", "Refused by host")
            channel.fail("tasks.update", "invalid_params", "Refused by host")
            channel.fail("bots.pin", "invalid_params", "Refused by host")
            val toasts = mutableListOf<String>()
            val host = makeHost(channel, toasts)
            assertTrue(host.state.value.supportsSidebarPins)

            // Session pin applies optimistically then reverts on RPC failure
            assertNotNull(host.pinSession("s1", PinScope.SIDEBAR))
            assertEquals(PinScope.SIDEBAR, host.state.value.session("s1")?.pinScope)
            runCurrent()
            assertNull(host.state.value.session("s1")?.pinnedAt)
            assertNull(host.state.value.session("s1")?.pinScope)

            // Project pin applies optimistically then reverts on RPC failure
            assertNotNull(host.pinProject("/work/app", PinScope.SIDEBAR))
            assertEquals(PinScope.SIDEBAR, host.state.value.projects.first().pinScope)
            runCurrent()
            assertNull(host.state.value.projects.first().pinnedAt)
            assertNull(host.state.value.projects.first().pinScope)

            // Task pin applies optimistically then reverts on RPC failure
            assertNotNull(host.pinTask("t1", PinScope.SIDEBAR))
            assertEquals(PinScope.SIDEBAR, host.state.value.tasks.first().pinScope)
            runCurrent()
            assertNull(host.state.value.tasks.first().pinnedAt)
            assertNull(host.state.value.tasks.first().pinScope)

            // Bot pin applies optimistically then reverts on RPC failure
            assertNotNull(host.pinBot("b1", PinScope.SIDEBAR))
            assertEquals(PinScope.SIDEBAR, host.state.value.botPins["b1"]?.pinScope)
            runCurrent()
            assertNull(host.state.value.botPins["b1"])
            assertEquals("Refused by host", host.state.value.actionError)
        }
    }

    @Test
    fun `older host without sidebarPins blocks sidebar and never sends unsupported fields`() {
        runTest {
            val channel = baseChannel(sidebarPins = false)
            channel.respondOk("sessions.pin")
            channel.respondOk("projects.pin")
            channel.respondJson(
                "tasks.update",
                """
                {
                  "id":"t1","projectPath":"/work/app","title":"Ship pins","status":"running","workflowId":"wf","workflowName":"WF",
                  "createdAt":100.0,"updatedAt":200.0,"pinnedAt":5000.0,
                  "text":"","pace":"auto",
                  "workflow":{"id":"wf","name":"WF","steps":[]},
                  "rounds":[]
                }
                """.trimIndent(),
            )
            val host = makeHost(channel)
            assertFalse(host.state.value.supportsSidebarPins)

            channel.clearRecorded()
            assertNull(host.pinSession("s1", PinScope.SIDEBAR))
            assertNull(host.pinProject("/work/app", PinScope.SIDEBAR))
            assertNull(host.pinTask("t1", PinScope.SIDEBAR))
            assertNull(host.pinTask("t1", PinScope.PROJECT))
            assertNull(host.pinBot("b1", PinScope.SIDEBAR))
            runCurrent()
            assertTrue(channel.recorded.isEmpty())

            // Supported legacy places work without sending project scope, task pinScope, or bots.pin
            assertNotNull(host.pinProject("/work/app", PinScope.GLOBAL))
            assertNotNull(host.pinTask("t1", PinScope.GLOBAL))
            assertNotNull(host.pinBot("b1", PinScope.GLOBAL))
            runCurrent()

            val projPin = channel.recorded.first { it.method == "projects.pin" }
            assertFalse(projPin.params.containsKey("scope"))
            val taskPin = channel.recorded.first { it.method == "tasks.update" }
            assertFalse(taskPin.params.containsKey("pinScope"))
            assertTrue(channel.recorded.none { it.method == "bots.pin" })
        }
    }

    @Test
    fun `archiving clears pin and unarchive restores the original place`() {
        runTest {
            val channel = baseChannel(sidebarPins = true)
            var sessionPinnedScope: String? = null
            var taskPinnedScope: String? = null
            channel.handle("sessions.list") {
                val pinFields = if (sessionPinnedScope != null) {
                    ""","pinnedAt":5000.0,"pinScope":"$sessionPinnedScope""""
                } else ""
                KettuJson.parseToJsonElement(
                    """
                    [
                      {
                        "id":"s1","agentId":"claude-code","projectPath":"/work/app","scratch":false,
                        "title":"Build pins","status":"ready","createdAt":100.0,"updatedAt":200.0,"origin":"user"$pinFields
                      }
                    ]
                    """.trimIndent(),
                )
            }
            channel.handle("tasks.list") {
                val pinFields = if (taskPinnedScope != null) {
                    ""","pinnedAt":5000.0,"pinScope":"$taskPinnedScope""""
                } else ""
                KettuJson.parseToJsonElement(
                    """
                    [
                      {
                        "id":"t1","title":"Ship pins","status":"running","workflowId":"wf","workflowName":"WF",
                        "projectPath":"/work/app","createdAt":100.0,"updatedAt":200.0$pinFields
                      }
                    ]
                    """.trimIndent(),
                )
            }
            channel.handle("sessions.pin") { params ->
                sessionPinnedScope = if (params["pinned"]?.jsonPrimitive?.booleanOrNull == true) {
                    params.str("scope") ?: "global"
                } else null
                JsonNull
            }
            channel.handle("sessions.archive") {
                sessionPinnedScope = null
                JsonNull
            }
            channel.respondOk("sessions.unarchive")
            channel.handle("tasks.update") { params ->
                if (params["archived"]?.jsonPrimitive?.booleanOrNull == true) {
                    taskPinnedScope = null
                } else if (params.containsKey("pinned")) {
                    taskPinnedScope = if (params["pinned"]?.jsonPrimitive?.booleanOrNull == true) {
                        params.str("pinScope") ?: "global"
                    } else null
                }
                val pinFields = if (taskPinnedScope != null) {
                    ""","pinnedAt":5000.0,"pinScope":"$taskPinnedScope""""
                } else ""
                KettuJson.parseToJsonElement(
                    """
                    {
                      "id":"t1","projectPath":"/work/app","title":"Ship pins","status":"running","workflowId":"wf","workflowName":"WF",
                      "createdAt":100.0,"updatedAt":200.0$pinFields,
                      "text":"","pace":"auto",
                      "workflow":{"id":"wf","name":"WF","steps":[]},
                      "rounds":[]
                    }
                    """.trimIndent(),
                )
            }
            val host = makeHost(channel)

            // Pin session globally, then archive -> clears pin immediately
            host.pinSession("s1", PinScope.SIDEBAR)
            runCurrent()
            assertEquals(PinScope.SIDEBAR, host.state.value.session("s1")?.pinScope)

            channel.clearRecorded()
            host.archiveSession("s1", showUndoToast = false)
            assertNull(host.state.value.session("s1")?.pinnedAt)
            assertNull(host.state.value.session("s1")?.pinScope)
            runCurrent()

            // Unarchive restoring sidebar scope sends sessions.unarchive then sessions.pin(scope="sidebar")
            channel.clearRecorded()
            host.unarchiveSession("s1", restorePinScope = PinScope.SIDEBAR)
            runCurrent()
            val methods = channel.recorded.map { it.method }
            assertTrue(methods.indexOf("sessions.unarchive") >= 0)
            val restorePin = channel.recorded.first { it.method == "sessions.pin" }
            assertEquals(true, restorePin.params["pinned"]?.jsonPrimitive?.booleanOrNull)
            assertEquals("sidebar", restorePin.params.str("scope"))

            // Task archive clears pin, unarchiveTask restores original place
            host.pinTask("t1", PinScope.PROJECT)
            runCurrent()
            assertEquals(PinScope.PROJECT, host.state.value.tasks.first().pinScope)

            host.archiveTask("t1", archived = true, showUndoToast = false)
            assertNull(host.state.value.tasks.first().pinnedAt)
            assertNull(host.state.value.tasks.first().pinScope)
            runCurrent()

            channel.clearRecorded()
            host.unarchiveTask("t1", restorePinScope = PinScope.PROJECT)
            runCurrent()
            val taskRestorePin = channel.recorded.first {
                it.method == "tasks.update" && it.params["pinned"]?.jsonPrimitive?.booleanOrNull == true
            }
            assertEquals("project", taskRestorePin.params.str("pinScope"))
        }
    }

    @Test
    fun `bot groupsChanged live event updates HostUiState botPins`() {
        runTest {
            val channel = baseChannel(sidebarPins = true)
            val host = makeHost(channel)
            assertTrue(host.state.value.botPins.isEmpty())

            channel.emitEvent(
                "bot.groupsChanged",
                KettuJson.parseToJsonElement(
                    """{"groups":[],"pins":{"bot-a":{"pinnedAt":900.0,"pinScope":"sidebar"}}}""",
                ),
            )
            runCurrent()
            assertEquals(PinScope.SIDEBAR, host.state.value.botPins["bot-a"]?.pinScope)
            assertEquals(900.0, host.state.value.botPins["bot-a"]?.pinnedAt)
        }
    }
}
