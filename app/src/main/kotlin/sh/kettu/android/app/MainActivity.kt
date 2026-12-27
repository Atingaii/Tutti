package cn.sparkon.tutti.app

import android.content.Intent
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.appcompat.app.AppCompatActivity
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.unit.dp
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import androidx.fragment.app.FragmentActivity
import cn.sparkon.tutti.BuildConfig
import cn.sparkon.tutti.system.AppIconSwitcher
import cn.sparkon.tutti.system.AppLockController
import cn.sparkon.tutti.system.AppShortcutsController
import cn.sparkon.tutti.system.AppUpdateDownloadService
import cn.sparkon.tutti.system.BiometricHelper
import cn.sparkon.tutti.system.InternalIntentAuth
import cn.sparkon.tutti.system.KettuLockCoverScreen
import cn.sparkon.tutti.system.KettuNotificationManager
import cn.sparkon.tutti.system.LiveUpdatesController
import cn.sparkon.tutti.system.RecentsPrivacyBlurOverlay
import cn.sparkon.tutti.system.SplashThemeSync
import cn.sparkon.tutti.system.Traces
import cn.sparkon.tutti.system.openDeviceSecuritySettings
import cn.sparkon.tutti.theme.KettuTheme
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.SystemBarsFollowTheme
import cn.sparkon.tutti.ui.common.AppOrientationLock
import cn.sparkon.tutti.ui.common.LocalAppLocked
import cn.sparkon.tutti.ui.settings.createSecureScreenObserver
import sh.kettu.kit.model.ExternalShortcutDestination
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
            AppIconSwitcher.onStart(applicationContext, launchedFrom = intent.component)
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
            LaunchedEffect(ui.appIcon) { SplashThemeSync.sync(this@MainActivity, ui.appIcon) }

            KettuTheme(
                appearance = ui.appearance,
                textSizeStep = ui.textSizeStep,
                languageVersion = ui.languageVersion,
                appIcon = ui.appIcon,
                themeStore = appModel.themeStore,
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

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        AppOrientationLock.apply(this)
    }

    override fun onMultiWindowModeChanged(isInMultiWindowMode: Boolean, newConfig: Configuration) {
        super.onMultiWindowModeChanged(isInMultiWindowMode, newConfig)
        AppOrientationLock.apply(this)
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
        if ((intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) return
        if ((BuildConfig.DEBUG || BuildConfig.BENCH) && intent.getBooleanExtra("kettu_bench_stream", false)) {
            appModel.playBenchTurn()
        }
        intent.data?.let { uri ->
            if (appModel.handleShortcutUri(uri.toString())) return
            appModel.handleIncomingUri(uri)
            return
        }
        // Only honor extra-driven actions when signed by Kettu's own notifications or widgets.
        if (!InternalIntentAuth.verify(this, intent)) return
        val shortcutId = intent.getStringExtra(AppShortcutsController.EXTRA_SHORTCUT_ID)
        if (!shortcutId.isNullOrBlank() && appModel.handleShortcutUri(shortcutId)) {
            return
        }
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
            val pushSessionId = notice?.sessionId
            if (notice != null && !pushSessionId.isNullOrBlank()) {
                appModel.openExternalSession(
                    hostId = notice.host,
                    sessionId = pushSessionId,
                    requestIdHint = intent.getStringExtra(KettuNotificationManager.EXTRA_REQUEST_ID),
                )
                return
            }
        }
        if (intent.getBooleanExtra(AppShortcutsController.EXTRA_OPEN_SEARCH, false)) {
            appModel.openExternalShortcut(ExternalShortcutDestination.Search())
            return
        }
        if (intent.getBooleanExtra(AppShortcutsController.EXTRA_OPEN_PAIRING, false)) {
            appModel.openExternalShortcut(ExternalShortcutDestination.ScanPairingCode)
            return
        }
        if (intent.getBooleanExtra(LiveUpdatesController.EXTRA_OPEN_OVERVIEW, false)) {
            appModel.navigateTo(AppRoute.Overview)
            return
        }
        if (intent.getBooleanExtra(AppUpdateDownloadService.EXTRA_OPEN_APP_UPDATE, false)) {
            val autoInstall = intent.getBooleanExtra(AppUpdateDownloadService.EXTRA_AUTO_INSTALL_UPDATE, false)
            appModel.openAppUpdateFromNotification(autoLaunchInstaller = autoInstall)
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
            val typed = intent.getStringExtra(KettuNotificationManager.EXTRA_TYPED_ANSWER)
            val requestId = intent.getStringExtra(KettuNotificationManager.EXTRA_REQUEST_ID)
            if (typed != null && requestId != null) {
                appModel.openTypedAnswer(hostId, sessionId, requestId, typed)
                return
            }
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
    val lockFailure by lock.lockFailure.collectAsState()
    val focusManager = LocalFocusManager.current
    val lifecycleOwner = LocalLifecycleOwner.current

    // When returning from Android security settings after setting up a screen lock, clear the
    // unavailability notice and immediately prompt to unlock.
    DisposableEffect(lifecycleOwner, activity, lock) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME &&
                lock.locked.value &&
                lock.lockFailure.value?.needsDeviceSetup == true &&
                BiometricHelper.isAvailable(activity)
            ) {
                lock.clearLockFailure()
                lock.unlock(activity, KettuStrings.t("Unlock Kettu"))
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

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

        RecentsPrivacyBlurOverlay(lock = lock)

        AnimatedVisibility(
            visible = locked,
            enter = fadeIn(),
            exit = fadeOut(),
        ) {
            KettuLockCoverScreen(
                onUnlock = { lock.unlock(activity, KettuStrings.t("Unlock Kettu")) },
                failure = lockFailure,
                onOpenSecuritySettings = { openDeviceSecuritySettings(activity) },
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

/**
 * 根界面入口委托，由 `ui/main/MainScreen.kt` 替换实现。
 */
@Composable
internal fun KettuRootEntry(app: AppModel, activity: AppCompatActivity) {
    cn.sparkon.tutti.ui.main.KettuAppRoot(app = app, activity = activity)
}
