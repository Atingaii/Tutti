package cn.sparkon.tutti.app

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.serialization.json.JsonObject
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.model.BotChat
import sh.kettu.kit.model.BotChatKind
import sh.kettu.kit.model.BotSessionRef
import sh.kettu.kit.model.BotStatus
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.OpenRequests
import sh.kettu.kit.model.SessionAttention
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.remote.KnownHost

/**
 * A request of a Bot's work that the Bot passed on to its chat must count once across
 * RequestStore's NeedItems (Home greeting) and WaitingRequestEntries (bar, sheet, Overview badge).
 */
class RequestStoreBotDedupTest {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
    private val hosts = mutableListOf<HostModel>()

    @AfterEach
    fun tearDown() {
        scope.cancel()
        hosts.forEach { it.stop() }
    }

    private fun host(keyByte: Byte, name: String): HostModel = HostModel(
        knownHost = KnownHost(name = name, publicKey = ByteArray(32) { keyByte }),
        channel = FixtureChannel(),
        deviceCache = null,
        dispatcher = Dispatchers.Unconfined,
    ).also { hosts += it }

    private fun botMainSession(
        id: String,
        botId: String,
        botName: String,
        updatedAt: Double = 9_000.0,
    ) = SessionSummary(
        id = id,
        agentId = "claude-code",
        projectPath = "",
        title = botName,
        status = SessionStatus.AWAITING_PERMISSION,
        attention = SessionAttention.PERMISSION,
        permissionCount = 1,
        createdAt = updatedAt - 1_000.0,
        updatedAt = updatedAt,
        origin = SessionOrigin.BOT_MAIN,
        bot = BotSessionRef(botId = botId, role = BotSessionRef.Role.MAIN, botName = botName),
    )

    private fun botWorkSession(
        id: String,
        botId: String,
        botName: String,
        homeHostId: String? = null,
        updatedAt: Double = 9_000.0,
        permissionCount: Int = 1,
    ) = SessionSummary(
        id = id,
        agentId = "claude-code",
        projectPath = "/work/app",
        title = "Deploy fix",
        status = SessionStatus.AWAITING_PERMISSION,
        attention = SessionAttention.PERMISSION,
        permissionCount = permissionCount,
        createdAt = updatedAt - 1_000.0,
        updatedAt = updatedAt,
        origin = SessionOrigin.BOT_WORK,
        bot = BotSessionRef(
            botId = botId,
            role = BotSessionRef.Role.WORK,
            botName = botName,
            homeHostId = homeHostId,
        ),
    )

    private fun botView(
        id: String,
        name: String,
        mainSessionId: String,
        chatId: String = "chat-1",
        chatArchived: Boolean = false,
    ) = BotView(
        id = id,
        name = name,
        handle = id,
        agentId = "claude-code",
        status = BotStatus.NEEDS_YOU,
        needsYouCount = 1,
        mainSessionId = if (chatArchived) "s-other-active" else mainSessionId,
        chats = buildList {
            if (chatArchived) {
                add(
                    BotChat(
                        id = "chat-active",
                        kind = BotChatKind.MAIN,
                        title = name,
                        sessionId = "s-other-active",
                        archived = false,
                    ),
                )
            }
            add(
                BotChat(
                    id = chatId,
                    kind = BotChatKind.MAIN,
                    title = name,
                    sessionId = mainSessionId,
                    archived = chatArchived,
                ),
            )
        },
    )

    private fun permissionJson(requestId: String, command: String = "npm test"): JsonObject =
        KettuJson.parseToJsonElement(
            """
            {
              "kind": "tool",
              "id": "tool-$requestId",
              "title": "$command",
              "toolKind": "execute",
              "rawInput": "$command",
              "permission": {
                "requestId": "$requestId",
                "options": [{ "id": "allow", "name": "Allow once", "kind": "allow_once" }]
              }
            }
            """.trimIndent(),
        ) as JsonObject

    private fun passedOnJson(
        requestId: String,
        workSessionId: String = "s-work",
        workHostId: String? = null,
    ): JsonObject {
        val hostField = if (workHostId != null) """"workHostId": "$workHostId",""" else ""
        return KettuJson.parseToJsonElement(
            """
            {
              "kind": "bot_work_request",
              "id": "card-$requestId",
              "workSessionId": "$workSessionId",
              $hostField
              "workSessionTitle": "Deploy fix",
              "toolTitle": "npm test",
              "permission": {
                "requestId": "$requestId",
                "options": [{ "id": "allow", "name": "Allow once", "kind": "allow_once" }]
              }
            }
            """.trimIndent(),
        ) as JsonObject
    }

    private data class Harness(
        val store: RequestStore,
        val homeHost: HostModel,
        val workHost: HostModel,
        val states: Map<String, HostUiState>,
        val snapshot: RequestStore.Snapshot,
        val answersByHost: Map<String, Map<String, SessionAnswers>>,
    ) {
        val allHosts = listOf(workHost, homeHost).distinctBy { it.id }
        fun items() = store.collectItems(allHosts, states, answersByHost, snapshot)
        fun entries() = store.collectEntries(allHosts, states, answersByHost, snapshot)
        fun askTargets() = store.collectAskTargets(allHosts, states, snapshot)
    }

    private fun setup(
        sameHost: Boolean = true,
        mainEntries: List<JsonObject>? = null,
        workEntries: List<JsonObject>? = null,
        answeredInMain: Set<String> = emptySet(),
        mainChatArchived: Boolean = false,
    ): Harness {
        val homeHost = host(1, "Mac")
        val workHost = if (sameHost) homeHost else host(2, "Studio")
        val main = botMainSession("s-main", "bot-ops", "Ops Assistant")
        val work = botWorkSession(
            id = "s-work",
            botId = "bot-ops",
            botName = "Ops Assistant",
            homeHostId = if (sameHost) null else homeHost.id,
            permissionCount = workEntries?.size?.coerceAtLeast(1) ?: 1,
        )
        val bot = botView(
            id = "bot-ops",
            name = "Ops Assistant",
            mainSessionId = "s-main",
            chatArchived = mainChatArchived,
        )
        val states = if (sameHost) {
            mapOf(
                homeHost.id to homeHost.state.value.copy(
                    sessions = listOf(work, main),
                    bots = listOf(bot),
                ),
            )
        } else {
            // Put the work computer first so host iteration order cannot mask bugs.
            mapOf(
                workHost.id to workHost.state.value.copy(sessions = listOf(work)),
                homeHost.id to homeHost.state.value.copy(sessions = listOf(main), bots = listOf(bot)),
            )
        }
        val asks = buildMap<String, OpenRequests> {
            if (mainEntries != null) put("${homeHost.id}/s-main", OpenRequests(entries = mainEntries))
            if (workEntries != null) put("${workHost.id}/s-work", OpenRequests(entries = workEntries))
        }
        val answers = if (answeredInMain.isEmpty()) {
            emptyMap()
        } else {
            mapOf(homeHost.id to mapOf("s-main" to SessionAnswers(hidden = answeredInMain)))
        }
        return Harness(
            store = RequestStore(scope),
            homeHost = homeHost,
            workHost = workHost,
            states = states,
            snapshot = RequestStore.Snapshot(asksByKey = asks),
            answersByHost = answers,
        )
    }

    @Test
    fun `a passed-on Bot work request counts once and opens the Bot chat`() {
        val sameHost = setup(
            sameHost = true,
            mainEntries = listOf(passedOnJson("p1")),
            workEntries = listOf(permissionJson("p1")),
        )
        val expectedRoute = AppRoute.BotChat(hostId = sameHost.homeHost.id, botId = "bot-ops", chatId = "chat-1")
        assertEquals(listOf<AppRoute>(expectedRoute), sameHost.items().map { it.openRoute(sameHost.states) })
        assertEquals(listOf<AppRoute>(expectedRoute), sameHost.entries().map { it.needItem.openRoute(sameHost.states) })
        // Ask targets must still keep the work session so future un-passed requests get fetched.
        assertEquals(setOf("s-main", "s-work"), sameHost.askTargets().map { it.sessionId }.toSet())

        val crossHost = setup(
            sameHost = false,
            mainEntries = listOf(passedOnJson("p1", workHostId = null)),
            workEntries = listOf(permissionJson("p1")),
        )
        // Without matching workHostId, work on another computer is treated as a different request.
        assertEquals(2, crossHost.items().size)
        assertEquals(2, crossHost.entries().size)

        val crossHome = host(3, "Mac")
        val crossWork = host(4, "Studio")
        val main = botMainSession("s-main", "bot-ops", "Ops Assistant")
        val work = botWorkSession("s-work", "bot-ops", "Ops Assistant", homeHostId = crossHome.id)
        val bot = botView("bot-ops", "Ops Assistant", "s-main")
        val states = mapOf(
            crossWork.id to crossWork.state.value.copy(sessions = listOf(work)),
            crossHome.id to crossHome.state.value.copy(sessions = listOf(main), bots = listOf(bot)),
        )
        val snap = RequestStore.Snapshot(
            asksByKey = mapOf(
                "${crossHome.id}/s-main" to OpenRequests(entries = listOf(passedOnJson("p1", workHostId = crossWork.id))),
                "${crossWork.id}/s-work" to OpenRequests(entries = listOf(permissionJson("p1"))),
            ),
        )
        val store = RequestStore(scope)
        val crossRoute = AppRoute.BotChat(hostId = crossHome.id, botId = "bot-ops", chatId = "chat-1")
        assertEquals(
            listOf<AppRoute>(crossRoute),
            store.collectItems(listOf(crossWork, crossHome), states, emptyMap(), snap).map { it.openRoute(states) },
        )
        assertEquals(
            listOf<AppRoute>(crossRoute),
            store.collectEntries(listOf(crossWork, crossHome), states, emptyMap(), snap).map { it.needItem.openRoute(states) },
        )
    }

    @Test
    fun `answering the passed-on request in the Bot chat does not bring the work session back`() {
        val h = setup(
            sameHost = true,
            mainEntries = listOf(passedOnJson("p1")),
            workEntries = listOf(permissionJson("p1")),
            answeredInMain = setOf("p1"),
        )
        assertTrue(h.items().isEmpty())
        assertTrue(h.entries().isEmpty())
    }

    @Test
    fun `work session with both a passed-on request and its own request keeps only the un-passed request`() {
        val h = setup(
            sameHost = true,
            mainEntries = listOf(passedOnJson("p1")),
            workEntries = listOf(permissionJson("p1", "npm test"), permissionJson("p2", "npm publish")),
        )
        assertEquals(2, h.items().size)
        val entries = h.entries()
        assertEquals(2, entries.size)
        assertEquals(setOf("s-main" to "p1", "s-work" to "p2"), entries.map { it.sessionId to it.request?.answerKey }.toSet())
    }

    @Test
    fun `chat and work session waiting for different requests both stay`() {
        val cases = listOf(
            // Chat has its own permission with the same requestId (not BotWorkRequest).
            listOf(permissionJson("p1")) to listOf(permissionJson("p1")),
            // Different requestId.
            listOf(passedOnJson("p1")) to listOf(permissionJson("p2")),
            // Different workSessionId.
            listOf(passedOnJson("p1", workSessionId = "s-other")) to listOf(permissionJson("p1")),
            // Work session asks not loaded yet.
            listOf(passedOnJson("p1")) to null,
        )
        for ((mainList, workList) in cases) {
            val h = setup(sameHost = true, mainEntries = mainList, workEntries = workList)
            assertEquals(2, h.items().size)
            assertEquals(2, h.entries().size)
        }
    }

    @Test
    fun `an archived Bot chat does not hide an active Bot work request`() {
        val h = setup(
            sameHost = true,
            mainEntries = listOf(passedOnJson("p1")),
            workEntries = listOf(permissionJson("p1")),
            mainChatArchived = true,
        )
        assertEquals(listOf("s-work"), h.items().map { it.sessionId })
        assertEquals(listOf("s-work"), h.entries().map { it.sessionId })
    }

    @Test
    fun `answering the un-passed request on work leaves only the Bot chat`() {
        val h = setup(
            sameHost = true,
            mainEntries = listOf(passedOnJson("p1")),
            workEntries = listOf(permissionJson("p1", "npm test"), permissionJson("p2", "npm publish")),
        )
        val answeredWork = mapOf(h.workHost.id to mapOf("s-work" to SessionAnswers(hidden = setOf("p2"))))
        val items = h.store.collectItems(h.allHosts, h.states, answeredWork, h.snapshot)
        val entries = h.store.collectEntries(h.allHosts, h.states, answeredWork, h.snapshot)
        assertEquals(listOf("s-main"), items.map { it.sessionId })
        assertEquals(listOf("s-main" to "p1"), entries.map { it.sessionId to it.request?.answerKey })
    }

    @Test
    fun `unhydrated Bot main from bots list still deduplicates passed-on work request`() {
        val h = host(5, "Mac")
        val work = botWorkSession("s-work", "bot-ops", "Ops Assistant")
        val bot = botView("bot-ops", "Ops Assistant", "s-main")
        val states = mapOf(
            h.id to h.state.value.copy(
                sessions = listOf(work),
                bots = listOf(bot),
            ),
        )
        val snap = RequestStore.Snapshot(
            asksByKey = mapOf(
                "${h.id}/s-main" to OpenRequests(entries = listOf(passedOnJson("p1"))),
                "${h.id}/s-work" to OpenRequests(entries = listOf(permissionJson("p1"))),
            ),
        )
        val store = RequestStore(scope)
        val expectedRoute = AppRoute.BotChat(hostId = h.id, botId = "bot-ops", chatId = "chat-1")
        assertEquals(
            listOf<AppRoute>(expectedRoute),
            store.collectItems(listOf(h), states, emptyMap(), snap).map { it.openRoute(states) },
        )
        assertEquals(
            listOf<AppRoute>(expectedRoute),
            store.collectEntries(listOf(h), states, emptyMap(), snap).map { it.needItem.openRoute(states) },
        )
    }
}
