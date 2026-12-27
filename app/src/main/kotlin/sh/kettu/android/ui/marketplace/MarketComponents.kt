package cn.sparkon.tutti.ui.marketplace
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.layout.layout
import androidx.compose.ui.unit.Constraints
import cn.sparkon.tutti.ui.common.KettuRaise
import cn.sparkon.tutti.ui.common.kettuRaised
import cn.sparkon.tutti.ui.common.topSafeInsetPadding

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.SubcomposeAsyncImage
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.KettuBrandIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AccountAvatar
import cn.sparkon.tutti.ui.common.BoundedDataUrlImageCache
import cn.sparkon.tutti.ui.common.DataUrlImageProfile
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.secretFieldKeyboardOptions
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.SiteIconBadge
import cn.sparkon.tutti.ui.common.kettuPressScale
import cn.sparkon.tutti.ui.main.ComputerDot
import sh.kettu.kit.model.InstalledKettuPlugin
import sh.kettu.kit.model.ListingVisibility
import sh.kettu.kit.model.McpCheck
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.abs

// ============================================================================
// Marketplace 共享基础组件（零转圈 spinner，统一使用 3×3 九点阵 DotMatrix）
// ============================================================================

/** Byte- and entry-bounded LRU cache for base64 `data:image/...` plugin, market, and theme icons. */
internal object MarketDataUrlImageCache {
    private val cache = BoundedDataUrlImageCache()

    fun peek(key: String, profile: DataUrlImageProfile = DataUrlImageProfile.ICON): ImageBitmap? =
        cache.peek(key, profile)

    suspend fun decode(
        dataUrl: String,
        profile: DataUrlImageProfile = DataUrlImageProfile.ICON,
    ): ImageBitmap? = cache.decode(dataUrl, profile)
}

/** Marketplace navigation bar: circular back button, title, optional computer capsule, and trailing actions. */
@Composable
internal fun MarketTopBar(
    title: String,
    subtitle: String? = null,
    onBack: () -> Unit,
    hostSwitcher: (@Composable () -> Unit)? = null,
    trailing: (@Composable () -> Unit)? = null,
    alignTitleStart: Boolean = false,
    showDivider: Boolean = true,
) {
    val colors = Palette.colors
    val startAligned = alignTitleStart || hostSwitcher != null
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(colors.app)
            .topSafeInsetPadding(),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(54.dp)
                .padding(horizontal = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(38.dp)
                    .clip(CircleShape)
                    .background(colors.card)
                    .border(0.5.dp, colors.line, CircleShape)
                    .clickable(onClick = onBack),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(icon = KettuIcon.Back, size = 18.dp, tint = colors.ink)
            }
            Column(
                modifier = Modifier.weight(1f),
                horizontalAlignment = if (startAligned) Alignment.Start else Alignment.CenterHorizontally,
            ) {
                if (title.isNotEmpty()) {
                    Text(
                        text = title,
                        style = KettuType.navTitle.copy(
                            fontSize = if (startAligned) 18.sp else 17.sp,
                            fontWeight = FontWeight.Medium,
                        ),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                if (hostSwitcher == null && !subtitle.isNullOrBlank()) {
                    Text(
                        text = subtitle,
                        style = KettuType.tag,
                        color = colors.ink3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            if (hostSwitcher != null) {
                hostSwitcher()
            }
            if (trailing != null) {
                trailing()
            } else if (!startAligned) {
                Spacer(Modifier.size(38.dp))
            }
        }
        if (showDivider) {
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
        }
    }
}

/** 右上角圆形账号头像入口（带待办橙点），优先使用账号显示名称作为无障碍标签。 */
@Composable
internal fun MarketAvatarButton(
    signedIn: Boolean,
    displayName: String?,
    avatarUrl: String?,
    showDot: Boolean,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val label = if (!displayName.isNullOrBlank()) {
        "${KettuStrings.t("Your page")}, $displayName"
    } else {
        KettuStrings.t("Your page")
    }
    Box(
        modifier = Modifier
            .size(38.dp)
            .clip(CircleShape)
            .semantics {
                role = Role.Button
                contentDescription = label
            }
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        if (signedIn) {
            AccountAvatar(
                name = displayName,
                avatarUrl = avatarUrl,
                size = 38.dp,
            )
        } else {
            Box(
                modifier = Modifier
                    .size(38.dp)
                    .clip(CircleShape)
                    .background(colors.card)
                    .border(0.5.dp, colors.line, CircleShape),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(icon = KettuIcon.User, size = 18.dp, tint = colors.ink2)
            }
        }
        if (showDot) {
            Box(
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .size(12.dp)
                    .clip(CircleShape)
                    .background(colors.app)
                    .padding(2.dp),
                contentAlignment = Alignment.Center,
            ) {
                Box(
                    modifier = Modifier
                        .size(8.dp)
                        .clip(CircleShape)
                        .background(colors.attDot),
                )
            }
        }
    }
}

/** 顶栏显性主机切换胶囊（配对 ≥2 台主机时展示，点击切换市场目标主机）。 */
@Composable
internal fun MarketHostSwitchCapsule(
    host: HostModel,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val hostUi by host.state.collectAsState()
    Row(
        modifier = Modifier
            .height(32.dp)
            .clip(RoundedCornerShape(999.dp))
            .background(colors.card)
            .border(0.5.dp, colors.line, RoundedCornerShape(999.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        ComputerDot(hostState = hostUi, size = 7.dp)
        Text(
            text = hostUi.name,
            style = KettuType.tag.copy(fontSize = 12.sp, fontWeight = FontWeight.Medium),
            color = colors.ink,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.widthIn(max = 104.dp),
        )
        KettuIconView(icon = KettuIcon.ChevronDown, size = 12.dp, tint = colors.ink3)
    }
}

/** 市场目标主机选择 BottomSheet。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun MarketHostSwitchSheet(
    hosts: List<HostModel>,
    selectedHostId: String,
    onSelect: (HostModel) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.desk,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 18.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(
                text = KettuStrings.t("Switch computer"),
                style = KettuType.navTitle,
                color = colors.ink,
            )
            Text(
                text = KettuStrings.t("Marketplace installs and manages plugins, MCP servers, skills, and workflows on the selected computer."),
                style = KettuType.facts,
                color = colors.ink3,
            )
            Spacer(Modifier.height(2.dp))
            KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                hosts.forEachIndexed { idx, candidate ->
                    if (idx > 0) MarketCardDivider()
                    val st by candidate.state.collectAsState()
                    val selected = candidate.id == selectedHostId
                    val online = st.effectiveLinkVisual() == HostLinkVisual.Online
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable {
                                onSelect(candidate)
                                onDismiss()
                            }
                            .padding(horizontal = 14.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        ComputerDot(hostState = st, size = 8.dp)
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                text = st.name,
                                style = KettuType.rowTitle,
                                color = colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Text(
                                text = if (online) KettuStrings.t("Online") else KettuStrings.t("Offline"),
                                style = KettuType.tag,
                                color = if (online) colors.success else colors.ink3,
                            )
                        }
                        if (selected) {
                            KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control)
                        }
                    }
                }
            }
            Spacer(Modifier.height(10.dp))
        }
    }
}

@Composable
internal fun MarketIconButton(
    icon: KettuIcon,
    onClick: () -> Unit,
    enabled: Boolean = true,
    tint: Color = Palette.colors.ink,
    size: Dp = 38.dp,
) {
    val colors = Palette.colors
    Box(
        modifier = Modifier
            .size(size)
            .clip(CircleShape)
            .background(colors.card)
            .border(0.5.dp, colors.line, CircleShape)
            .alpha(if (enabled) 1f else 0.45f)
            .clickable(enabled = enabled, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        KettuIconView(icon = icon, size = 18.dp, tint = tint)
    }
}

@Composable
internal fun MarketSearchField(
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String,
) {
    val colors = Palette.colors
    val fill = if (colors.isDark) colors.subtle else Color(0xFFECECEE)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .height(48.dp)
            .clip(RoundedCornerShape(24.dp))
            .background(fill)
            .padding(horizontal = 16.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        KettuIconView(icon = KettuIcon.Search, size = 20.dp, tint = colors.ink2)
        Box(modifier = Modifier.weight(1f)) {
            if (value.isEmpty()) {
                Text(
                    text = placeholder,
                    style = KettuType.body.copy(fontSize = 15.5.sp),
                    color = colors.ink2,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            BasicTextField(
                value = value,
                onValueChange = onValueChange,
                singleLine = true,
                textStyle = KettuType.body.copy(fontSize = 15.5.sp, color = colors.ink),
                cursorBrush = SolidColor(colors.control),
                modifier = Modifier.fillMaxWidth(),
            )
        }
        if (value.isNotEmpty()) {
            KettuIconView(
                icon = KettuIcon.Close,
                size = 18.dp,
                tint = colors.ink3,
                modifier = Modifier.clickable { onValueChange("") },
            )
        }
    }
}

@Composable
internal fun MarketTextField(
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String,
    modifier: Modifier = Modifier,
    mono: Boolean = false,
    secret: Boolean = false,
    singleLine: Boolean = true,
    minLines: Int = 1,
) {
    val colors = Palette.colors
    val style = (if (mono) KettuType.code else KettuType.body).copy(color = colors.ink)
    Box(
        modifier = modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .background(colors.subtle)
            .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
            .padding(horizontal = 12.dp, vertical = 10.dp),
    ) {
        if (value.isEmpty()) {
            Text(
                text = placeholder,
                style = if (mono) KettuType.code else KettuType.body,
                color = colors.faint,
            )
        }
        BasicTextField(
            value = value,
            onValueChange = onValueChange,
            singleLine = singleLine,
            minLines = minLines,
            textStyle = style,
            cursorBrush = SolidColor(colors.control),
            visualTransformation = if (secret) PasswordVisualTransformation() else VisualTransformation.None,
            keyboardOptions = secretFieldKeyboardOptions(secret),
            modifier = Modifier.fillMaxWidth(),
        )
    }
}

/** Material 3 FilterChip styling: 8dp corners, leading check mark when selected, optional count. */
@Composable
internal fun MarketFilterChip(
    label: String,
    selected: Boolean,
    count: Int? = null,
    enabled: Boolean = true,
    showZeroCount: Boolean = false,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(8.dp)
    val startPad = if (selected) 8.dp else 14.dp
    Row(
        modifier = Modifier
            .height(32.dp)
            .alpha(if (enabled) 1f else 0.42f)
            .clip(shape)
            .background(if (selected) colors.primaryBg else colors.card)
            .then(
                if (selected) Modifier else Modifier.border(1.dp, colors.line, shape),
            )
            .clickable(enabled = enabled, onClick = onClick)
            .padding(start = startPad, end = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        if (selected) {
            KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.primaryInk)
        }
        Text(
            text = label,
            style = KettuType.buttonSmall.copy(fontSize = 14.sp, fontWeight = FontWeight.Medium),
            color = if (selected) colors.primaryInk else colors.ink2,
        )
        if (count != null && (count > 0 || showZeroCount)) {
            Text(
                text = count.toString(),
                style = KettuType.tag.copy(fontSize = 12.sp, fontWeight = FontWeight.Normal),
                color = if (selected) colors.primaryInk else colors.faint,
            )
        }
    }
}

/**
 * 市场条目统一图标块：
 * 优先渲染宿主预检缓存的 `data:image/...` 真实插件图标，其次加载云端 HTTPS 图标，
 * 再其次尝试远程站点 Favicon，最后优雅回退到语义图标或首字母徽章。
 */
@Composable
internal fun MarketIconTile(
    title: String,
    iconUrl: String? = null,
    siteUrl: String? = null,
    fallbackIcon: KettuIcon = KettuIcon.Puzzle,
    size: Dp = 36.dp,
    cornerRadius: Dp = 9.dp,
    accentBackground: Color? = null,
    accentTint: Color? = null,
    useInitialFallback: Boolean = false,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(cornerRadius)
    val bg = accentBackground ?: colors.subtle
    val tint = accentTint ?: colors.primaryInk
    val trimmedIcon = iconUrl?.trim()?.takeIf { it.isNotEmpty() }

    @Composable
    fun FallbackContent() {
        val letter = title.trim().firstOrNull { it.isLetterOrDigit() }?.uppercaseChar()
        if (useInitialFallback && letter != null) {
            Text(
                text = letter.toString(),
                style = KettuType.rowTitle.copy(fontSize = (size.value * 0.42f).sp, fontWeight = FontWeight.SemiBold),
                color = tint,
            )
        } else {
            KettuIconView(icon = fallbackIcon, size = size * 0.52f, tint = tint)
        }
    }

    Box(
        modifier = Modifier
            .size(size)
            .clip(shape)
            .background(bg)
            .border(0.5.dp, colors.lineSubtle, shape),
        contentAlignment = Alignment.Center,
    ) {
        when {
            trimmedIcon != null && trimmedIcon.startsWith("data:image/", ignoreCase = true) -> {
                val decoded by produceState<ImageBitmap?>(
                    initialValue = MarketDataUrlImageCache.peek(trimmedIcon),
                    key1 = trimmedIcon,
                ) {
                    if (value == null) {
                        value = MarketDataUrlImageCache.decode(trimmedIcon)
                    }
                }
                val bmp = decoded
                if (bmp != null) {
                    Image(
                        bitmap = bmp,
                        contentDescription = title,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier
                            .size(size)
                            .clip(shape),
                    )
                } else {
                    FallbackContent()
                }
            }
            trimmedIcon != null && (trimmedIcon.startsWith("https://") || trimmedIcon.startsWith("http://")) -> {
                SubcomposeAsyncImage(
                    model = trimmedIcon,
                    contentDescription = title,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier
                        .size(size)
                        .clip(shape),
                    loading = { FallbackContent() },
                    error = { FallbackContent() },
                )
            }
            !siteUrl.isNullOrBlank() -> {
                SiteIconBadge(
                    url = siteUrl,
                    size = size * 0.62f,
                    cornerRadius = 5.dp,
                    fallbackIcon = fallbackIcon,
                    fallbackTint = tint,
                )
            }
            else -> FallbackContent()
        }
    }
}

/** 官方发布者认证角标。 */
@Composable
internal fun MarketOfficialBadge(size: Dp = 13.dp) {
    KettuIconView(icon = KettuIcon.BadgeCheck, size = size, tint = Palette.colors.control)
}

/** 行内运行状态圆点（ok / warn / danger / idle）。 */
@Composable
internal fun MarketStatusDot(tone: String, size: Dp = 7.dp) {
    val colors = Palette.colors
    val color = when (tone) {
        "ok" -> colors.online
        "warn" -> colors.warning
        "danger" -> colors.dangerStrong
        else -> colors.faint
    }
    Box(
        modifier = Modifier
            .size(size)
            .clip(CircleShape)
            .background(color),
    )
}

/** Installed 顶部克制的待办摘要条（仅存在待处理事项时展示）。 */
@Composable
internal fun MarketAttentionBar(
    summary: String,
    actionLabel: String? = null,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(colors.warningTint)
            .border(0.5.dp, colors.warning.copy(alpha = 0.28f), RoundedCornerShape(12.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        KettuIconView(icon = KettuIcon.Alert, size = 15.dp, tint = colors.warning)
        Text(
            text = summary,
            style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
            color = colors.ink,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        if (!actionLabel.isNullOrBlank()) {
            Text(
                text = actionLabel,
                style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                color = colors.warning,
            )
        }
        KettuIconView(icon = KettuIcon.ChevronRight, size = 14.dp, tint = colors.warning)
    }
}

/**
 * 全站统一安静单列平铺列表行。
 * 遵循高保真规范：左图标块 + 中标题/元信息行（可选状态点、官方标） + 右固定槽位（操作/标签/开关/箭头）。
 */
@Composable
internal fun MarketRowItem(
    title: String,
    subtitle: String,
    icon: KettuIcon,
    iconUrl: String? = null,
    siteUrl: String? = null,
    useInitialFallback: Boolean = false,
    official: Boolean = false,
    statusDotTone: String? = null,
    tag: String? = null,
    tagPositive: Boolean = false,
    tagTone: String? = null,
    trailing: (@Composable () -> Unit)? = null,
    showChevron: Boolean = true,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 11.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        MarketIconTile(
            title = title,
            iconUrl = iconUrl,
            siteUrl = siteUrl,
            fallbackIcon = icon,
            size = 36.dp,
            cornerRadius = 9.dp,
            useInitialFallback = useInitialFallback,
        )
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Text(
                    text = title,
                    style = KettuType.rowTitle,
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                if (official) {
                    MarketOfficialBadge(size = 13.dp)
                }
            }
            if (subtitle.isNotBlank()) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    if (statusDotTone != null) {
                        MarketStatusDot(tone = statusDotTone, size = 6.5.dp)
                    }
                    Text(
                        text = subtitle,
                        style = KettuType.facts,
                        color = colors.ink3,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
        if (trailing != null) {
            trailing()
        } else if (!tag.isNullOrBlank()) {
            val (fg, bg) = when (tagTone) {
                "warn" -> colors.warning to colors.warningTint
                "danger" -> colors.dangerStrong to colors.dangerTint
                "muted" -> colors.ink3 to colors.subtle
                else -> if (tagPositive) colors.success to colors.successTint else colors.primaryInk to colors.primaryBg
            }
            KettuTag(text = tag, color = fg, background = bg)
        }
        if (showChevron) {
            KettuIconView(icon = KettuIcon.ChevronRight, size = 15.dp, tint = colors.faint)
        }
    }
}

@Composable
internal fun MarketCardDivider(startIndent: Dp = 14.dp) {
    HorizontalDivider(
        modifier = Modifier.padding(start = startIndent),
        thickness = 0.5.dp,
        color = Palette.colors.lineSubtle,
    )
}

/** 警告/错误/信息提示横幅（文案包裹在 SelectionContainer 内且不包裹任何按钮）。 */
@Composable
internal fun MarketBanner(text: String, tone: String = "danger") {
    val colors = Palette.colors
    val (bg, border, fg) = when (tone) {
        "warn" -> Triple(colors.warningTint, colors.warning.copy(alpha = 0.25f), colors.warning)
        "info" -> Triple(colors.primaryBg, colors.control.copy(alpha = 0.25f), colors.primaryInk)
        else -> Triple(colors.dangerTint, colors.dangerBorder, colors.dangerStrong)
    }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(bg)
            .border(0.5.dp, border, RoundedCornerShape(12.dp))
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        KettuIconView(icon = KettuIcon.AlertCircle, size = 17.dp, tint = fg)
        SelectionContainer(modifier = Modifier.weight(1f)) {
            Text(text = text, style = KettuType.facts, color = fg)
        }
    }
}

/** 市场加载卡片（严禁圆圈 spinner，统一使用 Kettu 原生 3×3 九点阵 DotMatrix）。 */
@Composable
internal fun MarketLoadingCard(text: String) {
    val colors = Palette.colors
    KettuCard(modifier = Modifier.fillMaxWidth()) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            DotMatrix(size = 16.dp, color = colors.fox, animated = true)
            Text(text = text, style = KettuType.facts, color = colors.ink2)
        }
    }
}

/** 行内轻量九点阵加载指示器（用于弹窗/按钮/等待授权态）。 */
@Composable
internal fun MarketInlineLoading(text: String, color: Color = Palette.colors.fox) {
    val colors = Palette.colors
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        DotMatrix(size = 14.dp, color = color, animated = true)
        Text(text = text, style = KettuType.facts, color = colors.ink3)
    }
}

@Composable
internal fun WorkflowStatPill(label: String, value: String, modifier: Modifier = Modifier) {
    val colors = Palette.colors
    Column(
        modifier = modifier
            .clip(RoundedCornerShape(10.dp))
            .background(colors.subtle)
            .padding(horizontal = 10.dp, vertical = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(text = value, style = KettuType.navTitle, color = colors.ink)
        Text(text = label, style = KettuType.tag, color = colors.ink3)
    }
}

internal fun kindLabel(kind: String): String = when (kind) {
    "workflow" -> KettuStrings.t("Workflow")
    "skill" -> KettuStrings.t("Skill")
    "mcp-server" -> "MCP"
    "agent-plugin", "plugin" -> KettuStrings.t("Plugin")
    else -> kind
}

internal fun visibilityLabel(v: ListingVisibility): String = when (v) {
    ListingVisibility.EVERYONE -> KettuStrings.t("Public")
    ListingVisibility.UNLISTED -> KettuStrings.t("Unlisted")
    ListingVisibility.ONLY_ME -> KettuStrings.t("Only me")
}

internal fun runtimeTierLabel(tier: String?): String? = when (tier?.lowercase(Locale.ROOT)) {
    "content", "tier1" -> KettuStrings.t("Content pack")
    "sandbox", "tier2" -> KettuStrings.t("Sandboxed script")
    "native", "tier3" -> KettuStrings.t("Client native")
    else -> null
}

internal fun pluginStateTone(state: InstalledKettuPlugin.State): String = when (state) {
    InstalledKettuPlugin.State.READY -> "ok"
    InstalledKettuPlugin.State.NEEDS_SETUP -> "warn"
    InstalledKettuPlugin.State.ERROR -> "danger"
    InstalledKettuPlugin.State.OFF -> "idle"
}

internal fun pluginStateLabel(state: InstalledKettuPlugin.State): String = when (state) {
    InstalledKettuPlugin.State.READY -> KettuStrings.t("Ready")
    InstalledKettuPlugin.State.NEEDS_SETUP -> KettuStrings.t("Needs setup")
    InstalledKettuPlugin.State.ERROR -> KettuStrings.t("Error")
    InstalledKettuPlugin.State.OFF -> KettuStrings.t("Off")
}

internal fun mcpCheckTone(check: McpCheck?, on: Boolean): String {
    if (!on) return "idle"
    return when (check) {
        is McpCheck.Connected -> "ok"
        is McpCheck.NeedsSignIn -> "warn"
        is McpCheck.Error -> "danger"
        is McpCheck.ProjectOnly, is McpCheck.Checking, null -> "idle"
    }
}

internal fun mcpCheckSummary(check: McpCheck?, on: Boolean): String {
    if (!on) return KettuStrings.t("Off")
    return when (check) {
        is McpCheck.Checking -> KettuStrings.t("Checking…")
        is McpCheck.Connected -> KettuStrings.tf("%lld tools", check.tools)
        is McpCheck.NeedsSignIn -> KettuStrings.t("Needs sign-in")
        is McpCheck.ProjectOnly -> KettuStrings.t("Project folder only")
        is McpCheck.Error -> when (check.reason) {
            "command-not-found" -> KettuStrings.t("Command not found")
            "timeout" -> KettuStrings.t("Timed out")
            "http" -> check.status?.let { "HTTP $it" } ?: KettuStrings.t("HTTP error")
            "cannot-connect" -> KettuStrings.t("Cannot connect")
            "missing-variable" -> KettuStrings.t("Missing environment variable")
            else -> check.detail?.lineSequence()?.firstOrNull()?.take(60)?.takeIf { it.isNotBlank() }
                ?: KettuStrings.t("Exited with error")
        }
        null -> KettuStrings.t("Idle")
    }
}

internal fun formatMarketBytes(bytes: Int): String = when {
    bytes >= 1024 * 1024 -> String.format(Locale.US, "%.1f MB", bytes / (1024.0 * 1024.0))
    bytes >= 1024 -> String.format(Locale.US, "%.1f KB", bytes / 1024.0)
    else -> "$bytes B"
}

internal fun formatRelativeMillis(epochMs: Double, nowMs: Double = System.currentTimeMillis().toDouble()): String {
    val diffSec = abs(((nowMs - epochMs) / 1000.0).toLong())
    val isZh = KettuStrings.isChinese()
    return when {
        diffSec < 60L -> if (isZh) "刚刚" else "just now"
        diffSec < 3600L -> if (isZh) "${diffSec / 60L} 分钟前" else "${diffSec / 60L}m ago"
        diffSec < 86_400L -> if (isZh) "${diffSec / 3600L} 小时前" else "${diffSec / 3600L}h ago"
        else -> if (isZh) "${diffSec / 86_400L} 天前" else "${diffSec / 86_400L}d ago"
    }
}

internal fun openMarketExternalUrl(context: Context, url: String) {
    runCatching {
        context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
    }
}

// ============================================================================
// Redesign primitives (Android Material 3 + Kettu design system)
// ============================================================================

/** Grouped white surface card matching the 16dp corner radius for Android Marketplace lists. */
@Composable
internal fun MarketGroupedCard(
    modifier: Modifier = Modifier,
    padding: PaddingValues = PaddingValues(0.dp),
    content: @Composable androidx.compose.foundation.layout.ColumnScope.() -> Unit,
) {
    KettuCard(
        modifier = modifier.fillMaxWidth(),
        cornerRadius = 16.dp,
        padding = padding,
        content = content,
    )
}

/**
 * One row's part of a [MarketGroupedCard] that is spread over the entries of a lazy list. Each part
 * draws the card as if it went on past the edges it shares with its neighbours, and cuts it there, so
 * the parts together look like the one card.
 */
@Composable
internal fun MarketCardSlice(
    first: Boolean,
    last: Boolean,
    modifier: Modifier = Modifier,
    content: @Composable androidx.compose.foundation.layout.ColumnScope.() -> Unit,
) {
    val shape = RoundedCornerShape(16.dp)
    Box(
        modifier = modifier
            .fillMaxWidth()
            .drawWithContent {
                val beyond = CardSliceOverlap.toPx()
                clipRect(
                    left = -beyond,
                    top = if (first) -beyond else 0f,
                    right = size.width + beyond,
                    bottom = if (last) size.height + beyond else size.height,
                ) { this@drawWithContent.drawContent() }
            },
    ) {
        Box(
            Modifier
                .matchParentSize()
                .layout { measurable, constraints ->
                    val above = if (first) 0 else CardSliceOverlap.roundToPx()
                    val below = if (last) 0 else CardSliceOverlap.roundToPx()
                    val card = measurable.measure(
                        Constraints.fixed(constraints.maxWidth, constraints.maxHeight + above + below),
                    )
                    layout(constraints.maxWidth, constraints.maxHeight) { card.place(0, -above) }
                }
                .kettuRaised(raise = KettuRaise.Card, shape = shape, fill = Palette.colors.card),
        )
        // The first and last row's pressed look keeps to the card's corners.
        val top = if (first) 16.dp else 0.dp
        val bottom = if (last) 16.dp else 0.dp
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(topStart = top, topEnd = top, bottomStart = bottom, bottomEnd = bottom)),
            content = content,
        )
    }
}

/** More than the card's corners and its shadow, so neither shows where two parts meet. */
private val CardSliceOverlap = 24.dp

/** Discover section header with optional count, subtitle, and right-aligned "See all >" link. */
@Composable
internal fun MarketSectionHeader(
    title: String,
    count: Int? = null,
    subtitle: String? = null,
    seeAllLabel: String? = null,
    onSeeAll: (() -> Unit)? = null,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 4.dp),
        verticalAlignment = Alignment.Bottom,
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(
                    text = title,
                    style = KettuType.navTitle.copy(fontSize = 17.sp, fontWeight = FontWeight.Medium),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (count != null && count > 0) {
                    Text(
                        text = count.toString(),
                        style = KettuType.facts.copy(fontSize = 13.sp, fontWeight = FontWeight.Medium),
                        color = colors.faint,
                    )
                }
            }
            if (!subtitle.isNullOrBlank()) {
                Text(
                    text = subtitle,
                    style = KettuType.facts.copy(fontSize = 13.sp),
                    color = colors.ink2,
                )
            }
        }
        if (seeAllLabel != null && onSeeAll != null) {
            Row(
                modifier = Modifier
                    .clip(RoundedCornerShape(6.dp))
                    .clickable(onClick = onSeeAll)
                    .padding(horizontal = 4.dp, vertical = 2.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Text(
                    text = seeAllLabel,
                    style = KettuType.buttonSmall.copy(fontSize = 14.sp, fontWeight = FontWeight.Medium),
                    color = colors.control,
                )
                KettuIconView(icon = KettuIcon.ChevronRight, size = 14.dp, tint = colors.control)
            }
        }
    }
}

/** Sub-section group header used inside item pages, Installed, Your page, and sheets. */
@Composable
internal fun MarketGroupHeader(
    title: String,
    countText: String? = null,
    trailing: (@Composable () -> Unit)? = null,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Text(
            text = title,
            style = KettuType.section.copy(fontSize = 13.5.sp, fontWeight = FontWeight.Medium),
            color = colors.ink,
        )
        if (!countText.isNullOrBlank()) {
            Text(
                text = countText,
                style = KettuType.facts.copy(fontSize = 13.sp),
                color = colors.faint,
            )
        }
        Spacer(Modifier.weight(1f))
        if (trailing != null) {
            trailing()
        }
    }
}

/** Small 34dp pill tonal button used on Discover and Needs attention rows. */
@Composable
internal fun MarketTonalSmallButton(
    text: String,
    onClick: () -> Unit,
    enabled: Boolean = true,
    loading: Boolean = false,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(17.dp)
    Surface(
        modifier = Modifier
            .kettuPressScale(pressedScale = 0.96f, enabled = enabled && !loading)
            .height(34.dp)
            .clip(shape)
            .clickable(enabled = enabled && !loading, onClick = onClick),
        shape = shape,
        color = colors.primaryBg,
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 16.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            if (loading) {
                DotMatrix(size = 13.dp, color = colors.primaryInk, animated = true)
            } else {
                Text(
                    text = text,
                    style = KettuType.buttonSmall.copy(fontSize = 14.sp, fontWeight = FontWeight.Medium),
                    color = colors.primaryInk,
                    maxLines = 1,
                )
            }
        }
    }
}

/** Large 48dp rounded pill button (Primary filled blue, Tonal blue tint, or Plain text). */
internal enum class MarketPillButtonVariant { Primary, Tonal, Plain }

@Composable
internal fun MarketPillButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    variant: MarketPillButtonVariant = MarketPillButtonVariant.Primary,
    icon: KettuIcon? = null,
    enabled: Boolean = true,
    loading: Boolean = false,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(24.dp)
    val bg = when (variant) {
        MarketPillButtonVariant.Primary -> colors.control
        MarketPillButtonVariant.Tonal -> colors.primaryBg
        MarketPillButtonVariant.Plain -> Color.Transparent
    }
    val fg = when (variant) {
        MarketPillButtonVariant.Primary -> if (colors.isDark) Color(0xFF0A1424) else Color.White
        MarketPillButtonVariant.Tonal -> colors.primaryInk
        MarketPillButtonVariant.Plain -> colors.control
    }
    val interactive = enabled && !loading
    Surface(
        modifier = modifier
            .kettuPressScale(pressedScale = 0.97f, enabled = interactive)
            .height(48.dp)
            .alpha(if (enabled) 1f else 0.45f)
            .clip(shape)
            .clickable(enabled = interactive, onClick = onClick),
        shape = shape,
        color = bg,
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 18.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.Center,
        ) {
            if (loading) {
                DotMatrix(size = 16.dp, color = fg, animated = true)
                Spacer(Modifier.width(8.dp))
            } else if (icon != null) {
                KettuIconView(icon = icon, size = 18.dp, tint = fg)
                Spacer(Modifier.width(6.dp))
            }
            Text(
                text = text,
                style = KettuType.button.copy(fontSize = 15.sp, fontWeight = FontWeight.Medium),
                color = fg,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

/** Returns user-facing singular kind label for cards and item pages. */
internal fun kindDisplayLabel(kind: DiscoverKindFilter): String = when (kind) {
    DiscoverKindFilter.Plugins -> KettuStrings.t("Plugin")
    DiscoverKindFilter.Skills -> KettuStrings.t("Skill")
    DiscoverKindFilter.Mcp -> KettuStrings.t("MCP server")
    DiscoverKindFilter.Workflows -> KettuStrings.t("Workflow")
    DiscoverKindFilter.Themes -> KettuStrings.t("Theme")
    DiscoverKindFilter.All -> ""
}

/** Fallback icon for each Marketplace item kind. */
internal fun kindFallbackIcon(kind: DiscoverKindFilter): KettuIcon = when (kind) {
    DiscoverKindFilter.Plugins -> KettuIcon.Puzzle
    DiscoverKindFilter.Skills -> KettuIcon.Sparkles
    DiscoverKindFilter.Mcp -> KettuIcon.Mcp
    DiscoverKindFilter.Workflows -> KettuIcon.Workflow
    DiscoverKindFilter.Themes -> KettuIcon.Appearance
    DiscoverKindFilter.All -> KettuIcon.Marketplace
}

/** Compact lock + "Private" pill identifying `ListingVisibility.ONLY_ME` entries in Discover & search. */
@Composable
internal fun MarketPrivateBadge() {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .clip(RoundedCornerShape(5.dp))
            .background(colors.subtle)
            .padding(horizontal = 5.dp, vertical = 1.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(3.dp),
    ) {
        KettuIconView(icon = KettuIcon.Lock, size = 10.dp, tint = colors.ink2)
        Text(
            text = KettuStrings.t("Private"),
            style = KettuType.tag.copy(fontSize = 11.sp, fontWeight = FontWeight.Medium),
            color = colors.ink2,
            maxLines = 1,
        )
    }
}

/**
 * Unified Discover row (D2 & D3):
 * 44dp tile, name + optional verified badge, 2-line description, publisher · kind (+ installs for
 * community-only publishers), and a single Install or muted Installed action.
 */
@Composable
internal fun MarketDiscoverRow(
    entry: DiscoverEntry,
    omitKindInMeta: Boolean,
    installing: Boolean,
    onOpen: () -> Unit,
    onInstallClick: () -> Unit,
) {
    val colors = Palette.colors
    val quietTile = entry.iconUrl.isNullOrBlank() && entry.siteUrl.isNullOrBlank()
    val metaParts = buildList {
        add(entry.publisher)
        if (!omitKindInMeta) {
            val k = kindDisplayLabel(entry.filterKind)
            if (k.isNotEmpty()) add(k)
        }
        entry.communityInstalls?.let { n ->
            add(KettuStrings.tf("%@ installs", formatCompactInstalls(n)))
        }
    }.joinToString(" · ")

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onOpen)
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        MarketIconTile(
            title = entry.title,
            iconUrl = entry.iconUrl,
            siteUrl = entry.siteUrl,
            fallbackIcon = kindFallbackIcon(entry.filterKind),
            size = 44.dp,
            cornerRadius = 12.dp,
            accentBackground = if (quietTile) colors.subtle else colors.card,
            accentTint = if (quietTile) colors.ink2 else colors.ink,
            useInitialFallback = false,
        )
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                Text(
                    text = entry.title,
                    style = KettuType.rowTitle.copy(fontSize = 16.sp, fontWeight = FontWeight.Medium),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                if (entry.verified) {
                    MarketOfficialBadge(size = 15.dp)
                }
            }
            if (entry.description.isNotBlank()) {
                Text(
                    text = entry.description,
                    style = KettuType.facts.copy(fontSize = 14.sp, lineHeight = 19.sp),
                    color = colors.ink2,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            if (entry.isPrivate || metaParts.isNotEmpty()) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    modifier = Modifier.padding(top = 2.dp),
                ) {
                    if (entry.isPrivate) {
                        MarketPrivateBadge()
                    }
                    if (metaParts.isNotEmpty()) {
                        Text(
                            text = metaParts,
                            style = KettuType.facts.copy(fontSize = 12.5.sp),
                            color = colors.faint,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f, fill = false),
                        )
                    }
                }
            }
        }
        if (entry.isInstalled) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                KettuIconView(icon = KettuIcon.Check, size = 15.dp, tint = colors.ink2)
                Text(
                    text = KettuStrings.t("Installed"),
                    style = KettuType.facts.copy(fontSize = 14.sp),
                    color = colors.ink2,
                    maxLines = 1,
                )
            }
        } else {
            MarketTonalSmallButton(
                text = KettuStrings.t("Install"),
                loading = installing,
                onClick = onInstallClick,
            )
        }
    }
}

/** Inline orange warning marker (icon + short 2-3 word label). Never uses a left card stripe. */
@Composable
internal fun MarketWarningInline(text: String) {
    val colors = Palette.colors
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        KettuIconView(icon = KettuIcon.Alert, size = 14.dp, tint = colors.att)
        Text(
            text = text,
            style = KettuType.facts.copy(fontSize = 13.5.sp, fontWeight = FontWeight.Medium),
            color = colors.att,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/** Compact dot-prefixed status pill ("warn", "ok", "info", "danger", "muted"). */
@Composable
internal fun MarketStatusPill(
    text: String,
    tone: String,
) {
    val colors = Palette.colors
    val fg = when (tone) {
        "warn" -> colors.att
        "ok" -> colors.added
        "info" -> colors.primaryInk
        "danger" -> colors.dangerStrong
        else -> colors.ink2
    }
    val bg = when (tone) {
        "warn" -> colors.att.copy(alpha = 0.12f)
        "ok" -> colors.added.copy(alpha = 0.12f)
        "info" -> colors.primaryBg
        "danger" -> colors.dangerTint
        else -> colors.subtle
    }
    Row(
        modifier = Modifier
            .height(22.dp)
            .clip(RoundedCornerShape(11.dp))
            .background(bg)
            .padding(horizontal = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        Box(
            modifier = Modifier
                .size(6.dp)
                .clip(CircleShape)
                .background(fg),
        )
        Text(
            text = text,
            style = KettuType.tag.copy(fontSize = 12.sp, fontWeight = FontWeight.Medium),
            color = fg,
            maxLines = 1,
        )
    }
}

/** Overlapping row of circular agent marks for facts strips and item rows. */
@Composable
internal fun MarketAgentMarksStack(
    agentIds: List<String>,
    maxShown: Int = 4,
) {
    val colors = Palette.colors
    val shown = agentIds.take(maxShown)
    if (shown.isEmpty()) return
    Row(verticalAlignment = Alignment.CenterVertically) {
        shown.forEachIndexed { idx, agentId ->
            Box(
                modifier = Modifier
                    .offset(x = (-4 * idx).dp)
                    .size(20.dp)
                    .clip(CircleShape)
                    .background(colors.card)
                    .border(1.5.dp, colors.card, CircleShape),
                contentAlignment = Alignment.Center,
            ) {
                AgentMark(agentId = agentId, size = 14.dp)
            }
        }
    }
}

/** Leading-radio choice row matching Android Material 3 sheet conventions. */
@Composable
internal fun MarketRadioRow(
    selected: Boolean,
    title: String,
    subtitle: String? = null,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .selectable(selected = selected, role = Role.RadioButton, onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 13.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Box(
            modifier = Modifier
                .size(20.dp)
                .clip(CircleShape)
                .border(2.dp, if (selected) colors.control else colors.faint, CircleShape),
            contentAlignment = Alignment.Center,
        ) {
            if (selected) {
                Box(
                    modifier = Modifier
                        .size(10.dp)
                        .clip(CircleShape)
                        .background(colors.control),
                )
            }
        }
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                text = title,
                style = KettuType.body.copy(fontSize = 15.sp, fontWeight = FontWeight.Normal),
                color = colors.ink,
            )
            if (!subtitle.isNullOrBlank()) {
                Text(
                    text = subtitle,
                    style = KettuType.facts.copy(fontSize = 13.sp, lineHeight = 18.sp),
                    color = colors.ink2,
                )
            }
        }
    }
}

/** Android ModalBottomSheet header: leading circular X close button and centered title/subtitle. */
@Composable
internal fun MarketSheetHeader(
    title: String,
    subtitleContent: (@Composable () -> Unit)? = null,
    onClose: () -> Unit,
) {
    val colors = Palette.colors
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 14.dp, vertical = 4.dp)
            .height(if (subtitleContent != null) 54.dp else 44.dp),
    ) {
        Box(
            modifier = Modifier
                .align(Alignment.CenterStart)
                .size(34.dp)
                .clip(CircleShape)
                .background(colors.card)
                .border(0.5.dp, colors.line, CircleShape)
                .clickable(onClick = onClose),
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(icon = KettuIcon.Close, size = 16.dp, tint = colors.ink)
        }
        Column(
            modifier = Modifier
                .align(Alignment.Center)
                .padding(horizontal = 44.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            if (title.isNotEmpty()) {
                Text(
                    text = title,
                    style = KettuType.navTitle.copy(fontSize = 17.sp, fontWeight = FontWeight.Medium),
                    color = colors.ink,
                    textAlign = TextAlign.Center,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            subtitleContent?.invoke()
        }
    }
}

/** Bottom Material 3 dark Snackbar with an optional action button (e.g. "Change"). */
@Composable
internal fun MarketSnackbarBar(
    message: String,
    actionLabel: String? = null,
    onAction: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    Surface(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 12.dp),
        shape = RoundedCornerShape(4.dp),
        color = Color(0xFF313033),
        shadowElevation = 4.dp,
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 16.dp, end = 8.dp, top = 8.dp, bottom = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(
                text = message,
                style = KettuType.facts.copy(fontSize = 14.sp, lineHeight = 19.sp),
                color = Color(0xFFF4EFF4),
                modifier = Modifier.weight(1f),
            )
            if (actionLabel != null && onAction != null) {
                Text(
                    text = actionLabel,
                    style = KettuType.buttonSmall.copy(fontSize = 14.sp, fontWeight = FontWeight.Medium),
                    color = Color(0xFFA8C7FA),
                    modifier = Modifier
                        .clip(RoundedCornerShape(4.dp))
                        .clickable(onClick = onAction)
                        .padding(horizontal = 8.dp, vertical = 6.dp),
                )
            }
        }
    }
}

/** Dark Kettu brand tile for the "Built into Tutti" row. */
@Composable
internal fun MarketKettuTile(size: Dp = 44.dp) {
    KettuBrandIcon(
        size = size,
        elevated = false,
    )
}

/** Formats an ISO-8601 timestamp into a short date such as "Nov 28" (or null if unparseable). */
internal fun formatIsoShortDate(iso: String?): String? {
    if (iso.isNullOrBlank()) return null
    return runCatching {
        val instant = Instant.parse(iso)
        val formatter = DateTimeFormatter.ofPattern("MMM d", Locale.US).withZone(ZoneId.systemDefault())
        formatter.format(instant)
    }.getOrNull()
}

