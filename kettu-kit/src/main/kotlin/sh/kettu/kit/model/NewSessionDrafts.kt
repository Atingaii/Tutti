package sh.kettu.kit.model

import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit

/** A picture or file added to a session that has not started, with the copy of it kept on this device. */
@Serializable
data class NewSessionDraftFile(
    val attachment: Attachment,
    val path: String,
)

/** Where a new session will start. */
@Serializable
data class NewSessionPlace(
    val hostId: String,
    /** Null when it starts without a project, or when none is chosen yet. */
    val projectPath: String? = null,
    val noProject: Boolean = false,
)

/** What New session holds and has not sent. */
@Serializable
data class NewSessionDraft(
    val id: String,
    /** Null when its computer was not known yet, or was removed from this device. */
    val place: NewSessionPlace? = null,
    val text: String = "",
    val files: List<NewSessionDraftFile> = emptyList(),
    val pluginMentions: List<PluginMentionRef> = emptyList(),
) {
    val isEmpty: Boolean
        get() = text.isEmpty() && files.isEmpty()
}

/**
 * The drafts of sessions that have not started, kept on this device until they are sent or emptied.
 * Each belongs to the computer and project it was written for. Written on a thread of its own a
 * moment after a change.
 */
class NewSessionDraftStore(
    folder: File,
    private val delayMillis: Long = 1_000L,
) {
    @Serializable
    private data class Envelope(val version: Int, val drafts: List<NewSessionDraft>)

    /** Copies of the pictures and files added, one folder each. */
    val filesFolder = File(folder, "files")
    private val saved = File(folder, "drafts.json")
    private val lock = Any()

    /** The draft changed last comes last. An emptied one stays while the app runs, so its page can tell. */
    private val drafts: MutableList<NewSessionDraft> by lazy { readFromDisk() }
    private var changed = false
    private var scheduled = false

    private val executor: ScheduledExecutorService = Executors.newSingleThreadScheduledExecutor { runnable ->
        Thread(runnable, "kettu-new-session-drafts").apply { isDaemon = true }
    }

    /** Reads the drafts ahead of the first page, and removes copies no draft has. */
    fun warmUpAsync(now: Long = System.currentTimeMillis()) {
        executor.execute {
            val used = synchronized(lock) { drafts.flatMap { it.files } }.mapNotNullTo(HashSet()) { File(it.path).parentFile }
            // One just copied may not be in its draft yet.
            filesFolder.listFiles().orEmpty()
                .filter { it !in used && now - it.lastModified() > UNUSED_FILE_MILLIS }
                .forEach { it.deleteRecursively() }
        }
    }

    fun read(id: String): NewSessionDraft? = synchronized(lock) { drafts.firstOrNull { it.id == id } }

    /** Returns all local attachment paths currently referenced by non-empty new-session drafts. */
    fun referencedFilePaths(): Set<String> = synchronized(lock) {
        drafts.asSequence()
            .filterNot { it.isEmpty }
            .flatMap { it.files.asSequence() }
            .map { it.path }
            .filter { it.isNotBlank() }
            .toSet()
    }

    /**
     * The draft changed last that belongs where a page opens: on any computer when [hostId] is null,
     * in any project unless [projectPath] or [noProject] asks for one place.
     */
    fun latest(hostId: String? = null, projectPath: String? = null, noProject: Boolean = false): NewSessionDraft? =
        synchronized(lock) {
            drafts.lastOrNull { draft ->
                val place = draft.place
                when {
                    draft.isEmpty -> false
                    projectPath != null -> place?.projectPath == projectPath && (hostId == null || place.hostId == hostId)
                    noProject -> place?.noProject == true && (hostId == null || place.hostId == hostId)
                    else -> hostId == null || place == null || place.hostId == hostId
                }
            }
        }

    /** Changes a draft, or begins it. */
    fun edit(id: String, change: (NewSessionDraft) -> NewSessionDraft) {
        synchronized(lock) {
            val before = drafts.firstOrNull { it.id == id }
            val after = change(before ?: NewSessionDraft(id))
            if (after == before) return
            drafts.remove(before)
            drafts.add(after)
            schedule()
        }
    }

    /** Keeps what was written for a computer removed from this device, for whichever is picked next. */
    fun removeHost(hostId: String) {
        synchronized(lock) {
            drafts.replaceAll { if (it.place?.hostId == hostId) it.copy(place = null, pluginMentions = emptyList()) else it }
            schedule()
        }
    }

    /** Writes what changed now, without waiting, as the app goes to the background. */
    fun flush() {
        executor.execute { write() }
    }

    /** Writes what changed and waits for it. */
    fun flushNow() {
        executor.submit { write() }.get()
    }

    private fun schedule() {
        changed = true
        if (scheduled) return
        scheduled = true
        executor.schedule({ write() }, delayMillis, TimeUnit.MILLISECONDS)
    }

    private fun readFromDisk(): MutableList<NewSessionDraft> {
        val envelope = runCatching { ModelJson.decodeFromString<Envelope>(saved.readText()) }.getOrNull()
        return envelope?.takeIf { it.version == VERSION }?.drafts.orEmpty().toMutableList()
    }

    private fun write() {
        val kept = synchronized(lock) {
            scheduled = false
            if (!changed) return
            changed = false
            drafts.filterNot { it.isEmpty }
        }
        val written = runCatching {
            saved.parentFile?.mkdirs()
            val tmp = File(saved.parentFile, "${saved.name}.tmp")
            tmp.writeText(ModelJson.encodeToString(Envelope(VERSION, kept)))
            Files.move(tmp.toPath(), saved.toPath(), StandardCopyOption.REPLACE_EXISTING)
        }
        // Tried again with the next change, or as the app goes to the background.
        if (written.isFailure) synchronized(lock) { changed = true }
    }

    private companion object {
        const val VERSION = 1
        const val UNUSED_FILE_MILLIS = 24L * 60 * 60 * 1000
    }
}
