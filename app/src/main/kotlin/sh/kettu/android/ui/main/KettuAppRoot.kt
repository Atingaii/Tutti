package cn.sparkon.tutti.ui.main
import cn.sparkon.tutti.ui.common.ProvideThreadRefs
import cn.sparkon.tutti.ui.common.rememberTopSafeInsetDp
import cn.sparkon.tutti.ui.common.topSafeInsetPadding

import androidx.activity.BackEventCompat
import androidx.activity.compose.BackHandler
import androidx.activity.compose.PredictiveBackHandler
import androidx.appcompat.app.AppCompatActivity
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.indication
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.SaveableStateHolder
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.SnapshotStateMap
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.decodeFromString
import kotlinx.serialization.encodeToString
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppPhase
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.AppSection
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.NewSessionTarget
import cn.sparkon.tutti.app.SessionPanelKind
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.app.YouSubPage
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuProtectedSurface
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.ThemeBackgroundLayer
import sh.kettu.kit.model.KettuThemeBackgroundRegion
import cn.sparkon.tutti.ui.board.BoardPanelScreen
import cn.sparkon.tutti.ui.board.ModelRequestsPanelScreen
import cn.sparkon.tutti.ui.board.SubSessionsPanelScreen
import cn.sparkon.tutti.ui.bots.BotPanelScreen
import cn.sparkon.tutti.ui.changes.ChangesPanelScreen
import cn.sparkon.tutti.ui.common.AccountAvatar
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.ApkInstallDialogHost
import cn.sparkon.tutti.ui.common.AppUpdateDialogHost
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuGlassIconButton
import cn.sparkon.tutti.ui.common.KettuGlassStyle
import cn.sparkon.tutti.ui.common.KettuToastBar
import cn.sparkon.tutti.ui.common.resolveToastTimeoutMillis
import cn.sparkon.tutti.ui.common.LocalDustCoordinator
import cn.sparkon.tutti.ui.common.LocalKettuHazeState
import cn.sparkon.tutti.ui.common.LocalTopBarOverlayPadding
import cn.sparkon.tutti.ui.common.LocalTopBarScrollReporter
import cn.sparkon.tutti.ui.common.LocalUsageTopBarRefreshState
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.PHONE_TOP_BAR_HEIGHT_DP
import cn.sparkon.tutti.ui.common.RowDustHostOverlay
import cn.sparkon.tutti.ui.common.TopBarRefreshActionState
import cn.sparkon.tutti.ui.common.bottomSafeInsetPadding
import cn.sparkon.tutti.ui.common.collectSliceAsState
import cn.sparkon.tutti.ui.common.kettuGlass
import cn.sparkon.tutti.ui.common.kettuHazeSource
import cn.sparkon.tutti.ui.common.kettuPressScale
import cn.sparkon.tutti.ui.common.kettuShadow
import cn.sparkon.tutti.ui.common.rememberDustCoordinator
import cn.sparkon.tutti.ui.common.rememberKettuHazeState
import cn.sparkon.tutti.ui.common.rememberKettuHaptics
import cn.sparkon.tutti.ui.files.FilesPanelScreen
import cn.sparkon.tutti.ui.home.HomeScreen
import cn.sparkon.tutti.ui.hosts.PairingRequestSheetHost
import cn.sparkon.tutti.ui.live.BrowserLiveScreen
import cn.sparkon.tutti.ui.live.ComputerLiveScreen
import cn.sparkon.tutti.ui.live.SurfaceInitialFocus
import cn.sparkon.tutti.ui.live.SurfacesPanelScreen
import cn.sparkon.tutti.ui.newsession.NewSessionScreen
import cn.sparkon.tutti.ui.overview.OverviewDetailScreen
import cn.sparkon.tutti.ui.overview.OverviewScreen
import cn.sparkon.tutti.ui.overview.computeOverviewBlockingBadgeState
import cn.sparkon.tutti.ui.overview.countOverviewBlockingEntries
import cn.sparkon.tutti.ui.overview.resolveScopedHosts
import cn.sparkon.tutti.ui.overview.scopeWaitingEntries
import cn.sparkon.tutti.ui.plugins.PluginPanelScreen
import cn.sparkon.tutti.ui.requests.FloatingRequestBar
import cn.sparkon.tutti.ui.requests.RequestSheetHost
import cn.sparkon.tutti.ui.requests.RequestStoreObserver
import cn.sparkon.tutti.ui.requests.rememberGlobalWaitingEntries
import cn.sparkon.tutti.ui.search.SearchScreen
import cn.sparkon.tutti.ui.session.LocalSessionActionBridge
import cn.sparkon.tutti.ui.session.SessionActionBridge
import cn.sparkon.tutti.ui.session.SessionScreen
import cn.sparkon.tutti.ui.session.WorktreeRemovalSheetHost
import cn.sparkon.tutti.ui.settings.YouScreen
import cn.sparkon.tutti.ui.settings.YouSubPageScreen
import cn.sparkon.tutti.ui.swarm.SwarmPanelScreen
import cn.sparkon.tutti.ui.welcome.WelcomeScreen
import cn.sparkon.tutti.ui.workbench.SessionWorkbenchArtifactsPane
import cn.sparkon.tutti.ui.workbench.SessionWorkbenchContent
import cn.sparkon.tutti.ui.workbench.SessionWorkbenchSheet
import cn.sparkon.tutti.ui.workbench.WorkbenchPanel
import cn.sparkon.tutti.ui.workbench.WorkbenchSessionAction
import cn.sparkon.tutti.ui.workbench.toSessionPanelKind
import sh.kettu.kit.account.AccountProfile
import sh.kettu.kit.core.KettuJson

private fun emptyBackStacks(): SnapshotStateMap<AppSection, List<AppRoute>> =
    mutableStateMapOf<AppSection, List<AppRoute>>().apply { AppSection.entries.forEach { put(it, emptyList()) } }

/** Each tab's pages, kept for a recreated activity, as after a font size change, and a process death. */
private val BackStacksSaver = Saver<SnapshotStateMap<AppSection, List<AppRoute>>, String>(
    save = { KettuJson.encodeToString<Map<AppSection, List<AppRoute>>>(it.toMap()) },
    restore = { saved ->
        // Pages another build saved and this one can't read start over at each tab's first page.
        val stacks = runCatching { KettuJson.decodeFromString<Map<AppSection, List<AppRoute>>>(saved) }.getOrNull()
        emptyBackStacks().apply { stacks?.let(::putAll) }
    },
)

/**
 * Kettu Android 全局根入口与外壳（1:1 复刻 iOS MainView.swift + TabTopBar.swift + ComputerMenu.swift）。
 * - 统一管理 4-Tab 独立返回栈、`BackHandler` 返回手势与 `app.pendingRoute` 深链路由
 * - 窄屏（Phone < 720dp）：顶部用户头像/电脑胶囊/总览/搜索顶栏 + 底部悬浮毛玻璃 4-Tab 胶囊栏与独立圆形新建按钮
 * - 宽屏（Tablet >= 720dp）：左侧持久化导航列（4-Tab + 电脑列表 + 新建）+ 右侧内容/分屏详情
 * - 全局覆盖层：实色 ComputerMenuCard 菜单、崩溃报告提示横幅、主机操作错误弹窗、悬浮 KettuToastBar、生物识别锁屏遮罩
 */
@Composable
fun KettuAppRoot(
    app: AppModel,
    activity: AppCompatActivity,
) {
    val langVersion = LocalLanguageVersion.current
    val _langGuard = langVersion
    val ui by app.state.collectAsState()
    val accountStatus by app.account.status.collectAsState()
    if (accountStatus !is sh.kettu.kit.account.AccountStatus.SignedIn) {
        TuttiSignIn(app)
        AppUpdateDialogHost(updater = app.updater)
        return
    }
    val crashNotice by app.crashReports.notice.collectAsState()
    val pendingRoute by app.pendingRoute.collectAsState()
    val pendingExternalNav by app.pendingExternalNav.collectAsState()
    val dustCoordinator = rememberDustCoordinator()
    val sessionActionBridge = remember { SessionActionBridge() }
    val colors = Palette.colors

    // 为 4 个主 Tab 各自维护独立的返回栈
    val backStacks = rememberSaveable(saver = BackStacksSaver) { emptyBackStacks() }

    val currentStack = backStacks[ui.section].orEmpty()
    val activeRoute = currentStack.lastOrNull()
    val tabRootInFront = ui.phase == AppPhase.Main && activeRoute == null

    // Keep AppModel synchronized with current back stacks for ExternalNavigationPlanner warm-launch preservation.
    LaunchedEffect(
        ui.section,
        backStacks[AppSection.Sessions],
        backStacks[AppSection.Artifacts],
        backStacks[AppSection.Routines],
        backStacks[AppSection.Usage],
    ) {
        app.updateActiveNavigationSnapshot(backStacks.toMap())
    }

    val routeReadsRequests = ui.phase == AppPhase.Main && (
        tabRootInFront ||
            activeRoute is AppRoute.Project ||
            activeRoute is AppRoute.NoProject ||
            activeRoute is AppRoute.Overview
        )
    RequestStoreObserver(
        app = app,
        isMainPhase = ui.phase == AppPhase.Main,
        readingRequests = routeReadsRequests,
        overviewShown = activeRoute is AppRoute.Overview,
    )

    // 使用 remember 稳定顶层导航回调，避免每次 AppUiState 刷新都生成新 lambda 引发子树重组
    val pushRoute: (AppRoute) -> Unit = remember(app, backStacks) {
        { route: AppRoute ->
            app.setComputerMenuOpen(false)
            val sec = app.state.value.section
            val stack = backStacks[sec].orEmpty()
            if (stack.lastOrNull() != route) {
                backStacks[sec] = stack + route
                app.updateActiveNavigationSnapshot(backStacks.toMap())
            }
        }
    }

    val popRouteIfNonEmpty: () -> Boolean = remember(app, backStacks) {
        {
            val sec = app.state.value.section
            val stack = backStacks[sec].orEmpty()
            if (stack.isEmpty()) {
                false
            } else {
                backStacks[sec] = stack.dropLast(1)
                app.updateActiveNavigationSnapshot(backStacks.toMap())
                true
            }
        }
    }

    val popRoute: () -> Unit = remember(popRouteIfNonEmpty) {
        {
            popRouteIfNonEmpty()
        }
    }

    val selectSection: (AppSection) -> Unit = remember(app, backStacks) {
        { targetSection: AppSection ->
            app.setComputerMenuOpen(false)
            if (app.state.value.section == targetSection) {
                // 再次点击当前 Tab 返回该 Tab 根目录
                backStacks[targetSection] = emptyList()
                app.updateActiveNavigationSnapshot(backStacks.toMap())
            } else {
                app.setSection(targetSection)
            }
        }
    }

    val clearStack: () -> Unit = remember(app, backStacks) {
        {
            val sec = app.state.value.section
            backStacks[sec] = emptyList()
            app.updateActiveNavigationSnapshot(backStacks.toMap())
        }
    }

    val replaceStack: (AppSection, List<AppRoute>) -> Unit = remember(app, backStacks) {
        { targetSection: AppSection, stack: List<AppRoute> ->
            app.setComputerMenuOpen(false)
            if (app.state.value.section != targetSection) {
                app.setSection(targetSection)
            }
            backStacks[targetSection] = stack
            app.updateActiveNavigationSnapshot(backStacks.toMap())
        }
    }

    var tabletRequestBarVisible by remember { mutableStateOf(false) }

    // Handle contextual external navigation stacks planned by ExternalNavigationPlanner.
    LaunchedEffect(pendingExternalNav?.id) {
        val cmd = pendingExternalNav ?: return@LaunchedEffect
        if (ui.phase == AppPhase.Welcome) {
            app.finishWelcome()
        }
        app.setSection(cmd.section)
        backStacks[cmd.section] = cmd.stack
        app.updateActiveNavigationSnapshot(backStacks.toMap())
        app.consumePendingExternalNav()
    }

    // 响应外部深链或通知快捷跳转
    LaunchedEffect(pendingRoute) {
        val target = pendingRoute ?: return@LaunchedEffect
        if (ui.phase == AppPhase.Welcome && target !is AppRoute.Pairing) {
            app.finishWelcome()
        }
        if (target is AppRoute.Session) {
            app.consumePendingRoute()
            app.openExternalSession(target.ref.hostId, target.ref.sessionId)
            return@LaunchedEffect
        }
        if (target is AppRoute.Task) {
            app.consumePendingRoute()
            app.openExternalTask(target.ref.hostId, target.ref.taskId)
            return@LaunchedEffect
        }
        pushRoute(target)
        app.consumePendingRoute()
    }

    // Auto-dismiss top toast using AccessibilityManager recommended timeout and screen-reader floor.
    LaunchedEffect(ui.toast?.id) {
        val t = ui.toast ?: return@LaunchedEffect
        val durationMs = resolveToastTimeoutMillis(activity, t)
        delay(durationMs)
        if (app.state.value.toast?.id == t.id) {
            app.dismissToast()
        }
    }

    // Android 14+ 预测性返回手势状态容器：120Hz 拖拽直接写入状态供 graphicsLayer 零重组读取；
    // 松手提交后保留进度直到 PhoneMainShell 重组接管为 Pop 转场并在 SideEffect 中按手势 ID 清理，
    // 防止提前清零在提交当帧触发单帧回弹闪屏。
    val predictiveBackState = remember { PredictiveBackGestureState() }
    val backCancelScope = rememberCoroutineScope()
    var backCancelJob by remember { mutableStateOf<Job?>(null) }

    PredictiveBackHandler(
        enabled = ui.phase == AppPhase.Main && currentStack.isNotEmpty(),
    ) { progressFlow ->
        backCancelJob?.cancel()
        backCancelJob = null
        val gestureId = predictiveBackState.onGestureStart()
        try {
            progressFlow.collect { event ->
                predictiveBackState.onGestureProgress(
                    progress = event.progress,
                    swipeEdge = event.swipeEdge,
                )
            }
            predictiveBackState.onGestureCommit()
            if (!popRouteIfNonEmpty()) {
                predictiveBackState.finishGestureCleanup(gestureId)
            }
        } catch (e: CancellationException) {
            val startProgress = predictiveBackState.progressState.floatValue
            val edge = predictiveBackState.swipeEdgeState.intValue
            if (startProgress > 0.02f && edge != BackEventCompat.EDGE_RIGHT) {
                backCancelJob = backCancelScope.launch {
                    try {
                        animate(
                            initialValue = startProgress,
                            targetValue = 0f,
                            animationSpec = PushPopTransitionSpring,
                        ) { value, _ ->
                            if (predictiveBackState.activeGestureId == gestureId) {
                                predictiveBackState.progressState.floatValue = value.coerceIn(0f, 1f)
                            }
                        }
                    } finally {
                        predictiveBackState.finishGestureCleanup(gestureId)
                    }
                }
            } else {
                predictiveBackState.finishGestureCleanup(gestureId)
            }
            throw e
        }
    }

    LaunchedEffect(ui.section, currentStack) {
        if (backCancelJob?.isActive == true) {
            backCancelJob?.cancel()
            backCancelJob = null
        }
    }

    // Standard back handling on non-home root tabs.
    BackHandler(enabled = ui.phase == AppPhase.Main && currentStack.isEmpty() && ui.section != AppSection.Sessions) {
        app.setSection(AppSection.Sessions)
    }

    CompositionLocalProvider(
        LocalDustCoordinator provides dustCoordinator,
        LocalSessionActionBridge provides sessionActionBridge,
    ) {
    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app),
    ) {
        if (ui.phase == AppPhase.Welcome) {
            LaunchedEffect(app) { app.finishWelcome() }
        } else {
            ThemeBackgroundLayer(region = KettuThemeBackgroundRegion.WINDOW)
            BoxWithConstraints(modifier = Modifier.fillMaxSize()) {
                val isTablet = resolveTabletLayoutMode(maxWidth) != TabletLayoutMode.Compact

                if (isTablet) {
                    SideEffect { predictiveBackState.resetImmediate() }
                    TabletMainShell(
                        app = app,
                        activity = activity,
                        availableWidth = maxWidth,
                        section = ui.section,
                        hostFilter = ui.hostFilter,
                        hosts = ui.hosts,
                        profile = accountStatus.accountOrNull?.profile,
                        currentStack = currentStack,
                        sessionActionBridge = sessionActionBridge,
                        onSelectSection = selectSection,
                        onNavigate = pushRoute,
                        onReplaceStack = replaceStack,
                        onBack = popRoute,
                        onClearStack = clearStack,
                        onRequestBarVisibleChanged = { tabletRequestBarVisible = it },
                    )
                } else {
                    SideEffect { tabletRequestBarVisible = false }
                    PhoneMainShell(
                        app = app,
                        activity = activity,
                        section = ui.section,
                        hostFilter = ui.hostFilter,
                        hosts = ui.hosts,
                        showTabBarLabels = ui.showTabBarLabels,
                        profile = accountStatus.accountOrNull?.profile,
                        currentStack = currentStack,
                        predictiveBackState = predictiveBackState,
                        onSelectSection = selectSection,
                        onNavigate = pushRoute,
                        onBack = popRoute,
                    )
                }
            }
        }

        // Global swipeable RequestSheet pager answering pending requests from every paired computer.
        if (ui.phase == AppPhase.Main) {
            RequestSheetHost(
                app = app,
                canStayOpen = tabRootInFront || activeRoute is AppRoute.Overview || tabletRequestBarVisible,
                onNavigate = pushRoute,
            )
        }

        // 全局悬浮 Toast：固定在顶部状态栏下方居中弹出，避免遮挡引导页/配对页底部按钮与软键盘
        Box(
            modifier = Modifier
                .align(Alignment.TopCenter)
                .fillMaxWidth()
                .topSafeInsetPadding()
                .padding(top = 10.dp),
            contentAlignment = Alignment.TopCenter,
        ) {
            AnimatedVisibility(
                visible = ui.toast != null,
                enter = slideInVertically { -it } + fadeIn(),
                exit = slideOutVertically { -it } + fadeOut(),
            ) {
                ui.toast?.let { toast ->
                    key(toast.id) {
                        KettuToastBar(
                            toast = toast,
                            onDismiss = { app.dismissToast() },
                            modifier = Modifier.widthIn(max = 520.dp),
                        )
                    }
                }
            }
        }

        // 崩溃报告提示横幅（隔离 barHeightDp 订阅，常态无崩溃提示时零监听、零根部重组）
        CrashReportBannerOverlay(
            app = app,
            visible = ui.phase == AppPhase.Main && activeRoute == null && crashNotice,
            tabRootInFront = tabRootInFront,
            onSend = remember(pushRoute) { { pushRoute(AppRoute.PhoneReport(includeCrash = true)) } },
            onDismiss = remember(app) { { app.crashReports.closeNotice() } },
            modifier = Modifier.align(Alignment.BottomCenter),
        )

        // 全局应用内在线更新对话框（支持下载进度、SHA-256 校验与系统安装权限引导）
        AppUpdateDialogHost(updater = app.updater)

        // Global downloaded APK install action / permission guidance / error dialog host.
        ApkInstallDialogHost(apkInstaller = app.apkInstaller)

        // Global same-account discovery pairing approval sheet above all tabs and overlays.
        PairingRequestSheetHost(app = app, activity = activity)

        // The question about removing a worktree, wherever it was asked.
        WorktreeRemovalSheetHost(app = app)

        // Global host action error alert isolated so host streaming updates never recompose KettuAppRoot.
        HostActionErrorDialogHost(hosts = ui.hosts)

        // Full-screen touch-passthrough dust particle dissolve overlay.
        RowDustHostOverlay(coordinator = dustCoordinator)
    }
    }
}

@Composable
private fun CrashReportBannerOverlay(
    app: AppModel,
    visible: Boolean,
    tabRootInFront: Boolean,
    onSend: () -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val barHeightDp by app.requests.state.collectSliceAsState(visible, tabRootInFront) {
        if (visible && tabRootInFront) it.barHeightDp else 0f
    }
    Box(
        modifier = modifier
            .fillMaxWidth()
            .navigationBarsPadding()
            .padding(bottom = 86.dp + barHeightDp.dp),
        contentAlignment = Alignment.BottomCenter,
    ) {
        AnimatedVisibility(
            visible = visible,
            enter = slideInVertically { it } + fadeIn(),
            exit = slideOutVertically { it } + fadeOut(),
        ) {
            CrashReportBanner(
                onSend = onSend,
                onDismiss = onDismiss,
            )
        }
    }
}

@Composable
private fun HostActionErrorDialogHost(hosts: List<HostModel>) {
    val colors = Palette.colors
    // 仅订阅每台主机的 (name, actionError) 切片，避免流式会话刷新触发此弹窗宿主重组
    val hostErrors = hosts.map { host ->
        val slice by host.state.collectSliceAsState { it.name to it.actionError }
        host to slice
    }
    val firstActionError = remember(hostErrors) {
        hostErrors.firstOrNull { !it.second.second.isNullOrBlank() }
    }
    if (firstActionError != null) {
        val (errHost, slice) = firstActionError
        val (errHostName, errMessage) = slice
        AlertDialog(
            onDismissRequest = { errHost.clearActionError() },
            containerColor = colors.card,
            title = {
                Text(
                    text = errHostName,
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
            },
            text = {
                SelectionContainer {
                    Text(
                        text = errMessage.orEmpty(),
                        style = KettuType.body,
                        color = colors.ink2,
                    )
                }
            },
            confirmButton = {
                TextButton(onClick = { errHost.clearActionError() }) {
                    Text(KettuStrings.t("OK"), color = colors.control)
                }
            },
        )
    }
}

// ============================================================================
// Phone main shell: real 2-layer push/pop parallax + Android 14+ predictive back
// + overlaid scroll-glass top bar + spring-animated sliding tab dock
// ============================================================================

/** 单次手机端 2 层导航转场实例，独占独立 [anim] 与 [visualSource] 防止结束置空时发生单帧回弹闪屏。 */
private class ActivePhoneTransition(
    val id: Int,
    val kind: PhoneTransitionKind,
    val underlay: PhoneNavEntry,
    val overlay: PhoneNavEntry,
    val initialProgress: Float,
) {
    val anim = Animatable(initialProgress)
    val visualSource = PhoneLayerVisualSource.Transition(progressProvider = { anim.value })
}

/** 跨组合保存已稳定导航栈与待提交清理信息，避免在组合体中写入多余 MutableState 触发二次重组。 */
private class PhoneNavSettledState(
    var section: AppSection,
    var stack: List<AppRoute>,
) {
    var transitionCounter: Int = 0
    var pendingCleanupGestureId: Int? = null
    var pendingResetImmediate: Boolean = false
}

private val PushPopTransitionSpring = spring<Float>(
    dampingRatio = Spring.DampingRatioNoBouncy,
    stiffness = 560f,
)

@Composable
private fun PhoneMainShell(
    app: AppModel,
    activity: AppCompatActivity,
    section: AppSection,
    hostFilter: String?,
    hosts: List<HostModel>,
    showTabBarLabels: Boolean,
    profile: AccountProfile?,
    currentStack: List<AppRoute>,
    predictiveBackState: PredictiveBackGestureState,
    onSelectSection: (AppSection) -> Unit,
    onNavigate: (AppRoute) -> Unit,
    onBack: () -> Unit,
) {
    val colors = Palette.colors
    val saveableStateHolder = rememberSaveableStateHolder()

    val settledState = remember { PhoneNavSettledState(section = section, stack = currentStack) }
    var activeTransition by remember { mutableStateOf<ActivePhoneTransition?>(null) }

    // 在 currentStack 变化的同一组合帧同步启动 Push/Pop 转场，避免等待 LaunchedEffect 产生 1 帧闪烁。
    if (section != settledState.section) {
        settledState.section = section
        settledState.stack = currentStack
        settledState.pendingCleanupGestureId = null
        settledState.pendingResetImmediate = true
        activeTransition = null
    } else if (currentStack != settledState.stack) {
        val prevTop = phoneTopNavEntry(section, settledState.stack)
        val nextTop = phoneTopNavEntry(section, currentStack)
        val committedBack = predictiveBackState.pendingCommit
        if (committedBack != null) {
            settledState.pendingCleanupGestureId = committedBack.gestureId
        }
        val transition = if (currentStack.size < settledState.stack.size) {
            val initialProgress = if (committedBack != null) {
                predictiveCommitStartProgress(committedBack.progress, committedBack.swipeEdge)
            } else {
                1f
            }
            ActivePhoneTransition(
                id = ++settledState.transitionCounter,
                kind = PhoneTransitionKind.Pop,
                underlay = nextTop,
                overlay = prevTop,
                initialProgress = initialProgress,
            )
        } else {
            ActivePhoneTransition(
                id = ++settledState.transitionCounter,
                kind = PhoneTransitionKind.Push,
                underlay = prevTop,
                overlay = nextTop,
                initialProgress = 0f,
            )
        }
        // 一次弹出多层路由时，清理中间被跳过页面的已保存状态。
        if (currentStack.size + 1 < settledState.stack.size) {
            for (idx in currentStack.size until settledState.stack.lastIndex) {
                saveableStateHolder.removeState(
                    PhoneNavEntry.Route(section, idx, settledState.stack[idx]).stateKey,
                )
            }
        }
        settledState.stack = currentStack
        activeTransition = transition
    }

    // 组合提交生效后再清理预测性返回手势进度：此时新转场层已绑定 tr.visualSource，不再读取手势进度。
    SideEffect {
        if (settledState.pendingResetImmediate) {
            settledState.pendingResetImmediate = false
            settledState.pendingCleanupGestureId = null
            predictiveBackState.resetImmediate()
        } else {
            val cleanupId = settledState.pendingCleanupGestureId
            if (cleanupId != null) {
                settledState.pendingCleanupGestureId = null
                predictiveBackState.finishGestureCleanup(cleanupId)
            }
        }
    }

    LaunchedEffect(activeTransition?.id) {
        val tr = activeTransition ?: return@LaunchedEffect
        try {
            when (tr.kind) {
                PhoneTransitionKind.Push -> tr.anim.animateTo(
                    targetValue = 1f,
                    animationSpec = PushPopTransitionSpring,
                )
                PhoneTransitionKind.Pop -> tr.anim.animateTo(
                    targetValue = 0f,
                    animationSpec = PushPopTransitionSpring,
                )
            }
            if (tr.kind == PhoneTransitionKind.Pop) {
                saveableStateHolder.removeState(tr.overlay.stateKey)
            }
            // tr.anim.value 已定格在目标端点（Pop 为 0f、Push 为 1f）；即便 Draw 先于下一帧重组执行，
            // 旧图层直接读取 tr.visualSource 也不会再回弹到 progress = 1f 引发闪屏。
            if (activeTransition?.id == tr.id) {
                activeTransition = null
            }
        } catch (e: CancellationException) {
            // 若 Pop 动画被后续导航打断，仍清理已离栈页面的保存状态避免状态滞留。
            if (tr.kind == PhoneTransitionKind.Pop && tr.overlay.stateKey != TAB_ROOT_STATE_KEY) {
                val stillInStack = settledState.stack.indices.any { idx ->
                    PhoneNavEntry.Route(settledState.section, idx, settledState.stack[idx]).stateKey == tr.overlay.stateKey
                }
                if (!stillInStack) {
                    saveableStateHolder.removeState(tr.overlay.stateKey)
                }
            }
            throw e
        }
    }

    val isPredictiveDragging by remember(currentStack, predictiveBackState) {
        derivedStateOf {
            currentStack.isNotEmpty() && shouldShowPredictiveBackLayer(
                progress = predictiveBackState.progressState.floatValue,
                swipeEdge = predictiveBackState.swipeEdgeState.intValue,
            )
        }
    }

    val layers = remember(activeTransition, isPredictiveDragging, section, currentStack, predictiveBackState) {
        val tr = activeTransition
        buildPhoneRenderLayers(
            transitionUnderlay = tr?.underlay,
            transitionOverlay = tr?.overlay,
            transitionVisualSource = tr?.visualSource,
            isPredictiveDragging = isPredictiveDragging,
            section = section,
            currentStack = currentStack,
            predictiveVisualSource = predictiveBackState.visualSource,
        )
    }

    val isDark = colors.isDark
    // 用普通 Box + onSizeChanged 取代全屏 BoxWithConstraints（SubcomposeLayout），
    // 容器宽度仅在 graphicsLayer 阶段读取，实现零重组测量。
    val containerWidthPxState = remember { mutableFloatStateOf(1f) }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app)
            .onSizeChanged { size ->
                val w = size.width.toFloat().coerceAtLeast(1f)
                if (containerWidthPxState.floatValue != w) {
                    containerWidthPxState.floatValue = w
                }
            },
    ) {
        layers.forEach { layer ->
            // 在滑动覆盖层左侧边缘绘制羽化投影，显式绑定独立 key 与该层专属 visualSource。
            if (layer.role == PhoneLayerRole.Overlay) {
                key("edge_shadow:${layer.entry.stateKey}") {
                    Box(
                        modifier = Modifier
                            .fillMaxHeight()
                            .width(14.dp)
                            .graphicsLayer {
                                val v = resolvePhoneLayerVisuals(layer.visualSource, isDark)
                                alpha = v.edgeShadowAlpha
                                translationX = v.overlayOffsetFraction * containerWidthPxState.floatValue - size.width
                            }
                            .background(PhoneTransitionEdgeShadowBrush),
                    )
                }
            }

            key(layer.entry.stateKey) {
                // 所有角色保持统一的 graphicsLayer + background 修饰链，避免转场起止瞬间
                // 频繁增删 RenderNode 引发硬件图层与 Haze 背景模糊重绘闪烁。
                val layerModifier = Modifier
                    .fillMaxSize()
                    .graphicsLayer {
                        when (layer.role) {
                            PhoneLayerRole.Active -> {
                                translationX = 0f
                                scaleX = 1f
                                scaleY = 1f
                                alpha = 1f
                            }
                            PhoneLayerRole.Underlay -> {
                                val v = resolvePhoneLayerVisuals(layer.visualSource, isDark)
                                translationX = v.underlayOffsetFraction * size.width
                                scaleX = 1f
                                scaleY = 1f
                                alpha = 1f
                            }
                            PhoneLayerRole.Overlay -> {
                                val v = resolvePhoneLayerVisuals(layer.visualSource, isDark)
                                translationX = v.overlayOffsetFraction * size.width + v.overlayOffsetDp.dp.toPx()
                                scaleX = v.overlayScale
                                scaleY = v.overlayScale
                                alpha = v.overlayAlpha
                            }
                        }
                    }
                    .background(colors.app)

                Box(modifier = layerModifier) {
                    saveableStateHolder.SaveableStateProvider(layer.entry.stateKey) {
                        when (val entry = layer.entry) {
                            is PhoneNavEntry.TabRoot -> PhoneTabRootContent(
                                app = app,
                                section = entry.section,
                                hostFilter = hostFilter,
                                hosts = hosts,
                                showTabBarLabels = showTabBarLabels,
                                profile = profile,
                                saveableStateHolder = saveableStateHolder,
                                onSelectSection = onSelectSection,
                                onNavigate = onNavigate,
                            )
                            is PhoneNavEntry.Route -> RouteDispatcher(
                                app = app,
                                route = entry.route,
                                activity = activity,
                                onBack = onBack,
                                onNavigate = onNavigate,
                            )
                        }
                    }

                    // 转场或侧滑拖拽期间压暗底层页面并屏蔽误触，同样只读取该层专属 visualSource。
                    if (layer.role == PhoneLayerRole.Underlay) {
                        Box(
                            modifier = Modifier
                                .fillMaxSize()
                                .drawBehind {
                                    val scrimAlpha = resolvePhoneLayerVisuals(layer.visualSource, isDark).underlayScrimAlpha
                                    if (scrimAlpha > 0.001f) {
                                        drawRect(color = Color.Black.copy(alpha = scrimAlpha))
                                    }
                                }
                                .pointerInput(Unit) {
                                    awaitPointerEventScope {
                                        while (true) {
                                            awaitPointerEvent().changes.forEach { it.consume() }
                                        }
                                    }
                                },
                        )
                    }
                }
            }
        }
    }
}

private val PhoneTransitionEdgeShadowBrush = Brush.horizontalGradient(
    0f to Color.Transparent,
    0.45f to Color.Black.copy(alpha = 0.14f),
    0.78f to Color.Black.copy(alpha = 0.48f),
    1f to Color.Black,
)

private val TabDockPillSpring = spring<Float>(
    dampingRatio = 0.78f,
    stiffness = 430f,
)

private fun AppSection.tabOrder(): Int = when (this) {
    AppSection.Sessions -> 0
    AppSection.Artifacts -> 1
    AppSection.Routines -> 2
    AppSection.Usage -> 3
}

/**
 * 隔离顶栏磨砂遮罩的 160ms 透明度渐变动画：列表滚过 4dp 阈值时仅重组此纯遮罩层，
 * 不再波及 PhoneTabRootContent、AnimatedContent、列表页或底栏。
 */
@Composable
private fun PhoneTopBarGlassVeil(
    scrolled: () -> Boolean,
    modifier: Modifier = Modifier,
) {
    val topBarVeilAlpha by animateFloatAsState(
        targetValue = if (scrolled()) 1f else 0f,
        animationSpec = tween(durationMillis = 160),
        label = "phoneTopBarVeil",
    )
    if (topBarVeilAlpha > 0.001f) {
        Box(
            modifier = modifier.kettuGlass(
                shape = RectangleShape,
                style = KettuGlassStyle.Bar,
                alpha = topBarVeilAlpha,
            ),
        )
    }
}

@Composable
private fun PhoneTabRootContent(
    app: AppModel,
    section: AppSection,
    hostFilter: String?,
    hosts: List<HostModel>,
    showTabBarLabels: Boolean,
    profile: AccountProfile?,
    saveableStateHolder: SaveableStateHolder,
    onSelectSection: (AppSection) -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val colors = Palette.colors
    val hazeState = rememberKettuHazeState()
    val usageTopBarRefresh = remember { TopBarRefreshActionState() }
    val topBarScrolledBySection = remember { mutableStateMapOf<AppSection, Boolean>() }
    // 为每个 Tab 记忆化独立的滚动上报回调，避免每次重组新建 lambda 导致子页面 LaunchedEffect 反复取消重启
    val scrollReportersBySection = remember(topBarScrolledBySection) {
        AppSection.entries.associateWith { targetSection ->
            { scrolled: Boolean ->
                if (topBarScrolledBySection[targetSection] != scrolled) {
                    topBarScrolledBySection[targetSection] = scrolled
                }
            }
        }
    }
    val currentScrollReporter = scrollReportersBySection.getValue(section)
    val onOpenYou = remember(onNavigate) { { onNavigate(AppRoute.You) } }
    val onOpenOverview = remember(onNavigate) { { onNavigate(AppRoute.Overview) } }
    val onOpenSearch = remember(onNavigate) { { onNavigate(AppRoute.Search) } }
    val onNewSession = remember(onNavigate, hostFilter) {
        { onNavigate(AppRoute.NewSession(NewSessionTarget(hostId = hostFilter))) }
    }

    val statusBarTop = rememberTopSafeInsetDp()
    val topBarOverlayPadding = statusBarTop + PHONE_TOP_BAR_HEIGHT_DP.dp

    CompositionLocalProvider(
        LocalKettuHazeState provides hazeState,
        LocalTopBarOverlayPadding provides topBarOverlayPadding,
        LocalTopBarScrollReporter provides currentScrollReporter,
        LocalUsageTopBarRefreshState provides usageTopBarRefresh,
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(colors.app),
        ) {
            // Scrollable primary tab body: sibling to top bar and bottom dock so Haze samples live blur.
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .kettuHazeSource(hazeState),
            ) {
                AnimatedContent(
                    targetState = section,
                    transitionSpec = {
                        val forward = targetState.tabOrder() >= initialState.tabOrder()
                        val direction = if (forward) 1 else -1
                        val enter = fadeIn(
                            animationSpec = tween(durationMillis = 190, easing = FastOutSlowInEasing),
                        ) + slideInHorizontally(
                            animationSpec = tween(durationMillis = 220, easing = FastOutSlowInEasing),
                            initialOffsetX = { (it * 0.045f * direction).roundToInt() },
                        )
                        val exit = fadeOut(
                            animationSpec = tween(durationMillis = 120, easing = FastOutSlowInEasing),
                        ) + slideOutHorizontally(
                            animationSpec = tween(durationMillis = 160, easing = FastOutSlowInEasing),
                            targetOffsetX = { (-it * 0.03f * direction).roundToInt() },
                        )
                        enter togetherWith exit using SizeTransform(clip = false)
                    },
                    label = "primaryTabTransition",
                ) { activeSection ->
                    CompositionLocalProvider(
                        LocalTopBarScrollReporter provides scrollReportersBySection.getValue(activeSection),
                    ) {
                        saveableStateHolder.SaveableStateProvider("tab_content:${activeSection.name}") {
                            PrimarySectionContent(
                                section = activeSection,
                                app = app,
                                onNavigate = onNavigate,
                            )
                        }
                    }
                }
            }

            // Overlaid floating top bar with scroll-activated progressive Liquid Glass veil.
            Box(
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .fillMaxWidth(),
            ) {
                PhoneTopBarGlassVeil(
                    scrolled = { topBarScrolledBySection[section] == true },
                    modifier = Modifier.matchParentSize(),
                )
                PhoneUnifiedTopBar(
                    app = app,
                    section = section,
                    hosts = hosts,
                    profile = profile,
                    onOpenYou = onOpenYou,
                    onOpenOverview = onOpenOverview,
                    onOpenSearch = onOpenSearch,
                    onNavigate = onNavigate,
                )
            }

            // Bottom overlay stack: floating RequestBar directly above the 4-Tab capsule + Compose button.
            Column(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .bottomSafeInsetPadding(minBottomWhenNoNavBar = 10.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                FloatingRequestBar(
                    app = app,
                    visible = true,
                )
                PhoneFloatingBottomBar(
                    section = section,
                    showLabels = showTabBarLabels,
                    onSelectSection = onSelectSection,
                    onNewSession = onNewSession,
                    // 外层已通过 bottomSafeInsetPadding 处理导航栏与屏幕圆角避让，底部仅保留 2.dp 呼吸间距与输入托盘对齐
                    modifier = Modifier.padding(start = 16.dp, end = 16.dp, bottom = 2.dp),
                )
            }
        }
    }
}

@Composable
private fun PhoneUnifiedTopBar(
    app: AppModel,
    section: AppSection,
    hosts: List<HostModel>,
    profile: AccountProfile?,
    onOpenYou: () -> Unit,
    onOpenOverview: () -> Unit,
    onOpenSearch: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .topSafeInsetPadding()
            .height(PHONE_TOP_BAR_HEIGHT_DP.dp)
            .padding(horizontal = 11.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        // Leading user avatar button (opens AppRoute.You)
        UserAvatarButton(profile = profile, onClick = onOpenYou)

        // Computer scope glass capsule (tap -> sheet, long press -> quick menu)
        ComputerScopeCapsule(
            app = app,
            onNavigate = onNavigate,
        )

        Spacer(Modifier.weight(1f))

        // Trailing circular glass action controls (Overview / New routine / Refresh + Search)
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            AnimatedContent(
                targetState = section,
                transitionSpec = {
                    val enter = fadeIn(tween(160, easing = FastOutSlowInEasing)) +
                        scaleIn(initialScale = 0.86f, animationSpec = tween(180, easing = FastOutSlowInEasing))
                    val exit = fadeOut(tween(110, easing = FastOutSlowInEasing)) +
                        scaleOut(targetScale = 0.86f, animationSpec = tween(110, easing = FastOutSlowInEasing))
                    (enter togetherWith exit).using(androidx.compose.animation.SizeTransform(clip = false))
                },
                label = "topBarSectionAction",
            ) { activeSection ->
                when (activeSection) {
                    AppSection.Sessions -> OverviewGlassActionButton(
                        app = app,
                        hosts = hosts,
                        onClick = onOpenOverview,
                    )
                    AppSection.Routines -> KettuGlassIconButton(
                        icon = KettuIcon.Plus,
                        contentDescription = KettuStrings.t("New routine"),
                        onClick = { onNavigate(AppRoute.NewRoutine(app.state.value.hostFilter)) },
                        iconSize = 18.dp,
                    )
                    AppSection.Usage -> {
                        val usageRefresh = LocalUsageTopBarRefreshState.current
                        KettuGlassIconButton(
                            icon = KettuIcon.Refresh,
                            contentDescription = KettuStrings.t("Refresh"),
                            onClick = { usageRefresh?.onRefresh?.invoke() },
                            enabled = usageRefresh?.enabled == true,
                            loading = usageRefresh?.busy == true,
                            iconSize = 18.dp,
                        )
                    }
                    AppSection.Artifacts -> Spacer(Modifier.size(0.dp))
                }
            }
            KettuGlassIconButton(
                icon = KettuIcon.Search,
                contentDescription = KettuStrings.t("Search"),
                onClick = onOpenSearch,
                iconSize = 18.dp,
            )
        }
    }
}

@Composable
private fun OverviewGlassActionButton(
    app: AppModel,
    hosts: List<HostModel>,
    onClick: () -> Unit,
    visualSize: Dp = 38.dp,
    touchSize: Dp = 48.dp,
    iconSize: Dp = 18.dp,
) {
    val hostFilter by app.state.collectSliceAsState { it.hostFilter }
    val (_, effectiveHostFilter) = remember(hosts, hostFilter) {
        resolveScopedHosts(hosts, hostFilter) { it.id }
    }
    val (globalWaitingEntries, _) = rememberGlobalWaitingEntries(app)
    val scopedWaitingEntries = remember(globalWaitingEntries, effectiveHostFilter) {
        scopeWaitingEntries(globalWaitingEntries, effectiveHostFilter)
    }
    // Strictly blocking-only orange attention badge: non-blocking deliveries, agentInbox
    // messages, ready items, and unattended failures never inflate or trigger the badge.
    val blockingCount = remember(scopedWaitingEntries) {
        countOverviewBlockingEntries(scopedWaitingEntries)
    }
    val badge = remember(blockingCount) {
        computeOverviewBlockingBadgeState(blockingCount)
    }
    KettuGlassIconButton(
        icon = KettuIcon.Overview,
        contentDescription = KettuStrings.t("Overview"),
        onClick = onClick,
        visualSize = visualSize,
        touchSize = touchSize,
        iconSize = iconSize,
        badgeCount = if (badge.visible) badge.count else 0,
    )
}

@Composable
private fun UserAvatarButton(
    profile: AccountProfile?,
    onClick: () -> Unit,
    visualSize: Dp = 38.dp,
    touchSize: Dp = 48.dp,
) {
    val accountLabel = KettuStrings.t("Account")
    val interactionSource = remember { MutableInteractionSource() }
    val indication = LocalIndication.current
    Box(
        modifier = Modifier
            .size(touchSize)
            .semantics {
                contentDescription = accountLabel
                role = Role.Button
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
                .size(visualSize)
                .kettuPressScale(pressedScale = 0.92f, interactionSource = interactionSource)
                .kettuShadow(elevation = 4.dp, shape = CircleShape),
            contentAlignment = Alignment.Center,
        ) {
            AccountAvatar(
                name = profile?.displayName,
                avatarUrl = profile?.avatarUrl,
                size = visualSize,
                modifier = Modifier.indication(interactionSource = interactionSource, indication = indication),
            )
        }
    }
}

/** Floating Liquid Glass 4-tab dock with spring-sliding active lens, finger scrubbing, and detached circular `+` compose button. */
@Composable
private fun PhoneFloatingBottomBar(
    section: AppSection,
    showLabels: Boolean,
    onSelectSection: (AppSection) -> Unit,
    onNewSession: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val langVersion = LocalLanguageVersion.current
    val haptics = rememberKettuHaptics()
    val scope = rememberCoroutineScope()
    val tabs = remember(langVersion) {
        listOf(
            Triple(AppSection.Sessions, KettuStrings.t("Sessions"), KettuIcon.Sessions),
            Triple(AppSection.Artifacts, KettuStrings.t("Artifacts"), KettuIcon.Artifacts),
            Triple(AppSection.Routines, KettuStrings.t("Routines"), KettuIcon.Routines),
            Triple(AppSection.Usage, KettuStrings.t("Usage"), KettuIcon.Usage),
        )
    }
    val dockHeight = if (showLabels) 58.dp else 54.dp
    val selectedIndex = tabs.indexOfFirst { it.first == section }.coerceAtLeast(0)
    val currentSelectedIndex by rememberUpdatedState(selectedIndex)
    val currentOnSelectSection by rememberUpdatedState(onSelectSection)

    val pillPos = remember { Animatable(selectedIndex.toFloat()) }
    var isDragging by remember { mutableStateOf(false) }

    LaunchedEffect(selectedIndex, isDragging) {
        if (!isDragging) {
            pillPos.animateTo(
                targetValue = selectedIndex.toFloat(),
                animationSpec = TabDockPillSpring,
            )
        }
    }

    Row(
        modifier = modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        // Floating frosted-glass 4-tab dock capsule with spring-sliding indicator pill + live finger scrub
        Box(
            modifier = Modifier
                .weight(1f)
                .height(dockHeight)
                .kettuGlass(
                    shape = CircleShape,
                    style = KettuGlassStyle.Surface,
                    shadowElevation = 10.dp,
                ),
        ) {
            BoxWithConstraints(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(horizontal = if (showLabels) 6.dp else 5.dp, vertical = 5.dp)
                    .pointerInput(tabs.size) {
                        var dragX = 0f
                        var lastIndex = -1
                        detectHorizontalDragGestures(
                            onDragStart = { startOffset ->
                                isDragging = true
                                dragX = startOffset.x
                                lastIndex = currentSelectedIndex
                                val slotW = size.width.toFloat() / tabs.size
                                val pos = tabSlotPositionFromOffset(dragX, slotW, tabs.size)
                                scope.launch { pillPos.snapTo(pos) }
                                val idx = nearestTabIndex(pos, tabs.size)
                                if (idx != lastIndex) {
                                    lastIndex = idx
                                    haptics.segmentFrequentTick()
                                    currentOnSelectSection(tabs[idx].first)
                                }
                            },
                            onDragEnd = {
                                isDragging = false
                            },
                            onDragCancel = {
                                isDragging = false
                            },
                            onHorizontalDrag = { change, dragAmount ->
                                change.consume()
                                dragX += dragAmount
                                val slotW = size.width.toFloat() / tabs.size
                                val pos = tabSlotPositionFromOffset(dragX, slotW, tabs.size)
                                scope.launch { pillPos.snapTo(pos) }
                                val idx = nearestTabIndex(pos, tabs.size)
                                if (idx != lastIndex) {
                                    lastIndex = idx
                                    haptics.segmentFrequentTick()
                                    currentOnSelectSection(tabs[idx].first)
                                }
                            },
                        )
                    },
            ) {
                val tabWidth = maxWidth / tabs.size
                val slotWidthPx = constraints.maxWidth.toFloat() / tabs.size
                val pillFill = if (colors.isDark) {
                    colors.raised.copy(alpha = if (isDragging) 0.94f else 0.88f)
                } else {
                    colors.subtle.copy(alpha = if (isDragging) 0.96f else 0.92f)
                }
                val pillSpecularBorder = remember(colors.isDark, isDragging) {
                    if (colors.isDark) {
                        Brush.verticalGradient(
                            listOf(
                                Color.White.copy(alpha = if (isDragging) 0.28f else 0.18f),
                                Color.White.copy(alpha = 0.04f),
                            ),
                        )
                    } else {
                        Brush.verticalGradient(
                            listOf(
                                Color.White.copy(alpha = if (isDragging) 0.95f else 0.75f),
                                Color.Black.copy(alpha = 0.07f),
                            ),
                        )
                    }
                }

                // Sliding Liquid Glass lens positioned & stretched entirely in graphicsLayer for 120Hz fluidity.
                Box(
                    modifier = Modifier
                        .width(tabWidth)
                        .fillMaxHeight()
                        .graphicsLayer {
                            val pos = pillPos.value
                            translationX = pos * slotWidthPx
                            val (sx, sy) = computeTabPillLiquidScale(
                                currentPosition = pos,
                                targetIndex = selectedIndex,
                                isDragging = isDragging,
                            )
                            scaleX = sx
                            scaleY = sy
                        }
                        .clip(CircleShape)
                        .background(pillFill)
                        .border(0.75.dp, pillSpecularBorder, CircleShape),
                )

                Row(
                    modifier = Modifier.fillMaxSize(),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    tabs.forEach { (tabSection, label, icon) ->
                        PhoneDockTabItem(
                            tabSection = tabSection,
                            label = label,
                            icon = icon,
                            selected = section == tabSection,
                            showLabels = showLabels,
                            onSelect = {
                                if (section != tabSection) {
                                    haptics.segmentTick()
                                }
                                onSelectSection(tabSection)
                            },
                        )
                    }
                }
            }
        }

        // Detached frosted-glass circular "+" compose button
        val newSessionLabel = KettuStrings.t("New session")
        val composeInteraction = remember { MutableInteractionSource() }
        Box(
            modifier = Modifier
                .size(dockHeight)
                .semantics {
                    contentDescription = newSessionLabel
                    role = Role.Button
                }
                .kettuPressScale(pressedScale = 0.91f, interactionSource = composeInteraction)
                .kettuGlass(
                    shape = CircleShape,
                    style = KettuGlassStyle.Surface,
                    shadowElevation = 10.dp,
                )
                .clickable(
                    interactionSource = composeInteraction,
                    indication = null,
                    onClick = onNewSession,
                ),
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(
                icon = KettuIcon.Plus,
                size = if (showLabels) 23.dp else 22.dp,
                tint = colors.ink,
            )
        }
    }
}

/** 独立的底部 Dock 单个 Tab 项：将颜色与缩放动画的每帧重组严格隔离在单个图标内。 */
@Composable
private fun RowScope.PhoneDockTabItem(
    tabSection: AppSection,
    label: String,
    icon: KettuIcon,
    selected: Boolean,
    showLabels: Boolean,
    onSelect: () -> Unit,
) {
    val colors = Palette.colors
    val tabInteraction = remember(tabSection) { MutableInteractionSource() }
    val contentTint by animateColorAsState(
        targetValue = if (selected) colors.ink else colors.ink3,
        animationSpec = tween(durationMillis = 180, easing = FastOutSlowInEasing),
        label = "tabItemTint",
    )
    val iconScale by animateFloatAsState(
        targetValue = if (selected) 1.06f else 1.0f,
        animationSpec = spring(dampingRatio = 0.72f, stiffness = 520f),
        label = "tabIconScale",
    )
    Box(
        modifier = Modifier
            .weight(1f)
            .fillMaxHeight()
            .semantics {
                contentDescription = label
                role = Role.Tab
                this.selected = selected
            }
            .kettuPressScale(pressedScale = 0.90f, interactionSource = tabInteraction)
            .clickable(
                interactionSource = tabInteraction,
                indication = null,
                onClick = onSelect,
            ),
        contentAlignment = Alignment.Center,
    ) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            KettuIconView(
                icon = icon,
                size = if (showLabels) 19.dp else 21.dp,
                tint = contentTint,
                modifier = Modifier.graphicsLayer {
                    scaleX = iconScale
                    scaleY = iconScale
                },
            )
            if (showLabels) {
                Spacer(Modifier.height(2.dp))
                Text(
                    text = label,
                    style = KettuType.tag.copy(
                        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                    ),
                    color = contentTint,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

// ============================================================================
// Tablet adaptive 3-column shell (W1 TabletAdaptiveShell + W3 SessionWorkbenchPane)
// ============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun TabletMainShell(
    app: AppModel,
    activity: AppCompatActivity,
    availableWidth: Dp,
    section: AppSection,
    hostFilter: String?,
    hosts: List<HostModel>,
    profile: AccountProfile?,
    currentStack: List<AppRoute>,
    sessionActionBridge: SessionActionBridge,
    onSelectSection: (AppSection) -> Unit,
    onNavigate: (AppRoute) -> Unit,
    onReplaceStack: (AppSection, List<AppRoute>) -> Unit,
    onBack: () -> Unit,
    onClearStack: () -> Unit,
    onRequestBarVisibleChanged: (Boolean) -> Unit,
) {
    val colors = Palette.colors
    val mode = resolveTabletLayoutMode(availableWidth)
    val workbenchState = rememberTabletWorkbenchState()
    val saveableStateHolder = rememberSaveableStateHolder()

    val topRoute = currentStack.lastOrNull()
    val newSessionRoute = topRoute as? AppRoute.NewSession
    val detailRoute = if (newSessionRoute != null) {
        currentStack.dropLast(1).lastOrNull()
    } else {
        topRoute
    }

    val showingYouSidebar = detailRoute is AppRoute.You ||
        detailRoute is AppRoute.YouPage ||
        detailRoute is AppRoute.Language ||
        detailRoute is AppRoute.ThemeLibrary

    val isFullScreenArtifact = detailRoute is AppRoute.Artifact || detailRoute is AppRoute.RemoteDesktop
    val hasDetailRoute = detailRoute != null

    val activeSessionRef = when (detailRoute) {
        is AppRoute.Session -> detailRoute.ref
        is AppRoute.RoutineRun -> SessionRef(detailRoute.runRef.hostId, detailRoute.runRef.sessionId)
        else -> null
    }

    val column3Context: TabletColumn3Context = when (detailRoute) {
        is AppRoute.Session -> {
            val host = app.hostById(detailRoute.ref.hostId)
            val summary = host?.sessionSummary(detailRoute.ref.sessionId)
            TabletColumn3Context.Session(
                ref = detailRoute.ref,
                title = summary?.title,
                waitingRequestCount = summary?.permissionCount ?: 0,
            )
        }
        is AppRoute.RoutineRun -> {
            val ref = SessionRef(detailRoute.runRef.hostId, detailRoute.runRef.sessionId)
            val host = app.hostById(ref.hostId)
            val summary = host?.sessionSummary(ref.sessionId)
            TabletColumn3Context.Session(
                ref = ref,
                title = detailRoute.runRef.routineName.ifBlank { summary?.title.orEmpty() },
                waitingRequestCount = summary?.permissionCount ?: 0,
            )
        }
        is AppRoute.BotPage -> {
            val hostState = app.hostById(detailRoute.hostId)?.state?.value
            val botName = hostState?.bot(detailRoute.botId)?.name
            TabletColumn3Context.Bot(
                hostId = detailRoute.hostId,
                botId = detailRoute.botId,
                name = botName,
                hostName = hostState?.name,
            )
        }
        is AppRoute.BotChat -> {
            val hostState = app.hostById(detailRoute.hostId)?.state?.value
            val botName = hostState?.bot(detailRoute.botId)?.name
            TabletColumn3Context.Bot(
                hostId = detailRoute.hostId,
                botId = detailRoute.botId,
                name = botName,
                hostName = hostState?.name,
            )
        }
        is AppRoute.Overview -> TabletColumn3Context.None
        else -> TabletColumn3Context.None
    }

    val showDockedColumn3 = shouldDockTabletColumn3(mode, isFullScreenArtifact) &&
        workbenchState.isOpen &&
        column3Context !is TabletColumn3Context.None
    val showsDockedSidebar = shouldDockTabletSidebar(
        mode = mode,
        sidebarOpenWide = workbenchState.sidebarOpenWide,
        column3DockedOpen = showDockedColumn3,
        isFullScreenArtifact = isFullScreenArtifact,
    )
    val showsPrimaryInDetail = shouldShowPrimaryInDetail(
        hasDetailRoute = hasDetailRoute,
        showsDockedSidebar = showsDockedSidebar,
        selectedSection = section,
    )
    val sidebarShowsYou = showingYouSidebar && showsDockedSidebar
    val showMediumDrawer = mode == TabletLayoutMode.Medium && workbenchState.sidebarOpenMedium
    val effectiveDetailStack = if (newSessionRoute != null) currentStack.dropLast(1) else currentStack
    val detailHasBack = if (sidebarShowsYou) {
        detailRoute is AppRoute.Language || detailRoute is AppRoute.ThemeLibrary
    } else {
        effectiveDetailStack.size > 1
    }

    SideEffect {
        val requestBarShown = !isFullScreenArtifact && (
            (showsDockedSidebar && !sidebarShowsYou) ||
                showsPrimaryInDetail ||
                (showMediumDrawer && hasDetailRoute)
            )
        onRequestBarVisibleChanged(requestBarShown)
    }

    val closeYouFlow: () -> Unit = remember(section, currentStack, onReplaceStack, onClearStack) {
        {
            val youIndex = currentStack.indexOfLast { it is AppRoute.You }
            if (youIndex >= 0) {
                onReplaceStack(section, currentStack.take(youIndex))
            } else {
                onClearStack()
            }
        }
    }

    val selectSectionFromSidebar: (AppSection) -> Unit = remember(
        section,
        onSelectSection,
        onReplaceStack,
        workbenchState,
        mode,
    ) {
        { targetSection ->
            if (targetSection == section) {
                onReplaceStack(targetSection, emptyList())
            } else {
                onSelectSection(targetSection)
            }
            workbenchState.closeSidebarIfMedium(mode)
        }
    }

    val navigateFromSidebar: (AppRoute) -> Unit = remember(
        section,
        currentStack,
        sidebarShowsYou,
        onReplaceStack,
        workbenchState,
        mode,
    ) {
        { route ->
            val targetSection = if (sidebarShowsYou || route is AppRoute.You || route is AppRoute.NewSession) {
                section
            } else {
                AppSection.Sessions
            }
            val baseStack = if (targetSection == section) currentStack else emptyList()
            val nextStack = resolveTabletSidebarNavigationStack(
                currentStack = baseStack,
                route = route,
                sidebarShowsYou = sidebarShowsYou,
            )
            onReplaceStack(targetSection, nextStack)
            workbenchState.closeSidebarIfMedium(mode)
        }
    }

    val openNewSession: () -> Unit = remember(onNavigate, hostFilter) {
        { onNavigate(AppRoute.NewSession(NewSessionTarget(hostId = hostFilter))) }
    }

    fun cycleActiveSession(step: Int) {
        val scopedHosts = if (hostFilter != null) {
            hosts.filter { it.id == hostFilter }.ifEmpty { hosts }
        } else {
            hosts
        }
        val recentRefs = scopedHosts.flatMap { h ->
            h.state.value.visibleSessions.map { s ->
                SessionRef(h.id, s.id) to maxOf(s.updatedAt, s.createdAt)
            }
        }
            .sortedByDescending { it.second }
            .map { it.first }
        if (recentRefs.isEmpty()) return
        val currentIdx = activeSessionRef?.let { ref -> recentRefs.indexOf(ref) } ?: -1
        val targetIdx = if (currentIdx < 0) {
            0
        } else {
            ((currentIdx + step) % recentRefs.size + recentRefs.size) % recentRefs.size
        }
        val target = recentRefs[targetIdx]
        if (target != activeSessionRef) {
            onNavigate(AppRoute.Session(target))
        }
    }

    val openNewSessionFromSidebar: () -> Unit = remember(openNewSession, workbenchState, mode) {
        {
            workbenchState.closeSidebarIfMedium(mode)
            openNewSession()
        }
    }

    // Intercept system back for tablet overlays (lowest to highest priority).
    BackHandler(enabled = mode == TabletLayoutMode.Medium && workbenchState.isOpen && column3Context !is TabletColumn3Context.None) {
        workbenchState.close()
    }
    BackHandler(enabled = showMediumDrawer) {
        workbenchState.sidebarOpenMedium = false
    }
    BackHandler(enabled = workbenchState.shortcutsSheetOpen) {
        workbenchState.closeShortcuts()
    }

    val shortcutHandlers = remember(
        openNewSession,
        onNavigate,
        onBack,
        workbenchState,
        mode,
        activeSessionRef,
        sessionActionBridge,
        hosts,
        hostFilter,
    ) {
        TabletKeyboardShortcutHandlers(
            newSession = openNewSession,
            search = { onNavigate(AppRoute.Search) },
            openYou = {
                if (canDockTwoColumns(mode)) {
                    workbenchState.setSidebarOpen(mode, true)
                }
                onNavigate(AppRoute.You)
            },
            goBack = onBack,
            closeOrLeave = {
                when {
                    workbenchState.shortcutsSheetOpen -> workbenchState.closeShortcuts()
                    mode == TabletLayoutMode.Medium && workbenchState.sidebarOpenMedium -> workbenchState.sidebarOpenMedium = false
                    workbenchState.isOpen -> workbenchState.close()
                    else -> onBack()
                }
            },
            previousSession = { cycleActiveSession(-1) },
            nextSession = { cycleActiveSession(1) },
            stopActiveSession = {
                if (workbenchState.shortcutsSheetOpen) {
                    workbenchState.closeShortcuts()
                } else {
                    sessionActionBridge.stopTurn?.invoke()
                }
            },
            findInSession = { sessionActionBridge.openFind?.invoke() },
            jumpToMessage = { sessionActionBridge.openOutline?.invoke() },
            toggleSideChat = { sessionActionBridge.openSideChat?.invoke() },
            toggleTerminal = {
                if (activeSessionRef != null) {
                    if (workbenchState.isOpen && workbenchState.selectedPanel == SessionPanelKind.Terminal) {
                        workbenchState.close()
                    } else {
                        workbenchState.open(SessionPanelKind.Terminal)
                    }
                }
            },
            newTerminal = {
                if (activeSessionRef != null) {
                    workbenchState.open(SessionPanelKind.Terminal)
                }
            },
        )
    }

    Box(modifier = Modifier.fillMaxSize()) {
        TabletAdaptiveShell(
            availableWidth = availableWidth,
            selectedSection = section,
            hasDetailRoute = hasDetailRoute,
            detailHasBack = detailHasBack,
            onSelectSection = selectSectionFromSidebar,
            onNewSession = openNewSession,
            isFullScreenArtifact = isFullScreenArtifact,
            showingYouSidebar = showingYouSidebar,
            column3Context = column3Context,
            workbenchState = workbenchState,
            workbenchAttention = (column3Context as? TabletColumn3Context.Session)?.waitingRequestCount?.let { it > 0 } == true,
            shortcutHandlers = shortcutHandlers,
            onSideChat = { sessionActionBridge.openSideChat?.invoke() },
            onOutline = { sessionActionBridge.openOutline?.invoke() },
            onFindInSession = { sessionActionBridge.openFind?.invoke() },
            onSessionInfo = { sessionActionBridge.openSessionInfo?.invoke() },
            sidebarRequestBar = {
                FloatingRequestBar(app = app, visible = true)
            },
            sidebarContent = {
                if (sidebarShowsYou) {
                    YouScreen(
                        app = app,
                        activity = activity,
                        onBack = closeYouFlow,
                        onNavigate = navigateFromSidebar,
                    )
                } else {
                    TabletSidebarPane(
                        app = app,
                        selectedSection = section,
                        hosts = hosts,
                        profile = profile,
                        saveableStateHolder = saveableStateHolder,
                        onSelectSection = selectSectionFromSidebar,
                        onNewSession = openNewSessionFromSidebar,
                        onNavigate = navigateFromSidebar,
                    )
                }
            },
            primaryDetailContent = {
                TabletPrimarySectionPane(
                    app = app,
                    section = section,
                    hosts = hosts,
                    profile = profile,
                    saveableStateHolder = saveableStateHolder,
                    stateKeyPrefix = "tablet_primary",
                    showsDockedSidebar = showsDockedSidebar,
                    showRequestBar = !showsDockedSidebar,
                    onNewSession = openNewSession,
                    onNavigate = onNavigate,
                )
            },
            detailContent = {
                when (detailRoute) {
                    null -> Unit
                    is AppRoute.You -> if (showsDockedSidebar) {
                        YouSubPageScreen(
                            app = app,
                            activity = activity,
                            page = YouSubPage.Account,
                            onBack = closeYouFlow,
                            onNavigate = onNavigate,
                        )
                    } else {
                        YouScreen(
                            app = app,
                            activity = activity,
                            onBack = onBack,
                            onNavigate = onNavigate,
                        )
                    }
                    else -> RouteDispatcher(
                        app = app,
                        route = detailRoute,
                        activity = activity,
                        onBack = onBack,
                        onNavigate = onNavigate,
                    )
                }
            },
            workbenchGridContent = { ref, onOpenPanel ->
                val host = app.hostById(ref.hostId)
                if (host != null) {
                    val summary = host.sessionSummary(ref.sessionId)
                    val title = summary?.title?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Session")
                    SessionWorkbenchContent(
                        app = app,
                        host = host,
                        sessionRef = ref,
                        title = title,
                        showHeader = false,
                        onSelectPanel = { panel ->
                            when (panel) {
                                is WorkbenchPanel.PluginPanel -> workbenchState.openPluginPanel(panel.panelId)
                                else -> panel.toSessionPanelKind()?.let(onOpenPanel)
                            }
                        },
                        onSelectAction = { action -> dispatchWorkbenchSessionAction(action, sessionActionBridge) },
                        onOpenMarketplace = { onNavigate(AppRoute.Marketplace(host.id)) },
                        onClose = { workbenchState.close() },
                        modifier = Modifier.fillMaxSize(),
                    )
                }
            },
            workbenchPanelContent = { ref, panelKind ->
                val host = app.hostById(ref.hostId)
                if (host != null) {
                    val hostUi by host.state.collectAsState()
                    val summary = host.sessionSummary(ref.sessionId)
                    val sessionModel = remember(host.id, ref.sessionId) { host.sessionModel(ref.sessionId) }
                    val sessionUi by sessionModel.state.collectAsState()
                    val projectPath = summary?.folder
                        ?: sessionUi.sessionView?.projectPath
                        ?: hostUi.projects.firstOrNull()?.path
                        ?: ""
                    val backToGrid = { workbenchState.backToGrid() }
                    when (panelKind) {
                        SessionPanelKind.Files -> FilesPanelScreen(
                            app = app,
                            host = host,
                            projectPath = projectPath,
                            onBack = backToGrid,
                            onNavigate = onNavigate,
                            sessionRef = ref,
                            embedded = true,
                        )
                        SessionPanelKind.Changes -> ChangesPanelScreen(
                            app = app,
                            host = host,
                            projectPath = projectPath,
                            onBack = backToGrid,
                            onNavigate = onNavigate,
                            sessionRef = ref,
                            embedded = true,
                        )
                        SessionPanelKind.Terminal -> SurfacesPanelScreen(
                            app = app,
                            host = host,
                            sessionRef = ref,
                            onBack = backToGrid,
                            initialFocus = SurfaceInitialFocus.Terminal,
                            embedded = true,
                        )
                        SessionPanelKind.Browser -> BrowserLiveScreen(
                            app = app,
                            host = host,
                            sessionRef = ref,
                            onBack = backToGrid,
                            embedded = true,
                        )
                        SessionPanelKind.Devices -> SurfacesPanelScreen(
                            app = app,
                            host = host,
                            sessionRef = ref,
                            onBack = backToGrid,
                            initialFocus = SurfaceInitialFocus.Device,
                            embedded = true,
                        )
                        SessionPanelKind.Computer -> ComputerLiveScreen(
                            app = app,
                            host = host,
                            sessionRef = ref,
                            onBack = backToGrid,
                            embedded = true,
                        )
                        SessionPanelKind.Board -> BoardPanelScreen(
                            app = app,
                            host = host,
                            sessionRef = ref,
                            onBack = backToGrid,
                            onNavigate = onNavigate,
                            embedded = true,
                        )
                        SessionPanelKind.SubSessions -> SubSessionsPanelScreen(
                            app = app,
                            host = host,
                            sessionRef = ref,
                            onBack = backToGrid,
                            onNavigate = onNavigate,
                            embedded = true,
                        )
                        SessionPanelKind.Requests -> ModelRequestsPanelScreen(
                            app = app,
                            host = host,
                            sessionRef = ref,
                            onBack = backToGrid,
                            embedded = true,
                        )
                        SessionPanelKind.Artifacts -> SessionWorkbenchArtifactsPane(
                            app = app,
                            host = host,
                            sessionRef = ref,
                            projectPath = projectPath,
                            onBack = backToGrid,
                            onNavigate = onNavigate,
                            embedded = true,
                        )
                        SessionPanelKind.Swarm -> SwarmPanelScreen(
                            app = app,
                            host = host,
                            sessionRef = ref,
                            onBack = backToGrid,
                            onNavigate = onNavigate,
                            embedded = true,
                        )
                    }
                }
            },
            workbenchPluginPanelContent = { ref, panelId ->
                val host = app.hostById(ref.hostId)
                if (host != null) {
                    val hostUi by host.state.collectAsState()
                    val summary = host.sessionSummary(ref.sessionId)
                    val sessionModel = remember(host.id, ref.sessionId) { host.sessionModel(ref.sessionId) }
                    val sessionUi by sessionModel.state.collectAsState()
                    val projectPath = summary?.folder
                        ?: sessionUi.sessionView?.projectPath
                        ?: hostUi.projects.firstOrNull()?.path
                        ?: ""
                    val backToGrid = { workbenchState.backToGrid() }
                    PluginPanelScreen(
                        app = app,
                        host = host,
                        panelId = panelId,
                        onBack = backToGrid,
                        sessionRef = ref,
                        projectPath = projectPath,
                        onOpenPluginSettings = { pid -> onNavigate(AppRoute.PluginHome(host.id, pid)) },
                        onRemovedFromWorkbench = backToGrid,
                        embedded = true,
                    )
                }
            },
            botColumnContent = { hostId, botId, tab ->
                val host = app.hostById(hostId)
                if (host != null) {
                    BotPanelScreen(
                        app = app,
                        host = host,
                        botId = botId,
                        section = tab,
                        onNavigate = onNavigate,
                        onBack = { workbenchState.close() },
                        embedded = true,
                    )
                }
            },
            overviewDetailContent = { sel ->
                OverviewDetailScreen(
                    app = app,
                    hostId = sel.hostId,
                    parentId = sel.parentId,
                    onBack = { workbenchState.close() },
                    onNavigate = onNavigate,
                    embedded = true,
                )
            },
        )

        // Centered responsive New Session modal sheet on tablets and split-screen windows.
        if (newSessionRoute != null) {
            ModalBottomSheet(
                onDismissRequest = onBack,
                sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
                sheetMaxWidth = TABLET_NEW_SESSION_SHEET_MAX_WIDTH,
                containerColor = colors.app,
            ) {
                BoxWithConstraints(modifier = Modifier.fillMaxWidth()) {
                    val sheetHeight = if (maxHeight.value.isFinite()) {
                        (maxHeight * 0.88f).coerceAtMost(680.dp)
                    } else {
                        680.dp
                    }
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(sheetHeight),
                    ) {
                        NewSessionScreen(
                            app = app,
                            target = newSessionRoute.target,
                            onBack = onBack,
                            onNavigate = { next ->
                                onBack()
                                onNavigate(next)
                            },
                        )
                    }
                }
            }
        }
    }
}

/**
 * Unified single-column tablet sidebar (docked on >= 820dp tablets and slide-over drawer on
 * 600..<820dp foldables): compact top bar (`Avatar`, `ComputerScope`, `Overview`, `Search`, `+`)
 * above the 4 horizontal primary section rows and the greeting-free Bots/Projects tree.
 */
@Composable
private fun TabletSidebarPane(
    app: AppModel,
    selectedSection: AppSection,
    hosts: List<HostModel>,
    profile: AccountProfile?,
    saveableStateHolder: SaveableStateHolder,
    onSelectSection: (AppSection) -> Unit,
    onNewSession: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val colors = Palette.colors
    val hazeState = rememberKettuHazeState()
    var scrolled by remember { mutableStateOf(false) }
    val scrollReporter = remember { { next: Boolean -> if (scrolled != next) scrolled = next } }
    val statusBarTop = rememberTopSafeInsetDp()
    val topOverlayPadding = statusBarTop + PHONE_TOP_BAR_HEIGHT_DP.dp

    CompositionLocalProvider(
        LocalKettuHazeState provides hazeState,
        LocalTopBarOverlayPadding provides topOverlayPadding,
        LocalTopBarScrollReporter provides scrollReporter,
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(colors.app),
        ) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .kettuHazeSource(hazeState),
            ) {
                ThemeBackgroundLayer(
                    region = KettuThemeBackgroundRegion.SIDEBAR,
                    fallbackRegion = KettuThemeBackgroundRegion.WINDOW,
                )
                saveableStateHolder.SaveableStateProvider("tablet_sidebar:sessions") {
                    HomeScreen(
                        app = app,
                        onNavigate = onNavigate,
                        hideGreeting = true,
                        transparentBackground = true,
                        topHeaderContent = {
                            TabletSidebarSectionRows(
                                selectedSection = selectedSection,
                                onSelectSection = onSelectSection,
                            )
                        },
                    )
                }
            }
            Box(
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .fillMaxWidth(),
            ) {
                PhoneTopBarGlassVeil(
                    scrolled = { scrolled },
                    modifier = Modifier.matchParentSize(),
                )
                TabletSidebarTopBar(
                    app = app,
                    hosts = hosts,
                    profile = profile,
                    onOpenYou = { onNavigate(AppRoute.You) },
                    onOpenOverview = { onNavigate(AppRoute.Overview) },
                    onOpenSearch = { onNavigate(AppRoute.Search) },
                    onNewSession = onNewSession,
                    onNavigate = onNavigate,
                )
            }
        }
    }
}

@Composable
private fun TabletSidebarTopBar(
    app: AppModel,
    hosts: List<HostModel>,
    profile: AccountProfile?,
    onOpenYou: () -> Unit,
    onOpenOverview: () -> Unit,
    onOpenSearch: () -> Unit,
    onNewSession: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .topSafeInsetPadding()
            .height(PHONE_TOP_BAR_HEIGHT_DP.dp)
            .padding(horizontal = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        UserAvatarButton(
            profile = profile,
            onClick = onOpenYou,
            visualSize = 34.dp,
            touchSize = 38.dp,
        )
        Box(
            modifier = Modifier.weight(1f),
            contentAlignment = Alignment.CenterStart,
        ) {
            ComputerScopeCapsule(
                app = app,
                onNavigate = onNavigate,
            )
        }
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            OverviewGlassActionButton(
                app = app,
                hosts = hosts,
                onClick = onOpenOverview,
                visualSize = 34.dp,
                touchSize = 36.dp,
                iconSize = 17.dp,
            )
            KettuGlassIconButton(
                icon = KettuIcon.Search,
                contentDescription = KettuStrings.t("Search"),
                onClick = onOpenSearch,
                visualSize = 34.dp,
                touchSize = 36.dp,
                iconSize = 17.dp,
            )
            KettuGlassIconButton(
                icon = KettuIcon.Plus,
                contentDescription = KettuStrings.t("New session"),
                onClick = onNewSession,
                visualSize = 34.dp,
                touchSize = 36.dp,
                iconSize = 17.dp,
            )
        }
    }
}

/**
 * Primary tab surface hosted in Column 2 when no detail route is open:
 * - Beside the docked sidebar (`Artifacts` / `Routines` / `Usage` on >= 820dp): minimalist top bar
 *   with leading Sidebar toggle and section-only trailing action (no duplicate Avatar/Computer/Search).
 * - Without docked sidebar (`Medium` 600..<820dp foldables or collapsed sidebar): full-width top bar
 *   with leading Sidebar toggle, Avatar, ComputerScope, section action, Search, `+`, and RequestBar.
 * Each mount owns an isolated [HazeState] so animated sidebar/detail transitions never share blur state.
 */
@Composable
private fun TabletPrimarySectionPane(
    app: AppModel,
    section: AppSection,
    hosts: List<HostModel>,
    profile: AccountProfile?,
    saveableStateHolder: SaveableStateHolder,
    stateKeyPrefix: String,
    showsDockedSidebar: Boolean,
    showRequestBar: Boolean,
    onNewSession: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val colors = Palette.colors
    val hazeState = rememberKettuHazeState()
    val usageRefresh = remember { TopBarRefreshActionState() }
    val topBarScrolledBySection = remember { mutableStateMapOf<AppSection, Boolean>() }
    val scrollReportersBySection = remember(topBarScrolledBySection) {
        AppSection.entries.associateWith { targetSection ->
            { scrolled: Boolean ->
                if (topBarScrolledBySection[targetSection] != scrolled) {
                    topBarScrolledBySection[targetSection] = scrolled
                }
            }
        }
    }
    val statusBarTop = rememberTopSafeInsetDp()
    val topOverlayPadding = statusBarTop + PHONE_TOP_BAR_HEIGHT_DP.dp

    CompositionLocalProvider(
        LocalKettuHazeState provides hazeState,
        LocalTopBarOverlayPadding provides topOverlayPadding,
        LocalTopBarScrollReporter provides scrollReportersBySection.getValue(section),
        LocalUsageTopBarRefreshState provides usageRefresh,
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(colors.app),
        ) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .kettuHazeSource(hazeState),
            ) {
                saveableStateHolder.SaveableStateProvider("$stateKeyPrefix:${section.name}") {
                    PrimarySectionContent(
                        section = section,
                        app = app,
                        onNavigate = onNavigate,
                    )
                }
            }
            Box(
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .fillMaxWidth(),
            ) {
                PhoneTopBarGlassVeil(
                    scrolled = { topBarScrolledBySection[section] == true },
                    modifier = Modifier.matchParentSize(),
                )
                TabletPrimaryTopBar(
                    app = app,
                    section = section,
                    hosts = hosts,
                    profile = profile,
                    showsDockedSidebar = showsDockedSidebar,
                    onOpenYou = { onNavigate(AppRoute.You) },
                    onOpenOverview = { onNavigate(AppRoute.Overview) },
                    onOpenSearch = { onNavigate(AppRoute.Search) },
                    onNewSession = onNewSession,
                    onNavigate = onNavigate,
                )
            }
            if (showRequestBar) {
                Box(
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .fillMaxWidth()
                        .bottomSafeInsetPadding(minBottomWhenNoNavBar = 10.dp)
                        .padding(horizontal = 16.dp, vertical = 4.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    FloatingRequestBar(
                        app = app,
                        visible = true,
                        modifier = Modifier.widthIn(max = 560.dp),
                    )
                }
            }
        }
    }
}

@Composable
private fun TabletPrimaryTopBar(
    app: AppModel,
    section: AppSection,
    hosts: List<HostModel>,
    profile: AccountProfile?,
    showsDockedSidebar: Boolean,
    onOpenYou: () -> Unit,
    onOpenOverview: () -> Unit,
    onOpenSearch: () -> Unit,
    onNewSession: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val sidebarToggle = LocalTabletSidebarToggle.current
    val sidebarOpen = LocalTabletSidebarOpen.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .topSafeInsetPadding()
            .height(PHONE_TOP_BAR_HEIGHT_DP.dp)
            .padding(horizontal = 11.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        if (sidebarToggle != null) {
            TabletSidebarToggleButton(
                isOpen = sidebarOpen,
                onClick = sidebarToggle,
            )
        }

        if (!showsDockedSidebar) {
            UserAvatarButton(
                profile = profile,
                onClick = onOpenYou,
                visualSize = 36.dp,
                touchSize = 42.dp,
            )
            Box(
                modifier = Modifier.weight(1f),
                contentAlignment = Alignment.CenterStart,
            ) {
                ComputerScopeCapsule(
                    app = app,
                    onNavigate = onNavigate,
                )
            }
        } else {
            Spacer(Modifier.weight(1f))
        }

        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            when (section) {
                AppSection.Sessions -> if (!showsDockedSidebar) {
                    OverviewGlassActionButton(
                        app = app,
                        hosts = hosts,
                        onClick = onOpenOverview,
                    )
                }
                AppSection.Routines -> KettuGlassIconButton(
                    icon = KettuIcon.Plus,
                    contentDescription = KettuStrings.t("New routine"),
                    onClick = { onNavigate(AppRoute.NewRoutine(app.state.value.hostFilter)) },
                    iconSize = 18.dp,
                )
                AppSection.Usage -> {
                    val usageRefresh = LocalUsageTopBarRefreshState.current
                    KettuGlassIconButton(
                        icon = KettuIcon.Refresh,
                        contentDescription = KettuStrings.t("Refresh"),
                        onClick = { usageRefresh?.onRefresh?.invoke() },
                        enabled = usageRefresh?.enabled == true,
                        loading = usageRefresh?.busy == true,
                        iconSize = 18.dp,
                    )
                }
                AppSection.Artifacts -> Unit
            }
            if (!showsDockedSidebar) {
                KettuGlassIconButton(
                    icon = KettuIcon.Search,
                    contentDescription = KettuStrings.t("Search"),
                    onClick = onOpenSearch,
                    iconSize = 18.dp,
                )
                KettuGlassIconButton(
                    icon = KettuIcon.Plus,
                    contentDescription = KettuStrings.t("New session"),
                    onClick = onNewSession,
                    iconSize = 18.dp,
                )
            }
        }
    }
}

private fun dispatchWorkbenchSessionAction(
    action: WorkbenchSessionAction,
    bridge: SessionActionBridge?,
) {
    when (action) {
        WorkbenchSessionAction.SideChat -> bridge?.openSideChat?.invoke()
        WorkbenchSessionAction.Outline -> bridge?.openOutline?.invoke()
        WorkbenchSessionAction.FindInSession -> bridge?.openFind?.invoke()
        WorkbenchSessionAction.SessionInfo -> bridge?.openSessionInfo?.invoke()
    }
}

private fun navigateFromWorkbenchPanel(
    panel: WorkbenchPanel,
    hostId: String,
    sessionRef: SessionRef,
    projectPath: String,
    onNavigate: (AppRoute) -> Unit,
) {
    when (panel) {
        WorkbenchPanel.Swarm -> onNavigate(AppRoute.SessionPanel(sessionRef, SessionPanelKind.Swarm))
        WorkbenchPanel.Files -> onNavigate(AppRoute.SessionPanel(sessionRef, SessionPanelKind.Files))
        WorkbenchPanel.Changes -> onNavigate(AppRoute.SessionPanel(sessionRef, SessionPanelKind.Changes))
        WorkbenchPanel.Terminal -> onNavigate(AppRoute.SessionPanel(sessionRef, SessionPanelKind.Terminal))
        WorkbenchPanel.Browser -> onNavigate(AppRoute.SessionPanel(sessionRef, SessionPanelKind.Browser))
        WorkbenchPanel.Devices -> onNavigate(AppRoute.SessionPanel(sessionRef, SessionPanelKind.Devices))
        WorkbenchPanel.Computer -> onNavigate(AppRoute.SessionPanel(sessionRef, SessionPanelKind.Computer))
        WorkbenchPanel.Board -> onNavigate(AppRoute.SessionPanel(sessionRef, SessionPanelKind.Board))
        WorkbenchPanel.SubSessions -> onNavigate(AppRoute.SessionPanel(sessionRef, SessionPanelKind.SubSessions))
        WorkbenchPanel.Requests -> onNavigate(AppRoute.SessionPanel(sessionRef, SessionPanelKind.Requests))
        WorkbenchPanel.Artifacts -> onNavigate(AppRoute.SessionPanel(sessionRef, SessionPanelKind.Artifacts))
        is WorkbenchPanel.PluginPanel -> onNavigate(
            AppRoute.PluginPanel(
                hostId = hostId,
                pluginId = panel.panelId.pluginId,
                viewId = panel.panelId.viewId,
                sessionId = sessionRef.sessionId,
                projectPath = projectPath,
            ),
        )
    }
}

// ============================================================================
// 主内容区与全量路由分发
// ============================================================================

@Composable
private fun PrimarySectionContent(
    section: AppSection,
    app: AppModel,
    onNavigate: (AppRoute) -> Unit,
) {
    when (section) {
        AppSection.Sessions -> HomeScreen(app = app, onNavigate = onNavigate)
        AppSection.Artifacts,
        AppSection.Routines,
        AppSection.Usage -> SecondaryTabPlaceholder(
            section = section,
            app = app,
            onNavigate = onNavigate,
        )
    }
}

@Composable
private fun SessionRouteWithWorkbenchHost(
    app: AppModel,
    host: HostModel,
    sessionRef: SessionRef,
    routineRun: cn.sparkon.tutti.app.RoutineRunRef? = null,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val tabletWorkbench = LocalTabletWorkbenchState.current
    val actionBridge = LocalSessionActionBridge.current
    var phoneWorkbenchOpen by remember(sessionRef) { mutableStateOf(false) }

    val openSwarm: () -> Unit = remember(tabletWorkbench, sessionRef, onNavigate) {
        {
            if (tabletWorkbench != null) {
                tabletWorkbench.open(SessionPanelKind.Swarm)
            } else {
                onNavigate(AppRoute.SessionPanel(sessionRef, SessionPanelKind.Swarm))
            }
        }
    }

    ProvideThreadRefs(app = app, host = host, onNavigate = onNavigate) {
        SessionScreen(
            app = app,
            host = host,
            sessionRef = sessionRef,
            routineRun = routineRun,
            onBack = onBack,
            onNavigate = onNavigate,
            onOpenWorkbench = {
                if (tabletWorkbench != null) {
                    tabletWorkbench.toggle()
                } else {
                    phoneWorkbenchOpen = true
                }
            },
            onOpenSwarm = openSwarm,
        )
    }

    if (phoneWorkbenchOpen && tabletWorkbench == null) {
        val hostUi by host.state.collectAsState()
        val summary = host.sessionSummary(sessionRef.sessionId)
        val sessionModel = remember(host.id, sessionRef.sessionId) { host.sessionModel(sessionRef.sessionId) }
        val sessionUi by sessionModel.state.collectAsState()
        val projectPath = summary?.folder
            ?: sessionUi.sessionView?.projectPath
            ?: hostUi.projects.firstOrNull()?.path
            ?: ""
        val sheetTitle = summary?.title?.takeIf { it.isNotBlank() }
            ?: routineRun?.routineName?.takeIf { it.isNotBlank() }
            ?: KettuStrings.t("Workbench")
        SessionWorkbenchSheet(
            app = app,
            host = host,
            sessionRef = sessionRef,
            title = sheetTitle,
            onSelectPanel = { panel ->
                navigateFromWorkbenchPanel(
                    panel = panel,
                    hostId = host.id,
                    sessionRef = sessionRef,
                    projectPath = projectPath,
                    onNavigate = onNavigate,
                )
            },
            onSelectAction = { action -> dispatchWorkbenchSessionAction(action, actionBridge) },
            onOpenMarketplace = { onNavigate(AppRoute.Marketplace(host.id)) },
            onDismiss = { phoneWorkbenchOpen = false },
        )
    }
}

@Composable
private fun RouteDispatcher(
    app: AppModel,
    route: AppRoute,
    activity: AppCompatActivity,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val hosts by app.state.collectSliceAsState { it.hosts }
    fun resolveHost(hostId: String): HostModel? =
        hosts.firstOrNull { it.id == hostId } ?: app.hostById(hostId)

    when (route) {
        is AppRoute.Session -> {
            val host = resolveHost(route.ref.hostId)
            if (host != null) {
                SessionRouteWithWorkbenchHost(
                    app = app,
                    host = host,
                    sessionRef = route.ref,
                    onBack = onBack,
                    onNavigate = onNavigate,
                )
            } else {
                MissingHostFallback(onBack = onBack)
            }
        }
        is AppRoute.RoutineRun -> {
            val host = resolveHost(route.runRef.hostId)
            if (host != null) {
                SessionRouteWithWorkbenchHost(
                    app = app,
                    host = host,
                    sessionRef = SessionRef(route.runRef.hostId, route.runRef.sessionId),
                    routineRun = route.runRef,
                    onBack = onBack,
                    onNavigate = onNavigate,
                )
            } else {
                MissingHostFallback(onBack = onBack)
            }
        }
        is AppRoute.Search -> SearchScreen(
            app = app,
            onBack = onBack,
            onNavigate = onNavigate,
        )
        is AppRoute.Overview -> OverviewScreen(
            app = app,
            onBack = onBack,
            onNavigate = onNavigate,
        )
        is AppRoute.OverviewDetail -> OverviewDetailScreen(
            app = app,
            hostId = route.hostId,
            parentId = route.parentId,
            onBack = onBack,
            onNavigate = onNavigate,
        )
        is AppRoute.NewSession -> NewSessionScreen(
            app = app,
            target = route.target,
            onBack = onBack,
            onNavigate = onNavigate,
        )
        else -> SecondaryRouteHost(
            app = app,
            route = route,
            activity = activity,
            onBack = onBack,
            onNavigate = onNavigate,
        )
    }
}

@Composable
private fun MissingHostFallback(onBack: () -> Unit) {
    val colors = Palette.colors
    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        SecondaryTopBar(title = KettuStrings.t("Session"), onBack = onBack)
        Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            Text(
                text = KettuStrings.t("Computer is no longer paired"),
                style = KettuType.body,
                color = colors.ink3,
            )
        }
    }
}

// ============================================================================
// 崩溃报告横幅与生物识别锁屏遮罩
// ============================================================================

@Composable
private fun CrashReportBanner(
    onSend: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    KettuCard(
        modifier = Modifier
            .widthIn(max = 520.dp)
            .fillMaxWidth()
            .padding(horizontal = 16.dp),
        borderColor = colors.warning,
        padding = PaddingValues(horizontal = 14.dp, vertical = 10.dp),
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            KettuIconView(icon = KettuIcon.AlertCircle, size = 18.dp, tint = colors.warning)
            SelectionContainer(modifier = Modifier.weight(1f)) {
                Column {
                    Text(
                        text = KettuStrings.t("Kettu closed unexpectedly last time"),
                        style = KettuType.buttonSmall.copy(fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                    )
                    Text(
                        text = KettuStrings.t("Send the diagnostic log to help fix it."),
                        style = KettuType.tag,
                        color = colors.ink3,
                    )
                }
            }
            KettuButton(
                text = KettuStrings.t("Report"),
                compact = true,
                onClick = onSend,
            )
            Box(
                modifier = Modifier
                    .size(26.dp)
                    .clip(CircleShape)
                    .clickable(onClick = onDismiss),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(icon = KettuIcon.Close, size = 14.dp, tint = colors.faint)
            }
        }
    }
}
