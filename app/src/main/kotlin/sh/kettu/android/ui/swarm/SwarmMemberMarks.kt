package cn.sparkon.tutti.ui.swarm

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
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
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.common.AccountAvatarPhoto
import sh.kettu.kit.account.AccountStatus
import sh.kettu.kit.model.SwarmActivityCount
import sh.kettu.kit.model.SwarmMemberColorKey
import sh.kettu.kit.model.SwarmPendingApproval
import sh.kettu.kit.model.SwarmSidebarMember
import sh.kettu.kit.model.swarmMemberInitial

/** Semantic Swarm palette tokens adapted for light and dark themes. */
@Immutable
internal data class SwarmVisualTokens(
    val runningBg: Color,
    val runningFg: Color,
    val runningAccent: Color,
    val runningShimmer: Color,
    val waitingBg: Color,
    val waitingBorder: Color,
    val waitingFg: Color,
    val waitingDot: Color,
    val waitingFlagBg: Color,
    val waitingFlagInk: Color,
    val failedBg: Color,
    val failedBorder: Color,
    val failedFg: Color,
    val doneBg: Color,
    val doneBorder: Color,
    val doneFg: Color,
    val nowLineLive: Color,
    val nowBadgeBgLive: Color,
    val nowBadgeFgLive: Color,
    val tooltipBg: Color,
    val tooltipBorder: Color,
    val tooltipInk: Color,
    val tooltipMuted: Color,
    val handoffStroke: Color,
)

private val LightSwarmVisualTokens = SwarmVisualTokens(
    runningBg = Color(0x19008FF5),
    runningFg = Color(0xF2006DCB),
    runningAccent = Color(0xFF007AE6),
    runningShimmer = Color(0x28008FF5),
    waitingBg = Color(0x29FF9C00),
    waitingBorder = Color(0x40D97706),
    waitingFg = Color(0xFFB25E00),
    waitingDot = Color(0xFFD97706),
    waitingFlagBg = Color(0xFFD97706),
    waitingFlagInk = Color.White,
    failedBg = Color(0x18F52B00),
    failedBorder = Color(0x38D72400),
    failedFg = Color(0xDAD72400),
    doneBg = Color(0x0D000000),
    doneBorder = Color(0x14000000),
    doneFg = Color(0xBD000000),
    nowLineLive = Color(0x66006DCB),
    nowBadgeBgLive = Color(0x19008FF5),
    nowBadgeFgLive = Color(0xF2006DCB),
    tooltipBg = Color(0xFF1A1C20),
    tooltipBorder = Color(0x24FFFFFF),
    tooltipInk = Color(0xFFF5F6F8),
    tooltipMuted = Color(0xFFA0A6B2),
    handoffStroke = Color(0xFF7B8494),
)

private val DarkSwarmVisualTokens = SwarmVisualTokens(
    runningBg = Color(0x3A0077FF),
    runningFg = Color(0xFF4FB0FE),
    runningAccent = Color(0xFF4FB0FE),
    runningShimmer = Color(0x334FB0FE),
    waitingBg = Color(0x25FB6A00),
    waitingBorder = Color(0x47FF9D3B),
    waitingFg = Color(0xFFFFB35C),
    waitingDot = Color(0xFFFFA53E),
    waitingFlagBg = Color(0xFFD97706),
    waitingFlagInk = Color.White,
    failedBg = Color(0x2BFF3523),
    failedBorder = Color(0x4DFF6B5C),
    failedFg = Color(0xFFFF8A7A),
    doneBg = Color(0x14FFFFFF),
    doneBorder = Color(0x1AFFFFFF),
    doneFg = Color(0xDBFFFFFF),
    nowLineLive = Color(0x734FB0FE),
    nowBadgeBgLive = Color(0x330077FF),
    nowBadgeFgLive = Color(0xFF4FB0FE),
    tooltipBg = Color(0xFFF3F4F6),
    tooltipBorder = Color(0x1F000000),
    tooltipInk = Color(0xFF15171B),
    tooltipMuted = Color(0xFF565E6B),
    handoffStroke = Color(0xFF8C96A6),
)

@Composable
internal fun swarmVisualTokens(): SwarmVisualTokens =
    if (Palette.colors.isDark) DarkSwarmVisualTokens else LightSwarmVisualTokens

/** Base RGBA member colors shared across lanes, board, and session list. */
fun swarmMemberBaseColor(key: SwarmMemberColorKey): Color = when (key) {
    SwarmMemberColorKey.BLUE -> Color(red = 0, green = 96, blue = 226, alpha = 199)
    SwarmMemberColorKey.PURPLE -> Color(red = 166, green = 81, blue = 240, alpha = 217)
    SwarmMemberColorKey.GREEN -> Color(red = 46, green = 170, blue = 108, alpha = 217)
    SwarmMemberColorKey.CYAN -> Color(red = 20, green = 179, blue = 240, alpha = 217)
    SwarmMemberColorKey.PINK -> Color(red = 238, green = 62, blue = 158, alpha = 199)
}

/** Formats `"%d needs you"` / `"%d need you"` consistently across header chip and lanes header. */
internal fun formatSwarmNeedsYou(count: Int): String =
    KettuStrings.tf("%d need you (swarm)", count)

/**
 * Rounded-square initial badge shared across member lanes (`24.dp`), board (`16.dp`),
 * and session list rows (`16.dp`).
 */
@Composable
fun SwarmMemberMark(
    name: String,
    colorKey: SwarmMemberColorKey,
    modifier: Modifier = Modifier,
    size: Dp = 24.dp,
) {
    val isDark = Palette.colors.isDark
    val base = swarmMemberBaseColor(colorKey)
    val bg = base.copy(alpha = if (isDark) 0.24f else 0.15f)
    val fg = if (isDark) lerp(base.copy(alpha = 1f), Color.White, 0.45f) else base
    val cornerRadius = if (size <= 18.dp) 4.5.dp else 6.dp
    val fontSize = if (size <= 18.dp) 9.sp else 11.sp
    val initial = swarmMemberInitial(name)

    Box(
        modifier = modifier
            .size(size)
            .clip(RoundedCornerShape(cornerRadius))
            .background(bg)
            .semantics { contentDescription = name },
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = initial,
            color = fg,
            fontSize = fontSize,
            fontWeight = FontWeight.SemiBold,
            lineHeight = fontSize,
            maxLines = 1,
        )
    }
}

/**
 * Circular "You" avatar for board messages and filter chips: uses the signed-in Kettu account
 * avatar photo when available, or a blue initial / person circle otherwise.
 */
@Composable
fun SwarmYouMark(
    app: AppModel,
    modifier: Modifier = Modifier,
    size: Dp = 16.dp,
) {
    val colors = Palette.colors
    val accountStatus by app.account.status.collectAsState()
    val profile = (accountStatus as? AccountStatus.SignedIn)?.account?.profile
    val avatarUrl = profile?.avatarUrl?.takeIf { it.isNotBlank() }
    val displayName = profile?.displayName?.takeIf { it.isNotBlank() }
    val initial = displayName?.trim()?.firstOrNull()?.uppercaseChar()?.toString()

    Box(
        modifier = modifier
            .size(size)
            .clip(CircleShape)
            .background(colors.control),
        contentAlignment = Alignment.Center,
    ) {
        if (initial != null) {
            Text(
                text = initial,
                color = Color.White,
                fontSize = (size.value * 0.56f).sp,
                fontWeight = FontWeight.SemiBold,
                lineHeight = (size.value * 0.56f).sp,
                maxLines = 1,
            )
        } else {
            KettuIconView(
                icon = KettuIcon.User,
                size = size * 0.62f,
                tint = Color.White,
            )
        }
        AccountAvatarPhoto(
            avatarUrl = avatarUrl,
            contentDescription = displayName ?: KettuStrings.t("You"),
            modifier = Modifier
                .fillMaxSize()
                .clip(CircleShape),
        )
    }
}

/**
 * Compact Swarm status chip in the session top bar: displays `N working · N needs you`,
 * `N working`, `N needs you`, or `Done`, sharing the exact same counts as the lanes header.
 */
@Composable
fun SwarmHeaderChip(
    activity: SwarmActivityCount,
    open: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val workingCount = activity.workingCount
    val needsYouCount = activity.needsYouCount
    val shape = RoundedCornerShape(999.dp)
    val bg = if (open) colors.subtle else colors.app
    val borderColor = if (open) colors.lineSubtle else colors.line
    val baseInk = if (open) colors.ink else colors.ink2

    val desc = when {
        workingCount > 0 && needsYouCount > 0 ->
            "${KettuStrings.tf("%d working", workingCount)} · ${formatSwarmNeedsYou(needsYouCount)}"
        workingCount > 0 -> KettuStrings.tf("%d working", workingCount)
        needsYouCount > 0 -> formatSwarmNeedsYou(needsYouCount)
        else -> KettuStrings.t("Done")
    }

    Row(
        modifier = modifier
            .heightIn(min = 26.dp)
            .clip(shape)
            .background(bg)
            .border(0.5.dp, borderColor, shape)
            .clickable(onClick = onClick)
            .semantics {
                role = Role.Button
                contentDescription = "${KettuStrings.t("Swarm")}: $desc"
            }
            .padding(horizontal = 9.dp, vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        KettuIconView(
            icon = KettuIcon.Share,
            size = 13.dp,
            tint = if (needsYouCount > 0 && workingCount == 0) colors.att else baseInk,
        )
        when {
            workingCount > 0 && needsYouCount > 0 -> {
                Text(
                    text = KettuStrings.tf("%d working", workingCount),
                    style = KettuType.tag.tabular.copy(fontSize = 11.5.sp, fontWeight = FontWeight.Medium),
                    color = baseInk,
                    maxLines = 1,
                )
                Text(
                    text = "·",
                    style = KettuType.tag.copy(fontSize = 11.5.sp),
                    color = colors.disabled,
                    maxLines = 1,
                )
                Text(
                    text = formatSwarmNeedsYou(needsYouCount),
                    style = KettuType.tag.tabular.copy(fontSize = 11.5.sp, fontWeight = FontWeight.Medium),
                    color = colors.att,
                    maxLines = 1,
                )
            }
            workingCount > 0 -> {
                Text(
                    text = KettuStrings.tf("%d working", workingCount),
                    style = KettuType.tag.tabular.copy(fontSize = 11.5.sp, fontWeight = FontWeight.Medium),
                    color = baseInk,
                    maxLines = 1,
                )
            }
            needsYouCount > 0 -> {
                Text(
                    text = formatSwarmNeedsYou(needsYouCount),
                    style = KettuType.tag.tabular.copy(fontSize = 11.5.sp, fontWeight = FontWeight.Medium),
                    color = colors.att,
                    maxLines = 1,
                )
            }
            else -> {
                Text(
                    text = KettuStrings.t("Done"),
                    style = KettuType.tag.copy(fontSize = 11.5.sp, fontWeight = FontWeight.Medium),
                    color = baseInk,
                    maxLines = 1,
                )
            }
        }
    }
}

/**
 * Quiet thread-end approval row(s) shown when the Swarm panel is closed and another member
 * has a pending approval request. Tapping `Open` opens the Swarm panel with that approval
 * decision popover ready to approve or reject.
 */
@Composable
fun SwarmThreadApprovalRows(
    approvals: List<SwarmPendingApproval>,
    onOpenApproval: (SwarmPendingApproval) -> Unit,
    modifier: Modifier = Modifier,
) {
    if (approvals.isEmpty()) return
    val colors = Palette.colors

    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(top = 10.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        approvals.forEach { approval ->
            val whoText = KettuStrings.tf("%s needs your approval", approval.memberName)
            val lineText = buildAnnotatedString {
                withStyle(SpanStyle(color = colors.att, fontWeight = FontWeight.Medium)) {
                    append(whoText)
                }
                if (approval.title.isNotBlank()) {
                    withStyle(SpanStyle(color = colors.disabled)) {
                        append(" · ")
                    }
                    withStyle(SpanStyle(color = colors.ink3)) {
                        append(approval.title)
                    }
                }
            }

            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 32.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                KettuIconView(
                    icon = KettuIcon.Alert,
                    size = 15.dp,
                    tint = colors.att,
                )
                Text(
                    text = lineText,
                    style = KettuType.facts.copy(fontSize = 13.5.sp),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                Box(
                    modifier = Modifier
                        .height(26.dp)
                        .clip(RoundedCornerShape(7.dp))
                        .background(colors.app)
                        .border(1.dp, colors.line, RoundedCornerShape(7.dp))
                        .clickable { onOpenApproval(approval) }
                        .padding(horizontal = 10.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = KettuStrings.t("Open"),
                        style = KettuType.tag.copy(fontSize = 12.sp, fontWeight = FontWeight.Medium),
                        color = colors.ink,
                        maxLines = 1,
                    )
                }
            }
        }
    }
}

/**
 * Compact spinning blue activity ring shown on working Swarm member rows in the session list.
 */
@Composable
fun SwarmMemberSpinner(
    modifier: Modifier = Modifier,
    size: Dp = 13.dp,
    color: Color = Palette.colors.control,
    trackColor: Color = Palette.colors.line,
) {
    val transition = rememberInfiniteTransition(label = "swarmMemberSpin")
    val angle by transition.animateFloat(
        initialValue = 0f,
        targetValue = 360f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 850, easing = LinearEasing),
            repeatMode = RepeatMode.Restart,
        ),
        label = "swarmMemberAngle",
    )
    Canvas(modifier = modifier.size(size)) {
        val strokeWidth = 1.6.dp.toPx()
        val stroke = Stroke(width = strokeWidth, cap = StrokeCap.Round)
        drawCircle(color = trackColor, style = stroke)
        rotate(degrees = angle) {
            drawArc(
                color = color,
                startAngle = -90f,
                sweepAngle = 105f,
                useCenter = false,
                style = stroke,
            )
        }
    }
}

/**
 * Trailing status indicator for a Swarm member row in the session list:
 * `7.dp` amber dot when waiting for user approval, spinning blue ring when working, or empty.
 */
@Composable
fun SwarmMemberStatusIndicator(
    working: Boolean,
    needsYou: Boolean,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    Box(
        modifier = modifier.size(16.dp),
        contentAlignment = Alignment.Center,
    ) {
        when {
            needsYou -> Box(
                modifier = Modifier
                    .size(7.dp)
                    .clip(CircleShape)
                    .background(colors.att)
                    .semantics { contentDescription = KettuStrings.t("Needs you (swarm)") },
            )
            working -> SwarmMemberSpinner(
                size = 13.dp,
                color = colors.control,
                trackColor = colors.line,
            )
        }
    }
}

/**
 * Indented Swarm member rows rendered under a Coordinator session in the Home / tablet session
 * list and Project pages. Each row displays the member's colored initial mark, name, and live
 * working spinner or needs-you amber dot.
 */
@Composable
fun SwarmSidebarMemberRows(
    members: List<SwarmSidebarMember>,
    indentStart: Dp,
    onSelectMember: (SwarmSidebarMember) -> Unit,
    modifier: Modifier = Modifier,
    selectedSessionId: String? = null,
) {
    if (members.isEmpty()) return
    val colors = Palette.colors

    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(1.dp),
    ) {
        members.forEach { member ->
            val selected = selectedSessionId != null && member.sessionId == selectedSessionId
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 6.dp)
                    .clip(RoundedCornerShape(8.dp))
                    .background(if (selected) colors.selected else Color.Transparent)
                    .clickable { onSelectMember(member) }
                    .padding(start = indentStart, end = 10.dp, top = 6.dp, bottom = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                SwarmMemberMark(
                    name = member.name,
                    colorKey = member.colorKey,
                    size = 16.dp,
                )
                Text(
                    text = member.name,
                    style = KettuType.facts.copy(
                        fontSize = 13.5.sp,
                        fontWeight = if (selected) FontWeight.Medium else FontWeight.Normal,
                    ),
                    color = if (selected) colors.ink else colors.ink2,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                SwarmMemberStatusIndicator(
                    working = member.working,
                    needsYou = member.needsYou,
                )
            }
        }
    }
}
