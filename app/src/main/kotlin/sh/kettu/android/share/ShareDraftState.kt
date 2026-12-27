package cn.sparkon.tutti.share

import android.content.Context
import androidx.lifecycle.SavedStateHandle
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.ui.newsession.reconcileNewSessionAgent
import sh.kettu.kit.model.AgentStatus
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.MessageDigest
import java.util.UUID

/** Normalized payload extracted from an incoming Android share [android.content.Intent]. */
internal data class ShareIncomingPayload(
    val action: String,
    val subject: String,
    val text: String,
    val uriStrings: List<String>,
) {
    val linkPreview: SharedLinkPreview?
        get() = extractSharedLinkPreview(text, subject)

    val defaultNote: String
        get() = if (linkPreview != null) "" else combineSharedSubjectAndText(subject, text)

    val sharesFiles: Boolean
        get() = uriStrings.isNotEmpty()

    /**
     * Compact deterministic digest identifying this share payload across process recreation
     * without placing arbitrarily large `EXTRA_TEXT` values into Binder saved state.
     */
    fun signature(): String {
        val digest = MessageDigest.getInstance("SHA-256")
        fun feed(value: String) {
            val bytes = value.toByteArray(Charsets.UTF_8)
            digest.update((bytes.size ushr 24).toByte())
            digest.update((bytes.size ushr 16).toByte())
            digest.update((bytes.size ushr 8).toByte())
            digest.update(bytes.size.toByte())
            digest.update(bytes)
        }
        feed(action)
        feed(subject)
        feed(text)
        feed(uriStrings.size.toString())
        uriStrings.forEach(::feed)
        return digest.digest().joinToString("") { "%02x".format(it) }
    }
}

/** User-editable state on the Share to Kettu screen that must survive recreation and process death. */
internal data class ShareFormState(
    val targetMode: Int = 0, // 0 = recent session, 1 = new session
    val selectedSession: SessionRef? = null,
    val selectedHostId: String? = null,
    val selectedProjectPath: String? = null,
    val projectUserSelected: Boolean = false,
    val selectedAgentId: String? = null,
    val agentUserSelected: Boolean = false,
    val note: String = "",
)

/** Snapshot of currently available share destinations used to validate restored selections. */
internal data class ShareDestinationSnapshot(
    val onlineHostIds: List<String>,
    val connectingHostIds: Set<String> = emptySet(),
    val loadedHostIds: Set<String> = onlineHostIds.toSet(),
    val recentSessions: List<SessionRef>,
    val projectsByHost: Map<String, List<String>> = emptyMap(),
    val agentsByHost: Map<String, List<AgentStatus>> = emptyMap(),
    val defaultAgentByHost: Map<String, String?> = emptyMap(),
    val disabledAgentsByHost: Map<String, Set<String>> = emptyMap(),
)

/** Result of reconciling [ShareFormState] against the current live host and session snapshot. */
internal data class ReconciledShareState(
    val state: ShareFormState,
    val effectiveSession: SessionRef?,
    val effectiveHostId: String?,
)

/**
 * Reconciles user selections against currently available online computers, recent sessions,
 * projects, and agents:
 * - While no hosts have appeared yet (e.g. first frame after process death), or while the saved
 *   computer is still connecting / loading its session list, keeps the restored identifiers intact
 *   while reporting null effective destinations so submission stays disabled until it settles.
 * - Once the saved computer is online and loaded (or known to be offline/gone), preserves valid
 *   restored selections and falls back to defaults for any destination that disappeared.
 */
internal fun reconcileShareFormState(
    state: ShareFormState,
    snapshot: ShareDestinationSnapshot,
): ReconciledShareState {
    val targetMode = if (state.targetMode == 1) 1 else 0

    val savedSession = state.selectedSession
    val savedSessionStillPending = savedSession != null && (
        savedSession.hostId in snapshot.connectingHostIds ||
            (savedSession.hostId in snapshot.onlineHostIds && savedSession.hostId !in snapshot.loadedHostIds)
        )
    val nextSession: SessionRef?
    val effectiveSession: SessionRef?
    if (savedSession != null && savedSession in snapshot.recentSessions) {
        nextSession = savedSession
        effectiveSession = savedSession
    } else if (savedSessionStillPending) {
        nextSession = savedSession
        effectiveSession = null
    } else if (snapshot.recentSessions.isNotEmpty()) {
        nextSession = snapshot.recentSessions.first()
        effectiveSession = nextSession
    } else {
        nextSession = savedSession
        effectiveSession = null
    }

    val savedHostId = state.selectedHostId
    val savedHostStillConnecting = savedHostId != null && savedHostId in snapshot.connectingHostIds
    val nextHostId: String?
    val effectiveHostId: String?
    val hostChanged: Boolean
    if (savedHostId != null && savedHostId in snapshot.onlineHostIds) {
        nextHostId = savedHostId
        effectiveHostId = savedHostId
        hostChanged = false
    } else if (savedHostStillConnecting) {
        nextHostId = savedHostId
        effectiveHostId = null
        hostChanged = false
    } else if (snapshot.onlineHostIds.isNotEmpty()) {
        nextHostId = snapshot.onlineHostIds.first()
        effectiveHostId = nextHostId
        hostChanged = savedHostId != null && savedHostId != nextHostId
    } else {
        nextHostId = savedHostId
        effectiveHostId = null
        hostChanged = false
    }

    var nextProjectPath = if (hostChanged) null else state.selectedProjectPath
    var nextProjectUserSelected = if (hostChanged) false else state.projectUserSelected
    var nextAgentId = if (hostChanged) null else state.selectedAgentId
    var nextAgentUserSelected = if (hostChanged) false else state.agentUserSelected

    if (effectiveHostId != null) {
        val projects = snapshot.projectsByHost[effectiveHostId].orEmpty()
        val hostLoaded = effectiveHostId in snapshot.loadedHostIds
        if (nextProjectPath != null) {
            if (nextProjectPath !in projects) {
                if (projects.isNotEmpty()) {
                    nextProjectPath = projects.first()
                    nextProjectUserSelected = false
                } else if (hostLoaded) {
                    nextProjectPath = null
                    nextProjectUserSelected = false
                }
            }
        } else if (!nextProjectUserSelected && projects.isNotEmpty()) {
            nextProjectPath = projects.first()
        }

        val agents = snapshot.agentsByHost[effectiveHostId].orEmpty()
        if (agents.isNotEmpty() || hostLoaded) {
            val reconciled = reconcileNewSessionAgent(
                currentAgentId = nextAgentId,
                agentNeedsChoice = false,
                agentUserSelected = nextAgentUserSelected,
                usableAgents = agents,
                configuredDefaultAgentId = snapshot.defaultAgentByHost[effectiveHostId],
                disabledAgentIds = snapshot.disabledAgentsByHost[effectiveHostId].orEmpty(),
            )
            nextAgentId = reconciled.agentId
            nextAgentUserSelected = reconciled.agentUserSelected
        }
    }

    return ReconciledShareState(
        state = state.copy(
            targetMode = targetMode,
            selectedSession = nextSession,
            selectedHostId = nextHostId,
            selectedProjectPath = nextProjectPath,
            projectUserSelected = nextProjectUserSelected,
            selectedAgentId = nextAgentId,
            agentUserSelected = nextAgentUserSelected,
        ),
        effectiveSession = effectiveSession,
        effectiveHostId = effectiveHostId,
    )
}

/** Key-value saved-state abstraction allowing pure JVM tests without Android Bundle bindings. */
internal interface ShareSavedStateStore {
    fun getString(key: String): String?
    fun getInt(key: String): Int?
    fun getBoolean(key: String): Boolean?
    fun putString(key: String, value: String?)
    fun putInt(key: String, value: Int)
    fun putBoolean(key: String, value: Boolean)
    fun remove(key: String)
}

/** [ShareSavedStateStore] backed by Jetpack [SavedStateHandle]. */
internal class SavedStateHandleShareStore(
    private val handle: SavedStateHandle,
) : ShareSavedStateStore {
    override fun getString(key: String): String? = handle[key]
    override fun getInt(key: String): Int? = handle[key]
    override fun getBoolean(key: String): Boolean? = handle[key]
    override fun putString(key: String, value: String?) {
        if (value == null) handle.remove<String>(key) else handle[key] = value
    }

    override fun putInt(key: String, value: Int) {
        handle[key] = value
    }

    override fun putBoolean(key: String, value: Boolean) {
        handle[key] = value
    }

    override fun remove(key: String) {
        handle.remove<Any>(key)
    }
}

/**
 * Private disk spill store for long share notes so [SavedStateHandle] / Binder [android.os.Bundle]
 * never exceeds safe IPC limits (`TransactionTooLargeException`).
 */
internal class ShareNoteSpillStore(
    private val dir: File,
    private val maxSpillChars: Int = MAX_PERSISTED_NOTE_CHARS,
) {
    private val lock = Any()

    fun write(draftId: String, text: String): Boolean {
        if (!isValidDraftId(draftId)) return false
        return synchronized(lock) {
            runCatching {
                ensurePrivateDir()
                val clamped = if (text.length > maxSpillChars) text.substring(0, maxSpillChars) else text
                val target = spillFile(draftId)
                val tmp = File(dir, "$draftId.$TMP_SUFFIX")
                tmp.writeText(clamped, Charsets.UTF_8)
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
        }
    }

    fun read(draftId: String): String? {
        if (!isValidDraftId(draftId)) return null
        return synchronized(lock) {
            val file = spillFile(draftId)
            if (!file.isFile) return@synchronized null
            val maxBytes = maxSpillChars.toLong() * 4L
            if (file.length() > maxBytes) {
                runCatching { file.delete() }
                return@synchronized null
            }
            runCatching { file.readText(Charsets.UTF_8) }.getOrNull()
        }
    }

    fun delete(draftId: String) {
        if (!isValidDraftId(draftId)) return
        synchronized(lock) {
            runCatching { spillFile(draftId).delete() }
            runCatching { File(dir, "$draftId.$TMP_SUFFIX").delete() }
        }
    }

    fun pruneStale(nowMs: Long = System.currentTimeMillis(), maxAgeMs: Long = STALE_AFTER_MS) {
        synchronized(lock) {
            if (!dir.isDirectory) return
            dir.listFiles().orEmpty().forEach { file ->
                if (file.isFile && nowMs - file.lastModified() > maxAgeMs) {
                    runCatching { file.delete() }
                }
            }
        }
    }

    private fun spillFile(draftId: String): File = File(dir, "$draftId$NOTE_EXT")

    private fun ensurePrivateDir() {
        if (!dir.exists()) dir.mkdirs()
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
        private const val DIR_NAME = "share-note-spill"
        private const val NOTE_EXT = ".txt"
        private const val TMP_SUFFIX = "tmp"
        private const val STALE_AFTER_MS = 24L * 60L * 60L * 1000L
        private val DRAFT_ID_REGEX = Regex("^[A-Za-z0-9_-]{1,64}$")

        /** Notes at or below this threshold stay inline in SavedStateHandle; longer notes spill to disk. */
        const val MAX_INLINE_NOTE_CHARS: Int = 16 * 1024

        /** Upper bound on spilled note text persisted to private storage. */
        const val MAX_PERSISTED_NOTE_CHARS: Int = 2 * 1024 * 1024

        fun forContext(context: Context): ShareNoteSpillStore =
            ShareNoteSpillStore(File(context.noBackupFilesDir, DIR_NAME))

        fun newDraftId(): String = UUID.randomUUID().toString()

        fun isValidDraftId(draftId: String): Boolean = DRAFT_ID_REGEX.matches(draftId)
    }
}

/** Restored draft identity and form state for a share session. */
internal data class RestoredShareDraft(
    val draftId: String,
    val form: ShareFormState,
    val restoredFromSavedState: Boolean,
)

/**
 * Coordinates saving and restoring [ShareFormState] across configuration changes and process death,
 * spilling oversized notes to [ShareNoteSpillStore] so the Binder Bundle stays small.
 */
internal class ShareDraftPersistence(
    private val store: ShareSavedStateStore,
    private val spillStore: ShareNoteSpillStore,
    private val maxInlineNoteChars: Int = ShareNoteSpillStore.MAX_INLINE_NOTE_CHARS,
) {
    fun restoreOrInitialize(payload: ShareIncomingPayload): RestoredShareDraft {
        val expectedSig = payload.signature()
        val savedSig = store.getString(KEY_PAYLOAD_SIG)
        val savedDraftId = store.getString(KEY_DRAFT_ID)?.takeIf { ShareNoteSpillStore.isValidDraftId(it) }

        if (savedSig == expectedSig && savedDraftId != null) {
            val savedSessionHost = store.getString(KEY_SESSION_HOST)
            val savedSessionId = store.getString(KEY_SESSION_ID)
            val savedSession = if (!savedSessionHost.isNullOrBlank() && !savedSessionId.isNullOrBlank()) {
                SessionRef(savedSessionHost, savedSessionId)
            } else {
                null
            }
            val spillId = store.getString(KEY_NOTE_SPILL_ID)?.takeIf { ShareNoteSpillStore.isValidDraftId(it) }
            val restoredNote = when {
                spillId != null -> spillStore.read(spillId) ?: payload.defaultNote
                store.getBoolean(KEY_HAS_INLINE_NOTE) == true -> store.getString(KEY_NOTE_INLINE).orEmpty()
                else -> payload.defaultNote
            }
            return RestoredShareDraft(
                draftId = savedDraftId,
                form = ShareFormState(
                    targetMode = if (store.getInt(KEY_TARGET_MODE) == 1) 1 else 0,
                    selectedSession = savedSession,
                    selectedHostId = store.getString(KEY_HOST_ID),
                    selectedProjectPath = store.getString(KEY_PROJECT_PATH),
                    projectUserSelected = store.getBoolean(KEY_PROJECT_USER_SELECTED) == true,
                    selectedAgentId = store.getString(KEY_AGENT_ID),
                    agentUserSelected = store.getBoolean(KEY_AGENT_USER_SELECTED) == true,
                    note = restoredNote,
                ),
                restoredFromSavedState = true,
            )
        }

        // Different share payload or fresh start: discard any leftover spill from an older share.
        savedDraftId?.let { spillStore.delete(it) }
        store.getString(KEY_NOTE_SPILL_ID)?.let { spillStore.delete(it) }

        val freshDraftId = ShareNoteSpillStore.newDraftId()
        val freshForm = ShareFormState(note = payload.defaultNote)
        saveMetadataAndInlineState(draftId = freshDraftId, payloadSignature = expectedSig, form = freshForm)
        if (freshForm.note.length > maxInlineNoteChars) {
            spillStore.write(freshDraftId, freshForm.note)
        }
        return RestoredShareDraft(
            draftId = freshDraftId,
            form = freshForm,
            restoredFromSavedState = false,
        )
    }

    /**
     * Persists all lightweight fields and small notes into [store].
     * Returns true when [form.note] exceeds [maxInlineNoteChars] and must be written to [spillStore].
     */
    fun saveMetadataAndInlineState(
        draftId: String,
        payloadSignature: String,
        form: ShareFormState,
    ): Boolean {
        store.putString(KEY_DRAFT_ID, draftId)
        store.putString(KEY_PAYLOAD_SIG, payloadSignature)
        store.putInt(KEY_TARGET_MODE, if (form.targetMode == 1) 1 else 0)
        store.putString(KEY_SESSION_HOST, form.selectedSession?.hostId)
        store.putString(KEY_SESSION_ID, form.selectedSession?.sessionId)
        store.putString(KEY_HOST_ID, form.selectedHostId)
        store.putString(KEY_PROJECT_PATH, form.selectedProjectPath)
        store.putBoolean(KEY_PROJECT_USER_SELECTED, form.projectUserSelected)
        store.putString(KEY_AGENT_ID, form.selectedAgentId)
        store.putBoolean(KEY_AGENT_USER_SELECTED, form.agentUserSelected)

        return if (form.note.length <= maxInlineNoteChars) {
            store.putString(KEY_NOTE_INLINE, form.note)
            store.putBoolean(KEY_HAS_INLINE_NOTE, true)
            store.remove(KEY_NOTE_SPILL_ID)
            false
        } else {
            // Immediately clear inline text so Binder saved state stays tiny even if saved mid-edit.
            store.remove(KEY_NOTE_INLINE)
            store.putBoolean(KEY_HAS_INLINE_NOTE, false)
            store.putString(KEY_NOTE_SPILL_ID, draftId)
            true
        }
    }

    /** Saves both metadata and any oversized note synchronously (suitable for tests and save-state flush). */
    fun saveSync(draftId: String, payloadSignature: String, form: ShareFormState) {
        val needsSpill = saveMetadataAndInlineState(draftId, payloadSignature, form)
        if (needsSpill) {
            spillStore.write(draftId, form.note)
        } else {
            spillStore.delete(draftId)
        }
    }

    fun resetForNewShare(previousDraftId: String?, payload: ShareIncomingPayload): RestoredShareDraft {
        previousDraftId?.let { spillStore.delete(it) }
        store.getString(KEY_NOTE_SPILL_ID)?.let { spillStore.delete(it) }
        val freshDraftId = ShareNoteSpillStore.newDraftId()
        val freshForm = ShareFormState(note = payload.defaultNote)
        saveSync(draftId = freshDraftId, payloadSignature = payload.signature(), form = freshForm)
        return RestoredShareDraft(
            draftId = freshDraftId,
            form = freshForm,
            restoredFromSavedState = false,
        )
    }

    fun clearSpill(draftId: String?) {
        draftId?.let { spillStore.delete(it) }
        store.getString(KEY_NOTE_SPILL_ID)?.let { spillStore.delete(it) }
    }

    companion object {
        internal const val KEY_DRAFT_ID = "share_draft_id"
        internal const val KEY_PAYLOAD_SIG = "share_payload_sig"
        internal const val KEY_TARGET_MODE = "share_target_mode"
        internal const val KEY_SESSION_HOST = "share_session_host"
        internal const val KEY_SESSION_ID = "share_session_id"
        internal const val KEY_HOST_ID = "share_host_id"
        internal const val KEY_PROJECT_PATH = "share_project_path"
        internal const val KEY_PROJECT_USER_SELECTED = "share_project_user_selected"
        internal const val KEY_AGENT_ID = "share_agent_id"
        internal const val KEY_AGENT_USER_SELECTED = "share_agent_user_selected"
        internal const val KEY_NOTE_INLINE = "share_note_inline"
        internal const val KEY_HAS_INLINE_NOTE = "share_has_inline_note"
        internal const val KEY_NOTE_SPILL_ID = "share_note_spill_id"
    }
}
