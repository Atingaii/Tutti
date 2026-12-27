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

        // 3. Bot main chat -> [Bot, BotChat] preserving target chatId & sessionId
        val botMainCtx = ExternalSessionContext(
            hostId = "h1",
            sessionId = "s-bot-main",
            origin = SessionOrigin.BOT_MAIN,
            botId = "dev",
            botChatId = "chat-main",
            botKnown = true,
        )
        assertEquals(
            ExternalNavigationAction.Replace(
                tab = ExternalNavTab.SESSIONS,
                stack = listOf(
                    ExternalNavRoute.Bot("h1", "dev"),
                    ExternalNavRoute.BotChat(
                        hostId = "h1",
                        botId = "dev",
                        chatId = "chat-main",
                        sessionId = "s-bot-main",
                    ),
                ),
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

    @Test
    fun `bot message notifications preserve target chat and session instead of landing on Bot overview`() {
        val secondaryChatCtx = ExternalSessionContext(
            hostId = "h1",
            sessionId = "s-bot-chat-2",
            origin = SessionOrigin.BOT_MAIN,
            botId = "dev",
            botChatId = "chat-2",
            botKnown = true,
        )

        // 1. Tapping a Bot notification while on Bot overview pushes the target BotChat (not KeepCurrent).
        assertEquals(
            ExternalNavigationAction.Replace(
                tab = ExternalNavTab.SESSIONS,
                stack = listOf(
                    ExternalNavRoute.Bot("h1", "dev"),
                    ExternalNavRoute.BotChat("h1", "dev", "chat-2", "s-bot-chat-2"),
                ),
                needsBackfill = false,
            ),
            ExternalNavigationPlanner.planSession(
                currentTab = ExternalNavTab.SESSIONS,
                currentStacks = mapOf(
                    ExternalNavTab.SESSIONS to listOf(ExternalNavRoute.Bot("h1", "dev")),
                ),
                hostId = "h1",
                sessionId = "s-bot-chat-2",
                context = secondaryChatCtx,
            ),
        )

        // 2. Tapping a notification for chat-2 while viewing chat-1 switches to chat-2 under the same Bot parent.
        assertEquals(
            ExternalNavigationAction.Replace(
                tab = ExternalNavTab.SESSIONS,
                stack = listOf(
                    ExternalNavRoute.Bot("h1", "dev"),
                    ExternalNavRoute.BotChat("h1", "dev", "chat-2", "s-bot-chat-2"),
                ),
                needsBackfill = false,
            ),
            ExternalNavigationPlanner.planSession(
                currentTab = ExternalNavTab.SESSIONS,
                currentStacks = mapOf(
                    ExternalNavTab.SESSIONS to listOf(
                        ExternalNavRoute.Bot("h1", "dev"),
                        ExternalNavRoute.BotChat("h1", "dev", "chat-1", "s-bot-chat-1"),
                    ),
                ),
                hostId = "h1",
                sessionId = "s-bot-chat-2",
                context = secondaryChatCtx,
            ),
        )

        // 3. Tapping a notification for the chat already on screen keeps the stack untouched.
        assertEquals(
            ExternalNavigationAction.KeepCurrent,
            ExternalNavigationPlanner.planSession(
                currentTab = ExternalNavTab.SESSIONS,
                currentStacks = mapOf(
                    ExternalNavTab.SESSIONS to listOf(
                        ExternalNavRoute.Bot("h1", "dev"),
                        ExternalNavRoute.BotChat("h1", "dev", "chat-2", "s-bot-chat-2"),
                    ),
                ),
                hostId = "h1",
                sessionId = "s-bot-chat-2",
                context = secondaryChatCtx,
            ),
        )

        // 4. Unresolved botChatId on a known Bot preserves sessionId directly as [Bot, Session].
        val unresolvedChatCtx = ExternalSessionContext(
            hostId = "h1",
            sessionId = "s-bot-unlisted",
            origin = SessionOrigin.BOT_MAIN,
            botId = "dev",
            botChatId = null,
            botKnown = true,
        )
        assertEquals(
            ExternalNavigationAction.Replace(
                tab = ExternalNavTab.SESSIONS,
                stack = listOf(
                    ExternalNavRoute.Bot("h1", "dev"),
                    ExternalNavRoute.Session("h1", "s-bot-unlisted"),
                ),
                needsBackfill = false,
            ),
            ExternalNavigationPlanner.planSession(
                currentTab = ExternalNavTab.SESSIONS,
                currentStacks = emptyMap(),
                hostId = "h1",
                sessionId = "s-bot-unlisted",
                context = unresolvedChatCtx,
            ),
        )

        // 5. Cold-start backfill upgrades [Session] into [Bot, BotChat] once Bot metadata loads.
        assertEquals(
            listOf(
                ExternalNavRoute.Bot("h1", "dev"),
                ExternalNavRoute.BotChat("h1", "dev", "chat-2", "s-bot-chat-2"),
            ),
            ExternalNavigationPlanner.backfillSession(
                tab = ExternalNavTab.SESSIONS,
                currentStack = listOf(ExternalNavRoute.Session("h1", "s-bot-chat-2")),
                context = secondaryChatCtx,
            ),
        )
    }
}
