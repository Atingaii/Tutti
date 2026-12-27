package cn.sparkon.tutti.ui.newsession

import android.content.Context
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SharedFile
import cn.sparkon.tutti.share.discard
import cn.sparkon.tutti.share.read
import cn.sparkon.tutti.ui.composer.EMBED_TEXT_MAX_BYTES
import cn.sparkon.tutti.ui.composer.MAX_ATTACHMENTS_PER_MESSAGE
import cn.sparkon.tutti.ui.composer.isTextAttachmentMimeType
import cn.sparkon.tutti.ui.composer.planAttachmentBatch
import cn.sparkon.tutti.ui.session.createImageThumbnailDataUrl
import sh.kettu.kit.model.Attachment
import java.io.File
import java.util.Locale
import java.util.UUID

/** One staged attachment waiting to be uploaded with the opening message of a new session. */
internal data class NewSessionPendingAttachment(
    val id: String,
    val preview: Attachment,
    val source: LocalFile,
) {
    /** The copy kept on this device until the attachment is sent or removed. */
    data class LocalFile(
        val path: String,
        val mimeType: String,
        val name: String,
    )
}

/** Observable attachment staging state for the New Session composer. */
internal data class NewSessionAttachmentsState(
    val items: List<NewSessionPendingAttachment> = emptyList(),
    val processing: Int = 0,
    val errors: List<String> = emptyList(),
) {
    val previewAttachments: List<Attachment>
        get() = items.map { it.preview }

    val isEmpty: Boolean
        get() = items.isEmpty()

    val isNotEmpty: Boolean
        get() = items.isNotEmpty()

    val isBusy: Boolean
        get() = processing > 0
}

/** Storage boundary for reading, keeping, thumbnailing, and discarding New Session attachments. */
internal interface NewSessionAttachmentStorage {
    fun readShared(file: SharedFile): Pair<ByteArray, String>
    fun discardShared(file: SharedFile)
    fun saveTemp(bytes: ByteArray, mimeType: String, name: String): NewSessionPendingAttachment.LocalFile
    fun readTemp(source: NewSessionPendingAttachment.LocalFile): ByteArray
    fun discardTemp(source: NewSessionPendingAttachment.LocalFile)
    fun createThumbnail(bytes: ByteArray, mimeType: String): String?
}

/** Keeps the copies in [root], one folder each so two files of one name keep it. */
internal class AndroidNewSessionAttachmentStorage(
    private val appContext: Context,
    private val root: File,
) : NewSessionAttachmentStorage {

    override fun readShared(file: SharedFile): Pair<ByteArray, String> = file.read(appContext)

    override fun discardShared(file: SharedFile) = file.discard(appContext)

    override fun saveTemp(
        bytes: ByteArray,
        mimeType: String,
        name: String,
    ): NewSessionPendingAttachment.LocalFile {
        val safeName = sanitizeStagedFileName(name)
        val folder = File(root, UUID.randomUUID().toString())
        folder.mkdirs()
        val copy = File(folder, safeName)
        copy.writeBytes(bytes)
        return NewSessionPendingAttachment.LocalFile(
            path = copy.path,
            mimeType = mimeType,
            name = safeName,
        )
    }

    override fun readTemp(source: NewSessionPendingAttachment.LocalFile): ByteArray {
        val file = File(source.path)
        val rootPrefix = root.canonicalPath + File.separator
        require(file.canonicalPath.startsWith(rootPrefix)) { "Not a managed attachment temp file" }
        return file.readBytes()
    }

    override fun discardTemp(source: NewSessionPendingAttachment.LocalFile) {
        val folder = File(source.path).parentFile ?: return
        val rootPrefix = root.canonicalPath + File.separator
        if (folder.canonicalPath.startsWith(rootPrefix)) {
            folder.deleteRecursively()
        }
    }

    override fun createThumbnail(bytes: ByteArray, mimeType: String): String? =
        createImageThumbnailDataUrl(bytes, mimeType)
}

/**
 * Stages images, camera photos, local documents, and incoming Android share files for New Session.
 *
 * Files are validated, thumbnailed, and copied into the draft's own storage on pick, so they last
 * until sent or removed, switching target computers never leaves orphaned remote uploads, and raw
 * bytes are not retained in memory. It outlives the page: a pick still being read when the page is
 * closed is added to the draft.
 * On submit, each staged item is streamed one at a time to the selected host and rolled back on
 * failure so the user can retry or switch hosts without losing attachments.
 */
internal class NewSessionAttachmentsController(
    private val scope: CoroutineScope,
    private val storage: NewSessionAttachmentStorage,
    private val ioDispatcher: CoroutineDispatcher = Dispatchers.IO,
    private val maxCount: Int = MAX_ATTACHMENTS_PER_MESSAGE,
    initial: List<NewSessionPendingAttachment> = emptyList(),
) {
    private val _state = MutableStateFlow(NewSessionAttachmentsState(items = initial))
    val state: StateFlow<NewSessionAttachmentsState> = _state.asStateFlow()

    private val importedSharedPaths = LinkedHashSet<String>()

    /** Imports files passed through [cn.sparkon.tutti.app.NewSessionTarget.sharedFiles] idempotently. */
    fun importSharedFiles(files: List<SharedFile>) {
        if (files.isEmpty()) return
        val fresh = files.filter { importedSharedPaths.add(it.path) }
        if (fresh.isEmpty()) return

        val cur = _state.value
        val plan = planAttachmentBatch(
            picked = fresh,
            existingCount = cur.items.size,
            uploadingCount = cur.processing,
            maxCount = maxCount,
        )
        val dropped = fresh.drop(plan.accepted.size)
        if (dropped.isNotEmpty()) {
            scope.launch(ioDispatcher) {
                dropped.forEach { runCatching { storage.discardShared(it) } }
            }
        }
        val initialErrors = listOfNotNull(plan.limitMessage)
        if (plan.accepted.isEmpty()) {
            if (initialErrors.isNotEmpty()) {
                _state.update { it.copy(errors = (it.errors + initialErrors).distinct()) }
            }
            return
        }

        _state.update {
            it.copy(
                processing = it.processing + plan.accepted.size,
                errors = (it.errors + initialErrors).distinct(),
            )
        }
        scope.launch {
            var remaining = plan.accepted.size
            val batchErrors = mutableListOf<String>()
            try {
                for (file in plan.accepted) {
                    val result = runCatching {
                        withContext(ioDispatcher) {
                            val (bytes, mimeType) = storage.readShared(file)
                            val saved = storage.saveTemp(bytes = bytes, mimeType = mimeType, name = file.name)
                            val thumb = storage.createThumbnail(bytes, mimeType)
                            storage.discardShared(file)
                            buildPendingAttachment(
                                name = file.name,
                                mimeType = mimeType,
                                size = bytes.size,
                                thumb = thumb,
                                source = saved,
                            )
                        }
                    }
                    result.onSuccess { staged ->
                        _state.update { it.copy(items = it.items + staged) }
                    }.onFailure { err ->
                        if (err is CancellationException) throw err
                        batchErrors += err.message?.takeIf { it.isNotBlank() }
                            ?: KettuStrings.tf("Cannot read %@.", file.name)
                    }
                    remaining -= 1
                    _state.update { it.copy(processing = (it.processing - 1).coerceAtLeast(0)) }
                }
            } finally {
                if (remaining > 0) {
                    _state.update { it.copy(processing = (it.processing - remaining).coerceAtLeast(0)) }
                }
            }
            if (batchErrors.isNotEmpty()) {
                _state.update { it.copy(errors = (it.errors + batchErrors).distinct()) }
            }
        }
    }

    /**
     * Loads, validates, thumbnails, and stages a batch of picked images, photos, or files.
     * Enforces [maxCount] and keeps valid entries when individual items fail validation.
     */
    fun addPickedBatch(
        loads: List<suspend () -> Triple<ByteArray, String, String>>,
        onAdded: () -> Unit = {},
    ) {
        if (loads.isEmpty()) return
        val cur = _state.value
        val plan = planAttachmentBatch(
            picked = loads,
            existingCount = cur.items.size,
            uploadingCount = cur.processing,
            maxCount = maxCount,
        )
        val initialErrors = listOfNotNull(plan.limitMessage)
        if (plan.accepted.isEmpty()) {
            if (initialErrors.isNotEmpty()) {
                _state.update { it.copy(errors = initialErrors) }
            }
            return
        }

        _state.update {
            it.copy(
                processing = it.processing + plan.accepted.size,
                errors = initialErrors,
            )
        }
        scope.launch {
            var remaining = plan.accepted.size
            var addedCount = 0
            val errors = initialErrors.toMutableList()
            try {
                for (load in plan.accepted) {
                    val failure = stageSingleLoad(load)
                    if (failure == null) {
                        addedCount += 1
                    } else {
                        errors += failure
                    }
                    remaining -= 1
                    _state.update { it.copy(processing = (it.processing - 1).coerceAtLeast(0)) }
                }
            } finally {
                if (remaining > 0) {
                    _state.update { it.copy(processing = (it.processing - remaining).coerceAtLeast(0)) }
                }
            }
            if (addedCount > 0) onAdded()
            _state.update { it.copy(errors = errors.distinct()) }
        }
    }

    /** Removes a single staged attachment and deletes its local copy. */
    fun remove(id: String) {
        var removed: NewSessionPendingAttachment? = null
        _state.update { cur ->
            removed = cur.items.firstOrNull { it.id == id }
            if (removed == null) cur else cur.copy(items = cur.items.filterNot { it.id == id })
        }
        val item = removed ?: return
        CoroutineScope(SupervisorJob() + ioDispatcher).launch {
            runCatching { storage.discardTemp(item.source) }
        }
    }

    /** Records an external picker or camera error in the attachment notice banner. */
    fun reportError(message: String) {
        val cleaned = message.trim()
        if (cleaned.isEmpty()) return
        _state.update { it.copy(errors = (it.errors + cleaned).distinct()) }
    }

    /** Clears all currently shown attachment notices. */
    fun dismissErrors() {
        _state.update { it.copy(errors = emptyList()) }
    }

    /**
     * Streams staged attachments one at a time to the selected host. If any upload fails, every
     * attachment already uploaded during this call is removed from the host before rethrowing.
     */
    suspend fun uploadAll(
        items: List<NewSessionPendingAttachment>,
        upload: suspend (bytes: ByteArray, mimeType: String, name: String, thumb: String?) -> Attachment,
        rollback: suspend (attachmentId: String) -> Unit,
    ): List<Attachment> {
        if (items.isEmpty()) return emptyList()
        val uploaded = mutableListOf<Attachment>()
        try {
            for (item in items) {
                val (bytes, mimeType, name) = withContext(ioDispatcher) {
                    Triple(storage.readTemp(item.source), item.source.mimeType, item.source.name)
                }
                val thumb = item.preview.thumb ?: withContext(ioDispatcher) {
                    storage.createThumbnail(bytes, mimeType)
                }
                uploaded += upload(bytes, mimeType, name, thumb)
            }
            return uploaded
        } catch (err: Throwable) {
            withContext(NonCancellable) {
                uploaded.forEach { att -> runCatching { rollback(att.id) } }
            }
            throw err
        }
    }

    /** Clears sent attachments from state and removes their local files. */
    suspend fun markSent(sentIds: Set<String>) {
        if (sentIds.isEmpty()) return
        val sentItems = mutableListOf<NewSessionPendingAttachment>()
        _state.update { cur ->
            val (matched, kept) = cur.items.partition { it.id in sentIds }
            sentItems += matched
            cur.copy(items = kept, errors = emptyList())
        }
        if (sentItems.isNotEmpty()) {
            withContext(ioDispatcher + NonCancellable) {
                sentItems.forEach { runCatching { storage.discardTemp(it.source) } }
            }
        }
    }

    private suspend fun stageSingleLoad(
        load: suspend () -> Triple<ByteArray, String, String>,
    ): String? {
        return try {
            val (bytes, mimeType, name) = load()
            val (tempSource, thumb) = withContext(ioDispatcher) {
                val saved = storage.saveTemp(bytes = bytes, mimeType = mimeType, name = name)
                val previewThumb = storage.createThumbnail(bytes, mimeType)
                saved to previewThumb
            }
            val staged = buildPendingAttachment(
                name = tempSource.name,
                mimeType = mimeType,
                size = bytes.size,
                thumb = thumb,
                source = tempSource,
            )
            _state.update { it.copy(items = it.items + staged) }
            null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            e.message?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Failed to upload attachment")
        }
    }

    private fun buildPendingAttachment(
        name: String,
        mimeType: String,
        size: Int,
        thumb: String?,
        source: NewSessionPendingAttachment.LocalFile,
    ): NewSessionPendingAttachment {
        val localId = "local-${UUID.randomUUID()}"
        val normalizedMime = mimeType.trim().lowercase(Locale.ROOT)
        // 与主机端一致：仅不超过内联阈值的文本类附件归为 text，大文本文件归为 file 链接卡片。
        val kind = when {
            normalizedMime.startsWith("image/") -> "image"
            isTextAttachmentMimeType(normalizedMime) && size <= EMBED_TEXT_MAX_BYTES -> "text"
            else -> "file"
        }
        return NewSessionPendingAttachment(
            id = localId,
            preview = Attachment(
                id = localId,
                type = kind,
                name = name,
                mimeType = mimeType,
                size = size,
                thumb = thumb,
            ),
            source = source,
        )
    }
}

/** Keeps staged filenames safe for storage without stripping readable extensions. */
internal fun sanitizeStagedFileName(raw: String): String {
    val safe = raw.trim().replace('/', '-').replace('\\', '-').replace(':', '-')
    return if (safe.trim('.').isBlank()) "Attachment" else safe
}
