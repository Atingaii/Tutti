package cn.sparkon.tutti.ui.home

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNotEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.SessionRef
import sh.kettu.kit.model.BotChat
import sh.kettu.kit.model.BotChatKind
import sh.kettu.kit.model.BotSessionRef
import sh.kettu.kit.model.BotStatus
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.BotWorkRequestEntry
import sh.kettu.kit.model.PendingPermission
import sh.kettu.kit.model.SessionAttention
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.ThreadRequest
import sh.kettu.kit.model.ToolEntry

class HomeNeedsYouAggregationTest {

    private fun regularSession(
        id: String,
        title: String,
        updatedAt: Double,
        waiting: Boolean = true,
        agentId: String = "codex",
    ): SessionSummary = SessionSummary(
        id = id,
        agentId = agentId,
        projectPath = "/work/app",
        title = title,
        status = if (waiting) SessionStatus.AWAITING_PERMISSION else SessionStatus.READY,
        permissionCount = if (waiting) 1 else 0,
        attention = if (waiting) SessionAttention.PERMISSION else SessionAttention.NONE,
        createdAt = updatedAt - 1000.0,
        updatedAt = updatedAt,
        origin = SessionOrigin.USER,
    )

    private fun botMainSession(
        id: String,
        botId: String,
        botName: String,
        updatedAt: Double,
        waiting: Boolean = true,
    ): SessionSummary = SessionSummary(
        id = id,
        agentId = "claude-code",
        projectPath = "/work/bot",
        title = "$botName main",
        status = if (waiting) SessionStatus.AWAITING_PERMISSION else SessionStatus.READY,
        permissionCount = if (waiting) 1 else 0,
        attention = if (waiting) SessionAttention.PERMISSION else SessionAttention.NONE,
        createdAt = updatedAt - 1000.0,
        updatedAt = updatedAt,
        origin = SessionOrigin.BOT_MAIN,
        bot = BotSessionRef(
            botId = botId,
            botName = botName,
            role = BotSessionRef.Role.MAIN,
            homeHostId = "host-1",
        ),
    )

    private fun botWorkSession(
        id: String,
        botId: String,
        botName: String,
        updatedAt: Double,
        waiting: Boolean = true,
    ): SessionSummary = SessionSummary(
        id = id,
        agentId = "claude-code",
        projectPath = "/work/repo",
        title = "Fix build",
        status = if (waiting) SessionStatus.AWAITING_PERMISSION else SessionStatus.READY,
        permissionCount = if (waiting) 1 else 0,
        attention = if (waiting) SessionAttention.PERMISSION else SessionAttention.NONE,
        createdAt = updatedAt - 1000.0,
        updatedAt = updatedAt,
        origin = SessionOrigin.BOT_WORK,
        bot = BotSessionRef(
            botId = botId,
            botName = botName,
            role = BotSessionRef.Role.WORK,
            homeHostId = "host-1",
        ),
    )

    private fun botView(
        id: String,
        name: String,
        status: BotStatus = BotStatus.NEEDS_YOU,
        needsYouCount: Int = 1,
        mainSessionId: String? = "s-bot-main-$id",
        defaultChatId: String = "chat-main-$id",
        lastActivityAt: Double = 5_000.0,
    ): BotView = BotView(
        id = id,
        name = name,
        status = status,
        needsYouCount = needsYouCount,
        mainSessionId = mainSessionId,
        defaultChatId = defaultChatId,
        chats = listOf(
            BotChat(
                id = defaultChatId,
                kind = BotChatKind.MAIN,
                sessionId = mainSessionId,
                title = "",
                archived = false,
                createdAt = 1_000.0,
                updatedAt = lastActivityAt,
            ),
        ),
        createdAt = 1_000.0,
        updatedAt = lastActivityAt,
        lastActivityAt = lastActivityAt,
    )

    @Test
    fun `waiting Bot main session reported only via bots_list appears in Home Needs you`() {
        val bot = botView(
            id = "bot-ops",
            name = "Ops Assistant",
            status = BotStatus.NEEDS_YOU,
            needsYouCount = 1,
            mainSessionId = "s-bot-ops-main",
            defaultChatId = "chat-ops-main",
            lastActivityAt = 10_000.0,
        )

        val result = HomeNeedsYouAggregator.aggregate(
            hosts = listOf(
                HomeNeedsYouHostData(
                    hostId = "host-1",
                    hostName = "Linux Box",
                    sessions = emptyList(),
                    bots = listOf(bot),
                ),
            ),
        )

        assertEquals(1, result.size)
        val item = result.single()
        assertEquals("home_needs_bot_host-1_bot-ops", item.key)
        assertEquals("Ops Assistant", item.title)
        assertEquals(10_000.0, item.timestampMs, 0.001)
        assertTrue(item.kind is HomeNeedsYouItem.Kind.BotMain)
        assertEquals(
            AppRoute.BotChat(hostId = "host-1", botId = "bot-ops", chatId = "chat-ops-main"),
            item.destination,
        )
    }

    @Test
    fun `deduplicates Bot waiting state when present in both bot_main session and bots_list`() {
        val bot = botView(
            id = "bot-ops",
            name = "Ops Assistant",
            status = BotStatus.NEEDS_YOU,
            needsYouCount = 1,
            mainSessionId = "s-bot-ops-main",
            defaultChatId = "chat-ops-main",
            lastActivityAt = 10_000.0,
        )
        val hydratedMain = botMainSession(
            id = "s-bot-ops-main",
            botId = "bot-ops",
            botName = "Ops Assistant",
            updatedAt = 12_000.0,
            waiting = true,
        )

        val result = HomeNeedsYouAggregator.aggregate(
            hosts = listOf(
                HomeNeedsYouHostData(
                    hostId = "host-1",
                    hostName = "Linux Box",
                    sessions = listOf(hydratedMain, hydratedMain),
                    bots = listOf(bot, bot),
                ),
            ),
            summaryResolver = { _, sid -> if (sid == "s-bot-ops-main") "Confirm deployment target?" else null },
        )

        assertEquals(1, result.size)
        val item = result.single()
        assertEquals("home_needs_bot_host-1_bot-ops", item.key)
        assertEquals("Ops Assistant", item.title)
        assertEquals("Confirm deployment target?", item.summary)
        assertEquals(12_000.0, item.timestampMs, 0.001)
        assertEquals(
            AppRoute.BotChat(hostId = "host-1", botId = "bot-ops", chatId = "chat-ops-main"),
            item.destination,
        )
    }

    @Test
    fun `does not double count when Bot needsYouCount is already covered by waiting bot_work session`() {
        val bot = botView(
            id = "bot-dev",
            name = "Dev Bot",
            status = BotStatus.NEEDS_YOU,
            needsYouCount = 1,
            mainSessionId = "s-bot-dev-main",
            lastActivityAt = 9_000.0,
        )
        val work = botWorkSession(
            id = "s-work-1",
            botId = "bot-dev",
            botName = "Dev Bot",
            updatedAt = 9_500.0,
            waiting = true,
        )

        val result = HomeNeedsYouAggregator.aggregate(
            hosts = listOf(
                HomeNeedsYouHostData(
                    hostId = "host-1",
                    hostName = "Mac Studio",
                    sessions = listOf(work),
                    bots = listOf(bot),
                ),
            ),
        )

        assertEquals(1, result.size)
        assertEquals("home_needs_botwork_host-1_s-work-1", result.single().key)
    }

    @Test
    fun `combines normal waiting sessions and waiting Bots sorted newest first with non-colliding keys`() {
        val sharedRawId = "codex_0196a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b"
        val olderSession = regularSession(id = "s-old", title = "Old PR review", updatedAt = 5_000.0)
        val collidingSession = regularSession(id = sharedRawId, title = "Same raw ID session", updatedAt = 15_000.0)
        val idleBot = botView(
            id = "bot-idle",
            name = "Idle Bot",
            status = BotStatus.IDLE,
            needsYouCount = 0,
            lastActivityAt = 99_000.0,
        )
        val collidingBot = botView(
            id = sharedRawId,
            name = "Same raw ID Bot",
            status = BotStatus.NEEDS_YOU,
            needsYouCount = 1,
            mainSessionId = "s-bot-main-colliding",
            defaultChatId = "chat-colliding",
            lastActivityAt = 20_000.0,
        )

        val result = HomeNeedsYouAggregator.aggregate(
            hosts = listOf(
                HomeNeedsYouHostData(
                    hostId = "host-1",
                    hostName = "MacBook",
                    sessions = listOf(olderSession, collidingSession, collidingSession),
                    bots = listOf(idleBot, collidingBot),
                ),
            ),
        )

        assertEquals(3, result.size)
        // Sorted descending by timestamp: 20_000 (Bot) > 15_000 (Session) > 5_000 (Old session)
        assertEquals("Same raw ID Bot", result[0].title)
        assertEquals("Same raw ID session", result[1].title)
        assertEquals("Old PR review", result[2].title)

        // Keys are cleanly namespaced and never collide even when Bot ID == Session ID
        assertNotEquals(result[0].key, result[1].key)
        assertEquals(3, result.map { it.key }.toSet().size)
        assertEquals(
            AppRoute.BotChat(hostId = "host-1", botId = sharedRawId, chatId = "chat-colliding"),
            result[0].destination,
        )
        assertEquals(
            AppRoute.Session(SessionRef("host-1", sharedRawId)),
            result[1].destination,
        )
    }

    @Test
    fun `excludes bots whose status is running or idle and sessions already optimistically answered`() {
        val runningBot = botView(id = "b-run", name = "Runner", status = BotStatus.RUNNING, needsYouCount = 0)
        val waitingBot = botView(
            id = "b-wait",
            name = "Waiter",
            status = BotStatus.NEEDS_YOU,
            needsYouCount = 1,
            mainSessionId = "s-answered",
        )
        val answeredSession = regularSession(id = "s-reg-answered", title = "Done", updatedAt = 8_000.0)

        val result = HomeNeedsYouAggregator.aggregate(
            hosts = listOf(
                HomeNeedsYouHostData(
                    hostId = "host-1",
                    hostName = "Mac",
                    sessions = listOf(answeredSession),
                    bots = listOf(runningBot, waitingBot),
                ),
            ),
            isAnsweredResolver = { _, sid -> sid == "s-answered" || sid == "s-reg-answered" },
        )

        assertTrue(result.isEmpty())
    }

    private fun permission(requestId: String, command: String = "npm test") = ThreadRequest.Permission(
        tool = ToolEntry(id = "tool-$requestId", title = command),
        permission = PendingPermission(requestId = requestId),
    )

    private fun passedOn(requestId: String, workSessionId: String = "s-work", workHostId: String? = null) =
        ThreadRequest.BotWorkRequest(
            BotWorkRequestEntry(
                id = "card-$requestId",
                workSessionId = workSessionId,
                workHostId = workHostId,
                permission = PendingPermission(requestId = requestId),
            ),
        )

    /** Home with the Bot's chat `s-main` and its work `s-work`, on `workHost`, and what each waits for. */
    private fun botAtWork(
        waiting: Map<String, List<ThreadRequest>>,
        workHost: String = "host-1",
        answered: Set<String> = emptySet(),
    ): List<HomeNeedsYouItem> {
        val main = botMainSession("s-main", "bot-ops", "Ops Assistant", updatedAt = 9_000.0)
        val work = botWorkSession("s-work", "bot-ops", "Ops Assistant", updatedAt = 9_000.0)
        val bot = botView(id = "bot-ops", name = "Ops Assistant", mainSessionId = "s-main", defaultChatId = "chat-1")
        return HomeNeedsYouAggregator.aggregate(
            hosts = listOf(
                // The computer with the work comes first, so the order they are read in does not matter.
                HomeNeedsYouHostData("host-2", "Studio", sessions = if (workHost == "host-2") listOf(work) else emptyList()),
                HomeNeedsYouHostData(
                    "host-1",
                    "Mac",
                    sessions = if (workHost == "host-1") listOf(work, main) else listOf(main),
                    bots = listOf(bot),
                ),
            ),
            isAnsweredResolver = { _, id -> id in answered },
            waitingResolver = { _, id -> waiting[id].orEmpty() },
            requestSummary = { _, request -> (request as ThreadRequest.Permission).tool.title },
        )
    }

    private val chat = AppRoute.BotChat(hostId = "host-1", botId = "bot-ops", chatId = "chat-1")

    @Test
    fun `a request of a Bot's work that its chat shows has one row, the chat's`() {
        val one = botAtWork(mapOf("s-main" to listOf(passedOn("p1")), "s-work" to listOf(permission("p1"))))
        assertEquals(listOf<AppRoute>(chat), one.map { it.destination })

        val elsewhere = botAtWork(
            mapOf("s-main" to listOf(passedOn("p1", workHostId = "host-2")), "s-work" to listOf(permission("p1"))),
            workHost = "host-2",
        )
        assertEquals(listOf<AppRoute>(chat), elsewhere.map { it.destination })
    }

    @Test
    fun `answering it in the chat does not bring the work back`() {
        val result = botAtWork(
            mapOf("s-main" to listOf(passedOn("p1")), "s-work" to listOf(permission("p1"))),
            answered = setOf("s-main"),
        )
        assertTrue(result.isEmpty())
    }

    @Test
    fun `a chat and a work that wait for different things both stay`() {
        val different = listOf(
            mapOf("s-main" to listOf(permission("p1")), "s-work" to listOf(permission("p1"))),
            mapOf("s-main" to listOf(passedOn("p1")), "s-work" to listOf(permission("p2"))),
            mapOf("s-main" to listOf(passedOn("p1", workSessionId = "s-other")), "s-work" to listOf(permission("p1"))),
            mapOf("s-main" to listOf(passedOn("p1", workHostId = "host-2")), "s-work" to listOf(permission("p1"))),
            mapOf("s-main" to listOf(passedOn("p1"))),
        )
        for (waiting in different) {
            assertEquals(2, botAtWork(waiting).size, waiting.toString())
        }
    }

    @Test
    fun `a work that waits for more than its chat shows says what is left`() {
        val result = botAtWork(
            mapOf(
                "s-main" to listOf(passedOn("p1")),
                "s-work" to listOf(permission("p1", "npm test"), permission("p2", "npm publish")),
            ),
        )
        assertEquals(2, result.size)
        assertEquals("npm publish", result.single { it.destination != chat }.summary)
    }
}
