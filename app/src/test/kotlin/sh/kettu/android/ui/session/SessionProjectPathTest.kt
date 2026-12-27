package cn.sparkon.tutti.ui.session

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Test
import sh.kettu.kit.model.LocalFileLink
import sh.kettu.kit.model.ToolContent
import sh.kettu.kit.model.ToolEntry

class SessionProjectPathTest {

    @Test
    fun `relativeToProject enforces strict POSIX and Windows boundaries and returns null outside project`() {
        val posixProject = "/home/meny/Code/DLMTP-Template"
        val windowsProject = """C:\Users\Alice\Shop"""

        // In-project absolute & relative paths normalize to '/'-separated relative paths.
        assertEquals(
            "src/Main.cs",
            relativeToProject("/home/meny/Code/DLMTP-Template/src/Main.cs", posixProject),
        )
        assertEquals(
            "src/Main.cs",
            relativeToProject("/home/meny/Code/DLMTP-Template/src/Main.cs", "$posixProject/"),
        )
        assertEquals(
            "src/Main.cs",
            relativeToProject("./src/sub/../Main.cs", posixProject),
        )
        assertEquals(
            "src/App.kt",
            relativeToProject("""C:\Users\Alice\Shop\src\App.kt""", windowsProject),
        )
        assertEquals(
            "src/App.kt",
            relativeToProject("c:/users/alice/shop/src\\App.kt", """C:\Users\Alice\Shop\"""),
        )
        assertEquals(
            "src/App.kt",
            relativeToProject("file:///home/meny/Code/DLMTP-Template/src/App.kt", posixProject),
        )

        // Out-of-project paths (including /tmp/opencode/... and sibling prefix) must return null.
        assertNull(
            relativeToProject(
                "/tmp/opencode/canterlot_white_follow_20261220_0637/source/before.cs.txt",
                posixProject,
            ),
        )
        assertNull(
            relativeToProject("/home/meny/Code/DLMTP-Template-other/src/Main.cs", posixProject),
        )
        assertNull(
            relativeToProject("""D:\Other\secret.txt""", windowsProject),
        )
        assertNull(
            relativeToProject("~/secret.md", posixProject),
        )
        // Traversal, UNC, directory, glob, and blank root must return null.
        assertNull(relativeToProject("../../etc/passwd", posixProject))
        assertNull(relativeToProject("/home/meny/Code/DLMTP-Template/sub/../../etc/passwd", posixProject))
        assertNull(relativeToProject("""\\server\share\file.txt""", windowsProject))
        assertNull(relativeToProject("/home/meny/Code/DLMTP-Template/src/", posixProject))
        assertNull(relativeToProject("/home/meny/Code/DLMTP-Template", posixProject))
        assertNull(relativeToProject("/home/meny/Code/DLMTP-Template/src/*.cs", posixProject))
        assertNull(relativeToProject("/home/meny/Code/DLMTP-Template/src/Main.cs", ""))
    }

    @Test
    fun `resolveRelativeToProject and displayPathRelativeToProject handle multi-root and worktree layouts`() {
        val worktree = "/workspace/repo/.worktrees/fix-453"
        val mainRepo = "/workspace/repo"
        val extraRoot = "/workspace/shared"
        val roots = listOf(worktree, mainRepo, extraRoot)

        // Primary worktree root: displays clean relative path without root prefix.
        assertEquals(
            LocalFileLink.ResolvedProjectPath(worktree, "app/Main.kt"),
            resolveRelativeToProject("$worktree/app/Main.kt", worktree, roots),
        )
        assertEquals(
            "app/Main.kt",
            displayPathRelativeToProject("$worktree/app/Main.kt", worktree, roots),
        )

        // Base repo root: resolves against mainRepo and prefixes root folder name for display clarity.
        assertEquals(
            LocalFileLink.ResolvedProjectPath(mainRepo, "README.md"),
            resolveRelativeToProject("$mainRepo/README.md", worktree, roots),
        )
        assertEquals(
            "repo/README.md",
            displayPathRelativeToProject("$mainRepo/README.md", worktree, roots),
        )

        // Extra sibling root: resolves against extraRoot and prefixes root folder name.
        assertEquals(
            LocalFileLink.ResolvedProjectPath(extraRoot, "lib/Util.kt"),
            resolveRelativeToProject("$extraRoot/lib/Util.kt", worktree, roots),
        )
        assertEquals(
            "shared/lib/Util.kt",
            displayPathRelativeToProject("$extraRoot/lib/Util.kt", worktree, roots),
        )

        // Outside all roots: returns null for resolution, preserves full path for display.
        val outside = "/tmp/opencode/canterlot_white_follow_20261220_0637/source/before.cs.txt"
        assertNull(resolveRelativeToProject(outside, worktree, roots))
        assertEquals(outside, displayPathRelativeToProject(outside, worktree, roots))
    }

    @Test
    fun `toolTargetSummary and ToolNames format in-project, Windows, multi-root, and out-of-project paths cleanly`() {
        val primary = "/workspace/app"
        val secondary = "/workspace/shared"
        val roots = listOf(primary, secondary)

        val outsideRead = ToolEntry(
            id = "t-outside",
            title = "Read",
            toolKind = ToolEntry.Kind.READ,
            locations = listOf(ToolEntry.Location(path = "/tmp/opencode/source/before.cs.txt", line = 10)),
        )
        assertEquals(
            "/tmp/opencode/source/before.cs.txt",
            toolTargetSummary(outsideRead, primary, roots),
        )
        assertEquals(
            "/tmp/opencode/source/before.cs.txt",
            ToolNames.resolve(outsideRead, done = true, projectPath = primary, projectRoots = roots).target,
        )

        val secondaryDiff = ToolEntry(
            id = "t-diff",
            title = "Edit",
            toolKind = ToolEntry.Kind.EDIT,
            content = listOf(
                ToolContent.Diff(
                    path = "/workspace/shared/core/Util.kt",
                    oldText = "a",
                    newText = "b",
                ),
            ),
        )
        assertEquals(
            "shared/core/Util.kt",
            toolTargetSummary(secondaryDiff, primary, roots),
        )

        val windowsRead = ToolEntry(
            id = "t-win",
            title = "Read",
            toolKind = ToolEntry.Kind.READ,
            locations = listOf(ToolEntry.Location(path = """c:/Work/App/src\Main.kt""")),
        )
        assertEquals(
            "src/Main.kt",
            ToolNames.resolve(windowsRead, done = true, projectPath = """C:\Work\App""").target,
        )
    }

    @Test
    fun `splitDisplayFileNameAndParent handles POSIX and Windows paths across in-project and out-of-project rows`() {
        assertEquals("Main.kt" to "src", splitDisplayFileNameAndParent("src/Main.kt"))
        assertEquals("README.md" to "", splitDisplayFileNameAndParent("README.md"))
        assertEquals(
            "before.cs.txt" to "/tmp/opencode/source",
            splitDisplayFileNameAndParent("/tmp/opencode/source/before.cs.txt"),
        )
        assertEquals(
            "secret.txt" to """D:\Other\dir""",
            splitDisplayFileNameAndParent("""D:\Other\dir\secret.txt"""),
        )
        assertEquals("hosts" to "/", splitDisplayFileNameAndParent("/hosts"))
        assertEquals("" to "", splitDisplayFileNameAndParent("   "))
    }
}
