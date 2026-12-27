package cn.sparkon.tutti.ui.main

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.indication
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import kotlinx.coroutines.delay
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.RelayDisplay
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AttentionDot
import cn.sparkon.tutti.ui.common.ConnectionStatusDot
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuGlassStyle
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.sheetProtectedBody
import cn.sparkon.tutti.ui.common.collectSliceAsState
import cn.sparkon.tutti.ui.common.kettuGlass
import cn.sparkon.tutti.ui.common.kettuPressScale
import cn.sparkon.tutti.ui.common.kettuShadow
import cn.sparkon.tutti.ui.common.rememberKettuHaptics
import cn.sparkon.tutti.ui.home.hostHomeDerivedCache
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.sessionTitle
import sh.kettu.kit.remote.ClosingReason
import sh.kettu.kit.remote.HostReach
import sh.kettu.kit.remote.Relay
import sh.kettu.kit.remote.RelayRegionService
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap

/**
 * Formats how this device reaches the computer for [ComputerPickerSheet] and quick menu:
 * `"Local network"`, `"Official relay · Tokyo"`, `"Your relay"`, `"Reconnecting · 2 min"`,
 * `"Offline since yesterday, 22:14"`, or `"Update Kettu to connect"`.
 */
fun HostUiState.pickerConnection(
    regionSnapshot: RelayRegionService.Snapshot = RelayRegionService.Snapshot(),
    main: String = Relay.MAIN,
    nowMs: Long = System.currentTimeMillis(),
): String {
    if (needsKettuUpdate) return KettuStrings.t("Update Kettu to connect")
    if (linkVisual != HostLinkVisual.Online && isActivelyRestartingForUpdate(nowMs)) {
        return KettuStrings.t("Restarting to install update…")
    }
    return when (effectiveLinkVisual(nowMs)) {
        HostLinkVisual.Online -> when (val r = reach) {
            is HostReach.Direct -> KettuStrings.t("Local network")
            is HostReach.Relay -> {
                if (RelayDisplay.isOwnRelayRoute(r, this, regionSnapshot, main)) {
                    KettuStrings.t("Your relay")
                } else {
                    val region = RelayDisplay.resolveOfficialRegionNameOrNull(
                        origin = r.origin,
                        snapshot = regionSnapshot,
                        main = main,
                        regionHint = r.region,
                        regionNames = r.regionNames,
                    )
                    if (region != null) {
                        KettuStrings.tf("Official relay · %@", region)
                    } else {
                        KettuStrings.t("Official relay")
                    }
                }
            }
            else -> KettuStrings.t("Online")
        }
        HostLinkVisual.Connecting -> KettuStrings.t("Connecting…")
        HostLinkVisual.Reconnecting -> {
            val since = disconnectedAtMs
            val elapsedSec = if (since != null) (nowMs - since) / 1000L else 0L
            if (elapsedSec >= 60L) {
                val mins = (elapsedSec / 60L).toInt()
                "${KettuStrings.t("Reconnecting")} · ${KettuStrings.tf("%d min", mins)}"
            } else {
                KettuStrings.t("Reconnecting…")
            }
        }
        HostLinkVisual.Failed -> closingReasonNotice(closingReason) ?: KettuStrings.t("Can’t connect")
        HostLinkVisual.Offline -> {
            val since = lastOnlineMs ?: disconnectedAtMs
            if (since != null && since > 0L) {
                KettuStrings.tf("Offline since %@", formatOfflineSeen(since, nowMs))
            } else {
                KettuStrings.t("Offline")
            }
        }
    }
}

private fun closingReasonNotice(reason: ClosingReason?): String? = when (reason) {
    ClosingReason.REMOVED -> KettuStrings.t("Removed from this computer")
    ClosingReason.REJECTED -> KettuStrings.t("Access refused")
    ClosingReason.UPDATE_CLIENT -> KettuStrings.t("Update Kettu on this device")
    ClosingReason.UPDATE_HOST -> KettuStrings.t("Update Kettu to connect")
    ClosingReason.OTHER_ACCOUNT -> KettuStrings.t("Signed in to another account")
    ClosingReason.REMOTE_OFF -> KettuStrings.t("Remote access is off")
    ClosingReason.STOPPING -> KettuStrings.t("Kettu is restarting")
    ClosingReason.UNAVAILABLE -> KettuStrings.t("Computer is unavailable")
    ClosingReason.INVALID -> KettuStrings.t("Can’t connect")
    null -> null
}

private class OfflineSeenFormatters(locale: Locale) {
    val time: DateTimeFormatter = DateTimeFormatter.ofPattern("HH:mm", locale)
    val sameYear: DateTimeFormatter = DateTimeFormatter.ofPattern("MMM d, HH:mm", locale)
    val otherYear: DateTimeFormatter = DateTimeFormatter.ofPattern("yyyy/MM/dd HH:mm", locale)
}

private val offlineSeenFormatterCache = ConcurrentHashMap<Locale, OfflineSeenFormatters>()

internal fun formatOfflineSeen(
    epochMs: Long,
    nowMs: Long = System.currentTimeMillis(),
    zoneId: ZoneId = ZoneId.systemDefault(),
    locale: Locale = Locale.getDefault(),
): String {
    val dt = Instant.ofEpochMilli(epochMs).atZone(zoneId)
    val nowDate = Instant.ofEpochMilli(nowMs).atZone(zoneId).toLocalDate()
    val date: LocalDate = dt.toLocalDate()
    val formatters = offlineSeenFormatterCache.computeIfAbsent(locale) { OfflineSeenFormatters(it) }
    val timeText = formatters.time.format(dt)
    return when {
        date == nowDate -> timeText
        date == nowDate.minusDays(1) -> "${KettuStrings.t("yesterday")}, $timeText"
        else -> {
            val fmt = if (date.year == nowDate.year) formatters.sameYear else formatters.otherYear
            fmt.format(dt)
        }
    }
}

/** Subtitle builders for the computer picker sheet and quick menu. */
object ComputerLines {
    /** `"2 of 3 online · 1 needs you"`. */
    fun all(hostStates: List<HostUiState>, needs: Int): String {
        val online = hostStates.count { it.effectiveLinkVisual() == HostLinkVisual.Online }
        val parts = mutableListOf(KettuStrings.tf("%d of %d online", online, hostStates.size))
        if (needs > 0) parts.add(KettuStrings.tf("%d needs you", needs))
        return parts.joinToString(" · ")
    }

    /** `"Official relay · Tokyo · 2 running · 1 needs you"`. */
    fun host(
        hostState: HostUiState,
        running: Int,
        needs: Int,
        regionSnapshot: RelayRegionService.Snapshot = RelayRegionService.Snapshot(),
        main: String = Relay.MAIN,
        nowMs: Long = System.currentTimeMillis(),
    ): String {
        val parts = mutableListOf(hostState.pickerConnection(regionSnapshot, main, nowMs))
        if (running > 0) parts.add(KettuStrings.tf("%d running", running))
        if (needs > 0) parts.add(KettuStrings.tf("%d needs you", needs))
        return parts.joinToString(" · ")
    }
}

/** Computer state indicator: still amber dot while awaiting a Kettu update, else connection mark. */
@Composable
fun ComputerDot(
    hostState: HostUiState,
    size: Dp = 7.dp,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    if (hostState.needsKettuUpdate) {
        Box(
            modifier = modifier
                .size(size)
                .clip(CircleShape)
                .background(colors.limitWarn),
        )
    } else {
        ConnectionStatusDot(state = hostState.effectiveLinkVisual(), size = size, modifier = modifier)
    }
}

/**
 * Compact capsule beside the Account avatar showing either `"All"` or the picked computer's OS
 * mark, name, and state dot:
 * - **Tap** opens [ComputerPickerSheet] (native M3 [ModalBottomSheet])
 * - **Long-press** opens a native [DropdownMenu] (`ComputerMenuItems`) for quick inline switching.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun ComputerScopeCapsule(
    app: AppModel,
    onNavigate: (AppRoute) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val haptic = LocalHapticFeedback.current
    // 胶囊本体仅订阅 hostFilter 与 hosts 引用，不订阅全主机状态与中继快照，
    // 彻底避免未打开弹窗时每次流式刷新都在顶栏重算全主机树和计数。
    val scopeSlice by app.state.collectSliceAsState { it.hostFilter to it.hosts }
    val hosts = scopeSlice.second
    val pickedHost = remember(hosts, scopeSlice.first) {
        scopeSlice.first?.let { id -> hosts.firstOrNull { it.id == id } }
    }
    val pickedId = pickedHost?.id

    var sheetOpen by remember { mutableStateOf(false) }
    var quickMenuOpen by remember { mutableStateOf(false) }
    var quickMenuEverOpened by remember { mutableStateOf(false) }

    Box(modifier = modifier) {
        Box(
            modifier = Modifier
                .kettuPressScale(pressedScale = 0.95f)
                .kettuGlass(
                    shape = CircleShape,
                    style = KettuGlassStyle.Surface,
                    shadowElevation = 4.dp,
                )
                .combinedClickable(
                    onClick = { sheetOpen = true },
                    onLongClick = {
                        haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                        quickMenuEverOpened = true
                        quickMenuOpen = true
                    },
                ),
        ) {
            Row(
                modifier = Modifier
                    .height(38.dp)
                    .padding(start = 11.dp, end = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                if (pickedHost == null) {
                    KettuIconView(icon = KettuIcon.Layers, size = 16.dp, tint = colors.ink)
                    Text(
                        text = KettuStrings.t("All"),
                        style = KettuType.buttonSmall.copy(fontSize = 14.5.sp),
                        color = colors.ink,
                        maxLines = 1,
                    )
                } else {
                    PickedComputerCapsuleContent(host = pickedHost)
                }
                KettuIconView(icon = KettuIcon.ChevronDown, size = 13.dp, tint = colors.ink3)
            }
        }

        // 长按快捷菜单采用懒挂载：用户未长按前不创建 DropdownMenu 及全主机计数订阅
        if (quickMenuEverOpened || quickMenuOpen) {
            ComputerQuickMenuHost(
                app = app,
                hosts = hosts,
                pickedId = pickedId,
                expanded = quickMenuOpen,
                onDismiss = { quickMenuOpen = false },
                onNavigate = onNavigate,
            )
        }
    }

    if (sheetOpen) {
        ComputerPickerSheetHost(
            app = app,
            hosts = hosts,
            pickedId = pickedId,
            onDismiss = { sheetOpen = false },
            onNavigate = { route ->
                sheetOpen = false
                onNavigate(route)
            },
        )
    }
}

/** 仅在选中单台电脑时订阅该单台主机的状态，用于渲染胶囊内 OS 图标、主机名与状态点。 */
@Composable
private fun PickedComputerCapsuleContent(host: HostModel) {
    val colors = Palette.colors
    val pickedState by host.state.collectAsState()
    HostSystemIcon(system = pickedState.platform, size = 15.dp, tint = colors.ink)
    Text(
        text = pickedState.name,
        style = KettuType.buttonSmall.copy(fontSize = 14.5.sp),
        color = colors.ink,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
        modifier = Modifier.widthIn(max = 132.dp),
    )
    ComputerDot(hostState = pickedState, size = 7.dp)
}

/** 懒挂载的长按快捷切机菜单宿主：仅在菜单真正打开过才订阅全主机状态、中继快照与计数。 */
@Composable
private fun ComputerQuickMenuHost(
    app: AppModel,
    hosts: List<HostModel>,
    pickedId: String?,
    expanded: Boolean,
    onDismiss: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val colors = Palette.colors
    // 仅在菜单展开时订阅中继与主机状态流，关闭后自动退订并复用上次快照以保证淡出动画平滑
    var cachedRegionSnapshot by remember(app) { mutableStateOf(RelayRegionService.Snapshot()) }
    var cachedHostStates by remember(app) { mutableStateOf<Map<String, HostUiState>>(emptyMap()) }
    val regionSnapshot = if (expanded) {
        app.regionSnapshot.collectAsState().value.also { cachedRegionSnapshot = it }
    } else {
        cachedRegionSnapshot
    }
    val hostStates = if (expanded) {
        hosts.associate { it.id to it.state.collectAsState().value }.also { cachedHostStates = it }
    } else {
        cachedHostStates
    }
    val countsByHost = remember(hosts, hostStates) {
        hosts.associate { h ->
            val st = hostStates[h.id]
            val counts = if (st != null) computeHostHomeCounts(h, st) else HostHomeCounts(0, 0)
            h.id to counts
        }
    }

    DropdownMenu(
        expanded = expanded,
        onDismissRequest = onDismiss,
    ) {
        if (hosts.isNotEmpty()) {
            val allStates = hosts.mapNotNull { hostStates[it.id] }
            val totalNeeds = countsByHost.values.sumOf { it.needs }
            DropdownMenuItem(
                text = {
                    Column(verticalArrangement = Arrangement.spacedBy(1.dp)) {
                        Text(
                            text = KettuStrings.t("All"),
                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                            color = colors.ink,
                        )
                        Text(
                            text = ComputerLines.all(allStates, needs = totalNeeds),
                            style = KettuType.facts,
                            color = colors.ink3,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                },
                leadingIcon = { KettuIconView(icon = KettuIcon.Layers, size = 16.dp, tint = colors.ink) },
                trailingIcon = if (pickedId == null) {
                    { KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control) }
                } else null,
                onClick = {
                    onDismiss()
                    app.pickComputer(null)
                },
            )
            hosts.forEach { host ->
                val st = hostStates[host.id] ?: return@forEach
                val c = countsByHost[host.id] ?: HostHomeCounts(0, 0)
                DropdownMenuItem(
                    text = {
                        Column(verticalArrangement = Arrangement.spacedBy(1.dp)) {
                            Text(
                                text = st.name,
                                style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                color = colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Text(
                                text = ComputerLines.host(
                                    hostState = st,
                                    running = c.running,
                                    needs = c.needs,
                                    regionSnapshot = regionSnapshot,
                                    main = app.regions.main,
                                ),
                                style = KettuType.facts,
                                color = if (st.needsKettuUpdate) colors.warning else colors.ink3,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    },
                    leadingIcon = { HostSystemIcon(system = st.platform, size = 16.dp, tint = colors.ink) },
                    trailingIcon = if (pickedId == host.id) {
                        { KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control) }
                    } else null,
                    onClick = {
                        onDismiss()
                        app.pickComputer(host.id)
                    },
                )
            }
            HorizontalDivider(thickness = 0.5.dp, color = colors.line)
        }
        DropdownMenuItem(
            text = { Text(KettuStrings.t("Add a computer…"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
            leadingIcon = { KettuIconView(icon = KettuIcon.Plus, size = 16.dp, tint = colors.ink) },
            onClick = {
                onDismiss()
                onNavigate(AppRoute.AddComputer)
            },
        )
        DropdownMenuItem(
            text = { Text(KettuStrings.t("Manage computers…"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
            leadingIcon = { KettuIconView(icon = KettuIcon.Computer, size = 16.dp, tint = colors.ink) },
            onClick = {
                onDismiss()
                onNavigate(AppRoute.Hosts)
            },
        )
    }
}

/** 电脑选择底部弹窗宿主：仅在弹窗打开时挂载并订阅全主机状态与中继快照。 */
@Composable
private fun ComputerPickerSheetHost(
    app: AppModel,
    hosts: List<HostModel>,
    pickedId: String?,
    onDismiss: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val regionSnapshot by app.regionSnapshot.collectAsState()
    val hostStates = hosts.associate { it.id to it.state.collectAsState().value }
    val countsByHost = remember(hosts, hostStates) {
        hosts.associate { h ->
            val st = hostStates[h.id]
            val counts = if (st != null) computeHostHomeCounts(h, st) else HostHomeCounts(0, 0)
            h.id to counts
        }
    }
    ComputerPickerSheet(
        app = app,
        hosts = hosts,
        hostStates = hostStates,
        countsByHost = countsByHost,
        pickedId = pickedId,
        regionSnapshot = regionSnapshot,
        onDismiss = onDismiss,
        onNavigate = onNavigate,
    )
}

internal data class HostHomeCounts(
    val running: Int,
    val needs: Int,
)

internal fun computeHostHomeCounts(host: HostModel, st: HostUiState): HostHomeCounts {
    val cached = hostHomeDerivedCache(host, st)
    return HostHomeCounts(running = cached.runningCount, needs = cached.needsCount)
}

/**
 * Returns whether the bottom action card inside [ComputerPickerSheet] shows an inline blue
 * `"Add a computer"` row: shown when 0 or 1 computer is paired (matching iOS & hi-fi), and
 * omitted once 2+ computers are paired (where the top-right `+` button stays the quick entry).
 */
internal fun shouldShowInlineAddComputerAction(hostCount: Int): Boolean = hostCount < 2

/** 电脑选择弹窗统一分组卡片圆角、图标槽宽与缩进分割线起点（14 + 22 + 11 = 47dp）。 */
private val PickerCardRadius = 16.dp
private val PickerRowHorizontalPadding = 14.dp
private val PickerLeadingSlotWidth = 22.dp
private val PickerLeadingGap = 11.dp
private val PickerDividerStartIndent = PickerRowHorizontalPadding + PickerLeadingSlotWidth + PickerLeadingGap

/**
 * 原生紧凑双组电脑选择弹窗（方案 A）：
 * 使用 `colors.desk` 底色托起零外边距纯白/深炭分组卡，保留标准顶部拖拽条与左右对称顶栏（关闭 · 电脑 · 添加），
 * 将「全部」与各台电脑合并在同一张范围卡内以缩进发丝线分隔，底部单行承载「管理电脑」，并支持重连分钟实时刷新。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ComputerPickerSheet(
    app: AppModel,
    hosts: List<HostModel>,
    hostStates: Map<String, HostUiState>,
    countsByHost: Map<String, HostHomeCounts>,
    pickedId: String?,
    regionSnapshot: RelayRegionService.Snapshot,
    onDismiss: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val colors = Palette.colors
    val kettuHaptics = rememberKettuHaptics()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scrollState = rememberScrollState()

    // Direct hold-and-drag reorder state for paired computers (All & Manage computers stay fixed).
    var orderedHosts by remember { mutableStateOf(hosts) }
    var draggedHostId by remember { mutableStateOf<String?>(null) }
    var dragStartIndex by remember { mutableIntStateOf(-1) }
    var dragCurrentIndex by remember { mutableIntStateOf(-1) }
    var dragOffsetY by remember { mutableFloatStateOf(0f) }
    val rowHeights = remember { mutableStateMapOf<String, Int>() }
    val latestOrderedHosts by rememberUpdatedState(orderedHosts)
    val latestHosts by rememberUpdatedState(hosts)

    LaunchedEffect(hosts, draggedHostId) {
        if (draggedHostId == null) {
            orderedHosts = hosts
        }
    }

    // Refresh elapsed reconnect minutes every 30s while any computer is reconnecting.
    val anyReconnecting = hosts.any { hostStates[it.id]?.effectiveLinkVisual() == HostLinkVisual.Reconnecting }
    var nowMs by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(anyReconnecting) {
        while (anyReconnecting) {
            delay(30_000L)
            nowMs = System.currentTimeMillis()
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = colors.desk,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding(),
        ) {
            // 左右对称居中顶栏：视觉 30dp 圆钮与下方 16dp 卡片边线竖直对齐，同时保留 40dp 触控热区。
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(40.dp)
                    .padding(horizontal = 11.dp),
            ) {
                PickerHeaderCircleButton(
                    icon = KettuIcon.Close,
                    iconSize = 14.dp,
                    tint = colors.ink2,
                    contentDescription = KettuStrings.t("Close"),
                    onClick = onDismiss,
                    modifier = Modifier.align(Alignment.CenterStart),
                )
                Text(
                    text = KettuStrings.t("Computers"),
                    style = KettuType.navTitle.copy(fontSize = 16.sp, lineHeight = 22.sp),
                    color = colors.ink,
                    textAlign = TextAlign.Center,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier
                        .align(Alignment.Center)
                        .padding(horizontal = 48.dp),
                )
                PickerHeaderCircleButton(
                    icon = KettuIcon.Plus,
                    iconSize = 15.dp,
                    tint = colors.ink,
                    contentDescription = KettuStrings.t("Add a computer"),
                    onClick = { onNavigate(AppRoute.AddComputer) },
                    modifier = Modifier.align(Alignment.CenterEnd),
                )
            }

            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f, fill = false)
                    .sheetProtectedBody()
                    .verticalScroll(scrollState, enabled = draggedHostId == null)
                    .padding(start = 16.dp, end = 16.dp, top = 6.dp, bottom = 12.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                if (hosts.isNotEmpty()) {
                    val allStates = hosts.mapNotNull { hostStates[it.id] }
                    val totalNeeds = countsByHost.values.sumOf { it.needs }
                    val onlineCount = allStates.count { it.effectiveLinkVisual(nowMs) == HostLinkVisual.Online }

                    // 范围选择合并卡：「全部」与所有电脑项收在同一分组卡内，1 台电脑也不再切碎。
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        KettuCard(
                            modifier = Modifier.fillMaxWidth(),
                            cornerRadius = PickerCardRadius,
                            borderColor = colors.lineSubtle,
                            padding = PaddingValues(0.dp),
                        ) {
                            PickerChoiceRow(
                                selected = pickedId == null,
                                needs = totalNeeds,
                                onClick = {
                                    onDismiss()
                                    app.pickComputer(null)
                                },
                                leadingIcon = {
                                    KettuIconView(icon = KettuIcon.Layers, size = 18.dp, tint = colors.ink)
                                },
                            ) {
                                Text(
                                    text = KettuStrings.t("All"),
                                    style = KettuType.rowTitle.copy(fontSize = 15.sp, lineHeight = 20.sp),
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    text = KettuStrings.tf("%d of %d online", onlineCount, allStates.size),
                                    style = KettuType.facts.copy(fontSize = 12.5.sp, lineHeight = 17.sp),
                                    color = colors.ink3,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }

                            val canReorderHosts = orderedHosts.size > 1
                            orderedHosts.forEachIndexed { index, host ->
                                val st = hostStates[host.id] ?: return@forEachIndexed
                                val c = countsByHost[host.id] ?: HostHomeCounts(0, 0)
                                val visual = st.effectiveLinkVisual(nowMs)
                                val isDragging = draggedHostId == host.id
                                val liftScale by animateFloatAsState(
                                    targetValue = if (isDragging) 1.02f else 1f,
                                    animationSpec = spring(dampingRatio = 0.82f, stiffness = 520f),
                                    label = "computerDragScale",
                                )
                                val subtitle = ComputerLines.host(
                                    hostState = st,
                                    running = c.running,
                                    needs = 0,
                                    regionSnapshot = regionSnapshot,
                                    main = app.regions.main,
                                    nowMs = nowMs,
                                )
                                if (!isDragging) {
                                    HorizontalDivider(
                                        thickness = 0.5.dp,
                                        color = colors.lineSubtle,
                                        modifier = Modifier.padding(start = PickerDividerStartIndent),
                                    )
                                }
                                val dragShape = RoundedCornerShape(12.dp)
                                val a11yActions = remember(canReorderHosts, index, orderedHosts.size) {
                                    if (!canReorderHosts) emptyList() else buildList {
                                        if (index > 0) {
                                            add(
                                                CustomAccessibilityAction(KettuStrings.t("Move up")) {
                                                    app.moveHost(index, index - 1)
                                                    true
                                                },
                                            )
                                        }
                                        if (index < orderedHosts.lastIndex) {
                                            add(
                                                CustomAccessibilityAction(KettuStrings.t("Move down")) {
                                                    app.moveHost(index, index + 1)
                                                    true
                                                },
                                            )
                                        }
                                    }
                                }
                                Box(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .zIndex(if (isDragging) 10f else 0f)
                                        .onGloballyPositioned { coords ->
                                            if (coords.size.height > 0) {
                                                rowHeights[host.id] = coords.size.height
                                            }
                                        }
                                        .graphicsLayer {
                                            translationY = if (isDragging) dragOffsetY else 0f
                                            scaleX = liftScale
                                            scaleY = liftScale
                                        }
                                        .then(
                                            if (isDragging) {
                                                Modifier
                                                    .kettuShadow(
                                                        elevation = 8.dp,
                                                        shape = dragShape,
                                                        ambientAlphaLight = 0.08f,
                                                        spotAlphaLight = 0.20f,
                                                        ambientAlphaDark = 0.30f,
                                                        spotAlphaDark = 0.45f,
                                                    )
                                                    .clip(dragShape)
                                                    .background(colors.card, dragShape)
                                                    .border(0.5.dp, colors.lineStrong, dragShape)
                                            } else {
                                                Modifier
                                            },
                                        )
                                        .then(
                                            if (a11yActions.isNotEmpty()) {
                                                Modifier.semantics { customActions = a11yActions }
                                            } else {
                                                Modifier
                                            },
                                        )
                                        .then(
                                            if (canReorderHosts) {
                                                Modifier.pointerInput(host.id, canReorderHosts) {
                                                    detectDragGesturesAfterLongPress(
                                                        onDragStart = {
                                                            val currentList = latestOrderedHosts
                                                            val idx = currentList.indexOfFirst { it.id == host.id }
                                                            if (idx >= 0) {
                                                                draggedHostId = host.id
                                                                dragStartIndex = idx
                                                                dragCurrentIndex = idx
                                                                dragOffsetY = 0f
                                                                kettuHaptics.threshold()
                                                            }
                                                        },
                                                        onDrag = { change, dragAmount ->
                                                            if (draggedHostId != host.id) return@detectDragGesturesAfterLongPress
                                                            change.consume()
                                                            dragOffsetY += dragAmount.y
                                                            var list = latestOrderedHosts
                                                            var cur = dragCurrentIndex
                                                            while (cur > 0) {
                                                                val aboveId = list[cur - 1].id
                                                                val aboveH = (rowHeights[aboveId] ?: 140).coerceAtLeast(80)
                                                                if (dragOffsetY < -(aboveH * 0.5f)) {
                                                                    val mutable = list.toMutableList()
                                                                    val item = mutable.removeAt(cur)
                                                                    mutable.add(cur - 1, item)
                                                                    orderedHosts = mutable
                                                                    list = mutable
                                                                    cur -= 1
                                                                    dragCurrentIndex = cur
                                                                    dragOffsetY += aboveH
                                                                    kettuHaptics.segmentTick()
                                                                } else {
                                                                    break
                                                                }
                                                            }
                                                            while (cur < list.lastIndex) {
                                                                val belowId = list[cur + 1].id
                                                                val belowH = (rowHeights[belowId] ?: 140).coerceAtLeast(80)
                                                                if (dragOffsetY > (belowH * 0.5f)) {
                                                                    val mutable = list.toMutableList()
                                                                    val item = mutable.removeAt(cur)
                                                                    mutable.add(cur + 1, item)
                                                                    orderedHosts = mutable
                                                                    list = mutable
                                                                    cur += 1
                                                                    dragCurrentIndex = cur
                                                                    dragOffsetY -= belowH
                                                                    kettuHaptics.segmentTick()
                                                                } else {
                                                                    break
                                                                }
                                                            }
                                                        },
                                                        onDragEnd = {
                                                            val from = dragStartIndex
                                                            val to = dragCurrentIndex
                                                            draggedHostId = null
                                                            dragStartIndex = -1
                                                            dragCurrentIndex = -1
                                                            dragOffsetY = 0f
                                                            if (from >= 0 && to >= 0 && from != to) {
                                                                app.moveHost(from, to)
                                                                kettuHaptics.confirm()
                                                            }
                                                        },
                                                        onDragCancel = {
                                                            draggedHostId = null
                                                            dragStartIndex = -1
                                                            dragCurrentIndex = -1
                                                            dragOffsetY = 0f
                                                            orderedHosts = latestHosts
                                                        },
                                                    )
                                                }
                                            } else {
                                                Modifier
                                            },
                                        ),
                                ) {
                                    PickerChoiceRow(
                                        selected = pickedId == host.id,
                                        needs = c.needs,
                                        modifier = Modifier.alpha(if (visual == HostLinkVisual.Offline && !isDragging) 0.52f else 1f),
                                        onClick = {
                                            if (draggedHostId == null) {
                                                onDismiss()
                                                app.pickComputer(host.id)
                                            }
                                        },
                                        leadingIcon = {
                                            HostSystemIcon(system = st.platform, size = 18.dp, tint = colors.ink)
                                        },
                                    ) {
                                        Text(
                                            text = st.name,
                                            style = KettuType.rowTitle.copy(fontSize = 15.sp, lineHeight = 20.sp),
                                            color = colors.ink,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        Row(
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(5.5.dp),
                                        ) {
                                            ComputerDot(hostState = st, size = 6.5.dp)
                                            Text(
                                                text = subtitle,
                                                style = KettuType.facts.copy(fontSize = 12.5.sp, lineHeight = 17.sp),
                                                color = if (st.needsKettuUpdate) colors.warning else colors.ink3,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                            )
                                        }
                                    }
                                }
                            }
                        }

                        Text(
                            text = if (hosts.size > 1) {
                                KettuStrings.t("Sessions, Artifacts, Routines and Usage show the computer you pick.")
                            } else {
                                KettuStrings.t("Add another computer to see its sessions here too.")
                            },
                            style = KettuType.facts.copy(fontSize = 12.sp, lineHeight = 17.sp),
                            color = colors.ink3,
                            modifier = Modifier.padding(horizontal = 6.dp),
                        )
                    }
                }

                // Quick-jump recent sessions across paired computers for 1-tap switching.
                val recentSessions = remember(orderedHosts, hostStates) {
                    collectRecentSwitchSessions(
                        hosts = orderedHosts,
                        hostStates = hostStates,
                        excludeSession = null,
                        limit = 4,
                    )
                }
                if (recentSessions.isNotEmpty()) {
                    RecentSessionsQuickCard(
                        items = recentSessions,
                        showHostName = orderedHosts.size > 1,
                        onSelect = { item ->
                            onDismiss()
                            onNavigate(AppRoute.Session(item.ref))
                        },
                    )
                }

                // 底部紧凑操作卡：有电脑时只留单行“管理电脑”（添加由顶栏 + 承担）；零电脑空态补充蓝色“添加电脑”。
                KettuCard(
                    modifier = Modifier.fillMaxWidth(),
                    cornerRadius = PickerCardRadius,
                    borderColor = colors.lineSubtle,
                    padding = PaddingValues(0.dp),
                ) {
                    if (shouldShowInlineAddComputerAction(hosts.size)) {
                        PickerActionRow(
                            icon = KettuIcon.Plus,
                            iconTint = colors.primaryInk,
                            title = KettuStrings.t("Add a computer"),
                            titleColor = colors.primaryInk,
                            showChevron = false,
                            onClick = { onNavigate(AppRoute.AddComputer) },
                        )
                        HorizontalDivider(
                            thickness = 0.5.dp,
                            color = colors.lineSubtle,
                            modifier = Modifier.padding(start = PickerDividerStartIndent),
                        )
                    }
                    PickerActionRow(
                        icon = KettuIcon.Computer,
                        iconTint = colors.iconInk,
                        title = KettuStrings.t("Manage computers"),
                        titleColor = colors.ink,
                        showChevron = true,
                        onClick = { onNavigate(AppRoute.Hosts) },
                    )
                }
            }
        }
    }
}

/** 电脑选择弹窗顶栏轻圆按钮：视觉 30dp、热区 40dp，并带微幅按压回弹与无障碍语义。 */
@Composable
private fun PickerHeaderCircleButton(
    icon: KettuIcon,
    iconSize: Dp,
    tint: Color,
    contentDescription: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val interactionSource = remember { MutableInteractionSource() }
    val indication = LocalIndication.current
    val fillColor = if (colors.isDark) colors.subtle else Color.Black.copy(alpha = 0.055f)

    Box(
        modifier = modifier
            .size(40.dp)
            .semantics {
                this.contentDescription = contentDescription
                this.role = Role.Button
            }
            .clickable(
                interactionSource = interactionSource,
                indication = null,
                onClick = onClick,
            ),
        contentAlignment = Alignment.Center,
    ) {
        Box(
            modifier = Modifier
                .size(30.dp)
                .kettuPressScale(pressedScale = 0.92f, interactionSource = interactionSource)
                .clip(CircleShape)
                .background(fillColor, CircleShape)
                .then(
                    if (colors.isDark) Modifier.border(0.5.dp, colors.lineSubtle, CircleShape) else Modifier,
                )
                .indication(interactionSource = interactionSource, indication = indication),
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(icon = icon, size = iconSize, tint = tint)
        }
    }
}

/** 电脑选择弹窗内的紧凑选项行（52dp 最小高、22dp 等宽图标槽、完整贴边按压态）。 */
@Composable
private fun PickerChoiceRow(
    selected: Boolean,
    needs: Int,
    onClick: () -> Unit,
    leadingIcon: @Composable () -> Unit,
    modifier: Modifier = Modifier,
    textContent: @Composable () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = modifier
            .fillMaxWidth()
            .heightIn(min = 52.dp)
            .semantics { this.selected = selected }
            .clickable(onClick = onClick)
            .padding(horizontal = PickerRowHorizontalPadding, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(PickerLeadingGap),
    ) {
        Box(
            modifier = Modifier.width(PickerLeadingSlotWidth),
            contentAlignment = Alignment.Center,
        ) {
            leadingIcon()
        }
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(1.5.dp),
        ) {
            textContent()
        }
        if (needs > 0) {
            Text(
                text = KettuStrings.tf("%d needs you", needs),
                style = KettuType.facts.copy(fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.Medium),
                color = colors.att,
                maxLines = 1,
            )
        }
        Box(
            modifier = Modifier.size(18.dp),
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(
                icon = KettuIcon.Check,
                size = 16.dp,
                tint = colors.control,
                modifier = Modifier.alpha(if (selected) 1f else 0f),
            )
        }
    }
}

/** 电脑选择弹窗底部紧凑操作行（44dp 最小高、与上方选项行严格共用 22dp 图标槽与左右边距）。 */
@Composable
private fun PickerActionRow(
    icon: KettuIcon,
    iconTint: Color,
    title: String,
    titleColor: Color,
    showChevron: Boolean,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 44.dp)
            .clickable(onClick = onClick)
            .padding(horizontal = PickerRowHorizontalPadding, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(PickerLeadingGap),
    ) {
        Box(
            modifier = Modifier.width(PickerLeadingSlotWidth),
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(icon = icon, size = 17.dp, tint = iconTint)
        }
        Text(
            text = title,
            style = KettuType.rowTitle.copy(fontSize = 14.5.sp, lineHeight = 20.sp),
            color = titleColor,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        if (showChevron) {
            KettuIconView(icon = KettuIcon.ChevronRight, size = 14.dp, tint = colors.faint)
        }
    }
}

/** Lightweight item for the 1-tap recent session switcher across paired computers. */
internal data class QuickSwitchSessionItem(
    val ref: SessionRef,
    val title: String,
    val agentId: String,
    val hostName: String,
    val projectName: String?,
    val isWaiting: Boolean,
    val isRunning: Boolean,
    val sortTime: Double,
)

/** Collects the most recently active non-archived sessions across [hosts] (prioritizing waiting/running). */
internal fun collectRecentSwitchSessions(
    hosts: List<HostModel>,
    hostStates: Map<String, HostUiState>,
    excludeSession: SessionRef?,
    limit: Int = 6,
): List<QuickSwitchSessionItem> {
    val out = ArrayList<QuickSwitchSessionItem>()
    for (host in hosts) {
        val st = hostStates[host.id] ?: continue
        for (s in st.visibleSessions) {
            val ref = SessionRef(host.id, s.id)
            if (ref == excludeSession) continue
            val resolvedTitle = sessionTitle(s, null)?.takeIf { it.isNotBlank() } ?: KettuStrings.t("New session")
            val proj = if (s.scratch) null else st.projectName(s.projectPath).takeIf { it.isNotBlank() }
            out += QuickSwitchSessionItem(
                ref = ref,
                title = resolvedTitle,
                agentId = s.agentId,
                hostName = st.name,
                projectName = proj,
                isWaiting = s.permissionCount > 0,
                isRunning = s.status.isRunning,
                sortTime = maxOf(s.updatedAt, s.createdAt),
            )
        }
    }
    return out
        .sortedWith(
            compareByDescending<QuickSwitchSessionItem> { it.isWaiting }
                .thenByDescending { it.isRunning }
                .thenByDescending { it.sortTime },
        )
        .take(limit)
}

@Composable
private fun RecentSessionsQuickCard(
    items: List<QuickSwitchSessionItem>,
    showHostName: Boolean,
    onSelect: (QuickSwitchSessionItem) -> Unit,
) {
    val colors = Palette.colors
    val headerText = if (KettuStrings.isChinese()) "最近会话" else "Recent sessions"
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(
            text = headerText,
            style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
            color = colors.ink3,
            modifier = Modifier.padding(horizontal = 6.dp),
        )
        KettuCard(
            modifier = Modifier.fillMaxWidth(),
            cornerRadius = PickerCardRadius,
            borderColor = colors.lineSubtle,
            padding = PaddingValues(0.dp),
        ) {
            items.forEachIndexed { idx, item ->
                if (idx > 0) {
                    HorizontalDivider(
                        thickness = 0.5.dp,
                        color = colors.lineSubtle,
                        modifier = Modifier.padding(start = PickerDividerStartIndent),
                    )
                }
                val statusText = when {
                    item.isWaiting -> KettuStrings.t("Waiting")
                    item.isRunning -> KettuStrings.t("Running")
                    else -> null
                }
                val subtitle = listOfNotNull(
                    statusText,
                    if (showHostName) item.hostName else null,
                    item.projectName,
                ).joinToString(" · ")
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 48.dp)
                        .clickable { onSelect(item) }
                        .padding(horizontal = PickerRowHorizontalPadding, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(PickerLeadingGap),
                ) {
                    Box(
                        modifier = Modifier.width(PickerLeadingSlotWidth),
                        contentAlignment = Alignment.Center,
                    ) {
                        AgentMark(agentId = item.agentId, size = 18.dp)
                    }
                    Column(
                        modifier = Modifier.weight(1f),
                        verticalArrangement = Arrangement.spacedBy(1.dp),
                    ) {
                        Text(
                            text = item.title,
                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp, lineHeight = 19.sp),
                            color = colors.ink,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        if (subtitle.isNotEmpty()) {
                            Text(
                                text = subtitle,
                                style = KettuType.facts.copy(fontSize = 12.sp, lineHeight = 16.sp),
                                color = if (item.isWaiting) colors.att else colors.ink3,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                    if (item.isWaiting) {
                        AttentionDot(size = 7.dp)
                    } else if (item.isRunning) {
                        Box(
                            modifier = Modifier
                                .size(7.dp)
                                .clip(CircleShape)
                                .background(colors.control),
                        )
                    }
                    KettuIconView(icon = KettuIcon.ChevronRight, size = 14.dp, tint = colors.faint)
                }
            }
        }
    }
}

/**
 * Compact quick-switcher sheet launched from inside an active session (long-press title or title menu),
 * allowing 1-tap switching across recent sessions and paired computers.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun QuickSessionAndDeviceSwitcherSheet(
    app: AppModel,
    currentSessionRef: SessionRef?,
    onSelectSession: (SessionRef) -> Unit,
    onDismiss: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val colors = Palette.colors
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scopeSlice by app.state.collectSliceAsState { it.hostFilter to it.hosts }
    val pickedId = scopeSlice.first
    val hosts = scopeSlice.second
    val regionSnapshot by app.regionSnapshot.collectAsState()
    val hostStates = hosts.associate { it.id to it.state.collectAsState().value }
    val recentSessions = remember(hosts, hostStates, currentSessionRef) {
        collectRecentSwitchSessions(
            hosts = hosts,
            hostStates = hostStates,
            excludeSession = currentSessionRef,
            limit = 6,
        )
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = colors.desk,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .verticalScroll(rememberScrollState())
                .padding(bottom = 14.dp),
        ) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(40.dp)
                    .padding(horizontal = 11.dp),
            ) {
                PickerHeaderCircleButton(
                    icon = KettuIcon.Close,
                    iconSize = 14.dp,
                    tint = colors.ink2,
                    contentDescription = KettuStrings.t("Close"),
                    onClick = onDismiss,
                    modifier = Modifier.align(Alignment.CenterStart),
                )
                Text(
                    text = if (KettuStrings.isChinese()) "快速切换" else "Quick switch",
                    style = KettuType.navTitle.copy(fontSize = 16.sp, lineHeight = 22.sp),
                    color = colors.ink,
                    textAlign = TextAlign.Center,
                    maxLines = 1,
                    modifier = Modifier.align(Alignment.Center),
                )
            }

            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 16.dp, end = 16.dp, top = 6.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                if (recentSessions.isNotEmpty()) {
                    RecentSessionsQuickCard(
                        items = recentSessions,
                        showHostName = hosts.size > 1,
                        onSelect = { item ->
                            onDismiss()
                            onSelectSession(item.ref)
                        },
                    )
                }

                if (hosts.isNotEmpty()) {
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(
                            text = KettuStrings.t("Computers"),
                            style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                            color = colors.ink3,
                            modifier = Modifier.padding(horizontal = 6.dp),
                        )
                        KettuCard(
                            modifier = Modifier.fillMaxWidth(),
                            cornerRadius = PickerCardRadius,
                            borderColor = colors.lineSubtle,
                            padding = PaddingValues(0.dp),
                        ) {
                            hosts.forEachIndexed { idx, host ->
                                val st = hostStates[host.id] ?: return@forEachIndexed
                                if (idx > 0) {
                                    HorizontalDivider(
                                        thickness = 0.5.dp,
                                        color = colors.lineSubtle,
                                        modifier = Modifier.padding(start = PickerDividerStartIndent),
                                    )
                                }
                                val counts = computeHostHomeCounts(host, st)
                                PickerChoiceRow(
                                    selected = pickedId == host.id,
                                    needs = counts.needs,
                                    onClick = {
                                        onDismiss()
                                        app.pickComputer(host.id)
                                        onNavigate(AppRoute.Host(host.id))
                                    },
                                    leadingIcon = {
                                        HostSystemIcon(system = st.platform, size = 18.dp, tint = colors.ink)
                                    },
                                ) {
                                    Text(
                                        text = st.name,
                                        style = KettuType.rowTitle.copy(fontSize = 15.sp, lineHeight = 20.sp),
                                        color = colors.ink,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                                    ) {
                                        ComputerDot(hostState = st, size = 6.5.dp)
                                        Text(
                                            text = ComputerLines.host(
                                                hostState = st,
                                                running = counts.running,
                                                needs = 0,
                                                regionSnapshot = regionSnapshot,
                                                main = app.regions.main,
                                            ),
                                            style = KettuType.facts.copy(fontSize = 12.5.sp, lineHeight = 17.sp),
                                            color = if (st.needsKettuUpdate) colors.warning else colors.ink3,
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
        }
    }
}
