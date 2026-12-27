package cn.sparkon.tutti.ui.common

import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.KettuStrings
import sh.kettu.kit.model.PullRequestRef
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.SessionView

class SessionIdCopyActionsTest {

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

    private fun sampleSummary(
        id: String = "2ae9408c-c8df-4ab3-afd3-60b5c8321641",
        agentId: String = "claude-code",
        acpSessionId: String? = "a4c77592-c97d-434f-9f66-7a014a9efd79",
        parentId: String? = null,
        pr: PullRequestRef? = null,
    ): SessionSummary = SessionSummary(
        id = id,
        agentId = agentId,
        projectPath = "/Users/dev/kettu",
        status = SessionStatus.READY,
        parentId = parentId,
        pr = pr,
        acpSessionId = acpSessionId,
    )

    @Test
    fun `sessionIdToCopy always selects Kettu sessionId even when acpSessionId is present`() {
        val kettuId = "2ae9408c-c8df-4ab3-afd3-60b5c8321641"
        val nativeAcpId = "a4c77592-c97d-434f-9f66-7a014a9efd79"
        val summary = sampleSummary(id = kettuId, acpSessionId = nativeAcpId)
        val view = SessionView(
            id = kettuId,
            agentId = "claude-code",
            projectPath = "/Users/dev/kettu",
            status = SessionStatus.READY,
        )

        assertEquals(kettuId, SessionIdCopyActions.sessionIdToCopy(summary))
        assertNotEquals(nativeAcpId, SessionIdCopyActions.sessionIdToCopy(summary))

        assertEquals(
            kettuId,
            SessionIdCopyActions.sessionIdToCopy(sessionId = kettuId, view = view, summary = summary),
        )
        assertEquals(
            kettuId,
            SessionIdCopyActions.sessionIdToCopy(sessionId = "   ", view = view, summary = summary),
        )
        assertEquals(
            kettuId,
            SessionIdCopyActions.sessionIdToCopy(sessionId = null, view = null, summary = summary),
        )

        // Blank Kettu IDs must never fall back to acpSessionId.
        val blankIdSummary = sampleSummary(id = "   ", acpSessionId = nativeAcpId)
        assertNull(SessionIdCopyActions.sessionIdToCopy(blankIdSummary))
        assertNull(
            SessionIdCopyActions.sessionIdToCopy(
                sessionId = "  ",
                view = null,
                summary = blankIdSummary,
            ),
        )
    }

    @Test
    fun `contextActionsFor keeps Copy session ID on Kettu id while preserving CLI resume on acpSessionId`() {
        val kettuId = "kettu-session-001"
        val nativeAcpId = "claude-native-999"
        val claudeWithPr = sampleSummary(
            id = kettuId,
            agentId = "claude-code",
            acpSessionId = nativeAcpId,
            pr = PullRequestRef(number = 400, state = "open", url = "https://github.com/KettuAI/android/pull/400"),
        )

        val actions = SessionIdCopyActions.contextActionsFor(claudeWithPr)
        assertTrue(actions.hasAnyAction)
        assertTrue(actions.hasPullRequest)
        assertEquals(400, actions.pullRequestNumber)
        assertEquals("https://github.com/KettuAI/android/pull/400", actions.pullRequestUrl)
        assertTrue(actions.hasCopyResumeCommand)
        assertEquals("cd /Users/dev/kettu && claude --resume $nativeAcpId", actions.resumeCommand)
        assertTrue(actions.hasCopySessionId)
        assertEquals(kettuId, actions.sessionId)
    }

    @Test
    fun `contextActionsFor exposes Copy session ID even when PR and CLI resume command are absent`() {
        val antigravity = sampleSummary(
            id = "kettu-ag-42",
            agentId = "antigravity",
            acpSessionId = "ag-native-conv-42",
            pr = null,
        )
        val actions = SessionIdCopyActions.contextActionsFor(antigravity)
        assertFalse(actions.hasPullRequest)
        assertFalse(actions.hasCopyResumeCommand)
        assertNull(actions.resumeCommand)
        assertTrue(actions.hasCopySessionId)
        assertTrue(actions.hasAnyAction)
        assertEquals("kettu-ag-42", actions.sessionId)

        val noAcp = sampleSummary(
            id = "kettu-plain-7",
            agentId = "codex~work",
            acpSessionId = null,
            pr = null,
        )
        val noAcpActions = SessionIdCopyActions.contextActionsFor(noAcp)
        assertFalse(noAcpActions.hasCopyResumeCommand)
        assertTrue(noAcpActions.hasCopySessionId)
        assertTrue(noAcpActions.hasAnyAction)
        assertEquals("kettu-plain-7", noAcpActions.sessionId)
    }

    @Test
    fun `resolveChildRowContextMenu differentiates user sub-sessions, started steps, and unstarted steps`() {
        // 1. User sub-session uses the full session context menu and copies Kettu sessionId.
        val childSummary = sampleSummary(
            id = "child-kettu-id",
            agentId = "codex",
            acpSessionId = "codex-acp-id",
            parentId = "parent-kettu-id",
        )
        val subSessionMenu = SessionIdCopyActions.resolveChildRowContextMenu(
            stepSessionId = null,
            session = childSummary,
            isStepRow = false,
        )
        assertEquals(ChildRowMenuKind.FULL_SESSION, subSessionMenu.kind)
        assertTrue(subSessionMenu.hasContextMenu)
        assertTrue(subSessionMenu.hasCopySessionId)
        assertEquals("child-kettu-id", subSessionMenu.sessionId)
        assertTrue(subSessionMenu.hasCopyResumeCommand)
        assertEquals("cd /Users/dev/kettu && codex resume codex-acp-id", subSessionMenu.resumeCommand)

        // 2. Started workflow task step exposes copy-only menu with Kettu step sessionId (never acpSessionId).
        val stepSession = sampleSummary(
            id = "step-kettu-id",
            agentId = "antigravity",
            acpSessionId = "ag-step-acp-id",
        )
        val startedStepMenu = SessionIdCopyActions.resolveChildRowContextMenu(
            stepSessionId = "step-kettu-id",
            session = stepSession,
            isStepRow = true,
        )
        assertEquals(ChildRowMenuKind.STEP_COPY_ONLY, startedStepMenu.kind)
        assertTrue(startedStepMenu.hasContextMenu)
        assertTrue(startedStepMenu.hasCopySessionId)
        assertEquals("step-kettu-id", startedStepMenu.sessionId)
        assertFalse(startedStepMenu.hasCopyResumeCommand)

        // 3. Started step whose backing SessionSummary has not loaded yet still offers Copy session ID.
        val stepIdOnlyMenu = SessionIdCopyActions.resolveChildRowContextMenu(
            stepSessionId = "step-only-id",
            session = null,
            isStepRow = true,
        )
        assertEquals(ChildRowMenuKind.STEP_COPY_ONLY, stepIdOnlyMenu.kind)
        assertTrue(stepIdOnlyMenu.hasContextMenu)
        assertTrue(stepIdOnlyMenu.hasCopySessionId)
        assertEquals("step-only-id", stepIdOnlyMenu.sessionId)
        assertFalse(stepIdOnlyMenu.hasCopyResumeCommand)

        // 4. Unstarted workflow step with no session has no context menu.
        val unstartedStepMenu = SessionIdCopyActions.resolveChildRowContextMenu(
            stepSessionId = null,
            session = null,
            isStepRow = true,
        )
        assertEquals(ChildRowMenuKind.NONE, unstartedStepMenu.kind)
        assertFalse(unstartedStepMenu.hasContextMenu)
        assertFalse(unstartedStepMenu.hasCopySessionId)
        assertFalse(unstartedStepMenu.hasCopyResumeCommand)
    }

    @Test
    fun `session ID copy labels and toasts localize cleanly in English and Simplified Chinese`() {
        KettuStrings.currentLocale = "en"
        assertEquals("Copy session ID", KettuStrings.t("Copy session ID"))
        assertEquals("Session ID copied", KettuStrings.t("Session ID copied"))
        assertEquals("Session ID", KettuStrings.t("Session ID"))

        KettuStrings.currentLocale = "zh-CN"
        assertEquals("复制会话 ID", KettuStrings.t("Copy session ID"))
        assertEquals("已复制会话 ID", KettuStrings.t("Session ID copied"))
        assertEquals("会话 ID", KettuStrings.t("Session ID"))
    }
}
