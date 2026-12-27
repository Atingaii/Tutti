package cn.sparkon.tutti.ui.artifacts

import android.content.Context
import android.content.Intent
import androidx.core.content.FileProvider
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.ui.common.resolveExportFileInDir
import cn.sparkon.tutti.ui.common.sanitizeExportFileName as sanitizeCommonExportFileName
import sh.kettu.kit.client.artifactFile
import sh.kettu.kit.client.exportArtifact
import sh.kettu.kit.client.printArtifactPdf
import sh.kettu.kit.client.readArtifact
import sh.kettu.kit.model.ArtifactContent
import sh.kettu.kit.model.ArtifactExportFiles
import sh.kettu.kit.model.ArtifactKind
import sh.kettu.kit.model.ArtifactPaths
import sh.kettu.kit.model.ArtifactSummary
import sh.kettu.kit.model.ArtifactTypeName
import java.io.File
import java.util.concurrent.ConcurrentHashMap

/** Export format choices supported by desktop and mobile Artifact viewers. */
internal enum class ArtifactExportFormat(
    val wireFormat: String,
    val extension: String,
    val mimeType: String,
) {
    PDF("pdf", "pdf", "application/pdf"),
    WORD("docx", "docx", "application/vnd.openxmlformats-officedocument.wordprocessingml.document"),
    MARKDOWN("md", "md", "text/markdown"),
    POWERPOINT("pptx", "pptx", "application/vnd.openxmlformats-officedocument.presentationml.presentation"),
    EXCEL("xlsx", "xlsx", "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"),
    CSV("csv", "csv", "text/csv"),
}

/** Returns export options matching desktop/iOS per artifact kind. */
internal fun exportFormatsForKind(kind: ArtifactKind): List<ArtifactExportFormat> = when (kind) {
    ArtifactKind.DOCUMENT -> listOf(ArtifactExportFormat.WORD, ArtifactExportFormat.MARKDOWN)
    ArtifactKind.SLIDES -> listOf(ArtifactExportFormat.POWERPOINT)
    ArtifactKind.SHEET -> listOf(ArtifactExportFormat.EXCEL, ArtifactExportFormat.CSV, ArtifactExportFormat.PDF)
    ArtifactKind.WEB, ArtifactKind.CANVAS -> listOf(ArtifactExportFormat.PDF)
    ArtifactKind.DIAGRAM, ArtifactKind.UNKNOWN -> emptyList()
}

internal fun exportActionLabel(format: ArtifactExportFormat): String = when (format) {
    ArtifactExportFormat.WORD -> KettuStrings.t("Export as Word…")
    ArtifactExportFormat.MARKDOWN -> KettuStrings.t("Export as Markdown…")
    ArtifactExportFormat.POWERPOINT -> KettuStrings.t("Export as PowerPoint…")
    ArtifactExportFormat.EXCEL -> KettuStrings.t("Export as Excel…")
    ArtifactExportFormat.CSV -> KettuStrings.t("Export as CSV…")
    ArtifactExportFormat.PDF -> KettuStrings.t("Export as PDF…")
}

/** Builds a filesystem-safe export filename from an artifact title and target extension. */
internal fun sanitizeExportFileName(title: String, extension: String): String =
    sanitizeCommonExportFileName(rawName = title, extension = extension, defaultStem = "artifact")

/**
 * Tracks when artifacts were last opened on this device so "Recently opened" sort matches iOS.
 */
internal object ArtifactOpenHistory {
    private const val PREFS_NAME = "kettu_artifact_opens"
    private val cache = ConcurrentHashMap<String, Long>()
    @Volatile
    private var loadedFromDisk = false

    private fun key(hostId: String, artifactId: String): String = "$hostId/$artifactId"

    private fun ensureLoaded(context: Context) {
        if (loadedFromDisk) return
        synchronized(this) {
            if (loadedFromDisk) return
            val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            prefs.all.forEach { (k, v) ->
                val ts = (v as? Number)?.toLong()
                if (ts != null && ts > 0L) cache[k] = ts
            }
            loadedFromDisk = true
        }
    }

    fun recordOpened(context: Context, hostId: String, artifactId: String, nowMs: Long = System.currentTimeMillis()) {
        ensureLoaded(context)
        val k = key(hostId, artifactId)
        cache[k] = nowMs
        context.applicationContext
            .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putLong(k, nowMs)
            .apply()
    }

    fun openedAt(context: Context, hostId: String, artifactId: String): Long? {
        ensureLoaded(context)
        return cache[key(hostId, artifactId)]
    }

    fun snapshot(context: Context): Map<String, Long> {
        ensureLoaded(context)
        return HashMap(cache)
    }
}

/** Execution route for exporting an artifact version in a requested format. */
internal enum class ArtifactExportRoute {
    /** Render WEB or CANVAS locally on Android in a sandboxed WebView and print via PrintManager. */
    LOCAL_WEBVIEW_PDF,
    /** Ask the desktop host's typed-only `artifacts.printPdf` RPC (document / slides / sheet). */
    HOST_TYPED_PRINT_PDF,
    /** Ask the host's typed `artifacts.export` RPC (docx / md / pptx / xlsx / csv). */
    HOST_TYPED_EXPORT,
}

/**
 * Resolves the export route for `(kind, format)`.
 * `WEB` and `CANVAS` PDF exports MUST stay local and never call the typed-only `artifacts.printPdf`.
 */
internal fun resolveArtifactExportRoute(
    kind: ArtifactKind,
    format: ArtifactExportFormat,
): ArtifactExportRoute? = when (format) {
    ArtifactExportFormat.PDF -> when (kind) {
        ArtifactKind.WEB, ArtifactKind.CANVAS -> ArtifactExportRoute.LOCAL_WEBVIEW_PDF
        ArtifactKind.DOCUMENT, ArtifactKind.SLIDES, ArtifactKind.SHEET -> ArtifactExportRoute.HOST_TYPED_PRINT_PDF
        ArtifactKind.DIAGRAM, ArtifactKind.UNKNOWN -> null
    }
    ArtifactExportFormat.WORD,
    ArtifactExportFormat.MARKDOWN,
    -> if (kind == ArtifactKind.DOCUMENT) ArtifactExportRoute.HOST_TYPED_EXPORT else null
    ArtifactExportFormat.POWERPOINT -> if (kind == ArtifactKind.SLIDES) ArtifactExportRoute.HOST_TYPED_EXPORT else null
    ArtifactExportFormat.EXCEL,
    ArtifactExportFormat.CSV,
    -> if (kind == ArtifactKind.SHEET) ArtifactExportRoute.HOST_TYPED_EXPORT else null
}

/** Derives the authoritative [ArtifactKind] of a loaded version from its wire [ArtifactContent]. */
internal fun resolveArtifactKindFromContent(
    content: ArtifactContent,
    fallback: ArtifactKind,
): ArtifactKind {
    if (content.isUnknown) return ArtifactKind.UNKNOWN
    val typed = content.type?.let { ArtifactTypeName.fromRaw(it.name) }
    if (typed != null) return typed.kind
    return when {
        content.isCanvasDocument -> ArtifactKind.CANVAS
        fallback == ArtifactKind.CANVAS -> ArtifactKind.CANVAS
        else -> ArtifactKind.WEB
    }
}

/** Dependency seam separating export dispatch logic from Android UI and host transport. */
internal interface ArtifactExportBackend {
    suspend fun readArtifact(artifactId: String, version: Int): ArtifactContent
    suspend fun fetchArtifactFile(artifactId: String, version: Int, path: String): ByteArray
    suspend fun printTypedPdf(artifactId: String, version: Int): ByteArray
    suspend fun exportTypedFile(artifactId: String, version: Int, wireFormat: String): ArtifactExportFiles
    suspend fun printLocalWebViewPdf(document: LocalPdfPrintDocument)
    suspend fun shareExportedBytes(fileName: String, bytes: ByteArray, title: String, mimeType: String)
}

/**
 * Dispatches artifact export along the matching path:
 * - `WEB` / `CANVAS` + `PDF` -> local sandboxed WebView + PrintManager (never `artifacts.printPdf`).
 * - Typed (`DOCUMENT` / `SLIDES` / `SHEET`) + `PDF` -> host `artifacts.printPdf` -> share sheet.
 * - Typed non-PDF formats -> host `artifacts.export` -> share sheet.
 */
internal suspend fun executeArtifactExport(
    backend: ArtifactExportBackend,
    artifactId: String,
    title: String,
    version: Int,
    kind: ArtifactKind,
    format: ArtifactExportFormat,
    hostId: String = "",
    entryPath: String = ArtifactPaths.ENTRY,
    runtimeScript: String = "",
    fileCache: CoalescingArtifactFileCache? = null,
    nothingToExportMessage: String = "Nothing to export",
    unsupportedExportMessage: String = "Export failed",
) {
    val route = resolveArtifactExportRoute(kind, format)
        ?: throw IllegalArgumentException(unsupportedExportMessage)
    when (route) {
        ArtifactExportRoute.LOCAL_WEBVIEW_PDF -> {
            val content = backend.readArtifact(artifactId, version)
            val effectiveKind = resolveArtifactKindFromContent(content, fallback = kind)
            val effectiveRoute = resolveArtifactExportRoute(effectiveKind, format)
            when (effectiveRoute) {
                ArtifactExportRoute.LOCAL_WEBVIEW_PDF -> {
                    val cache = fileCache ?: CoalescingArtifactFileCache { ver, path ->
                        backend.fetchArtifactFile(artifactId, ver, path)
                    }
                    val printDocument = buildLocalPdfPrintDocument(
                        content = content,
                        title = title,
                        hostId = hostId,
                        artifactId = artifactId,
                        entryPath = entryPath,
                        runtimeScript = runtimeScript,
                        fileCache = cache,
                        nothingToExportMessage = nothingToExportMessage,
                    )
                    backend.printLocalWebViewPdf(printDocument)
                }
                ArtifactExportRoute.HOST_TYPED_PRINT_PDF -> {
                    val effectiveTitle = title.ifBlank { content.title }
                    val pdfBytes = backend.printTypedPdf(artifactId, content.version)
                    backend.shareExportedBytes(
                        fileName = sanitizeExportFileName(effectiveTitle, format.extension),
                        bytes = pdfBytes,
                        title = effectiveTitle,
                        mimeType = format.mimeType,
                    )
                }
                else -> throw IllegalArgumentException(unsupportedExportMessage)
            }
        }
        ArtifactExportRoute.HOST_TYPED_PRINT_PDF -> {
            val pdfBytes = backend.printTypedPdf(artifactId, version)
            backend.shareExportedBytes(
                fileName = sanitizeExportFileName(title, format.extension),
                bytes = pdfBytes,
                title = title,
                mimeType = format.mimeType,
            )
        }
        ArtifactExportRoute.HOST_TYPED_EXPORT -> {
            val exported = backend.exportTypedFile(artifactId, version, format.wireFormat)
            val primary = exported.files.firstOrNull {
                it.path.endsWith(".${format.extension}", ignoreCase = true)
            } ?: exported.files.firstOrNull()
                ?: throw IllegalStateException(nothingToExportMessage)
            val baseName = primary.path.substringAfterLast('/').substringAfterLast('\\')
            val chosenName = if (baseName.isNotBlank()) {
                sanitizeExportFileName(baseName.substringBeforeLast('.', baseName), format.extension)
            } else {
                sanitizeExportFileName(exported.title.ifBlank { title }, format.extension)
            }
            backend.shareExportedBytes(
                fileName = chosenName,
                bytes = primary.data,
                title = title,
                mimeType = format.mimeType,
            )
        }
    }
}

/**
 * Exports an artifact version and either prints it locally via WebView + PrintManager (`WEB` /
 * `CANVAS` PDF) or fetches the converted/printed bytes from the host and opens the Android share
 * sheet (typed artifacts).
 */
internal suspend fun exportAndShareArtifact(
    context: Context,
    host: HostModel,
    artifactId: String,
    title: String,
    version: Int,
    kind: ArtifactKind,
    format: ArtifactExportFormat,
    entryPath: String = ArtifactPaths.ENTRY,
    runtimeScript: String = "",
    fileCache: CoalescingArtifactFileCache? = null,
): Result<Unit> = runCatching {
    val resolvedRuntimeScript = if (runtimeScript.isNotEmpty()) {
        runtimeScript
    } else if (resolveArtifactExportRoute(kind, format) == ArtifactExportRoute.LOCAL_WEBVIEW_PDF) {
        withContext(Dispatchers.IO) {
            runCatching {
                context.assets.open("page-runtime.js").bufferedReader(Charsets.UTF_8).use { it.readText() }
            }.getOrNull().orEmpty()
        }
    } else {
        ""
    }

    val backend = object : ArtifactExportBackend {
        override suspend fun readArtifact(artifactId: String, version: Int): ArtifactContent =
            withContext(Dispatchers.IO) { host.client.readArtifact(artifactId, version = version) }

        override suspend fun fetchArtifactFile(artifactId: String, version: Int, path: String): ByteArray =
            withContext(Dispatchers.IO) { host.client.artifactFile(artifactId, version, path) }

        override suspend fun printTypedPdf(artifactId: String, version: Int): ByteArray =
            withContext(Dispatchers.IO) { host.client.printArtifactPdf(artifactId, version) }

        override suspend fun exportTypedFile(artifactId: String, version: Int, wireFormat: String): ArtifactExportFiles =
            withContext(Dispatchers.IO) { host.client.exportArtifact(artifactId, version, wireFormat) }

        override suspend fun printLocalWebViewPdf(document: LocalPdfPrintDocument) {
            printLocalArtifactWebViewPdf(context, document)
        }

        override suspend fun shareExportedBytes(fileName: String, bytes: ByteArray, title: String, mimeType: String) {
            val outFile = withContext(Dispatchers.IO) {
                val dir = File(context.cacheDir, "exports")
                val ext = fileName.substringAfterLast('.', "").ifBlank { "bin" }
                val safeName = sanitizeCommonExportFileName(
                    rawName = fileName,
                    extension = ext,
                    defaultStem = "artifact",
                    lastSegmentOnly = true,
                )
                resolveExportFileInDir(dir, safeName).apply { writeBytes(bytes) }
            }
            val uri = FileProvider.getUriForFile(
                context,
                "${context.packageName}.fileprovider",
                outFile,
            )
            val shareIntent = Intent(Intent.ACTION_SEND).apply {
                type = mimeType
                putExtra(Intent.EXTRA_STREAM, uri)
                putExtra(Intent.EXTRA_SUBJECT, title)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            val chooser = Intent.createChooser(shareIntent, title).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            withContext(Dispatchers.Main) {
                context.startActivity(chooser)
            }
        }
    }

    executeArtifactExport(
        backend = backend,
        artifactId = artifactId,
        title = title,
        version = version,
        kind = kind,
        format = format,
        hostId = host.id,
        entryPath = entryPath,
        runtimeScript = resolvedRuntimeScript,
        fileCache = fileCache,
        nothingToExportMessage = KettuStrings.t("Nothing to export"),
        unsupportedExportMessage = KettuStrings.t("Export failed"),
    )
}.onFailure { err ->
    if (err is kotlinx.coroutines.CancellationException) throw err
}

/** Resolves the sort order for artifacts matching iOS `ArtifactSort`. */
internal enum class ArtifactSortKey {
    RECENTLY_OPENED,
    RECENTLY_UPDATED,
    NAME,
}

internal fun sortArtifactsList(
    items: List<Pair<String, ArtifactSummary>>,
    sortKey: ArtifactSortKey,
    openedTimestamps: Map<String, Long>,
): List<Pair<String, ArtifactSummary>> = when (sortKey) {
    ArtifactSortKey.RECENTLY_OPENED -> items.sortedWith(
        compareByDescending<Pair<String, ArtifactSummary>> { (hostId, art) ->
            openedTimestamps["$hostId/${art.id}"]?.toDouble() ?: art.updatedAt
        }.thenByDescending { (_, art) -> art.updatedAt },
    )
    ArtifactSortKey.RECENTLY_UPDATED -> items.sortedByDescending { (_, art) ->
        art.deletedAt ?: art.updatedAt
    }
    ArtifactSortKey.NAME -> items.sortedBy { (_, art) ->
        art.title.lowercase()
    }
}
