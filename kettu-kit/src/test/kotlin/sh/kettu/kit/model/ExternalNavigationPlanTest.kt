package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class ExternalNavigationPlanTest {

    @Test
    fun `synthesizes contextual back stacks across all session origins`() {
        // 1. Session in a known project -> [Project, Session]
        val projectCtx = ExternalSessionContext(
            hostId = "h1",
            sessionId = "s1",
            origin = SessionOrigin.USER,
            projectPath = "/code/habit-tracker",
            projectKnown = true,
        )
        assertEquals(
            ExternalNavigationAction.Replace(
                tab = ExternalNavTab.SESSIONS,
                stack = listOf(
                    ExternalNavRoute.Project("h1", "/code/habit-tracker"),
                    ExternalNavRoute.Session("h1", "s1"),
                ),
                needsBackfill = false,
            ),
            ExternalNavigationPlanner.planSession(
                currentTab = ExternalNavTab.SESSIONS,
                currentStacks = emptyMap(),
                hostId = "h1",
                sessionId = "s1",
                context = projectCtx,
            ),
        )

        // 2. Scratch session -> [NoProject, Session]
        val scratchCtx = ExternalSessionContext(
            hostId = "h1",
            sessionId = "s2",
            origin = SessionOrigin.USER,
            scratch = true,
        )
        assertEquals(
            ExternalNavigationAction.Replace(
                tab = ExternalNavTab.SESSIONS,
                stack = listOf(
                    ExternalNavRoute.NoProject("h1"),
                    ExternalNavRoute.Session("h1", "s2"),
                ),
                needsBackfill = false,
            ),
            ExternalNavigationPlanner.planSession(
                currentTab = ExternalNavTab.SESSIONS,
                currentStacks = emptyMap(),
                hostId = "h1",
                sessionId = "s2",
                context = scratchCtx,
            ),
        )

        // 3. Bot main chat -> [Bot]
        val botMainCtx = ExternalSessionContext(
            hostId = "h1",
            sessionId = "s-bot-main",
            origin = SessionOrigin.BOT_MAIN,
            botId = "dev",
            botKnown = true,
        )
        assertEquals(
            ExternalNavigationAction.Replace(
                tab = ExternalNavTab.SESSIONS,
                stack = listOf(ExternalNavRoute.Bot("h1", "dev")),
                needsBackfill = false,
            ),
            ExternalNavigationPlanner.planSession(
                currentTab = ExternalNavTab.SESSIONS,
                currentStacks = emptyMap(),
                hostId = "h1",
                sessionId = "s-bot-main",
                context = botMainCtx,
            ),
        )

        // 4. Bot work session -> [Bot, Session]
        val botWorkCtx = ExternalSessionContext(
            hostId = "h2",
            sessionId = "s-work",
            origin = SessionOrigin.BOT_WORK,
            botId = "dev",
            botHomeHostId = "h1",
            botKnown = true,
        )
        assertEquals(
            ExternalNavigationAction.Replace(
                tab = ExternalNavTab.SESSIONS,
                stack = listOf(
                    ExternalNavRoute.Bot("h1", "dev"),
                    ExternalNavRoute.Session("h2", "s-work"),
                ),
                needsBackfill = false,
            ),
            ExternalNavigationPlanner.planSession(
                currentTab = ExternalNavTab.SESSIONS,
                currentStacks = emptyMap(),
                hostId = "h2",
                sessionId = "s-work",
                context = botWorkCtx,
            ),
        )

        // 5. Workflow task step -> [Project, Task, Session]
        val taskStepCtx = ExternalSessionContext(
            hostId = "h1",
            sessionId = "s-design",
            origin = SessionOrigin.TASK,
            projectPath = "/code/habit-tracker",
            taskId = "t-export",
            projectKnown = true,
        )
        assertEquals(
            ExternalNavigationAction.Replace(
                tab = ExternalNavTab.SESSIONS,
                stack = listOf(
                    ExternalNavRoute.Project("h1", "/code/habit-tracker"),
                    ExternalNavRoute.Task("h1", "t-export"),
                    ExternalNavRoute.Session("h1", "s-design"),
                ),
                needsBackfill = false,
            ),
            ExternalNavigationPlanner.planSession(
                currentTab = ExternalNavTab.SESSIONS,
                currentStacks = emptyMap(),
                hostId = "h1",
                sessionId = "s-design",
                context = taskStepCtx,
            ),
        )

        // 6. Routine run -> ROUTINES tab [Routine, RoutineRun]
        val routineCtx = ExternalSessionContext(
            hostId = "h1",
            sessionId = "s-run",
            origin = SessionOrigin.ROUTINE,
            routineId = "r-nightly",
        )
        assertEquals(
            ExternalNavigationAction.Replace(
                tab = ExternalNavTab.ROUTINES,
                stack = listOf(
                    ExternalNavRoute.Routine("h1", "r-nightly"),
                    ExternalNavRoute.RoutineRun("h1", "s-run"),
                ),
                needsBackfill = false,
            ),
            ExternalNavigationPlanner.planSession(
                currentTab = ExternalNavTab.SESSIONS,
                currentStacks = emptyMap(),
                hostId = "h1",
                sessionId = "s-run",
                context = routineCtx,
                hintRoutine = true,
            ),
        )

        // 7. Already viewing the target session -> KeepCurrent
        assertEquals(
            ExternalNavigationAction.KeepCurrent,
            ExternalNavigationPlanner.planSession(
                currentTab = ExternalNavTab.SESSIONS,
                currentStacks = mapOf(
                    ExternalNavTab.SESSIONS to listOf(
                        ExternalNavRoute.Project("h1", "/code/habit-tracker"),
                        ExternalNavRoute.Session("h1", "s1"),
                    ),
                ),
                hostId = "h1",
                sessionId = "s1",
                context = projectCtx,
            ),
        )
    }

    @Test
    fun `parses and plans system App Shortcut deep links and shortcut IDs`() {
        assertEquals(
            ExternalShortcutPlan(
                tab = ExternalNavTab.SESSIONS,
                destination = ExternalShortcutDestination.NewSession(hostId = null),
            ),
            ExternalNavigationPlanner.planShortcutUri("kettu://new-session"),
        )
        assertEquals(
            ExternalShortcutPlan(
                tab = ExternalNavTab.SESSIONS,
                destination = ExternalShortcutDestination.NewSession(hostId = "macbook-pro"),
            ),
            ExternalNavigationPlanner.planShortcutUri("kettu://new-session?host=macbook-pro"),
        )
        assertEquals(
            ExternalShortcutPlan(
                tab = ExternalNavTab.SESSIONS,
                destination = ExternalShortcutDestination.Requests,
            ),
            ExternalNavigationPlanner.planShortcutUri("kettu://requests"),
        )
        assertEquals(
            ExternalShortcutPlan(
                tab = ExternalNavTab.SESSIONS,
                destination = ExternalShortcutDestination.Requests,
            ),
            ExternalNavigationPlanner.planShortcutUri(ExternalNavigationPlanner.SHORTCUT_REQUESTS),
        )
        assertEquals(
            ExternalShortcutPlan(
                tab = ExternalNavTab.SESSIONS,
                destination = ExternalShortcutDestination.Search(query = "streak reset"),
            ),
            ExternalNavigationPlanner.planShortcutUri("kettu://search?q=streak+reset"),
        )
        assertEquals(
            ExternalShortcutPlan(
                tab = ExternalNavTab.SESSIONS,
                destination = ExternalShortcutDestination.Search(query = null),
            ),
            ExternalNavigationPlanner.planShortcutUri(ExternalNavigationPlanner.SHORTCUT_SEARCH),
        )
        assertEquals(
            ExternalShortcutPlan(
                tab = ExternalNavTab.SESSIONS,
                destination = ExternalShortcutDestination.ScanPairingCode,
            ),
            ExternalNavigationPlanner.planShortcutUri("kettu://pair"),
        )

        val scopedUsage = ExternalNavigationPlanner.planShortcutUri(
            raw = "kettu://usage/build-box",
            currentHostFilter = "macbook-pro",
        )
        assertEquals(ExternalNavTab.USAGE, scopedUsage?.tab)
        assertEquals(ExternalShortcutDestination.Usage(hostId = "build-box"), scopedUsage?.destination)
        assertTrue(scopedUsage?.needsHostScopedPush == true)

        val unscopedUsage = ExternalNavigationPlanner.planShortcutUri(
            raw = "kettu://usage",
            currentHostFilter = "macbook-pro",
        )
        assertFalse(unscopedUsage?.needsHostScopedPush == true)

        assertNull(ExternalNavigationPlanner.planShortcutUri("https://example.com/search"))
        assertNull(ExternalNavigationPlanner.planShortcutUri("kettu://unknown-route"))
        assertNull(ExternalNavigationPlanner.planShortcutUri("kettu://search\nnewline"))
    }
}
