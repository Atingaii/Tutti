package cn.sparkon.tutti.ui.settings
import cn.sparkon.tutti.ui.common.rememberTopSafeInsetDp
import cn.sparkon.tutti.ui.common.topSafeInsetPadding

import android.Manifest
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.appcompat.app.AppCompatActivity
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.GenericShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.BuildConfig
import cn.sparkon.tutti.R
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.OwnRelayDiscoveryStore
import cn.sparkon.tutti.app.OwnRelayDiscoverySummary
import cn.sparkon.tutti.app.RelayDisplay
import cn.sparkon.tutti.app.YouSubPage
import cn.sparkon.tutti.system.BiometricAuthOutcome
import cn.sparkon.tutti.system.BiometricHelper
import cn.sparkon.tutti.system.KettuAppIcon
import cn.sparkon.tutti.system.OemLiveUpdates
import cn.sparkon.tutti.system.failureForAuthOutcome
import cn.sparkon.tutti.system.requiresUnlockToAllowExternally
import cn.sparkon.tutti.app.MarketTabKind
import cn.sparkon.tutti.app.runCatchingActive
import cn.sparkon.tutti.theme.AppearanceMode
import cn.sparkon.tutti.theme.KettuBrandIcon
import cn.sparkon.tutti.theme.KettuProtectedSurface
import cn.sparkon.tutti.theme.previewDrawableRes
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuMonoFont
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.TextSizeStep
import cn.sparkon.tutti.theme.displayedTextSizePercent
import cn.sparkon.tutti.theme.ThemeFontPreference
import cn.sparkon.tutti.theme.ThemePreviewColors
import cn.sparkon.tutti.theme.rememberThemeStore
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.marketplace.BrokenThemeRecoveryCard
import cn.sparkon.tutti.ui.marketplace.ThemeCardSwatch
import cn.sparkon.tutti.ui.marketplace.ThemePresentation
import sh.kettu.kit.model.KettuThemeMode
import cn.sparkon.tutti.ui.common.AccountAvatar
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.ConcentricLimitRings
import cn.sparkon.tutti.ui.common.ConnectionStatusDot
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuGlassIconButton
import cn.sparkon.tutti.ui.common.KettuGlassStyle
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuStepSlider
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.kettuSwitchRow
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.LinkConfirmationDialog
import cn.sparkon.tutti.ui.common.LocalKettuHazeState
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.PHONE_TOP_BAR_HEIGHT_DP
import cn.sparkon.tutti.ui.common.kettuGlass
import cn.sparkon.tutti.ui.common.kettuHazeSource
import cn.sparkon.tutti.ui.common.rememberKettuHazeState
import cn.sparkon.tutti.ui.common.rememberLazyListScrolledState
import cn.sparkon.tutti.ui.hosts.HostBanner
import cn.sparkon.tutti.ui.main.LocalTabletDetailHasBack
import cn.sparkon.tutti.ui.main.LocalTabletSidebarDocked
import cn.sparkon.tutti.ui.main.LocalTabletSidebarOpen
import cn.sparkon.tutti.ui.main.LocalTabletSidebarToggle
import cn.sparkon.tutti.ui.main.TabletSidebarToggleButton
import cn.sparkon.tutti.ui.hosts.OwnRelayDiscoverySetupSheet
import cn.sparkon.tutti.ui.hosts.formatOwnRelayDiscoverySummary
import cn.sparkon.tutti.ui.hosts.routePillColors
import cn.sparkon.tutti.ui.usage.planPoolSubject
import sh.kettu.kit.account.AccountClient
import sh.kettu.kit.account.AccountStatus
import sh.kettu.kit.account.SignInFailure
import sh.kettu.kit.account.SignedInAccount
import sh.kettu.kit.account.SignedOutReason
import sh.kettu.kit.client.routines
import sh.kettu.kit.model.HostPlanSnapshot
import sh.kettu.kit.model.InstalledTheme
import sh.kettu.kit.model.KettuThemeConstants
import sh.kettu.kit.model.PlanLimitDisplayMode
import sh.kettu.kit.model.Routine
import sh.kettu.kit.model.RunningSendMode
import sh.kettu.kit.model.pickFullestPlanLimit as pickKitFullestPlanLimit
import sh.kettu.kit.remote.HostReach
import sh.kettu.kit.remote.OwnRelay
import sh.kettu.kit.remote.OwnRelayStatus
import sh.kettu.kit.remote.Relay
import sh.kettu.kit.remote.RelayGroup
import sh.kettu.kit.remote.RelayHostSnapshot
import sh.kettu.kit.remote.RelayPreference
import sh.kettu.kit.remote.RelayRegionService
import sh.kettu.kit.remote.RelayRegions
import sh.kettu.kit.remote.RelayUse
import java.text.DateFormat
import java.text.DecimalFormat
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.concurrent.TimeUnit
import kotlin.math.roundToInt

// ============================================================================
// 共享常量与设置持久化辅助
// ============================================================================

internal const val KETTU_GITHUB_URL = "https://github.com/Atingaii/Tutti"
internal const val KETTU_WEBSITE_URL = "https://tutti.sparkon.cn"

/** 获取当前设备向主机展示的默认设备名。 */
internal fun effectiveDeviceName(chosen: String?): String =
    cn.sparkon.tutti.app.effectiveDeviceName(chosen)

/** 按当前界面语言返回语言名称（供 You 与 Appearance 行尾展示）。 */
internal fun shownLanguageLabel(localeCode: String): String = when (localeCode) {
    "en" -> "English"
    "zh-CN", "zh-Hans", "zh" -> "简体中文"
    else -> if (Locale.getDefault().language.startsWith("zh")) "简体中文" else "English"
}

/** 将字节数格式化为易读体积字符串（B / KB / MB / GB）。 */
internal fun formatByteSize(bytes: Long): String {
    val safe = bytes.coerceAtLeast(0L)
    if (safe < 1024L) return "$safe B"
    val df = DecimalFormat("0.#")
    val kb = safe / 1024.0
    if (kb < 1024.0) return "${df.format(kb)} KB"
    val mb = kb / 1024.0
    if (mb < 1024.0) return "${df.format(mb)} MB"
    val gb = mb / 1024.0
    return "${df.format(gb)} GB"
}

/**
 * 将套餐云存储配额按易读单位格式化（修复 android#89）：
 * - 已用 0 字节展示 `"0 / 1 GB"`（中文）或 `"0 of 1 GB"`（英文）；
 * - 非零但在套餐单位下会四舍五入为 0 时，保留自身较小单位（如 `"15.2 MB / 1 GB"`）；
 * - 其余展示 `"0.2 / 1 GB"` / `"0.2 of 1 GB"`。
 */
internal fun formatPlanStorage(usedBytes: Long, limitBytes: Long): String {
    val safeUsed = usedBytes.coerceAtLeast(0L)
    val safeLimit = limitBytes.coerceAtLeast(1L)
    val (unit, scale) = when {
        safeLimit >= (1L shl 40) -> "TB" to (1L shl 40).toDouble()
        safeLimit >= (1L shl 30) -> "GB" to (1L shl 30).toDouble()
        else -> "MB" to (1L shl 20).toDouble()
    }
    val df = DecimalFormat("0.#")
    val limitStr = df.format(safeLimit / scale)
    val sep = if (KettuStrings.isChinese()) " / " else " of "
    if (safeUsed == 0L) {
        return "0$sep$limitStr $unit"
    }
    val usedStr = df.format(safeUsed / scale)
    if (usedStr == "0") {
        return "${formatByteSize(safeUsed)}$sep$limitStr $unit"
    }
    return "$usedStr$sep$limitStr $unit"
}

/** 将账号设备最后活跃时间戳格式化为 Now / 当天时间 / Yesterday / 月日。 */
internal fun formatClientLastSeen(epochMs: Long?): String? {
    if (epochMs == null || epochMs <= 0L) return null
    val nowMs = System.currentTimeMillis()
    if (nowMs - epochMs < 5 * 60_000L) return KettuStrings.t("Now")
    val target = Calendar.getInstance().apply { timeInMillis = epochMs }
    val today = Calendar.getInstance()
    val isZh = KettuStrings.isChinese()
    val locale = if (isZh) Locale.SIMPLIFIED_CHINESE else Locale.US
    val sameDay = target.get(Calendar.YEAR) == today.get(Calendar.YEAR) &&
        target.get(Calendar.DAY_OF_YEAR) == today.get(Calendar.DAY_OF_YEAR)
    if (sameDay) {
        return DateFormat.getTimeInstance(DateFormat.SHORT, locale).format(Date(epochMs))
    }
    val yesterday = Calendar.getInstance().apply { add(Calendar.DAY_OF_YEAR, -1) }
    val isYesterday = target.get(Calendar.YEAR) == yesterday.get(Calendar.YEAR) &&
        target.get(Calendar.DAY_OF_YEAR) == yesterday.get(Calendar.DAY_OF_YEAR)
    if (isYesterday) return KettuStrings.t("Yesterday")
    val pattern = if (isZh) "M月d日" else "MMM d"
    return SimpleDateFormat(pattern, locale).format(Date(epochMs))
}

/** 在外部浏览器中安全打开确认后的链接。 */
internal fun openExternalUrl(context: Context, url: String) {
    runCatching {
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        context.startActivity(intent)
    }
}

/** Opens Android's per-app notification settings screen. */
internal fun openAppNotificationSettings(context: Context) {
    val intent = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
        putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }
    runCatching { context.startActivity(intent) }.onFailure {
        val fallback = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
            data = Uri.fromParts("package", context.packageName, null)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        runCatching { context.startActivity(fallback) }
    }
}

/** 打开 Android 16+ 实时更新 / ColorOS 流体云系统授权页，不支持或跳转失败时安全兜底至通知设置。 */
internal fun openPromotedNotificationSettings(context: Context) {
    OemLiveUpdates.openFluidCloudSettings(context)
}

/** Localized display names for all selectable app icons. */
internal fun KettuAppIcon.localizedLabel(): String = if (KettuStrings.isChinese()) {
    when (this) {
        KettuAppIcon.Default -> "Tutti"
        KettuAppIcon.Ink -> "墨黑"
        KettuAppIcon.Paper -> "素纸"
        KettuAppIcon.OrangeFlat -> "扁平橙"
        KettuAppIcon.InkSheets -> "叠纸黑"
        KettuAppIcon.PaperSheets -> "叠纸白"
        KettuAppIcon.OrigamiKettu -> "折纸橙"
        KettuAppIcon.OrigamiWarm -> "折纸暖杏"
        KettuAppIcon.OrigamiOrange -> "折纸白狐"
        KettuAppIcon.OrigamiInk -> "折纸墨黑"
        KettuAppIcon.OrigamiPaper -> "折纸素纸"
        KettuAppIcon.OrigamiNight -> "折纸雪夜"
        KettuAppIcon.OrigamiSage -> "折纸松青"
        KettuAppIcon.OrigamiIndigo -> "折纸靛蓝"
        KettuAppIcon.OrigamiRose -> "折纸玫红"
        KettuAppIcon.CurledWarm -> "卷尾暖橙"
        KettuAppIcon.CurledNight -> "卷尾夜橙"
        KettuAppIcon.CurledSnow -> "卷尾白狐"
        KettuAppIcon.CurledInk -> "卷尾墨狐"
    }
} else {
    label
}

/** 外观模式双语显示名。 */
internal fun AppearanceMode.localizedName(): String = when (this) {
    AppearanceMode.System -> KettuStrings.t("System")
    AppearanceMode.Light -> KettuStrings.t("Light")
    AppearanceMode.Dark -> KettuStrings.t("Dark")
}

/** 7 档字号双语显示名。 */
internal fun TextSizeStep.localizedName(): String = if (KettuStrings.isChinese()) {
    when (this) {
        TextSizeStep.XSmall -> "特小"
        TextSizeStep.Small -> "小"
        TextSizeStep.Medium -> "适中"
        TextSizeStep.Large -> "标准"
        TextSizeStep.XLarge -> "偏大"
        TextSizeStep.XXLarge -> "大号"
        TextSizeStep.XXXLarge -> "特大"
    }
} else {
    label
}

/** 将登录失败枚举映射为清晰可读的提示说明。 */
internal fun SignInFailure.localizedNotice(): String = when (this) {
    SignInFailure.NETWORK -> if (KettuStrings.isChinese()) {
        "无法连接到 Tutti 账号服务，请检查网络后重试。"
    } else {
        "Could not reach Tutti right now. Check your network and try again."
    }
    SignInFailure.DEVICE_LIMIT -> if (KettuStrings.isChinese()) {
        "账号已达到套餐设备上限，请前往 Tutti 移除闲置电脑后再试。"
    } else {
        "All device slots on your plan are in use. Sign out an old device in Tutti and try again."
    }
    SignInFailure.DISABLED -> if (KettuStrings.isChinese()) {
        "此 Tutti 账号已被停用。"
    } else {
        "This Tutti account has been disabled."
    }
    SignInFailure.SERVICE -> if (KettuStrings.isChinese()) {
        "账号服务暂时返回异常，请稍后再试。"
    } else {
        "The Tutti account service returned an error. Please try again."
    }
    SignInFailure.LOCAL -> if (KettuStrings.isChinese()) {
        "未能启动系统浏览器完成登录，请稍后重试。"
    } else {
        "Could not open the browser sign-in flow on this device."
    }
}

/** 映射账号自动登出原因说明。 */
internal fun SignedOutReason.localizedNotice(): String = if (KettuStrings.isChinese()) {
    when (this) {
        SignedOutReason.ACCOUNT_PAGE -> "这台设备已在账号网页端被下线。"
        SignedOutReason.ADMIN -> "管理员已结束这台设备的登录状态。"
        SignedOutReason.DISABLED -> "该账号当前已被停用。"
        SignedOutReason.REUSED -> "检测到刷新令牌异常，为保护安全已自动退出，请重新登录。"
        SignedOutReason.EXPIRED -> "登录已过期，请重新登录。"
        SignedOutReason.INVALID -> "登录态已失效，请重新登录。"
    }
} else {
    when (this) {
        SignedOutReason.ACCOUNT_PAGE -> "This device was signed out from Tutti."
        SignedOutReason.ADMIN -> "This session was ended by an administrator."
        SignedOutReason.DISABLED -> "This account has been disabled."
        SignedOutReason.REUSED -> "Signed out automatically to protect your account. Please sign in again."
        SignedOutReason.EXPIRED -> "Your sign-in expired. Please sign in again."
        SignedOutReason.INVALID -> "Your sign-in is no longer valid. Please sign in again."
    }
}

// ============================================================================
// 共享设置表单基础组件（1:1 对齐 iOS Form 卡片语言）
// ============================================================================

/**
 * Unified settings top bar: `48.dp` hit target around a `38.dp` Liquid Glass back button,
 * mathematically centered title/subtitle with symmetrical `48.dp` trailing slot, blending seamlessly
 * into `colors.desk` at rest and cross-fading a `KettuGlassStyle.Bar` veil + `0.5.dp` hairline once
 * scrolled.
 */
@Composable
internal fun SettingsTopBar(
    title: String,
    subtitle: String? = null,
    onBack: () -> Unit,
    trailing: (@Composable () -> Unit)? = null,
    scrolled: Boolean = false,
    overlaid: Boolean = false,
    surfaceColor: Color = Palette.colors.desk,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val veilAlpha by animateFloatAsState(
        targetValue = if (scrolled) 1f else 0f,
        animationSpec = tween(durationMillis = 160),
        label = "settingsTopBarVeil",
    )

    Box(
        modifier = modifier
            .fillMaxWidth()
            .then(if (!overlaid) Modifier.background(surfaceColor) else Modifier),
    ) {
        if (veilAlpha > 0.001f) {
            Box(
                modifier = Modifier
                    .matchParentSize()
                    .kettuGlass(
                        shape = RectangleShape,
                        style = KettuGlassStyle.Bar,
                        alpha = veilAlpha,
                    ),
            )
        }
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .topSafeInsetPadding(),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(PHONE_TOP_BAR_HEIGHT_DP.dp)
                    .padding(horizontal = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                val tabletSidebarToggle = LocalTabletSidebarToggle.current
                val tabletSidebarOpen = LocalTabletSidebarOpen.current
                val tabletSidebarDocked = LocalTabletSidebarDocked.current
                val tabletDetailHasBack = LocalTabletDetailHasBack.current
                if (tabletSidebarToggle != null) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(2.dp),
                    ) {
                        TabletSidebarToggleButton(
                            isOpen = tabletSidebarOpen,
                            onClick = tabletSidebarToggle,
                        )
                        if (!tabletSidebarDocked || tabletDetailHasBack) {
                            KettuGlassIconButton(
                                icon = KettuIcon.Back,
                                contentDescription = KettuStrings.t("Back"),
                                onClick = onBack,
                                badgeCutoutColor = surfaceColor,
                            )
                        }
                    }
                } else {
                    KettuGlassIconButton(
                        icon = KettuIcon.Back,
                        contentDescription = KettuStrings.t("Back"),
                        onClick = onBack,
                        badgeCutoutColor = surfaceColor,
                    )
                }
                Column(
                    modifier = Modifier
                        .weight(1f)
                        .padding(horizontal = 8.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Text(
                        text = title,
                        style = KettuType.navTitle,
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (!subtitle.isNullOrBlank()) {
                        Text(
                            text = subtitle,
                            style = KettuType.tag,
                            color = colors.ink3,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                if (trailing != null) {
                    Box(
                        modifier = Modifier.widthIn(min = 48.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        trailing()
                    }
                } else {
                    Spacer(Modifier.size(48.dp))
                }
            }
            if (veilAlpha > 0.001f) {
                HorizontalDivider(
                    thickness = 0.5.dp,
                    color = colors.lineSubtle.copy(alpha = colors.lineSubtle.alpha * veilAlpha),
                )
            }
        }
    }
}

/**
 * Shared scroll-glass settings scaffold: pairs a live Haze-sourced [LazyColumn] on `colors.desk`
 * with an overlaid [SettingsTopBar] whose glass veil and `0.5.dp` hairline cross-fade in on scroll.
 */
@Composable
internal fun SettingsLazyPage(
    title: String,
    onBack: () -> Unit,
    subtitle: String? = null,
    trailing: (@Composable () -> Unit)? = null,
    horizontalPadding: Dp = 16.dp,
    topPadding: Dp = 14.dp,
    bottomPadding: Dp = 36.dp,
    itemSpacing: Dp = 20.dp,
    content: LazyListScope.() -> Unit,
) {
    val colors = Palette.colors
    val hazeState = rememberKettuHazeState()
    val listState = rememberLazyListState()
    val scrolled by rememberLazyListScrolledState(listState)
    val statusTop = rememberTopSafeInsetDp()
    val navBottom = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()

    CompositionLocalProvider(LocalKettuHazeState provides hazeState) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(colors.desk),
        ) {
            LazyColumn(
                state = listState,
                modifier = Modifier
                    .fillMaxSize()
                    .kettuHazeSource(hazeState),
                contentPadding = PaddingValues(
                    start = horizontalPadding,
                    end = horizontalPadding,
                    top = statusTop + PHONE_TOP_BAR_HEIGHT_DP.dp + topPadding,
                    bottom = navBottom + bottomPadding,
                ),
                verticalArrangement = Arrangement.spacedBy(itemSpacing),
                content = content,
            )

            SettingsTopBar(
                title = title,
                subtitle = subtitle,
                onBack = onBack,
                trailing = trailing,
                scrolled = scrolled,
                overlaid = true,
                surfaceColor = colors.desk,
                modifier = Modifier.align(Alignment.TopCenter),
            )
        }
    }
}

/** 分组表单容器：支持标题行（含右侧附加控件）、白色圆角发丝描边卡片与底部脚注。 */
@Composable
internal fun SettingsGroupSection(
    header: String? = null,
    headerTrailing: (@Composable () -> Unit)? = null,
    footer: String? = null,
    footerColor: Color = Palette.colors.ink3,
    contentPadding: PaddingValues = PaddingValues(0.dp),
    content: @Composable ColumnScope.() -> Unit,
) {
    val colors = Palette.colors
    Column(modifier = Modifier.fillMaxWidth()) {
        if (!header.isNullOrBlank() || headerTrailing != null) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 6.dp, end = 6.dp, bottom = 7.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (!header.isNullOrBlank()) {
                    Text(
                        text = header,
                        style = KettuType.section,
                        color = colors.ink3,
                        modifier = Modifier.weight(1f),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                } else {
                    Spacer(Modifier.weight(1f))
                }
                headerTrailing?.invoke()
            }
        }
        KettuCard(
            modifier = Modifier.fillMaxWidth(),
            cornerRadius = 15.dp,
            padding = contentPadding,
            content = content,
        )
        if (!footer.isNullOrBlank()) {
            Text(
                text = footer,
                style = KettuType.facts,
                color = footerColor,
                modifier = Modifier.padding(start = 8.dp, end = 8.dp, top = 7.dp),
            )
        }
    }
}

/** 设置分组内部缩进发丝分割线。 */
@Composable
internal fun SettingsRowDivider(startIndent: Dp = 48.dp) {
    HorizontalDivider(
        modifier = Modifier.padding(start = startIndent),
        thickness = 0.5.dp,
        color = Palette.colors.lineSubtle,
    )
}

internal data class SettingsRowDualSlotBudgets(
    val leftMaxWidth: Int,
    val rightMaxWidth: Int,
    val gapPx: Int,
)

internal const val SETTINGS_ROW_SHORTER_SLOT_MAX_FRACTION = 0.55f

/**
 * Allocates horizontal width budgets for a two-slot settings row (title/subtitle on the left,
 * value/trailing on the right):
 * - When both fit within `availableWidth - gapPx`, both receive at least their intrinsic widths
 *   so neither truncates and they sit flush at opposite ends with zero waste.
 * - When they conflict, the shorter side is preserved in full up to `shorterMaxFraction` (55%) of
 *   the usable width and the longer side receives the entire remainder to ellipsize cleanly.
 */
internal fun computeSettingsRowDualSlotBudgets(
    availableWidth: Int,
    gapPx: Int,
    leftIntrinsicWidth: Int,
    rightIntrinsicWidth: Int,
    shorterMaxFraction: Float = SETTINGS_ROW_SHORTER_SLOT_MAX_FRACTION,
): SettingsRowDualSlotBudgets {
    val total = availableWidth.coerceAtLeast(0)
    if (total == 0) return SettingsRowDualSlotBudgets(0, 0, 0)
    val left = leftIntrinsicWidth.coerceAtLeast(0)
    val right = rightIntrinsicWidth.coerceAtLeast(0)
    if (right == 0) return SettingsRowDualSlotBudgets(leftMaxWidth = total, rightMaxWidth = 0, gapPx = 0)
    if (left == 0) return SettingsRowDualSlotBudgets(leftMaxWidth = 0, rightMaxWidth = total, gapPx = 0)

    val effectiveGap = gapPx.coerceIn(0, total)
    val usable = (total - effectiveGap).coerceAtLeast(0)
    if (left + right <= usable) {
        val slack = usable - left - right
        val leftSlack = slack / 2
        return SettingsRowDualSlotBudgets(
            leftMaxWidth = left + leftSlack,
            rightMaxWidth = right + (slack - leftSlack),
            gapPx = effectiveGap,
        )
    }

    val cap = (usable * shorterMaxFraction.coerceIn(0f, 1f)).toInt().coerceIn(0, usable)
    return if (left <= right) {
        val leftMax = left.coerceAtMost(cap)
        SettingsRowDualSlotBudgets(
            leftMaxWidth = leftMax,
            rightMaxWidth = (usable - leftMax).coerceAtLeast(0),
            gapPx = effectiveGap,
        )
    } else {
        val rightMax = right.coerceAtMost(cap)
        SettingsRowDualSlotBudgets(
            leftMaxWidth = (usable - rightMax).coerceAtLeast(0),
            rightMaxWidth = rightMax,
            gapPx = effectiveGap,
        )
    }
}

@Composable
private fun SettingsRowDualSlotLayout(
    gap: Dp,
    modifier: Modifier = Modifier,
    left: @Composable () -> Unit,
    right: @Composable () -> Unit,
) {
    Layout(
        content = {
            left()
            Box(contentAlignment = Alignment.CenterEnd) {
                right()
            }
        },
        modifier = modifier,
    ) { measurables, constraints ->
        val leftMeasurable = measurables[0]
        val rightMeasurable = measurables[1]
        val gapPx = gap.roundToPx().coerceAtLeast(0)
        val maxH = constraints.maxHeight

        if (!constraints.hasBoundedWidth) {
            val childConstraints = constraints.copy(minWidth = 0, minHeight = 0)
            val leftPlaceable = leftMeasurable.measure(childConstraints)
            val rightPlaceable = rightMeasurable.measure(childConstraints)
            val effectiveGap = if (leftPlaceable.width > 0 && rightPlaceable.width > 0) gapPx else 0
            val width = (leftPlaceable.width + effectiveGap + rightPlaceable.width)
                .coerceAtLeast(constraints.minWidth)
            val height = maxOf(leftPlaceable.height, rightPlaceable.height)
                .coerceIn(constraints.minHeight, maxH)
            return@Layout layout(width, height) {
                leftPlaceable.placeRelative(0, (height - leftPlaceable.height) / 2)
                rightPlaceable.placeRelative(
                    (width - rightPlaceable.width).coerceAtLeast(0),
                    (height - rightPlaceable.height) / 2,
                )
            }
        }

        val totalWidth = constraints.maxWidth
        val budgets = computeSettingsRowDualSlotBudgets(
            availableWidth = totalWidth,
            gapPx = gapPx,
            leftIntrinsicWidth = leftMeasurable.maxIntrinsicWidth(maxH),
            rightIntrinsicWidth = rightMeasurable.maxIntrinsicWidth(maxH),
        )
        val leftPlaceable = leftMeasurable.measure(
            Constraints(minWidth = 0, maxWidth = budgets.leftMaxWidth, minHeight = 0, maxHeight = maxH),
        )
        val rightPlaceable = rightMeasurable.measure(
            Constraints(minWidth = 0, maxWidth = budgets.rightMaxWidth, minHeight = 0, maxHeight = maxH),
        )
        val height = maxOf(leftPlaceable.height, rightPlaceable.height)
            .coerceIn(constraints.minHeight, maxH)
        layout(totalWidth, height) {
            leftPlaceable.placeRelative(0, (height - leftPlaceable.height) / 2)
            rightPlaceable.placeRelative(
                (totalWidth - rightPlaceable.width).coerceAtLeast(0),
                (height - rightPlaceable.height) / 2,
            )
        }
    }
}

/** Standard settings row (leading icon/badge + title/subtitle + trailing value/widget + chevron/external). */
@Composable
internal fun SettingsItemRow(
    title: String,
    subtitle: String? = null,
    icon: KettuIcon? = null,
    iconTint: Color = Palette.colors.iconInk,
    leading: (@Composable () -> Unit)? = null,
    value: String? = null,
    valueColor: Color = Palette.colors.ink2,
    trailing: (@Composable () -> Unit)? = null,
    showChevron: Boolean = false,
    showExternal: Boolean = false,
    titleColor: Color = Palette.colors.ink,
    enabled: Boolean = true,
    onClick: (() -> Unit)? = null,
) {
    val colors = Palette.colors
    val hasRightSlot = trailing != null || !value.isNullOrBlank()
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .alpha(if (enabled) 1f else 0.45f)
            .then(if (onClick != null && enabled) Modifier.clickable(onClick = onClick) else Modifier)
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (leading != null) {
            Box(modifier = Modifier.width(24.dp), contentAlignment = Alignment.Center) {
                leading()
            }
        } else if (icon != null) {
            Box(modifier = Modifier.width(24.dp), contentAlignment = Alignment.Center) {
                KettuIconView(icon = icon, size = 20.dp, tint = iconTint)
            }
        }
        val titleSlot: @Composable (Modifier) -> Unit = { slotModifier ->
            Column(modifier = slotModifier, verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    text = title,
                    style = KettuType.rowTitle,
                    color = titleColor,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (!subtitle.isNullOrBlank()) {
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
        if (hasRightSlot) {
            SettingsRowDualSlotLayout(
                gap = 12.dp,
                modifier = Modifier.weight(1f),
                left = { titleSlot(Modifier) },
                right = {
                    if (trailing != null) {
                        trailing()
                    } else if (!value.isNullOrBlank()) {
                        Text(
                            text = value,
                            style = KettuType.facts.copy(fontSize = 14.sp).tabular,
                            color = valueColor,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                },
            )
        } else {
            titleSlot(Modifier.weight(1f))
        }
        if (showExternal) {
            KettuIconView(icon = KettuIcon.External, size = 15.dp, tint = colors.faint)
        } else if (showChevron) {
            KettuIconView(icon = KettuIcon.ChevronRight, size = 16.dp, tint = colors.faint)
        }
    }
}

@Composable
internal fun AutomaticUpdateChecksRow(app: AppModel) {
    val enabled by app.updater.automaticChecks.collectAsState()
    val zh = KettuStrings.isChinese()
    SettingsToggleRow(
        title = if (zh) "后台自动检查更新" else "Check for updates automatically",
        subtitle = when {
            !enabled -> if (zh) "仅在你手动检查时查询新版本。" else "Only check when you ask."
            zh -> "应用运行时每 6 小时检查一次。下载和安装都需要你确认。"
            else -> "Check every 6 hours while running. You choose when to download and install."
        },
        icon = KettuIcon.Refresh,
        checked = enabled,
        onCheckedChange = app.updater::setAutomaticChecks,
    )
}

@Composable
internal fun SettingsToggleRow(
    title: String,
    subtitle: String? = null,
    icon: KettuIcon? = null,
    iconTint: Color = Palette.colors.iconInk,
    checked: Boolean,
    enabled: Boolean = true,
    onCheckedChange: (Boolean) -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .alpha(if (enabled) 1f else 0.45f)
            .kettuSwitchRow(
                checked = checked,
                enabled = enabled,
                onCheckedChange = onCheckedChange,
            )
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (icon != null) {
            Box(modifier = Modifier.width(24.dp), contentAlignment = Alignment.Center) {
                KettuIconView(icon = icon, size = 20.dp, tint = iconTint)
            }
        }
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                text = title,
                style = KettuType.rowTitle,
                color = colors.ink,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            if (!subtitle.isNullOrBlank()) {
                Text(
                    text = subtitle,
                    style = KettuType.facts,
                    color = colors.ink3,
                )
            }
        }
        KettuSwitch(
            checked = checked,
            onCheckedChange = onCheckedChange,
            enabled = enabled,
            decorative = true,
        )
    }
}

/** Circular account avatar backed by Kettu's unified slate-gradient fallback. */
@Composable
internal fun AccountAvatarView(
    name: String,
    avatarUrl: String?,
    size: Dp,
) {
    AccountAvatar(
        name = name,
        avatarUrl = avatarUrl,
        size = size,
    )
}

/** 账号套餐配额条（设备数 / 云存储），1:1 复刻 iOS AccountLimitBar。 */
@Composable
internal fun AccountLimitBarView(
    title: String,
    value: String,
    fraction: Float,
    modifier: Modifier = Modifier,
    large: Boolean = false,
) {
    val colors = Palette.colors
    val clamped = fraction.coerceIn(0f, 1f)
    val barColor = when {
        clamped >= 1f -> colors.limitBad
        clamped >= 0.9f -> colors.limitWarn
        else -> colors.limitOk
    }
    Column(modifier = modifier, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Text(
                text = title,
                style = if (large) KettuType.facts.copy(fontSize = 14.sp) else KettuType.tag.copy(fontSize = 12.5.sp),
                color = if (large) colors.ink else colors.ink3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            Text(
                text = value,
                style = if (large) {
                    KettuType.facts.copy(fontSize = 14.sp).tabular
                } else {
                    KettuType.tag.copy(fontSize = 12.5.sp, fontWeight = FontWeight.Medium).tabular
                },
                color = if (large) colors.ink2 else colors.ink,
                maxLines = 1,
            )
        }
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(6.dp)
                .clip(CircleShape)
                .background(colors.ringTrack),
        ) {
            if (clamped > 0f) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth(clamped.coerceAtLeast(0.03f))
                        .fillMaxHeight()
                        .clip(CircleShape)
                        .background(barColor),
                )
            }
        }
    }
}

/** 品牌应用图标圆角缩略预览（暗黑模式自动描边，确保 Ink 图标边界清晰）。 */
@Composable
internal fun AppIconPreviewBadge(
    icon: KettuAppIcon,
    size: Dp = 22.dp,
    cornerRadius: Dp = 6.dp,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(cornerRadius)
    val borderColor = if (colors.isDark) Color.White.copy(alpha = 0.16f) else Color.Black.copy(alpha = 0.10f)
    Image(
        painter = painterResource(id = icon.previewDrawableRes()),
        contentDescription = icon.localizedLabel(),
        contentScale = ContentScale.Crop,
        modifier = Modifier
            .size(size)
            .clip(shape)
            .border(0.5.dp, borderColor, shape),
    )
}

// ============================================================================
// 1. YouScreen：个人头像主设置页（1:1 复刻 iOS YouView.swift）
// ============================================================================

@Composable
fun YouScreen(
    app: AppModel,
    activity: AppCompatActivity,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val langVersion = LocalLanguageVersion.current
    val _recompose = langVersion
    val ui by app.state.collectAsState()
    val accountStatus by app.account.status.collectAsState()
    val lockEnabled by app.lock.lockApp.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()

    val hostPairs: List<Pair<HostModel, HostUiState>> = ui.hosts.map { it to it.state.collectAsState().value }
    val onlineKey = remember(hostPairs) { hostPairs.filter { it.second.linkVisual == HostLinkVisual.Online }.map { it.first.id } }

    var signInFailure by remember { mutableStateOf<SignInFailure?>(null) }
    var confirmingSignOut by remember { mutableStateOf(false) }
    var pendingExternalUrl by remember { mutableStateOf<String?>(null) }
    var starThanked by remember { mutableStateOf(false) }

    var activeRoutinesCount by remember { mutableStateOf<Int?>(null) }
    var totalStorageBytes by remember { mutableStateOf<Long?>(null) }
    val relaySnapshot by app.regionSnapshot.collectAsState()
    var notificationsAllowed by remember {
        mutableStateOf(app.notifications.hasPermission() && app.notifications.enabled)
    }
    // 定期刷新当前时间，确保套餐限额窗口到达重置时间后立即与用量页同步归零
    var nowMs by remember { mutableStateOf(System.currentTimeMillis().toDouble()) }
    LaunchedEffect(Unit) {
        while (true) {
            delay(60_000L)
            nowMs = System.currentTimeMillis().toDouble()
        }
    }

    // 切回页面时刷新系统通知权限、本地开关状态与限额判断基准时间
    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) {
                notificationsAllowed = app.notifications.hasPermission() && app.notifications.enabled
                nowMs = System.currentTimeMillis().toDouble()
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    // Refresh account profile and cache totals on launch.
    LaunchedEffect(Unit) {
        launch {
            app.account.check()
            app.refreshAccountAvatar(force = false, resetRetry = true)
        }
        launch {
            totalStorageBytes = app.totalStorageBytes()
        }
    }

    // 在线主机变化时汇总各主机已开启的定时任务数量
    LaunchedEffect(onlineKey) {
        var total = 0
        var anyRead = false
        for ((host, st) in hostPairs) {
            if (st.linkVisual != HostLinkVisual.Online) continue
            runCatchingActive { host.client.routines() }.onSuccess { list ->
                anyRead = true
                total += list.routines.count { it.state is Routine.State.On }
            }
        }
        activeRoutinesCount = if (anyRead) total else null
    }

    // 快捷跳转的目标主机：优先顶栏筛选主机，其次首台在线主机，再次首台主机
    val targetHostPair = remember(hostPairs, ui.hostFilter) {
        ui.hostFilter?.let { id -> hostPairs.firstOrNull { it.first.id == id } }
            ?: hostPairs.firstOrNull { it.second.linkVisual == HostLinkVisual.Online }
            ?: hostPairs.firstOrNull()
    }

    // 按与用量页一致的筛选与归并口径统计最满的套餐限额窗口（用于 Usage 行尾预览）
    val fullestLimit = remember(hostPairs, ui.hostFilter, ui.planLimitDisplayMode, nowMs, langVersion) {
        pickFullestPlanLimit(
            hosts = hostPairs.map { (host, st) -> HostPlanSnapshot(hostId = host.id, agents = st.agents) },
            displayMode = ui.planLimitDisplayMode,
            nowMs = nowMs,
            hostFilter = ui.hostFilter,
        )
    }

    val signedInAccount = accountStatus.accountOrNull
    val isSigningIn = accountStatus is AccountStatus.SigningIn
    val availableUpdate by app.updater.availableRelease.collectAsState()
    val updateState by app.updater.state.collectAsState()
    val themeStore = rememberThemeStore()
    val themeState by themeStore.state.collectAsState()

    LaunchedEffect(onlineKey) {
        themeStore.refresh(themeStore.targetHost(app))
    }

    val relayUse = remember(ui.localMode, ui.relayEnabled, signedInAccount, hostPairs, relaySnapshot, app.regions.main) {
        RelayUse.summarize(
            isSignedIn = signedInAccount != null,
            kettuRelayOn = ui.relayEnabled && !ui.localMode,
            hosts = hostPairs.map { (host, st) ->
                RelayHostSnapshot(
                    state = if (st.linkVisual == HostLinkVisual.Online) {
                        sh.kettu.kit.remote.ConnectionState.Online
                    } else {
                        sh.kettu.kit.remote.ConnectionState.Offline()
                    },
                    reach = st.reach ?: host.remote?.reachState?.value,
                    ownRelay = st.ownRelay ?: host.ownRelayEndpoint?.url,
                    ownRelays = st.ownRelays.map { it.url },
                    usesKettuRelay = st.usesKettuRelay,
                )
            },
            main = app.regions.main,
            isOfficialOrigin = { relaySnapshot.isKnownOrigin(it) },
        )
    }

    // Connection row trailing summary using dual-relay aware RelayUse and localized RelayDisplay names.
    val relaySummaryText = remember(relayUse, relaySnapshot, hostPairs, langVersion, app.regions.main) {
        fun matchingReachFor(origin: String): HostReach.Relay? {
            val normalizedTarget = Relay.origin(origin) ?: origin
            return hostPairs.firstNotNullOfOrNull { (host, st) ->
                if (st.linkVisual != HostLinkVisual.Online) return@firstNotNullOfOrNull null
                val r = (st.reach ?: host.remote?.reachState?.value) as? HostReach.Relay ?: return@firstNotNullOfOrNull null
                val norm = Relay.origin(r.origin) ?: r.origin
                r.takeIf { norm == normalizedTarget }
            }
        }
        when (val s = relayUse.summary) {
            RelayUse.Summary.SignedOut -> KettuStrings.t("Needs an account")
            RelayUse.Summary.Off -> KettuStrings.t("Off")
            is RelayUse.Summary.Kettu -> {
                val origin = s.origins.firstOrNull()
                if (origin == null) {
                    KettuStrings.t("Connected")
                } else {
                    val matched = matchingReachFor(origin)
                    val regionName = RelayDisplay.resolveOfficialRelayRegionName(
                        origin = origin,
                        snapshot = relaySnapshot,
                        main = app.regions.main,
                        regionHint = matched?.region,
                        regionNames = matched?.regionNames ?: emptyMap(),
                    )
                    val rtt = relaySnapshot.roundTripFor(origin)
                    if (rtt != null) "$regionName · $rtt ms" else regionName
                }
            }
            is RelayUse.Summary.Own -> {
                val origin = s.origins.firstOrNull()
                if (origin == null) {
                    KettuStrings.t("Connected")
                } else {
                    val name = OwnRelay.name(origin)
                    val rtt = relaySnapshot.ownRoundTripFor(origin)
                    when {
                        s.origins.size > 1 -> "$name +${s.origins.size - 1}"
                        rtt != null -> "$name · $rtt ms"
                        else -> name
                    }
                }
            }
            is RelayUse.Summary.Both -> {
                val kOrigin = s.kettu.firstOrNull()
                val oOrigin = s.own.firstOrNull()
                if (kOrigin != null && oOrigin != null) {
                    val matched = matchingReachFor(kOrigin)
                    val kName = RelayDisplay.resolveOfficialRelayRegionName(
                        origin = kOrigin,
                        snapshot = relaySnapshot,
                        main = app.regions.main,
                        regionHint = matched?.region,
                        regionNames = matched?.regionNames ?: emptyMap(),
                    )
                    "$kName + ${OwnRelay.name(oOrigin)}"
                } else {
                    KettuStrings.t("Connected")
                }
            }
            RelayUse.Summary.Unreachable -> KettuStrings.t("Can't reach")
            RelayUse.Summary.Standby -> KettuStrings.t("Not in use")
        }
    }

    SettingsLazyPage(
        title = KettuStrings.t("You"),
        onBack = onBack,
    ) {
            // 1. 顶部账号卡片 + 温和 GitHub Star 卡片
            item(key = "you_account_and_star") {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    if (signedInAccount != null) {
                        YouSignedInAccountCard(
                            account = signedInAccount,
                            onClick = { onNavigate(AppRoute.YouPage(YouSubPage.Account)) },
                        )
                    } else {
                        YouSignInPromptCard(
                            localMode = ui.localMode,
                            signingIn = isSigningIn,
                            signedOutReason = (accountStatus as? AccountStatus.SignedOut)?.reason,
                            onSignIn = {
                                scope.launch {
                                    val result = app.signInWithBrowser(activity)
                                    val failed = (result as? AccountStatus.SignedOut)?.failure
                                    if (failed != null) signInFailure = failed
                                }
                            },
                            onCancelSignIn = {
                                app.cancelPendingOAuth()
                                scope.launch { app.account.cancelSignIn() }
                            },
                        )
                    }

                    AnimatedVisibility(
                        visible = !ui.starDismissed,
                        enter = fadeIn() + expandVertically(),
                        exit = fadeOut() + shrinkVertically(),
                    ) {
                        YouGitHubStarCard(
                            thanked = starThanked,
                            onStarClick = { pendingExternalUrl = KETTU_GITHUB_URL },
                            onDismiss = { app.dismissStar() },
                        )
                    }
                }
            }

            // 2. Computers 电脑分区
            item(key = "you_computers") {
                val otherFootnote = if (ui.otherAccountHostCount > 0) {
                    if (KettuStrings.isChinese()) {
                        "另有 ${ui.otherAccountHostCount} 台其他账号下的电脑已隐藏。"
                    } else {
                        "${ui.otherAccountHostCount} computer(s) under another account are hidden."
                    }
                } else {
                    null
                }
                SettingsGroupSection(
                    header = KettuStrings.t("Computers"),
                    footer = otherFootnote,
                ) {
                    hostPairs.forEachIndexed { idx, (host, hostUi) ->
                        if (idx > 0) SettingsRowDivider()
                        val visualLink = hostUi.effectiveLinkVisual()
                        val badge = hostUi.updateBadge()
                        SettingsItemRow(
                            title = hostUi.name,
                            leading = {
                                HostSystemIcon(
                                    system = hostUi.platform,
                                    size = 20.dp,
                                    tint = if (visualLink == HostLinkVisual.Offline) colors.ink3 else colors.ink,
                                )
                            },
                            trailing = {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    if (badge != null) {
                                        val isFox = badge.tone == cn.sparkon.tutti.app.HostUpdateBadge.Tone.Fox
                                        KettuTag(
                                            text = badge.label,
                                            color = if (isFox) colors.att else colors.primaryInk,
                                            background = if (isFox) colors.attTint else colors.primaryBg,
                                        )
                                    }
                                    ConnectionStatusDot(state = visualLink, size = 7.dp)
                                    Text(
                                        text = formatHostReachShort(hostUi, relaySnapshot, app.regions.main),
                                        style = KettuType.facts,
                                        color = colors.ink2,
                                        maxLines = 1,
                                        softWrap = false,
                                    )
                                }
                            },
                            showChevron = true,
                            onClick = { onNavigate(AppRoute.Host(host.id)) },
                        )
                    }
                    if (hostPairs.isNotEmpty()) {
                        SettingsRowDivider()
                        SettingsItemRow(
                            title = KettuStrings.t("All computers"),
                            icon = KettuIcon.Computer,
                            value = hostPairs.size.toString(),
                            showChevron = true,
                            onClick = { onNavigate(AppRoute.Hosts) },
                        )
                        SettingsRowDivider()
                    }
                    SettingsItemRow(
                        title = KettuStrings.t("Add a computer…"),
                        icon = KettuIcon.Plus,
                        iconTint = colors.control,
                        titleColor = colors.control,
                        showChevron = true,
                        onClick = { onNavigate(AppRoute.AddComputer) },
                    )
                }
            }

            // 3. On your computer(s) shortcuts
            if (targetHostPair != null) {
                val (targetHost, targetHostUi) = targetHostPair
                item(key = "you_on_computers") {
                    val totalBots = remember(hostPairs) { hostPairs.sumOf { it.second.bots.size } }
                    val totalBotWaiting = remember(hostPairs) {
                        hostPairs.sumOf { pair -> pair.second.bots.sumOf { it.needsYouCount } }
                    }
                    SettingsGroupSection(
                        header = if (hostPairs.size == 1) {
                            if (KettuStrings.isChinese()) "在你的电脑上" else "On your computer"
                        } else {
                            KettuStrings.t("On your computers")
                        },
                    ) {
                        SettingsItemRow(
                            title = KettuStrings.t("Bots"),
                            subtitle = if (totalBotWaiting > 0) {
                                KettuStrings.tf("%lld waiting for approval", totalBotWaiting)
                            } else {
                                null
                            },
                            icon = KettuIcon.Bot,
                            value = if (totalBots > 0) totalBots.toString() else null,
                            valueColor = if (totalBotWaiting > 0) colors.att else colors.ink2,
                            showChevron = true,
                            onClick = { onNavigate(AppRoute.Bots) },
                        )
                        SettingsRowDivider()
                        SettingsItemRow(
                            title = KettuStrings.t("Routines"),
                            icon = KettuIcon.Routines,
                            value = activeRoutinesCount?.let { count ->
                                if (KettuStrings.isChinese()) "$count 个开启" else "$count on"
                            },
                            showChevron = true,
                            onClick = { onNavigate(AppRoute.Routines(null)) },
                        )
                        SettingsRowDivider()
                        SettingsItemRow(
                            title = KettuStrings.t("Usage"),
                            icon = KettuIcon.Usage,
                            trailing = fullestLimit.takeIf { it.isNotEmpty() }?.let { pools ->
                                {
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                                    ) {
                                        pools.forEach { info ->
                                            ConcentricLimitRings(
                                                ratios = listOf(info.ratio),
                                                size = 16.dp,
                                                strokeWidth = 2.4.dp,
                                                showRemaining = info.showRemaining,
                                            )
                                            Text(
                                                text = info.label,
                                                style = KettuType.facts,
                                                color = colors.ink2,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                                modifier = Modifier.weight(1f, fill = false),
                                            )
                                        }
                                    }
                                }
                            },
                            showChevron = true,
                            onClick = { onNavigate(AppRoute.Usage(null)) },
                        )
                        SettingsRowDivider()
                        SettingsItemRow(
                            title = if (KettuStrings.isChinese()) "电脑设置" else "Host settings",
                            icon = KettuIcon.Settings,
                            trailing = {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                                ) {
                                    HostSystemIcon(system = targetHostUi.platform, size = 14.dp, tint = colors.ink2)
                                    Text(
                                        text = targetHostUi.name,
                                        style = KettuType.facts,
                                        color = colors.ink2,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        modifier = Modifier.weight(1f, fill = false),
                                    )
                                }
                            },
                            showChevron = true,
                            onClick = { onNavigate(AppRoute.HostSettings(targetHost.id)) },
                        )
                    }
                }
            }

            // 4. This device（这台设备）
            item(key = "you_this_device") {
                SettingsGroupSection(
                    header = if (KettuStrings.isChinese()) "这台设备" else "This device",
                ) {
                    SettingsItemRow(
                        title = KettuStrings.t("Name"),
                        icon = KettuIcon.Phone,
                        value = effectiveDeviceName(ui.chosenDeviceName),
                        showChevron = true,
                        onClick = { onNavigate(AppRoute.YouPage(YouSubPage.Name)) },
                    )
                    SettingsRowDivider()
                    SettingsItemRow(
                        title = KettuStrings.t("Input"),
                        icon = KettuIcon.Keyboard,
                        value = ui.runningSendMode.localizedLabel(),
                        showChevron = true,
                        onClick = { onNavigate(AppRoute.YouPage(YouSubPage.Input)) },
                    )
                    SettingsRowDivider()
                    SettingsItemRow(
                        title = KettuStrings.t("Notifications"),
                        icon = KettuIcon.Bell,
                        value = if (notificationsAllowed) KettuStrings.t("On") else KettuStrings.t("Off"),
                        showChevron = true,
                        onClick = { onNavigate(AppRoute.YouPage(YouSubPage.Notifications)) },
                    )
                    SettingsRowDivider()
                    SettingsItemRow(
                        title = KettuStrings.t("Appearance"),
                        icon = KettuIcon.Appearance,
                        value = if (themeState.isBuiltin) {
                            ui.appearance.localizedName()
                        } else {
                            "${themeState.activeThemeName} · ${ui.appearance.localizedName()}"
                        },
                        showChevron = true,
                        onClick = { onNavigate(AppRoute.YouPage(YouSubPage.Appearance)) },
                    )
                    SettingsRowDivider()
                    SettingsItemRow(
                        title = KettuStrings.t("App icon"),
                        icon = KettuIcon.Apps,
                        trailing = {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(7.dp),
                            ) {
                                AppIconPreviewBadge(icon = ui.appIcon, size = 22.dp, cornerRadius = 6.dp)
                                Text(
                                    text = ui.appIcon.localizedLabel(),
                                    style = KettuType.facts.copy(fontSize = 14.sp),
                                    color = colors.ink2,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f, fill = false),
                                )
                            }
                        },
                        showChevron = true,
                        onClick = { onNavigate(AppRoute.YouPage(YouSubPage.AppIcon)) },
                    )
                    SettingsRowDivider()
                    SettingsItemRow(
                        title = KettuStrings.t("Language"),
                        icon = KettuIcon.Language,
                        value = shownLanguageLabel(ui.language),
                        showChevron = true,
                        onClick = { onNavigate(AppRoute.Language) },
                    )
                    SettingsRowDivider()
                    SettingsItemRow(
                        title = if (KettuStrings.isChinese()) "安全与生物锁" else "Security",
                        icon = KettuIcon.Lock,
                        value = if (lockEnabled) KettuStrings.t("On") else KettuStrings.t("Off"),
                        showChevron = true,
                        onClick = { onNavigate(AppRoute.YouPage(YouSubPage.Security)) },
                    )
                    SettingsRowDivider()
                    SettingsItemRow(
                        title = KettuStrings.t("Storage"),
                        icon = KettuIcon.Database,
                        value = totalStorageBytes?.let { formatByteSize(it) } ?: "…",
                        showChevron = true,
                        onClick = { onNavigate(AppRoute.YouPage(YouSubPage.Storage)) },
                    )
                }
            }

            if (signedInAccount != null && app.account.workspace != null && !ui.localMode) {
                item(key = "workspace_routing") { WorkspaceRouteSettings(app) }
            }

            // 5. Connection relay & routing
            if (app.account.workspace == null || relayUse.hasOwnRelay) item(key = "you_connection") {
                val deviceWord = if (KettuStrings.isChinese()) "设备" else "device"
                val connFooter = if (signedInAccount == null) {
                    if (relayUse.hasOwnRelay) {
                        KettuStrings.tf(
                            "Without an account this %@ uses your computers' own relays or your own network, and gets no notifications.",
                            deviceWord,
                        )
                    } else {
                        KettuStrings.tf(
                            "Without an account this %@ reaches your computers on your own network or VPN only, and gets no notifications.",
                            deviceWord,
                        )
                    }
                } else {
                    null
                }
                SettingsGroupSection(
                    header = KettuStrings.t("Connection"),
                    footer = connFooter,
                ) {
                    SettingsItemRow(
                        title = KettuStrings.t("Relay"),
                        icon = KettuIcon.Relay,
                        value = relaySummaryText,
                        showChevron = true,
                        onClick = { onNavigate(AppRoute.YouPage(YouSubPage.Connection)) },
                    )
                }
            }

            // 6. About & Support 关于与支持
            item(key = "you_about_support") {
                SettingsGroupSection(
                    header = if (KettuStrings.isChinese()) "支持与关于" else "About & Support",
                ) {
                    SettingsItemRow(
                        title = KettuStrings.t("Report a problem"),
                        icon = KettuIcon.Bug,
                        showChevron = true,
                        onClick = { onNavigate(AppRoute.PhoneReport(includeCrash = false)) },
                    )
                    SettingsRowDivider()
                    SettingsItemRow(
                        title = KettuStrings.t("What's new"),
                        icon = KettuIcon.Sparkles,
                        showChevron = true,
                        onClick = { onNavigate(AppRoute.YouPage(YouSubPage.WhatsNew)) },
                    )
                    SettingsRowDivider()
                    SettingsItemRow(
                        title = if (KettuStrings.isChinese()) "检查更新" else "Check for updates",
                        subtitle = when {
                            availableUpdate != null -> if (KettuStrings.isChinese()) {
                                "发现新版本 v${availableUpdate!!.version}"
                            } else {
                                "v${availableUpdate!!.version} is ready"
                            }
                            updateState is cn.sparkon.tutti.system.AppUpdateState.Checking ->
                                if (KettuStrings.isChinese()) "正在检查新版本…" else "Checking…"
                            updateState is cn.sparkon.tutti.system.AppUpdateState.UpToDate ->
                                if (KettuStrings.isChinese()) "已是最新版本" else "Up to date"
                            else -> null
                        },
                        icon = KettuIcon.Download,
                        iconTint = if (availableUpdate != null) colors.primaryInk else colors.iconInk,
                        trailing = if (availableUpdate != null) {
                            {
                                KettuTag(
                                    text = "v${availableUpdate!!.version}",
                                    color = colors.primaryInk,
                                    background = colors.primaryBg,
                                )
                            }
                        } else null,
                        showChevron = true,
                        onClick = {
                            if (availableUpdate != null) {
                                app.updater.openDialog()
                            } else {
                                app.updater.checkForUpdates(manual = true)
                            }
                        },
                    )
                    SettingsRowDivider()
                    AutomaticUpdateChecksRow(app)
                    SettingsRowDivider()
                    SettingsItemRow(
                        title = KettuStrings.t("About Kettu"),
                        icon = KettuIcon.Info,
                        value = BuildConfig.VERSION_NAME,
                        showChevron = true,
                        onClick = { onNavigate(AppRoute.YouPage(YouSubPage.About)) },
                    )
                }
            }

            // 7. 底部退出登录（已登录时展示）
            if (signedInAccount != null) {
                item(key = "you_sign_out") {
                    SettingsGroupSection {
                        SettingsItemRow(
                            title = KettuStrings.t("Sign out"),
                            icon = KettuIcon.Logout,
                            iconTint = colors.dangerStrong,
                            titleColor = colors.dangerStrong,
                            onClick = { confirmingSignOut = true },
                        )
                    }
                }
            }
    }

    // 退出登录二次确认弹窗
    if (confirmingSignOut) {
        SignOutConfirmDialog(
            onConfirm = {
                confirmingSignOut = false
                scope.launch {
                    app.signOutWorkspace()
                    app.showToast(if (KettuStrings.isChinese()) "已退出登录" else "Signed out")
                }
            },
            onDismiss = { confirmingSignOut = false },
        )
    }

    // 登录失败提示弹窗
    signInFailure?.let { failure ->
        AlertDialog(
            onDismissRequest = { signInFailure = null },
            containerColor = colors.card,
            title = {
                Text(
                    text = KettuStrings.t("Couldn't sign in"),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
            },
            text = {
                Text(
                    text = failure.localizedNotice(),
                    style = KettuType.body,
                    color = colors.ink2,
                )
            },
            confirmButton = {
                TextButton(onClick = { signInFailure = null }) {
                    Text(KettuStrings.t("OK"), color = colors.control)
                }
            },
            dismissButton = if (failure == SignInFailure.DEVICE_LIMIT) {
                {
                    TextButton(
                        onClick = {
                            signInFailure = null
                            pendingExternalUrl = app.account.page("/account/devices/")
                        },
                    ) {
                        Text(KettuStrings.t("Manage computers in Tutti"), color = colors.control)
                    }
                }
            } else {
                null
            },
        )
    }

    // 外链安全确认弹窗（SEC-6）
    pendingExternalUrl?.let { url ->
        LinkConfirmationDialog(
            url = url,
            onConfirm = {
                pendingExternalUrl = null
                if (url == KETTU_GITHUB_URL) starThanked = true
                openExternalUrl(activity, url)
            },
            onDismiss = { pendingExternalUrl = null },
        )
    }
}

/** 已登录状态下的顶部账号卡片（头像、名称、套餐胶囊、邮箱与设备/云存储进度条）。 */
@Composable
private fun YouSignedInAccountCard(
    account: SignedInAccount,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    KettuCard(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick),
        cornerRadius = 16.dp,
        padding = PaddingValues(14.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            AccountAvatarView(
                name = account.profile.displayName,
                avatarUrl = account.profile.avatarUrl,
                size = 54.dp,
            )
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    text = account.profile.displayName,
                    style = KettuType.navTitle.copy(fontSize = 18.sp),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (account.profile.name != null) {
                    Text(
                        text = account.profile.email,
                        style = KettuType.facts.copy(fontSize = 14.sp),
                        color = colors.ink3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            KettuIconView(icon = KettuIcon.ChevronRight, size = 16.dp, tint = colors.faint)
        }

        val plan = account.plan
        val usage = account.usage
        if (plan != null && usage != null) {
            Spacer(Modifier.height(14.dp))
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                val maxDevicesLabel = plan.maxDevices?.toString() ?: "∞"
                val devicesValue = if (KettuStrings.isChinese()) {
                    "${usage.devices} / $maxDevicesLabel"
                } else {
                    "${usage.devices} of $maxDevicesLabel"
                }
                val devicesFraction = plan.maxDevices?.let {
                    usage.devices.toFloat() / it.coerceAtLeast(1).toFloat()
                } ?: if (usage.devices > 0) 0.12f else 0f
                AccountLimitBarView(
                    title = KettuStrings.t("Devices"),
                    value = devicesValue,
                    fraction = devicesFraction,
                    modifier = Modifier.weight(1f),
                )
                AccountLimitBarView(
                    title = KettuStrings.t("Cloud storage"),
                    value = formatPlanStorage(usage.storageBytes, plan.storageBytes),
                    fraction = usage.storageBytes.toFloat() / plan.storageBytes.coerceAtLeast(1L).toFloat(),
                    modifier = Modifier.weight(1f),
                )
            }
        }
    }
}

/** 未登录或本地模式下的顶部登录卡片。 */
@Composable
private fun YouSignInPromptCard(
    localMode: Boolean,
    signingIn: Boolean,
    signedOutReason: SignedOutReason?,
    onSignIn: () -> Unit,
    onCancelSignIn: () -> Unit,
) {
    val colors = Palette.colors
    KettuCard(
        modifier = Modifier.fillMaxWidth(),
        cornerRadius = 16.dp,
        padding = PaddingValues(14.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            KettuBrandIcon(size = 48.dp, elevated = false)
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Text(
                        text = KettuStrings.t("Sign in to Kettu"),
                        style = KettuType.navTitle.copy(fontSize = 18.sp),
                        color = colors.ink,
                    )
                    if (localMode) {
                        KettuTag(
                            text = if (KettuStrings.isChinese()) "本地模式" else "Local",
                            color = colors.info,
                            background = colors.infoTint,
                        )
                    }
                }
                Text(
                    text = if (KettuStrings.isChinese()) {
                        "在任何网络下都能连回你的电脑，并在智能体等你时收到通知。"
                    } else {
                        "Reach your computers from any network, and hear from them when an agent needs you."
                    },
                    style = KettuType.facts.copy(fontSize = 13.5.sp),
                    color = colors.ink3,
                )
            }
        }

        if (signedOutReason != null) {
            Spacer(Modifier.height(10.dp))
            Text(
                text = signedOutReason.localizedNotice(),
                style = KettuType.facts,
                color = colors.att,
            )
        }

        Spacer(Modifier.height(12.dp))
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            KettuButton(
                text = if (signingIn) {
                    if (KettuStrings.isChinese()) "正在浏览器中登录…" else "Signing in…"
                } else {
                    if (KettuStrings.isChinese()) "使用 Tutti 账号登录" else "Sign in with Tutti"
                },
                icon = if (signingIn) null else KettuIcon.User,
                enabled = !signingIn,
                onClick = onSignIn,
                modifier = Modifier.weight(1f),
            )
            if (signingIn) {
                KettuButton(
                    text = KettuStrings.t("Cancel"),
                    style = KettuButtonStyle.Subtle,
                    onClick = onCancelSignIn,
                )
            }
        }
    }
}

/** 温和 GitHub Star 卡片（带柔和狐狸橙底部径向辉光、关闭按钮与外链确认）。 */
@Composable
private fun YouGitHubStarCard(
    thanked: Boolean,
    onStarClick: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(16.dp)
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(colors.card)
            .background(
                Brush.radialGradient(
                    colors = listOf(
                        colors.fox.copy(alpha = if (thanked) 0.22f else 0.14f),
                        Color.Transparent,
                    ),
                    center = Offset(500f, 360f),
                    radius = 520f,
                ),
            )
            .border(0.5.dp, colors.line, shape)
            .padding(14.dp),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                KettuIconView(icon = KettuIcon.Github, size = 18.dp, tint = colors.ink)
                Text(
                    text = "Atingaii/Tutti",
                    style = KettuType.buttonSmall.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                    modifier = Modifier.weight(1f),
                )
                Box(
                    modifier = Modifier
                        .size(26.dp)
                        .clip(CircleShape)
                        .background(colors.subtle)
                        .clickable(onClick = onDismiss),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.Close, size = 13.dp, tint = colors.ink3)
                }
            }

            if (thanked) {
                Text(
                    text = KettuStrings.t("Thanks for the star!"),
                    style = KettuType.body.copy(fontWeight = FontWeight.Medium),
                    color = colors.fox,
                )
            } else {
                Text(
                    text = buildAnnotatedString {
                        if (KettuStrings.isChinese()) {
                            append("如果你喜欢 Tutti，欢迎在 GitHub 上 ")
                            withStyle(SpanStyle(color = colors.fox, fontWeight = FontWeight.Medium)) {
                                append("点一颗 Star。")
                            }
                        } else {
                            append("If you like Tutti, ")
                            withStyle(SpanStyle(color = colors.fox, fontWeight = FontWeight.Medium)) {
                                append("give it a star.")
                            }
                        }
                    },
                    style = KettuType.body,
                    color = colors.ink,
                )
            }

            KettuButton(
                text = if (thanked) KettuStrings.t("Starred") else KettuStrings.t("Star Kettu on GitHub"),
                icon = if (thanked) KettuIcon.StarFill else KettuIcon.Star,
                style = if (thanked) KettuButtonStyle.Subtle else KettuButtonStyle.Primary,
                onClick = onStarClick,
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}

internal data class FullestLimitInfo(
    val ratio: Float,
    val label: String,
    val showRemaining: Boolean,
)

/**
 * The preview at the end of the Usage row, by the same rule as the Overview: one entry for the
 * plan closest to its limit, or one for each of its independent pools.
 */
internal fun pickFullestPlanLimit(
    hosts: List<HostPlanSnapshot>,
    displayMode: PlanLimitDisplayMode = PlanLimitDisplayMode.USED,
    nowMs: Double = System.currentTimeMillis().toDouble(),
    hostFilter: String? = null,
): List<FullestLimitInfo> {
    val fullest = pickKitFullestPlanLimit(
        hosts = hosts,
        nowMs = nowMs,
        hostFilter = hostFilter,
    ) ?: return emptyList()
    val pools = fullest.summary.pools
    return pools.map { pool ->
        val window = pool.window
        // Two pools leave no room for the plan's name; theirs say more.
        val name = pool.name?.takeIf { pools.size > 1 } ?: planPoolSubject(fullest.label, pool)
        FullestLimitInfo(
            ratio = (if (window.reached) 100 else window.percent.coerceIn(0, 100)) / 100f,
            label = if (displayMode == PlanLimitDisplayMode.LEFT) {
                KettuStrings.tf("%lld%% left · %@", window.shownPercent(displayMode), name)
            } else {
                "${window.formattedPercent(displayMode)} · $name"
            },
            showRemaining = displayMode.showsRemaining,
        )
    }
}

internal fun RunningSendMode.localizedLabel(): String = when (this) {
    RunningSendMode.QUEUE -> KettuStrings.t("Queue")
    RunningSendMode.STEER -> KettuStrings.t("Send now")
}

private fun formatHostReachShort(
    hostUi: HostUiState,
    snapshot: RelayRegionService.Snapshot,
    main: String = Relay.MAIN,
): String = hostUi.displayConnectionShort(snapshot, main)

// ============================================================================
// 2. YouSubPageScreen：全部 10 个设置子页面总分发入口
// ============================================================================

@Composable
fun YouSubPageScreen(
    app: AppModel,
    activity: AppCompatActivity,
    page: YouSubPage,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val langVersion = LocalLanguageVersion.current
    val _recompose = langVersion

    when (page) {
        YouSubPage.Account -> KettuProtectedSurface {
            AccountSettingsSubScreen(app = app, activity = activity, onBack = onBack)
        }
        YouSubPage.Name -> DeviceNameSettingsSubScreen(app = app, onBack = onBack)
        YouSubPage.Connection -> ConnectionSettingsSubScreen(app = app, onBack = onBack, onNavigate = onNavigate)
        YouSubPage.Input -> InputSettingsSubScreen(app = app, onBack = onBack)
        YouSubPage.Notifications -> NotificationsSettingsSubScreen(
            app = app,
            activity = activity,
            onBack = onBack,
            onNavigate = onNavigate,
        )
        YouSubPage.Appearance -> AppearanceSettingsSubScreen(app = app, onBack = onBack, onNavigate = onNavigate)
        YouSubPage.AppIcon -> AppIconSettingsSubScreen(app = app, onBack = onBack)
        YouSubPage.Security -> KettuProtectedSurface {
            SecuritySettingsSubScreen(app = app, activity = activity, onBack = onBack)
        }
        YouSubPage.Storage -> StorageSettingsSubScreen(app = app, onBack = onBack)
        YouSubPage.Help -> HelpSettingsSubScreen(app = app, activity = activity, onBack = onBack, onNavigate = onNavigate)
        YouSubPage.WhatsNew -> WhatsNewSettingsSubScreen(app = app, activity = activity, onBack = onBack)
        YouSubPage.About -> AboutSettingsSubScreen(app = app, activity = activity, onBack = onBack, onNavigate = onNavigate)
        YouSubPage.Acknowledgements -> AcknowledgementsSettingsSubScreen(app = app, activity = activity, onBack = onBack)
    }
}

// ============================================================================
// Device Name sub-screen (1:1 parity with iOS DeviceNameSettingView)
// ============================================================================

@Composable
private fun DeviceNameSettingsSubScreen(
    app: AppModel,
    onBack: () -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val ui by app.state.collectAsState()
    val colors = Palette.colors
    val suggestedName = remember { Build.MODEL?.trim()?.takeIf { it.isNotEmpty() } ?: "Android" }
    val currentEffective = effectiveDeviceName(ui.chosenDeviceName)
    var draft by remember(ui.chosenDeviceName) { mutableStateOf(currentEffective) }
    val cleaned = remember(draft) { draft.trim().replace(Regex("\\s+"), " ").takeIf { it.isNotEmpty() } }
    val canSave = cleaned != null && cleaned != currentEffective
    val deviceWord = if (KettuStrings.isChinese()) "设备" else "device"

    fun save() {
        val value = cleaned ?: return
        app.setChosenDeviceName(if (value == suggestedName) null else value)
        app.showToast(if (KettuStrings.isChinese()) "设备名称已更新" else "Device name updated")
        onBack()
    }

    SettingsLazyPage(
        title = KettuStrings.t("Name"),
        onBack = onBack,
        topPadding = 16.dp,
        itemSpacing = 16.dp,
        trailing = {
            TextButton(
                onClick = ::save,
                enabled = canSave,
            ) {
                Text(
                    text = KettuStrings.t("Save"),
                    style = KettuType.buttonSmall.copy(fontWeight = FontWeight.SemiBold),
                    color = if (canSave) colors.control else colors.faint,
                )
            }
        },
    ) {
            item(key = "device_name_input") {
                SettingsGroupSection(
                    footer = KettuStrings.tf(
                        "Computers you pair with from now on show this name. To change it on a computer this %@ already reaches, open that computer's page.",
                        deviceWord,
                    ),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 14.dp, vertical = 14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Box(modifier = Modifier.weight(1f)) {
                            if (draft.isEmpty()) {
                                Text(
                                    text = suggestedName,
                                    style = KettuType.body,
                                    color = colors.faint,
                                )
                            }
                            BasicTextField(
                                value = draft,
                                onValueChange = { draft = it.take(64) },
                                singleLine = true,
                                textStyle = KettuType.body.copy(color = colors.ink),
                                cursorBrush = SolidColor(colors.control),
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                        if (draft.isNotEmpty()) {
                            Box(
                                modifier = Modifier
                                    .size(24.dp)
                                    .clip(CircleShape)
                                    .background(colors.subtle)
                                    .clickable { draft = "" },
                                contentAlignment = Alignment.Center,
                            ) {
                                KettuIconView(icon = KettuIcon.Close, size = 13.dp, tint = colors.ink3)
                            }
                        }
                    }
                }
            }

            if (ui.chosenDeviceName != null) {
                item(key = "device_name_reset") {
                    SettingsGroupSection {
                        SettingsItemRow(
                            title = if (KettuStrings.isChinese()) "恢复默认名称" else "Reset to default",
                            value = suggestedName,
                            icon = KettuIcon.Refresh,
                            onClick = {
                                app.setChosenDeviceName(null)
                                app.showToast(if (KettuStrings.isChinese()) "已恢复默认名称" else "Reset to default name")
                                onBack()
                            },
                        )
                    }
                }
            }
    }
}

// ============================================================================
// Device-local Input & Send preferences (1:1 parity with iOS InputSettingsView)
// ============================================================================

@Composable
private fun InputSettingsSubScreen(
    app: AppModel,
    onBack: () -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val ui by app.state.collectAsState()
    val colors = Palette.colors
    val deviceWord = if (KettuStrings.isChinese()) "设备" else "device"

    SettingsLazyPage(
        title = KettuStrings.t("Input"),
        onBack = onBack,
    ) {
            item(key = "input_keyboard") {
                SettingsGroupSection(
                    header = KettuStrings.t("Keyboard"),
                    footer = KettuStrings.t(
                        "When on, the keyboard's Return key becomes Send and submits your message. With a hardware keyboard, press Return to send and Shift+Return for a new line. When off, Return inserts a new line.",
                    ),
                ) {
                    SettingsToggleRow(
                        title = KettuStrings.t("Send with Return"),
                        icon = KettuIcon.Send,
                        checked = ui.returnToSend,
                        onCheckedChange = { app.setReturnToSend(it) },
                    )
                }
            }

            item(key = "input_running_send") {
                SettingsGroupSection(
                    header = KettuStrings.t("While a turn is running"),
                    footer = KettuStrings.tf(
                        "Applies only on this %@. Hold the Send button to choose the other action for a single message. Agents that cannot steer still queue.",
                        deviceWord,
                    ),
                ) {
                    SettingsItemRow(
                        title = KettuStrings.t("Queue"),
                        subtitle = KettuStrings.t("Waits in the queue until this turn ends."),
                        trailing = {
                            if (ui.runningSendMode == RunningSendMode.QUEUE) {
                                KettuIconView(icon = KettuIcon.Check, size = 18.dp, tint = colors.control)
                            }
                        },
                        onClick = { app.setRunningSendMode(RunningSendMode.QUEUE) },
                    )
                    SettingsRowDivider(startIndent = 14.dp)
                    SettingsItemRow(
                        title = KettuStrings.t("Send now"),
                        subtitle = KettuStrings.t("Sends into this turn right away when the agent supports it."),
                        trailing = {
                            if (ui.runningSendMode == RunningSendMode.STEER) {
                                KettuIconView(icon = KettuIcon.Check, size = 18.dp, tint = colors.control)
                            }
                        },
                        onClick = { app.setRunningSendMode(RunningSendMode.STEER) },
                    )
                }
            }
    }
}

// ============================================================================
// 子页 1：Account（账号档案、设备管理、修改本机名、切换/退出、删除账号）
// ============================================================================

@Composable
private fun AccountSettingsSubScreen(
    app: AppModel,
    activity: AppCompatActivity,
    onBack: () -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val ui by app.state.collectAsState()
    val accountStatus by app.account.status.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()

    val signedIn = accountStatus.accountOrNull
    var clients by remember { mutableStateOf<List<AccountClient>?>(null) }
    var loadingClients by remember { mutableStateOf(false) }
    var loadError by remember { mutableStateOf<String?>(null) }
    var signingOutClientId by remember { mutableStateOf<String?>(null) }
    var confirmKickClient by remember { mutableStateOf<AccountClient?>(null) }
    var confirmSignOut by remember { mutableStateOf(false) }
    var confirmSwitchAccount by remember { mutableStateOf(false) }
    var pendingExternalUrl by remember { mutableStateOf<String?>(null) }
    var actionError by remember { mutableStateOf<String?>(null) }

    fun reloadClients() {
        if (app.account.status.value !is AccountStatus.SignedIn) return
        loadingClients = true
        loadError = null
        scope.launch {
            runCatching {
                app.account.check()
                scope.launch { app.refreshAccountAvatar(force = true, resetRetry = true, cancelInFlight = true) }
                app.account.clients()
            }.onSuccess { list ->
                clients = list
            }.onFailure { err ->
                loadError = err.message ?: KettuStrings.t("Couldn't load the devices.")
            }
            loadingClients = false
        }
    }

    LaunchedEffect(signedIn?.profile?.id) {
        if (signedIn != null) reloadClients() else clients = null
    }

    SettingsLazyPage(
        title = KettuStrings.t("Account"),
        onBack = onBack,
        trailing = if (signedIn != null) {
            {
                if (loadingClients) {
                    Box(
                        modifier = Modifier.size(48.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Box(
                            modifier = Modifier
                                .size(38.dp)
                                .kettuGlass(
                                    shape = CircleShape,
                                    style = KettuGlassStyle.Surface,
                                    shadowElevation = 4.dp,
                                ),
                            contentAlignment = Alignment.Center,
                        ) {
                            DotMatrix(size = 14.dp, color = colors.fox, animated = true)
                        }
                    }
                } else {
                    KettuGlassIconButton(
                        icon = KettuIcon.Refresh,
                        contentDescription = KettuStrings.t("Refresh"),
                        onClick = { reloadClients() },
                        badgeCutoutColor = colors.desk,
                    )
                }
            }
        } else {
            null
        },
    ) {
            if (signedIn == null) {
                item(key = "acct_signed_out") {
                    YouSignInPromptCard(
                        localMode = ui.localMode,
                        signingIn = accountStatus is AccountStatus.SigningIn,
                        signedOutReason = (accountStatus as? AccountStatus.SignedOut)?.reason,
                        onSignIn = {
                            scope.launch {
                                val res = app.signInWithBrowser(activity)
                                val failed = (res as? AccountStatus.SignedOut)?.failure
                                if (failed != null) actionError = failed.localizedNotice()
                            }
                        },
                        onCancelSignIn = {
                            app.cancelPendingOAuth()
                            scope.launch { app.account.cancelSignIn() }
                        },
                    )
                }
            } else {
                // 账号档案 Hero
                item(key = "acct_hero") {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(vertical = 8.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        AccountAvatarView(
                            name = signedIn.profile.displayName,
                            avatarUrl = signedIn.profile.avatarUrl,
                            size = 76.dp,
                        )
                        Spacer(Modifier.height(10.dp))
                        Text(
                            text = signedIn.profile.displayName,
                            style = KettuType.pageTitle.copy(fontSize = 21.sp),
                            color = colors.ink,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        if (signedIn.profile.name != null) {
                            Spacer(Modifier.height(2.dp))
                            Text(
                                text = signedIn.profile.email,
                                style = KettuType.facts.copy(fontSize = 14.5.sp),
                                color = colors.ink3,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        Spacer(Modifier.height(12.dp))
                        KettuButton(
                            text = if (KettuStrings.isChinese()) "打开 Tutti 网页版" else "Open Tutti on the web",
                            icon = KettuIcon.External,
                            style = KettuButtonStyle.Subtle,
                            compact = true,
                            onClick = { pendingExternalUrl = KETTU_WEBSITE_URL },
                        )
                    }
                }

                // 账号额度卡片：设备数与云端存储，不写套餐名
                val plan = signedIn.plan
                val usage = signedIn.usage
                if (plan != null && usage != null) {
                    item(key = "acct_plan") {
                        SettingsGroupSection(
                            footer = KettuStrings.t("Every app signed in to your account counts as a device, your computers included."),
                            contentPadding = PaddingValues(14.dp),
                        ) {
                            val maxDevicesLabel = plan.maxDevices?.toString() ?: "∞"
                            val devicesValue = if (KettuStrings.isChinese()) {
                                "${usage.devices} / $maxDevicesLabel"
                            } else {
                                "${usage.devices} of $maxDevicesLabel"
                            }
                            val devicesFraction = plan.maxDevices?.let {
                                usage.devices.toFloat() / it.coerceAtLeast(1).toFloat()
                            } ?: if (usage.devices > 0) 0.12f else 0f
                            AccountLimitBarView(
                                title = KettuStrings.t("Devices"),
                                value = devicesValue,
                                fraction = devicesFraction,
                                large = true,
                            )
                            Spacer(Modifier.height(14.dp))
                            AccountLimitBarView(
                                title = KettuStrings.t("Cloud storage"),
                                value = formatPlanStorage(usage.storageBytes, plan.storageBytes),
                                fraction = usage.storageBytes.toFloat() / plan.storageBytes.coerceAtLeast(1L).toFloat(),
                                large = true,
                            )
                        }
                    }
                }
            }

            // 已登录的客户端设备列表
            if (signedIn != null) {
                item(key = "acct_clients") {
                    SettingsGroupSection(
                        header = KettuStrings.t("Signed in on"),
                        footer = if (KettuStrings.isChinese()) {
                            "可将其他设备从此账号下线。下线后的电脑仍保留配对，可在同一局域网内直连。"
                        } else {
                            "Sign out any other device below. A computer you sign out stays paired and still works on your own network."
                        },
                    ) {
                        when {
                            loadingClients && clients == null -> {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(16.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    DotMatrix(
                                        size = 16.dp,
                                        color = colors.control,
                                    )
                                    Text(
                                        text = if (KettuStrings.isChinese()) "正在读取设备列表…" else "Loading devices…",
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                    )
                                }
                            }
                            loadError != null && clients == null -> {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(14.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    SelectionContainer(modifier = Modifier.weight(1f)) {
                                        Text(
                                            text = loadError ?: KettuStrings.t("Couldn't load the devices."),
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                        )
                                    }
                                    KettuButton(
                                        text = KettuStrings.t("Try again"),
                                        style = KettuButtonStyle.Subtle,
                                        compact = true,
                                        onClick = { reloadClients() },
                                    )
                                }
                            }
                            clients.isNullOrEmpty() -> {
                                Text(
                                    text = if (KettuStrings.isChinese()) "暂无设备记录" else "No signed-in devices found",
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                    modifier = Modifier.padding(14.dp),
                                )
                            }
                            else -> {
                                val list = clients.orEmpty()
                                list.forEachIndexed { idx, client ->
                                    if (idx > 0) SettingsRowDivider()
                                    AccountClientRow(
                                        client = client,
                                        busy = signingOutClientId == client.id,
                                        onRequestSignOut = if (app.account.workspace == null) ({ confirmKickClient = client }) else null,
                                    )
                                }
                            }
                        }
                    }
                }

                // 切换账号与退出登录
                item(key = "acct_switch_signout") {
                    SettingsGroupSection {
                        SettingsItemRow(
                            title = if (KettuStrings.isChinese()) "切换账号" else "Switch account",
                            icon = KettuIcon.Swap,
                            iconTint = colors.control,
                            titleColor = colors.control,
                            onClick = { confirmSwitchAccount = true },
                        )
                        SettingsRowDivider()
                        SettingsItemRow(
                            title = KettuStrings.t("Sign out"),
                            icon = KettuIcon.Logout,
                            iconTint = colors.dangerStrong,
                            titleColor = colors.dangerStrong,
                            onClick = { confirmSignOut = true },
                        )
                    }
                }

            }
    }

    // 单台设备确认下线弹窗
    confirmKickClient?.let { target ->
        AlertDialog(
            onDismissRequest = { confirmKickClient = null },
            containerColor = colors.card,
            title = {
                Text(
                    text = if (KettuStrings.isChinese()) "下线「${target.name}」？" else "Sign out ${target.name}?",
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
            },
            text = {
                Text(
                    text = if (KettuStrings.isChinese()) {
                        "该设备将退出你的 Tutti 账号，不再通过中继连接；若它是电脑，局域网内配对连接不受影响。"
                    } else {
                        "This device will be signed out of your Tutti account. If it is a computer, it stays paired on your own network."
                    },
                    style = KettuType.body,
                    color = colors.ink2,
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val id = target.id
                        confirmKickClient = null
                        signingOutClientId = id
                        scope.launch {
                            runCatching {
                                app.account.signOutClient(id)
                            }.onSuccess {
                                clients = clients?.filterNot { it.id == id }
                                app.account.check()
                                app.showToast(
                                    if (KettuStrings.isChinese()) "已下线 ${target.name}" else "Signed out ${target.name}",
                                )
                            }.onFailure { err ->
                                actionError = err.message ?: KettuStrings.t("Couldn't sign out the device")
                            }
                            signingOutClientId = null
                        }
                    },
                ) {
                    Text(KettuStrings.t("Sign out"), color = colors.dangerStrong)
                }
            },
            dismissButton = {
                TextButton(onClick = { confirmKickClient = null }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }

    // 切换账号确认
    if (confirmSwitchAccount) {
        AlertDialog(
            onDismissRequest = { confirmSwitchAccount = false },
            containerColor = colors.card,
            title = {
                Text(
                    text = if (KettuStrings.isChinese()) "切换 Tutti 账号？" else "Switch Tutti account?",
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
            },
            text = {
                Text(
                    text = if (KettuStrings.isChinese()) {
                        "退出当前账号后，可在此登录其他账号。原账号下的电脑会在本地暂时收起，切回该账号时自动恢复。"
                    } else {
                        "Sign out and return to the Tutti sign-in screen."
                    },
                    style = KettuType.body,
                    color = colors.ink2,
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmSwitchAccount = false
                        scope.launch {
                            app.signOutWorkspace()
                        }
                    },
                ) {
                    Text(if (KettuStrings.isChinese()) "继续切换" else "Continue", color = colors.control)
                }
            },
            dismissButton = {
                TextButton(onClick = { confirmSwitchAccount = false }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }

    // 退出登录确认
    if (confirmSignOut) {
        SignOutConfirmDialog(
            onConfirm = {
                confirmSignOut = false
                scope.launch {
                    app.signOutWorkspace()
                    app.showToast(if (KettuStrings.isChinese()) "已退出登录" else "Signed out")
                }
            },
            onDismiss = { confirmSignOut = false },
        )
    }

    actionError?.let { msg ->
        AlertDialog(
            onDismissRequest = { actionError = null },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Couldn't sign out the device"), style = KettuType.navTitle, color = colors.ink) },
            text = { Text(msg, style = KettuType.body, color = colors.ink2) },
            confirmButton = {
                TextButton(onClick = { actionError = null }) {
                    Text(KettuStrings.t("OK"), color = colors.control)
                }
            },
        )
    }

    pendingExternalUrl?.let { url ->
        LinkConfirmationDialog(
            url = url,
            onConfirm = {
                pendingExternalUrl = null
                openExternalUrl(activity, url)
            },
            onDismiss = { pendingExternalUrl = null },
        )
    }
}

@Composable
private fun AccountClientRow(
    client: AccountClient,
    busy: Boolean,
    onRequestSignOut: (() -> Unit)?,
) {
    val langVersion = LocalLanguageVersion.current
    val colors = Palette.colors
    val kettuLine = remember(client, langVersion) {
        val appPart = when {
            client.kind == AccountClient.Kind.DAEMON && !client.version.isNullOrBlank() ->
                KettuStrings.tf("Kettu daemon %@", client.version)
            client.kind == AccountClient.Kind.WEB -> KettuStrings.t("Kettu on the web")
            !client.version.isNullOrBlank() -> "Tutti ${client.version}"
            else -> "Tutti"
        }
        val base = if (client.os.isNotBlank()) "$appPart · ${client.os}" else appPart
        val seen = if (!client.current) formatClientLastSeen(client.lastUsedAtMs) else null
        if (seen != null) "$base · $seen" else base
    }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Box(modifier = Modifier.width(24.dp), contentAlignment = Alignment.Center) {
            if (client.isComputer) {
                HostSystemIcon(system = client.os, size = 20.dp, tint = colors.ink)
            } else {
                val icon = when (client.kind) {
                    AccountClient.Kind.WEB -> KettuIcon.Globe
                    else -> if (client.os.contains("iPad", ignoreCase = true) || client.name.contains("Tab", ignoreCase = true)) {
                        KettuIcon.Tablet
                    } else {
                        KettuIcon.Phone
                    }
                }
                KettuIconView(icon = icon, size = 20.dp, tint = colors.iconInk)
            }
        }
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                text = client.name,
                style = KettuType.rowTitle,
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = kettuLine,
                style = KettuType.facts,
                color = colors.ink3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        if (client.current) {
            KettuTag(
                text = if (KettuStrings.isChinese()) "这台设备" else "This device",
                color = colors.primaryInk,
                background = colors.primaryBg,
            )
        } else if (busy) {
            DotMatrix(
                size = 16.dp,
                color = colors.dangerStrong,
            )
        } else if (onRequestSignOut != null) {
            KettuButton(
                text = KettuStrings.t("Sign out"),
                style = KettuButtonStyle.Danger,
                compact = true,
                onClick = onRequestSignOut,
            )
        }
    }
}

@Composable
private fun SignOutConfirmDialog(
    onConfirm: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = colors.card,
        title = {
            Text(
                text = KettuStrings.t("Sign out of Kettu?"),
                style = KettuType.navTitle,
                color = colors.ink,
            )
        },
        text = {
            Text(
                text = if (KettuStrings.isChinese()) {
                    "通过中继连接的电脑仍会留在这台设备上，重新登录后会自动恢复连接。"
                } else {
                    "Hosts reached through the relay stay on this device and connect again once you sign in."
                },
                style = KettuType.body,
                color = colors.ink2,
            )
        },
        confirmButton = {
            TextButton(onClick = onConfirm) {
                Text(KettuStrings.t("Sign out"), color = colors.dangerStrong)
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) {
                Text(KettuStrings.t("Cancel"), color = colors.ink2)
            }
        },
    )
}

// ============================================================================
// 子页 2：Connection（本地优先、中继开关、实时中继测速表、端到端隐私对照表）
// ============================================================================

/** Pure-official relay region radio row used inside the Official relay region picker sheet. */
@Composable
private fun OfficialRegionPickerRow(
    title: String,
    subtitle: String? = null,
    selected: Boolean,
    inUse: Boolean = false,
    enabled: Boolean = true,
    locked: Boolean = false,
    trailing: (@Composable () -> Unit)? = null,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val interactive = enabled && !locked
    val effectiveSelected = selected && !locked
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(enabled = interactive, onClick = onClick)
            .alpha(if (locked) OfficialRelayRegionEntitlement.LOCKED_ROW_ALPHA else 1f)
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Box(
            modifier = Modifier
                .size(20.dp)
                .clip(CircleShape)
                .background(if (effectiveSelected) colors.control else Color.Transparent)
                .then(
                    if (effectiveSelected) Modifier else Modifier.border(1.5.dp, colors.ink3.copy(alpha = 0.6f), CircleShape),
                ),
            contentAlignment = Alignment.Center,
        ) {
            if (effectiveSelected) {
                KettuIconView(icon = KettuIcon.Check, size = 13.dp, tint = colors.card)
            }
        }
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(
                    text = title,
                    style = KettuType.rowTitle,
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                if (inUse) {
                    ConnectionStatusDot(state = HostLinkVisual.Online, size = 7.dp)
                }
            }
            if (!subtitle.isNullOrBlank()) {
                Text(
                    text = subtitle,
                    style = KettuType.facts,
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        if (trailing != null || locked) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                trailing?.invoke()
                if (locked) {
                    KettuIconView(
                        icon = KettuIcon.Lock,
                        size = 14.dp,
                        tint = colors.ink3,
                    )
                }
            }
        }
    }
}

/**
 * Pure-official Kettu relay region picker sheet (Frame 7).
 * Strictly lists Automatic (Recommended) plus verified localized official Kettu regions —
 * owner-hosted relays and raw official hostnames/IPs never appear here.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun OfficialRelayRegionPickerSheet(
    preference: RelayPreference,
    regionRows: List<RelayDisplay.ConnectionRegionRow>,
    hasOfficialEntitlement: Boolean,
    measuring: Boolean,
    onTestSpeeds: () -> Unit,
    onSelect: (RelayPreference) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val normalizedPref = RelayDisplay.normalizeGlobalOfficialPreference(preference)

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = colors.desk,
    ) {
        val officialGroupRows = regionRows.filter { it.group == RelayGroup.OFFICIAL }
        val communityGroupRows = regionRows.filter { it.group == RelayGroup.COMMUNITY }
        val otherRows = regionRows.filter { it.group == null }
        val hasGroupedRegions = officialGroupRows.isNotEmpty() || communityGroupRows.isNotEmpty()

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp)
                .padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Text(
                    text = KettuStrings.t("Official relay regions"),
                    style = KettuType.navTitle,
                    color = colors.ink,
                    modifier = Modifier.weight(1f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Row(
                        modifier = Modifier
                            .clip(RoundedCornerShape(8.dp))
                            .clickable(enabled = !measuring, onClick = onTestSpeeds)
                            .padding(horizontal = 8.dp, vertical = 5.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        if (measuring) {
                            DotMatrix(size = 13.dp, color = colors.control)
                        } else {
                            KettuIconView(icon = KettuIcon.Refresh, size = 14.dp, tint = colors.control)
                        }
                        Text(
                            text = if (measuring) KettuStrings.t("Testing…") else KettuStrings.t("Test speeds"),
                            style = KettuType.buttonSmall.copy(fontSize = 13.sp),
                            color = colors.control,
                        )
                    }
                    TextButton(onClick = onDismiss) {
                        Text(
                            text = KettuStrings.t("Done"),
                            style = KettuType.buttonSmall.copy(fontWeight = FontWeight.SemiBold),
                            color = colors.control,
                        )
                    }
                }
            }

            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f, fill = false)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                KettuCard(
                    modifier = Modifier.fillMaxWidth(),
                    cornerRadius = 15.dp,
                    padding = PaddingValues(0.dp),
                ) {
                    OfficialRegionPickerRow(
                        title = KettuStrings.t("Automatic"),
                        subtitle = KettuStrings.t("Picks the fastest official region"),
                        selected = normalizedPref == RelayPreference.Automatic,
                        trailing = {
                            KettuTag(
                                text = KettuStrings.t("Recommended"),
                                color = colors.primaryInk,
                                background = colors.primaryBg,
                            )
                        },
                        onClick = { onSelect(RelayPreference.Automatic) },
                    )

                    if (!hasGroupedRegions) {
                        regionRows.forEach { row ->
                            SettingsRowDivider()
                            val selected = normalizedPref == RelayPreference.Official(row.regionId)
                            OfficialRegionPickerRow(
                                title = row.name,
                                subtitle = if (row.inUse) KettuStrings.t("In use") else null,
                                selected = selected,
                                inUse = row.inUse,
                                trailing = {
                                    val rtt = row.rtt
                                    if (rtt != null) {
                                        KettuTag(
                                            text = "$rtt ms",
                                            color = if (rtt < 80) colors.success else colors.ink2,
                                            background = if (rtt < 80) colors.successTint else colors.subtle,
                                        )
                                    } else if (row.inUse) {
                                        KettuTag(
                                            text = KettuStrings.t("In use"),
                                            color = colors.success,
                                            background = colors.successTint,
                                        )
                                    }
                                },
                                onClick = { onSelect(RelayPreference.Official(row.regionId)) },
                            )
                        }
                    }
                }

                if (hasGroupedRegions) {
                    if (officialGroupRows.isNotEmpty()) {
                        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            Row(
                                modifier = Modifier.padding(horizontal = 4.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Text(
                                    text = KettuStrings.t("Official Relay"),
                                    style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                                    color = colors.ink2,
                                )
                            }
                            KettuCard(
                                modifier = Modifier.fillMaxWidth(),
                                cornerRadius = 15.dp,
                                padding = PaddingValues(0.dp),
                            ) {
                                officialGroupRows.forEachIndexed { idx, row ->
                                    if (idx > 0) SettingsRowDivider()
                                    val locked = OfficialRelayRegionEntitlement.isRowLocked(row, hasOfficialEntitlement)
                                    val selected = OfficialRelayRegionEntitlement.isRowSelected(
                                        normalizedPreference = normalizedPref,
                                        row = row,
                                        hasOfficialEntitlement = hasOfficialEntitlement,
                                    )
                                    OfficialRegionPickerRow(
                                        title = row.name,
                                        subtitle = if (row.inUse) KettuStrings.t("In use") else KettuStrings.t("Low-latency · Supports Remote Desktop"),
                                        selected = selected,
                                        inUse = row.inUse,
                                        enabled = !locked,
                                        locked = locked,
                                        trailing = {
                                            val rtt = row.rtt
                                            if (rtt != null) {
                                                KettuTag(
                                                    text = "$rtt ms",
                                                    color = if (rtt < 80) colors.success else colors.ink2,
                                                    background = if (rtt < 80) colors.successTint else colors.subtle,
                                                )
                                            } else if (row.inUse) {
                                                KettuTag(
                                                    text = KettuStrings.t("In use"),
                                                    color = colors.success,
                                                    background = colors.successTint,
                                                )
                                            }
                                        },
                                        onClick = {
                                            OfficialRelayRegionEntitlement
                                                .nextPreferenceForTap(row, hasOfficialEntitlement)
                                                ?.let(onSelect)
                                        },
                                    )
                                }
                            }
                            if (!hasOfficialEntitlement) {
                                Text(
                                    text = KettuStrings.t("Official Relay nodes require Official Relay access on your account. Community Sponsored Pool nodes below remain available."),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                    modifier = Modifier.padding(horizontal = 4.dp),
                                )
                            }
                        }
                    }

                    if (communityGroupRows.isNotEmpty()) {
                        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            Row(
                                modifier = Modifier.padding(horizontal = 4.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Text(
                                    text = KettuStrings.t("Community Sponsored Pool"),
                                    style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                                    color = colors.ink2,
                                )
                                KettuTag(
                                    text = KettuStrings.t("Free · Unlimited"),
                                    color = colors.success,
                                    background = colors.successTint,
                                )
                            }
                            KettuCard(
                                modifier = Modifier.fillMaxWidth(),
                                cornerRadius = 15.dp,
                                padding = PaddingValues(0.dp),
                            ) {
                                communityGroupRows.forEachIndexed { idx, row ->
                                    if (idx > 0) SettingsRowDivider()
                                    val selected = normalizedPref == RelayPreference.Official(row.regionId)
                                    OfficialRegionPickerRow(
                                        title = row.name,
                                        subtitle = if (row.inUse) KettuStrings.t("In use") else KettuStrings.t("Sessions & messages · Excludes Remote Desktop"),
                                        selected = selected,
                                        inUse = row.inUse,
                                        trailing = {
                                            val rtt = row.rtt
                                            if (rtt != null) {
                                                KettuTag(
                                                    text = "$rtt ms",
                                                    color = if (rtt < 80) colors.success else colors.ink2,
                                                    background = if (rtt < 80) colors.successTint else colors.subtle,
                                                )
                                            } else if (row.inUse) {
                                                KettuTag(
                                                    text = KettuStrings.t("In use"),
                                                    color = colors.success,
                                                    background = colors.successTint,
                                                )
                                            }
                                        },
                                        onClick = { onSelect(RelayPreference.Official(row.regionId)) },
                                    )
                                }
                            }
                        }
                    }

                    if (otherRows.isNotEmpty()) {
                        KettuCard(
                            modifier = Modifier.fillMaxWidth(),
                            cornerRadius = 15.dp,
                            padding = PaddingValues(0.dp),
                        ) {
                            otherRows.forEachIndexed { idx, row ->
                                if (idx > 0) SettingsRowDivider()
                                val selected = normalizedPref == RelayPreference.Official(row.regionId)
                                OfficialRegionPickerRow(
                                    title = row.name,
                                    subtitle = if (row.inUse) KettuStrings.t("In use") else null,
                                    selected = selected,
                                    inUse = row.inUse,
                                    trailing = {
                                        val rtt = row.rtt
                                        if (rtt != null) {
                                            KettuTag(
                                                text = "$rtt ms",
                                                color = if (rtt < 80) colors.success else colors.ink2,
                                                background = if (rtt < 80) colors.successTint else colors.subtle,
                                            )
                                        } else if (row.inUse) {
                                            KettuTag(
                                                text = KettuStrings.t("In use"),
                                                color = colors.success,
                                                background = colors.successTint,
                                            )
                                        }
                                    },
                                    onClick = { onSelect(RelayPreference.Official(row.regionId)) },
                                )
                            }
                        }
                    }
                }

                Text(
                    text = KettuStrings.t("Only localized official Kettu regions are shown here. Owner-hosted relays are configured per computer."),
                    style = KettuType.facts,
                    color = colors.ink3,
                    modifier = Modifier.padding(horizontal = 4.dp),
                )
            }
        }
    }
}

@Composable
private fun ConnectionSettingsSubScreen(
    app: AppModel,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val langVersion = LocalLanguageVersion.current
    val ui by app.state.collectAsState()
    val accountStatus by app.account.status.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()

    val signedIn = accountStatus is AccountStatus.SignedIn
    val hostPairs = ui.hosts.map { it to it.state.collectAsState().value }
    val deviceWord = if (KettuStrings.isChinese()) "设备" else "device"

    val snapshot by app.regionSnapshot.collectAsState()
    var measuring by remember { mutableStateOf(false) }
    var showRegionPicker by remember { mutableStateOf(false) }
    var showOwnRelayDiscoverySheet by remember { mutableStateOf(false) }
    var editingOwnRelayDiscovery by remember { mutableStateOf<OwnRelayDiscoverySummary?>(null) }

    // Normalize any legacy global Own relay preference back to Automatic on entry.
    LaunchedEffect(ui.preferredRelay) {
        if (ui.preferredRelay is RelayPreference.Own) {
            app.setPreferredRelay(RelayPreference.Automatic)
        }
    }

    LaunchedEffect(signedIn, ui.localMode, ui.relayEnabled, hostPairs) {
        app.syncOwnRelays()
        app.regions.setActive(signedIn && !ui.localMode && ui.relayEnabled)
        app.regions.setForeground(true)
    }

    val relayUse = remember(signedIn, ui.localMode, ui.relayEnabled, hostPairs, snapshot, app.regions.main) {
        RelayUse.summarize(
            isSignedIn = signedIn,
            kettuRelayOn = ui.relayEnabled && !ui.localMode,
            hosts = hostPairs.map { (host, st) ->
                RelayHostSnapshot(
                    state = if (st.linkVisual == HostLinkVisual.Online) {
                        sh.kettu.kit.remote.ConnectionState.Online
                    } else {
                        sh.kettu.kit.remote.ConnectionState.Offline()
                    },
                    reach = st.reach ?: host.remote?.reachState?.value,
                    ownRelay = st.ownRelay ?: host.ownRelayEndpoint?.url,
                    ownRelays = st.ownRelays.map { it.url },
                    usesKettuRelay = st.usesKettuRelay,
                )
            },
            main = app.regions.main,
            isOfficialOrigin = { snapshot.isKnownOrigin(it) },
        )
    }

    val officialInUseOrigins = remember(hostPairs, snapshot, app.regions.main) {
        RelayDisplay.activeOfficialRelayOrigins(
            hosts = hostPairs.map { (host, st) ->
                RelayDisplay.HostConnectionEntry(
                    linkVisual = st.linkVisual,
                    reach = st.reach ?: host.remote?.reachState?.value,
                    ownRelay = st.ownRelay,
                    isOwnRelay = host.isOwnRelay,
                    usesKettuRelay = st.usesKettuRelay,
                )
            },
            snapshot = snapshot,
            main = app.regions.main,
        )
    }

    val officialOn = ui.relayEnabled && !ui.localMode
    val preference = RelayDisplay.normalizeGlobalOfficialPreference(ui.preferredRelay)

    // Sorted pure-official region rows: active in-use official regions first, then by lowest RTT.
    val regionRows = remember(snapshot, officialInUseOrigins, langVersion, app.regions.main) {
        RelayDisplay.buildConnectionRegionRows(
            snapshot = snapshot,
            inUseOrigins = officialInUseOrigins,
            main = app.regions.main,
        )
    }

    val officialPreferenceSummary = remember(preference, snapshot, officialInUseOrigins, langVersion, app.regions.main) {
        RelayDisplay.formatOfficialPreferenceSummary(
            preference = preference,
            snapshot = snapshot,
            inUseOrigins = officialInUseOrigins,
            main = app.regions.main,
        )
    }

    fun triggerPingRefresh() {
        if (measuring) return
        measuring = true
        scope.launch {
            runCatching {
                app.refreshRelaySpeeds()
            }
            measuring = false
        }
    }

    SettingsLazyPage(
        title = KettuStrings.t("Connection"),
        onBack = onBack,
    ) {
            // 1. Official Kettu relay toggle + collapsed pure-official region summary row
            item(key = "conn_official_relay") {
                val footerText = when {
                    !signedIn -> if (relayUse.hasOwnRelay) {
                        KettuStrings.t("The official Kettu relay needs a Kettu account. Computers on your own relay still connect without one.")
                    } else {
                        KettuStrings.tf(
                            "The official Kettu relay needs a Kettu account. Without one this %@ reaches your computers on your local network or VPN only.",
                            deviceWord,
                        )
                    }
                    officialOn && relayUse.kettuUnreachable && relayUse.kettuOrigins.isEmpty() ->
                        KettuStrings.t("Kettu keeps trying. On your local network, computers are still reached directly.")
                    else -> null
                }
                SettingsGroupSection(
                    header = KettuStrings.t("Official Kettu relay"),
                    footer = footerText,
                ) {
                    if (signedIn) {
                        val toggleSubtitle = when {
                            officialOn -> KettuStrings.t("Reach computers without your own relay and enable one-tap discovery")
                            relayUse.hasOwnRelay -> KettuStrings.t("Off: only local network, VPN, or your own relay")
                            else -> KettuStrings.t("Off: only local network or VPN")
                        }
                        SettingsToggleRow(
                            title = KettuStrings.t("Use official Kettu relay"),
                            subtitle = toggleSubtitle,
                            icon = KettuIcon.Relay,
                            checked = officialOn,
                            onCheckedChange = { on ->
                                if (on && ui.localMode) {
                                    app.setLocalMode(false)
                                }
                                app.setRelayEnabled(on)
                            },
                        )
                        SettingsRowDivider()
                        SettingsItemRow(
                            title = KettuStrings.t("Official relay region"),
                            subtitle = officialPreferenceSummary,
                            icon = KettuIcon.Globe,
                            value = KettuStrings.t("Choose"),
                            valueColor = if (officialOn) colors.control else colors.ink3,
                            showChevron = true,
                            enabled = officialOn,
                            onClick = { showRegionPicker = true },
                        )
                    } else {
                        SettingsItemRow(
                            title = KettuStrings.t("Official Kettu relay"),
                            subtitle = KettuStrings.t("Used when not on your local network"),
                            icon = KettuIcon.Relay,
                            value = KettuStrings.t("Needs an account"),
                        )
                    }
                }
            }

            // 2. Isolation callout when official Kettu relay is switched off
            if (signedIn && !officialOn) {
                item(key = "conn_official_off_callout") {
                    val ownHostNames = hostPairs.filter { it.second.ownRelay != null || it.second.ownRelays.isNotEmpty() }.map { it.second.name }
                    val calloutTitle = if (ownHostNames.isNotEmpty()) {
                        KettuStrings.t("Own relay stays connected")
                    } else {
                        KettuStrings.t("Local network & VPN unaffected")
                    }
                    val calloutBody = if (ownHostNames.isNotEmpty()) {
                        KettuStrings.tf(
                            "Turning off the official Kettu relay only stops Kettu-operated servers. Computers using your own relay (%@) and local network / VPN connections remain unaffected.",
                            ownHostNames.joinToString(", "),
                        )
                    } else {
                        KettuStrings.t("Turning off the official Kettu relay only stops Kettu-operated servers. Direct LAN, VPN, and owner-hosted relays remain active and unaffected.")
                    }
                    HostBanner(
                        title = calloutTitle,
                        text = calloutBody,
                        icon = KettuIcon.ShieldCheck,
                        tone = "info",
                    )
                }
            }

            // 2.5 自建中继免账号发现管理区（支持 0..8 个独立密钥，未登录官方账号同样可用）
            item(key = "conn_own_relay_discovery") {
                val savedDiscoveries = ui.ownRelayDiscoveries
                SettingsGroupSection(
                    header = KettuStrings.t("Self-hosted relay discovery"),
                    footer = KettuStrings.t(
                        "Each access key is stored encrypted on this device and only sent to its matching self-hosted relay when listing computers.",
                    ),
                ) {
                    if (savedDiscoveries.isEmpty()) {
                        SettingsItemRow(
                            title = KettuStrings.t("Find on your own relay"),
                            subtitle = KettuStrings.t(
                                "Save your kettu-relay link to discover online computers without a Kettu account.",
                            ),
                            icon = KettuIcon.Relay,
                            value = KettuStrings.t("Set up (action)"),
                            valueColor = colors.control,
                            showChevron = true,
                            onClick = {
                                editingOwnRelayDiscovery = null
                                showOwnRelayDiscoverySheet = true
                            },
                        )
                    } else {
                        savedDiscoveries.forEachIndexed { idx, item ->
                            if (idx > 0) SettingsRowDivider()
                            SettingsItemRow(
                                title = item.displayName,
                                subtitle = formatOwnRelayDiscoverySummary(item),
                                icon = KettuIcon.Relay,
                                value = KettuStrings.t("Update"),
                                valueColor = colors.control,
                                showChevron = true,
                                onClick = {
                                    editingOwnRelayDiscovery = item
                                    showOwnRelayDiscoverySheet = true
                                },
                            )
                        }
                        if (savedDiscoveries.size < OwnRelayDiscoveryStore.MAX_SAVED_RELAYS) {
                            SettingsRowDivider()
                            SettingsItemRow(
                                title = KettuStrings.t("Add self-hosted relay"),
                                icon = KettuIcon.Plus,
                                iconTint = colors.control,
                                titleColor = colors.control,
                                onClick = {
                                    editingOwnRelayDiscovery = null
                                    showOwnRelayDiscoverySheet = true
                                },
                            )
                        }
                        SettingsRowDivider()
                        SettingsItemRow(
                            title = if (savedDiscoveries.size > 1) {
                                KettuStrings.t("Remove all saved relays")
                            } else {
                                KettuStrings.t("Remove saved relay")
                            },
                            icon = KettuIcon.Trash,
                            iconTint = colors.dangerStrong,
                            titleColor = colors.dangerStrong,
                            onClick = {
                                app.clearOwnRelayDiscovery()
                                app.showToast(KettuStrings.t("Cleared"))
                            },
                        )
                    }
                }
            }

            // 3. Connected computers route status summary list (tapping navigates to computer detail)
            if (hostPairs.isNotEmpty()) {
                item(key = "conn_hosts_now") {
                    SettingsGroupSection(
                        header = KettuStrings.t("Each computer now"),
                        footer = KettuStrings.t("Owner-hosted relays are configured per computer. Open any computer's page to adjust its relay route preference."),
                    ) {
                        hostPairs.forEachIndexed { idx, (host, hostUi) ->
                            if (idx > 0) SettingsRowDivider()
                            val routeSummary = RelayDisplay.formatConnectionHostRoute(
                                hostUi = hostUi,
                                officialRelayOn = officialOn,
                                signedIn = signedIn,
                                snapshot = snapshot,
                                main = app.regions.main,
                            )
                            val (pillColor, pillBg) = routePillColors(routeSummary.pill.tone)
                            val dimmed = hostUi.linkVisual != HostLinkVisual.Online &&
                                signedIn && !officialOn && hostUi.usesKettuRelay && hostUi.ownRelay == null && hostUi.ownRelays.isEmpty()
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable { onNavigate(AppRoute.Host(host.id)) }
                                    .alpha(if (dimmed) 0.65f else 1f)
                                    .padding(horizontal = 14.dp, vertical = 12.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                            ) {
                                Box(modifier = Modifier.width(24.dp), contentAlignment = Alignment.Center) {
                                    HostSystemIcon(
                                        system = hostUi.platform,
                                        size = 19.dp,
                                        tint = if (hostUi.linkVisual == HostLinkVisual.Online) colors.ink else colors.ink3,
                                    )
                                }
                                Column(
                                    modifier = Modifier.weight(1f),
                                    verticalArrangement = Arrangement.spacedBy(2.dp),
                                ) {
                                    Text(
                                        text = hostUi.name,
                                        style = KettuType.rowTitle,
                                        color = colors.ink,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    Text(
                                        text = routeSummary.detail,
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                                KettuTag(
                                    text = routeSummary.pill.label,
                                    color = pillColor,
                                    background = pillBg,
                                )
                                KettuIconView(icon = KettuIcon.ChevronRight, size = 15.dp, tint = colors.faint)
                            }
                        }
                    }
                }
            }

            // 4. What Kettu relay can / cannot see 端到端加密隐私对照表卡片
            item(key = "conn_privacy_table") {
                val seesItems = if (KettuStrings.isChinese()) {
                    listOf("你的账号", "连接哪台电脑", "连接时间", "流量大小")
                } else {
                    listOf("Your account", "Which computer", "When you connect", "How much data")
                }
                val neverSeesItems = if (KettuStrings.isChinese()) {
                    listOf("会话与提示词", "代码与文件", "登录态与密钥", "任何你发送的内容")
                } else {
                    listOf("Sessions and prompts", "Code and files", "Sign-ins and keys", "Anything you send")
                }
                SettingsGroupSection(
                    header = if (KettuStrings.isChinese()) "端到端加密与中继可见性" else "End-to-end privacy",
                    footer = if (KettuStrings.isChinese()) {
                        "右侧内容在这台设备与每台电脑之间采用 Noise 协议全程端到端加密，中继服务器仅透传密文。"
                    } else {
                        "Those are end-to-end encrypted with Noise between this device and each computer."
                    },
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(vertical = 13.dp),
                    ) {
                        PrivacyComparisonColumn(
                            title = KettuStrings.t("The relay sees"),
                            icon = KettuIcon.Eye,
                            iconTint = colors.ink2,
                            items = seesItems,
                            modifier = Modifier.weight(1f),
                        )
                        Box(
                            modifier = Modifier
                                .width(0.5.dp)
                                .height(126.dp)
                                .background(colors.line),
                        )
                        PrivacyComparisonColumn(
                            title = KettuStrings.t("It never sees"),
                            icon = KettuIcon.EyeOff,
                            iconTint = colors.ok,
                            items = neverSeesItems,
                            modifier = Modifier.weight(1f),
                        )
                    }
                }
            }
    }

    if (showRegionPicker && signedIn && officialOn) {
        val hasOfficialEntitlement = (accountStatus as? AccountStatus.SignedIn)
            ?.account?.hasOfficialRelayEntitlement == true
        OfficialRelayRegionPickerSheet(
            preference = preference,
            regionRows = regionRows,
            hasOfficialEntitlement = hasOfficialEntitlement,
            measuring = measuring,
            onTestSpeeds = ::triggerPingRefresh,
            onSelect = { next ->
                app.setPreferredRelay(next)
            },
            onDismiss = { showRegionPicker = false },
        )
    }

    if (showOwnRelayDiscoverySheet) {
        val editing = editingOwnRelayDiscovery
        OwnRelayDiscoverySetupSheet(
            summary = editing,
            onSave = { link -> app.addOwnRelayDiscovery(link) },
            onClear = {
                if (editing != null) {
                    app.removeOwnRelayDiscovery(editing.id)
                } else {
                    app.clearOwnRelayDiscovery()
                }
                app.showToast(KettuStrings.t("Cleared"))
            },
            onSaved = {
                showOwnRelayDiscoverySheet = false
                editingOwnRelayDiscovery = null
                app.showToast(KettuStrings.t("Self-hosted relay saved"))
            },
            onDismiss = {
                showOwnRelayDiscoverySheet = false
                editingOwnRelayDiscovery = null
            },
        )
    }
}

@Composable
private fun PrivacyComparisonColumn(
    title: String,
    icon: KettuIcon,
    iconTint: Color,
    items: List<String>,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    Column(
        modifier = modifier.padding(horizontal = 14.dp),
        verticalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            modifier = Modifier.padding(bottom = 3.dp),
        ) {
            KettuIconView(icon = icon, size = 15.dp, tint = iconTint)
            Text(
                text = title,
                style = KettuType.buttonSmall.copy(fontWeight = FontWeight.SemiBold),
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        items.forEach { text ->
            Text(
                text = text,
                style = KettuType.facts,
                color = colors.ink2,
            )
        }
    }
}

// ============================================================================
// 子页 3：Notifications（系统权限检查、总开关、按电脑入口、Live Updates、锁屏隐私）
// ============================================================================

@Composable
private fun NotificationsSettingsSubScreen(
    app: AppModel,
    activity: AppCompatActivity,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val ui by app.state.collectAsState()
    val colors = Palette.colors
    val hostPairs = ui.hosts.map { it to it.state.collectAsState().value }

    var systemGranted by remember { mutableStateOf(app.notifications.hasPermission()) }
    var promotedGranted by remember { mutableStateOf(app.notifications.canPostPromotedNotifications()) }
    val supportsPromoted = remember { app.notifications.supportsPromotedLiveUpdates() }
    val oemEnv = remember { app.notifications.oemLiveEnvironment() }
    val lockAppEnabled by app.lock.lockApp.collectAsState()
    val confirmApprovalsEnabled by app.lock.confirmApprovals.collectAsState()
    val requireBiometricForAllow = requiresUnlockToAllowExternally(lockAppEnabled, confirmApprovalsEnabled)
    var masterEnabled by remember { mutableStateOf(app.notifications.enabled) }
    var liveUpdates by remember { mutableStateOf(app.notifications.liveUpdatesEnabled) }
    var keepAliveInBackground by remember { mutableStateOf(app.notifications.keepAliveInBackgroundEnabled) }
    // 锁屏隐私开关：开启表示隐藏敏感会话与命令内容（对应 showLockScreenDetails == false）
    var hideLockScreenContent by remember { mutableStateOf(!app.notifications.showLockScreenDetails) }

    val permissionLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestPermission(),
    ) { granted ->
        systemGranted = granted || app.notifications.hasPermission()
        promotedGranted = app.notifications.canPostPromotedNotifications()
        if (systemGranted) {
            app.notifications.ensureChannels()
            app.syncWidgetsAndLiveNotifications()
        }
    }

    // Re-sync system notification & API 36+ promoted live update permissions when returning from Android settings.
    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) {
                val nextSystem = app.notifications.hasPermission()
                val nextPromoted = app.notifications.canPostPromotedNotifications()
                val changed = nextSystem != systemGranted || nextPromoted != promotedGranted
                systemGranted = nextSystem
                promotedGranted = nextPromoted
                if (changed) {
                    if (nextSystem) app.notifications.ensureChannels()
                    app.syncWidgetsAndLiveNotifications()
                }
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    val controlsActive = systemGranted && masterEnabled

    SettingsLazyPage(
        title = KettuStrings.t("Notifications"),
        onBack = onBack,
    ) {
            // 1. 系统通知未授权时的顶部醒目提示横幅
            if (!systemGranted) {
                item(key = "notif_denied_banner") {
                    KettuCard(
                        modifier = Modifier.fillMaxWidth(),
                        backgroundColor = colors.attTint,
                        borderColor = colors.attRing,
                        cornerRadius = 15.dp,
                        padding = PaddingValues(14.dp),
                    ) {
                        Row(
                            verticalAlignment = Alignment.Top,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(34.dp)
                                    .clip(RoundedCornerShape(10.dp))
                                    .background(colors.fox.copy(alpha = 0.14f)),
                                contentAlignment = Alignment.Center,
                            ) {
                                KettuIconView(icon = KettuIcon.BellOff, size = 18.dp, tint = colors.fox)
                            }
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                SelectionContainer {
                                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                        Text(
                                            text = KettuStrings.t("Notifications are off for Kettu"),
                                            style = KettuType.rowTitle.copy(fontWeight = FontWeight.SemiBold),
                                            color = colors.ink,
                                        )
                                        Text(
                                            text = if (KettuStrings.isChinese()) {
                                                "系统当前未授予通知权限，电脑无法在智能体等待你批准或完成任务时提醒这台设备。"
                                            } else {
                                                "Your computers can't alert this device when an agent needs your approval. Allow notifications in Android settings."
                                            },
                                            style = KettuType.facts,
                                            color = colors.ink2,
                                        )
                                    }
                                }
                                Spacer(Modifier.height(6.dp))
                                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                                        KettuButton(
                                            text = if (KettuStrings.isChinese()) "请求通知权限" else "Allow notifications",
                                            compact = true,
                                            onClick = { permissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS) },
                                        )
                                    }
                                    KettuButton(
                                        text = if (KettuStrings.isChinese()) "前往系统设置" else "Open settings",
                                        icon = KettuIcon.External,
                                        style = KettuButtonStyle.Subtle,
                                        compact = true,
                                        onClick = { openAppNotificationSettings(activity) },
                                    )
                                }
                            }
                        }
                    }
                }
            }

            // 1.5 ColorOS 16+ 流体云权限未开启时的温和引导与三项自检清单
            if (oemEnv.supportsNativeFluidCloud && controlsActive && liveUpdates && !promotedGranted) {
                item(key = "notif_coloros_setup_banner") {
                    ColorOsFluidCloudSetupBanner(
                        onOpenFluidCloudSettings = { OemLiveUpdates.openFluidCloudSettings(activity, oemEnv) },
                        onOpenBatterySettings = { OemLiveUpdates.openBackgroundBatterySettings(activity) },
                    )
                }
                item(key = "notif_coloros_readiness") {
                    ColorOsReadinessChecklistSection(
                        systemGranted = systemGranted,
                        promotedGranted = promotedGranted,
                        keepAliveEnabled = keepAliveInBackground,
                        onOpenNotificationSettings = { openAppNotificationSettings(activity) },
                        onOpenFluidCloudSettings = { OemLiveUpdates.openFluidCloudSettings(activity, oemEnv) },
                        onOpenBatterySettings = { OemLiveUpdates.openBackgroundBatterySettings(activity) },
                    )
                }
            }

            // 2. 总开关与系统通知渠道入口
            item(key = "notif_master") {
                val localFooter = if (ui.localMode) {
                    if (KettuStrings.isChinese()) {
                        "当前处于本地模式，电脑无法通过 Tutti 推送服务发送通知；在「你 › 账号」登录即可开启远程推送。"
                    } else {
                        "In Local mode, your computers can't send push notifications. Sign in under You › Account to receive them."
                    }
                } else {
                    null
                }
                SettingsGroupSection(
                    header = if (KettuStrings.isChinese()) "通知总控" else "General",
                    footer = localFooter,
                ) {
                    SettingsToggleRow(
                        title = if (KettuStrings.isChinese()) "允许 Tutti 通知" else "Allow notifications",
                        subtitle = KettuStrings.t("Requests, finished turns and errors while Kettu is open"),
                        icon = KettuIcon.Bell,
                        checked = masterEnabled && systemGranted,
                        onCheckedChange = { wantOn ->
                            if (wantOn && !systemGranted) {
                                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                                    permissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
                                } else {
                                    openAppNotificationSettings(activity)
                                }
                            }
                            masterEnabled = wantOn
                            app.notifications.enabled = wantOn
                            if (wantOn) {
                                app.notifications.ensureChannels()
                            }
                            app.syncWidgetsAndLiveNotifications()
                        },
                    )
                    SettingsRowDivider()
                    SettingsItemRow(
                        title = if (KettuStrings.isChinese()) "系统通知横幅与铃声" else "Channels, banners and sounds",
                        icon = KettuIcon.Settings,
                        trailing = {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                ConnectionStatusDot(
                                    state = if (systemGranted) HostLinkVisual.Online else HostLinkVisual.Failed,
                                    size = 7.dp,
                                )
                                Text(
                                    text = if (systemGranted) {
                                        if (KettuStrings.isChinese()) "已允许" else "Allowed"
                                    } else {
                                        KettuStrings.t("Off")
                                    },
                                    style = KettuType.facts,
                                    color = if (systemGranted) colors.ink2 else colors.danger,
                                )
                            }
                        },
                        showExternal = true,
                        onClick = { openAppNotificationSettings(activity) },
                    )
                }
            }

            // 3. 按电脑独立通知设置
            if (hostPairs.isNotEmpty()) {
                item(key = "notif_hosts") {
                    SettingsGroupSection(
                        header = KettuStrings.t("From your computers"),
                        footer = if (!systemGranted) {
                            KettuStrings.t("Your choices are kept. They apply once Android lets Kettu notify you.")
                        } else {
                            KettuStrings.t("Each computer sends only the kinds you turn on for it.")
                        },
                    ) {
                        hostPairs.forEachIndexed { idx, (host, hostUi) ->
                            if (idx > 0) SettingsRowDivider()
                            SettingsItemRow(
                                title = hostUi.name,
                                subtitle = if (hostUi.linkVisual == HostLinkVisual.Online) {
                                    if (KettuStrings.isChinese()) "点击管理这台电脑的通知类型" else "Choose which events notify this device"
                                } else {
                                    KettuStrings.t("Offline")
                                },
                                leading = { HostSystemIcon(system = hostUi.platform, size = 20.dp, tint = colors.ink) },
                                trailing = if (hostUi.linkVisual != HostLinkVisual.Online) {
                                    {
                                        ConnectionStatusDot(state = hostUi.linkVisual, size = 7.dp)
                                    }
                                } else {
                                    null
                                },
                                showChevron = true,
                                onClick = { onNavigate(AppRoute.HostNotifications(host.id)) },
                            )
                        }
                    }
                }
            }

            // 4. 流体云 / 实时更新与锁屏隐私开关
            item(key = "notif_device_behavior") {
                val isZh = KettuStrings.isChinese()
                val romBadge = oemEnv.romBadgeLabel()
                val headerBadgeText = when {
                    oemEnv.supportsNativeFluidCloud && romBadge != null -> if (promotedGranted) {
                        if (isZh) "$romBadge · 流体云已就绪" else "$romBadge · Ready"
                    } else {
                        if (isZh) "$romBadge · 待授权" else "$romBadge · Setup needed"
                    }
                    oemEnv.isLegacyOplus && romBadge != null -> romBadge
                    else -> null
                }
                val deviceFooter = if (oemEnv.supportsNativeFluidCloud) {
                    if (isZh) {
                        "提示：若已开启流体云但锁屏未出现底部「锁屏岛」，请在系统「设置 › 通知与控制中心 › 锁屏通知样式」中选择胶囊模式。"
                    } else {
                        "Tip: If Lock Screen capsules do not appear after enabling Fluid Cloud, choose Capsule style under Settings › Notifications › Lock Screen."
                    }
                } else {
                    null
                }
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    if (oemEnv.isLegacyOplus) {
                        ColorOsLegacyCompatibilityCard()
                    }
                    SettingsGroupSection(
                        header = if (isZh) "这台设备上的展示方式" else "On this device",
                        headerTrailing = headerBadgeText?.let { label ->
                            {
                                OemStatusBadge(
                                    text = label,
                                    warning = oemEnv.supportsNativeFluidCloud && !promotedGranted,
                                )
                            }
                        },
                        footer = deviceFooter,
                    ) {
                        SettingsToggleRow(
                            title = if (oemEnv.isLegacyOplus) {
                                if (isZh) "常驻实时提醒" else "Ongoing waiting banner"
                            } else {
                                oemEnv.featureTitle(isZh)
                            },
                            subtitle = when {
                                oemEnv.supportsNativeFluidCloud && isZh ->
                                    "在顶部流体云胶囊与锁屏实况卡片展示活跃会话与待审批请求"
                                oemEnv.supportsNativeFluidCloud ->
                                    "Show active sessions and pending requests in the Fluid Cloud capsule and Lock Screen"
                                oemEnv.isLegacyOplus && isZh ->
                                    "存在待审批请求时在通知栏持续计时提醒"
                                else ->
                                    KettuStrings.t("Show active sessions and pending requests in the status bar and on the Lock Screen")
                            },
                            icon = if (oemEnv.supportsNativeFluidCloud) KettuIcon.Cloud else KettuIcon.Activity,
                            iconTint = if (oemEnv.supportsNativeFluidCloud) colors.control else colors.iconInk,
                            checked = liveUpdates,
                            enabled = controlsActive,
                            onCheckedChange = { on ->
                                liveUpdates = on
                                app.notifications.liveUpdatesEnabled = on
                                app.syncWidgetsAndLiveNotifications()
                            },
                        )
                        if (supportsPromoted) {
                            SettingsRowDivider()
                            SettingsItemRow(
                                title = oemEnv.permissionRowTitle(isZh),
                                subtitle = if (oemEnv.supportsNativeFluidCloud) {
                                    if (isZh) {
                                        "允许 ColorOS 将 Tutti 实时状态提升至顶部胶囊与锁屏岛"
                                    } else {
                                        "Allow ColorOS to promote active Tutti sessions into Fluid Cloud and Lock Screen"
                                    }
                                } else {
                                    KettuStrings.t("Allow Android to show active Kettu sessions in the status bar and on the Lock Screen")
                                },
                                icon = KettuIcon.Settings,
                                trailing = {
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                                    ) {
                                        ConnectionStatusDot(
                                            state = if (promotedGranted) HostLinkVisual.Online else HostLinkVisual.Failed,
                                            size = 7.dp,
                                        )
                                        Text(
                                            text = if (promotedGranted) {
                                                KettuStrings.t("Allowed")
                                            } else {
                                                KettuStrings.t("Off")
                                            },
                                            style = KettuType.facts,
                                            color = if (promotedGranted) colors.ink2 else colors.danger,
                                        )
                                    }
                                },
                                showExternal = true,
                                onClick = { OemLiveUpdates.openFluidCloudSettings(activity, oemEnv) },
                            )
                        }
                        SettingsRowDivider()
                        SettingsToggleRow(
                            title = if (isZh) "后台运行会话时保持连接" else "Keep connection active in background",
                            subtitle = if (oemEnv.supportsNativeFluidCloud) {
                                if (isZh) {
                                    "与流体云合一保活，避免 ColorOS 冻结后台导致状态中断"
                                } else {
                                    "Shares the Fluid Cloud notification to keep host links alive without duplicate banners"
                                }
                            } else if (isZh) {
                                "仅当有运行中会话或待审批请求且应用退入后台时短暂保活，空闲后自动停止"
                            } else {
                                "Briefly keep links alive only while turns run or requests wait in the background, stopping once idle"
                            },
                            icon = KettuIcon.Network,
                            checked = keepAliveInBackground,
                            enabled = true,
                            onCheckedChange = { on ->
                                keepAliveInBackground = on
                                app.notifications.keepAliveInBackgroundEnabled = on
                                app.syncWidgetsAndLiveNotifications()
                            },
                        )
                        SettingsRowDivider()
                        SettingsToggleRow(
                            title = if (isZh) "锁屏隐藏敏感内容" else "Hide sensitive content on Lock Screen",
                            subtitle = if (oemEnv.supportsNativeFluidCloud) {
                                if (isZh) {
                                    "开启后在锁屏与流体云隐藏会话标题、命令详情与快捷允许按钮"
                                } else {
                                    "On: hide session titles, command text, and quick Allow buttons on the Lock Screen and Fluid Cloud"
                                }
                            } else if (isZh) {
                                "开启后在锁屏隐藏会话标题与命令详情，仅显示哪台电脑有新请求"
                            } else {
                                "On: hide session titles and command text on the Lock Screen, showing only that a computer needs you"
                            },
                            icon = KettuIcon.EyeOff,
                            checked = hideLockScreenContent,
                            enabled = controlsActive,
                            onCheckedChange = { hide ->
                                hideLockScreenContent = hide
                                app.notifications.showLockScreenDetails = !hide
                                app.syncWidgetsAndLiveNotifications()
                            },
                        )
                    }
                }
            }

            // 5. 流体云双态实时预览（Android 16+ / ColorOS 16+）或旧版常驻降级预览
            item(key = "notif_lockscreen_preview") {
                if (supportsPromoted) {
                    FluidCloudInteractivePreviewCard(
                        oemEnv = oemEnv,
                        appIcon = ui.appIcon,
                        hideLockScreenContent = hideLockScreenContent,
                        requireBiometricForAllow = requireBiometricForAllow,
                    )
                } else {
                    KettuCard(
                        modifier = Modifier.fillMaxWidth(),
                        backgroundColor = colors.card,
                        cornerRadius = 15.dp,
                        padding = PaddingValues(14.dp),
                    ) {
                        Text(
                            text = if (oemEnv.isLegacyOplus) {
                                if (KettuStrings.isChinese()) {
                                    "当前系统通知栏常驻预览（${oemEnv.romBadgeLabel() ?: "ColorOS"} 降级态）"
                                } else {
                                    "Ongoing notification preview (${oemEnv.romBadgeLabel() ?: "ColorOS"} fallback)"
                                }
                            } else if (KettuStrings.isChinese()) {
                                "锁屏提醒预览"
                            } else {
                                "Lock Screen preview"
                            },
                            style = KettuType.tag,
                            color = colors.ink3,
                        )
                        Spacer(Modifier.height(8.dp))
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(12.dp))
                                .background(colors.subtle)
                                .padding(12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            AppIconPreviewBadge(icon = ui.appIcon, size = 32.dp, cornerRadius = 8.dp)
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    text = if (hideLockScreenContent) {
                                        "MacBook Pro"
                                    } else if (KettuStrings.isChinese()) {
                                        "修复登录回调 · MacBook Pro"
                                    } else {
                                        "Fix OAuth callback · MacBook Pro"
                                    },
                                    style = KettuType.buttonSmall.copy(fontWeight = FontWeight.SemiBold),
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    text = if (hideLockScreenContent) {
                                        KettuStrings.t("Waiting for your answer")
                                    } else if (KettuStrings.isChinese()) {
                                        "Claude Code 请求运行 ./gradlew test"
                                    } else {
                                        "Claude Code wants to run ./gradlew test"
                                    },
                                    style = KettuType.facts,
                                    color = colors.ink2,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    }
                }
            }
    }
}

// ============================================================================
// Sub-screen 4: Appearance (Theme grid + Theme library, Color mode previews,
// 7-step text size slider, reading font preference, navigation & shortcuts)
// ============================================================================

@Composable
private fun AppearanceSettingsSubScreen(
    app: AppModel,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val ui by app.state.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val themeStore = rememberThemeStore()
    val themeState by themeStore.state.collectAsState()

    val targetHost = remember(ui.hosts, ui.hostFilter) { themeStore.targetHost(app) }
    val themesHost = targetHost ?: ui.hosts.firstOrNull()
    var reinstallingBroken by remember { mutableStateOf(false) }

    LaunchedEffect(targetHost?.id) {
        themeStore.refresh(targetHost)
    }

    val pinnedMode = themeState.pinnedMode
    val activeOptionValues = remember(themeState.activeInstalledTheme, themeState.optionValuesByTheme) {
        themeState.activeInstalledTheme?.let { themeState.optionValuesFor(it.id) }.orEmpty()
    }
    val activeLightPreview = remember(themeState.activeInstalledTheme, pinnedMode, activeOptionValues) {
        if (pinnedMode == KettuThemeMode.DARK) ThemePreviewColors.kettu(dark = false)
        else ThemePreviewColors.from(themeState.activeInstalledTheme, dark = false, optionValues = activeOptionValues)
    }
    val activeDarkPreview = remember(themeState.activeInstalledTheme, pinnedMode, activeOptionValues) {
        if (pinnedMode == KettuThemeMode.LIGHT) ThemePreviewColors.kettu(dark = true)
        else ThemePreviewColors.from(themeState.activeInstalledTheme, dark = true, optionValues = activeOptionValues)
    }

    // 7-step text size slider index (defaults to standard Large = index 3 when following system).
    val systemFontScale = LocalConfiguration.current.fontScale
    val effectiveStepIndex = ui.textSizeStep?.index ?: TextSizeStep.Large.index
    val previewStep = TextSizeStep.fromIndex(effectiveStepIndex) ?: TextSizeStep.Large
    val displayedPercent = displayedTextSizePercent(systemFontScale, ui.textSizeStep)

    SettingsLazyPage(
        title = KettuStrings.t("Appearance"),
        onBack = onBack,
    ) {
            // 0. Broken active theme recovery banner (always styled in built-in Kettu trust surface)
            themeState.brokenActiveTheme?.let { broken ->
                item(key = "app_theme_broken") {
                    BrokenThemeRecoveryCard(
                        broken = broken,
                        canReinstall = targetHost != null && broken.marketplace != null,
                        reinstalling = reinstallingBroken,
                        onUseKettu = { themeStore.resetToDefault() },
                        onReinstall = {
                            val host = targetHost ?: return@BrokenThemeRecoveryCard
                            val listingId = broken.marketplace?.listingId ?: return@BrokenThemeRecoveryCard
                            reinstallingBroken = true
                            scope.launch {
                                runCatching {
                                    themeStore.installMarketplace(
                                        listingId = listingId,
                                        host = host,
                                        update = true,
                                        use = true,
                                    )
                                }
                                reinstallingBroken = false
                            }
                        },
                    )
                }
            }

            // 1. Single streamlined Theme row navigating directly to Marketplace > Installed > Themes
            item(key = "app_theme_row") {
                val themeFooter = if (pinnedMode != null) {
                    val modeLabel = if (pinnedMode == KettuThemeMode.DARK) {
                        KettuStrings.t("Dark")
                    } else {
                        KettuStrings.t("Light")
                    }
                    KettuStrings.tf(
                        "%@ is a %@ theme. Browse, switch, or remove themes in Marketplace.",
                        themeState.activeThemeName,
                        modeLabel,
                    )
                } else {
                    KettuStrings.t(
                        "Browse, switch, or install theme packages in Marketplace. Your choice applies only to this device.",
                    )
                }
                SettingsGroupSection(footer = themeFooter) {
                    SettingsItemRow(
                        title = KettuStrings.t("Theme"),
                        icon = KettuIcon.Appearance,
                        trailing = {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                if (themeState.brokenActiveTheme != null) {
                                    KettuTag(
                                        text = KettuStrings.t("Needs attention"),
                                        color = colors.warning,
                                        background = colors.warningTint,
                                    )
                                } else {
                                    ThemeCardSwatch(
                                        light = activeLightPreview,
                                        dark = activeDarkPreview,
                                        pinnedMode = pinnedMode,
                                        size = 24.dp,
                                        cornerRadius = 6.dp,
                                    )
                                }
                                Text(
                                    text = themeState.activeThemeName,
                                    style = KettuType.facts.copy(fontSize = 14.sp),
                                    color = colors.ink2,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        },
                        showChevron = true,
                        onClick = {
                            if (themesHost != null) {
                                onNavigate(
                                    AppRoute.Marketplace(
                                        hostId = themesHost.id,
                                        tab = MarketTabKind.Installed,
                                        initialFilter = "themes",
                                    ),
                                )
                            } else {
                                onNavigate(AppRoute.ThemeLibrary)
                            }
                        },
                    )
                }
            }

            // 2. Color mode cards (with single-mode pinning label & preserved underlying user preference)
            item(key = "app_color_mode") {
                val colorModeFooter = pinnedMode?.let { pinned ->
                    val pinnedLabel = if (pinned == KettuThemeMode.DARK) {
                        KettuStrings.t("Dark")
                    } else {
                        KettuStrings.t("Light")
                    }
                    KettuStrings.tf(
                        "Pinned to %@ by %@. Your %@ choice returns when you switch to a theme with both modes.",
                        pinnedLabel,
                        themeState.activeThemeName,
                        ui.appearance.localizedName(),
                    )
                }
                SettingsGroupSection(
                    header = KettuStrings.t("Color mode"),
                    headerTrailing = pinnedMode?.let { pinned ->
                        {
                            Text(
                                text = ThemePresentation.modeBadge(pinned),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        }
                    },
                    footer = colorModeFooter,
                    contentPadding = PaddingValues(14.dp),
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        AppearanceMode.entries.forEach { mode ->
                            val isPinnedTarget = when (pinnedMode) {
                                KettuThemeMode.LIGHT -> mode == AppearanceMode.Light
                                KettuThemeMode.DARK -> mode == AppearanceMode.Dark
                                null -> true
                            }
                            AppearancePreviewCard(
                                mode = mode,
                                lightColors = activeLightPreview,
                                darkColors = activeDarkPreview,
                                selected = if (pinnedMode != null) isPinnedTarget else ui.appearance == mode,
                                dimmed = pinnedMode != null && !isPinnedTarget,
                                enabled = pinnedMode == null,
                                onClick = { app.setAppearance(mode) },
                                modifier = Modifier.weight(1f),
                            )
                        }
                    }
                }
            }

            // 2. 7 档实时文字大小滑块与实时预览气泡
            item(key = "app_text_size") {
                SettingsGroupSection(
                    header = KettuStrings.t("Text size"),
                    headerTrailing = {
                        if (ui.textSizeStep == null) {
                            Text(
                                text = if (KettuStrings.isChinese()) "跟随系统" else "Follows system",
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        } else {
                            Text(
                                text = if (KettuStrings.isChinese()) "恢复系统默认" else "Use system size",
                                style = KettuType.buttonSmall.copy(fontSize = 13.sp),
                                color = colors.control,
                                modifier = Modifier
                                    .clip(RoundedCornerShape(6.dp))
                                    .clickable {
                                        app.setTextSizeStep(null)
                                    }
                                    .padding(horizontal = 4.dp, vertical = 2.dp),
                            )
                        }
                    },
                    footer = if (KettuStrings.isChinese()) {
                        "拖动滑块即可立即按 7 档缩放回复、列表和菜单字号，也可随时恢复跟随系统默认。"
                    } else {
                        "Follows your system text size until you move the slider. Replies, lists and menus scale together."
                    },
                    contentPadding = PaddingValues(12.dp),
                ) {
                    // 实时预览气泡卡片（直观呈现当前滑块档位字号）
                    TextSizePreviewBubble(step = previewStep)

                    Spacer(Modifier.height(14.dp))

                    // Custom 7-step Kettu slider with raised thumb and tactile segment ticks
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Text(
                            text = "A",
                            fontSize = 13.sp,
                            fontWeight = FontWeight.Medium,
                            color = colors.ink3,
                        )
                        KettuStepSlider(
                            value = effectiveStepIndex,
                            steps = TextSizeStep.entries.size,
                            onValueChange = { idx ->
                                val snapped = TextSizeStep.fromIndex(idx)
                                if (snapped != null && snapped != ui.textSizeStep) {
                                    app.setTextSizeStep(snapped)
                                }
                            },
                            modifier = Modifier.weight(1f),
                        )
                        Text(
                            text = "A",
                            fontSize = 21.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = colors.ink3,
                        )
                    }

                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 4.dp),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = if (ui.textSizeStep == null) KettuStrings.t("System") else previewStep.localizedName(),
                            style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                            color = colors.ink,
                        )
                        Text(
                            text = "${displayedPercent}%",
                            style = KettuType.mono.copy(fontSize = 12.5.sp).tabular,
                            color = colors.ink3,
                        )
                    }
                }
            }

            // 2.5 Reading font / typography preference (compatible with 7-step text size scaling)
            item(key = "app_reading_font") {
                SettingsGroupSection(
                    header = KettuStrings.t("Reading font"),
                    footer = KettuStrings.t("Applies across session replies, prose, and lists on this device."),
                    contentPadding = PaddingValues(12.dp),
                ) {
                    KettuSegmentedControl(
                        options = listOf(
                            ThemeFontPreference.Default to KettuStrings.t("Default"),
                            ThemeFontPreference.Serif to KettuStrings.t("Serif"),
                            ThemeFontPreference.Monospace to KettuStrings.t("Mono"),
                        ),
                        selected = themeState.fontPreference,
                        onSelect = { pref -> themeStore.setFontPreference(pref) },
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }

            // 3. 底部导航栏标签开关（默认纯图标，对齐 iOS）
            item(key = "tab_bar_labels") {
                SettingsGroupSection(
                    header = if (KettuStrings.isChinese()) "导航栏" else "Navigation",
                    footer = if (KettuStrings.isChinese()) {
                        "默认仅显示图标，与 iOS 保持一致；开启后在图标下方显示文字名称。"
                    } else {
                        "Icons only by default to match iOS. Turn on to show text labels below tab icons."
                    },
                ) {
                    SettingsToggleRow(
                        title = if (KettuStrings.isChinese()) "底部导航栏显示文字" else "Show tab bar labels",
                        icon = KettuIcon.Layers,
                        checked = ui.showTabBarLabels,
                        onCheckedChange = { app.setShowTabBarLabels(it) },
                    )
                }
            }

            // 4. 快捷入口：App Icon & Language
            item(key = "app_shortcuts") {
                SettingsGroupSection {
                    SettingsItemRow(
                        title = KettuStrings.t("App icon"),
                        icon = KettuIcon.Apps,
                        trailing = {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(7.dp),
                            ) {
                                AppIconPreviewBadge(icon = ui.appIcon, size = 22.dp, cornerRadius = 6.dp)
                                Text(
                                    text = ui.appIcon.localizedLabel(),
                                    style = KettuType.facts.copy(fontSize = 14.sp),
                                    color = colors.ink2,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f, fill = false),
                                )
                            }
                        },
                        showChevron = true,
                        onClick = { onNavigate(AppRoute.YouPage(YouSubPage.AppIcon)) },
                    )
                    SettingsRowDivider()
                    SettingsItemRow(
                        title = KettuStrings.t("Language"),
                        icon = KettuIcon.Language,
                        value = shownLanguageLabel(ui.language),
                        showChevron = true,
                        onClick = { onNavigate(AppRoute.Language) },
                    )
                }
            }
    }
}

/** Miniature Color Mode preview card reflecting the active theme's light & dark palettes. */
@Composable
private fun AppearancePreviewCard(
    mode: AppearanceMode,
    lightColors: ThemePreviewColors,
    darkColors: ThemePreviewColors,
    selected: Boolean,
    dimmed: Boolean = false,
    enabled: Boolean = true,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val cardShape = RoundedCornerShape(14.dp)

    Column(
        modifier = modifier
            .alpha(if (dimmed) 0.42f else 1f)
            .clip(RoundedCornerShape(16.dp))
            .clickable(enabled = enabled, onClick = onClick)
            .padding(2.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(134.dp)
                .then(
                    if (selected) {
                        Modifier
                            .border(2.dp, colors.control, cardShape)
                            .padding(3.dp)
                    } else {
                        Modifier
                    },
                )
                .clip(RoundedCornerShape(if (selected) 11.dp else 14.dp))
                .border(0.5.dp, colors.lineStrong, RoundedCornerShape(if (selected) 11.dp else 14.dp)),
        ) {
            when (mode) {
                AppearanceMode.System -> {
                    ThemeMiniPhonePreview(preview = lightColors)
                    Box(modifier = Modifier.fillMaxSize().clip(ThemeDiagonalBottomRightShape)) {
                        ThemeMiniPhonePreview(preview = darkColors)
                    }
                }
                AppearanceMode.Light -> ThemeMiniPhonePreview(preview = lightColors)
                AppearanceMode.Dark -> ThemeMiniPhonePreview(preview = darkColors)
            }
        }

        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
            modifier = Modifier.heightIn(min = 20.dp),
        ) {
            if (selected) {
                KettuIconView(icon = KettuIcon.Check, size = 14.dp, tint = colors.control)
            }
            Text(
                text = mode.localizedName(),
                style = KettuType.buttonSmall.copy(
                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                ),
                color = if (selected) colors.ink else colors.ink2,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

/** 实时文字大小预览对话气泡卡片。 */
@Composable
private fun TextSizePreviewBubble(step: TextSizeStep) {
    val colors = Palette.colors
    // 按 16sp 基准并直接以当前字体缩放渲染（KettuTheme 也会随 ui.textSizeStep 同步刷新 LocalDensity）
    val sampleBodySize = 15.5.sp
    val sampleCodeSize = 14.sp

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(colors.subtle)
            .padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(9.dp),
    ) {
        Box(
            modifier = Modifier.fillMaxWidth(),
            contentAlignment = Alignment.CenterEnd,
        ) {
            Text(
                text = buildAnnotatedString {
                    if (KettuStrings.isChinese()) {
                        append("给报告命令加上 ")
                        withStyle(
                            SpanStyle(
                                fontFamily = KettuMonoFont,
                                fontSize = sampleCodeSize,
                                color = colors.codeInline,
                                background = colors.codeInlineBg,
                            ),
                        ) { append(" --json ") }
                        append(" 参数。")
                    } else {
                        append("Add a ")
                        withStyle(
                            SpanStyle(
                                fontFamily = KettuMonoFont,
                                fontSize = sampleCodeSize,
                                color = colors.codeInline,
                                background = colors.codeInlineBg,
                            ),
                        ) { append(" --json ") }
                        append(" flag to the report.")
                    }
                },
                style = KettuType.body.copy(fontSize = sampleBodySize),
                color = colors.ink,
                modifier = Modifier
                    .clip(RoundedCornerShape(16.dp))
                    .background(colors.card)
                    .border(0.5.dp, colors.line, RoundedCornerShape(16.dp))
                    .padding(horizontal = 12.dp, vertical = 7.dp),
            )
        }
        Text(
            text = buildAnnotatedString {
                if (KettuStrings.isChinese()) {
                    append("报告命令现在支持 ")
                    withStyle(
                        SpanStyle(
                            fontFamily = KettuMonoFont,
                            fontSize = sampleCodeSize,
                            color = colors.codeInline,
                            background = colors.codeInlineBg,
                        ),
                    ) { append(" --json ") }
                    append("，输出与表格中一致的数据行。")
                } else {
                    append("The report command now takes ")
                    withStyle(
                        SpanStyle(
                            fontFamily = KettuMonoFont,
                            fontSize = sampleCodeSize,
                            color = colors.codeInline,
                            background = colors.codeInlineBg,
                        ),
                    ) { append(" --json ") }
                    append(". It prints the same rows the table shows.")
                }
            },
            style = KettuType.body.copy(fontSize = sampleBodySize),
            color = colors.prose,
        )
    }
}

// ============================================================================
// Sub-screen 5: AppIcon (Classic, Origami & Curled Fox icon grids)
// ============================================================================

/** Exported metadata descriptor for every selectable launcher icon. */
data class AppIconCatalogEntry(
    val icon: KettuAppIcon,
    val group: Group,
    val aliasClassName: String,
) {
    enum class Group { Classic, Origami, Curled }
}

/** Exported catalog exposing every app icon by its set. */
object KettuAppIconCatalog {
    val classic: List<AppIconCatalogEntry> = KettuAppIcon.classicEntries.map {
        AppIconCatalogEntry(icon = it, group = AppIconCatalogEntry.Group.Classic, aliasClassName = it.aliasName)
    }
    val origami: List<AppIconCatalogEntry> = KettuAppIcon.origamiEntries.map {
        AppIconCatalogEntry(icon = it, group = AppIconCatalogEntry.Group.Origami, aliasClassName = it.aliasName)
    }
    val curled: List<AppIconCatalogEntry> = KettuAppIcon.curledEntries.map {
        AppIconCatalogEntry(icon = it, group = AppIconCatalogEntry.Group.Curled, aliasClassName = it.aliasName)
    }
    val all: List<AppIconCatalogEntry> = classic + origami + curled
}

@Composable
private fun AppIconSettingsSubScreen(
    app: AppModel,
    onBack: () -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val ui by app.state.collectAsState()
    val colors = Palette.colors

    SettingsLazyPage(
        title = KettuStrings.t("App icon"),
        onBack = onBack,
    ) {
            item(key = "icon_grid_classic") {
                SettingsGroupSection(
                    header = if (KettuStrings.isChinese()) "经典" else "Classic",
                    contentPadding = PaddingValues(horizontal = 12.dp, vertical = 18.dp),
                ) {
                    AppIconGrid(
                        icons = KettuAppIcon.classicEntries,
                        selectedIcon = ui.appIcon,
                        onSelect = { app.setAppIcon(it) },
                    )
                }
            }
            item(key = "icon_grid_origami") {
                SettingsGroupSection(
                    header = if (KettuStrings.isChinese()) "折纸" else "Origami",
                    contentPadding = PaddingValues(horizontal = 12.dp, vertical = 18.dp),
                ) {
                    AppIconGrid(
                        icons = KettuAppIcon.origamiEntries,
                        selectedIcon = ui.appIcon,
                        onSelect = { app.setAppIcon(it) },
                    )
                }
            }
            item(key = "icon_grid_curled") {
                SettingsGroupSection(
                    header = if (KettuStrings.isChinese()) "卷尾狐" else "Curled Fox",
                    footer = if (KettuStrings.isChinese()) {
                        "选中后会立即切换主屏幕与应用切换器中的 Tutti 图标。部分启动器可能需要几秒刷新桌面缓存。"
                    } else {
                        "Changes the icon on your Home Screen and App Switcher right away. Some launchers may take a few seconds to refresh."
                    },
                    contentPadding = PaddingValues(horizontal = 12.dp, vertical = 18.dp),
                ) {
                    AppIconGrid(
                        icons = KettuAppIcon.curledEntries,
                        selectedIcon = ui.appIcon,
                        onSelect = { app.setAppIcon(it) },
                        columns = 2,
                    )
                }
            }
    }
}

@Composable
private fun AppIconGrid(
    icons: List<KettuAppIcon>,
    selectedIcon: KettuAppIcon,
    onSelect: (KettuAppIcon) -> Unit,
    columns: Int = 3,
) {
    val rows = icons.chunked(columns)
    Column(verticalArrangement = Arrangement.spacedBy(20.dp)) {
        rows.forEach { rowIcons ->
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                rowIcons.forEach { icon ->
                    val chosen = selectedIcon == icon
                    AppIconGridCell(
                        icon = icon,
                        selected = chosen,
                        onClick = {
                            if (!chosen) onSelect(icon)
                        },
                        modifier = Modifier.weight(1f),
                    )
                }
                repeat(columns - rowIcons.size) {
                    Spacer(modifier = Modifier.weight(1f))
                }
            }
        }
    }
}

@Composable
private fun AppIconGridCell(
    icon: KettuAppIcon,
    selected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val outerShape = RoundedCornerShape(22.dp)

    Column(
        modifier = modifier
            .clip(RoundedCornerShape(16.dp))
            .clickable(onClick = onClick)
            .padding(vertical = 4.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Box(
            modifier = Modifier
                .then(
                    if (selected) {
                        Modifier
                            .border(2.dp, colors.control, outerShape)
                            .padding(4.dp)
                    } else {
                        Modifier.padding(4.dp)
                    },
                ),
            contentAlignment = Alignment.Center,
        ) {
            AppIconPreviewBadge(icon = icon, size = 72.dp, cornerRadius = 17.dp)
        }
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
            modifier = Modifier.height(18.dp),
        ) {
            if (selected) {
                KettuIconView(icon = KettuIcon.Check, size = 14.dp, tint = colors.control)
            }
            Text(
                text = icon.localizedLabel(),
                style = KettuType.facts.copy(
                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                ),
                color = if (selected) colors.ink else colors.ink2,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

// ============================================================================
// 子页 6：Security（生物识别锁、验证后切换、锁定延迟、隐私防截屏、终端 5 分钟锁）
// ============================================================================

@Composable
private fun SecuritySettingsSubScreen(
    app: AppModel,
    activity: AppCompatActivity,
    onBack: () -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val lockApp by app.lock.lockApp.collectAsState()
    val lockDelay by app.lock.lockDelaySeconds.collectAsState()
    val confirmApprovals by app.lock.confirmApprovals.collectAsState()
    val confirmFullAccess by app.lock.confirmFullAccess.collectAsState()
    val colors = Palette.colors

    var biometricReady by remember { mutableStateOf(BiometricHelper.isAvailable(activity)) }
    var secureRecents by remember { mutableStateOf(readSecureScreenEnabled(activity)) }

    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) {
                biometricReady = BiometricHelper.isAvailable(activity)
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    /** 在修改敏感安全开关前强制通过系统生物识别/设备凭据核验。 */
    fun verifyAndRun(title: String, action: () -> Unit) {
        if (!biometricReady) {
            app.showToast(
                KettuStrings.t("Set up biometrics or a screen lock in Android settings first"),
            )
            return
        }
        BiometricHelper.authenticateOutcome(
            activity = activity,
            title = title,
            subtitle = if (KettuStrings.isChinese()) "验证身份以更改安全设置" else "Verify your identity to change security settings",
        ) { outcome ->
            when (outcome) {
                BiometricAuthOutcome.Confirmed -> action()
                BiometricAuthOutcome.Cancelled ->
                    app.showToast(if (KettuStrings.isChinese()) "身份验证未通过" else "Verification cancelled")
                is BiometricAuthOutcome.Unavailable,
                is BiometricAuthOutcome.Failed,
                -> {
                    biometricReady = BiometricHelper.isAvailable(activity)
                    failureForAuthOutcome(outcome)?.let { app.showToast(it.message) }
                }
            }
        }
    }

    val delayChoices = listOf(
        0 to KettuStrings.t("Immediately"),
        60 to KettuStrings.t("1 minute"),
        300 to KettuStrings.t("5 minutes"),
        900 to if (KettuStrings.isChinese()) "15 分钟" else "15 minutes",
    )

    SettingsLazyPage(
        title = if (KettuStrings.isChinese()) "安全与生物锁" else "Security",
        onBack = onBack,
    ) {
            // 生物识别硬件不可用时的提示横幅
            if (!biometricReady) {
                item(key = "sec_no_biometric") {
                    KettuCard(
                        modifier = Modifier.fillMaxWidth(),
                        backgroundColor = colors.warningTint,
                        borderColor = colors.warning.copy(alpha = 0.25f),
                        cornerRadius = 15.dp,
                        padding = PaddingValues(14.dp),
                    ) {
                        Row(
                            verticalAlignment = Alignment.Top,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.Alert, size = 20.dp, tint = colors.warning)
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                SelectionContainer {
                                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                        Text(
                                            text = if (KettuStrings.isChinese()) "尚未设置系统生物识别或锁屏密码" else "No biometric or screen lock set up",
                                            style = KettuType.rowTitle,
                                            color = colors.ink,
                                        )
                                        Text(
                                            text = if (KettuStrings.isChinese()) {
                                                "前往 Android 系统安全设置录入指纹、人脸或锁屏密码后，即可启用 Tutti 应用锁。"
                                            } else {
                                                "Enroll fingerprint, face unlock, or a device PIN in Android settings to enable Tutti app lock."
                                            },
                                            style = KettuType.facts,
                                            color = colors.ink2,
                                        )
                                    }
                                }
                                KettuButton(
                                    text = if (KettuStrings.isChinese()) "打开系统安全设置" else "Open security settings",
                                    icon = KettuIcon.External,
                                    style = KettuButtonStyle.Subtle,
                                    compact = true,
                                    onClick = {
                                        runCatching {
                                            activity.startActivity(Intent(Settings.ACTION_SECURITY_SETTINGS))
                                        }
                                    },
                                )
                            }
                        }
                    }
                }
            }

            // 1. 总 App 生物识别锁开关
            item(key = "sec_app_lock") {
                SettingsGroupSection(
                    header = if (KettuStrings.isChinese()) "应用锁定" else "App lock",
                    footer = if (KettuStrings.isChinese()) {
                        "锁定时，Tutti 会隐藏会话、回复与产物，切换至后台和多任务界面时也会自动覆盖隐私模糊遮罩。电脑上的会话继续运行。"
                    } else {
                        "While locked, Tutti hides your sessions, replies and artifacts, including in the recent apps switcher. Sessions keep running on your computers."
                    },
                ) {
                    SettingsToggleRow(
                        title = if (KettuStrings.isChinese()) "打开 Tutti 时需要生物识别验证" else "Require biometrics to open Tutti",
                        subtitle = if (KettuStrings.isChinese()) {
                            "开启或关闭均需先验证指纹、人脸或设备锁屏密码"
                        } else {
                            "Verifies your identity before enabling or turning off"
                        },
                        icon = KettuIcon.Fingerprint,
                        checked = lockApp,
                        enabled = biometricReady,
                        onCheckedChange = { next ->
                            val promptTitle = if (next) {
                                if (KettuStrings.isChinese()) "启用 Tutti 应用锁" else "Enable Tutti app lock"
                            } else {
                                if (KettuStrings.isChinese()) "关闭 Tutti 应用锁" else "Turn off Tutti app lock"
                            }
                            verifyAndRun(promptTitle) {
                                app.lock.setLockApp(next)
                            }
                        },
                    )
                }
            }

            // 2. 锁定延迟选项（开启应用锁后展示）
            if (lockApp) {
                item(key = "sec_delay") {
                    SettingsGroupSection(
                        header = KettuStrings.t("Lock after"),
                        footer = KettuStrings.t("How long Kettu may be out of sight before it asks again."),
                    ) {
                        delayChoices.forEachIndexed { idx, (sec, label) ->
                            if (idx > 0) SettingsRowDivider(startIndent = 16.dp)
                            val chosen = lockDelay == sec
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable { app.lock.setLockDelaySeconds(sec) }
                                    .padding(horizontal = 16.dp, vertical = 13.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Text(
                                    text = label,
                                    style = KettuType.body,
                                    color = colors.ink,
                                    modifier = Modifier.weight(1f),
                                )
                                if (chosen) {
                                    KettuIconView(icon = KettuIcon.Check, size = 18.dp, tint = colors.control)
                                }
                            }
                        }
                    }
                }
            }

            // 3. 敏感操作二次验证开关
            item(key = "sec_sensitive_actions") {
                SettingsGroupSection(
                    header = if (KettuStrings.isChinese()) "敏感授权确认" else "Sensitive actions",
                    footer = KettuStrings.t(
                        "Allowing asks for biometric verification each time, and notifications offer only Deny: to allow, open Kettu. Denying never asks.",
                    ),
                ) {
                    SettingsToggleRow(
                        title = if (KettuStrings.isChinese()) "允许权限请求前需要验证" else "Require verification to allow a request",
                        icon = KettuIcon.ShieldCheck,
                        checked = confirmApprovals,
                        enabled = biometricReady,
                        onCheckedChange = { next ->
                            verifyAndRun(
                                if (KettuStrings.isChinese()) "确认安全设置变更" else "Confirm security change",
                            ) {
                                app.lock.setConfirmApprovals(next)
                            }
                        },
                    )
                    SettingsRowDivider()
                    SettingsToggleRow(
                        title = if (KettuStrings.isChinese()) "切换至「完全访问」前需要验证" else "Require verification for Full access",
                        icon = KettuIcon.Shield,
                        checked = confirmFullAccess,
                        enabled = biometricReady,
                        onCheckedChange = { next ->
                            verifyAndRun(
                                if (KettuStrings.isChinese()) "确认安全设置变更" else "Confirm security change",
                            ) {
                                app.lock.setConfirmFullAccess(next)
                            }
                        },
                    )
                }
            }

            // 4. 后台隐私遮罩 / FLAG_SECURE 与 终端 5 分钟独立解锁说明
            item(key = "sec_privacy_and_terminal") {
                SettingsGroupSection(
                    header = if (KettuStrings.isChinese()) "隐私遮罩与终端保护" else "Privacy & terminal lock",
                ) {
                    SettingsToggleRow(
                        title = if (KettuStrings.isChinese()) "后台任务视图防截屏保护" else "Hide content in recent apps",
                        subtitle = if (KettuStrings.isChinese()) {
                            "开启应用锁时切后台自动模糊；启用此项还将阻止系统在多任务预览与截屏中记录画面"
                        } else {
                            "App lock blurs when backgrounded; turning this on also blocks system screenshots and recent-apps previews"
                        },
                        icon = KettuIcon.EyeOff,
                        checked = secureRecents,
                        onCheckedChange = { on ->
                            secureRecents = on
                            saveSecureScreen(activity, on)
                        },
                    )
                    SettingsRowDivider()
                    SettingsItemRow(
                        title = if (KettuStrings.isChinese()) "终端 5 分钟独立解锁" else "Terminal 5-minute lock",
                        subtitle = if (KettuStrings.isChinese()) {
                            "离开远程终端页面超过 5 分钟再返回时，无论是否开启应用锁都会要求重新生物识别解锁，防止他人误操作主机 Shell。"
                        } else {
                            "After leaving a remote terminal for more than 5 minutes, Tutti requires biometric verification again before resuming shell input."
                        },
                        icon = KettuIcon.Terminal,
                        trailing = {
                            KettuTag(
                                text = if (KettuStrings.isChinese()) "始终保护" else "Active",
                                color = colors.success,
                                background = colors.successTint,
                            )
                        },
                    )
                }
            }
    }
}

// ============================================================================
// 子页 7：Storage（顶部彩色分段占用比例条 + 三类缓存体积与单项清理）
// ============================================================================

private data class StorageBucket(
    val kind: String,
    val title: String,
    val subtitle: String,
    val color: Color,
    val clearable: Boolean = true,
)

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun StorageSettingsSubScreen(
    app: AppModel,
    onBack: () -> Unit,
) {
    val langVersion = LocalLanguageVersion.current
    val colors = Palette.colors
    val scope = rememberCoroutineScope()

    val buckets = remember(colors.isDark, langVersion) {
        listOf(
            StorageBucket(
                kind = "sessions",
                title = KettuStrings.t("Session cache"),
                subtitle = KettuStrings.t("Lists and recent threads"),
                color = colors.series[0],
            ),
            StorageBucket(
                kind = "media",
                title = KettuStrings.t("Media cache"),
                subtitle = KettuStrings.t("Cached audio and video in threads"),
                color = colors.series[1],
            ),
            StorageBucket(
                kind = "artifacts",
                title = if (KettuStrings.isChinese()) "产物缓存" else "Artifacts cache",
                subtitle = if (KettuStrings.isChinese()) "已缓存的页面、文档与列表" else "Cached pages, documents and lists",
                color = colors.series[2],
            ),
            StorageBucket(
                kind = "favicons",
                title = if (KettuStrings.isChinese()) "图片与图标缓存" else "Images & icons",
                subtitle = if (KettuStrings.isChinese()) "会话中的图片缩略图与网站图标" else "Inline images and link favicons",
                color = colors.series[3],
            ),
            StorageBucket(
                kind = "downloads",
                title = KettuStrings.t("Downloaded files & previews"),
                subtitle = KettuStrings.t("Remote files, media previews, and Bot space"),
                color = colors.series[4],
            ),
            StorageBucket(
                kind = "temp",
                title = KettuStrings.t("Other temporary files"),
                subtitle = KettuStrings.t("Exports, shares, reports, and archives"),
                color = colors.series[5],
            ),
            StorageBucket(
                kind = "updates",
                title = KettuStrings.t("App updates"),
                subtitle = KettuStrings.t("Downloaded installers kept until installed"),
                color = colors.success,
                clearable = false,
            ),
        )
    }

    val sizes = remember { mutableStateMapOf<String, Long>() }
    var hasFileEditorDrafts by remember { mutableStateOf(false) }
    var measured by remember { mutableStateOf(false) }
    var clearingKind by remember { mutableStateOf<String?>(null) }

    suspend fun refreshSizes() {
        val result = app.measureStorageBuckets()
        val draftBytes = withContext(Dispatchers.IO) { app.fileEditorDrafts.totalBytes() }
        sizes.putAll(result)
        hasFileEditorDrafts = draftBytes > 0L
        measured = true
    }

    LaunchedEffect(Unit) { refreshSizes() }

    val totalBytes = buckets.sumOf { sizes[it.kind] ?: 0L }
    val clearableBytes = buckets.filter { it.clearable }.sumOf { sizes[it.kind] ?: 0L }

    SettingsLazyPage(
        title = KettuStrings.t("Storage"),
        onBack = onBack,
    ) {
            // 1. 顶部彩色分段占用比例条卡片
            item(key = "storage_bar") {
                SettingsGroupSection(contentPadding = PaddingValues(14.dp)) {
                    Row(
                        verticalAlignment = Alignment.Bottom,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Text(
                            text = if (measured) formatByteSize(totalBytes) else "…",
                            style = KettuType.pageTitle.copy(fontSize = 24.sp),
                            color = colors.ink,
                        )
                        Text(
                            text = if (KettuStrings.isChinese()) "保存在这台设备上" else "kept on this device",
                            style = KettuType.facts.copy(fontSize = 14.sp),
                            color = colors.ink3,
                            modifier = Modifier.padding(bottom = 3.dp),
                        )
                    }

                    Spacer(Modifier.height(12.dp))

                    // 彩色分段比例条
                    val nonZeroBuckets = buckets.filter { (sizes[it.kind] ?: 0L) > 0L }
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(10.dp)
                            .clip(RoundedCornerShape(5.dp))
                            .background(colors.ringTrack),
                        horizontalArrangement = Arrangement.spacedBy(2.dp),
                    ) {
                        nonZeroBuckets.forEach { bucket ->
                            val bytes = sizes[bucket.kind] ?: 0L
                            val weight = (bytes.toFloat() / totalBytes.coerceAtLeast(1L).toFloat()).coerceAtLeast(0.04f)
                            Box(
                                modifier = Modifier
                                    .weight(weight)
                                    .fillMaxHeight()
                                    .background(bucket.color),
                            )
                        }
                    }

                    Spacer(Modifier.height(12.dp))

                    // 彩色图例（窄屏自动换行）
                    FlowRow(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(14.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        buckets.forEach { bucket ->
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(5.dp),
                            ) {
                                Box(
                                    modifier = Modifier
                                        .size(8.dp)
                                        .clip(RoundedCornerShape(2.5.dp))
                                        .background(bucket.color),
                                )
                                Text(
                                    text = bucket.title,
                                    style = KettuType.tag.copy(fontSize = 12.sp),
                                    color = colors.ink3,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    }
                }
            }

            // 2. 分项体积与单项清理按钮
            item(key = "storage_items") {
                SettingsGroupSection(
                    header = if (KettuStrings.isChinese()) "缓存明细" else "Cached data",
                    footer = if (KettuStrings.isChinese()) {
                        "清理本机缓存只会删除这台设备上的临时副本，绝不会影响电脑上的真实会话、文件和设置。"
                    } else {
                        "Clearing removes only this device's local copy. Everything on your computers stays untouched."
                    },
                ) {
                    buckets.forEachIndexed { idx, bucket ->
                        if (idx > 0) SettingsRowDivider()
                        val bytes = sizes[bucket.kind] ?: 0L
                        val isClearing = clearingKind == bucket.kind
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Box(
                                modifier = Modifier.width(20.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                Box(
                                    modifier = Modifier
                                        .size(9.dp)
                                        .clip(RoundedCornerShape(2.5.dp))
                                        .background(bucket.color),
                                )
                            }
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    text = bucket.title,
                                    style = KettuType.rowTitle,
                                    color = colors.ink,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    text = bucket.subtitle,
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            Text(
                                text = if (measured) formatByteSize(bytes) else "…",
                                style = KettuType.mono.copy(fontSize = 13.5.sp),
                                color = colors.ink2,
                            )
                            if (bucket.clearable) {
                                KettuButton(
                                    text = if (isClearing) "…" else KettuStrings.t("Clear"),
                                    style = KettuButtonStyle.Subtle,
                                    compact = true,
                                    enabled = measured && clearingKind == null && bytes > 0L,
                                    onClick = {
                                        clearingKind = bucket.kind
                                        scope.launch {
                                            app.clearCache(bucket.kind)
                                            refreshSizes()
                                            clearingKind = null
                                        }
                                    },
                                )
                            } else {
                                KettuTag(
                                    text = KettuStrings.t("Kept (storage)"),
                                    color = colors.ink3,
                                    background = colors.subtle,
                                )
                            }
                        }
                    }
                }
            }

            // 3. 全部清理快捷按钮
            if (measured && (clearableBytes > 0L || hasFileEditorDrafts)) {
                item(key = "storage_clear_all") {
                    KettuButton(
                        text = if (KettuStrings.isChinese()) "清理全部本机缓存" else "Clear all cached data",
                        icon = KettuIcon.Trash,
                        style = KettuButtonStyle.Subtle,
                        enabled = clearingKind == null,
                        onClick = {
                            clearingKind = "all"
                            scope.launch {
                                app.clearCache("all")
                                refreshSizes()
                                clearingKind = null
                            }
                        },
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
    }
}


@Composable
private fun WorkspaceRouteSettings(app: AppModel) {
    val nodes by app.regions.workspaceNodes.collectAsState()
    val global by app.regions.workspaceChoice.collectAsState()
    val overrides by app.regions.workspaceOverrides.collectAsState()
    val samples by app.regions.workspaceLatencies.collectAsState()
    val state by app.state.collectAsState()
    val hosts=state.hosts.mapNotNull { h -> h.knownHost.relay?.id?.let { it to h } }
    var selected by remember { mutableStateOf<String?>(null) }
    val host=selected
    val current=if(host==null)global else overrides[host].orEmpty()
    if (nodes.isEmpty() && global.isEmpty() && overrides.isEmpty()) return
    var open by remember { mutableStateOf(false) }
    val zh = KettuStrings.isChinese()
    val title = if (zh) "连接线路" else "Connection route"
    val colors = Palette.colors
    val routes = listOf(app.regions.main to if (zh) "主中继" else "Main relay") +
        nodes.map { it.url to it.name }
    fun name(key:String)=routes.find{it.first==key}?.second ?: if(zh)"暂不可用" else "Unavailable"
    fun label(value:String,local:Boolean):String=when {
        value.isEmpty() && local -> if(zh)"跟随全局" else "Use default"
        value.isEmpty() || value=="auto" -> if(zh)"自动择优" else "Automatic"
        value.startsWith("order:")->value.removePrefix("order:").split(',').joinToString(" → "){name(it)}
        value.startsWith("fixed:")->(if(zh)"固定 · " else "Only · ")+name(value.removePrefix("fixed:"))
        else -> (if(zh)"优先 · " else "Prefer · ")+name(value)
    }
    SettingsGroupSection(header = KettuStrings.t("Connection")) {
        SettingsItemRow(title = title, icon = KettuIcon.Relay, showChevron = true,
            value = label(global,false),onClick = {selected=null;open=true})
        for ((id,h) in hosts) {
            val ui by h.state.collectAsState()
            val active=(ui.reach as? sh.kettu.kit.remote.HostReach.Relay)?.origin
            val rtt = h.remote?.routeRtt?.collectAsState()?.value
            val policy=app.regions.workspaceSelection(id)
            val first=policy.removePrefix("order:").substringBefore(',')
            val backup=active!=null && first.isNotEmpty() && !first.startsWith("fixed:") && active!=first
            SettingsItemRow(title=h.knownHost.name, icon=KettuIcon.Relay,showChevron=true,
                value=if(active==null)label(overrides[id].orEmpty(),true) else name(active) + (rtt?.let { " · $it ms" } ?: "") + (if(backup) if(zh)" · 备用" else " · Backup" else ""),
                onClick={selected=id;open=true})
        }
    }
    if (open) {
        var order by remember(current,host,nodes) { mutableStateOf(
            (if(current.startsWith("order:"))current.removePrefix("order:").split(',').filter { url -> routes.any {it.first==url} } else emptyList()) + routes.map{it.first}.filterNot {current.startsWith("order:") && it in current.removePrefix("order:").split(',')}
        ) }
        fun choose(value:String){ app.selectWorkspaceRoute(value,host);open=false }
        AlertDialog(onDismissRequest={open=false},containerColor=colors.card,
            title={Text(host?.let{ id->hosts.find{it.first==id}?.second?.knownHost?.name }?:title,style=KettuType.navTitle,color=colors.ink)},
            text={ Column(Modifier.verticalScroll(rememberScrollState())){
                Text(if(zh)"自动模式综合延迟、负载和稳定性。固定线路不可用时不会改走其他中继。" else "Automatic considers latency, load and stability. Only disables relay fallback.",style=KettuType.body,color=colors.ink2)
                val modes=if(host==null)listOf("") else listOf("","auto")
                for(key in modes) TextButton(onClick={choose(key)}){ Text((if(current==key)"✓ " else "")+label(key,host!=null)) }
                for((index,url) in order.withIndex()){
                    val offline = nodes.any { it.url == url && !it.online }
                    val timing = samples[url]?.let { " · $it ms" }.orEmpty()
                    val status = if (offline) (if (zh) " · 离线" else " · Offline") else timing
                    Text("${index + 1} · " + name(url) + status, color = colors.ink)
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        TextButton(
                            enabled = index > 0,
                            onClick = { order = order.toMutableList().apply { add(index - 1, removeAt(index)) } },
                        ) { Text(if (zh) "上移" else "Move up") }
                        TextButton(onClick = { choose(url) }) {
                            Text((if (current == url) "✓ " else "") + if (zh) "优先" else "Prefer")
                        }
                        TextButton(onClick = { choose("fixed:$url") }) {
                            Text((if (current == "fixed:$url") "✓ " else "") + if (zh) "固定" else "Only")
                        }
                    }
                }
                TextButton(onClick={choose("order:"+order.joinToString(","))}){ Text(if(zh)"按以上顺序连接" else "Use this priority order") }
                Text(if(zh)"此处为手机到节点的延迟" else "Times shown are from this phone to each relay.",style=KettuType.body,color=colors.ink2)
                val logs = hosts.find { it.first == host }?.second?.remote?.routeLog?.collectAsState()?.value.orEmpty()
                if (logs.isNotEmpty()) {
                    Text(if (zh) "最近连接" else "Recent connections", style = KettuType.body, color = colors.ink)
                    for ((time, origin) in logs.take(4)) {
                        val at = java.text.DateFormat.getTimeInstance().format(java.util.Date(time))
                        Text("$at · " + name(origin), style = KettuType.body, color = colors.ink2)
                    }
                }
            }},
            confirmButton={TextButton(onClick={open=false}){Text(KettuStrings.t("Cancel"))}})
    }
}
