package cn.sparkon.tutti.ui.requests

import sh.kettu.kit.model.PendingPermission
import sh.kettu.kit.model.PermissionKind
import sh.kettu.kit.model.PermissionRisk
import sh.kettu.kit.model.ToolEntry
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min

/** Visual emphasis role for a permission approval option button. */
internal enum class PermissionActionRole {
    Primary,
    Secondary,
    Destructive,
    DestructiveAllow,
}

/** Ordered permission option paired with its semantic action role. */
internal data class OrderedPermissionOption(
    val option: PendingPermission.Option,
    val role: PermissionActionRole,
)

/** Structured permission request summary displayed above approval actions. */
internal data class PermissionRequestPresentation(
    val actionTagKey: String,
    val headline: String,
    val targetText: String?,
    val reason: String?,
)

/**
 * Orders protocol-provided permission options so the preferred/primary allow action comes first,
 * followed by any additional allow scopes, and finally reject options.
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
    filtered.forEach { opt ->
        if (opt.id != primary?.id && !opt.kind.allows) {
            ordered += OrderedPermissionOption(opt, PermissionActionRole.Destructive)
        }
    }
    return ordered
}

/**
 * Extracts the localized action badge key, readable headline, full target command/path text,
 * and optional reason description for a tool permission request.
 */
internal fun buildPermissionRequestPresentation(tool: ToolEntry): PermissionRequestPresentation {
    val actionTagKey = permissionActionTagKey(tool.toolKind)
    val headline = tool.label?.trim()?.takeIf { it.isNotEmpty() }
        ?: tool.title.trim().takeIf { it.isNotEmpty() }
        ?: actionTagKey

    val locationLines = tool.locations
        .map { it.path.trim() }
        .filter { it.isNotEmpty() }
        .distinct()
        .joinToString("\n")
    val rawInput = tool.rawInput?.trim()?.takeIf { it.isNotEmpty() }
    val rawTitle = tool.title.trim().takeIf { it.isNotEmpty() }

    val candidateTarget = when (tool.toolKind) {
        ToolEntry.Kind.READ,
        ToolEntry.Kind.EDIT,
        ToolEntry.Kind.DELETE,
        ToolEntry.Kind.MOVE,
        -> locationLines.ifEmpty { rawInput ?: rawTitle.orEmpty() }
        else -> rawInput ?: locationLines.ifEmpty { rawTitle.orEmpty() }
    }.trim()

    val hasExplicitPayload = rawInput != null || locationLines.isNotEmpty()
    val targetText = candidateTarget.takeIf { target ->
        shouldSurfacePermissionTargetPreview(
            headline = headline,
            candidateTarget = target,
            hasExplicitPayload = hasExplicitPayload,
        )
    }

    val reason = tool.description
        ?.trim()
        ?.takeIf { desc ->
            desc.isNotEmpty() &&
                !desc.equals(targetText, ignoreCase = true) &&
                !desc.equals(headline, ignoreCase = true)
        }

    return PermissionRequestPresentation(
        actionTagKey = actionTagKey,
        headline = headline,
        targetText = targetText,
        reason = reason,
    )
}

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
 * Decides whether the permission body should render [RequestCodePreviewBox] for [candidateTarget].
 * Always shows explicit raw inputs / file paths, and also surfaces long or multi-line tool titles
 * that would be truncated by the clamped 2-line request header so users can still inspect, expand,
 * and copy the full command.
 */
internal fun shouldSurfacePermissionTargetPreview(
    headline: String,
    candidateTarget: String,
    hasExplicitPayload: Boolean,
): Boolean {
    if (candidateTarget.isEmpty()) return false
    if (hasExplicitPayload) return true
    if (!candidateTarget.equals(headline, ignoreCase = true)) return true
    return candidateTarget.contains('\n') ||
        shouldOfferPreviewExpansion(
            text = candidateTarget,
            collapsedMaxLines = REQUEST_HEADER_MAX_LINES,
            charsPerLine = 26,
        )
}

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
