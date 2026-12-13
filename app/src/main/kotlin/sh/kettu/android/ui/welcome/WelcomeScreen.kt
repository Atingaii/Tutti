package cn.sparkon.tutti.ui.welcome

import android.Manifest
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.appcompat.app.AppCompatActivity
import androidx.browser.customtabs.CustomTabsIntent
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import cn.sparkon.tutti.BuildConfig
import cn.sparkon.tutti.R
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.system.KettuAppIcon
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuBrandIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuSerifFont
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.ConnectionStatusDot
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.hosts.AccountPairingModalContent
import cn.sparkon.tutti.ui.hosts.PairingScreen
import cn.sparkon.tutti.ui.hosts.describeAccountPairFailure
import cn.sparkon.tutti.ui.hosts.describePairingCodeRoute
import cn.sparkon.tutti.ui.hosts.offlineStatus
import cn.sparkon.tutti.ui.hosts.ownRelayLinkInPairingHint
import cn.sparkon.tutti.ui.hosts.remoteOffNote
import sh.kettu.kit.account.AccountClient
import sh.kettu.kit.account.AccountStatus
import sh.kettu.kit.account.SignInFailure
import sh.kettu.kit.remote.AccountComputer
import sh.kettu.kit.remote.AccountHost
import sh.kettu.kit.remote.OwnRelay
import sh.kettu.kit.remote.PairingCode
import sh.kettu.kit.remote.ShortPairingCode

/** 首次引导四步流程（1:1 对齐 iOS Onboarding 视觉与动效）。 */
private enum class WelcomeStep {
    /** 第 1 步：品牌纸雪景欢迎页 + 语言切换 + 登录 / 本地模式入口。 */
    Welcome,

    /** 第 2 步：账号登录后的电脑发现与桌面安装引导。 */
    Computers,

    /** 第 3 步：通知权限申请与锁屏快捷提醒开关。 */
    Notifications,

    /** 第 4 步：本地配对链接/扫码接入或配对完成确认。 */
    PairOrDone,
}

/**
 * The steps left last time, short of notifications, which need the computers paired then; the
 * account's steps only while it is still signed in.
 */
private fun restoredSteps(saved: List<String>, status: AccountStatus): List<WelcomeStep> {
    val kept = saved
        .map { name -> WelcomeStep.entries.firstOrNull { it.name == name } ?: return listOf(WelcomeStep.Welcome) }
        .takeWhile { it != WelcomeStep.Notifications }
    if (kept.size < 2 || kept.first() != WelcomeStep.Welcome) return listOf(WelcomeStep.Welcome)
    if (WelcomeStep.Computers in kept && status !is AccountStatus.SignedIn) return listOf(WelcomeStep.Welcome)
    return kept
}

private val EaseOutQuint = CubicBezierEasing(0.22f, 1f, 0.36f, 1f)

/**
 * Kettu Android 首次引导页（1:1 复刻 iOS WelcomeView + OnboardingStage + OnboardingSteps）。
 * 顶部纸雪景插画展台 + 飘雪与柔和山丘，下方 Source Serif 4 标题、进度胶囊与拇指可达的底部操作区。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun WelcomeScreen(
    app: AppModel,
    activity: AppCompatActivity,
) {
    // 订阅语言版本号，确保右上角语言切换胶囊点击后立刻刷新全屏文案
    val langVersion = LocalLanguageVersion.current
    val _langGuard = langVersion

    val ui by app.state.collectAsState()
    val accountStatus by app.account.status.collectAsState()
    val resumedSignIn by app.resumedSignIn.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()

    var backStack by remember { mutableStateOf(restoredSteps(app.savedOnboardingSteps(), app.account.status.value)) }
    val step = backStack.last()

    var signInError by remember { mutableStateOf<String?>(null) }
    var deviceLimitHit by remember { mutableStateOf(false) }

    // 同账号电脑列表与在线一键配对发现状态
    var accountComputers by remember { mutableStateOf<List<AccountComputer>?>(null) }
    var activeAccountPair by remember { mutableStateOf<AccountHost?>(null) }
    var accountPairError by remember { mutableStateOf<String?>(null) }
    var computersError by remember { mutableStateOf(false) }
    var computersRefreshTick by remember { mutableIntStateOf(0) }

    // 引导页全屏相机扫码器状态（对应 iOS WelcomeView 的 .fullScreenCover(item: $pairing)）
    var scannerVisible by remember { mutableStateOf(false) }
    var scannerInitialLink by remember { mutableStateOf<String?>(null) }

    // 通知偏好开关（步骤 3）
    var notifyLive by remember { mutableStateOf(app.notifications.liveUpdatesEnabled) }
    var notifPermissionGranted by remember { mutableStateOf(app.notifications.hasPermission()) }

    // 步骤 4 配对链接输入
    var pairingInput by remember { mutableStateOf("") }
    var pairingError by remember { mutableStateOf<String?>(null) }

    // Each opening is a page of its own, so a link opened over another takes its place.
    var scannerOpens by remember { mutableIntStateOf(0) }

    fun openScanner(initialLink: String? = null) {
        scannerInitialLink = initialLink
        scannerOpens++
        scannerVisible = true
    }

    // Android 13+ 系统通知权限请求启动器
    val notificationPermissionLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestPermission(),
    ) { granted ->
        notifPermissionGranted = granted
        app.notifications.liveUpdatesEnabled = notifyLive
        if (ui.hosts.isNotEmpty()) {
            app.finishWelcome()
        } else {
            backStack = backStack + WelcomeStep.PairOrDone
        }
    }

    fun push(next: WelcomeStep) {
        if (backStack.lastOrNull() != next) {
            backStack = backStack + next
        }
    }

    fun pop() {
        if (backStack.size > 1) {
            backStack = backStack.dropLast(1)
        }
    }

    BackHandler(enabled = scannerVisible) {
        scannerVisible = false
        scannerInitialLink = null
    }

    BackHandler(enabled = !scannerVisible && backStack.size > 1) {
        pop()
    }

    LaunchedEffect(backStack) {
        app.saveOnboardingSteps(backStack.map { it.name })
    }

    fun signedIn(result: AccountStatus) {
        when (result) {
            is AccountStatus.SignedIn -> {
                app.setLocalMode(false)
                push(WelcomeStep.Computers)
            }
            is AccountStatus.SignedOut -> {
                when (result.failure) {
                    SignInFailure.DEVICE_LIMIT -> deviceLimitHit = true
                    null -> Unit
                    else -> signInError = KettuStrings.t("Couldn't sign in. Please try again.")
                }
            }
            AccountStatus.SigningIn -> Unit
        }
    }

    // A sign-in whose page went away, as when Android ended the app in the browser, ends here.
    LaunchedEffect(resumedSignIn) {
        val result = resumedSignIn ?: return@LaunchedEffect
        app.consumeResumedSignIn()
        if (step == WelcomeStep.Welcome) signedIn(result)
    }

    // A pairing link opens over the step, connecting at once; Back returns to the step.
    LaunchedEffect(ui.openedPairingLink) {
        val link = ui.openedPairingLink ?: return@LaunchedEffect
        app.consumeOpenedPairingLink()
        openScanner(link.code)
    }

    // 步骤 2 自动拉取并轮询账号下的电脑列表及可一键配对的在线主机
    LaunchedEffect(step, accountStatus, computersRefreshTick, ui.hosts.size, scannerVisible) {
        if (step != WelcomeStep.Computers || accountStatus is AccountStatus.SigningIn) return@LaunchedEffect
        if (accountStatus !is AccountStatus.SignedIn) {
            // Signed out since, as when the account ended the sign-in: the account's steps again.
            if (!scannerVisible) backStack = listOf(WelcomeStep.Welcome)
            return@LaunchedEffect
        }
        computersError = false
        while (isActive) {
            val read = app.accountComputers()
            if (read != null) {
                accountComputers = read.rows
                computersError = false
            } else if (accountComputers == null) {
                computersError = true
            }
            // 若暂无电脑，每 4 秒静默轮询一次，与 iOS OnboardingInstall.watch() 一致
            if (accountComputers.isNullOrEmpty()) {
                delay(4_000L)
            } else {
                break
            }
        }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app),
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            // 顶部纸雪景展台（按步骤调整高度比例，步骤切换平滑淡入淡出）
            val stageHeight = when (step) {
                WelcomeStep.Welcome -> 340.dp
                WelcomeStep.Computers -> 220.dp
                WelcomeStep.Notifications -> 236.dp
                WelcomeStep.PairOrDone -> 252.dp
            }
            AnimatedContent(
                targetState = step,
                transitionSpec = {
                    fadeIn(tween(380)) togetherWith fadeOut(tween(220))
                },
                label = "onboardingStage",
            ) { currentStep ->
                OnboardingSnowStage(
                    height = stageHeight,
                    showNearHill = currentStep != WelcomeStep.Notifications,
                ) {
                    when (currentStep) {
                        WelcomeStep.Welcome -> WelcomeStageArt()
                        WelcomeStep.Computers -> ComputersStageArt(
                            hasComputers = !accountComputers.isNullOrEmpty() || ui.hosts.isNotEmpty(),
                        )
                        WelcomeStep.Notifications -> NotificationsStageArt()
                        WelcomeStep.PairOrDone -> PairStageArt(paired = ui.hosts.isNotEmpty())
                    }
                }
            }

            // 下方主体内容区（模糊上浮感动效，与 iOS OnboardingRise 一致）
            AnimatedContent(
                targetState = step,
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth(),
                transitionSpec = {
                    (fadeIn(tween(420, easing = EaseOutQuint)) +
                        slideInVertically(tween(420, easing = EaseOutQuint)) { it / 16 })
                        .togetherWith(fadeOut(tween(160)))
                },
                label = "onboardingContent",
            ) { currentStep ->
                when (currentStep) {
                    WelcomeStep.Welcome -> WelcomeStepOneContent(
                        signingIn = accountStatus is AccountStatus.SigningIn,
                        deviceLimitHit = deviceLimitHit,
                        signInError = signInError,
                        onSignIn = {
                            signInError = null
                            deviceLimitHit = false
                            scope.launch { signedIn(app.signInWithBrowser(activity)) }
                        },
                        onManageDevices = {
                            val url = app.account.page("/account/devices/")
                            runCatching {
                                CustomTabsIntent.Builder().setShowTitle(true).build()
                                    .launchUrl(activity, Uri.parse(url))
                            }
                        },
                        onContinueLocal = {
                            app.setLocalMode(true)
                            push(WelcomeStep.PairOrDone)
                        },
                        onDemoClick = if (BuildConfig.DEBUG) {
                            { app.loadDemoHostIfEmpty() }
                        } else {
                            null
                        },
                    )

                    WelcomeStep.Computers -> WelcomeStepTwoComputers(
                        email = (accountStatus as? AccountStatus.SignedIn)?.account?.profile?.email,
                        computers = accountComputers,
                        failed = computersError,
                        pairError = accountPairError,
                        downloadUrl = app.account.page("/download/"),
                        onRetry = {
                            accountComputers = null
                            computersError = false
                            accountPairError = null
                            computersRefreshTick++
                        },
                        onPairComputer = { host ->
                            accountPairError = null
                            activeAccountPair = host
                        },
                        onOpenPairing = { openScanner() },
                        onContinue = { push(WelcomeStep.Notifications) },
                        onSkip = { app.finishWelcome() },
                    )

                    WelcomeStep.Notifications -> WelcomeStepThreeNotifications(
                        liveOn = notifyLive,
                        onLiveChange = { notifyLive = it },
                        permissionGranted = notifPermissionGranted,
                        onEnableNotifications = {
                            app.notifications.liveUpdatesEnabled = notifyLive
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && !app.notifications.hasPermission()) {
                                notificationPermissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
                            } else {
                                if (ui.hosts.isNotEmpty()) {
                                    app.finishWelcome()
                                } else {
                                    push(WelcomeStep.PairOrDone)
                                }
                            }
                        },
                        onNotNow = {
                            app.notifications.liveUpdatesEnabled = false
                            if (ui.hosts.isNotEmpty()) {
                                app.finishWelcome()
                            } else {
                                push(WelcomeStep.PairOrDone)
                            }
                        },
                    )

                    WelcomeStep.PairOrDone -> WelcomeStepFourPairOrDone(
                        localMode = ui.localMode,
                        pairedCount = ui.hosts.size,
                        pairedNames = ui.hosts.map { it.state.value.name },
                        rawCode = pairingInput,
                        onRawCodeChange = {
                            pairingInput = it
                            pairingError = null
                        },
                        errorText = pairingError,
                        onScanQr = { openScanner() },
                        onPair = {
                            val trimmed = pairingInput.trim()
                            val validLink = PairingCode.parseLink(trimmed) != null || PairingCode.parseFragment(trimmed) != null
                            val validShortCode = ShortPairingCode.normalize(trimmed) != null
                            if (!validLink && !validShortCode) {
                                pairingError = if (OwnRelay.parse(trimmed)?.key != null) {
                                    ownRelayLinkInPairingHint()
                                } else {
                                    KettuStrings.t("Not a valid Kettu pairing code")
                                }
                                return@WelcomeStepFourPairOrDone
                            }
                            pairingError = null
                            // The pairing page connects with it, and can be cancelled there.
                            openScanner(trimmed)
                        },
                        onGetStarted = { app.finishWelcome() },
                    )
                }
            }
        }

        // 左上角玻璃返回按钮（步骤 2+ 且未打开全屏扫码时显示）
        if (backStack.size > 1 && !scannerVisible) {
            Box(
                modifier = Modifier
                    .align(Alignment.TopStart)
                    .statusBarsPadding()
                    .padding(start = 16.dp, top = 8.dp)
                    .size(38.dp)
                    .clip(CircleShape)
                    .background(colors.card.copy(alpha = 0.86f))
                    .border(0.5.dp, colors.line, CircleShape)
                    .clickable(onClick = ::pop),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(icon = KettuIcon.Back, size = 18.dp, tint = colors.ink)
            }
        }

        // 右上角语言即时切换胶囊（步骤 1 显示）
        if (step == WelcomeStep.Welcome && !scannerVisible) {
            WelcomeLanguagePill(
                currentLocale = ui.language,
                onSelect = { app.setLanguage(it) },
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .statusBarsPadding()
                    .padding(end = 16.dp, top = 8.dp),
            )
        }

        // 全屏离线相机扫码配对页（1:1 对齐 iOS WelcomeView 的 .fullScreenCover 扫码体验）
        if (scannerVisible) {
            key(scannerOpens) {
                PairingScreen(
                    app = app,
                    activity = activity,
                    initialLink = scannerInitialLink,
                    onBack = {
                        scannerVisible = false
                        scannerInitialLink = null
                    },
                    onNavigate = {
                        scannerVisible = false
                        scannerInitialLink = null
                    },
                    onPaired = {
                        scannerVisible = false
                        scannerInitialLink = null
                        pairingInput = ""
                        pairingError = null
                        // Added before any way was chosen, it ends the onboarding; on a step its row or page says so.
                        if (step == WelcomeStep.Welcome) app.finishWelcome()
                    },
                )
            }
        }

        // 同账号免扫码 6 位防中间人比对码配对弹窗
        activeAccountPair?.let { targetHost ->
            ModalBottomSheet(
                onDismissRequest = { activeAccountPair = null },
                sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
                containerColor = colors.card,
            ) {
                AccountPairingModalContent(
                    app = app,
                    target = targetHost,
                    accountId = (accountStatus as? AccountStatus.SignedIn)?.account?.profile?.id,
                    onPaired = { known ->
                        activeAccountPair = null
                        accountPairError = null
                        app.showToast(KettuStrings.tf("%@ is added", known.name))
                    },
                    onFailed = { failure ->
                        activeAccountPair = null
                        if (failure != null) {
                            accountPairError = describeAccountPairFailure(targetHost.name, failure)
                        }
                    },
                )
            }
        }
    }
}

/** 纸雪景展台背景：雪蓝天空渐变 + 三层柔和飘雪点阵 + 远近雪丘 + 自定义前景插画。 */
@Composable
private fun OnboardingSnowStage(
    height: Dp,
    showNearHill: Boolean,
    content: @Composable BoxScope.() -> Unit,
) {
    val colors = Palette.colors
    val sky = if (colors.isDark) Color(0xFF1F2A3D) else Color(0xFFE8F0FC)
    val midSky = if (colors.isDark) Color(0xFF1A2230) else Color(0xFFF0F5FD)
    val page = colors.app
    val farHillA = if (colors.isDark) Color(0xFF1B2332) else Color(0xFFF2F6FD)
    val farHillB = if (colors.isDark) Color(0xFF171D28) else Color(0xFFF6F9FE)

    Box(
        modifier = Modifier
            .fillMaxWidth()
            .height(height)
            .background(
                Brush.verticalGradient(
                    0f to sky,
                    0.7f to midSky,
                    1f to page,
                ),
            ),
    ) {
        // 飘雪网格与远近山丘
        Canvas(modifier = Modifier.fillMaxSize()) {
            val w = size.width
            val h = size.height
            val grids = listOf(
                Triple(61.dp.toPx() to 67.dp.toPx(), 7.dp.toPx() to 12.dp.toPx(), 1.6.dp.toPx() to 0.85f),
                Triple(37.dp.toPx() to 41.dp.toPx(), 23.dp.toPx() to 5.dp.toPx(), 1.2.dp.toPx() to 0.65f),
                Triple(113.dp.toPx() to 97.dp.toPx(), 50.dp.toPx() to 40.dp.toPx(), 2.2.dp.toPx() to 0.78f),
            )
            for ((stepPair, originPair, stylePair) in grids) {
                var y = originPair.second + stepPair.second / 2f
                while (y < h) {
                    var x = originPair.first + stepPair.first / 2f
                    while (x < w) {
                        drawCircle(
                            color = Color.White.copy(alpha = stylePair.second),
                            radius = stylePair.first,
                            center = Offset(x, y),
                        )
                        x += stepPair.first
                    }
                    y += stepPair.second
                }
            }
            // 远山 1 & 2
            drawOval(
                color = farHillA,
                topLeft = Offset(-w * 0.45f, h - 84.dp.toPx()),
                size = Size(w * 1.15f, 160.dp.toPx()),
            )
            drawOval(
                color = farHillB,
                topLeft = Offset(w * 0.25f, h - 98.dp.toPx()),
                size = Size(w * 1.15f, 180.dp.toPx()),
            )
            if (showNearHill) {
                drawOval(
                    color = page,
                    topLeft = Offset(-w * 0.22f, h - 68.dp.toPx()),
                    size = Size(w * 1.44f, 170.dp.toPx()),
                )
            }
        }

        // 前景插画层
        content()

        // 无近山时底部柔光过渡至页面底色
        if (!showNearHill) {
            Box(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .height(42.dp)
                    .background(Brush.verticalGradient(listOf(Color.Transparent, page))),
            )
        }
    }
}

/** Step 1 插画：品牌狐狸（R.drawable.onboarding_fox）+ 问候气泡 + 六大主流 Agent 悬浮卡片。 */
@Composable
private fun BoxScope.WelcomeStageArt() {
    val colors = Palette.colors
    // 周边 6 枚 Agent 徽章方块（右上避开语言切换胶囊，视觉左右均衡）
    FloatingAgentTile("claude-code", -6f, Modifier.align(Alignment.TopStart).padding(start = 26.dp, top = 88.dp))
    FloatingAgentTile("codex", 5f, Modifier.align(Alignment.TopEnd).padding(end = 26.dp, top = 112.dp))
    FloatingAgentTile("opencode", 4f, Modifier.align(Alignment.CenterStart).padding(start = 18.dp, top = 40.dp))
    FloatingAgentTile("copilot", -5f, Modifier.align(Alignment.CenterEnd).padding(end = 20.dp, top = 56.dp))
    FloatingAgentTile("gemini", -3f, Modifier.align(Alignment.BottomStart).padding(start = 34.dp, bottom = 32.dp))
    FloatingAgentTile("pi", 6f, Modifier.align(Alignment.BottomEnd).padding(end = 34.dp, bottom = 32.dp))

    // 中央品牌狐狸立绘
    Image(
        painter = painterResource(id = R.drawable.onboarding_fox),
        contentDescription = null,
        contentScale = ContentScale.Fit,
        modifier = Modifier
            .align(Alignment.BottomCenter)
            .padding(bottom = 14.dp)
            .size(196.dp),
    )

    // 狐狸旁问候语气泡
    Surface(
        shape = RoundedCornerShape(topStart = 14.dp, topEnd = 14.dp, bottomEnd = 14.dp, bottomStart = 4.dp),
        color = colors.card,
        shadowElevation = 6.dp,
        modifier = Modifier
            .align(Alignment.Center)
            .offset(x = 76.dp, y = (-30).dp)
            .border(
                0.5.dp,
                colors.line,
                RoundedCornerShape(topStart = 14.dp, topEnd = 14.dp, bottomEnd = 14.dp, bottomStart = 4.dp),
            ),
    ) {
        Text(
            text = KettuStrings.t("Hi, I'm Kettu"),
            style = KettuType.buttonSmall,
            color = colors.ink,
            modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp),
        )
    }
}

@Composable
private fun FloatingAgentTile(
    agentId: String,
    angle: Float,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(14.dp)
    Box(
        modifier = modifier
            .rotate(angle)
            .shadow(8.dp, shape, ambientColor = Color(0x331E325A), spotColor = Color(0x331E325A))
            .size(46.dp)
            .clip(shape)
            .background(colors.card)
            .border(0.5.dp, colors.line, shape),
        contentAlignment = Alignment.Center,
    ) {
        AgentMark(agentId = agentId, size = 24.dp)
    }
}

/** Step 2 插画：账号下电脑连接示意或桌面下载页面示意。 */
@Composable
private fun BoxScope.ComputersStageArt(hasComputers: Boolean) {
    val colors = Palette.colors
    if (hasComputers) {
        Column(
            modifier = Modifier
                .align(Alignment.Center)
                .statusBarsPadding(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            KettuBrandIcon(
                size = 48.dp,
                appIcon = KettuAppIcon.Default,
                elevated = true,
            )
            Row(horizontalArrangement = Arrangement.spacedBy(24.dp)) {
                ComputerStageTile(system = "Linux", dotState = HostLinkVisual.Online)
                ComputerStageTile(system = "macOS", dotState = HostLinkVisual.Connecting)
                ComputerStageTile(system = "Windows", dotState = HostLinkVisual.Offline)
            }
        }
    } else {
        // 官网 github.com/Atingaii/Tutti/releases/latest 倾斜纸片插画
        Surface(
            shape = RoundedCornerShape(16.dp),
            color = colors.card,
            shadowElevation = 10.dp,
            modifier = Modifier
                .align(Alignment.Center)
                .statusBarsPadding()
                .rotate(-3f)
                .width(220.dp)
                .border(0.5.dp, colors.line, RoundedCornerShape(16.dp)),
        ) {
            Column(
                modifier = Modifier.padding(14.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Lock, size = 10.dp, tint = colors.ink3)
                    Text(text = "github.com/Atingaii/Tutti/releases/latest", style = KettuType.tag, color = colors.ink3)
                }
                Spacer(Modifier.height(10.dp))
                Image(
                    painter = painterResource(id = R.drawable.onboarding_site_fox),
                    contentDescription = null,
                    modifier = Modifier.size(28.dp),
                )
                Spacer(Modifier.height(10.dp))
                Box(
                    modifier = Modifier
                        .width(120.dp)
                        .height(8.dp)
                        .clip(CircleShape)
                        .background(colors.ink.copy(alpha = 0.5f)),
                )
                Spacer(Modifier.height(12.dp))
                Box(
                    modifier = Modifier
                        .width(140.dp)
                        .height(26.dp)
                        .clip(RoundedCornerShape(8.dp))
                        .background(colors.inkFill),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.Download, size = 14.dp, tint = colors.onFill)
                }
            }
        }
    }
}

@Composable
private fun ComputerStageTile(system: String, dotState: HostLinkVisual) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(13.dp)
    Box {
        Box(
            modifier = Modifier
                .size(46.dp)
                .shadow(6.dp, shape)
                .clip(shape)
                .background(colors.card)
                .border(0.5.dp, colors.line, shape),
            contentAlignment = Alignment.Center,
        ) {
            HostSystemIcon(system = system, size = 20.dp, tint = colors.ink2)
        }
        Box(
            modifier = Modifier
                .align(Alignment.BottomEnd)
                .offset(x = 3.dp, y = 3.dp)
                .clip(CircleShape)
                .background(colors.card),
        ) {
            ConnectionStatusDot(state = dotState, size = 7.dp)
        }
    }
}

/** Step 3 插画：立在雪地上的手机锁屏与权限审批通知卡片。 */
@Composable
private fun BoxScope.NotificationsStageArt() {
    val colors = Palette.colors
    Box(
        modifier = Modifier
            .align(Alignment.BottomCenter)
            .width(216.dp)
            .height(184.dp)
            .clip(RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp))
            .background(Color(0xFF16181D))
            .padding(start = 7.dp, end = 7.dp, top = 7.dp),
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .clip(RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp))
                .background(
                    Brush.verticalGradient(listOf(Color(0xFFC9D7EE), Color(0xFFE9EEF8))),
                )
                .padding(horizontal = 10.dp, vertical = 10.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Box(
                modifier = Modifier
                    .width(56.dp)
                    .height(14.dp)
                    .clip(CircleShape)
                    .background(Color.Black),
            )
            Spacer(Modifier.height(14.dp))
            Box(
                modifier = Modifier
                    .width(84.dp)
                    .height(20.dp)
                    .clip(CircleShape)
                    .background(Color.White.copy(alpha = 0.85f)),
            )
            Spacer(Modifier.height(14.dp))
            Surface(
                shape = RoundedCornerShape(14.dp),
                color = Color.White.copy(alpha = 0.94f),
                shadowElevation = 6.dp,
                modifier = Modifier.fillMaxWidth(),
            ) {
                Column(modifier = Modifier.padding(10.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        KettuBrandIcon(
                            size = 20.dp,
                            appIcon = KettuAppIcon.Default,
                            elevated = false,
                        )
                        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Box(
                                Modifier
                                    .width(88.dp)
                                    .height(5.dp)
                                    .clip(CircleShape)
                                    .background(Color.Black.copy(alpha = 0.72f)),
                            )
                            Box(
                                Modifier
                                    .width(64.dp)
                                    .height(5.dp)
                                    .clip(CircleShape)
                                    .background(Color.Black.copy(alpha = 0.22f)),
                            )
                        }
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .height(22.dp)
                                .clip(RoundedCornerShape(7.dp))
                                .background(Color.Black.copy(alpha = 0.06f)),
                            contentAlignment = Alignment.Center,
                        ) {
                            KettuIconView(icon = KettuIcon.Close, size = 12.dp, tint = colors.dangerStrong)
                        }
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .height(22.dp)
                                .clip(RoundedCornerShape(7.dp))
                                .background(colors.control.copy(alpha = 0.14f)),
                            contentAlignment = Alignment.Center,
                        ) {
                            KettuIconView(icon = KettuIcon.Check, size = 12.dp, tint = colors.primaryInk)
                        }
                    }
                }
            }
        }
    }
}

/** Step 4 插画：配对扫码窗口或配对成功仰望狐狸（R.drawable.onboarding_fox_looking_up）。 */
@Composable
private fun BoxScope.PairStageArt(paired: Boolean) {
    val colors = Palette.colors
    if (paired) {
        Row(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .padding(bottom = 16.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Image(
                painter = painterResource(id = R.drawable.onboarding_fox_looking_up),
                contentDescription = null,
                modifier = Modifier.size(144.dp),
            )
            Box {
                val shape = RoundedCornerShape(18.dp)
                Box(
                    modifier = Modifier
                        .rotate(6f)
                        .shadow(8.dp, shape)
                        .size(64.dp)
                        .clip(shape)
                        .background(colors.card)
                        .border(0.5.dp, colors.line, shape),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.Computer, size = 28.dp, tint = colors.ink)
                }
                Box(
                    modifier = Modifier
                        .align(Alignment.BottomEnd)
                        .size(24.dp)
                        .clip(CircleShape)
                        .background(colors.ok)
                        .border(2.dp, colors.card, CircleShape),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.Check, size = 13.dp, tint = Color.White)
                }
            }
        }
    } else {
        // 电脑端远程访问配对码插画
        Surface(
            shape = RoundedCornerShape(16.dp),
            color = colors.card,
            shadowElevation = 10.dp,
            modifier = Modifier
                .align(Alignment.Center)
                .statusBarsPadding()
                .rotate(-3f)
                .width(236.dp)
                .border(0.5.dp, colors.line, RoundedCornerShape(16.dp)),
        ) {
            Column(
                modifier = Modifier.padding(14.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    repeat(3) {
                        Box(
                            Modifier
                                .size(6.dp)
                                .clip(CircleShape)
                                .background(colors.lineStrong),
                        )
                    }
                }
                Spacer(Modifier.height(10.dp))
                Box(
                    modifier = Modifier
                        .size(72.dp)
                        .clip(RoundedCornerShape(12.dp))
                        .background(colors.subtle)
                        .border(0.5.dp, colors.line, RoundedCornerShape(12.dp)),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.Scan, size = 40.dp, tint = colors.ink)
                }
                Spacer(Modifier.height(10.dp))
                Text(
                    text = KettuStrings.t("Settings › Remote access"),
                    style = KettuType.tag,
                    color = colors.ink3,
                )
            }
        }
    }
}

/** 进度条圆点 + "Step X of Y"。 */
@Composable
private fun OnboardingProgressRow(current: Int, total: Int) {
    val colors = Palette.colors
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            for (i in 1..total) {
                Box(
                    modifier = Modifier
                        .height(6.dp)
                        .width(if (i == current) 16.dp else 6.dp)
                        .clip(CircleShape)
                        .background(if (i == current) colors.ink else colors.lineStrong),
                )
            }
        }
        Text(
            text = "$current / $total",
            style = KettuType.facts,
            color = colors.ink3,
        )
    }
}

/** 右上角语言即时切换胶囊（English / 简体中文 / System）。 */
@Composable
private fun WelcomeLanguagePill(
    currentLocale: String,
    onSelect: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    var expanded by remember { mutableStateOf(false) }
    val currentLabel = when (currentLocale) {
        "en" -> "English"
        "zh-CN", "zh-Hans", "zh" -> "简体中文"
        else -> KettuStrings.t("System")
    }

    Box(modifier = modifier) {
        Row(
            modifier = Modifier
                .clip(CircleShape)
                .background(colors.card.copy(alpha = 0.88f))
                .border(0.5.dp, colors.line, CircleShape)
                .clickable { expanded = true }
                .padding(horizontal = 12.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(5.dp),
        ) {
            KettuIconView(icon = KettuIcon.Language, size = 16.dp, tint = colors.ink)
            Text(text = currentLabel, style = KettuType.buttonSmall, color = colors.ink)
            KettuIconView(icon = KettuIcon.ChevronDown, size = 13.dp, tint = colors.ink3)
        }
        DropdownMenu(
            expanded = expanded,
            onDismissRequest = { expanded = false },
            containerColor = colors.raised,
        ) {
            listOf(
                "system" to KettuStrings.t("System"),
                "en" to "English",
                "zh-CN" to "简体中文",
            ).forEach { (code, label) ->
                DropdownMenuItem(
                    text = {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Text(text = label, style = KettuType.body, color = colors.ink, modifier = Modifier.weight(1f))
                            if (currentLocale == code) {
                                KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control)
                            }
                        }
                    },
                    onClick = {
                        expanded = false
                        onSelect(code)
                    },
                )
            }
        }
    }
}

/** Step 1 内容区：欢迎标题 + 登录主按钮 + 本地模式次按钮 + 可选 Debug 演示入口。 */
@Composable
private fun WelcomeStepOneContent(
    signingIn: Boolean,
    deviceLimitHit: Boolean,
    signInError: String?,
    onSignIn: () -> Unit,
    onManageDevices: () -> Unit,
    onContinueLocal: () -> Unit,
    onDemoClick: (() -> Unit)?,
) {
    val colors = Palette.colors
    Column(
        modifier = Modifier
            .fillMaxSize()
            .navigationBarsPadding()
            .padding(horizontal = 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Column(
            modifier = Modifier
                .weight(1f)
                .widthIn(max = 520.dp)
                .fillMaxWidth()
                .verticalScroll(rememberScrollState()),
        ) {
            Text(
                text = if (deviceLimitHit) {
                    KettuStrings.t("All your devices are in use")
                } else {
                    KettuStrings.t("Welcome to Kettu")
                },
                style = KettuType.proseGreeting.copy(fontFamily = KettuSerifFont, fontSize = 30.sp, lineHeight = 36.sp),
                color = colors.ink,
            )
            Spacer(Modifier.height(10.dp))
            Text(
                text = if (deviceLimitHit) {
                    KettuStrings.t("Your plan's devices are all signed in. Sign one out on kettu.sh, then try again.")
                } else {
                    KettuStrings.t("Claude Code, Codex and the other agents on your computers, wherever you are.")
                },
                style = KettuType.body,
                color = colors.ink2,
            )

            if (deviceLimitHit) {
                Spacer(Modifier.height(14.dp))
                KettuCard(
                    modifier = Modifier.fillMaxWidth(),
                    backgroundColor = colors.warningTint,
                    borderColor = colors.warning.copy(alpha = 0.25f),
                ) {
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        KettuIconView(icon = KettuIcon.Info, size = 16.dp, tint = colors.warning)
                        SelectionContainer(modifier = Modifier.weight(1f)) {
                            Text(
                                text = KettuStrings.t("Signing out a device frees its place. Its computers stay paired, and it can sign in again later."),
                                style = KettuType.facts,
                                color = colors.ink,
                            )
                        }
                    }
                }
            } else if (!signInError.isNullOrBlank()) {
                Spacer(Modifier.height(12.dp))
                SelectionContainer {
                    Text(text = signInError, style = KettuType.facts, color = colors.dangerStrong)
                }
            } else {
                Spacer(Modifier.height(18.dp))
                // 账号方式亮点简要预览行
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    WelcomeHighlightBadge(KettuIcon.Globe, KettuStrings.t("Any network"), Modifier.weight(1f))
                    WelcomeHighlightBadge(KettuIcon.Lock, KettuStrings.t("End-to-end encrypted"), Modifier.weight(1f))
                }
            }
        }

        // 底部操作按钮组（拇指可达）
        Column(
            modifier = Modifier
                .widthIn(max = 520.dp)
                .fillMaxWidth()
                .padding(bottom = 14.dp, top = 8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            if (deviceLimitHit) {
                KettuButton(
                    text = KettuStrings.t("Manage devices on kettu.sh"),
                    icon = KettuIcon.External,
                    onClick = onManageDevices,
                    modifier = Modifier.fillMaxWidth(),
                )
                KettuButton(
                    text = KettuStrings.t("Try again"),
                    style = KettuButtonStyle.Subtle,
                    enabled = !signingIn,
                    onClick = onSignIn,
                    modifier = Modifier.fillMaxWidth(),
                )
            } else {
                KettuButton(
                    text = if (signingIn) KettuStrings.t("Signing in…") else KettuStrings.t("Sign in"),
                    icon = KettuIcon.External,
                    enabled = !signingIn,
                    onClick = onSignIn,
                    modifier = Modifier.fillMaxWidth(),
                )
            }

            KettuButton(
                text = KettuStrings.t("Continue without an account"),
                style = KettuButtonStyle.Subtle,
                onClick = onContinueLocal,
                modifier = Modifier.fillMaxWidth(),
            )

            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                modifier = Modifier.padding(top = 4.dp),
            ) {
                KettuIconView(icon = KettuIcon.ShieldCheck, size = 14.dp, tint = colors.ink3)
                Text(
                    text = KettuStrings.t("Free and open source. Your code stays with you."),
                    style = KettuType.facts,
                    color = colors.ink3,
                )
            }

            if (onDemoClick != null) {
                Text(
                    text = "Debug: Load demo workspace",
                    style = KettuType.tag,
                    color = colors.ink3,
                    modifier = Modifier
                        .clip(RoundedCornerShape(6.dp))
                        .clickable(onClick = onDemoClick)
                        .padding(horizontal = 8.dp, vertical = 4.dp),
                )
            }
        }
    }
}

@Composable
private fun WelcomeHighlightBadge(
    icon: KettuIcon,
    label: String,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    Row(
        modifier = modifier
            .clip(RoundedCornerShape(10.dp))
            .background(colors.subtle)
            .padding(horizontal = 10.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        KettuIconView(icon = icon, size = 14.dp, tint = colors.ink2)
        Text(
            text = label,
            style = KettuType.facts,
            color = colors.ink2,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/** Step 2 内容区：登录后拉取同账号电脑列表，若暂无则显示桌面安装引导并自动轮询。 */
@Composable
private fun WelcomeStepTwoComputers(
    email: String?,
    computers: List<AccountComputer>?,
    failed: Boolean,
    pairError: String?,
    downloadUrl: String,
    onRetry: () -> Unit,
    onPairComputer: (AccountHost) -> Unit,
    onOpenPairing: () -> Unit,
    onContinue: () -> Unit,
    onSkip: () -> Unit,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    var copied by remember { mutableStateOf(false) }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .navigationBarsPadding()
            .padding(horizontal = 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Column(
            modifier = Modifier
                .weight(1f)
                .widthIn(max = 520.dp)
                .fillMaxWidth()
                .verticalScroll(rememberScrollState()),
        ) {
            OnboardingProgressRow(current = 2, total = 4)
            Spacer(Modifier.height(12.dp))
            Text(
                text = if (computers != null && computers.isEmpty()) {
                    KettuStrings.t("Get Kettu on your computer")
                } else {
                    KettuStrings.t("Add your computers")
                },
                style = KettuType.proseGreeting.copy(fontFamily = KettuSerifFont, fontSize = 28.sp, lineHeight = 34.sp),
                color = colors.ink,
            )
            Spacer(Modifier.height(8.dp))
            Text(
                text = if (computers != null && computers.isEmpty()) {
                    KettuStrings.t("Your agents run on your Mac, Windows or Linux computer. Install Kettu there and it shows up here.")
                } else if (!email.isNullOrBlank()) {
                    KettuStrings.tf("Signed in as %@. Pair the computers you want to reach from this device.", email)
                } else {
                    KettuStrings.t("Pair the computers signed in to your account.")
                },
                style = KettuType.body,
                color = colors.ink2,
            )
            Spacer(Modifier.height(16.dp))

            when {
                computers == null && !failed -> {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(72.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        CircularProgressIndicator(modifier = Modifier.size(22.dp), strokeWidth = 2.dp, color = colors.control)
                    }
                }
                failed -> {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Text(
                                text = KettuStrings.t("Couldn't load your computers."),
                                style = KettuType.body,
                                color = colors.ink2,
                                modifier = Modifier.weight(1f),
                            )
                            KettuButton(
                                text = KettuStrings.t("Try again"),
                                style = KettuButtonStyle.Subtle,
                                compact = true,
                                onClick = onRetry,
                            )
                        }
                    }
                }
                computers != null && computers.isEmpty() -> {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        NumberedInstallLine(
                            number = 1,
                            text = KettuStrings.t("On your computer, open github.com/Atingaii/Tutti/releases/latest"),
                            trailing = {
                                KettuIconView(
                                    icon = if (copied) KettuIcon.Check else KettuIcon.Copy,
                                    size = 16.dp,
                                    tint = if (copied) colors.ok else colors.ink3,
                                    modifier = Modifier
                                        .clip(CircleShape)
                                        .clickable {
                                            val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                                            cm?.setPrimaryClip(ClipData.newPlainText("Tutti Download", downloadUrl))
                                            copied = true
                                        }
                                        .padding(4.dp),
                                )
                            },
                        )
                        Spacer(Modifier.height(10.dp))
                        NumberedInstallLine(
                            number = 2,
                            text = KettuStrings.t("Install it and sign in to the same account"),
                        )
                        Spacer(Modifier.height(10.dp))
                        NumberedInstallLine(
                            number = 3,
                            text = KettuStrings.t("It appears here by itself"),
                            trailing = {
                                CircularProgressIndicator(
                                    modifier = Modifier.size(14.dp),
                                    strokeWidth = 2.dp,
                                    color = colors.control,
                                )
                            },
                        )
                    }
                }
                else -> {
                    KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                        computers.orEmpty().forEachIndexed { idx, comp ->
                            if (idx > 0) {
                                HorizontalDivider(Modifier.padding(start = 56.dp), 0.5.dp, colors.line)
                            }
                            val state = comp.state
                            val online = state is AccountComputer.State.Connect || state is AccountComputer.State.Added
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 14.dp, vertical = 12.dp),
                                verticalAlignment = if (state == AccountComputer.State.RemoteOff) Alignment.Top else Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                            ) {
                                Box(
                                    modifier = Modifier
                                        .size(36.dp)
                                        .clip(RoundedCornerShape(10.dp))
                                        .background(colors.subtle),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    HostSystemIcon(system = comp.platform ?: comp.client?.os, size = 18.dp, tint = colors.ink)
                                }
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(
                                        text = comp.name,
                                        style = KettuType.rowTitle,
                                        color = if (online) colors.ink else colors.ink3,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    val kindText = if (comp.client?.kind == AccountClient.Kind.DAEMON) {
                                        KettuStrings.t("Kettu daemon")
                                    } else {
                                        KettuStrings.t("Kettu app")
                                    }
                                    Row(
                                        verticalAlignment = if (state == AccountComputer.State.RemoteOff) Alignment.Top else Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                                    ) {
                                        ConnectionStatusDot(
                                            state = if (online) HostLinkVisual.Online else HostLinkVisual.Offline,
                                            size = 6.dp,
                                            modifier = if (state == AccountComputer.State.RemoteOff) Modifier.padding(top = 6.dp) else Modifier,
                                        )
                                        Text(
                                            text = when (state) {
                                                is AccountComputer.State.Connect, is AccountComputer.State.Added ->
                                                    "${KettuStrings.t("Online")} · $kindText"
                                                AccountComputer.State.RemoteOff -> remoteOffNote()
                                                is AccountComputer.State.Offline -> offlineStatus(state)
                                            },
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                            maxLines = if (state == AccountComputer.State.RemoteOff) 4 else 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                }
                                if (state is AccountComputer.State.Added) {
                                    KettuTag(
                                        text = KettuStrings.t("Paired"),
                                        color = colors.success,
                                        background = colors.successTint,
                                    )
                                } else {
                                    val host = comp.host
                                    KettuButton(
                                        text = KettuStrings.t("Pair"),
                                        style = KettuButtonStyle.Subtle,
                                        compact = true,
                                        enabled = host != null,
                                        onClick = { host?.let(onPairComputer) },
                                    )
                                }
                            }
                        }
                    }
                    if (!pairError.isNullOrBlank()) {
                        Spacer(Modifier.height(8.dp))
                        SelectionContainer {
                            Text(
                                text = pairError,
                                style = KettuType.facts,
                                color = colors.dangerStrong,
                            )
                        }
                    }
                    Spacer(Modifier.height(10.dp))
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(12.dp))
                            .clickable(onClick = onOpenPairing)
                            .padding(horizontal = 4.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.Scan, size = 18.dp, tint = colors.ink2)
                        Text(
                            text = KettuStrings.t("Scan or paste a pairing code"),
                            style = KettuType.body,
                            color = colors.ink,
                            modifier = Modifier.weight(1f),
                        )
                        KettuIconView(icon = KettuIcon.ChevronRight, size = 16.dp, tint = colors.faint)
                    }
                }
            }
        }

        Column(
            modifier = Modifier
                .widthIn(max = 520.dp)
                .fillMaxWidth()
                .padding(bottom = 14.dp, top = 8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            if (computers != null && computers.isEmpty()) {
                KettuButton(
                    text = KettuStrings.t("Send the link to my computer"),
                    icon = KettuIcon.Share,
                    onClick = {
                        val intent = Intent(Intent.ACTION_SEND).apply {
                            type = "text/plain"
                            putExtra(Intent.EXTRA_TEXT, downloadUrl)
                        }
                        context.startActivity(Intent.createChooser(intent, KettuStrings.t("Share")))
                    },
                    modifier = Modifier.fillMaxWidth(),
                )
            }
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.fillMaxWidth()) {
                KettuButton(
                    text = KettuStrings.t("Skip for now"),
                    style = KettuButtonStyle.Subtle,
                    onClick = onSkip,
                    modifier = Modifier.weight(1f),
                )
                KettuButton(
                    text = KettuStrings.t("Continue"),
                    onClick = onContinue,
                    modifier = Modifier.weight(1f),
                )
            }
        }
    }
}

@Composable
private fun NumberedInstallLine(
    number: Int,
    text: String,
    trailing: (@Composable () -> Unit)? = null,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(
            modifier = Modifier
                .size(22.dp)
                .clip(CircleShape)
                .background(colors.subtle),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                text = number.toString(),
                style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                color = colors.ink2,
            )
        }
        Text(
            text = text,
            style = KettuType.facts,
            color = colors.ink2,
            modifier = Modifier.weight(1f),
        )
        trailing?.invoke()
    }
}

/** Step 3 内容区：系统通知权限申请（Android 13+ POST_NOTIFICATIONS）与锁屏提醒说明卡片。 */
@Composable
private fun WelcomeStepThreeNotifications(
    liveOn: Boolean,
    onLiveChange: (Boolean) -> Unit,
    permissionGranted: Boolean,
    onEnableNotifications: () -> Unit,
    onNotNow: () -> Unit,
) {
    val colors = Palette.colors
    Column(
        modifier = Modifier
            .fillMaxSize()
            .navigationBarsPadding()
            .padding(horizontal = 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Column(
            modifier = Modifier
                .weight(1f)
                .widthIn(max = 520.dp)
                .fillMaxWidth()
                .verticalScroll(rememberScrollState()),
        ) {
            OnboardingProgressRow(current = 3, total = 4)
            Spacer(Modifier.height(12.dp))
            Text(
                text = KettuStrings.t("Know when you're needed"),
                style = KettuType.proseGreeting.copy(fontFamily = KettuSerifFont, fontSize = 28.sp, lineHeight = 34.sp),
                color = colors.ink,
            )
            Spacer(Modifier.height(8.dp))
            Text(
                text = KettuStrings.t("While Kettu is open, it reminds you of requests that wait for you."),
                style = KettuType.body,
                color = colors.ink2,
            )
            Spacer(Modifier.height(16.dp))

            KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                NotifySwitchRow(
                    icon = KettuIcon.Phone,
                    title = KettuStrings.t("Live updates"),
                    subtitle = KettuStrings.t("Requests that wait, on the Lock Screen"),
                    checked = liveOn,
                    onCheckedChange = onLiveChange,
                )
            }
            Spacer(Modifier.height(10.dp))
            Text(
                text = KettuStrings.t("Details stay end-to-end encrypted. You can change this per computer in Settings › Notifications."),
                style = KettuType.facts,
                color = colors.ink3,
            )
        }

        Column(
            modifier = Modifier
                .widthIn(max = 520.dp)
                .fillMaxWidth()
                .padding(bottom = 14.dp, top = 8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            KettuButton(
                text = if (permissionGranted) KettuStrings.t("Continue") else KettuStrings.t("Turn on notifications"),
                icon = if (permissionGranted) null else KettuIcon.Bell,
                onClick = onEnableNotifications,
                modifier = Modifier.fillMaxWidth(),
            )
            if (!permissionGranted) {
                KettuButton(
                    text = KettuStrings.t("Not now"),
                    style = KettuButtonStyle.Ghost,
                    onClick = onNotNow,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }
}

@Composable
private fun NotifySwitchRow(
    icon: KettuIcon,
    title: String,
    subtitle: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 14.dp, vertical = 11.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Box(
            modifier = Modifier
                .size(32.dp)
                .clip(RoundedCornerShape(9.dp))
                .background(colors.subtle),
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(icon = icon, size = 16.dp, tint = colors.ink2)
        }
        Column(modifier = Modifier.weight(1f)) {
            Text(text = title, style = KettuType.rowTitle.copy(fontSize = 15.sp), color = colors.ink)
            Text(text = subtitle, style = KettuType.facts, color = colors.ink3, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        KettuSwitch(checked = checked, onCheckedChange = onCheckedChange)
    }
}

/** Step 4 内容区：优先一键拉起相机扫码，同时支持剪贴板粘贴配对链接，或展示已配对确认页。 */
@Composable
private fun WelcomeStepFourPairOrDone(
    localMode: Boolean,
    pairedCount: Int,
    pairedNames: List<String>,
    rawCode: String,
    onRawCodeChange: (String) -> Unit,
    errorText: String?,
    onScanQr: () -> Unit,
    onPair: () -> Unit,
    onGetStarted: () -> Unit,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val stepTotal = if (localMode) 3 else 4
    val stepIndex = stepTotal

    Column(
        modifier = Modifier
            .fillMaxSize()
            .navigationBarsPadding()
            .padding(horizontal = 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Column(
            modifier = Modifier
                .weight(1f)
                .widthIn(max = 520.dp)
                .fillMaxWidth()
                .verticalScroll(rememberScrollState()),
        ) {
            OnboardingProgressRow(current = stepIndex, total = stepTotal)
            Spacer(Modifier.height(12.dp))
            Text(
                text = if (pairedCount > 0) {
                    KettuStrings.t("You're all set")
                } else {
                    KettuStrings.t("Pair your computer")
                },
                style = KettuType.proseGreeting.copy(fontFamily = KettuSerifFont, fontSize = 28.sp, lineHeight = 34.sp),
                color = colors.ink,
            )
            Spacer(Modifier.height(8.dp))
            Text(
                text = if (pairedCount > 0) {
                    KettuStrings.tf("Connected to %@. You can start sessions and answer requests right from this device.", pairedNames.joinToString(", "))
                } else {
                    KettuStrings.t("Open Settings › Remote access › Add device on your computer (or run kettu pair on a server), then scan the QR code or paste the link.")
                },
                style = KettuType.body,
                color = colors.ink2,
            )

            Spacer(Modifier.height(16.dp))

            if (pairedCount > 0) {
                KettuCard(modifier = Modifier.fillMaxWidth()) {
                    pairedNames.forEachIndexed { idx, hostName ->
                        if (idx > 0) HorizontalDivider(Modifier.padding(vertical = 8.dp), 0.5.dp, colors.line)
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.CheckCircle, size = 18.dp, tint = colors.ok)
                            Text(text = hostName, style = KettuType.rowTitle, color = colors.ink)
                        }
                    }
                }
                Spacer(Modifier.height(10.dp))
                val deviceWord = if (KettuStrings.isChinese()) "设备" else "device"
                val joinedNames = pairedNames.joinToString(if (KettuStrings.isChinese()) "、" else ", ")
                Text(
                    text = KettuStrings.tf(
                        "One-way connection: this %@ can access %@, not the other way around.",
                        deviceWord,
                        joinedNames,
                    ),
                    style = KettuType.facts,
                    color = colors.ink3,
                )
                Spacer(Modifier.height(12.dp))
                KettuButton(
                    text = KettuStrings.t("Scan a pairing code"),
                    icon = KettuIcon.Scan,
                    style = KettuButtonStyle.Subtle,
                    onClick = onScanQr,
                    modifier = Modifier.fillMaxWidth(),
                )
            } else {
                // 首选主动作：直接全屏拉起相机扫描电脑上的配对二维码
                KettuButton(
                    text = KettuStrings.t("Scan code"),
                    icon = KettuIcon.Scan,
                    onClick = onScanQr,
                    modifier = Modifier.fillMaxWidth(),
                )

                Spacer(Modifier.height(14.dp))

                // 备选动作：手动粘贴完整配对链接或代码片段
                KettuCard(modifier = Modifier.fillMaxWidth()) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text(
                            text = KettuStrings.t("Paste a pairing link"),
                            style = KettuType.section,
                            color = colors.ink3,
                        )
                        Text(
                            text = KettuStrings.t("Paste"),
                            style = KettuType.buttonSmall,
                            color = colors.primaryInk,
                            modifier = Modifier
                                .clip(RoundedCornerShape(8.dp))
                                .clickable {
                                    val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                                    val clip = cm?.primaryClip?.getItemAt(0)?.coerceToText(context)?.toString()?.trim().orEmpty()
                                    if (clip.isNotEmpty()) {
                                        onRawCodeChange(clip)
                                    }
                                }
                                .padding(horizontal = 8.dp, vertical = 4.dp),
                        )
                    }
                    Spacer(Modifier.height(8.dp))
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(10.dp))
                            .background(colors.subtle)
                            .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                            .padding(12.dp),
                    ) {
                        if (rawCode.isEmpty()) {
                            Text(
                                text = "K7M9-P4X2 / https://tutti.sparkon.cn/pair#...",
                                style = KettuType.code,
                                color = colors.faint,
                            )
                        }
                        BasicTextField(
                            value = rawCode,
                            onValueChange = onRawCodeChange,
                            textStyle = KettuType.code.copy(color = colors.ink),
                            cursorBrush = SolidColor(colors.control),
                            minLines = 2,
                            maxLines = 4,
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                    val parsedPreview = remember(rawCode) {
                        val t = rawCode.trim()
                        if (t.isEmpty()) null else PairingCode.parseLink(t) ?: PairingCode.parseFragment(t)
                    }
                    val shortCodePreview = remember(rawCode, parsedPreview) {
                        val t = rawCode.trim()
                        if (parsedPreview != null || t.isEmpty()) null else ShortPairingCode.normalize(t)
                    }
                    val pastedOwnRelayLink = remember(rawCode, parsedPreview, shortCodePreview) {
                        val t = rawCode.trim()
                        parsedPreview == null && shortCodePreview == null && t.isNotEmpty() && OwnRelay.parse(t)?.key != null
                    }
                    if (parsedPreview != null) {
                        Spacer(Modifier.height(8.dp))
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(5.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.CheckCircle, size = 14.dp, tint = colors.ok)
                            Text(
                                text = describePairingCodeRoute(parsedPreview),
                                style = KettuType.facts,
                                color = colors.success,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    } else if (shortCodePreview != null) {
                        Spacer(Modifier.height(8.dp))
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(5.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.CheckCircle, size = 14.dp, tint = colors.ok)
                            Text(
                                text = KettuStrings.t("8-character pairing code · Ready to connect"),
                                style = KettuType.facts,
                                color = colors.success,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    } else if (pastedOwnRelayLink) {
                        Spacer(Modifier.height(8.dp))
                        SelectionContainer {
                            Text(
                                text = ownRelayLinkInPairingHint(),
                                style = KettuType.facts,
                                color = colors.warning,
                            )
                        }
                    }
                    if (!errorText.isNullOrBlank()) {
                        Spacer(Modifier.height(8.dp))
                        SelectionContainer {
                            Text(text = errorText, style = KettuType.facts, color = colors.dangerStrong)
                        }
                    }
                    Spacer(Modifier.height(12.dp))
                    KettuButton(
                        text = KettuStrings.t("Pair computer"),
                        icon = KettuIcon.Link,
                        style = KettuButtonStyle.Subtle,
                        enabled = rawCode.isNotBlank(),
                        onClick = onPair,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
                if (localMode) {
                    Spacer(Modifier.height(10.dp))
                    Text(
                        text = KettuStrings.t("Without an account there are no push notifications; you see what needs you when you open Kettu."),
                        style = KettuType.facts,
                        color = colors.ink3,
                    )
                }
            }
        }

        Column(
            modifier = Modifier
                .widthIn(max = 520.dp)
                .fillMaxWidth()
                .padding(bottom = 14.dp, top = 8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            KettuButton(
                text = if (pairedCount > 0) KettuStrings.t("Get started") else KettuStrings.t("Skip for now"),
                icon = if (pairedCount > 0) KettuIcon.ChevronRight else null,
                style = if (pairedCount > 0) KettuButtonStyle.Primary else KettuButtonStyle.Subtle,
                onClick = onGetStarted,
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}
