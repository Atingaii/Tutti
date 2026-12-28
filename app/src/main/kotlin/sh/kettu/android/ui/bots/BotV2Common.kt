package cn.sparkon.tutti.ui.bots

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import sh.kettu.kit.model.BotAvatar
import sh.kettu.kit.model.BotDelivery
import sh.kettu.kit.model.BotDeliveryAction
import sh.kettu.kit.model.BotDeliveryChoice
import sh.kettu.kit.model.BotDeliveryStepKind
import sh.kettu.kit.model.BotDeliveryStepState
import sh.kettu.kit.model.BotExampleSpec
import sh.kettu.kit.model.BotGrant
import sh.kettu.kit.model.BotGrantLevel
import sh.kettu.kit.model.BotNotDoneCategory
import sh.kettu.kit.model.BotRequestStatus
import sh.kettu.kit.model.BotSshGrantLevel
import sh.kettu.kit.model.BotWebhookAuthMode
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.abs

/** Focused detail section inside BotPanelScreen. */
@Serializable
enum class BotPanelSection {
    Tasks,
    Memory,
    Space,
    ;

    fun localizedTitle(): String = when (this) {
        Tasks -> KettuStrings.t("Tasks")
        Memory -> KettuStrings.t("Memory")
        Space -> KettuStrings.t("Files")
    }
}

/**
 * 8-section anchors for the unified single-page Bot Settings screen (Desktop 12-08 A·V parity):
 * Role, Model, Access, Who can call it, Notifications, Limits, Computer, Pause or delete.
 */
enum class BotSettingsAnchor {
    Role,
    Model,
    Access,
    WhoCanCall,
    Notifications,
    Limits,
    Computer,
    PauseOrDelete,
    ;

    fun localizedTitle(): String = when (this) {
        Role -> KettuStrings.t("Role")
        Model -> KettuStrings.t("Model")
        Access -> KettuStrings.t("Access")
        WhoCanCall -> KettuStrings.t("Who can call it")
        Notifications -> KettuStrings.t("Notifications")
        Limits -> KettuStrings.t("Limits")
        Computer -> KettuStrings.t("Computer")
        PauseOrDelete -> KettuStrings.t("Pause or delete")
    }

    companion object {
        fun fromInitialTab(tab: BotSettingsTab): BotSettingsAnchor = when (tab) {
            BotSettingsTab.Brain -> Role
            BotSettingsTab.Access -> Access
            BotSettingsTab.Triggers -> WhoCanCall
            BotSettingsTab.System -> Computer
        }
    }
}

/** Priority-ordered status capsule shown in the top-right corner of a Bot chat. */
sealed interface BotStatusCapsuleState {
    data object Offline : BotStatusCapsuleState
    data object Paused : BotStatusCapsuleState
    data class Waiting(val count: Int) : BotStatusCapsuleState
    data class Working(val count: Int) : BotStatusCapsuleState
    data object Idle : BotStatusCapsuleState
}

/**
 * Resolves the Bot chat top-right status capsule priority:
 * Offline > Paused > Waiting(count > 0) > Working(count > 0) > Idle.
 */
fun resolveBotStatusCapsule(
    online: Boolean,
    paused: Boolean,
    waitingCount: Int,
    activeCount: Int,
): BotStatusCapsuleState = when {
    !online -> BotStatusCapsuleState.Offline
    paused -> BotStatusCapsuleState.Paused
    waitingCount > 0 -> BotStatusCapsuleState.Waiting(waitingCount)
    activeCount > 0 -> BotStatusCapsuleState.Working(activeCount)
    else -> BotStatusCapsuleState.Idle
}

private val ROLE_HEADING_PREFIX_REGEX = Regex("^#{1,6}\\s+")
private val ROLE_BULLET_PREFIX_REGEX = Regex("^[-*+]\\s+")
private val ROLE_SENTENCE_END_REGEX = Regex("(?:[.!?](?:\\s|$)|[。！？])")

/**
 * Extracts a concise first sentence from `ROLE.md` for the Bot A·V profile header and
 * the Role summary row in Bot Settings (matching iOS `BotDisplay.roleFirstSentence`).
 */
fun extractRoleFirstSentence(
    roleMarkdown: String,
    botName: String = "",
    fallbackDescription: String = "",
): String {
    val lowerName = botName.trim().lowercase(Locale.ROOT)
    for (raw in roleMarkdown.lineSequence()) {
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) continue
        if (trimmed.startsWith("#")) {
            val headingBody = trimmed.replace(ROLE_HEADING_PREFIX_REGEX, "").trim()
            val lower = headingBody.lowercase(Locale.ROOT)
            if (lower == "role" || lower == "delivery" || (lowerName.isNotEmpty() && lower == lowerName)) {
                continue
            }
            if (headingBody.isNotEmpty()) return extractFirstSentence(headingBody)
            continue
        }
        val cleaned = trimmed
            .replace(ROLE_BULLET_PREFIX_REGEX, "")
            .replace("**", "")
            .replace("`", "")
            .trim()
        if (cleaned.isNotEmpty()) {
            return extractFirstSentence(cleaned)
        }
    }
    return fallbackDescription.trim()
}

private fun extractFirstSentence(text: String): String {
    val match = ROLE_SENTENCE_END_REGEX.find(text)
    if (match != null) {
        val sentence = text.substring(0, match.range.last + 1).trim()
        if (sentence.isNotEmpty()) return sentence
    }
    return text
}

/**
 * 4 Bot v3 instant-save tabs inside BotSettingsScreen (aligned with iOS `BotSettingsView.swift` & Desktop):
 * Brain / Access / Triggers / System.
 * Deserializer preserves backward compatibility with legacy 5-tab names (`Role`, `Resources`, `Collab`, `Entries`, `Advanced`).
 */
@Serializable(with = BotSettingsTabSerializer::class)
enum class BotSettingsTab {
    Brain,
    Access,
    Triggers,
    System,
    ;

    fun localizedTitle(): String = when (this) {
        Brain -> KettuStrings.t("Brain")
        Access -> KettuStrings.t("Access")
        Triggers -> KettuStrings.t("Triggers")
        System -> KettuStrings.t("System (Bot settings)")
    }

    companion object {
        /** Maps both Bot v3 tab names and legacy 5-tab names cleanly. */
        fun fromName(raw: String?): BotSettingsTab = when (raw?.trim()?.lowercase(Locale.ROOT)) {
            "brain", "role" -> Brain
            "access", "resources" -> Access
            "triggers", "entries", "collab" -> Triggers
            "system", "advanced" -> System
            else -> Brain
        }
    }
}

private object BotSettingsTabSerializer : KSerializer<BotSettingsTab> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotSettingsTab", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotSettingsTab) =
        encoder.encodeString(value.name)

    override fun deserialize(decoder: Decoder): BotSettingsTab =
        BotSettingsTab.fromName(decoder.decodeString())
}

/** Prefill payload forwarded when tapping "Edit first" on a `bot_change` create card. */
@Serializable
data class NewBotPrefill(
    val name: String = "",
    val handle: String = "",
    val description: String = "",
    val avatar: BotAvatar? = null,
    val agentId: String? = null,
    val model: String? = null,
    val effort: String? = null,
    val defaultChatLevel: BotGrantLevel? = null,
    val roleMarkdown: String = "",
    val grants: List<BotGrant> = emptyList(),
    val changeRequestId: String? = null,
    val changeSessionId: String? = null,
)

/** Shared Bot v2 localized copy, status labels, timestamps, and formatting helpers. */
object BotV2Labels {

    fun grantLevelLabel(level: BotGrantLevel): String = when (level) {
        BotGrantLevel.READ -> KettuStrings.t("Read")
        BotGrantLevel.WRITE -> KettuStrings.t("Write")
        BotGrantLevel.COMMANDS -> KettuStrings.t("Commands")
        BotGrantLevel.FULL -> KettuStrings.t("Full access")
    }

    fun grantLevelSummary(level: BotGrantLevel): String = when (level) {
        BotGrantLevel.READ -> KettuStrings.t("Inspect files and git status without editing.")
        BotGrantLevel.WRITE -> KettuStrings.t("Read and edit files; asks before running commands.")
        BotGrantLevel.COMMANDS -> KettuStrings.t("Edit files and run safe commands; asks before risky actions.")
        BotGrantLevel.FULL -> KettuStrings.t("Full autonomy in this scope without asking each step.")
    }

    fun sshLevelLabel(level: BotSshGrantLevel): String = when (level) {
        BotSshGrantLevel.READ -> KettuStrings.t("Read")
        BotSshGrantLevel.EXEC -> KettuStrings.t("Exec")
    }

    fun sshLevelSummary(level: BotSshGrantLevel): String = when (level) {
        BotSshGrantLevel.READ -> KettuStrings.t("Inspect files and read-only diagnostics on this server.")
        BotSshGrantLevel.EXEC -> KettuStrings.t("Run remote commands over SSH on this server.")
    }

    fun requestStatusLabel(status: BotRequestStatus): String = when (status) {
        BotRequestStatus.Received -> KettuStrings.t("Received")
        BotRequestStatus.Queued -> KettuStrings.t("Queued")
        BotRequestStatus.WaitingHost -> KettuStrings.t("Waiting for computer")
        BotRequestStatus.Running -> KettuStrings.t("Running")
        BotRequestStatus.WaitingUser -> KettuStrings.t("Needs you")
        BotRequestStatus.ApprovalTimeout -> KettuStrings.t("Timed out")
        BotRequestStatus.Delivered -> KettuStrings.t("Done")
        BotRequestStatus.Failed -> KettuStrings.t("Failed")
        BotRequestStatus.Cancelled -> KettuStrings.t("Cancelled")
        BotRequestStatus.Expired -> KettuStrings.t("Expired")
        is BotRequestStatus.Other -> status.value
    }

    fun notDoneCategoryLabel(category: BotNotDoneCategory): String = when (category) {
        BotNotDoneCategory.USAGE_LIMIT -> KettuStrings.t("Usage limit")
        BotNotDoneCategory.WORKTREE -> KettuStrings.t("Worktree")
        BotNotDoneCategory.AUTH -> KettuStrings.t("Auth")
        BotNotDoneCategory.API -> KettuStrings.t("API error")
        BotNotDoneCategory.TIMEOUT -> KettuStrings.t("Timed out")
        BotNotDoneCategory.EXPIRED -> KettuStrings.t("Expired")
        BotNotDoneCategory.FAILED -> KettuStrings.t("Failed")
    }

    fun deliveryActionLabel(action: BotDeliveryAction): String = when (action) {
        BotDeliveryAction.PUSH_PR -> KettuStrings.t("Push & open PR")
        BotDeliveryAction.MERGE -> KettuStrings.t("Merge")
        BotDeliveryAction.DISCARD -> KettuStrings.t("Discard")
        BotDeliveryAction.HOLD -> KettuStrings.t("Hold")
        BotDeliveryAction.CONTINUE -> KettuStrings.t("Continue")
    }

    fun deliveryChoiceLabel(choice: BotDeliveryChoice): String = when (choice) {
        BotDeliveryChoice.PUSH_PR -> KettuStrings.t("Push & open PR")
        BotDeliveryChoice.MERGE -> KettuStrings.t("Merge")
        BotDeliveryChoice.DISCARD -> KettuStrings.t("Discard")
    }

    fun deliveryStepKindLabel(kind: BotDeliveryStepKind): String = when (kind) {
        BotDeliveryStepKind.PUSH -> KettuStrings.t("Push branch")
        BotDeliveryStepKind.PR -> KettuStrings.t("Open PR")
        BotDeliveryStepKind.CI -> KettuStrings.t("CI checks")
        BotDeliveryStepKind.MERGE -> KettuStrings.t("Merge")
        BotDeliveryStepKind.CLEANUP -> KettuStrings.t("Clean up worktree")
    }

    fun deliveryStepStateLabel(state: BotDeliveryStepState): String = when (state) {
        BotDeliveryStepState.TODO -> KettuStrings.t("Pending")
        BotDeliveryStepState.RUNNING -> KettuStrings.t("Running")
        BotDeliveryStepState.DONE -> KettuStrings.t("Done")
        BotDeliveryStepState.FAILED -> KettuStrings.t("Failed")
    }

    fun deliveryHeadline(delivery: BotDelivery): String = when {
        delivery.empty == true -> KettuStrings.t("No code changes")
        delivery.isPassed -> KettuStrings.t("Continued in chat")
        delivery.triaging == true -> KettuStrings.t("Delivering…")
        delivery.isUnfinished -> KettuStrings.t("Stopped with changes")
        delivery.awaitsChoice -> KettuStrings.t("Ready to deliver")
        delivery.held == true -> KettuStrings.t("Held")
        delivery.steps.any { it.state == BotDeliveryStepState.FAILED } -> KettuStrings.t("Delivery failed")
        delivery.steps.any { it.state == BotDeliveryStepState.RUNNING } -> KettuStrings.t("Delivering…")
        delivery.choice == BotDeliveryChoice.DISCARD -> KettuStrings.t("Discarded")
        delivery.choice == BotDeliveryChoice.MERGE -> KettuStrings.t("Merged")
        delivery.choice == BotDeliveryChoice.PUSH_PR -> KettuStrings.t("PR opened")
        delivery.cleanedAt != null -> KettuStrings.t("Delivered")
        else -> KettuStrings.t("Delivered")
    }

    fun exampleTitle(spec: BotExampleSpec): String = when (spec.id) {
        "dev-manager" -> KettuStrings.t("Dev Manager")
        "pr-reviewer" -> KettuStrings.t("PR Reviewer")
        "ci-oncall" -> KettuStrings.t("CI On-Call")
        else -> spec.defaultHandle
    }

    fun exampleSubtitle(spec: BotExampleSpec): String = when (spec.id) {
        "dev-manager" -> KettuStrings.t("Coordinate tasks, review progress, and keep branches moving across projects.")
        "pr-reviewer" -> KettuStrings.t("Inspect pull requests, catch regressions, and report concrete findings.")
        "ci-oncall" -> KettuStrings.t("Watch failing builds and webhook alerts, diagnose causes, and propose fixes.")
        else -> ""
    }

    fun exampleRoleMarkdown(spec: BotExampleSpec): String = when (spec.id) {
        "dev-manager" -> """
            # Role
            Coordinate engineering work across authorized projects. Break requests into focused tasks, verify tests before delivering, and summarize progress concisely.

            ## Delivery
            - Create a branch per task and verify build and tests before reporting back.
            - Ask before merging or pushing to protected branches.
        """.trimIndent()
        "pr-reviewer" -> """
            # Role
            Review pull requests and diffs for correctness, regressions, edge cases, and maintainability.

            ## Guidelines
            - Prioritize concrete findings with file and line references.
            - Stay read-only unless explicitly asked to apply a fix.
        """.trimIndent()
        "ci-oncall" -> """
            # Role
            Investigate failing builds, test regressions, and webhook alerts.

            ## Guidelines
            - Reproduce failures first and isolate root cause before proposing a minimal fix.
            - Report clear impact and verification steps.
        """.trimIndent()
        else -> ""
    }

    fun grantTitle(grant: BotGrant): String = when (grant) {
        is BotGrant.Project -> grant.displayName
        is BotGrant.Folder -> grant.displayName
        is BotGrant.Computer -> KettuStrings.t("Whole computer")
        is BotGrant.Ssh -> grant.displayName
        is BotGrant.McpTool -> grant.displayName
    }

    fun grantSubtitle(grant: BotGrant, fallbackHostName: String? = null): String = when (grant) {
        is BotGrant.Project -> listOfNotNull(grant.hostName ?: fallbackHostName, shortenGrantPath(grant.path)).joinToString(" · ")
        is BotGrant.Folder -> listOfNotNull(grant.hostName ?: fallbackHostName, shortenGrantPath(grant.path)).joinToString(" · ")
        is BotGrant.Computer -> grant.hostName ?: fallbackHostName ?: grant.hostId.orEmpty()
        is BotGrant.Ssh -> KettuStrings.t("Managed SSH server")
        is BotGrant.McpTool -> KettuStrings.t("Always allowed for this Bot")
    }

    fun grantKindIcon(grant: BotGrant): KettuIcon = when (grant) {
        is BotGrant.Project -> KettuIcon.Branch
        is BotGrant.Folder -> KettuIcon.Folder
        is BotGrant.Computer -> KettuIcon.Computer
        is BotGrant.Ssh -> KettuIcon.Server
        is BotGrant.McpTool -> KettuIcon.Wrench
    }

    fun webhookAuthModeLabel(mode: BotWebhookAuthMode): String = when (mode) {
        BotWebhookAuthMode.SIGNATURE -> KettuStrings.t("HMAC signature")
        BotWebhookAuthMode.TOKEN -> KettuStrings.t("Static token")
        BotWebhookAuthMode.NONE -> KettuStrings.t("No auth (URL only)")
    }

    fun webhookAuthModeShortLabel(mode: BotWebhookAuthMode): String = when (mode) {
        BotWebhookAuthMode.SIGNATURE -> KettuStrings.t("HMAC")
        BotWebhookAuthMode.TOKEN -> KettuStrings.t("Token")
        BotWebhookAuthMode.NONE -> KettuStrings.t("No auth")
    }

    fun webhookAuthModeDescription(mode: BotWebhookAuthMode): String = when (mode) {
        BotWebhookAuthMode.SIGNATURE ->
            KettuStrings.t("Requires Kettu HMAC-SHA256 timestamp signature, GitHub X-Hub-Signature-256, or Gitee signature.")
        BotWebhookAuthMode.TOKEN ->
            KettuStrings.t("Accepts X-Codeup-Token, X-Projex-Signature, X-Gitlab-Token, X-Gitee-Token, Authorization: Bearer, a custom header, or ?token= / ?secret= (also compatible with HMAC).")
        BotWebhookAuthMode.NONE ->
            KettuStrings.t("Accepts requests without signature or secret verification. Anyone with this URL can trigger this Bot.")
    }

    fun shortenGrantPath(path: String): String {
        val parts = path.trimEnd('/', '\\').split('/', '\\').filter { it.isNotEmpty() }
        return if (parts.size <= 2) path else "…/${parts.takeLast(2).joinToString("/")}"
    }

    /** Formats epoch milliseconds as compact relative time (`Just now`, `3m ago`, `2h ago`, `4d ago`). */
    fun formatRelativeTime(timestampMs: Double?, nowMs: Double = System.currentTimeMillis().toDouble()): String {
        if (timestampMs == null || timestampMs <= 0.0) return ""
        val deltaSec = ((nowMs - timestampMs) / 1000.0).toLong().coerceAtLeast(0L)
        return when {
            deltaSec < 45L -> KettuStrings.t("Just now")
            deltaSec < 3600L -> KettuStrings.tf("%lldm ago", (deltaSec / 60L).coerceAtLeast(1L))
            deltaSec < 86400L -> KettuStrings.tf("%lldh ago", deltaSec / 3600L)
            deltaSec < 86400L * 30L -> KettuStrings.tf("%lldd ago", deltaSec / 86400L)
            else -> {
                val zdt = Instant.ofEpochMilli(timestampMs.toLong()).atZone(ZoneId.systemDefault())
                val fmt = if (KettuStrings.isChinese()) {
                    DateTimeFormatter.ofPattern("M月d日", Locale.SIMPLIFIED_CHINESE)
                } else {
                    DateTimeFormatter.ofPattern("MMM d", Locale.US)
                }
                fmt.format(zdt)
            }
        }
    }

    /** Formats epoch milliseconds as a readable date/time string. */
    fun formatDateTime(timestampMs: Double?): String {
        if (timestampMs == null || timestampMs <= 0.0) return ""
        val zdt = Instant.ofEpochMilli(timestampMs.toLong()).atZone(ZoneId.systemDefault())
        val fmt = if (KettuStrings.isChinese()) {
            DateTimeFormatter.ofPattern("M月d日 HH:mm", Locale.SIMPLIFIED_CHINESE)
        } else {
            DateTimeFormatter.ofPattern("MMM d, HH:mm", Locale.US)
        }
        return fmt.format(zdt)
    }

    /** Formats day section headers (`Today`, `Yesterday`, `MMM d`). */
    fun formatDayHeader(dayStartMs: Double, zoneId: ZoneId = ZoneId.systemDefault()): String {
        val date = Instant.ofEpochMilli(dayStartMs.toLong()).atZone(zoneId).toLocalDate()
        val today = Instant.now().atZone(zoneId).toLocalDate()
        return when {
            date == today -> KettuStrings.t("Today")
            date == today.minusDays(1) -> KettuStrings.t("Yesterday")
            else -> {
                val fmt = if (KettuStrings.isChinese()) {
                    DateTimeFormatter.ofPattern("M月d日 EEEE", Locale.SIMPLIFIED_CHINESE)
                } else {
                    DateTimeFormatter.ofPattern("EEE, MMM d", Locale.US)
                }
                fmt.format(date)
            }
        }
    }

    /** Formats a duration in milliseconds (`18s` / `18 秒`, `4m 12s` / `4 分 12 秒`, `1h 20m` / `1 小时 20 分钟`). */
    fun formatDurationMs(durationMs: Double?): String {
        if (durationMs == null || durationMs <= 0.0) return ""
        val secs = (durationMs / 1000.0).toLong().coerceAtLeast(1L)
        val isZh = KettuStrings.isChinese()
        return when {
            secs < 60L -> if (isZh) "${secs} 秒" else "${secs}s"
            secs < 3600L -> if (isZh) "${secs / 60L} 分 ${secs % 60L} 秒" else "${secs / 60L}m ${secs % 60L}s"
            else -> if (isZh) "${secs / 3600L} 小时 ${(secs % 3600L) / 60L} 分钟" else "${secs / 3600L}h ${(secs % 3600L) / 60L}m"
        }
    }

    /** Human-readable byte count (`0 B`, `12.4 KB`, `3.2 MB`). */
    fun formatBytes(bytes: Long): String = when {
        bytes < 1024L -> KettuStrings.tf("%lld B", bytes.coerceAtLeast(0L))
        bytes < 1024L * 1024L -> String.format(Locale.US, "%.1f KB", bytes / 1024.0)
        bytes < 1024L * 1024L * 1024L -> String.format(Locale.US, "%.1f MB", bytes / (1024.0 * 1024.0))
        else -> String.format(Locale.US, "%.2f GB", bytes / (1024.0 * 1024.0 * 1024.0))
    }
}

/** Compact grant level pill matching Bot v2 semantic colors. */
@Composable
fun BotGrantLevelPill(
    level: BotGrantLevel,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val (fg, bg) = when (level) {
        BotGrantLevel.READ -> colors.ink2 to colors.subtle
        BotGrantLevel.WRITE -> colors.info to colors.infoTint
        BotGrantLevel.COMMANDS -> colors.control to colors.controlTint
        BotGrantLevel.FULL -> colors.dangerStrong to colors.dangerTint
    }
    BotMiniTag(text = BotV2Labels.grantLevelLabel(level), fg = fg, bg = bg, modifier = modifier)
}

/** Compact SSH grant level pill (`Read` / `Exec`). */
@Composable
fun BotSshLevelPill(
    level: BotSshGrantLevel,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val (fg, bg) = when (level) {
        BotSshGrantLevel.READ -> colors.ink2 to colors.subtle
        BotSshGrantLevel.EXEC -> colors.att to colors.attTint
    }
    BotMiniTag(text = BotV2Labels.sshLevelLabel(level), fg = fg, bg = bg, modifier = modifier)
}

/** Compact webhook auth mode badge (`HMAC` / `Token` / `No auth`). */
@Composable
fun BotWebhookAuthModePill(
    mode: BotWebhookAuthMode,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val (fg, bg) = when (mode) {
        BotWebhookAuthMode.SIGNATURE -> colors.ink2 to colors.subtle
        BotWebhookAuthMode.TOKEN -> colors.info to colors.infoTint
        BotWebhookAuthMode.NONE -> colors.att to colors.attTint
    }
    BotMiniTag(text = BotV2Labels.webhookAuthModeShortLabel(mode), fg = fg, bg = bg, modifier = modifier)
}

/** Reusable compact pill badge for Bot cards, rows, and headers. */
@Composable
fun BotMiniTag(
    text: String,
    fg: Color,
    bg: Color,
    modifier: Modifier = Modifier,
    border: Color? = null,
) {
    val shape = RoundedCornerShape(7.dp)
    Box(
        modifier = modifier
            .clip(shape)
            .background(bg)
            .then(if (border != null) Modifier.border(0.5.dp, border, shape) else Modifier)
            .padding(horizontal = 7.dp, vertical = 2.5.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = text,
            style = KettuType.tag.copy(fontSize = 11.5.sp, fontWeight = FontWeight.Medium),
            color = fg,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/** Unified empty stage for Bot detail screens (Tasks, Memory, Space, Work Record). */
@Composable
fun BotDetailEmptyStage(
    icon: KettuIcon,
    title: String,
    subtitle: String? = null,
    modifier: Modifier = Modifier,
    action: (@Composable ColumnScope.() -> Unit)? = null,
) {
    val colors = Palette.colors
    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 28.dp, vertical = 48.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Surface(
            modifier = Modifier.size(52.dp),
            shape = CircleShape,
            color = colors.card,
            border = BorderStroke(0.5.dp, colors.line),
        ) {
            Box(contentAlignment = Alignment.Center) {
                KettuIconView(icon = icon, size = 22.dp, tint = colors.ink3)
            }
        }
        Spacer(Modifier.height(2.dp))
        Text(
            text = title,
            style = KettuType.rowTitle.copy(fontSize = 16.sp, fontWeight = FontWeight.SemiBold),
            color = colors.ink,
            textAlign = TextAlign.Center,
        )
        if (!subtitle.isNullOrBlank()) {
            Text(
                text = subtitle,
                style = KettuType.facts.copy(lineHeight = 19.sp),
                color = colors.ink3,
                textAlign = TextAlign.Center,
                modifier = Modifier.widthIn(max = 300.dp),
            )
        }
        if (action != null) {
            Spacer(Modifier.height(4.dp))
            action()
        }
    }
}

/** Deterministic colored icon tile for any dynamically registered channel plugin. */
@Composable
fun BotPluginIconTile(
    label: String,
    size: Dp = 36.dp,
    icon: KettuIcon = KettuIcon.Plug,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val (bg, fg) = pluginTileColors(label, colors.isDark)
    val shape = RoundedCornerShape(size * 0.28f)
    Box(
        modifier = modifier
            .size(size)
            .clip(shape)
            .background(bg)
            .border(0.5.dp, colors.lineSubtle, shape),
        contentAlignment = Alignment.Center,
    ) {
        KettuIconView(icon = icon, size = size * 0.5f, tint = fg)
    }
}

private fun pluginTileColors(seed: String, isDark: Boolean): Pair<Color, Color> {
    val light = listOf(
        Color(0xFFE7F5FE) to Color(0xFF0B6FA4),
        Color(0xFFE6F8F5) to Color(0xFF0E7A6A),
        Color(0xFFF2EEFA) to Color(0xFF5F3DC4),
        Color(0xFFFEF6E4) to Color(0xFF9A6700),
        Color(0xFFEAF5EE) to Color(0xFF256A46),
        Color(0xFFFDECF1) to Color(0xFFB52E56),
    )
    val dark = listOf(
        Color(0xFF172C3A) to Color(0xFF6BC5F8),
        Color(0xFF17312E) to Color(0xFF5EEAD4),
        Color(0xFF2B2638) to Color(0xFFC5B1F8),
        Color(0xFF332917) to Color(0xFFF5C969),
        Color(0xFF1E3128) to Color(0xFF8CD9B2),
        Color(0xFF3A2129) to Color(0xFFF8A1B8),
    )
    val table = if (isDark) dark else light
    val idx = abs(seed.trim().lowercase(Locale.ROOT).hashCode()) % table.size
    return table[idx]
}

/** Grouped form card container aligned with iOS deskForm styling. */
@Composable
fun BotFormSectionCard(
    title: String? = null,
    footer: String? = null,
    modifier: Modifier = Modifier,
    headerTrailing: (@Composable () -> Unit)? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    val colors = Palette.colors
    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        if (!title.isNullOrBlank() || headerTrailing != null) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                if (!title.isNullOrBlank()) {
                    Text(
                        text = title,
                        style = KettuType.section.copy(fontSize = 13.sp, fontWeight = FontWeight.SemiBold),
                        color = colors.ink3,
                    )
                } else {
                    Spacer(Modifier.height(1.dp))
                }
                headerTrailing?.invoke()
            }
        }
        Surface(
            modifier = Modifier.fillMaxWidth(),
            shape = RoundedCornerShape(16.dp),
            color = colors.card,
            border = BorderStroke(0.5.dp, colors.line),
        ) {
            Column(modifier = Modifier.fillMaxWidth(), content = content)
        }
        if (!footer.isNullOrBlank()) {
            Text(
                text = footer,
                style = KettuType.tag.copy(lineHeight = 16.sp),
                color = colors.ink3,
                modifier = Modifier.padding(horizontal = 6.dp),
            )
        }
    }
}
