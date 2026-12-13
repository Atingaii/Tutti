package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class ArtifactsAndMcpLogicTest {

    @Test
    fun artifactCopyablePathPrefersOfficeAndProjectFileAndNeverReturnsTitle() {
        val officeArt = ArtifactSummary(
            id = "a1",
            title = "Q2 Board Deck",
            project = "/Users/dev/work",
            officeFile = ArtifactOfficeFile(path = "docs/q2.pptx"),
        )
        assertEquals("/Users/dev/work/docs/q2.pptx", officeArt.copyablePath())

        val docArt = ArtifactSummary(
            id = "a2",
            title = "Design Spec",
            project = "/Users/dev/work/",
            projectFile = "specs/design.md",
        )
        assertEquals("/Users/dev/work/specs/design.md", docArt.copyablePath())

        val webArt = ArtifactSummary(
            id = "a3",
            title = "Interactive Chart",
            project = "/Users/dev/work",
        )
        assertEquals("/Users/dev/work", webArt.copyablePath())

        val scratchNoPath = ArtifactSummary(
            id = "a4",
            title = "Never Copy This Title",
            project = "   ",
            scratch = true,
        )
        assertNull(scratchNoPath.copyablePath())
    }

    @Test
    fun joinArtifactHostPathHandlesPosixWindowsAndAbsolutePaths() {
        assertEquals("/Users/dev/repo/notes/a.md", joinArtifactHostPath("/Users/dev/repo/", "notes/a.md"))
        assertEquals("""C:\Users\dev\repo\docs\deck.pptx""", joinArtifactHostPath("""C:\Users\dev\repo""", "docs/deck.pptx"))
        assertEquals("/abs/override.md", joinArtifactHostPath("/Users/dev/repo", "/abs/override.md"))
        assertEquals("""D:\override.docx""", joinArtifactHostPath("""C:\Users\dev""", """D:\override.docx"""))
    }

    @Test
    fun filePathJoinHostPathJoinsRootAndNestedFilesForPosixAndWindows() {
        assertEquals(
            """E:\worktrees\kettu-v15\app-build.exe""",
            FilePath.joinHostPath("""E:\worktrees\kettu-v15""", "app-build.exe"),
        )
        assertEquals(
            """E:\worktrees\kettu-v15\dist\app-build.exe""",
            FilePath.joinHostPath("""E:\worktrees\kettu-v15\""", "dist/app-build.exe"),
        )
        assertEquals(
            "/Users/dev/project/README.md",
            FilePath.joinHostPath("/Users/dev/project/", "README.md"),
        )
        assertEquals(
            "/Users/dev/project",
            FilePath.joinHostPath("/Users/dev/project", ""),
        )
        assertEquals(
            "standalone.exe",
            FilePath.joinHostPath("", "standalone.exe"),
        )
    }

    @Test
    fun mcpToolChangeReviewPreselectsOnlySafeNonRiskTools() {
        assertFalse(hasRiskToolTags(emptyList()))
        assertFalse(hasRiskToolTags(listOf("read-only")))
        assertFalse(hasRiskToolTags(listOf("ReadOnly")))
        assertTrue(hasRiskToolTags(listOf("changes")))
        assertTrue(hasRiskToolTags(listOf("read-only", "deletes")))

        val diffs = listOf(
            McpToolDiff(name = "list_issues", kind = McpToolDiff.Kind.ADDED),
            McpToolDiff(name = "get_issue", kind = McpToolDiff.Kind.CHANGED),
            McpToolDiff(name = "create_issue", kind = McpToolDiff.Kind.ADDED),
            McpToolDiff(name = "delete_repo", kind = McpToolDiff.Kind.CHANGED),
            McpToolDiff(name = "legacy_search", kind = McpToolDiff.Kind.REMOVED),
        )
        val tagsByTool = mapOf(
            "list_issues" to listOf("read-only"),
            "get_issue" to emptyList(),
            "create_issue" to listOf("changes"),
            "delete_repo" to listOf("deletes"),
            "legacy_search" to listOf("read-only"),
        )

        val preselected = preselectSafeChangedTools(diffs, tagsByTool)
        assertEquals(setOf("list_issues", "get_issue"), preselected)
    }
}
