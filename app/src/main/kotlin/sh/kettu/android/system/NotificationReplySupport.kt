package cn.sparkon.tutti.system

import sh.kettu.kit.model.PendingQuestion
import sh.kettu.kit.model.QuestionAnswer
import sh.kettu.kit.push.HostAttention
import java.util.concurrent.ConcurrentHashMap

/** One selectable option exposed on a question notification. */
data class QuestionNotificationOption(
    val index: Int,
    val label: String,
)

/** Structured metadata describing a waiting question eligible for notification quick actions. */
data class QuestionNotificationSpec(
    val requestId: String,
    val options: List<QuestionNotificationOption> = emptyList(),
    val allowsTextReply: Boolean = true,
    val multiSelect: Boolean = false,
    val questionCount: Int = 1,
    val secret: Boolean = false,
)

/** Resolved Android notification action buttons for a question notification. */
data class QuestionNotificationActionsSpec(
    val optionActions: List<QuestionNotificationOption> = emptyList(),
    val showTextReply: Boolean = false,
    val showOpenAction: Boolean = false,
) {
    val hasAnyAction: Boolean
        get() = optionActions.isNotEmpty() || showTextReply || showOpenAction
}

/** Ordered Android notification action buttons for a permission approval notification. */
enum class PermissionActionKind {
    DENY,
    ALLOW_ONCE,
    OPEN,
}

/** Resolved Android notification action spec for a permission approval (always Deny first). */
data class PermissionNotificationActionsSpec(
    val orderedActions: List<PermissionActionKind>,
    val denyRequestId: String? = null,
    val allowOnce: HostAttention.AllowOnce? = null,
)

/**
 * Pure JVM logic for notification inline replies, concise question option buttons, and
 * Android-order permission approval actions (Deny first, then Allow once / Open).
 */
object NotificationReplySupport {
    /** Maximum display width units for an option label to appear directly as a notification button. */
    const val MAX_CONCISE_OPTION_WIDTH: Int = 18

    /** Android notification bar displays up to 3 action buttons comfortably. */
    const val MAX_NOTIFICATION_ACTIONS: Int = 3

    private val QUESTION_PREFIXES = listOf("Asks:", "Question:", "询问：", "询问:", "提问：", "提问:")
    private val NUMBERED_OPTION_REGEX = Regex("""(?:^|\s{2,}|\n)\s*(\d+)\.\s+(.+?)(?=(?:\s{2,}\d+\.\s+|\n\s*\d+\.\s+|$))""")

    /**
     * Parses raw typed text from Android `RemoteInput` into a single-question custom ("Something else")
     * [QuestionAnswer]. Returns `null` for blank or whitespace-only text.
     */
    fun parseQuestionTextReply(rawText: CharSequence?): QuestionAnswer? {
        val trimmed = rawText?.toString()?.trim().orEmpty()
        if (trimmed.isEmpty()) return null
        return QuestionAnswer(question = 0, choices = emptyList(), text = trimmed)
    }

    /** Parses a tapped concise option index into a single-choice [QuestionAnswer]. */
    fun parseQuestionChoiceReply(choiceIndex: Int): QuestionAnswer? {
        if (choiceIndex < 0) return null
        return QuestionAnswer(question = 0, choices = listOf(choiceIndex), text = null)
    }

    /**
     * Builds a [QuestionNotificationSpec] from structured [PendingQuestion] entries.
     * Multi-question, multi-select, or secret prompts never offer inline notification answers.
     */
    fun fromPendingQuestions(
        requestId: String,
        questions: List<PendingQuestion>,
    ): QuestionNotificationSpec? {
        val cleanRequestId = requestId.trim()
        if (cleanRequestId.isEmpty() || questions.isEmpty()) return null
        if (questions.size != 1) {
            return QuestionNotificationSpec(
                requestId = cleanRequestId,
                options = emptyList(),
                allowsTextReply = false,
                multiSelect = false,
                questionCount = questions.size,
                secret = questions.any { it.secret },
            )
        }
        val q = questions[0]
        val options = q.options.mapIndexed { idx, choice ->
            QuestionNotificationOption(index = idx, label = choice.label.trim())
        }.filter { it.label.isNotEmpty() }
        val allowInline = !q.multiSelect && !q.secret
        return QuestionNotificationSpec(
            requestId = cleanRequestId,
            options = if (allowInline) options else emptyList(),
            allowsTextReply = allowInline,
            multiSelect = q.multiSelect,
            questionCount = 1,
            secret = q.secret,
        )
    }

    /**
     * Fallback detector that extracts a [QuestionNotificationSpec] from a host `attention` body
     * formatted like `"Asks: Should a week start on Monday or Sunday?\n1. Monday  2. Sunday"`.
     */
    fun inferQuestionFromAttentionBody(
        requestId: String?,
        body: String,
    ): QuestionNotificationSpec? {
        val cleanRequestId = requestId?.trim()?.takeIf { it.isNotEmpty() } ?: return null
        val trimmed = body.trim()
        if (trimmed.isEmpty()) return null
        val isQuestion = QUESTION_PREFIXES.any { trimmed.startsWith(it, ignoreCase = true) }
        if (!isQuestion) return null

        val options = parseNumberedOptions(trimmed)
        return QuestionNotificationSpec(
            requestId = cleanRequestId,
            options = options,
            allowsTextReply = true,
            multiSelect = false,
            questionCount = 1,
            secret = false,
        )
    }

    /** Extracts 1-based numbered options (`1. Monday  2. Sunday` or one per line) as 0-based options. */
    internal fun parseNumberedOptions(text: String): List<QuestionNotificationOption> {
        val matches = NUMBERED_OPTION_REGEX.findAll(text).toList()
        if (matches.isEmpty()) return emptyList()
        val parsed = ArrayList<QuestionNotificationOption>(matches.size)
        for ((expectedPos, match) in matches.withIndex()) {
            val number = match.groupValues[1].toIntOrNull() ?: return emptyList()
            if (number != expectedPos + 1) return emptyList()
            val label = match.groupValues[2].trim()
            if (label.isEmpty()) return emptyList()
            parsed += QuestionNotificationOption(index = expectedPos, label = label)
        }
        return parsed
    }

    /** Returns true when [label] is single-line and short enough to render cleanly as a notification button. */
    fun isConciseOptionLabel(label: String): Boolean {
        val trimmed = label.trim()
        if (trimmed.isEmpty() || '\n' in trimmed || '\r' in trimmed) return false
        return displayWidthUnits(trimmed) <= MAX_CONCISE_OPTION_WIDTH
    }

    /**
     * Resolves question notification buttons:
     * - Never exposes options or inline reply when details are hidden, destructive, secret,
     *   multi-select, or multi-question.
     * - When all options are concise and fit alongside the inline `Reply` action (<= 2 options with
     *   reply, or <= 3 without reply), exposes the actual option names as action buttons plus `Reply`.
     * - Otherwise exposes inline `Reply` + `Open` so users can type directly or open full choices.
     */
    fun resolveQuestionActions(
        spec: QuestionNotificationSpec,
        showsDetails: Boolean,
        isDestructive: Boolean = false,
    ): QuestionNotificationActionsSpec {
        if (!showsDetails || isDestructive) return QuestionNotificationActionsSpec()
        if (spec.requestId.isBlank() || spec.questionCount != 1 || spec.multiSelect || spec.secret) {
            return QuestionNotificationActionsSpec()
        }
        val showReply = spec.allowsTextReply
        val maxOptionSlots = if (showReply) MAX_NOTIFICATION_ACTIONS - 1 else MAX_NOTIFICATION_ACTIONS
        val cleanOptions = spec.options
            .map { it.copy(label = it.label.trim()) }
            .filter { it.label.isNotEmpty() && it.index >= 0 }
        val useOptionButtons = cleanOptions.isNotEmpty() &&
            cleanOptions.size <= maxOptionSlots &&
            cleanOptions.all { isConciseOptionLabel(it.label) }

        val exposedOptions = if (useOptionButtons) cleanOptions else emptyList()
        val showOpen = showReply && exposedOptions.isEmpty()
        return QuestionNotificationActionsSpec(
            optionActions = exposedOptions,
            showTextReply = showReply,
            showOpenAction = showOpen,
        )
    }

    /**
     * Resolves permission approval notification buttons in Android system order:
     * **Deny** first, then **Allow once** (or **Open** for destructive / biometric-gated approvals).
     */
    fun resolvePermissionActions(
        allowOnce: HostAttention.AllowOnce?,
        denyRequestId: String?,
        showsDetails: Boolean,
        isDestructive: Boolean,
        requireBiometricForAllow: Boolean,
    ): PermissionNotificationActionsSpec {
        val resolvedDenyId = denyRequestId?.takeIf { it.isNotBlank() } ?: allowOnce?.requestId?.takeIf { it.isNotBlank() }
        val actions = ArrayList<PermissionActionKind>(2)

        if (isDestructive) {
            if (resolvedDenyId != null) actions += PermissionActionKind.DENY
            actions += PermissionActionKind.OPEN
            return PermissionNotificationActionsSpec(
                orderedActions = actions,
                denyRequestId = resolvedDenyId,
                allowOnce = null,
            )
        }

        if (resolvedDenyId != null) {
            actions += PermissionActionKind.DENY
        }
        if (allowOnce != null && showsDetails) {
            if (requireBiometricForAllow) {
                actions += PermissionActionKind.OPEN
            } else {
                actions += PermissionActionKind.ALLOW_ONCE
            }
        }
        return PermissionNotificationActionsSpec(
            orderedActions = actions,
            denyRequestId = resolvedDenyId,
            allowOnce = if (PermissionActionKind.ALLOW_ONCE in actions) allowOnce else null,
        )
    }

    /** Formats a waiting-request headline matching Home across notifications, Live Updates, and widgets. */
    fun formatWaitingCountHeadline(
        count: Int,
        singleText: String,
        pluralFormatter: (Int) -> String,
    ): String {
        val safe = count.coerceAtLeast(1)
        return if (safe == 1) singleText else pluralFormatter(safe)
    }

    private fun displayWidthUnits(text: String): Int {
        var width = 0
        for (ch in text) {
            width += if (ch.code > 0x2E7F) 2 else 1
        }
        return width
    }
}

/**
 * Lightweight in-process cache of pending approval metadata indexed by `"$hostId:$sessionId"`,
 * populated when notifications or Live Updates observe a waiting request so Home Screen Glance
 * widgets can offer safe inline `Deny` / `Allow once` actions without modifying shared models.
 */
data class CachedPendingApproval(
    val hostId: String,
    val sessionId: String,
    val requestId: String,
    val allowOptionId: String? = null,
    val summary: String = "",
    val isDestructive: Boolean = false,
    val requireBiometricForAllow: Boolean = false,
    val updatedAtMs: Long = System.currentTimeMillis(),
)

object PendingWidgetApprovalCache {
    private val entries = ConcurrentHashMap<String, CachedPendingApproval>()

    private fun key(hostId: String, sessionId: String): String = "$hostId:$sessionId"

    fun put(approval: CachedPendingApproval) {
        entries[key(approval.hostId, approval.sessionId)] = approval
    }

    fun get(hostId: String, sessionId: String): CachedPendingApproval? =
        entries[key(hostId, sessionId)]

    fun remove(hostId: String, sessionId: String) {
        entries.remove(key(hostId, sessionId))
    }

    fun clear() {
        entries.clear()
    }
}
