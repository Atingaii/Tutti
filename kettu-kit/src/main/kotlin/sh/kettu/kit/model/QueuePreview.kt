package sh.kettu.kit.model

/**
 * Pure presentation metadata extracted from a single [QueuedPrompt] for compact previews
 * and expanded queue rows.
 */
data class QueuedPromptPreview(
    /** Normalized single-line text snippet, or null when the item carries no inline text. */
    val primaryText: String?,
    /** Name of the first named attachment or reference carried by this item, if any. */
    val firstAttachmentName: String?,
    /** Total number of non-text references (attachments, images, links, etc.). */
    val attachmentCount: Int,
    /** Number of passage comments when this prompt carries review comments. */
    val commentCount: Int,
    /** Origin session title when the prompt represents a child-session completion report. */
    val reportTitle: String?,
) {
    /** True when neither text, attachments, comments, nor a report title can describe this item. */
    val isEmpty: Boolean
        get() = primaryText == null &&
            firstAttachmentName == null &&
            attachmentCount == 0 &&
            commentCount == 0 &&
            reportTitle == null
}

/**
 * Compact summary shown in the default-collapsed single-row preview above the composer.
 * Building this summary is read-only and never mutates queue order or pause state.
 */
data class CollapsedQueueSummary(
    val count: Int,
    val paused: Boolean,
    val firstItem: QueuedPromptPreview,
) {
    val hasMoreItems: Boolean get() = count > 1
}

/**
 * Extracted draft fields used when moving a queued prompt back into the composer for editing.
 */
data class QueuedPromptDraftPayload(
    val text: String,
    val attachments: List<Attachment>,
    val links: List<String>,
    val pluginMentions: List<PluginMentionRef> = emptyList(),
    val pages: List<ContentRef.Page> = emptyList(),
)

/**
 * Pure UI presentation state for the message queue panel above the composer.
 * Defaults to collapsed (`expanded == false`) and only affects presentation —
 * never queue order or [SessionView.queuePaused].
 */
data class QueuePresentationState(
    val expanded: Boolean = false,
) {
    fun toggle(): QueuePresentationState = copy(expanded = !expanded)

    fun collapse(): QueuePresentationState = if (expanded) copy(expanded = false) else this

    /** Auto-collapses when the queue becomes empty so future queued messages start compact again. */
    fun onQueueSizeChanged(queueSize: Int): QueuePresentationState =
        if (queueSize <= 0) collapse() else this
}

private val WHITESPACE_RUN_REGEX = Regex("""\s+""")

private fun normalizeSingleLine(raw: String?): String? {
    val collapsed = raw?.replace(WHITESPACE_RUN_REGEX, " ")?.trim()
    return collapsed?.takeIf { it.isNotEmpty() }
}

/**
 * Extracts a single-line preview summary and attachment fallback metadata from this [QueuedPrompt].
 */
fun QueuedPrompt.preview(): QueuedPromptPreview {
    val commentSummary = normalizeSingleLine(comments?.text)
    val plainText = normalizeSingleLine(visibleUserText(content.plainText()))
    val primaryText = commentSummary ?: plainText

    val refs = content.mapNotNull { (it as? UserContent.Ref)?.ref }
    val firstAttachmentName = refs.firstNotNullOfOrNull { ref ->
        val raw = when (ref) {
            is ContentRef.AttachmentRef -> ref.attachment.name
            is ContentRef.Link -> ref.name.ifBlank { ref.uri }
            is ContentRef.Audio -> ref.name
            is ContentRef.Video -> ref.name
            is ContentRef.Terminal -> ref.name
            is ContentRef.Page -> ref.name
            is ContentRef.Device -> ref.name
            is ContentRef.Plugin -> ref.mention.name
            is ContentRef.Unsupported -> ref.label
            is ContentRef.Image -> null
        }
        normalizeSingleLine(raw)
    }

    val reportTitle = if (from?.ended != null) normalizeSingleLine(from.title) else null

    return QueuedPromptPreview(
        primaryText = primaryText,
        firstAttachmentName = firstAttachmentName,
        attachmentCount = refs.size,
        commentCount = comments?.count ?: 0,
        reportTitle = reportTitle,
    )
}

/**
 * Whether this queued item can be sent immediately via `sessions.sendNow`.
 * Matches Desktop `canSendQueuedPromptNow`: any queued entry with non-empty content.
 */
fun QueuedPrompt.canSendNow(): Boolean = content.isNotEmpty()

/**
 * Extracts text, uploaded attachments, and shared file links to restore a queued prompt
 * back into the composer when the user taps Edit.
 */
fun QueuedPrompt.extractDraftPayload(): QueuedPromptDraftPayload {
    val text = content.plainText().trim()
    val refs = content.mapNotNull { (it as? UserContent.Ref)?.ref }
    val attachments = refs.mapNotNull { (it as? ContentRef.AttachmentRef)?.attachment }
    val links = refs.mapNotNull { (it as? ContentRef.Link)?.uri?.takeIf { uri -> uri.isNotBlank() } }
    val pluginMentions = refs.mapNotNull { (it as? ContentRef.Plugin)?.mention }
    val pages = refs.mapNotNull { it as? ContentRef.Page }
    return QueuedPromptDraftPayload(
        text = text,
        attachments = attachments,
        links = links,
        pluginMentions = pluginMentions,
        pages = pages,
    )
}

/**
 * Produces the read-only summary for the default-collapsed single-row queue bar,
 * or null when [prompts] is empty.
 */
fun summarizeCollapsedQueue(
    prompts: List<QueuedPrompt>,
    paused: Boolean,
): CollapsedQueueSummary? {
    val head = prompts.firstOrNull() ?: return null
    return CollapsedQueueSummary(
        count = prompts.size,
        paused = paused,
        firstItem = head.preview(),
    )
}

/**
 * Computes the maximum height (in dp) for the scrollable expanded queue list so long queues
 * stay browsable while keeping the composer comfortable both with and without the soft keyboard.
 */
fun computeExpandedQueueMaxHeightDp(
    screenHeightDp: Float,
    imeVisible: Boolean,
): Float {
    val safeHeight = if (screenHeightDp.isFinite() && screenHeightDp > 0f) screenHeightDp else 800f
    return if (imeVisible) {
        (safeHeight * 0.22f).coerceIn(96f, 144f)
    } else {
        (safeHeight * 0.34f).coerceIn(140f, 240f)
    }
}
