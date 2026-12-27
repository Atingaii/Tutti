package sh.kettu.kit.model

import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.client.HostClient
import sh.kettu.kit.client.artifacts
import sh.kettu.kit.client.readArtifact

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

    @Test
    fun unrecognizedArtifactTypeResolvesToUnknownWhileMissingTypeStaysWebOrCanvas() {
        val legacyWeb = ArtifactSummary(id = "w1", title = "Legacy", project = "/p", type = null)
        assertEquals(ArtifactKind.WEB, legacyWeb.kind)
        assertFalse(legacyWeb.isUnknownType)
        assertNull(legacyWeb.unknownTypeName)

        val blankTypeWeb = ArtifactSummary(id = "w2", title = "Blank", project = "/p", type = "   ")
        assertEquals(ArtifactKind.WEB, blankTypeWeb.kind)
        assertFalse(blankTypeWeb.isUnknownType)

        val legacyCanvas = ArtifactSummary(id = "c1", title = "Board", project = "/p", canvas = true, type = null)
        assertEquals(ArtifactKind.CANVAS, legacyCanvas.kind)
        assertFalse(legacyCanvas.isUnknownType)

        val doc = ArtifactSummary(id = "d1", title = "Doc", project = "/p", type = "document")
        assertEquals(ArtifactKind.DOCUMENT, doc.kind)
        assertFalse(doc.isUnknownType)

        val slides = ArtifactSummary(id = "s1", title = "Deck", project = "/p", type = "slides")
        assertEquals(ArtifactKind.SLIDES, slides.kind)
        assertFalse(slides.isUnknownType)

        val sheet = ArtifactSummary(id = "sh1", title = "Sheet", project = "/p", type = "sheet")
        assertEquals(ArtifactKind.SHEET, sheet.kind)
        assertFalse(sheet.isUnknownType)

        // Any non-blank type outside ArtifactTypeName is treated as unknown without needing an app update.
        val futureTyped = ArtifactSummary(id = "u1", title = "Future", project = "/p", type = "future_kind")
        assertEquals(ArtifactKind.UNKNOWN, futureTyped.kind)
        assertTrue(futureTyped.isUnknownType)
        assertEquals("future_kind", futureTyped.unknownTypeName)

        val diagram = ArtifactSummary(id = "u2", title = "Flow", project = "/p", type = "diagram")
        assertEquals(ArtifactKind.DIAGRAM, diagram.kind)
        assertFalse(diagram.isUnknownType)
        assertNull(diagram.unknownTypeName)
        assertTrue("diagram" in ArtifactTypeName.knownRawValues)

        assertEquals(ArtifactKind.WEB, ArtifactKind.fromWireKind(null))
        assertEquals(ArtifactKind.WEB, ArtifactKind.fromWireKind("web"))
        assertEquals(ArtifactKind.CANVAS, ArtifactKind.fromWireKind("canvas"))
        assertEquals(ArtifactKind.DOCUMENT, ArtifactKind.fromWireKind("document"))
        assertEquals(ArtifactKind.DIAGRAM, ArtifactKind.fromWireKind("diagram"))
        assertEquals(ArtifactKind.UNKNOWN, ArtifactKind.fromWireKind("whiteboard"))
    }

    @Test
    fun artifactContentUnknownDetectionCoversTypesFormatsMissingEntryAndLegacyResponses() {
        // Legacy hosts that omit `files` and `type` still render as web pages.
        val legacy = ArtifactContent(title = "Old", version = 1, html = "<h1>Hi</h1>", files = emptyList(), type = null)
        assertFalse(legacy.isUnknown)

        // Plain web page with index.html.
        val web = ArtifactContent(
            title = "Web",
            version = 1,
            html = "<h1>Hi</h1>",
            files = listOf(ArtifactFileInfo("index.html", 11, "text/html"), ArtifactFileInfo("app.css", 8, "text/css")),
            type = null,
        )
        assertFalse(web.isUnknown)

        // Canvas document without index.html is known.
        val canvas = ArtifactContent(
            title = "Board",
            version = 1,
            html = "",
            files = listOf(ArtifactFileInfo("canvas.json", 32, "application/json"), ArtifactFileInfo("home.html", 12, "text/html")),
            type = null,
        )
        assertFalse(canvas.isUnknown)

        // Known typed artifact at matching format version.
        val knownSlides = ArtifactContent(
            title = "Deck",
            version = 1,
            html = "",
            files = listOf(ArtifactFileInfo("slides.json", 64, "application/json")),
            type = ArtifactTypeInfo("slides", 1),
        )
        assertFalse(knownSlides.isUnknown)

        // Known typed artifact at an unsupported newer format version.
        val newerSlides = ArtifactContent(
            title = "Deck v2",
            version = 1,
            html = "",
            files = listOf(ArtifactFileInfo("slides.json", 64, "application/json")),
            type = ArtifactTypeInfo("slides", 2),
        )
        assertTrue(newerSlides.isUnknown)
        assertEquals("slides", newerSlides.unknownTypeName)

        // Unknown declared type name.
        val unknownType = ArtifactContent(
            title = "Whiteboard",
            version = 1,
            html = "",
            files = listOf(ArtifactFileInfo("board.json", 48, "application/json")),
            type = ArtifactTypeInfo("whiteboard", 1),
        )
        assertTrue(unknownType.isUnknown)
        assertEquals("whiteboard", unknownType.unknownTypeName)

        // Known diagram artifact at matching format version.
        val knownDiagram = ArtifactContent(
            title = "Flow",
            version = 1,
            html = "",
            files = listOf(ArtifactFileInfo("diagram.json", 128, "application/json")),
            type = ArtifactTypeInfo("diagram", 1),
        )
        assertFalse(knownDiagram.isUnknown)

        // Host stripped an unrecognized type to null, leaving only its non-HTML entry file.
        val strippedUnknown = ArtifactContent(
            title = "Future Board",
            version = 1,
            html = "",
            files = listOf(ArtifactFileInfo("future.json", 128, "application/json")),
            type = null,
        )
        assertTrue(strippedUnknown.isUnknown)
        assertNull(strippedUnknown.unknownTypeName)
    }

    @Test
    fun hostClientAdvertisesKnownArtifactTypesOnListAndRead() = runBlocking {
        val channel = FixtureChannel()
        var listTypes: List<String>? = null
        var readTypes: List<String>? = null
        channel.handle("artifacts.list") { params ->
            listTypes = (params["types"] as? JsonArray)?.mapNotNull { (it as? JsonPrimitive)?.content }
            JsonArray(emptyList())
        }
        channel.handle("artifacts.read") { params ->
            readTypes = (params["types"] as? JsonArray)?.mapNotNull { (it as? JsonPrimitive)?.content }
            JsonObject(
                mapOf(
                    "title" to JsonPrimitive("Demo"),
                    "version" to JsonPrimitive(1),
                    "html" to JsonPrimitive("<h1>ok</h1>"),
                    "files" to JsonArray(emptyList()),
                ),
            )
        }
        val client = HostClient(channel)
        client.artifacts(deleted = false)
        client.readArtifact("art_1")

        assertEquals(ArtifactTypeName.knownRawValues, listTypes)
        assertEquals(ArtifactTypeName.knownRawValues, readTypes)
    }
}
