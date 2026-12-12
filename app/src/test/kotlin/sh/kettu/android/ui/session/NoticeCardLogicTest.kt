package cn.sparkon.tutti.ui.session

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.model.AgentEntry
import sh.kettu.kit.model.GitEntry
import sh.kettu.kit.model.NoticeEntry
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.StopReason
import sh.kettu.kit.model.ThreadEntry
import sh.kettu.kit.model.ToolEntry
import sh.kettu.kit.model.TurnEndEntry
import sh.kettu.kit.model.UserContent
import sh.kettu.kit.model.UserEntry

class NoticeCardLogicTest {

    private fun user(id: String, text: String = "hi", steered: Boolean? = null): ThreadEntry.User =
        ThreadEntry.User(UserEntry(id = id, content = listOf(UserContent.Text(text)), steered = steered))

    private fun agent(id: String, text: String = "ok"): ThreadEntry.Agent =
        ThreadEntry.Agent(AgentEntry(id = id, markdown = text))

    private fun tool(id: String, title: String = "uv run ruff check"): ThreadEntry.Tool =
        ThreadEntry.Tool(ToolEntry(id = id, title = title))

    private fun git(id: String): ThreadEntry.Git =
        ThreadEntry.Git(GitEntry(id = id, event = "commit"))

    private fun turnEnd(id: String): ThreadEntry.TurnEnd =
        ThreadEntry.TurnEnd(TurnEndEntry(id = id, stopReason = StopReason.END_TURN, durationMs = 100.0))

    private fun notice(
        id: String,
        severity: NoticeEntry.Severity = NoticeEntry.Severity.ERROR,
        title: String = "本轮对话失败",
        description: String? = "The agent process exited",
        cause: String? = null,
    ): ThreadEntry.Notice = ThreadEntry.Notice(
        NoticeEntry(
            id = id,
            severity = severity,
            title = title,
            description = description,
            cause = cause,
        ),
    )

    @Test
    fun `resolveNoticePresentation maps semantic causes without exposing raw cause names`() {
        assertEquals(
            NoticePresentation(NoticeVisualTone.WARNING, NoticeIconKind.WALLET),
            resolveNoticePresentation(
                NoticeEntry(
                    id = "n-credit",
                    severity = NoticeEntry.Severity.ERROR,
                    title = "Out of credit",
                    cause = NoticeCauses.OUT_OF_CREDIT,
                ),
            ),
        )
        assertEquals(
            NoticePresentation(NoticeVisualTone.WARNING, NoticeIconKind.WARNING),
            resolveNoticePresentation(
                NoticeEntry(
                    id = "n-upd-block",
                    severity = NoticeEntry.Severity.WARNING,
                    title = "Could not resume",
                    cause = NoticeCauses.UPDATE_RESUME_BLOCKED,
                ),
            ),
        )
        assertEquals(
            NoticePresentation(NoticeVisualTone.INFO, NoticeIconKind.PAUSE),
            resolveNoticePresentation(
                NoticeEntry(
                    id = "n-paused",
                    severity = NoticeEntry.Severity.INFO,
                    title = "Reports paused",
                    cause = NoticeCauses.REPORTS_PAUSED,
                ),
            ),
        )
        assertEquals(
            NoticePresentation(NoticeVisualTone.INFO, NoticeIconKind.INFO),
            resolveNoticePresentation(
                NoticeEntry(
                    id = "n-resumed",
                    severity = NoticeEntry.Severity.INFO,
                    title = "Resumed",
                    cause = NoticeCauses.UPDATE_RESUMED,
                ),
            ),
        )
        assertEquals(
            NoticePresentation(NoticeVisualTone.ERROR, NoticeIconKind.ERROR),
            resolveNoticePresentation(
                NoticeEntry(
                    id = "n-stopped",
                    severity = NoticeEntry.Severity.WARNING,
                    title = "Agent stopped",
                    cause = NoticeCauses.AGENT_STOPPED,
                ),
            ),
        )
        assertEquals(
            NoticePresentation(NoticeVisualTone.ERROR, NoticeIconKind.ERROR),
            resolveNoticePresentation(
                NoticeEntry(
                    id = "n-failed",
                    severity = NoticeEntry.Severity.ERROR,
                    title = "本轮对话失败",
                    cause = NoticeCauses.TURN_FAILED,
                ),
            ),
        )
    }

    @Test
    fun `formatNoticeCopyText includes title and description only and never raw cause`() {
        val entry = NoticeEntry(
            id = "n-1",
            severity = NoticeEntry.Severity.ERROR,
            title = "本轮对话失败",
            description = "The agent process exited",
            cause = NoticeCauses.TURN_FAILED,
        )
        val copied = formatNoticeCopyText(entry)
        assertEquals("本轮对话失败\nThe agent process exited", copied)
        assertFalse(copied.contains("turn_failed"))

        val titleOnly = NoticeEntry(
            id = "n-2",
            severity = NoticeEntry.Severity.ERROR,
            title = "没能切换到完全访问",
            description = "   ",
            cause = NoticeCauses.AGENT_STOPPED,
        )
        assertEquals("没能切换到完全访问", formatNoticeCopyText(titleOnly))
    }

    @Test
    fun `multiple historical error cards only offer Retry on the trailing retryable turn_failed notice`() {
        // Reproduces the reported Android screenshot timeline:
        // mode-switch error (cause=null) -> earlier turn_failed -> approved tool -> latest turn_failed.
        val entries = listOf(
            user("u-1", "Run tests"),
            notice("n-mode", title = "没能切换到完全访问", description = "The agent connection closed", cause = null),
            notice("n-old-fail", cause = NoticeCauses.TURN_FAILED),
            tool("t-1"),
            notice("n-latest-fail", cause = NoticeCauses.TURN_FAILED),
        )

        val actions = resolveNoticeCardActionsMap(
            entries = entries,
            hasOlder = false,
            status = SessionStatus.READY,
            origin = SessionOrigin.USER,
            isOnline = true,
        )

        assertEquals(setOf("n-latest-fail"), actions.keys)
        assertEquals(
            NoticeCardActions(
                primaryAction = NoticePrimaryAction.RETRY,
                showUsageAction = false,
                showCopyDetails = true,
            ),
            actions["n-latest-fail"],
        )
    }

    @Test
    fun `non-retryable error notice without cause never shows Retry even at tail`() {
        val entries = listOf(
            user("u-1"),
            notice(
                id = "n-mode",
                severity = NoticeEntry.Severity.ERROR,
                title = "没能切换到完全访问",
                description = "The agent connection closed",
                cause = null,
            ),
        )

        val actions = resolveNoticeCardActionsMap(
            entries = entries,
            hasOlder = false,
            status = SessionStatus.READY,
            origin = SessionOrigin.USER,
            isOnline = true,
        )

        assertTrue(actions.isEmpty())
    }

    @Test
    fun `turn_failed followed by newer work or turn completion is no longer retryable`() {
        val followedByAgent = listOf(
            user("u-1"),
            notice("n-fail", cause = NoticeCauses.TURN_FAILED),
            agent("a-1"),
        )
        val followedByTurnEnd = listOf(
            user("u-1"),
            notice("n-fail", cause = NoticeCauses.TURN_FAILED),
            turnEnd("te-1"),
        )
        val followedByNewUser = listOf(
            user("u-1"),
            notice("n-fail", cause = NoticeCauses.TURN_FAILED),
            user("u-2", "another prompt"),
        )

        for (timeline in listOf(followedByAgent, followedByTurnEnd, followedByNewUser)) {
            val actions = resolveNoticeCardActionsMap(
                entries = timeline,
                hasOlder = false,
                status = SessionStatus.READY,
                origin = SessionOrigin.USER,
                isOnline = true,
            )
            assertTrue(actions.isEmpty(), "Expected no retry action for timeline: $timeline")
        }
    }

    @Test
    fun `trailing turn_failed still offers Retry when followed only by git or info notices`() {
        val entries = listOf(
            user("u-1"),
            notice("n-fail", cause = NoticeCauses.TURN_FAILED),
            notice("n-info", severity = NoticeEntry.Severity.INFO, title = "Note", cause = null),
            git("g-1"),
        )

        val actions = resolveNoticeCardActionsMap(
            entries = entries,
            hasOlder = false,
            status = SessionStatus.CLOSED,
            origin = SessionOrigin.USER,
            isOnline = true,
        )

        assertEquals(setOf("n-fail"), actions.keys)
        assertEquals(NoticePrimaryAction.RETRY, actions["n-fail"]?.primaryAction)
    }

    @Test
    fun `paged thread without opening user prompt offers Retry only when hasOlder is true`() {
        val entries = listOf(
            tool("t-1"),
            notice("n-fail", cause = NoticeCauses.TURN_FAILED),
        )

        val pagedActions = resolveNoticeCardActionsMap(
            entries = entries,
            hasOlder = true,
            status = SessionStatus.READY,
            origin = SessionOrigin.USER,
            isOnline = true,
        )
        assertEquals(setOf("n-fail"), pagedActions.keys)
        assertEquals(NoticePrimaryAction.RETRY, pagedActions["n-fail"]?.primaryAction)

        val unpagedActions = resolveNoticeCardActionsMap(
            entries = entries,
            hasOlder = false,
            status = SessionStatus.READY,
            origin = SessionOrigin.USER,
            isOnline = true,
        )
        assertTrue(unpagedActions.isEmpty())
    }

    @Test
    fun `out_of_credit at tail offers Retry, View usage, and Copy details`() {
        val entries = listOf(
            user("u-1"),
            notice(
                id = "n-credit",
                severity = NoticeEntry.Severity.ERROR,
                title = "Out of credit",
                description = "Add billing credit at https://example.com/billing",
                cause = NoticeCauses.OUT_OF_CREDIT,
            ),
        )

        val actions = resolveNoticeCardActionsMap(
            entries = entries,
            hasOlder = false,
            status = SessionStatus.READY,
            origin = SessionOrigin.USER,
            isOnline = true,
        )

        assertEquals(
            mapOf(
                "n-credit" to NoticeCardActions(
                    primaryAction = NoticePrimaryAction.RETRY,
                    showUsageAction = true,
                    showCopyDetails = true,
                ),
            ),
            actions,
        )
    }

    @Test
    fun `agent_stopped and update_resume_blocked offer Resume only on latest turn of user sessions`() {
        for (cause in listOf(NoticeCauses.AGENT_STOPPED, NoticeCauses.UPDATE_RESUME_BLOCKED)) {
            val entries = listOf(
                user("u-1"),
                agent("a-1", "partial output"),
                notice("n-cut", cause = cause),
                user("u-steered", "extra hint", steered = true),
            )

            val userActions = resolveNoticeCardActionsMap(
                entries = entries,
                hasOlder = false,
                status = SessionStatus.READY,
                origin = SessionOrigin.USER,
                isOnline = true,
            )
            assertEquals(
                mapOf(
                    "n-cut" to NoticeCardActions(
                        primaryAction = NoticePrimaryAction.RESUME,
                        showUsageAction = false,
                        showCopyDetails = true,
                    ),
                ),
                userActions,
            )

            // Non-user sessions (e.g. bot_main, subagent) do not show Resume.
            val botActions = resolveNoticeCardActionsMap(
                entries = entries,
                hasOlder = false,
                status = SessionStatus.READY,
                origin = SessionOrigin.BOT_MAIN,
                isOnline = true,
            )
            assertTrue(botActions.isEmpty())

            // Starting a newer non-steered user turn clears Resume from the older notice.
            val nextTurnActions = resolveNoticeCardActionsMap(
                entries = entries + user("u-2", "Continue"),
                hasOlder = false,
                status = SessionStatus.READY,
                origin = SessionOrigin.USER,
                isOnline = true,
            )
            assertTrue(nextTurnActions.isEmpty())
        }
    }

    @Test
    fun `newer turn_failed supersedes earlier agent_stopped and vice versa without duplicate actions`() {
        val stoppedThenFailed = listOf(
            user("u-1"),
            notice("n-stopped", cause = NoticeCauses.AGENT_STOPPED),
            notice("n-failed", cause = NoticeCauses.TURN_FAILED),
        )
        val actions1 = resolveNoticeCardActionsMap(
            entries = stoppedThenFailed,
            hasOlder = false,
            status = SessionStatus.READY,
            origin = SessionOrigin.USER,
            isOnline = true,
        )
        assertEquals(setOf("n-failed"), actions1.keys)
        assertEquals(NoticePrimaryAction.RETRY, actions1["n-failed"]?.primaryAction)

        val failedThenStopped = listOf(
            user("u-1"),
            notice("n-failed", cause = NoticeCauses.TURN_FAILED),
            notice("n-stopped", cause = NoticeCauses.AGENT_STOPPED),
        )
        val actions2 = resolveNoticeCardActionsMap(
            entries = failedThenStopped,
            hasOlder = false,
            status = SessionStatus.READY,
            origin = SessionOrigin.USER,
            isOnline = true,
        )
        assertEquals(setOf("n-stopped"), actions2.keys)
        assertEquals(NoticePrimaryAction.RESUME, actions2["n-stopped"]?.primaryAction)
    }

    @Test
    fun `running, offline, archived, and subagent sessions suppress notice recovery actions`() {
        val entries = listOf(
            user("u-1"),
            notice("n-fail", cause = NoticeCauses.TURN_FAILED),
        )

        assertTrue(
            resolveNoticeCardActionsMap(
                entries = entries,
                hasOlder = false,
                status = SessionStatus.RUNNING,
                origin = SessionOrigin.USER,
                isOnline = true,
            ).isEmpty(),
        )
        assertTrue(
            resolveNoticeCardActionsMap(
                entries = entries,
                hasOlder = false,
                status = SessionStatus.AWAITING_PERMISSION,
                origin = SessionOrigin.USER,
                isOnline = true,
            ).isEmpty(),
        )
        assertTrue(
            resolveNoticeCardActionsMap(
                entries = entries,
                hasOlder = false,
                status = SessionStatus.READY,
                origin = SessionOrigin.USER,
                isOnline = false,
            ).isEmpty(),
        )
        assertTrue(
            resolveNoticeCardActionsMap(
                entries = entries,
                hasOlder = false,
                status = SessionStatus.READY,
                origin = SessionOrigin.USER,
                isOnline = true,
                isArchived = true,
            ).isEmpty(),
        )
        assertTrue(
            resolveNoticeCardActionsMap(
                entries = entries,
                hasOlder = false,
                status = SessionStatus.READY,
                origin = SessionOrigin.SUBAGENT,
                isOnline = true,
            ).isEmpty(),
        )
    }
}
