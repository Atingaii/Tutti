package cn.sparkon.tutti.ui.common

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.KettuStrings
import sh.kettu.kit.model.LocalFileLink
import sh.kettu.kit.model.MediaKind
import sh.kettu.kit.model.Project
import sh.kettu.kit.model.ProjectRepository

class LocalLinkRouterTest {

    @Test
    fun `session thread routes project file URIs and relative paths directly to FileViewer`() {
        val project = "/home/alice/Downloads/kettu-issues"

        assertEquals(
            LinkTapDecision.OpenProjectFile("README.md", null),
            routeLinkTap("file:///home/alice/Downloads/kettu-issues/README.md", projectPath = project),
        )
        assertEquals(
            LinkTapDecision.OpenProjectFile("src/Main.kt", 10),
            routeLinkTap("file:///home/alice/Downloads/kettu-issues/src/Main.kt#L10-L20", projectPath = project),
        )
        assertEquals(
            LinkTapDecision.OpenProjectFile("docs/plan.md", 42),
            routeLinkTap("./docs/plan.md:42", projectPath = project),
        )
        assertEquals(
            LinkTapDecision.OpenProjectFile("docs/README.md", null),
            routeLinkTap("docs/README.md#overview", projectPath = project),
        )
    }

    @Test
    fun `session thread routes image links to in-app viewer and handles video or audio safely`() {
        val project = "/Users/alice/work/shop"

        // In-project image resolves to a normalized project-relative path.
        assertEquals(
            LinkTapDecision.OpenMediaImage(path = "assets/shot.png", title = "shot.png"),
            routeLinkTap("file:///Users/alice/work/shop/assets/shot.png", projectPath = project),
        )
        // Out-of-project image mentioned in the session thread stays openable via media.read.
        assertEquals(
            LinkTapDecision.OpenMediaImage(path = "file:///tmp/shots/qa-1.jpg", title = "qa-1.jpg"),
            routeLinkTap("file:///tmp/shots/qa-1.jpg#L1", projectPath = project),
        )
        // In-project video/audio opens in FileViewer; out-of-project media routes to session-authorized media.read.
        assertEquals(
            LinkTapDecision.OpenProjectFile("demos/run.mp4", null),
            routeLinkTap("demos/run.mp4", projectPath = project),
        )
        assertEquals(
            LinkTapDecision.OpenMediaFile(path = "/tmp/demos/run.mp4", title = "run.mp4", kind = MediaKind.VIDEO),
            routeLinkTap("/tmp/demos/run.mp4", projectPath = project),
        )
        assertEquals(
            LinkTapDecision.OpenMediaFile(path = "/tmp/audio/clip.mp3", title = "clip.mp3", kind = MediaKind.AUDIO),
            routeLinkTap("/tmp/audio/clip.mp3", projectPath = project),
        )
        assertEquals(
            LinkTapDecision.OpenMediaFile(path = "/tmp/docs/spec.pdf", title = "spec.pdf", kind = MediaKind.DOCUMENT),
            routeLinkTap("/tmp/docs/spec.pdf", projectPath = project),
        )
    }

    @Test
    fun `session thread blocks out-of-project and traversal paths with clear in-app notices`() {
        val project = "/Users/alice/work/shop"

        assertEquals(
            LinkTapDecision.ShowNotice("This file is outside the project."),
            routeLinkTap("file:///etc/passwd", projectPath = project),
        )
        assertEquals(
            LinkTapDecision.ShowNotice("This file is outside the project."),
            routeLinkTap("~/secret.md", projectPath = project),
        )
        assertEquals(
            LinkTapDecision.ShowNotice("Can't open this file link."),
            routeLinkTap("../../etc/passwd", projectPath = project),
        )
        assertEquals(
            LinkTapDecision.ShowNotice("Can't open this file link."),
            routeLinkTap("file://evil.example/share/README.md", projectPath = project),
        )
        assertEquals(
            LinkTapDecision.ShowNotice("Can't open this file link."),
            routeLinkTap("file:///Users/alice/work/shop/README.md", projectPath = ""),
        )
    }

    @Test
    fun `only http, https, and mailto URLs prompt external confirmation`() {
        val project = "/Users/alice/work/shop"

        assertEquals(
            LinkTapDecision.ConfirmExternalUrl("https://kettu.sh/docs"),
            routeLinkTap("https://kettu.sh/docs", projectPath = project),
        )
        assertEquals(
            LinkTapDecision.ConfirmExternalUrl("http://localhost:8080"),
            routeLinkTap("http://localhost:8080", projectPath = project),
        )
        assertEquals(
            LinkTapDecision.ConfirmExternalUrl("mailto:hi@kettu.sh"),
            routeLinkTap("mailto:hi@kettu.sh", projectPath = project),
        )
        assertEquals(
            LinkTapDecision.ConfirmExternalUrl("https://kettu.sh"),
            routeLinkTap("https://kettu.sh", projectPath = ""),
        )
        assertEquals(
            LinkTapDecision.Ignore,
            routeLinkTap("#section-1", projectPath = project),
        )
        assertEquals(
            LinkTapDecision.Ignore,
            routeLinkTap("   ", projectPath = project),
        )
        assertEquals(
            LinkTapDecision.ShowNotice("Cannot open link"),
            routeLinkTap("javascript:alert(1)", projectPath = project),
        )
        assertEquals(
            LinkTapDecision.ShowNotice("Cannot open link"),
            routeLinkTap("intent://scan/#Intent;end", projectPath = project),
        )
        assertEquals(
            LinkTapDecision.ShowNotice("Cannot open link"),
            routeLinkTap("vscode://file/tmp/a.kt", projectPath = project),
        )
    }

    @Test
    fun `markdown file preview resolves sibling and parent paths and enforces project boundary on media`() {
        val project = "/Users/alice/work/shop"
        val currentFile = "docs/guide.md"

        assertEquals(
            LinkTapDecision.OpenProjectFile("docs/api.md", 20),
            routeLinkTap(
                rawUrl = "./api.md#L20-L30",
                projectPath = project,
                relativeToFile = currentFile,
                allowOutOfProjectMedia = false,
            ),
        )
        assertEquals(
            LinkTapDecision.OpenProjectFile("README.md", null),
            routeLinkTap(
                rawUrl = "../README.md",
                projectPath = project,
                relativeToFile = currentFile,
                allowOutOfProjectMedia = false,
            ),
        )
        assertEquals(
            LinkTapDecision.OpenMediaImage(path = "docs/images/diagram.png", title = "diagram.png"),
            routeLinkTap(
                rawUrl = "./images/diagram.png",
                projectPath = project,
                relativeToFile = currentFile,
                allowOutOfProjectMedia = false,
            ),
        )
        assertEquals(
            LinkTapDecision.OpenMediaImage(path = "assets/hero.png", title = "hero.png"),
            routeLinkTap(
                rawUrl = "../assets/hero.png",
                projectPath = project,
                relativeToFile = currentFile,
                allowOutOfProjectMedia = false,
            ),
        )
        assertEquals(
            LinkTapDecision.ShowNotice("This file is outside the project."),
            routeLinkTap(
                rawUrl = "file:///tmp/outside.png",
                projectPath = project,
                relativeToFile = currentFile,
                allowOutOfProjectMedia = false,
            ),
        )
        assertEquals(
            LinkTapDecision.ShowNotice("Can't open this file link."),
            routeLinkTap(
                rawUrl = "../../outside.png",
                projectPath = project,
                relativeToFile = currentFile,
                allowOutOfProjectMedia = false,
            ),
        )
    }

    @Test
    fun `routes kettu URIs directly to in-app deep link handling instead of Cannot open link`() {
        val project = "/Users/alice/work/shop"

        assertEquals(
            LinkTapDecision.OpenKettuUri("kettu://artifact/art_01M8YG41KWYR99RSENN8EMKZHW"),
            routeLinkTap("kettu://artifact/art_01M8YG41KWYR99RSENN8EMKZHW", projectPath = project),
        )
        assertEquals(
            LinkTapDecision.OpenKettuUri("kettu://artifact/art_01M8YG41KWYR99RSENN8EMKZHW/page/p1"),
            routeLinkTap(
                rawUrl = "  kettu://artifact/art_01M8YG41KWYR99RSENN8EMKZHW/page/p1  ",
                projectPath = null,
            ),
        )
        assertEquals(
            LinkTapDecision.OpenKettuUri("kettu://unknown/path"),
            routeLinkTap("kettu://unknown/path", projectPath = project),
        )
        assertEquals(
            LinkTapDecision.OpenProjectFile("reports/summary.html", null),
            routeLinkTap("reports/summary.html", projectPath = project),
        )
    }

    @Test
    fun `normalizes POSIX, Windows, and relative workflow file deliverables into project-relative paths`() {
        val posixProject = "/workspace/project"
        val windowsProject = """C:\workspace\project"""

        assertEquals(
            DeliverableFileDecision.OpenFile("docs/report.md"),
            resolveDeliverableFile("/workspace/project/docs/report.md", posixProject),
        )
        assertEquals(
            DeliverableFileDecision.OpenFile("docs/report.md"),
            resolveDeliverableFile("/workspace/project/docs/report.md", "$posixProject/"),
        )
        assertEquals(
            DeliverableFileDecision.OpenFile("docs/report.md"),
            resolveDeliverableFile("""C:\workspace\project\docs\report.md""", windowsProject),
        )
        assertEquals(
            DeliverableFileDecision.OpenFile("docs/report.md"),
            resolveDeliverableFile("c:/Workspace/Project/docs/report.md", """C:\workspace\project\"""),
        )
        // 项目内的图片/媒体交付物同样归一化为项目相对路径以交由 FileViewer 预览
        assertEquals(
            DeliverableFileDecision.OpenFile("screenshots/result.png"),
            resolveDeliverableFile("""C:\workspace\project\screenshots\result.png""", windowsProject),
        )
        assertEquals(
            DeliverableFileDecision.OpenFile("docs/report.md"),
            resolveDeliverableFile("docs/report.md", posixProject),
        )
        assertEquals(
            DeliverableFileDecision.OpenFile("docs/report.md"),
            resolveDeliverableFile("""./docs\report.md""", windowsProject),
        )
    }

    @Test
    fun `rejects outside-project, traversal, UNC, directory, and malformed deliverable paths safely`() {
        val posixProject = "/workspace/project"
        val windowsProject = """C:\workspace\project"""

        assertEquals(
            DeliverableFileDecision.Rejected(
                reason = LocalFileLink.UnreadableReason.OUTSIDE_PROJECT,
                messageKey = "This file is outside the project.",
            ),
            resolveDeliverableFile("/etc/passwd", posixProject),
        )
        assertEquals(
            DeliverableFileDecision.Rejected(
                reason = LocalFileLink.UnreadableReason.OUTSIDE_PROJECT,
                messageKey = "This file is outside the project.",
            ),
            resolveDeliverableFile("/workspace/project-other/report.md", posixProject),
        )
        assertEquals(
            DeliverableFileDecision.Rejected(
                reason = LocalFileLink.UnreadableReason.OUTSIDE_PROJECT,
                messageKey = "This file is outside the project.",
            ),
            resolveDeliverableFile("""D:\other\secret.md""", windowsProject),
        )
        assertEquals(
            DeliverableFileDecision.Rejected(
                reason = LocalFileLink.UnreadableReason.OUTSIDE_PROJECT,
                messageKey = "This file is outside the project.",
            ),
            resolveDeliverableFile("/tmp/outside.png", posixProject),
        )
        assertEquals(
            DeliverableFileDecision.Rejected(
                reason = LocalFileLink.UnreadableReason.OUTSIDE_PROJECT,
                messageKey = "This file is outside the project.",
            ),
            resolveDeliverableFile("~/notes.md", posixProject),
        )
        assertEquals(
            DeliverableFileDecision.Rejected(
                reason = LocalFileLink.UnreadableReason.TRAVERSAL,
                messageKey = "Can't open this file link.",
            ),
            resolveDeliverableFile("../secret.md", posixProject),
        )
        assertEquals(
            DeliverableFileDecision.Rejected(
                reason = LocalFileLink.UnreadableReason.TRAVERSAL,
                messageKey = "Can't open this file link.",
            ),
            resolveDeliverableFile("/workspace/project/docs/../../etc/passwd", posixProject),
        )
        assertEquals(
            DeliverableFileDecision.Rejected(
                reason = LocalFileLink.UnreadableReason.TRAVERSAL,
                messageKey = "Can't open this file link.",
            ),
            resolveDeliverableFile("""C:\workspace\project\sub\..\..\secret.txt""", windowsProject),
        )
        assertEquals(
            DeliverableFileDecision.Rejected(
                reason = LocalFileLink.UnreadableReason.TRAVERSAL,
                messageKey = "Can't open this file link.",
            ),
            resolveDeliverableFile("../../outside.png", posixProject),
        )
        assertEquals(
            DeliverableFileDecision.Rejected(
                reason = LocalFileLink.UnreadableReason.INVALID,
                messageKey = "Can't open this file link.",
            ),
            resolveDeliverableFile("""\\server\share\report.md""", windowsProject),
        )
        assertEquals(
            DeliverableFileDecision.Rejected(
                reason = LocalFileLink.UnreadableReason.INVALID,
                messageKey = "Can't open this file link.",
            ),
            resolveDeliverableFile("//server/share/report.md", posixProject),
        )
        assertEquals(
            DeliverableFileDecision.Rejected(
                reason = LocalFileLink.UnreadableReason.INVALID,
                messageKey = "Can't open this file link.",
            ),
            resolveDeliverableFile("/workspace/project/docs/", posixProject),
        )
        assertEquals(
            DeliverableFileDecision.Rejected(
                reason = LocalFileLink.UnreadableReason.INVALID,
                messageKey = "Can't open this file link.",
            ),
            resolveDeliverableFile("""C:\workspace\project\docs\""", windowsProject),
        )
        assertEquals(
            DeliverableFileDecision.Rejected(
                reason = LocalFileLink.UnreadableReason.INVALID,
                messageKey = "Can't open this file link.",
            ),
            resolveDeliverableFile("   ", posixProject),
        )
        assertEquals(
            DeliverableFileDecision.Rejected(
                reason = LocalFileLink.UnreadableReason.INVALID,
                messageKey = "Can't open this file link.",
            ),
            resolveDeliverableFile("https://example.com/report.md", posixProject),
        )
        assertEquals(
            DeliverableFileDecision.Rejected(
                reason = LocalFileLink.UnreadableReason.INVALID,
                messageKey = "Can't open this file link.",
            ),
            resolveDeliverableFile("/workspace/project/docs/report.md", ""),
        )
    }

    @Test
    fun `openDeliverableFile routes normalized paths to FileViewer and surfaces errors without routing`() {
        val prevLocale = KettuStrings.currentLocale
        try {
            KettuStrings.currentLocale = "en"
            var navigated: AppRoute? = null
            var toast: String? = null

            openDeliverableFile(
                hostId = "h1",
                projectPath = """C:\workspace\project""",
                rawPath = """C:\workspace\project\docs\summary.md""",
                onNavigate = { navigated = it },
                onError = { toast = it },
            )
            assertEquals(
                AppRoute.FileViewer("h1", """C:\workspace\project""", "docs/summary.md"),
                navigated,
            )
            assertNull(toast)

            navigated = null
            openDeliverableFile(
                hostId = "h1",
                projectPath = "/workspace/project",
                rawPath = "/etc/passwd",
                onNavigate = { navigated = it },
                onError = { toast = it },
            )
            assertNull(navigated)
            assertEquals("This file is outside the project.", toast)
        } finally {
            KettuStrings.currentLocale = prevLocale
        }
    }

    @Test
    fun `deliverableFileDisplayName handles POSIX and Windows separators cleanly`() {
        assertEquals("report.md", deliverableFileDisplayName("/workspace/project/docs/report.md"))
        assertEquals("report.md", deliverableFileDisplayName("""C:\workspace\project\docs\report.md"""))
        assertEquals("report.md", deliverableFileDisplayName("""docs/sub\report.md"""))
        assertEquals("report.md", deliverableFileDisplayName("report.md"))
        assertEquals("docs", deliverableFileDisplayName("""C:\workspace\project\docs\"""))
        assertEquals("", deliverableFileDisplayName("   "))
        assertTrue(deliverableFileDisplayName("/").isNotEmpty())
    }

    @Test
    fun `collectSessionProjectRoots and findProjectForPath cover worktrees, multi-root folders, and repositories`() {
        val multiProject = Project(
            path = "/workspace/api",
            name = "Platform",
            folders = listOf("/workspace/api", "/workspace/web", "/workspace/shared"),
            repositories = listOf(
                ProjectRepository(path = "/workspace/api", name = "api", source = "root", git = true),
                ProjectRepository(path = "/workspace/shared/sdk", name = "sdk", source = "discovered", git = true),
                ProjectRepository(path = "/workspace/missing-repo", name = "missing", source = "added", git = true, missing = true),
            ),
        )

        // Matching a session started inside a secondary folder still finds its owning Project.
        assertEquals(multiProject, findProjectForPath(listOf(multiProject), "/workspace/web/"))
        assertEquals(multiProject, findProjectForPath(listOf(multiProject), "/workspace/shared/sdk"))
        assertNull(findProjectForPath(listOf(multiProject), "/workspace/unrelated"))

        // Worktree working folder stays first, followed by base project, extra folders, and non-missing repos.
        val roots = collectSessionProjectRoots(
            projectFolder = "/workspace/worktrees/feat-453",
            sessionProjectPath = "/workspace/web",
            project = multiProject,
        )
        assertEquals(
            listOf(
                "/workspace/worktrees/feat-453",
                "/workspace/web",
                "/workspace/api",
                "/workspace/shared",
                "/workspace/shared/sdk",
            ),
            roots,
        )
    }

    @Test
    fun `routeSessionFileTap enforces project boundary, multi-root resolution, and media handling for tool chips, diffs, refs, and changes`() {
        val primaryRoot = "/home/meny/Code/DLMTP-Template"
        val secondaryRoot = "/home/meny/Code/DLMTP-Shared"
        val roots = listOf(primaryRoot, secondaryRoot)

        // Exact issue #453 repro: out-of-project absolute path in /tmp/opencode/... must never route to FileViewer.
        assertEquals(
            LinkTapDecision.ShowNotice("This file is outside the project."),
            routeSessionFileTap(
                rawPath = "/tmp/opencode/canterlot_white_follow_20261220_0637/source/before.cs.txt",
                projectRoots = roots,
                line = 12,
            ),
        )
        // Sibling directory sharing the project name prefix must also be rejected as outside project.
        assertEquals(
            LinkTapDecision.ShowNotice("This file is outside the project."),
            routeSessionFileTap(
                rawPath = "/home/meny/Code/DLMTP-Template-other/src/App.cs",
                projectRoots = roots,
            ),
        )
        // In-project absolute path resolves to normalized relative path + matched root + line.
        assertEquals(
            LinkTapDecision.OpenProjectFile(
                relativePath = "src/App.cs",
                line = 42,
                projectPath = primaryRoot,
            ),
            routeSessionFileTap(
                rawPath = "/home/meny/Code/DLMTP-Template/src/App.cs",
                projectRoots = roots,
                line = 42,
            ),
        )
        // Secondary root path resolves to the secondary root so host files.read uses the matching projectPath.
        assertEquals(
            LinkTapDecision.OpenProjectFile(
                relativePath = "core/Helper.cs",
                line = 7,
                projectPath = secondaryRoot,
            ),
            routeSessionFileTap(
                rawPath = "/home/meny/Code/DLMTP-Shared/core/Helper.cs",
                projectRoots = roots,
                line = 7,
            ),
        )
        // Literal '#' in filesystem path is preserved for tool chips / diffs.
        assertEquals(
            LinkTapDecision.OpenProjectFile(
                relativePath = "C#/Program.cs",
                line = 10,
                projectPath = primaryRoot,
            ),
            routeSessionFileTap(
                rawPath = "/home/meny/Code/DLMTP-Template/C#/Program.cs",
                projectRoots = roots,
                line = 10,
            ),
        )
        // Out-of-project media keeps routing to session-authorized media.read instead of failing files.read.
        assertEquals(
            LinkTapDecision.OpenMediaImage(
                path = "/tmp/opencode/shots/capture.png",
                title = "capture.png",
                projectPath = primaryRoot,
            ),
            routeSessionFileTap(
                rawPath = "/tmp/opencode/shots/capture.png",
                projectRoots = roots,
            ),
        )
        assertEquals(
            LinkTapDecision.OpenMediaFile(
                path = "/tmp/opencode/out/report.pdf",
                title = "report.pdf",
                kind = MediaKind.DOCUMENT,
                projectPath = primaryRoot,
            ),
            routeSessionFileTap(
                rawPath = "/tmp/opencode/out/report.pdf",
                projectRoots = roots,
            ),
        )
        // In-project image in a secondary root resolves relative to that secondary root.
        assertEquals(
            LinkTapDecision.OpenMediaImage(
                path = "assets/diagram.png",
                title = "diagram.png",
                projectPath = secondaryRoot,
            ),
            routeSessionFileTap(
                rawPath = "/home/meny/Code/DLMTP-Shared/assets/diagram.png",
                projectRoots = roots,
            ),
        )
        // Message ContentRef.Link external URLs and kettu:// deep links route safely instead of FileViewer.
        assertEquals(
            LinkTapDecision.ConfirmExternalUrl("https://github.com/KettuAI/android/issues/453"),
            routeSessionFileTap("https://github.com/KettuAI/android/issues/453", projectRoots = roots),
        )
        assertEquals(
            LinkTapDecision.OpenKettuUri("kettu://artifact/art_01M8YG41KWYR99RSENN8EMKZHW"),
            routeSessionFileTap("kettu://artifact/art_01M8YG41KWYR99RSENN8EMKZHW", projectRoots = roots),
        )
        // Traversal, UNC, glob, and root directory paths are blocked.
        assertEquals(
            LinkTapDecision.ShowNotice("Can't open this file link."),
            routeSessionFileTap("../../etc/passwd", projectRoots = roots),
        )
        assertEquals(
            LinkTapDecision.ShowNotice("Can't open this file link."),
            routeSessionFileTap("""\\server\share\before.cs.txt""", projectRoots = roots),
        )
        assertEquals(
            LinkTapDecision.ShowNotice("Can't open this file link."),
            routeSessionFileTap("/home/meny/Code/DLMTP-Template/src/*.cs", projectRoots = roots),
        )
        assertEquals(
            LinkTapDecision.ShowNotice("Can't open this file link."),
            routeSessionFileTap("/home/meny/Code/DLMTP-Template", projectRoots = roots),
        )
    }

    @Test
    fun `routeLinkTap and openDeliverableFile resolve files inside secondary project roots`() {
        val worktree = "/workspace/wt-1"
        val mainRepo = "/workspace/main"
        val extra = "/workspace/shared"
        val roots = listOf(worktree, mainRepo, extra)

        assertEquals(
            LinkTapDecision.OpenProjectFile(relativePath = "src/A.kt", line = 5, projectPath = null),
            routeLinkTap("/workspace/wt-1/src/A.kt:5", projectPath = worktree, projectRoots = roots),
        )
        assertEquals(
            LinkTapDecision.OpenProjectFile(relativePath = "lib/B.kt", line = 9, projectPath = extra),
            routeLinkTap("/workspace/shared/lib/B.kt#L9", projectPath = worktree, projectRoots = roots),
        )
        assertEquals(
            DeliverableFileDecision.OpenFile(relativePath = "docs/spec.md", projectPath = mainRepo),
            resolveDeliverableFile("/workspace/main/docs/spec.md", projectPath = worktree, projectRoots = roots),
        )

        var navigated: AppRoute? = null
        var error: String? = null
        openDeliverableFile(
            hostId = "h1",
            projectPath = worktree,
            rawPath = "/workspace/shared/docs/api.md",
            onNavigate = { navigated = it },
            onError = { error = it },
            projectRoots = roots,
        )
        assertEquals(AppRoute.FileViewer("h1", extra, "docs/api.md"), navigated)
        assertNull(error)
    }

    @Test
    fun `resolveFileViewerTarget normalizes valid targets and blocks out-of-project or traversal paths before files read`() {
        val posixProject = "/home/meny/Code/DLMTP-Template"
        val winProject = """C:\Work\App"""

        assertEquals(
            FileViewerTarget.Valid(posixProject, "src/App.cs"),
            resolveFileViewerTarget(posixProject, "/home/meny/Code/DLMTP-Template/src/App.cs"),
        )
        assertEquals(
            FileViewerTarget.Valid(posixProject, "docs/C# Guide.md"),
            resolveFileViewerTarget(posixProject, "docs/C# Guide.md"),
        )
        assertEquals(
            FileViewerTarget.Valid(posixProject, "logs/run:12.log"),
            resolveFileViewerTarget(posixProject, "logs/run:12.log"),
        )
        assertEquals(
            FileViewerTarget.Valid(winProject, "src/Main.kt"),
            resolveFileViewerTarget(winProject, """c:/work/app/src\Main.kt"""),
        )
        assertEquals(
            FileViewerTarget.Invalid(
                reason = LocalFileLink.UnreadableReason.OUTSIDE_PROJECT,
                messageKey = "This file is outside the project.",
            ),
            resolveFileViewerTarget(
                posixProject,
                "/tmp/opencode/canterlot_white_follow_20261220_0637/source/before.cs.txt",
            ),
        )
        assertEquals(
            FileViewerTarget.Invalid(
                reason = LocalFileLink.UnreadableReason.OUTSIDE_PROJECT,
                messageKey = "This file is outside the project.",
            ),
            resolveFileViewerTarget(winProject, """D:\Other\secret.txt"""),
        )
        assertEquals(
            FileViewerTarget.Invalid(
                reason = LocalFileLink.UnreadableReason.TRAVERSAL,
                messageKey = "Can't open this file link.",
            ),
            resolveFileViewerTarget(posixProject, "../../etc/passwd"),
        )
        assertEquals(
            FileViewerTarget.Invalid(
                reason = LocalFileLink.UnreadableReason.INVALID,
                messageKey = "Can't open this file link.",
            ),
            resolveFileViewerTarget("", "src/App.cs"),
        )
    }
}
