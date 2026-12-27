package cn.sparkon.tutti.ui.artifacts

import kotlinx.coroutines.runBlocking
import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.model.ArtifactContent
import sh.kettu.kit.model.ArtifactExportFiles
import sh.kettu.kit.model.ArtifactFileInfo
import sh.kettu.kit.model.ArtifactKind
import sh.kettu.kit.model.ArtifactPaths
import sh.kettu.kit.model.ArtifactTypeInfo
import sh.kettu.kit.model.ArtifactTypeName
import java.util.Locale

class ArtifactExportTest {

    private class RecordingExportBackend(
        private val contentByKey: Map<Pair<String, Int>, ArtifactContent> = emptyMap(),
        private val filesByKey: Map<Triple<String, Int, String>, ByteArray> = emptyMap(),
        private val typedPdfBytes: ByteArray = "%PDF-1.7\ntyped".toByteArray(Charsets.UTF_8),
        private val typedExportFiles: ArtifactExportFiles = ArtifactExportFiles(
            title = "Report",
            files = listOf(ArtifactExportFiles.ExportedFile("document.docx", byteArrayOf(1, 2, 3))),
        ),
    ) : ArtifactExportBackend {
        val readCalls = mutableListOf<Pair<String, Int>>()
        val fileCalls = mutableListOf<Triple<String, Int, String>>()
        val typedPdfCalls = mutableListOf<Pair<String, Int>>()
        val typedExportCalls = mutableListOf<Triple<String, Int, String>>()
        val localWebViewDocuments = mutableListOf<LocalPdfPrintDocument>()
        val sharedFiles = mutableListOf<SharedCall>()

        data class SharedCall(
            val fileName: String,
            val bytes: ByteArray,
            val title: String,
            val mimeType: String,
        )

        override suspend fun readArtifact(artifactId: String, version: Int): ArtifactContent {
            readCalls.add(artifactId to version)
            return contentByKey[artifactId to version]
                ?: throw IllegalStateException("Missing fixture for $artifactId@$version")
        }

        override suspend fun fetchArtifactFile(artifactId: String, version: Int, path: String): ByteArray {
            fileCalls.add(Triple(artifactId, version, path))
            return filesByKey[Triple(artifactId, version, path)]
                ?: throw IllegalStateException("Missing file fixture $path for $artifactId@$version")
        }

        override suspend fun printTypedPdf(artifactId: String, version: Int): ByteArray {
            typedPdfCalls.add(artifactId to version)
            return typedPdfBytes
        }

        override suspend fun exportTypedFile(
            artifactId: String,
            version: Int,
            wireFormat: String,
        ): ArtifactExportFiles {
            typedExportCalls.add(Triple(artifactId, version, wireFormat))
            return typedExportFiles
        }

        override suspend fun printLocalWebViewPdf(document: LocalPdfPrintDocument) {
            localWebViewDocuments.add(document)
        }

        override suspend fun shareExportedBytes(
            fileName: String,
            bytes: ByteArray,
            title: String,
            mimeType: String,
        ) {
            sharedFiles.add(SharedCall(fileName, bytes, title, mimeType))
        }
    }

    @Test
    fun exportRouteSeparatesWebAndCanvasPdfFromTypedHostPrintPdf() {
        assertEquals(
            ArtifactExportRoute.LOCAL_WEBVIEW_PDF,
            resolveArtifactExportRoute(ArtifactKind.WEB, ArtifactExportFormat.PDF),
        )
        assertEquals(
            ArtifactExportRoute.LOCAL_WEBVIEW_PDF,
            resolveArtifactExportRoute(ArtifactKind.CANVAS, ArtifactExportFormat.PDF),
        )

        assertEquals(
            ArtifactExportRoute.HOST_TYPED_PRINT_PDF,
            resolveArtifactExportRoute(ArtifactKind.DOCUMENT, ArtifactExportFormat.PDF),
        )
        assertEquals(
            ArtifactExportRoute.HOST_TYPED_PRINT_PDF,
            resolveArtifactExportRoute(ArtifactKind.SLIDES, ArtifactExportFormat.PDF),
        )
        assertEquals(
            ArtifactExportRoute.HOST_TYPED_PRINT_PDF,
            resolveArtifactExportRoute(ArtifactKind.SHEET, ArtifactExportFormat.PDF),
        )

        assertEquals(
            ArtifactExportRoute.HOST_TYPED_EXPORT,
            resolveArtifactExportRoute(ArtifactKind.DOCUMENT, ArtifactExportFormat.WORD),
        )
        assertEquals(
            ArtifactExportRoute.HOST_TYPED_EXPORT,
            resolveArtifactExportRoute(ArtifactKind.DOCUMENT, ArtifactExportFormat.MARKDOWN),
        )
        assertEquals(
            ArtifactExportRoute.HOST_TYPED_EXPORT,
            resolveArtifactExportRoute(ArtifactKind.SLIDES, ArtifactExportFormat.POWERPOINT),
        )
        assertEquals(
            ArtifactExportRoute.HOST_TYPED_EXPORT,
            resolveArtifactExportRoute(ArtifactKind.SHEET, ArtifactExportFormat.EXCEL),
        )
        assertEquals(
            ArtifactExportRoute.HOST_TYPED_EXPORT,
            resolveArtifactExportRoute(ArtifactKind.SHEET, ArtifactExportFormat.CSV),
        )

        // Unsupported kind/format combinations fail closed.
        assertNull(resolveArtifactExportRoute(ArtifactKind.WEB, ArtifactExportFormat.WORD))
        assertNull(resolveArtifactExportRoute(ArtifactKind.WEB, ArtifactExportFormat.CSV))
        assertNull(resolveArtifactExportRoute(ArtifactKind.CANVAS, ArtifactExportFormat.POWERPOINT))
        assertNull(resolveArtifactExportRoute(ArtifactKind.CANVAS, ArtifactExportFormat.EXCEL))
        assertNull(resolveArtifactExportRoute(ArtifactKind.DOCUMENT, ArtifactExportFormat.EXCEL))
        assertNull(resolveArtifactExportRoute(ArtifactKind.SLIDES, ArtifactExportFormat.MARKDOWN))
        assertNull(resolveArtifactExportRoute(ArtifactKind.SHEET, ArtifactExportFormat.WORD))
        assertTrue(exportFormatsForKind(ArtifactKind.DIAGRAM).isEmpty())
        assertTrue(exportFormatsForKind(ArtifactKind.UNKNOWN).isEmpty())
        ArtifactExportFormat.entries.forEach { fmt ->
            assertNull(resolveArtifactExportRoute(ArtifactKind.DIAGRAM, fmt))
            assertNull(resolveArtifactExportRoute(ArtifactKind.UNKNOWN, fmt))
        }
    }

    @Test
    fun webArtifactPdfUsesLocalWebViewAndNeverCallsHostPrintPdf() = runBlocking {
        val html = "<!doctype html><html><head><title>Demo</title></head><body><h1>Landing</h1></body></html>"
        val backend = RecordingExportBackend(
            contentByKey = mapOf(
                ("art-web" to 3) to ArtifactContent(
                    title = "Landing Page",
                    version = 3,
                    html = html,
                    files = listOf(ArtifactFileInfo("index.html", html.length, "text/html")),
                    type = null,
                ),
            ),
        )

        executeArtifactExport(
            backend = backend,
            artifactId = "art-web",
            title = "Q4/Landing.pdf",
            version = 3,
            kind = ArtifactKind.WEB,
            format = ArtifactExportFormat.PDF,
            runtimeScript = "var __kettuRuntime={start:function(){}};",
        )

        assertTrue(backend.typedPdfCalls.isEmpty(), "WEB PDF export must never invoke artifacts.printPdf")
        assertTrue(backend.typedExportCalls.isEmpty())
        assertTrue(backend.sharedFiles.isEmpty())
        assertEquals(listOf("art-web" to 3), backend.readCalls)
        assertEquals(1, backend.localWebViewDocuments.size)

        val doc = backend.localWebViewDocuments.single()
        val expectedHost = artifactSandboxHost("", "art-web")
        assertEquals("Q4-Landing", doc.jobName)
        assertEquals(3, doc.version)
        assertFalse(doc.isCanvasComposite)
        assertEquals(expectedHost, doc.sandboxHost)
        assertEquals("/_kettu/v/3/index.html", doc.mainUrlPath)
        assertEquals("https://$expectedHost/_kettu/v/3/index.html", doc.mainUrl)
        assertTrue(doc.mainHtml.contains("<h1>Landing</h1>"))
        assertTrue(doc.mainHtml.contains("RTCPeerConnection"))
        assertTrue(doc.mainHtml.contains("/_kettu/v1"))
        assertTrue(doc.mainHtml.contains("print-color-adjust:exact"))
        assertTrue(doc.mainHtml.contains("__kettuRuntime.start"))
    }

    @Test
    fun webArtifactPdfSupportsCustomEntryPathWhenViewingSubPage() = runBlocking {
        val subHtml = "<!doctype html><html><head></head><body><p>Subpage</p></body></html>"
        val backend = RecordingExportBackend(
            contentByKey = mapOf(
                ("art-web-sub" to 2) to ArtifactContent(
                    title = "Docs",
                    version = 2,
                    html = "<html><body>Main</body></html>",
                    files = listOf(
                        ArtifactFileInfo("index.html", 28, "text/html"),
                        ArtifactFileInfo("pages/notes.html", subHtml.length, "text/html"),
                    ),
                    type = null,
                ),
            ),
            filesByKey = mapOf(
                Triple("art-web-sub", 2, "pages/notes.html") to subHtml.toByteArray(Charsets.UTF_8),
            ),
        )

        executeArtifactExport(
            backend = backend,
            artifactId = "art-web-sub",
            title = "Docs",
            version = 2,
            kind = ArtifactKind.WEB,
            format = ArtifactExportFormat.PDF,
            entryPath = "pages/notes.html",
        )

        assertTrue(backend.typedPdfCalls.isEmpty())
        val doc = backend.localWebViewDocuments.single()
        assertEquals("/_kettu/v/2/pages/notes.html", doc.mainUrlPath)
        assertTrue(doc.mainHtml.contains("<p>Subpage</p>"))
    }

    @Test
    fun canvasDocumentPdfBuildsCompositeFramesAndNeverCallsHostPrintPdf() = runBlocking {
        val canvasJson = """
            {
              "canvases": [
                { "id": "c1", "name": "Flow <A>" },
                { "id": "c2", "name": "Mobile" }
              ],
              "pages": [
                { "id": "p1", "canvas": "c1", "name": "Desktop \"Home\"", "file": "index.html", "x": 0, "y": 0, "width": 1280, "height": 800 },
                { "id": "p2", "canvas": "c1", "name": "Blank Draft", "file": "missing.html", "x": 1400, "y": 0, "width": 1280, "height": 800 },
                { "id": "p3", "canvas": "c2", "name": "Checkout", "file": "screens/checkout screen.html", "x": 0, "y": 0, "width": 390, "height": 844 }
              ],
              "notes": [
                { "id": "n1", "canvas": "c1", "kind": "sticky", "color": "yellow", "x": 20, "y": 900, "width": 240, "text": "Review <CTA> copy", "by": "Designer", "done": false }
              ]
            }
        """.trimIndent()

        val backend = RecordingExportBackend(
            contentByKey = mapOf(
                ("art-canvas" to 5) to ArtifactContent(
                    title = "Product <Canvas>",
                    version = 5,
                    html = "",
                    files = listOf(
                        ArtifactFileInfo(ArtifactPaths.CANVAS, canvasJson.length, "application/json"),
                        ArtifactFileInfo("index.html", 120, "text/html"),
                        ArtifactFileInfo("screens/checkout screen.html", 150, "text/html"),
                    ),
                    type = null,
                ),
            ),
            filesByKey = mapOf(
                Triple("art-canvas", 5, ArtifactPaths.CANVAS) to canvasJson.toByteArray(Charsets.UTF_8),
            ),
        )

        val previousLocale = Locale.getDefault()
        Locale.setDefault(Locale.GERMANY)
        try {
            executeArtifactExport(
                backend = backend,
                artifactId = "art-canvas",
                title = "Product <Canvas>",
                version = 5,
                kind = ArtifactKind.CANVAS,
                format = ArtifactExportFormat.PDF,
            )
        } finally {
            Locale.setDefault(previousLocale)
        }

        assertTrue(backend.typedPdfCalls.isEmpty(), "CANVAS PDF export must never invoke artifacts.printPdf")
        assertTrue(backend.typedExportCalls.isEmpty())
        assertTrue(backend.sharedFiles.isEmpty())
        assertEquals(1, backend.localWebViewDocuments.size)

        val doc = backend.localWebViewDocuments.single()
        val expectedHost = artifactSandboxHost("", "art-canvas")
        assertTrue(doc.isCanvasComposite)
        assertEquals(expectedHost, doc.sandboxHost)
        assertEquals("/_kettu/print/5/canvas.html", doc.mainUrlPath)
        assertEquals("https://$expectedHost/_kettu/print/5/canvas.html", doc.mainUrl)
        assertEquals(9_000L, doc.loadTimeoutMs)

        // Includes non-blank frames, escapes HTML, encodes URL spaces, uses US decimal separator, and skips missing files.
        assertTrue(doc.mainHtml.contains("https://$expectedHost/_kettu/v/5/index.html"))
        assertTrue(doc.mainHtml.contains("https://$expectedHost/_kettu/v/5/screens/checkout%20screen.html"))
        assertFalse(doc.mainHtml.contains("missing.html"))
        assertTrue(doc.mainHtml.contains("Flow &lt;A&gt; · Desktop &quot;Home&quot;"))
        assertTrue(doc.mainHtml.contains("Mobile · Checkout"))
        assertTrue(doc.mainHtml.contains("Review &lt;CTA&gt; copy"))
        assertTrue(doc.mainHtml.contains("transform:scale(0.53125)"))
        assertFalse(doc.mainHtml.contains("transform:scale(0,"))
        assertTrue(doc.mainHtml.contains("""sandbox="allow-scripts allow-same-origin""""))
        assertTrue(doc.mainHtml.contains("script-src 'none'"))
    }

    @Test
    fun legacySingleFileCanvasPdfUsesLocalWebViewAndNeverCallsHostPrintPdf() = runBlocking {
        val legacyHtml = """<!doctype html><html><body><section data-page="Home">Hi</section><section data-page="About">Bye</section></body></html>"""
        val backend = RecordingExportBackend(
            contentByKey = mapOf(
                ("art-legacy-canvas" to 1) to ArtifactContent(
                    title = "Legacy Board",
                    version = 1,
                    html = legacyHtml,
                    files = listOf(ArtifactFileInfo("index.html", legacyHtml.length, "text/html")),
                    type = null,
                ),
            ),
        )

        executeArtifactExport(
            backend = backend,
            artifactId = "art-legacy-canvas",
            title = "Legacy Board",
            version = 1,
            kind = ArtifactKind.CANVAS,
            format = ArtifactExportFormat.PDF,
        )

        assertTrue(backend.typedPdfCalls.isEmpty())
        val doc = backend.localWebViewDocuments.single()
        assertFalse(doc.isCanvasComposite)
        assertEquals("/_kettu/v/1/index.html", doc.mainUrlPath)
        assertTrue(doc.mainHtml.contains("""data-page="Home""""))
    }

    @Test
    fun emptyCanvasWithoutRenderablePagesOrNotesFailsWithoutCallingHostPrintPdf() {
        val emptyCanvasJson = """
            {
              "canvases": [{ "id": "c1", "name": "Empty" }],
              "pages": [{ "id": "p1", "canvas": "c1", "name": "Draft", "file": "draft.html", "x": 0, "y": 0, "width": 800, "height": 600 }],
              "notes": []
            }
        """.trimIndent()
        val backend = RecordingExportBackend(
            contentByKey = mapOf(
                ("art-empty-canvas" to 1) to ArtifactContent(
                    title = "Empty",
                    version = 1,
                    html = "",
                    files = listOf(ArtifactFileInfo(ArtifactPaths.CANVAS, emptyCanvasJson.length, "application/json")),
                    type = null,
                ),
            ),
            filesByKey = mapOf(
                Triple("art-empty-canvas", 1, ArtifactPaths.CANVAS) to emptyCanvasJson.toByteArray(Charsets.UTF_8),
            ),
        )

        assertThrows(IllegalStateException::class.java) {
            runBlocking {
                executeArtifactExport(
                    backend = backend,
                    artifactId = "art-empty-canvas",
                    title = "Empty",
                    version = 1,
                    kind = ArtifactKind.CANVAS,
                    format = ArtifactExportFormat.PDF,
                )
            }
        }
        assertTrue(backend.typedPdfCalls.isEmpty())
        assertTrue(backend.localWebViewDocuments.isEmpty())
    }

    @Test
    fun typedSheetPdfCallsHostPrintPdfAndSharesPdfBytes() = runBlocking {
        val pdfBytes = "%PDF-1.7\nsheet-pdf".toByteArray(Charsets.UTF_8)
        val backend = RecordingExportBackend(typedPdfBytes = pdfBytes)

        executeArtifactExport(
            backend = backend,
            artifactId = "art-sheet",
            title = "Budget / 2026",
            version = 4,
            kind = ArtifactKind.SHEET,
            format = ArtifactExportFormat.PDF,
        )

        assertEquals(listOf("art-sheet" to 4), backend.typedPdfCalls)
        assertTrue(backend.readCalls.isEmpty())
        assertTrue(backend.localWebViewDocuments.isEmpty())
        assertTrue(backend.typedExportCalls.isEmpty())
        assertEquals(1, backend.sharedFiles.size)
        val shared = backend.sharedFiles.single()
        assertEquals("Budget - 2026.pdf", shared.fileName)
        assertEquals("application/pdf", shared.mimeType)
        assertArrayEquals(pdfBytes, shared.bytes)
    }

    @Test
    fun typedDocumentAndSlidesExportsUseHostExportAndPreferMatchingExtension() = runBlocking {
        val mdBytes = "# Spec\n".toByteArray(Charsets.UTF_8)
        val backend = RecordingExportBackend(
            typedExportFiles = ArtifactExportFiles(
                title = "Spec",
                files = listOf(
                    ArtifactExportFiles.ExportedFile("images/chart.png", byteArrayOf(9, 9)),
                    ArtifactExportFiles.ExportedFile("document.md", mdBytes),
                ),
            ),
        )

        executeArtifactExport(
            backend = backend,
            artifactId = "art-doc",
            title = "Spec",
            version = 2,
            kind = ArtifactKind.DOCUMENT,
            format = ArtifactExportFormat.MARKDOWN,
        )

        assertEquals(listOf(Triple("art-doc", 2, "md")), backend.typedExportCalls)
        assertTrue(backend.typedPdfCalls.isEmpty())
        assertTrue(backend.localWebViewDocuments.isEmpty())
        val shared = backend.sharedFiles.single()
        assertEquals("document.md", shared.fileName)
        assertEquals("text/markdown", shared.mimeType)
        assertArrayEquals(mdBytes, shared.bytes)
    }

    @Test
    fun staleCallerKindReconcilesAgainstAuthoritativeArtifactContentType() = runBlocking {
        val pdfBytes = "%PDF-1.7\nreconciled".toByteArray(Charsets.UTF_8)
        val backend = RecordingExportBackend(
            contentByKey = mapOf(
                ("art-typed" to 7) to ArtifactContent(
                    title = "Financial Model",
                    version = 7,
                    html = "",
                    files = listOf(ArtifactFileInfo("workbook.json", 64, "application/json")),
                    type = ArtifactTypeInfo(ArtifactTypeName.SHEET.rawValue, 1),
                ),
            ),
            typedPdfBytes = pdfBytes,
        )

        executeArtifactExport(
            backend = backend,
            artifactId = "art-typed",
            title = "Financial Model",
            version = 7,
            kind = ArtifactKind.WEB,
            format = ArtifactExportFormat.PDF,
        )

        assertEquals(listOf("art-typed" to 7), backend.typedPdfCalls)
        assertTrue(backend.localWebViewDocuments.isEmpty())
        assertEquals(1, backend.sharedFiles.size)
        assertArrayEquals(pdfBytes, backend.sharedFiles.single().bytes)
    }

    @Test
    fun unknownContentTypeRejectsExportInsteadOfPrintingBlankWebViewPdf() {
        val declaredUnknown = ArtifactContent(
            title = "Future",
            version = 1,
            html = "",
            files = listOf(ArtifactFileInfo("future.json", 24, "application/json")),
            type = ArtifactTypeInfo("future_kind", 1),
        )
        val newerFormatSlides = ArtifactContent(
            title = "Deck v2",
            version = 1,
            html = "",
            files = listOf(ArtifactFileInfo("slides.json", 64, "application/json")),
            type = ArtifactTypeInfo("slides", 2),
        )
        val hostStrippedUnknown = ArtifactContent(
            title = "Flow",
            version = 1,
            html = "",
            files = listOf(ArtifactFileInfo("diagram.json", 64, "application/json")),
            type = null,
        )
        val legacyWeb = ArtifactContent(
            title = "Legacy",
            version = 1,
            html = "<h1>Legacy</h1>",
            files = emptyList(),
            type = null,
        )

        assertEquals(ArtifactKind.UNKNOWN, resolveArtifactKindFromContent(declaredUnknown, ArtifactKind.WEB))
        assertEquals(ArtifactKind.UNKNOWN, resolveArtifactKindFromContent(newerFormatSlides, ArtifactKind.SLIDES))
        assertEquals(ArtifactKind.UNKNOWN, resolveArtifactKindFromContent(hostStrippedUnknown, ArtifactKind.WEB))
        assertEquals(ArtifactKind.WEB, resolveArtifactKindFromContent(legacyWeb, ArtifactKind.WEB))

        val backend = RecordingExportBackend(
            contentByKey = mapOf(
                ("art-future" to 1) to declaredUnknown,
                ("art-stripped" to 1) to hostStrippedUnknown,
            ),
        )

        assertThrows(IllegalArgumentException::class.java) {
            runBlocking {
                executeArtifactExport(
                    backend = backend,
                    artifactId = "art-future",
                    title = "Future",
                    version = 1,
                    kind = ArtifactKind.UNKNOWN,
                    format = ArtifactExportFormat.PDF,
                )
            }
        }
        assertThrows(IllegalArgumentException::class.java) {
            runBlocking {
                executeArtifactExport(
                    backend = backend,
                    artifactId = "art-future",
                    title = "Future",
                    version = 1,
                    kind = ArtifactKind.WEB,
                    format = ArtifactExportFormat.PDF,
                )
            }
        }
        assertThrows(IllegalArgumentException::class.java) {
            runBlocking {
                executeArtifactExport(
                    backend = backend,
                    artifactId = "art-stripped",
                    title = "Flow",
                    version = 1,
                    kind = ArtifactKind.WEB,
                    format = ArtifactExportFormat.PDF,
                )
            }
        }

        assertTrue(backend.typedPdfCalls.isEmpty())
        assertTrue(backend.localWebViewDocuments.isEmpty())
        assertTrue(backend.typedExportCalls.isEmpty())
    }

    @Test
    fun printInterceptSandboxEnforcesOriginCdnAllowlistAndPreventsCanvasIndexCollision() {
        val canvasMainPath = buildArtifactPrintCanvasUrlPath(3)
        val ownHost = artifactSandboxHost("host-1", "art-print")
        val otherHost = artifactSandboxHost("host-1", "art-other")

        // Synthetic canvas wrapper loads as MainDocument while a canvas frame named index.html loads as StaticFile.
        assertEquals(
            ArtifactInterceptPlan.MainDocument,
            planArtifactPrintIntercept("https", ownHost, -1, canvasMainPath, canvasMainPath, ownHost),
        )
        assertEquals(
            ArtifactInterceptPlan.StaticFile(3, "index.html"),
            planArtifactPrintIntercept("https", ownHost, -1, "/_kettu/v/3/index.html", canvasMainPath, ownHost),
        )
        assertEquals(
            ArtifactInterceptPlan.StaticFile(3, "assets/icon name.svg"),
            planArtifactPrintIntercept("https", ownHost, 443, "/_kettu/v/3/assets/icon%20name.svg", canvasMainPath, ownHost),
        )

        // Local missing paths and traversal stay contained on the sandbox origin.
        assertEquals(
            ArtifactInterceptPlan.LocalEmpty(204, "No Content"),
            planArtifactPrintIntercept("https", ownHost, -1, "/favicon.ico", canvasMainPath, ownHost),
        )
        assertEquals(
            ArtifactInterceptPlan.LocalEmpty(404, "Not Found"),
            planArtifactPrintIntercept("https", ownHost, -1, "/_kettu/v/3/../secret", canvasMainPath, ownHost),
        )

        // Another artifact's sandbox host is strictly blocked.
        assertEquals(
            ArtifactInterceptPlan.Forbidden,
            planArtifactPrintIntercept("https", otherHost, -1, "/_kettu/v/3/index.html", canvasMainPath, ownHost),
        )

        // Official allowlisted HTTPS CDNs and inline schemes pass through; everything else is forbidden.
        assertEquals(
            ArtifactInterceptPlan.PassThrough,
            planArtifactPrintIntercept("https", "fonts.googleapis.com", -1, "/css2", canvasMainPath, ownHost),
        )
        assertEquals(
            ArtifactInterceptPlan.PassThrough,
            planArtifactPrintIntercept("data", null, -1, null, canvasMainPath, ownHost),
        )
        assertEquals(
            ArtifactInterceptPlan.PassThrough,
            planArtifactPrintIntercept("blob", null, -1, null, canvasMainPath, ownHost),
        )
        assertEquals(
            ArtifactInterceptPlan.Forbidden,
            planArtifactPrintIntercept("https", "evil.example", -1, "/steal", canvasMainPath, ownHost),
        )
        assertEquals(
            ArtifactInterceptPlan.Forbidden,
            planArtifactPrintIntercept("http", "fonts.googleapis.com", -1, "/css2", canvasMainPath, ownHost),
        )
        assertEquals(
            ArtifactInterceptPlan.Forbidden,
            planArtifactPrintIntercept("https", "fonts.googleapis.com", 8443, "/css2", canvasMainPath, ownHost),
        )
        assertEquals(
            ArtifactInterceptPlan.Forbidden,
            planArtifactPrintIntercept("file", "", -1, "/etc/passwd", canvasMainPath, ownHost),
        )
        assertEquals(
            ArtifactInterceptPlan.Forbidden,
            planArtifactPrintIntercept("content", "media", -1, "/1", canvasMainPath, ownHost),
        )
    }

    @Test
    fun sanitizePrintJobNameStripsDuplicatePdfExtensionAndHandlesBlankTitles() {
        assertEquals("Quarterly-Report", sanitizePrintJobName("Quarterly/Report.pdf"))
        assertEquals("Quarterly-Report", sanitizePrintJobName("Quarterly/Report"))
        assertEquals("artifact", sanitizePrintJobName("   "))
    }
}
