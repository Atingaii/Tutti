package cn.sparkon.tutti.ui.artifacts

import android.content.Context
import android.content.Intent
import androidx.core.content.FileProvider
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import sh.kettu.kit.client.exportArtifact
import sh.kettu.kit.client.printArtifactPdf
import sh.kettu.kit.model.ArtifactKind
import sh.kettu.kit.model.ArtifactSummary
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
}

/** Returns export options matching desktop/iOS per artifact kind. */
internal fun exportFormatsForKind(kind: ArtifactKind): List<ArtifactExportFormat> = when (kind) {
    ArtifactKind.DOCUMENT -> listOf(ArtifactExportFormat.WORD, ArtifactExportFormat.MARKDOWN)
    ArtifactKind.SLIDES -> listOf(ArtifactExportFormat.POWERPOINT)
    ArtifactKind.WEB, ArtifactKind.CANVAS -> listOf(ArtifactExportFormat.PDF)
}

internal fun exportActionLabel(format: ArtifactExportFormat): String = when (format) {
    ArtifactExportFormat.WORD -> KettuStrings.t("Export as Word…")
    ArtifactExportFormat.MARKDOWN -> KettuStrings.t("Export as Markdown…")
    ArtifactExportFormat.POWERPOINT -> KettuStrings.t("Export as PowerPoint…")
    ArtifactExportFormat.PDF -> KettuStrings.t("Export as PDF…")
}

/** Builds a filesystem-safe export filename from an artifact title and target extension. */
internal fun sanitizeExportFileName(title: String, extension: String): String {
    val cleanExt = extension.trim().trimStart('.').ifEmpty { "bin" }
    val stem = title
        .trim()
        .replace(Regex("""[/\\:*?"<>|\u0000-\u001F]"""), "-")
        .replace(Regex("""\s+"""), " ")
        .trim('.', ' ', '-')
        .take(80)
        .ifEmpty { "artifact" }
    return if (stem.endsWith(".$cleanExt", ignoreCase = true)) stem else "$stem.$cleanExt"
}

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

/**
 * Fetches exported bytes from the host, writes them into app cache, and opens the Android share sheet.
 */
internal suspend fun exportAndShareArtifact(
    context: Context,
    host: HostModel,
    artifactId: String,
    title: String,
    version: Int,
    format: ArtifactExportFormat,
): Result<Unit> = runCatching {
    val (fileName, bytes) = withContext(Dispatchers.IO) {
        when (format) {
            ArtifactExportFormat.PDF -> {
                val pdfBytes = host.client.printArtifactPdf(artifactId, version)
                sanitizeExportFileName(title, format.extension) to pdfBytes
            }
            ArtifactExportFormat.WORD,
            ArtifactExportFormat.MARKDOWN,
            ArtifactExportFormat.POWERPOINT,
            -> {
                val exported = host.client.exportArtifact(artifactId, version, format.wireFormat)
                val primary = exported.files.firstOrNull()
                    ?: throw IllegalStateException(KettuStrings.t("Nothing to export"))
                val baseName = primary.path.substringAfterLast('/').substringAfterLast('\\')
                val chosenName = if (baseName.isNotBlank()) {
                    sanitizeExportFileName(baseName.substringBeforeLast('.', baseName), format.extension)
                } else {
                    sanitizeExportFileName(exported.title.ifBlank { title }, format.extension)
                }
                chosenName to primary.data
            }
        }
    }

    val outFile = withContext(Dispatchers.IO) {
        val dir = File(context.cacheDir, "exports").apply { mkdirs() }
        File(dir, fileName).apply { writeBytes(bytes) }
    }

    val uri = FileProvider.getUriForFile(
        context,
        "${context.packageName}.fileprovider",
        outFile,
    )
    val shareIntent = Intent(Intent.ACTION_SEND).apply {
        type = format.mimeType
        putExtra(Intent.EXTRA_STREAM, uri)
        putExtra(Intent.EXTRA_SUBJECT, title)
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
    val chooser = Intent.createChooser(shareIntent, title).apply {
        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }
    context.startActivity(chooser)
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
