package cn.sparkon.tutti.app

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.model.BotChat
import sh.kettu.kit.model.BotChatKind
import sh.kettu.kit.model.BotSessionRef
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.ExternalNavTab
import sh.kettu.kit.model.ExternalNavigationAction
import sh.kettu.kit.model.ExternalNavigationPlanner
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.SessionView

class ExternalNavigationAppTest {

    private fun multiChatBot(
        id: String = "bot-ops",
        mainSessionId: String = "s-main",
        defaultChatId: String = "chat-default",
    ): BotView = BotView(
        id = id,
        name = "Ops Bot",
        mainSessionId = mainSessionId,
        defaultChatId = defaultChatId,
        chats = listOf(
            BotChat(
                id = defaultChatId,
                kind = BotChatKind.MAIN,
                sessionId = mainSessionId,
                title = "Default",
                archived = false,
            ),
            BotChat(
                id = "chat-tg-1",
                kind = BotChatKind.CHANNEL,
                sessionId = "s-tg-1",
                title = "Ops Telegram",
                archived = false,
            ),
        ),
    )

    private fun botSummary(
        sessionId: String,
        origin: SessionOrigin,
        botId: String = "bot-ops",
        homeHostId: String? = "h1",
        includeBotRef: Boolean = true,
    ): SessionSummary = SessionSummary(
        id = sessionId,
        agentId = "claude-code",
        projectPath = "/work/repo",
        title = "Bot session",
        status = SessionStatus.READY,
        origin = origin,
        bot = if (includeBotRef) {
            BotSessionRef(
                botId = botId,
                role = if (origin == SessionOrigin.BOT_MAIN) BotSessionRef.Role.MAIN else BotSessionRef.Role.WORK,
                homeHostId = homeHostId,
            )
        } else {
            null
        },
    )

    @Test
    fun `resolves BOT_MAIN default and channel chats to BotChat AppRoute instead of BotPage overview`() {
        val bot = multiChatBot()
        val hostStates = mapOf(
            "h1" to HostUiState(
                id = "h1",
                name = "Linux Box",
                bots = listOf(bot),
                sessions = listOf(
                    botSummary("s-main", SessionOrigin.BOT_MAIN),
                    botSummary("s-tg-1", SessionOrigin.BOT_MAIN),
                    botSummary("s-unlisted", SessionOrigin.BOT_MAIN),
                ),
            ),
        )

        // Default Bot chat notification -> [BotPage, BotChat(chat-default)]
        val mainCtx = resolveExternalSessionContext("h1", "s-main", hostStates)
        assertNotNull(mainCtx)
        assertEquals("chat-default", mainCtx?.botChatId)
        val mainAction = ExternalNavigationPlanner.planSession(
            currentTab = ExternalNavTab.SESSIONS,
            currentStacks = emptyMap(),
            hostId = "h1",
            sessionId = "s-main",
            context = mainCtx,
        ) as ExternalNavigationAction.Replace
        assertEquals(
            listOf(
                AppRoute.BotPage("h1", "bot-ops"),
                AppRoute.BotChat(hostId = "h1", botId = "bot-ops", chatId = "chat-default"),
            ),
            mainAction.stack.map { it.toAppRoute() },
        )

        // Secondary/channel Bot chat notification -> [BotPage, BotChat(chat-tg-1)]
        val channelCtx = resolveExternalSessionContext("h1", "s-tg-1", hostStates)
        assertEquals("chat-tg-1", channelCtx?.botChatId)
        val channelAction = ExternalNavigationPlanner.planSession(
            currentTab = ExternalNavTab.SESSIONS,
            currentStacks = emptyMap(),
            hostId = "h1",
            sessionId = "s-tg-1",
            context = channelCtx,
        ) as ExternalNavigationAction.Replace
        assertEquals(
            listOf(
                AppRoute.BotPage("h1", "bot-ops"),
                AppRoute.BotChat(hostId = "h1", botId = "bot-ops", chatId = "chat-tg-1"),
            ),
            channelAction.stack.map { it.toAppRoute() },
        )

        // BOT_MAIN session not yet present in bot.chats preserves sessionId -> [BotPage, Session(s-unlisted)]
        val unlistedCtx = resolveExternalSessionContext("h1", "s-unlisted", hostStates)
        assertNull(unlistedCtx?.botChatId)
        val unlistedAction = ExternalNavigationPlanner.planSession(
            currentTab = ExternalNavTab.SESSIONS,
            currentStacks = emptyMap(),
            hostId = "h1",
            sessionId = "s-unlisted",
            context = unlistedCtx,
        ) as ExternalNavigationAction.Replace
        assertEquals(
            listOf(
                AppRoute.BotPage("h1", "bot-ops"),
                AppRoute.Session(SessionRef("h1", "s-unlisted")),
            ),
            unlistedAction.stack.map { it.toAppRoute() },
        )
    }

    @Test
    fun `matches Bot chat without summary bot ref and distinguishes BotPage from BotChat in active stack`() {
        val bot = multiChatBot()
        val hostStates = mapOf(
            "h1" to HostUiState(
                id = "h1",
                name = "Linux Box",
                bots = listOf(bot),
                sessions = listOf(botSummary("s-tg-1", SessionOrigin.BOT_MAIN, includeBotRef = false)),
            ),
        )

        val ctx = resolveExternalSessionContext("h1", "s-tg-1", hostStates)
        assertEquals("bot-ops", ctx?.botId)
        assertEquals("chat-tg-1", ctx?.botChatId)
        assertTrue(ctx?.botKnown == true)

        // Currently on BotPage overview -> tapping notification opens BotChat(chat-tg-1).
        val fromOverview = ExternalNavigationPlanner.planSession(
            currentTab = ExternalNavTab.SESSIONS,
            currentStacks = mapOf(
                ExternalNavTab.SESSIONS to listOf(AppRoute.BotPage("h1", "bot-ops").toExternalRoute(hostStates)),
            ),
            hostId = "h1",
            sessionId = "s-tg-1",
            context = ctx,
        ) as ExternalNavigationAction.Replace
        assertEquals(
            listOf(
                AppRoute.BotPage("h1", "bot-ops"),
                AppRoute.BotChat("h1", "bot-ops", "chat-tg-1"),
            ),
            fromOverview.stack.map { it.toAppRoute() },
        )

        // Currently on chat-default -> tapping chat-tg-1 switches to chat-tg-1.
        val fromOtherChat = ExternalNavigationPlanner.planSession(
            currentTab = ExternalNavTab.SESSIONS,
            currentStacks = mapOf(
                ExternalNavTab.SESSIONS to listOf(
                    AppRoute.BotPage("h1", "bot-ops").toExternalRoute(hostStates),
                    AppRoute.BotChat("h1", "bot-ops", "chat-default").toExternalRoute(hostStates),
                ),
            ),
            hostId = "h1",
            sessionId = "s-tg-1",
            context = ctx,
        ) as ExternalNavigationAction.Replace
        assertEquals(
            listOf(
                AppRoute.BotPage("h1", "bot-ops"),
                AppRoute.BotChat("h1", "bot-ops", "chat-tg-1"),
            ),
            fromOtherChat.stack.map { it.toAppRoute() },
        )

        // Already viewing chat-tg-1 -> KeepCurrent.
        assertEquals(
            ExternalNavigationAction.KeepCurrent,
            ExternalNavigationPlanner.planSession(
                currentTab = ExternalNavTab.SESSIONS,
                currentStacks = mapOf(
                    ExternalNavTab.SESSIONS to listOf(
                        AppRoute.BotPage("h1", "bot-ops").toExternalRoute(hostStates),
                        AppRoute.BotChat("h1", "bot-ops", "chat-tg-1").toExternalRoute(hostStates),
                    ),
                ),
                hostId = "h1",
                sessionId = "s-tg-1",
                context = ctx,
            ),
        )
    }

    @Test
    fun `cold-start SessionView fallback resolves cross-host BOT_WORK session to target Session route`() {
        val bot = multiChatBot()
        val hostStates = mapOf(
            "h-home" to HostUiState(id = "h-home", name = "Home Mac", bots = listOf(bot)),
            "h-work" to HostUiState(id = "h-work", name = "Linux Worker"),
        )
        val coldView = SessionView(
            id = "s-work-9",
            agentId = "claude-code",
            projectPath = "/srv/api",
            status = SessionStatus.READY,
            origin = SessionOrigin.BOT_WORK,
            bot = BotSessionRef(
                botId = "bot-ops",
                role = BotSessionRef.Role.WORK,
                homeHostId = "h-home",
            ),
        )

        val ctx = resolveExternalSessionContext(
            hostId = "h-work",
            sessionId = "s-work-9",
            hostStatesById = hostStates,
            view = coldView,
        )
        assertNotNull(ctx)
        assertTrue(ctx?.botKnown == true)
        assertEquals("h-home", ctx?.botHomeHostId)

        val action = ExternalNavigationPlanner.planSession(
            currentTab = ExternalNavTab.SESSIONS,
            currentStacks = emptyMap(),
            hostId = "h-work",
            sessionId = "s-work-9",
            context = ctx,
        ) as ExternalNavigationAction.Replace
        assertEquals(
            listOf(
                AppRoute.BotPage("h-home", "bot-ops"),
                AppRoute.Session(SessionRef("h-work", "s-work-9")),
            ),
            action.stack.map { it.toAppRoute() },
        )
    }
}
