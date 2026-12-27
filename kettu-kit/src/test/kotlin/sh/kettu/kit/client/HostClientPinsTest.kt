package sh.kettu.kit.client

import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.jsonPrimitive
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.str
import sh.kettu.kit.model.BotGroupsState
import sh.kettu.kit.model.PinScope

class HostClientPinsTest {

    @Test
    fun `updated host with sidebarPins receives exact wire methods and scopes`() = runBlocking<Unit> {
        val channel = FixtureChannel()
        channel.respondOk("sessions.pin")
        channel.respondOk("projects.pin")
        channel.respondJson(
            "tasks.update",
            """
            {
              "id":"t1","projectPath":"/work/app","title":"T","status":"running","workflowId":"wf","workflowName":"WF",
              "createdAt":1.0,"updatedAt":2.0,"pinnedAt":10.0,"pinScope":"sidebar",
              "text":"","pace":"auto",
              "workflow":{"id":"wf","name":"WF","steps":[]},
              "rounds":[]
            }
            """.trimIndent(),
        )
        channel.respondJson(
            "bots.groups",
            """{"groups":[],"pins":{"b1":{"pinnedAt":42.0,"pinScope":"sidebar"}}}""",
        )
        channel.respondJson(
            "bots.pin",
            """{"groups":[],"pins":{"b1":{"pinnedAt":55.0,"pinScope":"sidebar"}}}""",
        )
        val client = HostClient(channel)

        // sessions.pin (sidebar, scratch+project, unpin)
        client.pin("s1", pinned = true, scope = PinScope.SIDEBAR, sidebarPins = true, scratch = false)
        assertEquals("sessions.pin", channel.lastRequest?.method)
        assertEquals("sidebar", channel.lastRequest?.params?.str("scope"))
        assertEquals(true, channel.lastRequest?.params?.get("pinned")?.jsonPrimitive?.booleanOrNull)

        client.pin("s-scratch", pinned = true, scope = PinScope.PROJECT, sidebarPins = true, scratch = true)
        assertEquals("project", channel.lastRequest?.params?.str("scope"))

        client.pin("s1", pinned = false, scope = PinScope.SIDEBAR, sidebarPins = true)
        assertFalse(channel.lastRequest!!.params.containsKey("scope"))
        assertEquals(false, channel.lastRequest?.params?.get("pinned")?.jsonPrimitive?.booleanOrNull)

        // tasks.update (pinScope sent only with pinned = true)
        client.updateTask("t1", pinned = true, pinScope = PinScope.SIDEBAR, sidebarPins = true)
        assertEquals("tasks.update", channel.lastRequest?.method)
        assertEquals("sidebar", channel.lastRequest?.params?.str("pinScope"))
        assertEquals(true, channel.lastRequest?.params?.get("pinned")?.jsonPrimitive?.booleanOrNull)

        client.updateTask("t1", pinned = false, pinScope = PinScope.SIDEBAR, sidebarPins = true)
        assertFalse(channel.lastRequest!!.params.containsKey("pinScope"))
        assertEquals(false, channel.lastRequest?.params?.get("pinned")?.jsonPrimitive?.booleanOrNull)

        // projects.pin (regular project, No project with path: null, unpin omits scope)
        client.pinProject("/work/app", pinned = true, scope = PinScope.SIDEBAR, sidebarPins = true)
        assertEquals("projects.pin", channel.lastRequest?.method)
        assertEquals("/work/app", channel.lastRequest?.params?.str("path"))
        assertEquals("sidebar", channel.lastRequest?.params?.str("scope"))

        client.pinProject(null, pinned = true, scope = PinScope.GLOBAL, sidebarPins = true)
        assertEquals(JsonNull, channel.lastRequest?.params?.get("path"))
        assertEquals("global", channel.lastRequest?.params?.str("scope"))

        client.pinProject("/work/app", pinned = false, scope = PinScope.SIDEBAR, sidebarPins = true)
        assertFalse(channel.lastRequest!!.params.containsKey("scope"))

        // bots.groups and bots.pin
        val groups = client.botGroups()
        assertEquals(PinScope.SIDEBAR, groups.pins["b1"]?.pinScope)

        client.pinBot("b1", pinned = true, scope = PinScope.SIDEBAR, sidebarPins = true)
        assertEquals("bots.pin", channel.lastRequest?.method)
        assertEquals("b1", channel.lastRequest?.params?.str("botId"))
        assertEquals(true, channel.lastRequest?.params?.get("pinned")?.jsonPrimitive?.booleanOrNull)
        assertEquals("sidebar", channel.lastRequest?.params?.str("scope"))

        client.pinBot("b1", pinned = false, scope = PinScope.SIDEBAR, sidebarPins = true)
        assertFalse(channel.lastRequest!!.params.containsKey("scope"))
    }

    @Test
    fun `older host without sidebarPins never receives new values or methods`() = runBlocking<Unit> {
        val channel = FixtureChannel()
        channel.respondOk("sessions.pin")
        channel.respondOk("projects.pin")
        channel.respondJson(
            "tasks.update",
            """
            {
              "id":"t1","projectPath":"/work/app","title":"T","status":"running","workflowId":"wf","workflowName":"WF",
              "createdAt":1.0,"updatedAt":2.0,"pinnedAt":10.0,
              "text":"","pace":"auto",
              "workflow":{"id":"wf","name":"WF","steps":[]},
              "rounds":[]
            }
            """.trimIndent(),
        )
        channel.fail("bots.groups", "unknown_method", "Method not found")
        val client = HostClient(channel)

        // sessions.pin: sidebar and scratch+project are rejected before touching the wire
        assertThrows(HostRpcException::class.java) {
            runBlocking { client.pin("s1", pinned = true, scope = PinScope.SIDEBAR, sidebarPins = false) }
        }
        assertThrows(HostRpcException::class.java) {
            runBlocking { client.pin("s-scratch", pinned = true, scope = PinScope.PROJECT, sidebarPins = false, scratch = true) }
        }
        assertTrue(channel.recorded.isEmpty())

        // Existing two session places still work on older hosts
        client.pin("s1", pinned = true, scope = PinScope.PROJECT, sidebarPins = false, scratch = false)
        assertEquals("project", channel.lastRequest?.params?.str("scope"))
        client.pin("s1", pinned = true, scope = PinScope.GLOBAL, sidebarPins = false, scratch = false)
        assertEquals("global", channel.lastRequest?.params?.str("scope"))

        // tasks.update: rejects any pinScope before wire; pin without pinScope succeeds
        channel.clearRecorded()
        assertThrows(HostRpcException::class.java) {
            runBlocking { client.updateTask("t1", pinned = true, pinScope = PinScope.SIDEBAR, sidebarPins = false) }
        }
        assertThrows(HostRpcException::class.java) {
            runBlocking { client.updateTask("t1", pinned = true, pinScope = PinScope.PROJECT, sidebarPins = false) }
        }
        assertThrows(HostRpcException::class.java) {
            runBlocking { client.updateTask("t1", pinned = true, pinScope = PinScope.GLOBAL, sidebarPins = false) }
        }
        assertTrue(channel.recorded.isEmpty())

        client.updateTask("t1", pinned = true, pinScope = null, sidebarPins = false)
        assertEquals("tasks.update", channel.lastRequest?.method)
        assertEquals(true, channel.lastRequest?.params?.get("pinned")?.jsonPrimitive?.booleanOrNull)
        assertFalse(channel.lastRequest!!.params.containsKey("pinScope"))

        // projects.pin: rejects sidebar before wire; global omits scope
        channel.clearRecorded()
        assertThrows(HostRpcException::class.java) {
            runBlocking { client.pinProject("/work/app", pinned = true, scope = PinScope.SIDEBAR, sidebarPins = false) }
        }
        assertTrue(channel.recorded.isEmpty())

        client.pinProject("/work/app", pinned = true, scope = PinScope.GLOBAL, sidebarPins = false)
        assertEquals("projects.pin", channel.lastRequest?.method)
        assertEquals(true, channel.lastRequest?.params?.get("pinned")?.jsonPrimitive?.booleanOrNull)
        assertFalse(channel.lastRequest!!.params.containsKey("scope"))

        // bots.pin: rejected before wire; bots.groups falls back to empty on unknown_method
        channel.clearRecorded()
        assertThrows(HostRpcException::class.java) {
            runBlocking { client.pinBot("b1", pinned = true, scope = PinScope.GLOBAL, sidebarPins = false) }
        }
        assertTrue(channel.recorded.isEmpty())
        assertEquals(BotGroupsState.EMPTY, client.botGroups())
    }
}
