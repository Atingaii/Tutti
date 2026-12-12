package cn.sparkon.tutti.app

import android.content.Intent
import android.os.Build
import android.os.Bundle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.appcompat.app.AppCompatActivity
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.unit.dp
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import androidx.fragment.app.FragmentActivity
import cn.sparkon.tutti.BuildConfig
import cn.sparkon.tutti.system.AppLockController
import cn.sparkon.tutti.system.KettuNotificationManager
import cn.sparkon.tutti.system.LiveUpdatesController
import cn.sparkon.tutti.system.Traces
import cn.sparkon.tutti.theme.KettuBrandIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuTheme
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.SystemBarsFollowTheme
import cn.sparkon.tutti.ui.common.AppOrientationLock
import cn.sparkon.tutti.ui.common.LocalAppLocked
import cn.sparkon.tutti.ui.settings.createSecureScreenObserver
import sh.kettu.kit.push.PushNotice

/**
 * Kettu Android 主 Activity。
 * 支持 Edge-to-Edge 全屏绘制、预测性返回、OAuth/AppLinks 深度链接、生物识别锁屏遮罩与 0.2s 后台模糊保护。
 */
class MainActivity : AppCompatActivity() {

    companion object {
        /** The saved instance state's key for the tab in front. */
        private const val SECTION = "section"

        /** Deep-link extras used by Glance widgets and shortcuts. */
        const val EXTRA_TASK_ID = "task_id"
        const val EXTRA_OPEN_USAGE_HOST_ID = "open_usage_host_id"
        const val EXTRA_OPEN_ROUTINES_HOST_ID = "open_routines_host_id"
        const val EXTRA_OPEN_NEW_SESSION = "open_new_session"
    }

    private val appModel: AppModel
        get() = (application as KettuApplication).appModel

    private val secureScreen by lazy { createSecureScreenObserver(this) }

    override fun onCreate(savedInstanceState: Bundle?) {
        Traces.section(Traces.START_ACTIVITY) {
            installSplashScreen()
            super.onCreate(savedInstanceState)
            // 手机默认锁定竖屏，仅在查看器内动态放开横屏；平板自由旋转（对齐 iOS OrientationLock）
            AppOrientationLock.apply(this)
            enableEdgeToEdge()
            secureScreen.sync()
            loadDemoHost(intent)
            if (savedInstanceState == null) {
                handleIntent(intent)
            } else {
                // Recreated, as after a font size change or a process death: its intent was handled
                // before, and the pages come back from the saved state, the tab in front from here.
                savedInstanceState.getString(SECTION)
                    ?.let { name -> AppSection.entries.firstOrNull { it.name == name } }
                    ?.takeIf { it != appModel.state.value.section }
                    ?.let(appModel::setSection)
            }
        }

        setContent {
            val ui by appModel.state.collectAsState()

            KettuTheme(
                appearance = ui.appearance,
                textSizeStep = ui.textSizeStep,
                languageVersion = ui.languageVersion,
                appIcon = ui.appIcon,
            ) {
                SystemBarsFollowTheme(this@MainActivity)
                // The benches find views by their test tags.
                AppLockGate(
                    lock = appModel.lock,
                    activity = this@MainActivity,
                    modifier = Modifier.semantics { testTagsAsResourceId = true },
                ) {
                    KettuRootEntry(app = appModel, activity = this@MainActivity)
                }
            }
        }
    }

    override fun onStart() {
        super.onStart()
        secureScreen.start()
        appModel.lock.attach(this)
        appModel.onActivityStarted()
    }

    override fun onResume() {
        super.onResume()
        secureScreen.sync()
        appModel.onActivityResumed()
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        appModel.onActivityLeavingForeground()
    }

    override fun onStop() {
        secureScreen.stop()
        appModel.lock.detach(this)
        if (!isChangingConfigurations) {
            appModel.onActivityLeavingForeground()
        }
        super.onStop()
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putString(SECTION, appModel.state.value.section.name)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        loadDemoHost(intent)
        handleIntent(intent)
    }

    /** The demo computer of Debug and bench builds, which a recreated activity's pages need too. */
    private fun loadDemoHost(intent: Intent?) {
        if ((BuildConfig.DEBUG || BuildConfig.BENCH) && intent?.getBooleanExtra("kettu_demo", false) == true) {
            appModel.loadDemoHostIfEmpty(bench = intent.getBooleanExtra("kettu_bench", false))
        }
    }

    private fun handleIntent(intent: Intent?) {
        if (intent == null) return
        if ((BuildConfig.DEBUG || BuildConfig.BENCH) && intent.getBooleanExtra("kettu_bench_stream", false)) {
            appModel.playBenchTurn()
        }
        intent.data?.let { appModel.handleIncomingUri(it) }
        val discoveryHostId = intent.getStringExtra(KettuNotificationManager.EXTRA_DISCOVERY_HOST_ID)
        if (!discoveryHostId.isNullOrBlank()) {
            appModel.openDiscoveryRequest(discoveryHostId)
            return
        }
        val pushRaw = intent.getStringExtra(PushNotice.USER_INFO_KEY)
        if (!pushRaw.isNullOrBlank()) {
            val notice = PushNotice.fromUserInfo(mapOf(PushNotice.USER_INFO_KEY to pushRaw))
            if (notice?.kind == PushNotice.Kind.DISCOVERY_REQUEST) {
                appModel.openDiscoveryRequest(notice.host)
                return
            }
        }
        if (intent.getBooleanExtra(LiveUpdatesController.EXTRA_OPEN_OVERVIEW, false)) {
            appModel.navigateTo(AppRoute.Overview)
            return
        }
        if (intent.getBooleanExtra(EXTRA_OPEN_NEW_SESSION, false)) {
            val preferredHost = intent.getStringExtra(KettuNotificationManager.EXTRA_HOST_ID)?.takeIf { it.isNotBlank() }
            appModel.navigateTo(AppRoute.NewSession(NewSessionTarget(hostId = preferredHost)))
            return
        }
        if (intent.hasExtra(EXTRA_OPEN_USAGE_HOST_ID)) {
            val usageHostId = intent.getStringExtra(EXTRA_OPEN_USAGE_HOST_ID)?.takeIf { it.isNotBlank() }
            appModel.openExternalUsage(usageHostId)
            return
        }
        if (intent.hasExtra(EXTRA_OPEN_ROUTINES_HOST_ID)) {
            val routinesHostId = intent.getStringExtra(EXTRA_OPEN_ROUTINES_HOST_ID)?.takeIf { it.isNotBlank() }
            appModel.openExternalRoutines(routinesHostId)
            return
        }
        val hostId = intent.getStringExtra(KettuNotificationManager.EXTRA_HOST_ID)
        val taskId = intent.getStringExtra(EXTRA_TASK_ID)
        if (!hostId.isNullOrBlank() && !taskId.isNullOrBlank()) {
            appModel.openExternalTask(hostId, taskId)
            return
        }
        val sessionId = intent.getStringExtra(KettuNotificationManager.EXTRA_SESSION_ID)
        if (!hostId.isNullOrBlank() && !sessionId.isNullOrBlank()) {
            appModel.openExternalSession(hostId, sessionId)
        }
    }
}

/**
 * Kettu's screens behind the app lock: blurred while Kettu is out of sight or locked, under the
 * lock cover while locked, asking to unlock as soon as it locks.
 */
@Composable
internal fun AppLockGate(
    lock: AppLockController,
    activity: FragmentActivity,
    modifier: Modifier = Modifier,
    content: @Composable () -> Unit,
) {
    val locked by lock.locked.collectAsState()
    val obscured by lock.obscured.collectAsState()
    val focusManager = LocalFocusManager.current

    Box(modifier = modifier.fillMaxSize()) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .then(if (obscured || locked) Modifier.blur(20.dp) else Modifier)
                .then(if (locked) Modifier.clearAndSetSemantics { } else Modifier),
        ) {
            CompositionLocalProvider(LocalAppLocked provides locked) {
                content()
            }
        }

        // Modifier.blur draws nothing before Android 12, so the content is hidden outright there.
        if ((obscured || locked) && Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            Box(modifier = Modifier.fillMaxSize().background(Palette.colors.app))
        }

        AnimatedVisibility(
            visible = locked,
            enter = fadeIn(),
            exit = fadeOut(),
        ) {
            LockCoverScreen(
                onUnlock = { lock.unlock(activity, KettuStrings.t("Unlock Kettu")) },
            )
        }

        LaunchedEffect(locked) {
            if (locked) {
                // A field under the cover would keep the keyboard and take what is typed.
                focusManager.clearFocus(force = true)
                lock.unlock(activity, KettuStrings.t("Unlock Kettu"))
            }
        }
    }
}

/** 生物识别锁定遮罩页（对应 iOS LockCover.swift）。 */
@Composable
private fun LockCoverScreen(onUnlock: () -> Unit) {
    val colors = Palette.colors
    Column(
        modifier = Modifier
            .fillMaxSize()
            // Takes every touch, which would otherwise reach the content under the cover.
            .pointerInput(Unit) {
                awaitPointerEventScope {
                    while (true) awaitPointerEvent().changes.forEach { it.consume() }
                }
            }
            .background(colors.app.copy(alpha = 0.96f))
            .padding(32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Spacer(Modifier.weight(1f))
        KettuBrandIcon(size = 64.dp)
        Spacer(Modifier.height(16.dp))
        Text(
            text = KettuStrings.t("Kettu is locked"),
            style = KettuType.navTitle,
            color = colors.ink,
        )
        Spacer(Modifier.weight(1f))
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            modifier = Modifier
                .clip(CircleShape)
                .clickable(onClick = onUnlock)
                .padding(16.dp),
        ) {
            KettuIconView(icon = KettuIcon.Lock, size = 34.dp, tint = colors.control)
            Spacer(Modifier.height(8.dp))
            Text(
                text = KettuStrings.t("Tap to unlock"),
                style = KettuType.facts,
                color = colors.ink3,
            )
        }
        Spacer(Modifier.height(24.dp))
    }
}

/**
 * 根界面入口委托，由 `ui/main/MainScreen.kt` 替换实现。
 */
@Composable
internal fun KettuRootEntry(app: AppModel, activity: AppCompatActivity) {
    cn.sparkon.tutti.ui.main.KettuAppRoot(app = app, activity = activity)
}
