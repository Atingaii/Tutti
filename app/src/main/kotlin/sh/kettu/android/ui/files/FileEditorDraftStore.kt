package cn.sparkon.tutti.ui.files

import android.content.Context
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.UUID

/**
 * Unsaved file-editor buffer persisted under app-private non-backed-up storage so edits survive
 * Activity recreation (font-scale change) and background process death without placing large file
 * payloads in `rememberSaveable` / Binder `Bundle` state.
 */
@Serializable
internal data class FileEditorDraft(
    val version: Int = FORMAT_VERSION,
    val hostId: String,
    val projectPath: String,
    val filePath: String,
    val text: String,
    val baseVersion: String? = null,
    val selectionStart: Int = 0,
    val selectionEnd: Int = 0,
    val updatedAtMs: Long,
) {
    companion object {
        const val FORMAT_VERSION: Int = 1
    }
}

/** Resolved starting state for [FileEditorScreen] after checking for a persisted draft. */
internal data class FileEditorInitialState(
    val baseText: String,
    val fileVersion: String?,
    val editorText: String,
    val selectionStart: Int,
    val selectionEnd: Int,
    /**
     * True when a persisted draft was restored against a different or unavailable host version so
     * the editor stays marked unsaved until the user saves, reloads, or discards.
     */
    val restoredNeedsResolution: Boolean,
)

/**
 * Combines the freshly loaded host snapshot ([initialText], [initialVersion]) with an optional
 * [restoredDraft] from disk.
 *
 * When a draft is restored, [FileEditorInitialState.fileVersion] intentionally retains
 * [FileEditorDraft.baseVersion] so saving against a file that changed on the computer in the
 * meantime still triggers the existing conflict flow instead of silently overwriting.
 */
internal fun resolveFileEditorInitialState(
    initialText: String,
    initialVersion: String?,
    restoredDraft: FileEditorDraft?,
    hostLoaded: Boolean = true,
): FileEditorInitialState {
    if (restoredDraft == null) {
        return FileEditorInitialState(
            baseText = initialText,
            fileVersion = initialVersion,
            editorText = initialText,
            selectionStart = 0,
            selectionEnd = 0,
            restoredNeedsResolution = false,
        )
    }
    val text = restoredDraft.text
    val selStart = restoredDraft.selectionStart.coerceIn(0, text.length)
    val selEnd = restoredDraft.selectionEnd.coerceIn(0, text.length)
    val versionDrifted = !hostLoaded || restoredDraft.baseVersion != initialVersion
    return FileEditorInitialState(
        baseText = if (hostLoaded) initialText else "",
        fileVersion = restoredDraft.baseVersion,
        editorText = text,
        selectionStart = selStart,
        selectionEnd = selEnd,
        restoredNeedsResolution = versionDrifted,
    )
}

/** Captures the host and global wipe generations at the time an editor session starts. */
internal data class FileEditorDraftSession(
    val draftId: String,
    val hostId: String,
    val hostEpoch: Long = 0L,
    val globalEpoch: Long = 0L,
)

/**
 * Private disk store for unsaved file-editor drafts.
 *
 * Uses `context.noBackupFilesDir` so unsaved file contents stay outside Android Auto Backup and
 * never enter logs or Binder saved state.
 */
internal class FileEditorDraftStore(
    private val dir: File,
    private val maxDraftFileBytes: Long = DEFAULT_MAX_DRAFT_FILE_BYTES,
) {
    private val lock = Any()
    private val closedDraftIds = LinkedHashSet<String>()
    private val hostEpochs = HashMap<String, Long>()
    private var globalEpoch: Long = 0L

    /** Captures the current wipe generations so stale editors cannot write back after removal/wipe. */
    fun beginSession(draftId: String, hostId: String): FileEditorDraftSession = synchronized(lock) {
        FileEditorDraftSession(
            draftId = draftId,
            hostId = hostId,
            hostEpoch = hostEpochs[hostId] ?: 0L,
            globalEpoch = globalEpoch,
        )
    }

    /** Writes [draft] atomically under [session]'s draft ID unless the draft, host, or store was closed/wiped. */
    fun save(session: FileEditorDraftSession, draft: FileEditorDraft): Boolean {
        if (!isValidDraftId(session.draftId) || draft.hostId != session.hostId) return false
        return synchronized(lock) {
            if (session.draftId in closedDraftIds) return@synchronized false
            if ((hostEpochs[session.hostId] ?: 0L) != session.hostEpoch) return@synchronized false
            if (globalEpoch != session.globalEpoch) return@synchronized false
            writeLocked(session.draftId, draft)
        }
    }

    /** Writes [draft] atomically under [draftId] unless [draftId] was closed; never logs draft content or file paths. */
    fun save(draftId: String, draft: FileEditorDraft): Boolean {
        if (!isValidDraftId(draftId)) return false
        return synchronized(lock) {
            if (draftId in closedDraftIds) return@synchronized false
            writeLocked(draftId, draft)
        }
    }

    private fun writeLocked(draftId: String, draft: FileEditorDraft): Boolean =
        runCatching {
            ensurePrivateDir()
            val target = draftFile(draftId)
            val tmp = File(dir, "$draftId.$TMP_SUFFIX")
            val encoded = draftJson.encodeToString(draft)
            val bytes = encoded.toByteArray(Charsets.UTF_8)
            if (bytes.size.toLong() > maxDraftFileBytes) {
                return@runCatching false
            }
            tmp.writeBytes(bytes)
            restrictPrivateFile(tmp)
            try {
                Files.move(
                    tmp.toPath(),
                    target.toPath(),
                    StandardCopyOption.REPLACE_EXISTING,
                    StandardCopyOption.ATOMIC_MOVE,
                )
            } catch (_: Throwable) {
                try {
                    Files.move(tmp.toPath(), target.toPath(), StandardCopyOption.REPLACE_EXISTING)
                } catch (_: Throwable) {
                    if (!tmp.renameTo(target)) {
                        target.delete()
                        if (!tmp.renameTo(target)) {
                            tmp.delete()
                            return@runCatching false
                        }
                    }
                }
            }
            restrictPrivateFile(target)
            true
        }.getOrDefault(false)

    /** Marks [draftId] closed inside [lock] so no concurrent or later [save] can write it back. */
    fun markClosed(draftId: String) {
        if (!isValidDraftId(draftId)) return
        synchronized(lock) {
            rememberClosedLocked(draftId)
        }
    }

    /**
     * Atomically marks [draftId] closed and deletes its persisted draft and temp file so an
     * in-flight background write cannot resurrect the file after the editor closes.
     */
    fun closeAndDelete(draftId: String) {
        if (!isValidDraftId(draftId)) return
        synchronized(lock) {
            rememberClosedLocked(draftId)
            runCatching { draftFile(draftId).delete() }
            runCatching { File(dir, "$draftId.$TMP_SUFFIX").delete() }
        }
    }

    /** Removes all persisted drafts belonging to [hostId] and invalidates pre-removal sessions for it. */
    fun removeHost(hostId: String) {
        synchronized(lock) {
            hostEpochs[hostId] = (hostEpochs[hostId] ?: 0L) + 1L
            if (!dir.isDirectory) return
            val files = dir.listFiles().orEmpty()
            val removedIds = HashSet<String>()
            for (file in files) {
                if (!file.isFile || !file.name.endsWith(DRAFT_EXT)) continue
                val parsed = runCatching {
                    draftJson.decodeFromString<FileEditorDraft>(file.readText(Charsets.UTF_8))
                }.getOrNull()
                if (parsed?.hostId == hostId) {
                    val stem = file.name.removeSuffix(DRAFT_EXT)
                    removedIds.add(stem)
                    if (isValidDraftId(stem)) rememberClosedLocked(stem)
                    runCatching { file.delete() }
                }
            }
            for (file in files) {
                if (!file.isFile || !file.name.endsWith(".$TMP_SUFFIX")) continue
                val stem = file.name.removeSuffix(".$TMP_SUFFIX")
                val matchesHost = stem in removedIds || runCatching {
                    draftJson.decodeFromString<FileEditorDraft>(file.readText(Charsets.UTF_8)).hostId == hostId
                }.getOrDefault(false)
                if (matchesHost) {
                    if (isValidDraftId(stem)) rememberClosedLocked(stem)
                    runCatching { file.delete() }
                }
            }
        }
    }

    /** Removes every persisted draft across all hosts and invalidates prior editor sessions. */
    fun clearAll() {
        synchronized(lock) {
            globalEpoch += 1L
            if (!dir.isDirectory) return
            for (file in dir.listFiles().orEmpty()) {
                if (!file.isFile) continue
                val name = file.name
                val stem = when {
                    name.endsWith(DRAFT_EXT) -> name.removeSuffix(DRAFT_EXT)
                    name.endsWith(".$TMP_SUFFIX") -> name.removeSuffix(".$TMP_SUFFIX")
                    else -> null
                }
                if (stem != null && isValidDraftId(stem)) {
                    rememberClosedLocked(stem)
                }
                runCatching { file.delete() }
            }
        }
    }

    /** Total bytes occupied by persisted editor drafts on disk. */
    fun totalBytes(): Long = synchronized(lock) {
        if (!dir.isDirectory) return@synchronized 0L
        dir.listFiles().orEmpty().filter { it.isFile }.sumOf { it.length() }
    }

    private fun rememberClosedLocked(draftId: String) {
        closedDraftIds.remove(draftId)
        closedDraftIds.add(draftId)
        while (closedDraftIds.size > MAX_CLOSED_DRAFT_IDS) {
            val iter = closedDraftIds.iterator()
            if (iter.hasNext()) {
                iter.next()
                iter.remove()
            } else {
                break
            }
        }
    }

    /**
     * Reads the persisted draft for [draftId] only when it belongs to ([hostId], [projectPath],
     * [filePath]) and is not expired. Corrupt unreadable files are removed quietly.
     */
    fun readMatching(
        draftId: String,
        hostId: String,
        projectPath: String,
        filePath: String,
        nowMs: Long = System.currentTimeMillis(),
        maxAgeMs: Long = DEFAULT_TTL_MS,
    ): FileEditorDraft? {
        if (!isValidDraftId(draftId)) return null
        return synchronized(lock) {
            val file = draftFile(draftId)
            if (!file.isFile) return@synchronized null
            if (file.length() > maxDraftFileBytes) {
                file.delete()
                return@synchronized null
            }
            val parsed = runCatching {
                draftJson.decodeFromString<FileEditorDraft>(file.readText(Charsets.UTF_8))
            }.getOrNull()
            if (parsed == null || parsed.version != FileEditorDraft.FORMAT_VERSION) {
                file.delete()
                return@synchronized null
            }
            if (nowMs - parsed.updatedAtMs > maxAgeMs) {
                file.delete()
                return@synchronized null
            }
            if (parsed.hostId != hostId || parsed.projectPath != projectPath || parsed.filePath != filePath) {
                return@synchronized null
            }
            parsed
        }
    }

    /** True when a valid, non-expired draft exists on disk for the exact editor target. */
    fun hasMatchingDraft(
        draftId: String,
        hostId: String,
        projectPath: String,
        filePath: String,
        nowMs: Long = System.currentTimeMillis(),
        maxAgeMs: Long = DEFAULT_TTL_MS,
    ): Boolean = readMatching(draftId, hostId, projectPath, filePath, nowMs, maxAgeMs) != null

    /** Immediately removes the persisted draft and any leftover temp file for [draftId]. */
    fun delete(draftId: String) {
        if (!isValidDraftId(draftId)) return
        synchronized(lock) {
            runCatching { draftFile(draftId).delete() }
            runCatching { File(dir, "$draftId.$TMP_SUFFIX").delete() }
        }
    }

    /** Removes expired drafts, corrupt entries, stale temp files, and oldest entries past [maxEntries]. */
    fun pruneExpired(
        nowMs: Long = System.currentTimeMillis(),
        maxAgeMs: Long = DEFAULT_TTL_MS,
        maxEntries: Int = DEFAULT_MAX_ENTRIES,
    ) {
        synchronized(lock) {
            if (!dir.isDirectory) return
            val files = dir.listFiles().orEmpty()
            val survivors = ArrayList<Pair<File, Long>>()
            for (file in files) {
                if (!file.isFile) continue
                val name = file.name
                if (name.endsWith(".$TMP_SUFFIX")) {
                    if (nowMs - file.lastModified() > STALE_TMP_MILLIS) {
                        file.delete()
                    }
                    continue
                }
                if (!name.endsWith(DRAFT_EXT)) {
                    file.delete()
                    continue
                }
                if (file.length() > maxDraftFileBytes) {
                    file.delete()
                    continue
                }
                val parsed = runCatching {
                    draftJson.decodeFromString<FileEditorDraft>(file.readText(Charsets.UTF_8))
                }.getOrNull()
                if (parsed == null ||
                    parsed.version != FileEditorDraft.FORMAT_VERSION ||
                    nowMs - parsed.updatedAtMs > maxAgeMs
                ) {
                    file.delete()
                    continue
                }
                survivors.add(file to parsed.updatedAtMs)
            }
            if (survivors.size > maxEntries) {
                survivors.sortBy { it.second }
                val excess = survivors.size - maxEntries
                for (i in 0 until excess) {
                    survivors[i].first.delete()
                }
            }
        }
    }

    private fun draftFile(draftId: String): File = File(dir, "$draftId$DRAFT_EXT")

    private fun ensurePrivateDir() {
        if (!dir.exists()) {
            dir.mkdirs()
        }
        dir.setReadable(false, false)
        dir.setReadable(true, true)
        dir.setWritable(false, false)
        dir.setWritable(true, true)
        dir.setExecutable(false, false)
        dir.setExecutable(true, true)
    }

    private fun restrictPrivateFile(file: File) {
        file.setReadable(false, false)
        file.setReadable(true, true)
        file.setWritable(false, false)
        file.setWritable(true, true)
    }

    companion object {
        private const val DIR_NAME = "file_editor_drafts"
        private const val DRAFT_EXT = ".json"
        private const val TMP_SUFFIX = "tmp"
        private val DRAFT_ID_REGEX = Regex("^[A-Za-z0-9_-]{1,64}$")
        private val draftJson = Json { ignoreUnknownKeys = true; encodeDefaults = true }

        const val DEFAULT_TTL_MS: Long = 7L * 24L * 60L * 60L * 1000L
        const val DEFAULT_MAX_ENTRIES: Int = 64
        const val DEFAULT_MAX_DRAFT_FILE_BYTES: Long = 16L * 1024L * 1024L
        private const val STALE_TMP_MILLIS: Long = 60L * 60L * 1000L
        private const val MAX_CLOSED_DRAFT_IDS: Int = 512

        fun forContext(context: Context): FileEditorDraftStore =
            FileEditorDraftStore(File(context.noBackupFilesDir, DIR_NAME))

        fun newDraftId(): String = UUID.randomUUID().toString()

        fun isValidDraftId(draftId: String): Boolean = DRAFT_ID_REGEX.matches(draftId)
    }
}
