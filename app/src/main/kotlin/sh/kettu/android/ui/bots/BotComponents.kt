package cn.sparkon.tutti.ui.bots

import androidx.annotation.DrawableRes
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ColorMatrix
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.sparkon.tutti.R
import cn.sparkon.tutti.app.BotSortMode
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuMonoFont
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.ProjectIconMark
import cn.sparkon.tutti.ui.common.TypingDotsCapsule
import sh.kettu.kit.model.BotAvatar
import sh.kettu.kit.model.BotAvatarPalette
import sh.kettu.kit.model.BotAvatarPreset
import sh.kettu.kit.model.BotChangeEntry
import sh.kettu.kit.model.BotChannelConnectionState
import sh.kettu.kit.model.BotChannelView
import sh.kettu.kit.model.BotDispatchEntry
import sh.kettu.kit.model.BotHandoffEntry
import sh.kettu.kit.model.BotRequest
import sh.kettu.kit.model.BotRequestSourceKind
import sh.kettu.kit.model.BotRequestStatus
import sh.kettu.kit.model.BotSessionRef
import sh.kettu.kit.model.BotStatus
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.PinMenuSpec
import sh.kettu.kit.model.PinPlace
import sh.kettu.kit.model.ProjectIcon
import java.util.Locale
import kotlin.math.abs

// ============================================================================
// Reusable Compose components for Kettu Bots (avatars, plugin badges, dispatch cards)
// ============================================================================

/** Fallback drawable resource mapping retained for widget and legacy compatibility. */
@DrawableRes
fun BotAvatarPreset.drawableRes(): Int = when (animalName) {
    "owl" -> R.drawable.bot_avatar_owl
    "penguin" -> R.drawable.bot_avatar_penguin
    "bear" -> R.drawable.bot_avatar_bear
    "rabbit" -> R.drawable.bot_avatar_rabbit
    "lion" -> R.drawable.bot_avatar_shiba
    "elephant" -> R.drawable.bot_avatar_cat
    "whale" -> R.drawable.bot_avatar_koala
    "fox" -> R.drawable.bot_avatar_fox
    else -> R.drawable.app_icon_preview_kettu
}

/**
 * Squircle Bot avatar rendering one of the 12 programmatic flat origami animals,
 * a monogram tile, an uploaded custom photo (`bots.readAvatar`) with crop support, or the
 * still image of an avatar from a pack,
 * plus optional status dot overlay and top-right private lock badge.
 */
@Composable
fun BotAvatarView(
    avatar: BotAvatar,
    name: String,
    size: Dp,
    modifier: Modifier = Modifier,
    botId: String? = null,
    host: HostModel? = null,
    status: BotStatus? = null,
    showStatusDot: Boolean = false,
    unread: Boolean = false,
    isPrivate: Boolean = false,
    offline: Boolean = false,
    ground: Color = Palette.colors.app,
    showReadyDot: Boolean = false,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(size * 0.265f)

    val customBitmap = if (host != null && botId != null && avatar.imageFile != null) {
        rememberBotAvatarImage(host, botId, avatar)
    } else {
        null
    }

    Box(modifier = modifier.size(size)) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .clip(shape)
                .alpha(if (offline) 0.72f else 1f)
                .border(0.5.dp, colors.line, shape),
            contentAlignment = Alignment.Center,
        ) {
            when (avatar) {
                is BotAvatar.Preset -> {
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .background(avatar.palette.tileBackground(colors.isDark)),
                        contentAlignment = Alignment.Center,
                    ) {
                        BotOrigamiFigureView(
                            preset = avatar.preset,
                            palette = avatar.palette,
                            status = status,
                            unread = unread,
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                }

                is BotAvatar.Monogram -> {
                    val text = avatar.text.trim().take(2).uppercase(Locale.ROOT)
                        .ifEmpty { name.trim().take(1).uppercase(Locale.ROOT).ifEmpty { "B" } }
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .background(avatar.palette.tileBackground(colors.isDark)),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            text = text,
                            fontSize = (size.value * (if (text.length > 1) 0.36f else 0.44f)).sp,
                            fontWeight = FontWeight.Bold,
                            color = avatar.palette.ink(colors.isDark),
                            maxLines = 1,
                        )
                    }
                }

                is BotAvatar.Image -> {
                    val bmp = customBitmap
                    if (bmp != null) {
                        val crop = avatar.crop
                        val desatFilter = if (offline) {
                            ColorFilter.colorMatrix(ColorMatrix().apply { setToSaturation(0.25f) })
                        } else {
                            null
                        }
                        Image(
                            bitmap = bmp,
                            contentDescription = name,
                            contentScale = ContentScale.Crop,
                            colorFilter = desatFilter,
                            modifier = Modifier
                                .fillMaxSize()
                                .graphicsLayer {
                                    if (crop != null) {
                                        val s = crop.scale.toFloat().coerceIn(1f, 4f)
                                        scaleX = s
                                        scaleY = s
                                        translationX = crop.x.toFloat() * this.size.width
                                        translationY = crop.y.toFloat() * this.size.height
                                    }
                                },
                        )
                    } else {
                        AvatarInitial(name, BotAvatarPalette.SLATE, size)
                    }
                }

                is BotAvatar.Pack -> {
                    val bmp = customBitmap
                    if (bmp != null) {
                        Image(
                            bitmap = bmp,
                            contentDescription = name,
                            contentScale = ContentScale.Crop,
                            colorFilter = if (offline) {
                                ColorFilter.colorMatrix(ColorMatrix().apply { setToSaturation(0.25f) })
                            } else {
                                null
                            },
                            modifier = Modifier
                                .fillMaxSize()
                                .background(avatar.tilePalette.tileBackground(colors.isDark)),
                        )
                    } else {
                        AvatarInitial(name, avatar.tilePalette, size)
                    }
                }

                is BotAvatar.Unknown -> AvatarInitial(name, BotAvatarPalette.SLATE, size)
            }
        }

        val dotColor: Color? = when {
            !showStatusDot -> null
            offline -> colors.disabled
            status == BotStatus.NEEDS_YOU -> colors.attDot
            status == BotStatus.RUNNING -> colors.online
            status == BotStatus.PAUSED -> colors.disabled
            status == BotStatus.IDLE && unread -> colors.control
            status == BotStatus.IDLE && showReadyDot -> colors.online
            status == null && unread -> colors.control
            else -> null
        }

        if (dotColor != null) {
            val dotSize = (size.value * 0.24f).coerceIn(8f, 11f).dp
            val dotOffset = (size.value * 0.045f).coerceAtLeast(1.5f).dp
            Box(
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .offset(x = dotOffset, y = dotOffset)
                    .clip(CircleShape)
                    .background(ground)
                    .padding(2.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(dotSize)
                        .clip(CircleShape)
                        .background(dotColor),
                )
            }
        }

        if (isPrivate && size >= 28.dp) {
            val badgeSize = (size.value * 0.34f).coerceIn(14f, 18f).dp
            val badgeOffset = (size.value * 0.06f).coerceAtLeast(2f).dp
            Box(
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .offset(x = badgeOffset, y = -badgeOffset)
                    .size(badgeSize)
                    .clip(CircleShape)
                    .background(ground)
                    .padding(1.5.dp)
                    .clip(CircleShape)
                    .background(colors.ink3.copy(alpha = 0.16f)),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(
                    icon = KettuIcon.Lock,
                    size = badgeSize * 0.52f,
                    tint = colors.ink2,
                )
            }
        }
    }
}

/** The Bot's first letter, for an avatar whose image is not here yet or whose kind is unknown. */
@Composable
private fun AvatarInitial(name: String, palette: BotAvatarPalette, size: Dp) {
    val isDark = Palette.colors.isDark
    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(palette.tileBackground(isDark)),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = name.trim().take(1).uppercase(Locale.ROOT).ifEmpty { "B" },
            fontSize = (size.value * 0.44f).sp,
            fontWeight = FontWeight.Bold,
            color = palette.ink(isDark),
        )
    }
}

// ============================================================================
// Dynamic plugin channel pills & request source tags (D10, zero hardcoded platforms)
// ============================================================================

/** Deterministically maps any plugin-provided label to a muted accessible pill tone. */
private fun dynamicChannelColors(seed: String, isDark: Boolean): Pair<Color, Color> {
    val lightPalette = listOf(
        Color(0xFFE7F5FE) to Color(0xFF0B6FA4),
        Color(0xFFE6F8F5) to Color(0xFF0E7A6A),
        Color(0xFFF2EEFA) to Color(0xFF5F3DC4),
        Color(0xFFFEF6E4) to Color(0xFF9A6700),
        Color(0xFFEAF5EE) to Color(0xFF256A46),
        Color(0xFFFDECF1) to Color(0xFFB52E56),
    )
    val darkPalette = listOf(
        Color(0xFF172C3A) to Color(0xFF6BC5F8),
        Color(0xFF17312E) to Color(0xFF5EEAD4),
        Color(0xFF2B2638) to Color(0xFFC5B1F8),
        Color(0xFF332917) to Color(0xFFF5C969),
        Color(0xFF1E3128) to Color(0xFF8CD9B2),
        Color(0xFF3A2129) to Color(0xFFF8A1B8),
    )
    val table = if (isDark) darkPalette else lightPalette
    val index = abs(seed.trim().lowercase(Locale.ROOT).hashCode()) % table.size
    return table[index]
}

/** Short localized label for a Bot request source kind (D10). */
fun botSourceShortLabel(kind: BotRequestSourceKind, label: String? = null): String {
    val cleanLabel = label?.trim()?.takeIf { it.isNotEmpty() }
    return when (kind) {
        BotRequestSourceKind.Channel -> cleanLabel ?: KettuStrings.t("Channel")
        BotRequestSourceKind.Routine -> KettuStrings.t("Routine")
        BotRequestSourceKind.Webhook -> cleanLabel ?: KettuStrings.t("Webhook")
        BotRequestSourceKind.Main -> KettuStrings.t("Main")
        BotRequestSourceKind.Mention -> "@Bot"
        BotRequestSourceKind.Handoff -> KettuStrings.t("Handoff")
        is BotRequestSourceKind.Other -> cleanLabel ?: kind.value
    }
}

/** Resolves the best external source badge label for a Bot session using its ref and request ledger. */
fun resolveBotSessionSourceLabel(
    ref: BotSessionRef,
    requests: List<BotRequest>,
): String? {
    ref.badgeLabel?.let { return it }
    val reqId = ref.requestId ?: return null
    val match = requests.firstOrNull { it.id == reqId } ?: return null
    return match.source.badgeLabel ?: match.source.senderLabel?.takeIf { it.isNotBlank() }
}

/** Compact pill showing an installed plugin Bot channel's shortLabel and optional live state dot. */
@Composable
fun BotChannelPill(
    shortLabel: String,
    connectionState: BotChannelConnectionState? = null,
    showStateDot: Boolean = false,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val label = shortLabel.trim().ifEmpty { KettuStrings.t("Channel") }
    val (bg, fg) = dynamicChannelColors(label, colors.isDark)

    Row(
        modifier = modifier
            .clip(RoundedCornerShape(5.dp))
            .background(bg)
            .padding(horizontal = 5.dp, vertical = 1.5.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(3.dp),
    ) {
        if (showStateDot && connectionState != null) {
            val dotColor = when (connectionState) {
                BotChannelConnectionState.CONNECTED -> colors.online
                BotChannelConnectionState.CONNECTING,
                BotChannelConnectionState.RECONNECTING,
                -> colors.warning
                BotChannelConnectionState.ERROR -> colors.dangerStrong
                BotChannelConnectionState.OFF -> colors.faint
            }
            Box(
                modifier = Modifier
                    .size(5.dp)
                    .clip(CircleShape)
                    .background(dotColor),
            )
        }
        Text(
            text = label,
            style = KettuType.tag.copy(fontSize = 10.sp, fontWeight = FontWeight.SemiBold),
            color = fg,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/** Compact source badge rendered on dispatch cards, work rows, and Needs-you approvals (D10). */
@Composable
fun BotSourceTag(
    kind: BotRequestSourceKind,
    label: String? = null,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val text = botSourceShortLabel(kind, label)
    val (bg, fg) = when (kind) {
        BotRequestSourceKind.Channel -> dynamicChannelColors(text, colors.isDark)
        BotRequestSourceKind.Routine -> if (colors.isDark) {
            Color(0xFF332917) to Color(0xFFF5C969)
        } else {
            Color(0xFFFEF6E4) to Color(0xFF9A6700)
        }
        else -> colors.subtle to colors.ink2
    }

    Box(
        modifier = modifier
            .clip(RoundedCornerShape(5.dp))
            .background(bg)
            .padding(horizontal = 5.dp, vertical = 1.5.dp),
    ) {
        Text(
            text = text,
            style = KettuType.tag.copy(fontSize = 10.sp, fontWeight = FontWeight.SemiBold),
            color = fg,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/** Small Bot attribution badge shown on archived bot_work rows and Needs-you approval headers. */
@Composable
fun BotWorkAttributionChip(
    ref: BotSessionRef,
    sourceBadgeLabel: String? = null,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val handleText = ref.botHandle?.takeIf { it.isNotBlank() }?.let { "@$it" }
        ?: ref.botName?.takeIf { it.isNotBlank() }
        ?: KettuStrings.t("Bot")

    Row(
        modifier = modifier,
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Row(
            modifier = Modifier
                .clip(RoundedCornerShape(5.dp))
                .background(colors.primaryBg)
                .padding(horizontal = 5.dp, vertical = 1.5.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(3.dp),
        ) {
            KettuIconView(icon = KettuIcon.Bot, size = 10.dp, tint = colors.primaryInk)
            Text(
                text = handleText,
                style = KettuType.tag.copy(fontSize = 10.sp, fontWeight = FontWeight.SemiBold),
                color = colors.primaryInk,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        ref.sourceKind?.takeIf { it.isExternal }?.let { source ->
            BotSourceTag(kind = source, label = sourceBadgeLabel ?: ref.badgeLabel)
        }
    }
}

/**
 * Resolves installed plugin channels bound to a Bot (explicitly enabled in `bot.channels`
 * or routing to this Bot as `config.defaultBotId` while enabled on the host).
 */
fun resolvedBotChannels(
    bot: BotView,
    hostChannels: List<BotChannelView>,
): List<BotChannelView> {
    val enabledKeys = bot.enabledChannelKeys
    return hostChannels.filter { ch ->
        ch.channelKey in enabledKeys ||
            (ch.config.enabled && ch.config.defaultBotId == bot.id)
    }
}

// ============================================================================
// Thread entry cards: BotDispatchCard, BotHandoffRow, BotChangeTimelineCard
// ============================================================================

/** Localized status label and semantic colors for a Bot dispatch status. */
@Composable
fun botRequestStatusColors(status: BotRequestStatus): Triple<String, Color, Color> {
    val colors = Palette.colors
    return when (status) {
        BotRequestStatus.WaitingUser -> Triple(KettuStrings.t("Needs approval"), colors.attTint, colors.att)
        BotRequestStatus.Running -> Triple(KettuStrings.t("Running"), colors.primaryBg, colors.primaryInk)
        BotRequestStatus.Received,
        BotRequestStatus.Queued,
        -> Triple(KettuStrings.t("Queued"), colors.subtle, colors.ink2)
        BotRequestStatus.WaitingHost -> Triple(KettuStrings.t("Waiting host"), colors.warningTint, colors.warning)
        BotRequestStatus.ApprovalTimeout -> Triple(KettuStrings.t("Approval timed out"), colors.warningTint, colors.warning)
        BotRequestStatus.Delivered -> Triple(KettuStrings.t("Done"), colors.successTint, colors.success)
        BotRequestStatus.Failed -> Triple(KettuStrings.t("Failed"), colors.dangerTint, colors.danger)
        BotRequestStatus.Cancelled -> Triple(KettuStrings.t("Cancelled"), colors.subtle, colors.ink3)
        BotRequestStatus.Expired -> Triple(KettuStrings.t("Expired"), colors.subtle, colors.ink3)
        is BotRequestStatus.Other -> Triple(status.value, colors.subtle, colors.ink2)
    }
}

/**
 * Compact 2-line Dispatch Card inside a Bot's main thread showing dynamic source badge, title,
 * status pill, target host + project + agent metadata, tap-to-open, and detach/retry/cancel actions.
 */
@Composable
fun BotDispatchCard(
    entry: BotDispatchEntry,
    onOpenSession: (() -> Unit)?,
    projectIcon: ProjectIcon? = null,
    onDetachSession: (() -> Unit)? = null,
    onRetry: (() -> Unit)? = null,
    onCancel: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val isWaiting = entry.status == BotRequestStatus.WaitingUser
    val shape = RoundedCornerShape(14.dp)
    val borderColor = if (isWaiting) colors.attRing else colors.line
    val (statusLabel, statusBg, statusFg) = botRequestStatusColors(entry.status)
    var menuOpen by remember { mutableStateOf(false) }

    val hasMenuActions = (entry.sessionId != null && onDetachSession != null) ||
        ((entry.status == BotRequestStatus.WaitingHost || entry.status == BotRequestStatus.Failed) && onRetry != null) ||
        (entry.status.isWorking && onCancel != null)

    Surface(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp)
            .clip(shape)
            .then(
                if (onOpenSession != null && entry.sessionId != null) {
                    Modifier.clickable(onClick = onOpenSession)
                } else {
                    Modifier
                },
            ),
        shape = shape,
        color = colors.card,
        border = BorderStroke(if (isWaiting) 1.dp else 0.5.dp, borderColor),
        shadowElevation = if (isWaiting) 2.dp else 0.dp,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(5.dp),
        ) {
            // Line 1: Source badge + title + status pill + optional overflow menu
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                entry.sourceKind?.let { src ->
                    if (src.isExternal || src == BotRequestSourceKind.Handoff || src == BotRequestSourceKind.Mention) {
                        BotSourceTag(kind = src, label = entry.sourceLabel)
                    }
                }
                Text(
                    text = entry.title.ifBlank { entry.projectName.ifBlank { KettuStrings.t("Dispatched task") } },
                    style = KettuType.rowTitle.copy(fontSize = 14.sp, fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                Box(
                    modifier = Modifier
                        .clip(RoundedCornerShape(999.dp))
                        .background(statusBg)
                        .padding(horizontal = 7.dp, vertical = 2.dp),
                ) {
                    Text(
                        text = statusLabel,
                        style = KettuType.tag.copy(fontSize = 10.5.sp, fontWeight = FontWeight.SemiBold),
                        color = statusFg,
                        maxLines = 1,
                    )
                }
                if (hasMenuActions) {
                    Box {
                        Box(
                            modifier = Modifier
                                .size(24.dp)
                                .clip(CircleShape)
                                .clickable { menuOpen = true },
                            contentAlignment = Alignment.Center,
                        ) {
                            KettuIconView(icon = KettuIcon.More, size = 14.dp, tint = colors.ink3)
                        }
                        DropdownMenu(
                            expanded = menuOpen,
                            onDismissRequest = { menuOpen = false },
                        ) {
                            if (entry.sessionId != null && onOpenSession != null) {
                                DropdownMenuItem(
                                    text = { Text(KettuStrings.t("Open session"), style = KettuType.body, color = colors.ink) },
                                    leadingIcon = { KettuIconView(KettuIcon.External, size = 16.dp, tint = colors.ink2) },
                                    onClick = {
                                        menuOpen = false
                                        onOpenSession()
                                    },
                                )
                            }
                            if (entry.sessionId != null && onDetachSession != null) {
                                DropdownMenuItem(
                                    text = { Text(KettuStrings.t("Detach to session"), style = KettuType.body, color = colors.ink) },
                                    leadingIcon = { KettuIconView(KettuIcon.Unlink, size = 16.dp, tint = colors.ink2) },
                                    onClick = {
                                        menuOpen = false
                                        onDetachSession()
                                    },
                                )
                            }
                            if ((entry.status == BotRequestStatus.WaitingHost || entry.status == BotRequestStatus.Failed) && onRetry != null) {
                                DropdownMenuItem(
                                    text = { Text(KettuStrings.t("Retry"), style = KettuType.body, color = colors.control) },
                                    leadingIcon = { KettuIconView(KettuIcon.Refresh, size = 16.dp, tint = colors.control) },
                                    onClick = {
                                        menuOpen = false
                                        onRetry()
                                    },
                                )
                            }
                            if (entry.status.isWorking && onCancel != null) {
                                DropdownMenuItem(
                                    text = { Text(KettuStrings.t("Cancel"), style = KettuType.body, color = colors.dangerStrong) },
                                    leadingIcon = { KettuIconView(KettuIcon.Close, size = 16.dp, tint = colors.dangerStrong) },
                                    onClick = {
                                        menuOpen = false
                                        onCancel()
                                    },
                                )
                            }
                        }
                    }
                }
            }

            // Line 2: Host + project + agent + replied/open indicator
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                HostSystemIcon(system = entry.targetPlatform, size = 12.dp, tint = colors.ink3)
                Text(
                    text = entry.targetHostName.ifBlank { KettuStrings.t("This computer") },
                    style = KettuType.tag,
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                val project = entry.projectName.ifBlank { entry.projectPath.substringAfterLast('/') }
                if (project.isNotBlank()) {
                    Text("·", style = KettuType.tag, color = colors.faint)
                    ProjectIconMark(
                        icon = projectIcon,
                        size = 12.dp,
                        defaultTint = colors.ink3,
                        iconDefaultTint = colors.ink3,
                    )
                    Text(
                        text = project,
                        style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                        color = colors.ink2,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false),
                    )
                }
                Text("·", style = KettuType.tag, color = colors.faint)
                AgentMark(agentId = entry.agentId, size = 13.dp)
                if (entry.repliedAt != null) {
                    Text("·", style = KettuType.tag, color = colors.faint)
                    Text(
                        text = KettuStrings.t("Replied"),
                        style = KettuType.tag,
                        color = colors.success,
                        maxLines = 1,
                    )
                }
                Spacer(Modifier.weight(1f))
                if (entry.sessionId != null && onOpenSession != null) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(2.dp),
                    ) {
                        Text(
                            text = KettuStrings.t("Open"),
                            style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                            color = colors.control,
                        )
                        KettuIconView(icon = KettuIcon.ChevronRight, size = 12.dp, tint = colors.control)
                    }
                }
            }

            // Optional brief error or summary note
            val noteText = entry.error?.takeIf { it.isNotBlank() } ?: entry.summary?.takeIf { it.isNotBlank() }
            if (noteText != null) {
                if (!entry.error.isNullOrBlank()) {
                    SelectionContainer {
                        Text(
                            text = noteText,
                            style = KettuType.tag,
                            color = colors.danger,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                } else {
                    Text(
                        text = noteText,
                        style = KettuType.tag,
                        color = colors.ink3,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
    }
}

/** Inline row inside a regular session showing an @Bot handoff and its summary. */
@Composable
fun BotHandoffRow(
    entry: BotHandoffEntry,
    onOpenBot: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(12.dp)
    val (statusLabel, statusTint) = when (entry.status) {
        BotHandoffEntry.Status.SENT -> KettuStrings.t("Sent") to colors.primaryInk
        BotHandoffEntry.Status.COMPLETED -> KettuStrings.t("Done") to colors.success
        BotHandoffEntry.Status.FAILED -> KettuStrings.t("Failed") to colors.danger
    }

    Row(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp)
            .clip(shape)
            .background(colors.subtle)
            .border(0.5.dp, colors.line, shape)
            .then(if (onOpenBot != null) Modifier.clickable(onClick = onOpenBot) else Modifier)
            .padding(horizontal = 12.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(
            modifier = Modifier
                .size(26.dp)
                .clip(RoundedCornerShape(percent = 26))
                .background(colors.primaryBg),
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(icon = KettuIcon.Bot, size = 14.dp, tint = colors.primaryInk)
        }
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(
                    text = entry.botName.ifBlank { "@${entry.botHandle}" },
                    style = KettuType.buttonSmall.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (entry.botHandle.isNotBlank()) {
                    Text(
                        text = "@${entry.botHandle}",
                        style = KettuType.tag,
                        color = colors.ink3,
                    )
                }
                Spacer(Modifier.weight(1f))
                Text(
                    text = statusLabel,
                    style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                    color = statusTint,
                )
            }
            val body = entry.summary?.takeIf { it.isNotBlank() } ?: entry.prompt
            if (body.isNotBlank()) {
                Text(
                    text = body,
                    style = KettuType.facts,
                    color = colors.ink2,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        if (onOpenBot != null) {
            KettuIconView(icon = KettuIcon.ChevronRight, size = 14.dp, tint = colors.faint)
        }
    }
}

/** Timeline receipt or waiting indicator for a Bot self-management confirmation card. */
@Composable
fun BotChangeTimelineCard(
    entry: BotChangeEntry,
    onJumpToPending: (() -> Unit)? = null,
    onEditFirst: ((NewBotPrefill) -> Unit)? = null,
    sessionId: String? = null,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val waiting = entry.outcome == null
    val shape = RoundedCornerShape(14.dp)
    val actionTitle = when (entry.action) {
        BotChangeEntry.Action.CREATE -> KettuStrings.tf("Create Bot %@", entry.bot.name)
        BotChangeEntry.Action.UPDATE -> KettuStrings.tf("Update Bot %@", entry.bot.name)
        BotChangeEntry.Action.DELETE -> KettuStrings.tf("Delete Bot %@", entry.bot.name)
        BotChangeEntry.Action.ROLE_EDIT -> KettuStrings.tf("Update role for %@", entry.bot.name)
    }
    val statusText = when (val out = entry.outcome) {
        null -> KettuStrings.t("Waiting for confirmation")
        is BotChangeEntry.Outcome.Done -> KettuStrings.t("Confirmed")
        BotChangeEntry.Outcome.Declined -> KettuStrings.t("Declined")
        BotChangeEntry.Outcome.Expired -> KettuStrings.t("Expired")
        BotChangeEntry.Outcome.Ended -> KettuStrings.t("Ended")
        is BotChangeEntry.Outcome.Failed -> out.message.ifBlank { KettuStrings.t("Failed") }
    }
    val statusTint = when (entry.outcome) {
        null -> colors.att
        is BotChangeEntry.Outcome.Done -> colors.success
        is BotChangeEntry.Outcome.Failed -> colors.danger
        else -> colors.ink3
    }

    val grants = entry.bot.grants.orEmpty()
    val widerIndices = entry.proposer?.widerGrantIndices.orEmpty().toSet()
    val widerThanProposer = widerIndices.isNotEmpty()

    Surface(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp)
            .clip(shape)
            .then(
                if (waiting && onJumpToPending != null) {
                    Modifier.clickable(onClick = onJumpToPending)
                } else {
                    Modifier
                },
            ),
        shape = shape,
        color = colors.card,
        border = BorderStroke(if (waiting) 1.dp else 0.5.dp, if (waiting) colors.attRing else colors.line),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                BotAvatarView(
                    avatar = entry.bot.avatar,
                    name = entry.bot.name,
                    size = 34.dp,
                )
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(
                        text = actionTitle,
                        style = KettuType.rowTitle.copy(fontSize = 14.sp, fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    val proposerName = entry.proposer?.botName?.takeIf { it.isNotBlank() }
                    if (proposerName != null) {
                        Text(
                            text = KettuStrings.tf("Proposed by %@", proposerName),
                            style = KettuType.tag,
                            color = colors.ink3,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    if (entry.outcome is BotChangeEntry.Outcome.Failed) {
                        SelectionContainer {
                            Text(
                                text = statusText,
                                style = KettuType.tag,
                                color = statusTint,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    } else {
                        Text(
                            text = statusText,
                            style = KettuType.tag,
                            color = statusTint,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                if (widerThanProposer) {
                    BotMiniTag(
                        text = KettuStrings.t("Wider than proposer"),
                        fg = colors.att,
                        bg = colors.attTint,
                        border = colors.attRing,
                    )
                }
            }

            if (grants.isNotEmpty()) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(colors.subtle)
                        .padding(horizontal = 10.dp, vertical = 8.dp),
                    verticalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    grants.take(4).forEach { grant ->
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            KettuIconView(
                                icon = BotV2Labels.grantKindIcon(grant),
                                size = 13.dp,
                                tint = colors.ink2,
                            )
                            Text(
                                text = BotV2Labels.grantTitle(grant),
                                style = KettuType.facts,
                                color = colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f),
                            )
                            when (grant) {
                                is sh.kettu.kit.model.BotGrant.Ssh -> BotSshLevelPill(grant.level)
                                is sh.kettu.kit.model.BotGrant.Project -> BotGrantLevelPill(grant.level)
                                is sh.kettu.kit.model.BotGrant.Folder -> BotGrantLevelPill(grant.level)
                                is sh.kettu.kit.model.BotGrant.Computer -> BotGrantLevelPill(grant.level)
                                is sh.kettu.kit.model.BotGrant.McpTool -> BotMiniTag(
                                    text = KettuStrings.t("Always allow"),
                                    fg = colors.control,
                                    bg = colors.controlTint,
                                )
                            }
                        }
                    }
                    if (grants.size > 4) {
                        Text(
                            text = KettuStrings.tf("+%lld more", (grants.size - 4).toLong()),
                            style = KettuType.tag,
                            color = colors.ink3,
                        )
                    }
                }
            }

            if (waiting && (onEditFirst != null && entry.action == BotChangeEntry.Action.CREATE || onJumpToPending != null)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (onEditFirst != null && entry.action == BotChangeEntry.Action.CREATE) {
                        Text(
                            text = KettuStrings.t("Edit first"),
                            style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                            color = colors.control,
                            modifier = Modifier
                                .clip(RoundedCornerShape(8.dp))
                                .background(colors.controlTint)
                                .clickable {
                                    onEditFirst(
                                        NewBotPrefill(
                                            name = entry.bot.name,
                                            handle = entry.bot.handle,
                                            description = entry.bot.description,
                                            avatar = entry.bot.avatar,
                                            agentId = entry.bot.agentId,
                                            model = entry.bot.model,
                                            effort = entry.bot.effort,
                                            roleMarkdown = entry.bot.roleMarkdown.orEmpty(),
                                            grants = grants,
                                            changeRequestId = entry.id,
                                            changeSessionId = sessionId,
                                        ),
                                    )
                                }
                                .padding(horizontal = 10.dp, vertical = 5.dp),
                        )
                    }
                    Spacer(Modifier.weight(1f))
                    if (onJumpToPending != null) {
                        Text(
                            text = KettuStrings.t("Waiting below"),
                            style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                            color = colors.att,
                        )
                    }
                }
            }
        }
    }
}

// ============================================================================
// Shared Bot sort menu and long-press action sheet (Home and Bots screens)
// ============================================================================

/**
 * Dropdown sort switcher for Bot lists allowing users to choose between
 * last conversation time and status priority while keeping pinned Bots on top.
 */
@Composable
fun BotSortMenuButton(
    sortMode: BotSortMode,
    onSelectSortMode: (BotSortMode) -> Unit,
    circularButtonSize: Dp? = null,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    var expanded by remember { mutableStateOf(false) }
    val sortLabel = KettuStrings.t("Sort bots")
    val highlight = sortMode != BotSortMode.LastConversation

    Box(modifier = modifier) {
        if (circularButtonSize != null) {
            Box(
                modifier = Modifier
                    .size(circularButtonSize)
                    .semantics {
                        contentDescription = sortLabel
                        role = Role.Button
                    }
                    .clip(CircleShape)
                    .background(colors.card)
                    .border(0.5.dp, colors.line, CircleShape)
                    .clickable { expanded = true },
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(
                    icon = KettuIcon.Sort,
                    size = if (circularButtonSize >= 38.dp) 16.dp else 15.dp,
                    tint = if (highlight) colors.control else colors.ink,
                )
            }
        } else {
            Box(
                modifier = Modifier
                    .semantics {
                        contentDescription = sortLabel
                        role = Role.Button
                    }
                    .clip(RoundedCornerShape(8.dp))
                    .clickable { expanded = true }
                    .padding(horizontal = 6.dp, vertical = 4.dp),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(
                    icon = KettuIcon.Sort,
                    size = 15.dp,
                    tint = if (highlight) colors.control else colors.ink3,
                )
            }
        }

        DropdownMenu(
            expanded = expanded,
            onDismissRequest = { expanded = false },
            containerColor = colors.raised,
        ) {
            BotSortChoiceItem(
                icon = KettuIcon.Clock,
                label = KettuStrings.t("Last conversation"),
                selected = sortMode == BotSortMode.LastConversation,
                onClick = {
                    onSelectSortMode(BotSortMode.LastConversation)
                    expanded = false
                },
            )
            BotSortChoiceItem(
                icon = KettuIcon.Activity,
                label = KettuStrings.t("Status priority"),
                selected = sortMode == BotSortMode.StatusPriority,
                onClick = {
                    onSelectSortMode(BotSortMode.StatusPriority)
                    expanded = false
                },
            )
        }
    }
}

@Composable
private fun BotSortChoiceItem(
    icon: KettuIcon,
    label: String,
    selected: Boolean,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    DropdownMenuItem(
        text = {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                modifier = Modifier.width(196.dp),
            ) {
                KettuIconView(icon = icon, size = 15.dp, tint = colors.ink2)
                Text(
                    text = label,
                    style = KettuType.buttonSmall,
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                if (selected) {
                    KettuIconView(icon = KettuIcon.Check, size = 15.dp, tint = colors.control)
                }
            }
        },
        onClick = onClick,
    )
}

/**
 * Long-press context action sheet for a Bot row or card (Pin/Unpin, Open chat, Channels, Edit, Pause/Resume, Delete).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun BotActionSheet(
    item: ScopedBotItem,
    pinSpec: PinMenuSpec,
    onDismiss: () -> Unit,
    onOpenPinPlaces: () -> Unit,
    onPinDirect: (PinPlace?) -> Unit,
    onOpenChat: () -> Unit,
    onOpenChannels: (() -> Unit)? = null,
    onEdit: (() -> Unit)? = null,
    onTogglePaused: (() -> Unit)? = null,
    onDelete: (() -> Unit)? = null,
) {
    val colors = Palette.colors
    val bot = item.bot
    val isOnline = item.hostState.linkVisual == HostLinkVisual.Online

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.card,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 8.dp),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 8.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                BotAvatarView(
                    avatar = bot.avatar,
                    name = bot.name,
                    size = 34.dp,
                    botId = bot.id,
                    host = item.host,
                    status = bot.effectiveStatus,
                    showStatusDot = true,
                )
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                    Text(
                        text = bot.name,
                        style = KettuType.navTitle,
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (bot.handle.isNotBlank()) {
                        Text(
                            text = "@${bot.handle}",
                            style = KettuType.tag.copy(fontFamily = KettuMonoFont),
                            color = colors.ink3,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }

            HorizontalDivider(thickness = 0.5.dp, color = colors.line)

            when (pinSpec) {
                is PinMenuSpec.PlainToggle -> {
                    BotSheetActionRow(
                        icon = if (pinSpec.isPinned) KettuIcon.Unpin else KettuIcon.Pin,
                        label = if (pinSpec.isPinned) KettuStrings.t("Unpin") else KettuStrings.t("Pin"),
                        iconTint = if (pinSpec.isPinned) colors.ink2 else colors.usageOrange,
                        onClick = {
                            onDismiss()
                            onPinDirect(if (pinSpec.isPinned) null else pinSpec.targetPlace)
                        },
                    )
                }
                is PinMenuSpec.Places -> {
                    BotSheetActionRow(
                        icon = KettuIcon.Pin,
                        label = KettuStrings.t("Pin"),
                        iconTint = if (item.isPinned) colors.usageOrange else colors.ink2,
                        trailingIcon = KettuIcon.ChevronRight,
                        onClick = {
                            onDismiss()
                            onOpenPinPlaces()
                        },
                    )
                }
            }
            BotSheetActionRow(
                icon = KettuIcon.Chat,
                label = KettuStrings.t("Open chat"),
                onClick = {
                    onDismiss()
                    onOpenChat()
                },
            )
            if (onOpenChannels != null) {
                BotSheetActionRow(
                    icon = KettuIcon.Plug,
                    label = KettuStrings.t("Channels"),
                    onClick = {
                        onDismiss()
                        onOpenChannels()
                    },
                )
            }
            if (isOnline && onEdit != null) {
                BotSheetActionRow(
                    icon = KettuIcon.Edit,
                    label = KettuStrings.t("Edit Bot"),
                    onClick = {
                        onDismiss()
                        onEdit()
                    },
                )
            }
            if (isOnline && onTogglePaused != null) {
                BotSheetActionRow(
                    icon = if (bot.paused) KettuIcon.Play else KettuIcon.Pause,
                    label = if (bot.paused) KettuStrings.t("Resume Bot") else KettuStrings.t("Pause Bot"),
                    onClick = {
                        onTogglePaused()
                        onDismiss()
                    },
                )
            }
            if (isOnline && onDelete != null) {
                HorizontalDivider(
                    thickness = 0.5.dp,
                    color = colors.lineSubtle,
                    modifier = Modifier.padding(vertical = 4.dp),
                )
                BotSheetActionRow(
                    icon = KettuIcon.Trash,
                    label = KettuStrings.t("Delete Bot"),
                    iconTint = colors.dangerStrong,
                    textColor = colors.dangerStrong,
                    onClick = {
                        onDismiss()
                        onDelete()
                    },
                )
            }
            Spacer(Modifier.height(16.dp))
        }
    }
}

@Composable
private fun BotSheetActionRow(
    icon: KettuIcon,
    label: String,
    iconTint: Color = Palette.colors.ink2,
    textColor: Color = Palette.colors.ink,
    trailingIcon: KettuIcon? = null,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 13.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        KettuIconView(icon = icon, size = 18.dp, tint = iconTint)
        Text(
            text = label,
            style = KettuType.body,
            color = textColor,
            modifier = Modifier.weight(1f),
        )
        if (trailingIcon != null) {
            KettuIconView(icon = trailingIcon, size = 14.dp, tint = colors.faint)
        }
    }
}
