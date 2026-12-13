package cn.sparkon.tutti.ui.projects

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.SessionWorktree

class ProjectRpcLogicTest {

    @Test
    fun `resumeCommandOf formats POSIX, Windows, worktree, and skips unsupported or custom agents`() {
        val claudePosix = SessionSummary(
            id = "s1",
            agentId = "claude-code",
            projectPath = "/Users/dev/my project",
            status = SessionStatus.READY,
            acpSessionId = "abc-123",
        )
        assertEquals(
            "cd '/Users/dev/my project' && claude --resume abc-123",
            ProjectRpcActions.resumeCommandOf(claudePosix),
        )

        val codexWinWorktree = SessionSummary(
            id = "s2",
            agentId = "codex",
            projectPath = "C:\\work\\app",
            status = SessionStatus.READY,
            acpSessionId = "id-42",
            worktree = SessionWorktree(
                path = "C:\\work\\app wt",
                branch = "kettu/fix",
                base = "main",
                baseOid = "000",
                state = "ready",
            ),
        )
        assertEquals(
            "pushd \"C:\\work\\app wt\" && codex resume id-42",
            ProjectRpcActions.resumeCommandOf(codexWinWorktree),
        )

        // Added/custom agent containing ~ must return null
        assertNull(ProjectRpcActions.resumeCommandOf(claudePosix.copy(agentId = "claude-code~work")))
        // Missing acpSessionId returns null
        assertNull(ProjectRpcActions.resumeCommandOf(claudePosix.copy(acpSessionId = null)))
        // Unsupported harness returns null
        assertNull(ProjectRpcActions.resumeCommandOf(claudePosix.copy(agentId = "gemini-cli")))
    }

    @Test
    fun `path normalization, comparison, and relative repo calculation handle POSIX and Windows`() {
        assertTrue(ProjectRpcActions.samePath("/work/app/", "/work/app"))
        assertTrue(ProjectRpcActions.samePath("C:\\Work\\App\\", "c:/work/app"))
        assertFalse(ProjectRpcActions.samePath("/work/app", "/work/other"))

        assertEquals("packages/api", ProjectRpcActions.relativeRepoPath("/work/mono", "/work/mono/packages/api"))
        assertEquals("sub/repo", ProjectRpcActions.relativeRepoPath("C:\\Work\\Mono", "c:\\work\\mono\\sub\\repo"))
        assertNull(ProjectRpcActions.relativeRepoPath("/work/mono", "/work/mono"))
        assertNull(ProjectRpcActions.relativeRepoPath("/work/mono", "/work/other/repo"))

        assertEquals("~/Projects/kettu", ProjectRpcActions.shortDisplayPath("/Users/alice/Projects/kettu"))
        assertEquals("kettu", ProjectRpcActions.folderName("/Users/alice/Projects/kettu/"))
    }
}
