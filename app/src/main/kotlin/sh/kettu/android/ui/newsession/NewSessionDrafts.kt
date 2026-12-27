package cn.sparkon.tutti.ui.newsession

import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.NewSessionTarget
import sh.kettu.kit.model.NewSessionDraft
import sh.kettu.kit.model.NewSessionDraftFile
import sh.kettu.kit.model.NewSessionDraftStore
import sh.kettu.kit.model.NewSessionPlace
import sh.kettu.kit.model.PluginMentionRef
import java.util.UUID

/** The draft a New session page opened with. */
internal data class OpenedNewSessionDraft(
    val draft: NewSessionDraft,
    /** It was kept from before, rather than begun by this page. */
    val restored: Boolean,
)

/**
 * What New session holds, kept until it is sent or emptied. Attachments belong to the draft and not
 * to the page, so one still being read when the page closes is not lost.
 */
internal class NewSessionDrafts(
    val store: NewSessionDraftStore,
    private val storage: NewSessionAttachmentStorage,
    private val scope: CoroutineScope,
    private val ioDispatcher: CoroutineDispatcher = Dispatchers.IO,
) {
    private val controllers = HashMap<String, NewSessionAttachmentsController>()

    /**
     * The draft a page edits: the one it had before ([savedId]) when it is shown again, a new one for
     * a page opened with something to send, else the last one written where [target] leads.
     */
    fun open(savedId: String?, target: NewSessionTarget): OpenedNewSessionDraft {
        val prefilled = target.draft.isNotEmpty() || target.sharedFiles.isNotEmpty()
        val had = savedId?.let(store::read)
        if (had != null && (prefilled || !had.isEmpty)) return OpenedNewSessionDraft(had, restored = true)
        val latest = if (prefilled) null else store.latest(target.hostId, target.projectPath, target.noProject)
        if (latest != null) return OpenedNewSessionDraft(latest, restored = true)
        val id = savedId ?: UUID.randomUUID().toString()
        return OpenedNewSessionDraft(NewSessionDraft(id = id, text = target.draft), restored = false)
    }

    /** The attachments of a draft, the same for every page that shows it. */
    fun attachments(id: String): NewSessionAttachmentsController = controllers.getOrPut(id) {
        val kept = store.read(id)?.files.orEmpty().map { file ->
            NewSessionPendingAttachment(
                id = file.attachment.id,
                preview = file.attachment,
                source = NewSessionPendingAttachment.LocalFile(
                    path = file.path,
                    mimeType = file.attachment.mimeType.orEmpty(),
                    name = file.attachment.name,
                ),
            )
        }
        NewSessionAttachmentsController(scope, storage, ioDispatcher, initial = kept).also { controller ->
            scope.launch {
                controller.state.map { it.items }.distinctUntilChanged().drop(1).collect { items ->
                    val files = items.map { NewSessionDraftFile(attachment = it.preview, path = it.source.path) }
                    store.edit(id) { it.copy(files = files) }
                }
            }
        }
    }

    /**
     * Keeps what the composer holds. Text a page was opened with is not a draft until the user
     * changes it or adds something ([adding]), unless they wrote it ([NewSessionTarget.draftIsTyped]).
     */
    fun keep(
        id: String,
        target: NewSessionTarget,
        text: String,
        mentions: List<PluginMentionRef>,
        place: NewSessionPlace?,
        adding: Boolean,
    ) {
        val offered = text.isNotEmpty() && text == target.draft && !target.draftIsTyped
        if (offered && !adding && store.read(id) == null) return
        store.edit(id) { it.copy(text = text, pluginMentions = mentions, place = place ?: it.place) }
    }

    /** Empties a draft once its session or task has started. */
    suspend fun sent(id: String) {
        controllers[id]?.let { controller -> controller.markSent(controller.state.value.items.mapTo(HashSet()) { it.id }) }
        store.edit(id) { NewSessionDraft(id = id) }
    }
}
