package cn.sparkon.tutti.ui.requests

import cn.sparkon.tutti.app.KettuStrings
import sh.kettu.kit.model.PendingPermission
import sh.kettu.kit.model.PermissionKind
import sh.kettu.kit.model.PermissionRisk
import sh.kettu.kit.model.ThreadRequest
import sh.kettu.kit.model.ToolContent
import sh.kettu.kit.model.ToolEntry
import sh.kettu.kit.model.ToolInputDigest
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min

/** Visual emphasis role for a permission approval option button. */
internal enum class PermissionActionRole {
    Primary,
    Secondary,
    Destructive,
    /** Rejects this request and every later one like it. */
    DestructiveAlways,
    DestructiveAllow,
}

/** Ordered permission option paired with its semantic action role. */
internal data class OrderedPermissionOption(
    val option: PendingPermission.Option,
    val role: PermissionActionRole,
)

/**
 * What a permission request would do, apart from what the agent says about it. Every place that
 * shows a request reads it from here, so none shows a title, label, description or reason as the
 * command.
 */
internal data class PermissionRequestPresentation(
    val toolKind: ToolEntry.Kind,
    val actionTagKey: String,
    /** The command, paths, address or input exactly as the computer sent it; null when it sent none. */
    val targetText: String?,
    /** The tool called, where [targetText] is only its input. */
    val toolName: String?,
    /** The call's whole input, where [targetText] is only the files it touches. */
    val inputText: String?,
    /** The size of an input the computer left out. */
    val omittedInput: ToolInputDigest?,
    /** What the agent says about the request. Never what the request would do. */
    val agentWords: List<String>,
) {
    /**
     * Whether the computer sent no command, file or address for a request that has one. A tool
     * called without input is not this: its name says it all.
     */
    val textMissing: Boolean
        get() = targetText == null && toolKind in TEXT_KINDS

    /** [targetText] as a row's detail: with hidden characters marked, or that it was not sent. */
    val detail: String
        get() = targetText?.let { visibleRequestText(it) } ?: if (textMissing) permissionTextNotSent(this) else ""

    /** Whether [line] is the whole request, as a row of a list or a notification can show it. */
    val fitsOneLine: Boolean
        get() {
            val text = targetText?.trim()
                ?: return !textMissing && line.length <= ONE_LINE_PATH_MAX && saysRequestWhole(line)
            if (toolName != null || !saysRequestWhole(text)) return false
            return when (toolKind) {
                ToolEntry.Kind.EXECUTE -> !previewsCommand(text)
                ToolEntry.Kind.READ, ToolEntry.Kind.EDIT -> text.length <= ONE_LINE_PATH_MAX
                // The input may say more than the file: where it moves to, what else goes.
                ToolEntry.Kind.DELETE, ToolEntry.Kind.MOVE ->
                    inputText == null && text.length <= ONE_LINE_PATH_MAX
                ToolEntry.Kind.SEARCH,
                ToolEntry.Kind.FETCH,
                -> text.length <= ONE_LINE_COMMAND_MAX
                else -> false
            }
        }

    /**
     * Whether Allow once may stand beside [line] outside the app, by the computer's own rule for
     * its notifications: a short command of one step, or a change to files. A tool called without
     * input is whole too.
     */
    val offersAllowOnce: Boolean
        get() = fitsOneLine && (targetText == null || toolKind in ALLOW_ONCE_LINE_KINDS)

    /**
     * The request on one line, with marks where a line ends or something would not be seen. A
     * very long one ends in an ellipsis, as does one the place that shows it cuts.
     */
    val line: String
        get() {
            val text = targetText?.let(::visibleRequestLine)
            val name = toolName?.let(::visibleRequestLine)
            return when {
                text == null && toolKind == ToolEntry.Kind.EXECUTE ->
                    KettuStrings.t("The computer didn’t send the command")
                text == null && !textMissing -> name ?: KettuStrings.t(actionTagKey)
                text == null -> "${name ?: KettuStrings.t(actionTagKey)} · ${KettuStrings.t("content not sent")}"
                name != null -> "$name · $text"
                else -> text
            }
        }

    /** [line] as a header, which names the action where the text alone does not. */
    val headline: String
        get() = if (targetText == null || toolName != null || toolKind == ToolEntry.Kind.EXECUTE) {
            line
        } else {
            "${KettuStrings.t(actionTagKey)} · $line"
        }
}

private const val ONE_LINE_COMMAND_MAX = 60
private const val ONE_LINE_PATH_MAX = 100
private val MULTI_STEP_REGEX = Regex("""&&|\|\||[;|\n\r]""")
private val TEXT_KINDS = setOf(
    ToolEntry.Kind.EXECUTE,
    ToolEntry.Kind.READ,
    ToolEntry.Kind.EDIT,
    ToolEntry.Kind.DELETE,
    ToolEntry.Kind.MOVE,
    ToolEntry.Kind.FETCH,
)
private val ALLOW_ONCE_LINE_KINDS = setOf(
    ToolEntry.Kind.EXECUTE,
    ToolEntry.Kind.EDIT,
    ToolEntry.Kind.DELETE,
    ToolEntry.Kind.MOVE,
)

/** What a tap on Allow does. */
internal enum class AllowStep {
    ANSWER,
    /** Asks once more, since the text to decide on never came. */
    CONFIRM,
    /** Allow is not offered: the request opens in its own session. */
    OPEN,
}

/**
 * A request whose text never came can be allowed only in its own session, the last place it can be
 * answered, and only after a second question. Some agents never send the text.
 */
internal fun allowStep(presentation: PermissionRequestPresentation, inOwnSession: Boolean): AllowStep = when {
    !presentation.textMissing -> AllowStep.ANSWER
    inOwnSession -> AllowStep.CONFIRM
    else -> AllowStep.OPEN
}

/** A command of more than one step, or too long for one line, by the same rule as the computer. */
internal fun previewsCommand(command: String): Boolean =
    command.length > ONE_LINE_COMMAND_MAX || MULTI_STEP_REGEX.containsMatchIn(command)

/**
 * Orders protocol-provided permission options so the preferred/primary allow action comes first,
 * followed by any additional allow scopes, and finally reject options, with the ones that reject
 * for good last and in a role of their own so they do not look like a single rejection.
 * For destructive permissions, Always allow options are removed and Allow once uses the
 * subdued hairline danger style ([PermissionActionRole.DestructiveAllow]).
 */
internal fun orderPermissionOptions(
    options: List<PendingPermission.Option>,
    risk: PermissionRisk = PermissionRisk.SAFE,
): List<OrderedPermissionOption> {
    if (options.isEmpty()) return emptyList()
    val destructive = risk == PermissionRisk.DESTRUCTIVE
    val filtered = if (destructive) {
        options.filterNot { it.kind == PermissionKind.ALLOW_ALWAYS }
    } else {
        options
    }
    if (filtered.isEmpty()) return emptyList()

    val primary = if (destructive) {
        filtered.firstOrNull { it.kind == PermissionKind.ALLOW_ONCE }
            ?: filtered.firstOrNull { it.kind.allows }
    } else {
        filtered.firstOrNull { it.preferred == true }
            ?: filtered.firstOrNull { it.kind == PermissionKind.ALLOW_ONCE }
            ?: filtered.firstOrNull { it.kind.allows }
    }

    val ordered = mutableListOf<OrderedPermissionOption>()
    if (primary != null) {
        val role = if (destructive) PermissionActionRole.DestructiveAllow else PermissionActionRole.Primary
        ordered += OrderedPermissionOption(primary, role)
    }
    filtered.forEach { opt ->
        if (opt.id != primary?.id && opt.kind.allows) {
            val role = if (destructive) PermissionActionRole.DestructiveAllow else PermissionActionRole.Secondary
            ordered += OrderedPermissionOption(opt, role)
        }
    }
    val rejects = filtered.filter { it.id != primary?.id && !it.kind.allows }
    rejects.filter { it.kind != PermissionKind.REJECT_ALWAYS }
        .mapTo(ordered) { OrderedPermissionOption(it, PermissionActionRole.Destructive) }
    rejects.filter { it.kind == PermissionKind.REJECT_ALWAYS }
        .mapTo(ordered) { OrderedPermissionOption(it, PermissionActionRole.DestructiveAlways) }
    return ordered
}

/**
 * Splits a permission request into what it would do and what the agent says about it.
 * [permissionReason] is the reason the request itself carries.
 */
internal fun buildPermissionRequestPresentation(
    tool: ToolEntry,
    permissionReason: String? = null,
): PermissionRequestPresentation {
    val rawInput = tool.rawInput?.takeIf { it.isNotBlank() }
    val paths = (tool.locations.map { it.path } + tool.content.filterIsInstance<ToolContent.Diff>().map { it.path })
        .filter { it.isNotBlank() }
        .distinct()
        .joinToString("\n")
        .takeIf { it.isNotEmpty() }
    val touchesFiles = when (tool.toolKind) {
        ToolEntry.Kind.READ, ToolEntry.Kind.EDIT, ToolEntry.Kind.DELETE, ToolEntry.Kind.MOVE -> true
        else -> false
    }
    val targetText = if (touchesFiles) paths ?: rawInput else rawInput
    val title = tool.title.trim().takeIf { it.isNotEmpty() }
    val toolName = title.takeIf {
        when (tool.toolKind) {
            ToolEntry.Kind.OTHER, ToolEntry.Kind.THINK, ToolEntry.Kind.SWITCH_MODE -> true
            else -> false
        }
    }
    val words = listOf(
        tool.label,
        tool.description,
        permissionReason,
        // With nothing else to go by, the title helps, but it is not what would run.
        title.takeIf { targetText == null && toolName == null },
    )
        .mapNotNull { it?.trim()?.takeIf(String::isNotEmpty) }
        .distinct()
        .filter { it != targetText?.trim() && it != toolName }

    return PermissionRequestPresentation(
        toolKind = tool.toolKind,
        actionTagKey = permissionActionTagKey(tool.toolKind),
        targetText = targetText,
        toolName = toolName,
        inputText = rawInput.takeIf { it != targetText },
        omittedInput = tool.rawInputDigest.takeIf { rawInput == null },
        agentWords = words,
    )
}

internal fun buildPermissionRequestPresentation(request: ThreadRequest.Permission): PermissionRequestPresentation =
    buildPermissionRequestPresentation(request.tool, request.permission.reason)

/** Maps a tool kind to an existing localization key describing the requested permission type. */
internal fun permissionActionTagKey(kind: ToolEntry.Kind): String = when (kind) {
    ToolEntry.Kind.EXECUTE -> "Run command"
    ToolEntry.Kind.EDIT -> "Edit file"
    ToolEntry.Kind.READ -> "Read file"
    ToolEntry.Kind.DELETE -> "Delete file"
    ToolEntry.Kind.MOVE -> "Move file"
    ToolEntry.Kind.SEARCH -> "Search"
    ToolEntry.Kind.FETCH -> "Fetch page"
    ToolEntry.Kind.SWITCH_MODE -> "Permission mode"
    ToolEntry.Kind.THINK, ToolEntry.Kind.OTHER -> "Permission request"
}

/**
 * Estimates horizontal visual width in half-width character units so CJK and wide glyphs
 * count as two units while ASCII characters count as one.
 */
internal fun visualTextUnits(text: String): Int {
    var units = 0
    for (ch in text) {
        if (ch == '\n' || ch == '\r') continue
        units += if (ch.code >= 0x2E80) 2 else 1
    }
    return units
}

/**
 * Decides whether interactive action buttons should stack vertically as full-width buttons
 * instead of sharing a single horizontal row.
 */
internal fun shouldStackActionsVertically(
    labels: List<String>,
    hasDescriptions: Boolean = false,
    compact: Boolean = false,
): Boolean {
    if (labels.size != 2) return true
    if (hasDescriptions) return true
    if (labels.any { it.contains('\n') }) return true

    val maxSingleUnits = if (compact) 12 else 14
    val maxCombinedUnits = if (compact) 20 else 24
    val widths = labels.map { visualTextUnits(it.trim()) }
    return widths.any { it > maxSingleUnits } || widths.sum() > maxCombinedUnits
}

/**
 * Estimates whether a command, path, or explanation block exceeds [collapsedMaxLines] on a
 * narrow phone screen and should offer an inline Expand / Collapse toggle.
 */
internal fun shouldOfferPreviewExpansion(
    text: String,
    collapsedMaxLines: Int,
    charsPerLine: Int = 34,
): Boolean {
    val trimmed = text.trim()
    if (trimmed.isEmpty() || collapsedMaxLines <= 0) return false
    val safeCharsPerLine = max(12, charsPerLine)
    var estimatedLines = 0
    for (line in trimmed.split('\n')) {
        val units = visualTextUnits(line)
        val wrapped = if (units == 0) 1 else ceil(units.toDouble() / safeCharsPerLine.toDouble()).toInt()
        estimatedLines += wrapped
        if (estimatedLines > collapsedMaxLines) return true
    }
    return false
}

/**
 * Computes a readable column count for option cards (e.g. GenUI RadioGroup) so narrow phones
 * and descriptive or long-labeled options always stack cleanly at full width.
 */
internal fun resolveOptionCardColumns(
    labels: List<String>,
    descriptions: List<String?>,
    availableWidthDp: Float,
    requestedColumns: Int,
): Int {
    if (labels.size <= 1 || requestedColumns <= 1) return 1
    if (descriptions.any { !it.isNullOrBlank() }) return 1
    if (labels.any { it.contains('\n') || visualTextUnits(it.trim()) > 10 }) return 1
    if (availableWidthDp < 360f) return 1
    val capped = if (availableWidthDp < 520f) min(requestedColumns, 2) else requestedColumns.coerceIn(1, 3)
    val perColBudgetUnits = floor(((availableWidthDp - (capped - 1) * 8f) / capped - 24f) / 7.5f).toInt()
    val maxLabelUnits = labels.maxOfOrNull { visualTextUnits(it.trim()) } ?: 0
    return if (maxLabelUnits > perColBudgetUnits) 1 else capped
}

/**
 * Decides whether a segmented choice group should switch to vertically stacked full-width
 * option cards so no option label is clipped to a few characters.
 */
internal fun shouldStackSegmentedChoices(
    labels: List<String>,
    availableWidthDp: Float = 340f,
): Boolean {
    if (labels.size <= 1) return false
    if (labels.any { it.contains('\n') }) return true
    val maxUnits = labels.maxOfOrNull { visualTextUnits(it.trim()) } ?: 0
    if (labels.size >= 3 && maxUnits > 10) return true
    val usableDp = (availableWidthDp - 12f - (labels.size - 1) * 2f).coerceAtLeast(120f)
    val perSegmentDp = usableDp / labels.size
    val perSegmentUnits = floor((perSegmentDp - 16f) / 7.2f).toInt().coerceAtLeast(1)
    return maxUnits > perSegmentUnits
}

/**
 * Splits a trailing English or Simplified Chinese "Recommended" marker from an option label so
 * the UI can render the label cleanly alongside a dedicated Recommended badge.
 */
internal fun splitRecommendedOptionLabel(raw: String): Pair<String, Boolean> {
    val suffixRegex = Regex("""\s*(?:\(recommended\)|[（(]\s*\u63a8\u8350\s*[）)])\s*$""", RegexOption.IGNORE_CASE)
    return if (suffixRegex.containsMatchIn(raw)) {
        raw.replace(suffixRegex, "").trim() to true
    } else {
        raw.trim() to false
    }
}

/** Maximum lines allowed for request headlines inside dock, inline, and sheet headers. */
internal const val REQUEST_HEADER_MAX_LINES = 2

/**
 * Normalizes line breaks and repeated whitespace in a request headline so multi-line commands
 * fill the clamped header cleanly instead of wasting lines on blank breaks.
 */
internal fun formatRequestHeaderHeadline(raw: String): String =
    raw.trim().replace(Regex("""\s+"""), " ")

/**
 * Computes the preferred maximum height (in dp) for the floating bottom [RequestDock] so it never
 * fills the entire viewport or clips approval actions on phones, landscape screens, or tablets.
 */
internal fun resolveRequestDockMaxHeightDp(screenHeightDp: Int): Float {
    if (screenHeightDp <= 0) return 520f
    return (screenHeightDp * 0.72f).coerceIn(220f, 600f)
}

/**
 * Computes the maximum scrollable height (in dp) for a page inside the global Needs-you sheet,
 * avoiding a fixed minimum larger than short/landscape viewports.
 */
internal fun resolveRequestSheetMaxHeightDp(screenHeightDp: Int): Float {
    if (screenHeightDp <= 0) return 600f
    return (screenHeightDp * 0.76f).coerceIn(280f, 680f)
}
