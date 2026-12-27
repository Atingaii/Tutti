package sh.kettu.kit.model

import kotlinx.serialization.decodeFromString
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.KettuJson

class PinTypesAndPlacementTest {

    @Test
    fun `PinScope decodes known wire values and maps unknown values to null`() {
        assertEquals(PinScope.PROJECT, PinScope.fromWire("project"))
        assertEquals(PinScope.GLOBAL, PinScope.fromWire("global"))
        assertEquals(PinScope.SIDEBAR, PinScope.fromWire("sidebar"))
        assertNull(PinScope.fromWire(null))
        assertNull(PinScope.fromWire(""))
        assertNull(PinScope.fromWire("workspace"))
        assertNull(PinScope.fromWire("SIDEBAR"))
    }

    @Test
    fun `wire models decode pinScope and sidebarPins and ignore unknown pinScope values`() {
        val projectGlobal = KettuJson.decodeFromString<Project>(
            """{"path":"/p/a","name":"A","missing":false,"pinnedAt":100.0,"pinScope":"sidebar"}""",
        )
        assertTrue(projectGlobal.isPinned)
        assertTrue(projectGlobal.isPinnedGlobally)
        assertFalse(projectGlobal.isPinnedOnComputer)

        val projectLegacy = KettuJson.decodeFromString<Project>(
            """{"path":"/p/b","name":"B","missing":false,"pinnedAt":200.0}""",
        )
        assertTrue(projectLegacy.isPinned)
        assertFalse(projectLegacy.isPinnedGlobally)
        assertTrue(projectLegacy.isPinnedOnComputer)
        assertNull(projectLegacy.pinScope)

        val projectUnknownScope = KettuJson.decodeFromString<Project>(
            """{"path":"/p/c","name":"C","missing":false,"pinnedAt":300.0,"pinScope":"future_place"}""",
        )
        assertNull(projectUnknownScope.pinScope)
        assertTrue(projectUnknownScope.isPinnedOnComputer)

        val noProject = KettuJson.decodeFromString<NoProject>(
            """{"pinnedAt":400.0,"pinScope":"sidebar","sidebarPins":true,"pinnedBotOrder":["b1"],"pinnedProjectSort":"name"}""",
        )
        assertTrue(noProject.sidebarPins)
        assertTrue(noProject.isPinnedGlobally)
        assertEquals(listOf("b1"), noProject.pinnedBotOrder)
        assertEquals("name", noProject.pinnedProjectSort)

        val oldNoProject = KettuJson.decodeFromString<NoProject>("""{}""")
        assertFalse(oldNoProject.sidebarPins)
        assertNull(oldNoProject.pinScope)

        val sessionSidebar = KettuJson.decodeFromString<SessionSummary>(
            """
            {
              "id":"s1","agentId":"claude-code","projectPath":"/p/a","scratch":false,
              "status":"ready","createdAt":1.0,"updatedAt":2.0,"origin":"user",
              "pinnedAt":10.0,"pinScope":"sidebar"
            }
            """.trimIndent(),
        )
        assertEquals(PinScope.SIDEBAR, sessionSidebar.pinScope)
        assertTrue(sessionSidebar.isPinnedGlobally)

        val sessionUnknown = KettuJson.decodeFromString<SessionSummary>(
            """
            {
              "id":"s2","agentId":"claude-code","projectPath":"/p/a","scratch":false,
              "status":"ready","createdAt":1.0,"updatedAt":2.0,"origin":"user",
              "pinnedAt":10.0,"pinScope":"mystery"
            }
            """.trimIndent(),
        )
        assertNull(sessionUnknown.pinScope)
        assertTrue(sessionUnknown.isPinnedOnComputer)
        assertEquals(PinScope.GLOBAL, sessionUnknown.effectivePinScope)

        val taskGlobal = KettuJson.decodeFromString<TaskSummary>(
            """
            {
              "id":"t1","projectPath":"/p/a","title":"Ship","status":"running","workflowId":"wf","workflowName":"WF",
              "createdAt":1.0,"updatedAt":2.0,"pinnedAt":55.0,"pinScope":"sidebar"
            }
            """.trimIndent(),
        )
        assertTrue(taskGlobal.isPinnedGlobally)

        val taskUnknown = KettuJson.decodeFromString<TaskSummary>(
            """
            {
              "id":"t2","projectPath":"/p/a","title":"Old","status":"running","workflowId":"wf","workflowName":"WF",
              "createdAt":1.0,"updatedAt":2.0,"pinnedAt":55.0,"pinScope":"unsupported"
            }
            """.trimIndent(),
        )
        assertNull(taskUnknown.pinScope)
        assertTrue(taskUnknown.isPinnedOnComputer)
    }

    @Test
    fun `BotGroupsState and BotGroupsChanged event parse pins and ignore unknown scopes`() {
        val payload = KettuJson.parseToJsonElement(
            """
            {
              "groups": [],
              "pins": {
                "bot-1": { "pinnedAt": 100.0, "pinScope": "sidebar" },
                "bot-2": { "pinnedAt": 200.0 },
                "bot-3": { "pinnedAt": 300.0, "pinScope": "unknown_value" }
              }
            }
            """.trimIndent(),
        ) as JsonObject
        val state = BotGroupsState.fromJson(payload)
        assertEquals(3, state.pins.size)
        assertEquals(PinScope.SIDEBAR, state.pins["bot-1"]?.pinScope)
        assertTrue(state.pins["bot-1"]?.isGlobal == true)
        assertNull(state.pins["bot-2"]?.pinScope)
        assertFalse(state.pins["bot-2"]?.isGlobal == true)
        assertNull(state.pins["bot-3"]?.pinScope)

        val event = HostEventMessage.fromJsonOrNull(payload, "bot.groupsChanged")
        assertTrue(event is HostEventMessage.BotGroupsChanged)
        assertEquals(state.pins, (event as HostEventMessage.BotGroupsChanged).state.pins)
    }

    @Test
    fun `buildPinMenuSpec orders places, handles ticks, plain toggle, and older hosts`() {
        // Session on updated host, By-computer multi-host: 3 places in exact order, legacy pin ticks COMPUTER
        val sessionByComputer = buildPinMenuSpec(
            kind = PinTargetKind.SESSION,
            isPinned = true,
            rawScope = null,
            showComputerPlace = true,
            hostSupportsSidebarPins = true,
        ) as PinMenuSpec.Places
        assertEquals(
            listOf(PinPlace.PROJECT, PinPlace.COMPUTER, PinPlace.GLOBAL),
            sessionByComputer.options.map { it.place },
        )
        assertEquals(PinPlace.COMPUTER, sessionByComputer.currentPlace)
        assertTrue(sessionByComputer.showUnpin)
        assertTrue(sessionByComputer.options.all { it.enabled })

        // Session on updated host, Flat / 1-computer: COMPUTER omitted; computer-pinned ticks GLOBAL
        val sessionFlat = buildPinMenuSpec(
            kind = PinTargetKind.SESSION,
            isPinned = true,
            rawScope = PinScope.GLOBAL,
            showComputerPlace = false,
            hostSupportsSidebarPins = true,
        ) as PinMenuSpec.Places
        assertEquals(listOf(PinPlace.PROJECT, PinPlace.GLOBAL), sessionFlat.options.map { it.place })
        assertEquals(PinPlace.GLOBAL, sessionFlat.currentPlace)
        assertTrue(sessionFlat.showUnpin)

        // Project / No project / Bot on updated host, Flat / 1-computer: 1 place left -> PlainToggle
        for (kind in listOf(PinTargetKind.PROJECT, PinTargetKind.NO_PROJECT, PinTargetKind.BOT)) {
            val unpinned = buildPinMenuSpec(
                kind = kind,
                isPinned = false,
                rawScope = null,
                showComputerPlace = false,
                hostSupportsSidebarPins = true,
            ) as PinMenuSpec.PlainToggle
            assertFalse(unpinned.isPinned)
            assertEquals(PinPlace.GLOBAL, unpinned.targetPlace)

            val pinned = buildPinMenuSpec(
                kind = kind,
                isPinned = true,
                rawScope = PinScope.GLOBAL,
                showComputerPlace = false,
                hostSupportsSidebarPins = true,
            ) as PinMenuSpec.PlainToggle
            assertTrue(pinned.isPinned)
            assertEquals(PinPlace.GLOBAL, pinned.targetPlace)
        }

        // Older host without sidebarPins: GLOBAL disabled with UPDATE_HOST_FIRST; host places stay enabled
        val oldHostSession = buildPinMenuSpec(
            kind = PinTargetKind.SESSION,
            isPinned = false,
            rawScope = null,
            showComputerPlace = true,
            hostSupportsSidebarPins = false,
        ) as PinMenuSpec.Places
        assertEquals(listOf(PinPlace.PROJECT, PinPlace.COMPUTER, PinPlace.GLOBAL), oldHostSession.options.map { it.place })
        assertTrue(oldHostSession.options[0].enabled)
        assertTrue(oldHostSession.options[1].enabled)
        assertFalse(oldHostSession.options[2].enabled)
        assertEquals(PinPlaceOption.DisabledReason.UPDATE_HOST_FIRST, oldHostSession.options[2].disabledReason)
        assertFalse(oldHostSession.showUnpin)

        // Older host scratch session & task: no PROJECT option (older host doesn't support it), COMPUTER enabled, GLOBAL disabled
        for (kind in listOf(PinTargetKind.SCRATCH_SESSION, PinTargetKind.TASK, PinTargetKind.PROJECT, PinTargetKind.BOT)) {
            val oldSpec = buildPinMenuSpec(
                kind = kind,
                isPinned = false,
                rawScope = null,
                showComputerPlace = false,
                hostSupportsSidebarPins = false,
            ) as PinMenuSpec.Places
            assertEquals(listOf(PinPlace.COMPUTER, PinPlace.GLOBAL), oldSpec.options.map { it.place })
            assertTrue(oldSpec.options[0].enabled)
            assertFalse(oldSpec.options[1].enabled)
            assertEquals(PinPlaceOption.DisabledReason.UPDATE_HOST_FIRST, oldSpec.options[1].disabledReason)
        }
    }

    @Test
    fun `computeHomePinPlacement separates global, computer-pinned, and in-project in By-computer mode`() {
        val bots = listOf(
            HomePinBotInput("h2", "bot-b", BotPin(pinnedAt = 20.0, pinScope = PinScope.SIDEBAR), false, "h2:bot-b"),
            HomePinBotInput("h1", "bot-a", BotPin(pinnedAt = 10.0, pinScope = PinScope.SIDEBAR), false, "h1:bot-a"),
            HomePinBotInput("h1", "bot-local", null, localPhonePinned = true, payload = "h1:bot-local"),
            HomePinBotInput("h2", "bot-free", null, false, "h2:bot-free"),
        )
        val projects = listOf(
            HomePinProjectInput("h2", "/p2", false, pinnedAt = 200.0, pinScope = PinScope.SIDEBAR, payload = "h2:/p2"),
            HomePinProjectInput("h1", "/p1", false, pinnedAt = 100.0, pinScope = PinScope.SIDEBAR, payload = "h1:/p1"),
            HomePinProjectInput("h1", "/p-comp", false, pinnedAt = 50.0, pinScope = null, payload = "h1:/p-comp"),
            HomePinProjectInput("h1", "/p-free", false, pinnedAt = null, pinScope = null, payload = "h1:/p-free"),
        )
        val nodes = listOf(
            HomePinNodeInput("h2", "s-glob-2", false, pinnedAt = 100.0, pinScope = PinScope.SIDEBAR, payload = "h2:s-glob-2"),
            HomePinNodeInput("h1", "s-glob-1", false, pinnedAt = 100.0, pinScope = PinScope.SIDEBAR, payload = "h1:s-glob-1"),
            HomePinNodeInput("h1", "s-comp", false, pinnedAt = 50.0, pinScope = null, payload = "h1:s-comp"),
            HomePinNodeInput("h1", "t-proj", true, pinnedAt = 30.0, pinScope = PinScope.PROJECT, payload = "h1:t-proj"),
            HomePinNodeInput("h2", "s-free", false, pinnedAt = null, pinScope = null, payload = "h2:s-free"),
        )

        val res = computeHomePinPlacement(
            byComputerMulti = true,
            bots = bots,
            projects = projects,
            nodes = nodes,
        )

        // Top Pinned: only global items, sorted by pinnedAt asc then id
        assertEquals(listOf("h1:bot-a", "h2:bot-b"), res.pinned.bots)
        assertEquals(listOf("h1:/p1", "h2:/p2"), res.pinned.projects)
        assertEquals(listOf("h1:s-glob-1", "h2:s-glob-2"), res.pinned.nodes)
        assertEquals(6, res.pinned.totalCount)

        // Per-computer pinned under h1: local phone Bot + computer-pinned project + legacy computer-pinned session
        val h1Comp = res.computerPinnedByHost["h1"]!!
        assertEquals(listOf("h1:bot-local"), h1Comp.bots)
        assertEquals(listOf("h1:/p-comp"), h1Comp.projects)
        assertEquals(listOf("h1:s-comp"), h1Comp.nodes)
        assertNull(res.computerPinnedByHost["h2"])

        // Deduplicated remaining Bots and Projects
        assertEquals(listOf("h2:bot-free"), res.remainingBots)
        assertEquals(listOf("h1:/p-free"), res.remainingProjectsByHost["h1"])
        assertNull(res.remainingProjectsByHost["h2"])

        // Lifted nodes include global and computer-pinned, NOT in-project pinned or unpinned
        assertEquals(
            setOf("h1/session/s-glob-1", "h2/session/s-glob-2", "h1/session/s-comp"),
            res.liftedNodeKeys,
        )
    }

    @Test
    fun `computeHomePinPlacement puts computer-pinned after global inside each category in flat or single-host mode`() {
        val bots = listOf(
            HomePinBotInput("h1", "bot-comp", BotPin(pinnedAt = 5.0, pinScope = null), false, "bot-comp"),
            HomePinBotInput("h1", "bot-glob", BotPin(pinnedAt = 50.0, pinScope = PinScope.SIDEBAR), false, "bot-glob"),
            HomePinBotInput("h1", "bot-local", null, localPhonePinned = true, payload = "bot-local"),
        )
        val projects = listOf(
            HomePinProjectInput("h1", "/comp", false, pinnedAt = 1.0, pinScope = null, payload = "/comp"),
            HomePinProjectInput("h1", "/glob", false, pinnedAt = 99.0, pinScope = PinScope.SIDEBAR, payload = "/glob"),
        )
        val nodes = listOf(
            HomePinNodeInput("h1", "n-comp", false, pinnedAt = 1.0, pinScope = PinScope.GLOBAL, payload = "n-comp"),
            HomePinNodeInput("h1", "n-glob", false, pinnedAt = 99.0, pinScope = PinScope.SIDEBAR, payload = "n-glob"),
            HomePinNodeInput("h1", "n-proj", false, pinnedAt = 2.0, pinScope = PinScope.PROJECT, payload = "n-proj"),
        )

        val res = computeHomePinPlacement(
            byComputerMulti = false,
            bots = bots,
            projects = projects,
            nodes = nodes,
        )

        // Computer-pinned follow global inside each category even when their pinnedAt is earlier
        assertEquals(listOf("bot-glob", "bot-comp", "bot-local"), res.pinned.bots)
        assertEquals(listOf("/glob", "/comp"), res.pinned.projects)
        assertEquals(listOf("n-glob", "n-comp"), res.pinned.nodes)
        assertTrue(res.computerPinnedByHost.isEmpty())
        assertTrue(res.remainingBots.isEmpty())
        assertTrue(res.remainingProjectsByHost.isEmpty())
        assertEquals(setOf("h1/session/n-glob", "h1/session/n-comp"), res.liftedNodeKeys)
    }
}
