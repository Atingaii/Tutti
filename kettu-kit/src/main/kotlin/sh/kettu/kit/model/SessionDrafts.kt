package sh.kettu.kit.model

import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import sh.kettu.kit.client.PendingSend
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit

/** A passage of a reply the user commented on; it goes quoted above the next message. */
@Serializable
data class ReplyAnnotation(
    val id: String = UUID.randomUUID().toString(),
    val quote: String,
    val note: String,
)

/** A paste too long for the box, held as a block of its own and sent after the text. */
@Serializable
data class PastedText(
    val id: String = UUID.randomUUID().toString(),
    val text: String,
)

/**
 * A message the user sent that has not reached its session: held while the computer is away, or
 * not taken, with why.
 */
@Serializable
data class UnsentMessage(
    val id: String = UUID.randomUUID().toString(),
    /** The text as it goes: comments, what was typed and long pastes. */
    val text: String,
    val content: List<UserContent>,
    /** Unix milliseconds. */
    val createdAt: Long,
    /** The agent the message hands the session to, when it was sent with a switch. */
    val switchAgentId: String? = null,
    /** Target agent config options (model, effort, speed, mode) staged for the handoff. */
    val switchOptions: Map<String, ConfigValue> = emptyMap(),
    /** Target custom model provider staged for `sessions.switchAgent`, if any. */
    val switchProvider: SessionProviderView? = null,
    /** True when explicitly handing off back to the agent's official account (`provider: null`). */
    val switchProviderOfficial: Boolean = false,
    val summarize: Boolean = true,
    /** Target Bot ID when this message originated from a leading `@<handle>` handoff (`bots.handoff`). */
    val handoffBotId: String? = null,
    /** Formatted prompt payload sent to `bots.handoff` (leading `@<handle>` stripped, files appended). */
    val handoffText: String? = null,
    /** Optional session title context forwarded to `bots.handoff`. */
    val handoffContextSummary: String? = null,
    /** Why it was not sent; null while it waits for the computer to be back. */
    val failure: String? = null,
    /** Its send, which the next try carries on unless the computer refused it. */
    val send: PendingSend? = null,
) {
    fun resolveSwitchProviderArg(): SessionProviderArg? = when {
        switchProvider != null -> SessionProviderArg.Provider(switchProvider)
        switchProviderOfficial -> SessionProviderArg.Official
        else -> null
    }
}

/** A browser tab reference persisted inside a saved session draft. */
@Serializable
data class DraftPageRef(
    val tabId: String,
    val name: String,
) {
    fun toContentRef(): ContentRef.Page = ContentRef.Page(tabId = tabId, name = name)

    companion object {
        fun fromContentRef(ref: ContentRef.Page): DraftPageRef = DraftPageRef(tabId = ref.tabId, name = ref.name)
    }
}

/** How a message that a Bot chat did not take would have started the chat. */
@Serializable
data class BotUnsentStart(
    /** Null when it was sent to the Bot's main chat. */
    val chatId: String? = null,
    val start: BotChatStart? = null,
    /** Options set once the chat has its session. */
    val options: Map<String, ConfigValue> = emptyMap(),
)

/** What was picked for a Bot chat that has not started. */
@Serializable
data class BotStartDraft(
    val agentId: String? = null,
    val options: Map<String, ConfigValue> = emptyMap(),
    val provider: SessionProviderView? = null,
    /** True when the agent's official account was picked. */
    val providerOfficial: Boolean = false,
    /** By the id of the message in [SessionDraft.unsent]. */
    val unsent: Map<String, BotUnsentStart> = emptyMap(),
)

/** What a session's composer holds and has not sent, kept on the device across restarts. */
@Serializable
data class SessionDraft(
    val text: String = "",
    val pasted: List<PastedText> = emptyList(),
    val annotations: List<ReplyAnnotation> = emptyList(),
    /** The host's records of the pictures and files added, which it keeps until sent or removed. */
    val attachments: List<Attachment> = emptyList(),
    /** Files an `@` mention or a share named, by path. */
    val files: List<String> = emptyList(),
    /** Structured plugin `@` mention references staged in the composer. */
    val pluginMentions: List<PluginMentionRef> = emptyList(),
    /** Open browser tab references staged via `@page:` mentions or the surfaces panel. */
    val pages: List<DraftPageRef> = emptyList(),
    val unsent: List<UnsentMessage> = emptyList(),
    /** The agent the next message hands the session to, as staged in the composer. */
    val switchAgentId: String? = null,
    /** Target agent config options (model, effort, speed, mode) staged for the pending switch. */
    val switchOptions: Map<String, ConfigValue> = emptyMap(),
    /** Target custom model provider staged for `sessions.switchAgent`, if any. */
    val switchProvider: SessionProviderView? = null,
    /** True when the pending switch explicitly targets the agent's official account (`provider: null`). */
    val switchProviderOfficial: Boolean = false,
    val summarize: Boolean = true,
    /** Only for a Bot chat that has not started. */
    val botStart: BotStartDraft? = null,
    /** The draft's send that got no answer; it goes with the draft. */
    val pending: PendingSend? = null,
) {
    val isEmpty: Boolean
        get() = text.isEmpty() && pasted.isEmpty() && annotations.isEmpty() &&
            attachments.isEmpty() && files.isEmpty() && pluginMentions.isEmpty() &&
            pages.isEmpty() && unsent.isEmpty() && switchAgentId.isNullOrBlank() && botStart == null

    fun resolveSwitchProviderArg(): SessionProviderArg? = when {
        switchProvider != null -> SessionProviderArg.Provider(switchProvider)
        switchProviderOfficial -> SessionProviderArg.Official
        else -> null
    }
}

/**
 * Every session's draft on this device, one file each: written on a thread of its own a moment
 * after it changes, and removed once the draft is empty.
 */
class DraftStore(
    val folder: File,
    private val delayMillis: Long = 1_000L,
) {
    @Serializable
    private data class Envelope(
        val version: Int,
        val draft: SessionDraft,
    )

    private val lock = Any()
    /** 尚未落盘的待写入草稿；空草稿表示删除对应文件。 */
    private val pending = linkedMapOf<File, SessionDraft>()
    /** 内存草稿缓存，避免在主线程打开会话时反复执行同步磁盘读写与 JSON 解码。 */
    private val cache = hashMapOf<File, SessionDraft?>()
    /** 是否已在后台完成目录预热扫描；预热后缓存未命中即可直接判定无草稿。 */
    private var warmedUp = false
    /** 防止重复提交后台预热任务。 */
    private var warmUpSubmitted = false
    /** 主机目录删除版本号，用于屏蔽预热扫描期间并发删除产生的过期条目。 */
    private val removedFolderVersions = hashMapOf<File, Long>()
    private var scheduled = false

    private val executor: ScheduledExecutorService = Executors.newSingleThreadScheduledExecutor { runnable ->
        Thread(runnable, "kettu-drafts").apply { isDaemon = true }
    }

    /**
     * 在后台单线程预热已落盘的会话草稿到内存缓存。
     * 完成后，主线程打开会话调用 [read] 将直接命中内存而不再阻塞磁盘 I/O。
     */
    fun warmUpAsync(): Future<*> {
        synchronized(lock) {
            if (warmUpSubmitted) {
                return executor.submit { }
            }
            warmUpSubmitted = true
        }
        return executor.submit {
            val versionsBefore = synchronized(lock) { HashMap(removedFolderVersions) }
            val loaded = hashMapOf<File, SessionDraft?>()
            if (folder.isDirectory) {
                val hostDirs = folder.listFiles().orEmpty()
                for (hostDir in hostDirs) {
                    if (!hostDir.isDirectory) continue
                    val files = hostDir.listFiles().orEmpty()
                    for (file in files) {
                        if (!file.isFile || file.extension != "json") continue
                        loaded[file] = readFromDisk(file)
                    }
                }
            }
            synchronized(lock) {
                for ((file, draft) in loaded) {
                    val parent = file.parentFile
                    if (parent != null && removedFolderVersions[parent] != versionsBefore[parent]) {
                        continue
                    }
                    if (!pending.containsKey(file) && !cache.containsKey(file)) {
                        cache[file] = draft
                    }
                }
                warmedUp = true
            }
        }
    }

    fun read(hostId: String, sessionId: String): SessionDraft? {
        val file = draftFile(hostId, sessionId)
        synchronized(lock) {
            if (pending.containsKey(file)) return pending[file]?.takeUnless { it.isEmpty }
            if (cache.containsKey(file)) return cache[file]
            if (warmedUp) return null
        }
        val decoded = readFromDisk(file)
        synchronized(lock) {
            if (pending.containsKey(file)) return pending[file]?.takeUnless { it.isEmpty }
            cache[file] = decoded
            return decoded
        }
    }

    /** Returns all file paths currently referenced by non-empty pending or persisted session drafts. */
    fun referencedFilePaths(): Set<String> {
        val result = LinkedHashSet<String>()
        val seenFiles = HashSet<File>()
        val needDiskScan = synchronized(lock) {
            for ((file, draft) in pending) {
                seenFiles.add(file)
                if (!draft.isEmpty) {
                    draft.files.forEach { if (it.isNotBlank()) result.add(it) }
                }
            }
            for ((file, draft) in cache) {
                if (seenFiles.add(file) && draft != null && !draft.isEmpty) {
                    draft.files.forEach { if (it.isNotBlank()) result.add(it) }
                }
            }
            !warmedUp
        }
        if (needDiskScan && folder.isDirectory) {
            for (hostDir in folder.listFiles().orEmpty()) {
                if (!hostDir.isDirectory) continue
                for (file in hostDir.listFiles().orEmpty()) {
                    if (!file.isFile || file.extension != "json" || file in seenFiles) continue
                    val draft = readFromDisk(file) ?: continue
                    if (!draft.isEmpty) {
                        draft.files.forEach { if (it.isNotBlank()) result.add(it) }
                    }
                }
            }
        }
        return result
    }

    fun save(hostId: String, sessionId: String, draft: SessionDraft) {
        val file = draftFile(hostId, sessionId)
        val normalized = draft.takeUnless { it.isEmpty }
        val schedule = synchronized(lock) {
            pending[file] = draft
            cache[file] = normalized
            if (scheduled) {
                false
            } else {
                scheduled = true
                true
            }
        }
        if (schedule) {
            executor.schedule({ writePending() }, delayMillis, TimeUnit.MILLISECONDS)
        }
    }

    /** Writes what is pending now, without waiting, as the app goes to the background. */
    fun flush() {
        executor.execute { writePending() }
    }

    /** Writes what is pending and waits for it. */
    fun flushNow() {
        executor.submit { writePending() }.get()
    }

    /** Removes every draft of a host, as when the host is removed from this device. */
    fun remove(hostId: String) {
        val target = hostFolder(hostId)
        synchronized(lock) {
            removedFolderVersions[target] = (removedFolderVersions[target] ?: 0L) + 1L
            pending.keys.removeAll { it.parentFile == target }
            cache.keys.removeAll { it.parentFile == target }
        }
        executor.submit {
            if (target.exists()) target.deleteRecursively()
            synchronized(lock) {
                cache.keys.removeAll { it.parentFile == target && !pending.containsKey(it) }
            }
        }.get()
    }

    private fun readFromDisk(file: File): SessionDraft? {
        if (!file.isFile) return null
        val saved = runCatching {
            ModelJson.decodeFromString<Envelope>(file.readText(Charsets.UTF_8))
        }.getOrNull() ?: return null
        if (saved.version != VERSION) return null
        return saved.draft.takeUnless { it.isEmpty }
    }

    private fun writePending() {
        val work = synchronized(lock) {
            scheduled = false
            val snapshot = pending.entries.map { it.key to it.value }
            pending.clear()
            snapshot
        }
        for ((file, draft) in work) {
            val written = runCatching { write(file, draft) }.isSuccess
            if (!written) {
                synchronized(lock) { pending.putIfAbsent(file, draft) }
            }
        }
    }

    private fun write(file: File, draft: SessionDraft) {
        if (draft.isEmpty) {
            if (file.exists() && !file.delete()) throw java.io.IOException("Could not remove ${file.name}")
            return
        }
        val parent = file.parentFile
        if (parent != null && !parent.exists()) parent.mkdirs()
        val tmp = File(parent, "${file.name}.tmp")
        tmp.writeText(ModelJson.encodeToString(Envelope(version = VERSION, draft = draft)), Charsets.UTF_8)
        runCatching {
            Files.move(tmp.toPath(), file.toPath(), StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
        }.recoverCatching {
            Files.move(tmp.toPath(), file.toPath(), StandardCopyOption.REPLACE_EXISTING)
        }.getOrThrow()
    }

    private fun hostFolder(hostId: String): File = File(folder, DeviceCache.hashId(hostId))

    private fun draftFile(hostId: String, sessionId: String): File =
        File(hostFolder(hostId), "${DeviceCache.hashId(sessionId)}.json")

    companion object {
        const val VERSION = 1
    }
}
