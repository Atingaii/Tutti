package cn.sparkon.tutti.ui.session

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.model.AgentEntry
import sh.kettu.kit.model.ConfigOption
import sh.kettu.kit.model.ConfigValue
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionView
import sh.kettu.kit.model.SideChatRoute
import sh.kettu.kit.model.SideChatView
import sh.kettu.kit.model.ThreadEntry
import sh.kettu.kit.model.ToolEntry
import sh.kettu.kit.model.UserContent
import sh.kettu.kit.model.UserEntry
import sh.kettu.kit.remote.KnownHost

class TranscriptScrollAnchorTest {

    private lateinit var prevLocale: String

    @BeforeEach
    fun setUp() {
        prevLocale = KettuStrings.currentLocale
        KettuStrings.currentLocale = "en"
    }

    @AfterEach
    fun tearDown() {
        KettuStrings.currentLocale = prevLocale
    }

    @Test
    fun `upward user drag detaches followBottom even within followSlop on short transcripts`() {
        val update = resolveTranscriptFollowAction(
            followBottom = true,
            userScroll = UserScrollDirection.UP,
            isScrollInProgress = true,
            isLoadingOlderAnchorPending = false,
            distanceToEndPx = 30,
            followSlopPx = 72f,
        )
        assertFalse(update.nextFollowBottom)
        assertTrue(update.cancelActiveScroll)
        assertFalse(update.scrollToEndNow)
    }

    @Test
    fun `non-gesture layout change never silently re-enables followBottom when detached`() {
        val update = resolveTranscriptFollowAction(
            followBottom = false,
            userScroll = UserScrollDirection.NONE,
            isScrollInProgress = false,
            isLoadingOlderAnchorPending = false,
            distanceToEndPx = 20,
            followSlopPx = 72f,
        )
        assertFalse(update.nextFollowBottom)
        assertFalse(update.cancelActiveScroll)
        assertFalse(update.scrollToEndNow)
    }

    @Test
    fun `followBottom does not snap to end while older page anchor is pending`() {
        val update = resolveTranscriptFollowAction(
            followBottom = true,
            userScroll = UserScrollDirection.NONE,
            isScrollInProgress = false,
            isLoadingOlderAnchorPending = true,
            distanceToEndPx = 1200,
            followSlopPx = 72f,
        )
        assertTrue(update.nextFollowBottom)
        assertFalse(update.scrollToEndNow)
    }

    @Test
    fun `downward user drag near bottom re-attaches followBottom and clears unseen badge`() {
        val update = resolveTranscriptFollowAction(
            followBottom = false,
            userScroll = UserScrollDirection.DOWN,
            isScrollInProgress = true,
            isLoadingOlderAnchorPending = false,
            distanceToEndPx = 40,
            followSlopPx = 72f,
        )
        assertTrue(update.nextFollowBottom)
        assertTrue(update.cancelActiveScroll)
        assertTrue(update.clearHasNewBelow)
        assertFalse(update.scrollToEndNow)
    }

    @Test
    fun `non-gesture growth scrolls to end only when latched to bottom and idle`() {
        val update = resolveTranscriptFollowAction(
            followBottom = true,
            userScroll = UserScrollDirection.NONE,
            isScrollInProgress = false,
            isLoadingOlderAnchorPending = false,
            distanceToEndPx = 140,
            followSlopPx = 72f,
        )
        assertTrue(update.nextFollowBottom)
        assertTrue(update.scrollToEndNow)
        assertEquals(TranscriptFollowScrollMode.RAW_DELTA, update.scrollMode)
        assertEquals(140, update.rawDeltaPx)
    }

    @Test
    fun `off-screen tail growth selects tracked jump-to-end scroll mode`() {
        val update = resolveTranscriptFollowAction(
            followBottom = true,
            userScroll = UserScrollDirection.NONE,
            isScrollInProgress = false,
            isLoadingOlderAnchorPending = false,
            distanceToEndPx = Int.MAX_VALUE,
            followSlopPx = 72f,
        )
        assertTrue(update.nextFollowBottom)
        assertTrue(update.scrollToEndNow)
        assertEquals(TranscriptFollowScrollMode.JUMP_TO_END, update.scrollMode)
        assertEquals(0, update.rawDeltaPx)
    }

    @Test
    fun `within bottom tolerance emits NONE scroll mode with zero raw delta`() {
        val update = resolveTranscriptFollowAction(
            followBottom = true,
            userScroll = UserScrollDirection.NONE,
            isScrollInProgress = false,
            isLoadingOlderAnchorPending = false,
            distanceToEndPx = 4,
            followSlopPx = 72f,
        )
        assertTrue(update.nextFollowBottom)
        assertFalse(update.scrollToEndNow)
        assertEquals(TranscriptFollowScrollMode.NONE, update.scrollMode)
        assertEquals(0, update.rawDeltaPx)
    }

    @Test
    fun `auto load older waits until scrolled up on tall transcripts and fires on short screens`() {
        // Tall transcript at bottom: do not auto-load while following bottom.
        assertFalse(
            shouldAutoLoadOlder(
                firstVisibleItemIndex = 1,
                canScrollBackward = true,
                followBottom = true,
                initialScrollDone = true,
                hasOlder = true,
            ),
        )
        // Tall transcript after scrolling up to top: auto-load older page.
        assertTrue(
            shouldAutoLoadOlder(
                firstVisibleItemIndex = 1,
                canScrollBackward = true,
                followBottom = false,
                initialScrollDone = true,
                hasOlder = true,
            ),
        )
        // Short initial transcript that fits in viewport (!canScrollBackward): auto-load older page.
        assertTrue(
            shouldAutoLoadOlder(
                firstVisibleItemIndex = 0,
                canScrollBackward = false,
                followBottom = true,
                initialScrollDone = true,
                hasOlder = true,
            ),
        )
    }

    @Test
    fun `resolveHistoryScrollAnchor prefers stable entry over boundary WorkGroup and preserves pixel offset`() {
        val mergedWork = SessionTimelineItem.WorkGroup(
            id = "t-old-1",
            steps = listOf(
                ThreadEntry.Tool(ToolEntry(id = "t-old-1", title = "Read")),
                ThreadEntry.Tool(ToolEntry(id = "t-cur-1", title = "Edit")),
            ),
        )
        val agentItem = SessionTimelineItem.Entry(
            ThreadEntry.Agent(AgentEntry(id = "a-cur-1", markdown = "Done")),
        )
        val olderUser = SessionTimelineItem.Entry(
            ThreadEntry.User(UserEntry(id = "u-old-1", content = listOf(UserContent.Text("Earlier")))),
        )
        val newItems = listOf(olderUser, mergedWork, agentItem)

        val anchor = resolveHistoryScrollAnchor(
            visibleRows = listOf(
                VisibleTranscriptRow(key = "load_older_header", offsetPx = 0),
                VisibleTranscriptRow(key = "work:t-cur-1", offsetPx = 48),
                VisibleTranscriptRow(key = "entry:a-cur-1", offsetPx = 180),
            ),
            newItems = newItems,
            headerCount = 1,
        )

        assertNotNull(anchor)
        // agentItem is at index 2 in newItems + 1 header = 3, with negative offset -180.
        assertEquals(HistoryScrollAnchor(lazyListIndex = 3, scrollOffsetPx = -180), anchor)
    }

    @Test
    fun `resolveHistoryScrollAnchor falls back to merged WorkGroup when only WorkGroups are visible`() {
        val olderUser = SessionTimelineItem.Entry(
            ThreadEntry.User(UserEntry(id = "u-old-1", content = listOf(UserContent.Text("Earlier")))),
        )
        val mergedWork = SessionTimelineItem.WorkGroup(
            id = "t-old-1",
            steps = listOf(
                ThreadEntry.Tool(ToolEntry(id = "t-old-1", title = "Read")),
                ThreadEntry.Tool(ToolEntry(id = "t-cur-1", title = "Edit")),
            ),
        )
        val newItems = listOf(olderUser, mergedWork)

        val anchor = resolveHistoryScrollAnchor(
            visibleRows = listOf(
                VisibleTranscriptRow(key = "bot_load_older", offsetPx = 0),
                VisibleTranscriptRow(key = "work:t-cur-1", offsetPx = 44),
            ),
            newItems = newItems,
            headerCount = 0,
        )

        assertEquals(HistoryScrollAnchor(lazyListIndex = 1, scrollOffsetPx = -44), anchor)
    }

    @Test
    fun `resolveLocalFindRefreshIndex keeps current match selection when older matches prepend`() {
        val preserved = resolveLocalFindRefreshIndex(
            previousMatchIds = listOf("e10", "e12"),
            previousMatchIndex = 1,
            nextMatchIds = listOf("e2", "e5", "e10", "e12"),
        )
        assertEquals(3, preserved)
    }

    @Test
    fun `SessionModel preserves loaded history prefix across setConfigOption, side chat, close-open, resync, and resets on branch switch`() = runBlocking {
        var currentModel = "claude-sonnet-4-6"
        var currentSideChat: SideChatView? = null
        var snapshotSeq = 10
        var branchEntries: JsonArray? = null
        var branchOlder: Int? = 20

        fun entryJson(id: String, text: String): JsonObject = buildJsonObject {
            put("id", id)
            put("kind", "user")
            put(
                "content",
                buildJsonArray {
                    add(
                        buildJsonObject {
                            put("kind", "text")
                            put("text", text)
                        },
                    )
                },
            )
            put("at", 1000.0)
        }

        fun makeSnapshot(): JsonObject {
            val view = SessionView(
                id = "s-hist",
                agentId = "claude-code",
                projectPath = "/work/demo",
                status = SessionStatus.READY,
                title = "History Session",
                config = listOf(
                    ConfigOption(
                        id = "model",
                        name = "Model",
                        category = ConfigOption.Category.MODEL,
                        type = "select",
                        value = ConfigValue.Text(currentModel),
                        choices = listOf(
                            ConfigOption.Choice("claude-sonnet-4-6", "Sonnet 4.6"),
                            ConfigOption.Choice("claude-opus-4-6", "Opus 4.6"),
                        ),
                    ),
                ),
                origin = SessionOrigin.USER,
                sideChat = currentSideChat,
            )
            return buildJsonObject {
                put("session", KettuJson.encodeToJsonElement(view))
                put(
                    "entries",
                    branchEntries ?: buildJsonArray {
                        add(entryJson("e3", "third"))
                        add(entryJson("e4", "fourth"))
                    },
                )
                put("seq", snapshotSeq)
                if (branchOlder != null) put("older", branchOlder!!) else put("older", JsonNull)
            }
        }

        val channel = FixtureChannel()
            .handle("sessions.watch") { JsonNull }
            .handle("sessions.unwatch") { JsonNull }
            .handle("sessions.open") { makeSnapshot() }
            .handle("sessions.snapshot") { makeSnapshot() }
            .handle("sessions.page") {
                buildJsonObject {
                    put(
                        "entries",
                        buildJsonArray {
                            add(entryJson("e1", "first"))
                            add(entryJson("e2", "second"))
                        },
                    )
                    put("older", 10)
                }
            }
            .handle("sessions.setConfigOption") {
                currentModel = "claude-opus-4-6"
                snapshotSeq += 1
                JsonNull
            }
            .handle("sessions.sideAsk") {
                currentSideChat = SideChatView(route = SideChatRoute.CLAUDE, entries = emptyList())
                snapshotSeq += 1
                JsonNull
            }
            .handle("sessions.sideClear") {
                currentSideChat = null
                snapshotSeq += 1
                JsonNull
            }
            .handle("sessions.context") { JsonNull }
            .handle("workflows.suggestions") { buildJsonArray {} }
            .handle("browser.tabs") { buildJsonArray {} }

        val host = HostModel(
            knownHost = KnownHost(name = "Studio", publicKey = ByteArray(32) { 9 }),
            channel = channel,
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
        )
        try {
            val model = host.sessionModel("s-hist")
            model.open()
            assertEquals(listOf("e3", "e4"), model.state.value.entries.map { it.id })
            assertEquals(20, model.state.value.olderCursor)

            // Load an older page so history prefix [e1, e2] is in memory with olderCursor = 10.
            model.loadOlderPage()?.join()
            assertEquals(listOf("e1", "e2", "e3", "e4"), model.state.value.entries.map { it.id })
            assertEquals(10, model.state.value.olderCursor)

            // 1. Switching model keeps loaded older history intact.
            model.setConfigOption("model", ConfigValue.Text("claude-opus-4-6"))
            assertEquals(listOf("e1", "e2", "e3", "e4"), model.state.value.entries.map { it.id })
            assertEquals(10, model.state.value.olderCursor)
            assertEquals(
                ConfigValue.Text("claude-opus-4-6"),
                model.state.value.configOptions.first { it.id == "model" }.value,
            )

            // 2. Side chat ask & clear keep loaded older history intact.
            model.askSideChat("Quick question")
            assertEquals(listOf("e1", "e2", "e3", "e4"), model.state.value.entries.map { it.id })
            assertEquals(10, model.state.value.olderCursor)
            assertNotNull(model.state.value.sideChat)

            model.clearSideChat()
            assertEquals(listOf("e1", "e2", "e3", "e4"), model.state.value.entries.map { it.id })
            assertEquals(10, model.state.value.olderCursor)
            assertNull(model.state.value.sideChat)

            // 3. Returning from FileViewer/panel (close -> open) keeps loaded older history intact.
            model.close()
            model.open()
            assertEquals(listOf("e1", "e2", "e3", "e4"), model.state.value.entries.map { it.id })
            assertEquals(10, model.state.value.olderCursor)

            // 4. Resync keeps loaded older history intact.
            snapshotSeq += 1
            model.resync()
            assertEquals(listOf("e1", "e2", "e3", "e4"), model.state.value.entries.map { it.id })
            assertEquals(10, model.state.value.olderCursor)

            // 5. Explicit branch switch (preserveHistory = false) adopts fresh branch snapshot cleanly.
            branchEntries = buildJsonArray {
                add(entryJson("e3", "third"))
                add(entryJson("b4", "branch fourth"))
            }
            branchOlder = 20
            snapshotSeq += 1
            model.reloadSnapshot(preserveHistory = false)
            assertEquals(listOf("e3", "b4"), model.state.value.entries.map { it.id })
            assertEquals(20, model.state.value.olderCursor)

            model.close()
        } finally {
            host.stop()
        }
    }

    @Test
    fun `resolveSideChatScrollAction lands at latest on open and keeps position after user scrolls up`() {
        val slopPx = 140f

        // 1. Before initial layout settles (maxValue == Int.MAX_VALUE), do not jump yet.
        val unmeasured = resolveSideChatScrollAction(
            followBottom = true,
            hasEntries = true,
            userScroll = UserScrollDirection.NONE,
            isScrollInProgress = false,
            scrollValuePx = 0,
            maxValuePx = Int.MAX_VALUE,
            followSlopPx = slopPx,
        )
        assertTrue(unmeasured.nextFollowBottom)
        assertFalse(unmeasured.scrollToBottom)

        // 2. Once measured with entries taller than viewport, jump straight to latest.
        val initialOpen = resolveSideChatScrollAction(
            followBottom = true,
            hasEntries = true,
            userScroll = UserScrollDirection.NONE,
            isScrollInProgress = false,
            scrollValuePx = 0,
            maxValuePx = 1_200,
            followSlopPx = slopPx,
        )
        assertTrue(initialOpen.nextFollowBottom)
        assertTrue(initialOpen.scrollToBottom)

        // 3. While following bottom, incoming messages / streaming growth keep pinned to latest.
        val streamingFollow = resolveSideChatScrollAction(
            followBottom = true,
            hasEntries = true,
            userScroll = UserScrollDirection.NONE,
            isScrollInProgress = false,
            scrollValuePx = 1_200,
            maxValuePx = 1_540,
            followSlopPx = slopPx,
        )
        assertTrue(streamingFollow.nextFollowBottom)
        assertTrue(streamingFollow.scrollToBottom)

        // 4. User scrolls up to read earlier messages -> detaches from bottom.
        val scrolledUp = resolveSideChatScrollAction(
            followBottom = true,
            hasEntries = true,
            userScroll = UserScrollDirection.UP,
            isScrollInProgress = true,
            scrollValuePx = 900,
            maxValuePx = 1_540,
            followSlopPx = slopPx,
        )
        assertFalse(scrolledUp.nextFollowBottom)
        assertFalse(scrolledUp.scrollToBottom)

        // 5. New message arrives while user scrolled up -> must NOT pull user back down.
        val newMessageWhileReadingAbove = resolveSideChatScrollAction(
            followBottom = scrolledUp.nextFollowBottom,
            hasEntries = true,
            userScroll = UserScrollDirection.NONE,
            isScrollInProgress = false,
            scrollValuePx = 900,
            maxValuePx = 2_000,
            followSlopPx = slopPx,
        )
        assertFalse(newMessageWhileReadingAbove.nextFollowBottom)
        assertFalse(newMessageWhileReadingAbove.scrollToBottom)

        // 6. User scrolls back down near bottom -> re-attaches follow mode.
        val scrolledBackDown = resolveSideChatScrollAction(
            followBottom = false,
            hasEntries = true,
            userScroll = UserScrollDirection.DOWN,
            isScrollInProgress = true,
            scrollValuePx = 1_920,
            maxValuePx = 2_000,
            followSlopPx = slopPx,
        )
        assertTrue(scrolledBackDown.nextFollowBottom)
        assertFalse(scrolledBackDown.scrollToBottom)

        // 7. Clearing side chat resets followBottom = true for the next question.
        val cleared = resolveSideChatScrollAction(
            followBottom = false,
            hasEntries = false,
            userScroll = UserScrollDirection.NONE,
            isScrollInProgress = false,
            scrollValuePx = 0,
            maxValuePx = 0,
            followSlopPx = slopPx,
        )
        assertTrue(cleared.nextFollowBottom)
        assertFalse(cleared.scrollToBottom)
    }
}
