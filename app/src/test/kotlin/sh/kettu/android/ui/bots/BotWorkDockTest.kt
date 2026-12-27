package cn.sparkon.tutti.ui.bots

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Test
import sh.kettu.kit.model.BotRequest
import sh.kettu.kit.model.BotRequestStatus
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.BotWorkRequestEntry
import sh.kettu.kit.model.PendingPermission
import sh.kettu.kit.model.ThreadRequest
import sh.kettu.kit.model.ToolEntry

/** What the dock under a Bot's chat finds for a work that waits, and where its answer goes. */
class BotWorkDockTest {
    private val bot = BotView(id = "b1", name = "Ops", handle = "ops", agentId = "claude-code", mainSessionId = "s-main")

    private fun permission(id: String) = PendingPermission(requestId = id, options = emptyList())

    private fun ask(id: String) = ThreadRequest.Permission(
        tool = ToolEntry(id = "tool-$id", title = "pnpm build", permission = permission(id)),
        permission = permission(id),
    )

    private fun card(entryId: String, requestId: String, workSessionId: String = "s-work") =
        ThreadRequest.BotWorkRequest(
            BotWorkRequestEntry(id = entryId, workSessionId = workSessionId, permission = permission(requestId)),
        )

    private fun item(
        escalatedSessionId: String? = null,
        escalatedEntryId: String? = null,
        workHostId: String? = "h-work",
        workSessionId: String? = "s-work",
    ) = BotWorkApprovalItem(
        key = "req:r1",
        title = "Build",
        projectName = "app",
        hostName = "Studio",
        targetHost = null,
        workSessionId = workSessionId,
        workHostId = workHostId,
        escalatedEntryId = escalatedEntryId,
        escalatedSessionId = escalatedSessionId,
        workRequest = BotRequest(
            id = "r1",
            botId = "b1",
            sessionId = workSessionId,
            status = BotRequestStatus.WaitingUser,
            escalatedSessionId = escalatedSessionId,
        ),
    )

    private fun find(
        item: BotWorkApprovalItem,
        known: Map<String, List<ThreadRequest>>,
        total: Int = 1,
        botHostOnline: Boolean = true,
        refused: Set<ThreadRequest> = emptySet(),
    ) = findBotWorkAsk(
        item = item,
        botHostId = "h-bot",
        botHostOnline = botHostOnline,
        botMainSessionId = "s-main",
        totalApprovalCount = total,
        isRefused = { it in refused },
        waitingIn = { host, session -> known["$host/$session"].orEmpty() },
    )

    private fun mode(ask: BotWorkAsk?, online: Boolean = true, mainChat: Boolean = true, loading: Boolean = false) =
        resolveBotWorkDockMode(
            isOnline = online,
            isViewingBotMainChat = mainChat,
            bot = bot,
            ask = ask,
            isLoading = loading,
            fetchError = "gone",
        )

    @Test
    fun `a request that was not passed on is answered from its work session`() {
        val request = ask("p1")
        val found = find(item(), mapOf("h-work/s-work" to listOf(request)))!!
        assertEquals(request, found.request)
        assertEquals("h-work" to "s-work", found.hostId to found.sessionId)
        assertEquals(
            BotWorkApprovalRoute.Direct(
                targetHostId = "h-work",
                targetSessionId = "s-work",
                fallbackHostId = "h-bot",
                fallbackSessionId = "s-main",
            ),
            found.route,
        )
        assertEquals(BotWorkDockMode.DirectAnswer(found), mode(found))
        assertEquals(BotWorkDockMode.DirectAnswer(found), mode(found, mainChat = false))
    }

    @Test
    fun `a request passed on to another chat than the main one is found and answered there`() {
        val passed = card("e1", "p1")
        val found = find(
            item(escalatedSessionId = "s-side", escalatedEntryId = "e1"),
            mapOf("h-bot/s-side" to listOf(passed), "h-work/s-work" to listOf(ask("p1"))),
        )!!
        assertEquals(passed, found.request)
        assertEquals(BotWorkApprovalRoute.Direct("h-bot", "s-side"), found.route)
    }

    @Test
    fun `a card of another work never stands in for the work's own request`() {
        val request = ask("p1")
        val found = find(
            item(),
            mapOf(
                "h-bot/s-main" to listOf(card("e9", "p9", workSessionId = "s-other")),
                "h-work/s-work" to listOf(request),
            ),
        )
        assertEquals(request, found?.request)
    }

    @Test
    fun `a refused answer offers the work session`() {
        val request = ask("p1")
        val found = find(item(), mapOf("h-work/s-work" to listOf(request)), refused = setOf(request))
        assertEquals(BotWorkApprovalRoute.FallbackBanner, found?.route)
        assertEquals(BotWorkDockMode.OpenWorkSession, mode(found))

        val passed = card("e1", "p1")
        val refusedCard = find(item(escalatedEntryId = "e1"), mapOf("h-bot/s-main" to listOf(passed)), refused = setOf(passed))
        assertEquals(BotWorkDockMode.OpenWorkSession, mode(refusedCard))
    }

    @Test
    fun `nothing known yet reads, then offers to read again`() {
        val found = find(item(), emptyMap())
        assertNull(found)
        assertEquals(BotWorkDockMode.Loading, mode(found, loading = true))
        assertEquals(BotWorkDockMode.RetryInMainChat("gone"), mode(found))
        assertEquals(BotWorkDockMode.SwitchToMainChat("main"), mode(found, mainChat = false))
        assertEquals(BotWorkDockMode.Offline, mode(found, online = false))
    }

    @Test
    fun `an answered request leaves the dock`() {
        val items = listOf(item())
        fun shown(answered: Boolean) = filterDockWorkApprovals(
            waitingWorkApprovals = items,
            mainPendingRequests = emptyList(),
            isViewingBotMainChat = true,
            replyInsteadMode = false,
            isAnswered = { answered },
        )
        assertEquals(items, shown(answered = false))
        assertEquals(emptyList<BotWorkApprovalItem>(), shown(answered = true))
    }
}
