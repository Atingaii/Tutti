package cn.sparkon.tutti.app

import android.content.Context
import android.graphics.BitmapFactory
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import androidx.browser.customtabs.CustomTabsIntent
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.Stable
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ProcessLifecycleOwner
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.BuildConfig
import cn.sparkon.tutti.system.AndroidSecureStore
import cn.sparkon.tutti.system.ApkInstallController
import cn.sparkon.tutti.system.AppIconSwitcher
import cn.sparkon.tutti.system.AppLockController
import cn.sparkon.tutti.system.AppUpdateController
import cn.sparkon.tutti.system.BackgroundTaskHold
import cn.sparkon.tutti.system.BackgroundWords
import cn.sparkon.tutti.system.BotReplyCatchUpTracker
import cn.sparkon.tutti.system.BotWorkKeepAliveCounts
import cn.sparkon.tutti.system.CachedPendingApproval
import cn.sparkon.tutti.system.CrashReports
import cn.sparkon.tutti.system.KeepAlivePolicy
import cn.sparkon.tutti.system.KettuAppIcon
import cn.sparkon.tutti.system.KettuKeepAliveService
import cn.sparkon.tutti.system.KettuNotificationManager
import cn.sparkon.tutti.system.LivePendingApproval
import cn.sparkon.tutti.system.LiveSessionDigest
import cn.sparkon.tutti.system.LiveSessionSnapshot
import cn.sparkon.tutti.system.LiveUpdateMarkdown
import cn.sparkon.tutti.system.LiveUpdateReducer
import cn.sparkon.tutti.system.LiveUpdateState
import cn.sparkon.tutti.system.LiveUpdatesController
import cn.sparkon.tutti.system.NoticeWords
import cn.sparkon.tutti.system.NotificationActionReceiver
import cn.sparkon.tutti.system.NotificationReplySupport
import cn.sparkon.tutti.system.PendingWidgetApprovalCache
import cn.sparkon.tutti.system.SharedPreferencesBotReplyCatchUpStore
import cn.sparkon.tutti.system.WebRtcPeerSystem
import cn.sparkon.tutti.theme.AppearanceMode
import cn.sparkon.tutti.theme.TextSizeStep
import cn.sparkon.tutti.theme.ThemeSoundManager
import cn.sparkon.tutti.theme.ThemeStore
import cn.sparkon.tutti.ui.common.AccountAvatarRegistry
import cn.sparkon.tutti.ui.common.KettuToast
import cn.sparkon.tutti.ui.common.SiteIconRegistry
import cn.sparkon.tutti.ui.common.isDecodableAvatarImage
import cn.sparkon.tutti.ui.files.FilePreviewKind
import cn.sparkon.tutti.ui.files.FilePreviewPreferencesBackend
import cn.sparkon.tutti.ui.files.FilePreviewPreferencesStore
import cn.sparkon.tutti.ui.requests.requestHeadline
import cn.sparkon.tutti.ui.tasks.TaskScreenStateBackend
import cn.sparkon.tutti.ui.tasks.TaskScreenStateStore
import cn.sparkon.tutti.widget.WidgetPlanHostInput
import cn.sparkon.tutti.widget.WidgetRequest
import cn.sparkon.tutti.widget.WidgetSessionItem
import cn.sparkon.tutti.widget.WidgetSessionsSnapshot
import cn.sparkon.tutti.widget.WidgetSnapshotStore
import cn.sparkon.tutti.widget.buildWidgetPlanHostInput
import cn.sparkon.tutti.ui.files.FileEditorDraftStore
import cn.sparkon.tutti.ui.newsession.AndroidNewSessionAttachmentStorage
import cn.sparkon.tutti.ui.session.ThreadMediaCache
import cn.sparkon.tutti.ui.newsession.NewSessionDrafts
import cn.sparkon.tutti.widget.resolveWidgetRequest
import sh.kettu.kit.account.AccountAvatarStore
import sh.kettu.kit.account.AccountClientInfo
import sh.kettu.kit.account.AccountService
import sh.kettu.kit.account.TuttiWorkspace
import sh.kettu.kit.account.AccountServiceException
import sh.kettu.kit.account.AccountStatus
import sh.kettu.kit.account.AccountStore
import sh.kettu.kit.account.DaemonDelegationMode
import sh.kettu.kit.account.KettuAccount
import sh.kettu.kit.account.SignInCancelledException
import sh.kettu.kit.client.AccountAttachResult
import sh.kettu.kit.client.BenchThread
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.client.HostClient
import sh.kettu.kit.client.accountAttach
import sh.kettu.kit.client.outline
import sh.kettu.kit.client.removeDevice
import sh.kettu.kit.client.sessionOutputs
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.model.CachedLists
import sh.kettu.kit.model.ComposerPreferences
import sh.kettu.kit.model.DeviceCache
import sh.kettu.kit.model.DraftStore
import sh.kettu.kit.model.NoProject
import sh.kettu.kit.model.PinScope
import sh.kettu.kit.model.Project
import sh.kettu.kit.model.NewSessionDraftStore
import sh.kettu.kit.model.ExternalNavRoute
import sh.kettu.kit.model.ExternalNavTab
import sh.kettu.kit.model.ExternalNavigationAction
import sh.kettu.kit.model.ExternalNavigationPlanner
import sh.kettu.kit.model.ExternalSessionContext
import sh.kettu.kit.model.ExternalShortcutDestination
import sh.kettu.kit.model.ExternalShortcutPlan
import sh.kettu.kit.model.HomeDisplayStorageKeys
import sh.kettu.kit.model.HomeProjectLayout
import sh.kettu.kit.model.HomeProjectSort
import sh.kettu.kit.model.HomeProjectStyle
import sh.kettu.kit.model.HomeSequenceOrder
import sh.kettu.kit.model.homeProjectFoldKey
import sh.kettu.kit.model.HostAdminEvent
import sh.kettu.kit.model.HostThemes
import sh.kettu.kit.model.KettuLink
import sh.kettu.kit.model.ProviderImportLink
import sh.kettu.kit.model.PermissionRisk
import sh.kettu.kit.model.PlanLimitDisplayMode
import sh.kettu.kit.model.RunningSendMode
import sh.kettu.kit.model.SessionAttention
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.SessionView
import sh.kettu.kit.model.SessionWork
import sh.kettu.kit.model.SiteIconStore
import sh.kettu.kit.model.ThreadRequest
import sh.kettu.kit.model.resolvePermissionRisk
import sh.kettu.kit.model.waitsForTasks
import sh.kettu.kit.model.work
import sh.kettu.kit.push.HostAttention
import sh.kettu.kit.remote.ACCOUNT_ATTACH_FEATURE
import sh.kettu.kit.remote.AccountComputer
import sh.kettu.kit.remote.AccountHosts
import sh.kettu.kit.remote.ClientInfo
import sh.kettu.kit.remote.ClosingReason
import sh.kettu.kit.remote.DeviceKeyStore
import sh.kettu.kit.remote.DirectAddress
import sh.kettu.kit.remote.Discovery
import sh.kettu.kit.remote.HexCodec
import sh.kettu.kit.remote.KnownHost
import sh.kettu.kit.remote.KnownHostStore
import sh.kettu.kit.remote.ListedRegion
import sh.kettu.kit.remote.NoiseKeyPair
import sh.kettu.kit.remote.OkHttpRelaySocket
import sh.kettu.kit.remote.OwnRelayEndpoint
import sh.kettu.kit.remote.OwnRelayHosts
import sh.kettu.kit.remote.P2PPeerSystem
import sh.kettu.kit.remote.PairingCode
import sh.kettu.kit.remote.ShortPairingCode
import sh.kettu.kit.remote.PairingDevice
import sh.kettu.kit.remote.PairingException
import sh.kettu.kit.remote.Relay
import sh.kettu.kit.remote.RelayEndpoint
import sh.kettu.kit.remote.RelayPreference
import sh.kettu.kit.remote.RelayRegionService
import sh.kettu.kit.remote.RelayRegions
import sh.kettu.kit.remote.RemoteChannel
import sh.kettu.kit.remote.SecretStore
import sh.kettu.kit.remote.Welcome
import java.io.File
import java.util.Locale

/** 应用顶层阶段：首次引导或主界面。 */
enum class AppPhase { Welcome, Main }

/** Home 分组方式（按状态或按项目）。 */
enum class HomeGroupMode { Status, Project }

/** 跨应用全局状态快照。 */
@Immutable
data class AppUiState(
    val phase: AppPhase = AppPhase.Welcome,
    val section: AppSection = AppSection.Sessions,
    val hostFilter: String? = null,
    val computerMenuOpen: Boolean = false,
    val homeGroupMode: HomeGroupMode = HomeGroupMode.Status,
    val showFinishedSubAgents: Boolean = false,
    val foldedParents: Set<String> = emptySet(),
    /** 首页分组等折叠状态映射（主机组键为 `host:$hostId`，展开树项目键为 `project:$hostId/$path`）。 */
    val homeFolds: Map<String, Boolean> = emptyMap(),
    /** 本机保存的主机自定义顺序（仅影响当前设备上的展示顺序，不回写远端主机）。 */
    val hostOrder: List<String> = emptyList(),
    /** 首页项目布局偏好：按电脑分组（默认）或平铺列表。 */
    val homeProjectLayout: HomeProjectLayout = HomeProjectLayout.COMPUTER,
    /** 首页项目浏览样式偏好：两层项目列表（默认）或桌面同款展开树。 */
    val homeProjectStyle: HomeProjectStyle = HomeProjectStyle.DRILLDOWN,
    /** 首页项目排序偏好：自定义拖拽（默认）、最近活跃或按名称。 */
    val homeProjectSort: HomeProjectSort = HomeProjectSort.CUSTOM,
    /** 首页是否显示尚无任何会话的空项目（默认开启）。 */
    val homeShowEmptyProjects: Boolean = true,
    /** 首页是否显示顶部 Bots 区块的显式偏好：`null` 为默认自动态（有 Bot 显示、0 个 Bot 不占位）。 */
    val homeShowBots: Boolean? = null,
    /** 平铺模式下本机保存的跨主机项目自定义拖拽顺序（key 为 `hostId/projectPath` 或 `hostId/:none`）。 */
    val homeFlatProjectOrder: List<String> = emptyList(),
    val pinnedBots: Set<String> = emptySet(),
    val botSortMode: BotSortMode = BotSortMode.LastConversation,
    /** Per-device ordered Bot keys (`"$hostId/$botId"`) for Home's horizontal Bots strip. */
    val homeBotOrder: List<String> = emptyList(),
    val localMode: Boolean = false,
    val relayEnabled: Boolean = true,
    val preferredRelay: RelayPreference = RelayPreference.Automatic,
    /** 本机加密保存的自建中继发现配置非敏感摘要（免登录可用，绝不含完整密钥）。 */
    val ownRelayDiscovery: OwnRelayDiscoverySummary? = null,
    /** All saved independent self-hosted relay discovery summaries (0..8). */
    val ownRelayDiscoveries: List<OwnRelayDiscoverySummary> = listOfNotNull(ownRelayDiscovery),
    val appearance: AppearanceMode = AppearanceMode.System,
    val textSizeStep: TextSizeStep? = null,
    val showTabBarLabels: Boolean = false,
    val language: String = "system",
    val languageVersion: Int = 0,
    val appIcon: KettuAppIcon = KettuAppIcon.Default,
    val chosenDeviceName: String? = null,
    val planLimitDisplayMode: PlanLimitDisplayMode = PlanLimitDisplayMode.USED,
    val returnToSend: Boolean = false,
    val runningSendMode: RunningSendMode = RunningSendMode.QUEUE,
    val toast: KettuToast? = null,
    val starDismissed: Boolean = false,
    val pendingAuthConfirmUrl: String? = null,
    /** A pairing link opened during the onboarding, for its pairing page to connect with. */
    val openedPairingLink: OpenedPairingLink? = null,
    val hosts: List<HostModel> = emptyList(),
    val otherAccountHostCount: Int = 0,
) {
    /** 查询首页指定折叠键当前是否处于展开状态（未记录时采用 [defaultOpen]）。 */
    fun isHomeFoldOpen(key: String, defaultOpen: Boolean = true): Boolean = homeFolds[key] ?: defaultOpen
}

/** Contextual navigation replacement dispatched by [ExternalNavigationPlanner]. */
data class ExternalNavCommand(
    val id: Long = System.nanoTime(),
    val section: AppSection,
    val stack: List<AppRoute>,
    val needsBackfill: Boolean = false,
)

/** A pairing link another app opened: its code, or null for a link without one. */
data class OpenedPairingLink(
    val code: String?,
    val fromExternalLink: Boolean = false,
    val id: Long = System.nanoTime(),
)

/** The account's computers with their state, and what the relay said of them. */
data class AccountComputerList(val rows: List<AccountComputer>, val relay: AccountHosts)

/**
 * 基于 AndroidKeyStore 的 `SecretStore` 适配，对接 `:kettu-kit` 的设备私钥与账号令牌管理。
 */
private class KeyStoreSecretBridge(private val vault: AndroidSecureStore) : SecretStore {
    private val lock = Any()
    override fun read(account: String): ByteArray? = synchronized(lock) { vault.getBytes(account) }
    override fun add(secret: ByteArray, account: String): ByteArray = synchronized(lock) {
        val existing = vault.getBytes(account)
        if (existing != null) return existing
        vault.putBytes(account, secret)
        secret.copyOf()
    }
    override fun write(secret: ByteArray, account: String) = synchronized(lock) { vault.putBytes(account, secret) }
    override fun delete(account: String) = synchronized(lock) { vault.remove(account) }
}

/**
 * Kettu Android 全局根状态管理器（1:1 复刻 iOS AppModel.swift）。
 * 统一管理多台主机连接、账号与中继、本地离线缓存、生物识别锁、通知/小组件联动与所有持久化设置。
 */
@Stable
class AppModel(val context: Context) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val prefs = context.getSharedPreferences("kettu_app_prefs", Context.MODE_PRIVATE)
    private val botPrefsStore = BotPreferencesStore(
        object : BotPreferencesBackend {
            override fun readPinnedBots(): Set<String> =
                prefs.getStringSet(KEY_PINNED_BOTS, emptySet())?.toSet() ?: emptySet()

            override fun writePinnedBots(keys: Set<String>) {
                prefs.edit().putStringSet(KEY_PINNED_BOTS, HashSet(keys)).apply()
            }

            override fun readSortMode(): String? = prefs.getString(KEY_BOT_SORT_MODE, null)

            override fun writeSortMode(rawValue: String) {
                prefs.edit().putString(KEY_BOT_SORT_MODE, rawValue).apply()
            }
        },
    )
    private val filePreviewPrefs = FilePreviewPreferencesStore(
        object : FilePreviewPreferencesBackend {
            override fun readBoolean(key: String, defaultValue: Boolean): Boolean =
                prefs.getBoolean(key, defaultValue)

            override fun writeBoolean(key: String, value: Boolean) {
                prefs.edit().putBoolean(key, value).apply()
            }
        },
    )
    val taskScreenState = TaskScreenStateStore(
        object : TaskScreenStateBackend {
            override fun readDefaultViewMode(): String? = prefs.getString(KEY_TASK_DEFAULT_VIEW_MODE, null)

            override fun writeDefaultViewMode(rawValue: String) {
                prefs.edit().putString(KEY_TASK_DEFAULT_VIEW_MODE, rawValue).apply()
            }

            override fun readTaskViewModes(): Map<String, String> {
                val raw = prefs.getString(KEY_TASK_VIEW_MODES, null) ?: return emptyMap()
                return runCatching { KettuJson.decodeFromString<Map<String, String>>(raw) }
                    .getOrDefault(emptyMap())
            }

            override fun writeTaskViewModes(modes: Map<String, String>) {
                prefs.edit().putString(KEY_TASK_VIEW_MODES, KettuJson.encodeToString(modes)).apply()
            }
        },
    )
    val stoppedWorkflowBanners = StoppedWorkflowBannerStore(
        object : StoppedWorkflowBannerBackend {
            override fun readDismissedKeys(): Set<String> =
                prefs.getStringSet(KEY_DISMISSED_STOPPED_WORKFLOWS, emptySet())?.toSet() ?: emptySet()

            override fun writeDismissedKeys(keys: Set<String>) {
                prefs.edit().putStringSet(KEY_DISMISSED_STOPPED_WORKFLOWS, HashSet(keys)).apply()
            }
        },
    )

    val secureStore = AndroidSecureStore(context)
    private val secretBridge = KeyStoreSecretBridge(secureStore)
    val ownRelayDiscoveryStore = OwnRelayDiscoveryStore(secretBridge)
    val deviceKeyStore = DeviceKeyStore(secretBridge)
    val knownHostStore = KnownHostStore(File(context.filesDir, "known_hosts.json"))
    val deviceCache = DeviceCache(File(context.cacheDir, "kettu_device_cache"))
    val drafts = DraftStore(File(context.filesDir, "drafts"))
    internal val newSessionDrafts = NewSessionDraftStore(File(context.filesDir, "new-session")).let { store ->
        NewSessionDrafts(store, AndroidNewSessionAttachmentStorage(context, store.filesFolder), scope)
    }
    internal val fileEditorDrafts = FileEditorDraftStore.forContext(context)
    val siteIcons: SiteIconStore = run {
        val validator: (ByteArray) -> Boolean = { bytes ->
            runCatching {
                val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
                opts.outWidth > 0 && opts.outHeight > 0
            }.getOrDefault(false)
        }
        val httpClient = SiteIconStore.defaultHttpClient()
        SiteIconStore(
            folder = File(context.cacheDir, "favicons"),
            validate = validator,
            scope = scope,
            fetch = SiteIconStore.okHttpFetcher(client = httpClient, validate = validator),
        )
    }
    val accountAvatars: AccountAvatarStore = run {
        val validator: (ByteArray) -> Boolean = ::isDecodableAvatarImage
        // Stored under filesDir rather than cacheDir so OS cache cleaners or expired third-party
        // HTTP Cache-Control headers never drop a signed-in user's avatar.
        AccountAvatarStore(
            folder = File(context.filesDir, "account_avatars"),
            validate = validator,
            scope = scope,
            fetch = AccountAvatarStore.okHttpFetcher(validate = validator),
        )
    }
    val lock = AppLockController(context)
    val themeStore = ThemeStore.getInstance(context)
    val notifications = KettuNotificationManager(context, soundManager = themeStore.soundManager)
    internal val botReplyCatchUp = BotReplyCatchUpTracker(SharedPreferencesBotReplyCatchUpStore(context))
    private val botCatchUpJobs = HashMap<String, Job>()
    val liveUpdates = LiveUpdatesController(
        context = context,
        scope = scope,
        onTransientExpired = { syncWidgetsAndLiveNotifications() },
        onActiveHeartbeatCheck = { refreshActiveHostsForLiveUpdates() },
    )
    val crashReports = CrashReports(context)
    private val foregroundState = AppForegroundState(
        processLifecycleInForeground = ::isProcessLifecycleForeground,
    )
    val updater = AppUpdateController(
        context = context,
        isAppInForeground = { foregroundState.isInForeground() },
    )
    val apkInstaller = ApkInstallController(
        context = context,
        scope = scope,
    )
    val fleetUpdates = FleetUpdateController(this)
    val requests = RequestStore(scope, onAsksRead = ::dropGoneApproval)
    val agentInbox = AgentInboxStore(scope)
    val pairingRequests: PairingRequestsController = PairingRequestsController(
        scope = scope,
        hostsProvider = { hostModels.values.map { HostModelPairingHandle(it) } },
        onToast = { message -> showToast(message) },
        onNotifyDiscovery = { host, requestId, deviceName ->
            if (!foregroundState.isInForeground()) {
                notifications.showDiscoveryRequestNotification(
                    hostId = host.id,
                    hostName = host.displayName,
                    requestId = requestId,
                    deviceName = deviceName,
                )
            }
        },
        onCancelDiscoveryNotice = { hostId, requestId ->
            notifications.cancelDiscoveryRequest(hostId, requestId)
        },
    )

    val accountService = AccountService(baseUrl = TuttiWorkspace.ORIGIN)
    val account = KettuAccount(
        workspace = TuttiWorkspace(deviceKeyStore, knownHostStore, BuildConfig.VERSION_NAME),
        service = accountService,
        store = AccountStore(secretBridge),
        clientProvider = {
            buildAccountClientInfo(
                chosenDeviceName = prefs.getString("chosenDeviceName", null),
            )
        },
        language = { if (KettuStrings.isChinese()) "zh-CN" else "en" },
    )
    val regions = RelayRegionService(
        main = TuttiWorkspace.ORIGIN,
        file = File(context.filesDir, "relay_regions.json"),
        accessToken = { null },
        exchangeRelayToken = { account.relayToken() },
        initialPreference = RelayPreference.fromRawValue(prefs.getString("preferredRelay", null))
            .normalizeOfficialOnly(),
    )
    private val peerSystem = WebRtcPeerSystem(context.applicationContext) {
        listOf("stun:stun.cloudflare.com:3478")
    }

    val clientInfo: ClientInfo
        get() = ClientInfo(
            kind = "android",
            version = BuildConfig.VERSION_NAME,
            platform = "android ${Build.VERSION.RELEASE}",
            account = (account.status.value as? AccountStatus.SignedIn)?.account?.profile?.id,
        )

    private val _state = MutableStateFlow(loadInitialState())
    val state: StateFlow<AppUiState> = _state.asStateFlow()

    private val _regionSnapshot = MutableStateFlow(RelayRegionService.Snapshot())
    val regionSnapshot: StateFlow<RelayRegionService.Snapshot> = _regionSnapshot.asStateFlow()

    private val _navigationQueue = MutableStateFlow<AppRoute?>(null)
    val pendingRoute: StateFlow<AppRoute?> = _navigationQueue.asStateFlow()

    private val _externalNavQueue = MutableStateFlow<ExternalNavCommand?>(null)
    val pendingExternalNav: StateFlow<ExternalNavCommand?> = _externalNavQueue.asStateFlow()

    /** Latest tab stacks reported by the active Compose navigation host for warm-launch preservation. */
    @Volatile
    private var activeTabStacks: Map<AppSection, List<AppRoute>> = emptyMap()

    /** Monotonic counter incremented whenever the visible tab or route stack changes. */
    @Volatile
    private var navigationEpoch: Long = 0L

    /** Session awaiting silent parent backfill after a cold-start external launch. */
    @Volatile
    private var pendingBackfillSession: Pair<String, String>? = null

    /** 等待系统浏览器 OAuth 重定向回调的挂起点。 */
    private var pendingOAuthCallback: CompletableDeferred<String>? = null
    private var oauthResumeCancelJob: Job? = null
    @Volatile private var ignoreNextResumeOAuthCancel: Boolean = false
    private var incomingLinkJob: Job? = null
    private val hostModels = LinkedHashMap<String, HostModel>()

    /** The open question about removing a worktree, wherever it was asked. */
    val worktreeQuestions = WorktreeQuestions(hostById = { hostModels[it] })

    /** 正在扫码/粘贴配对且准备由 hostModels 直接接管的通道，避免保存 KnownHost 后触发双连接竞态。 */
    private val pendingAdoptedChannels = java.util.concurrent.ConcurrentHashMap<String, RemoteChannel>()
    private val demoHostIds = LinkedHashSet<String>()
    private var demoChannel: FixtureChannel? = null
    private val liveUpdateReducer = LiveUpdateReducer()
    private val liveDigestsByKey = LinkedHashMap<String, LiveSessionDigest>()
    private val liveOutlineFetchedTurnByKey = LinkedHashMap<String, String>()
    private val liveOutputsFetchedPlanByKey = LinkedHashMap<String, String>()
    private val liveOutputsFetchedTerminalByKey = LinkedHashMap<String, String>()
    private val liveDigestInFlightKeys = LinkedHashSet<String>()
    /** 记录各会话最新待审批请求的快捷操作载荷与可读摘要，供流体云展开卡片挂载快捷审批按钮。 */
    private val livePendingApprovalsByKey = java.util.concurrent.ConcurrentHashMap<String, LivePendingApproval>()
    @Volatile
    private var keepAliveManuallyStoppedInBackground: Boolean = false
    private var keepAliveGraceTimerJob: Job? = null
    private val backgroundTaskHold = BackgroundTaskHold()
    private var backgroundHoldTimerJob: Job? = null
    /** True once visible host models have been populated from [knownHostStore] or demo fixtures. */
    @Volatile
    private var visibleHostsInitialized: Boolean = false

    private data class PendingWidgetSync(
        val sessionsSnapshot: WidgetSessionsSnapshot,
        val visibleHostsInitialized: Boolean,
        val planHosts: List<WidgetPlanHostInput>,
        val planDisplayMode: String,
    )

    private val widgetSyncLock = Any()
    private var pendingWidgetSync: PendingWidgetSync? = null
    private var widgetSyncJob: Job? = null

    init {
        KettuStrings.currentLocale = _state.value.language
        SiteIconRegistry.attach(siteIcons)
        AccountAvatarRegistry.attach(accountAvatars)
        // 启动阶段异步预热会话草稿到内存，避免点击会话转场首帧在主线程同步读盘
        drafts.warmUpAsync()
        newSessionDrafts.store.warmUpAsync()
        scope.launch(Dispatchers.IO) {
            ThreadMediaCache.forCacheDir(context.cacheDir).prune()
        }
        crashReports.install()
        notifications.ensureChannels()
        wireNotificationQuickAnswer()
        wireLiveUpdatesHooks()
        observeRegions()
        observeAccountAndHosts()
        observeNetworkChanges()
        // 冷启动后延迟 2.5 秒静默检查 Android 新版本（6 小时内自动节流，不拖慢首屏绘制）
        scope.launch {
            // A bench build never asks, so no update dialog covers what the benches tap.
            if (BuildConfig.BENCH) return@launch
            delay(2_500L)
            while (isActive) {
                updater.checkForUpdates(manual = false)
                delay(60L * 60L * 1000L)
            }
        }
    }

    private fun loadInitialState(): AppUiState {
        val welcomeDone = prefs.getBoolean("welcomeFinished", false) ||
            knownHostStore.hosts.isNotEmpty() ||
            // There were computers, so this is no first start; Home says what became of them.
            !knownHostStore.readout.value.complete ||
            // An onboarding left midway after signing in comes back to its step.
            (account.status.value is AccountStatus.SignedIn && !prefs.contains(ONBOARDING_STEPS))
        val savedComputerFilter = prefs.getString(KEY_COMPUTER_FILTER, null)
            ?.takeIf { id -> knownHostStore.hosts.any { it.id == id } }
        val savedBotOrder = prefs.getString(KEY_HOME_BOT_ORDER, null)
            ?.split('\n')
            ?.filter { it.isNotBlank() }
            .orEmpty()
        val savedOwnRelays = ownRelayDiscoveryStore.summaries()
        return AppUiState(
            phase = if (welcomeDone) AppPhase.Main else AppPhase.Welcome,
            hostFilter = savedComputerFilter,
            homeGroupMode = if (prefs.getString("homeGroupMode", "status") == "project") HomeGroupMode.Project else HomeGroupMode.Status,
            showFinishedSubAgents = prefs.getBoolean("showFinishedSubAgents", false),
            foldedParents = prefs.getStringSet("foldedParents", emptySet())?.toSet() ?: emptySet(),
            homeFolds = readBooleanMapPref(KEY_HOME_FOLDS),
            hostOrder = readStringListPref(HomeDisplayStorageKeys.HOST_ORDER),
            homeProjectLayout = HomeProjectLayout.fromRawValue(
                prefs.getString(HomeDisplayStorageKeys.PROJECT_LAYOUT, null),
            ),
            homeProjectStyle = HomeProjectStyle.fromRawValue(
                prefs.getString(HomeDisplayStorageKeys.PROJECT_STYLE, null),
            ),
            homeProjectSort = HomeProjectSort.fromRawValue(
                prefs.getString(HomeDisplayStorageKeys.PROJECT_SORT, null),
            ),
            homeShowEmptyProjects = prefs.getBoolean(HomeDisplayStorageKeys.SHOW_EMPTY_PROJECTS, true),
            homeShowBots = if (prefs.contains(HomeDisplayStorageKeys.SHOW_BOTS)) {
                prefs.getBoolean(HomeDisplayStorageKeys.SHOW_BOTS, false)
            } else {
                null
            },
            homeFlatProjectOrder = readStringListPref(HomeDisplayStorageKeys.FLAT_PROJECT_ORDER),
            pinnedBots = botPrefsStore.pinnedBots(),
            botSortMode = botPrefsStore.sortMode(),
            homeBotOrder = savedBotOrder,
            localMode = prefs.getBoolean("localMode", false),
            relayEnabled = prefs.getBoolean("relayEnabled", true),
            preferredRelay = loadNormalizedOfficialPreference(),
            ownRelayDiscovery = savedOwnRelays.firstOrNull(),
            ownRelayDiscoveries = savedOwnRelays,
            appearance = AppearanceMode.fromKey(prefs.getString("appearance", "system")),
            textSizeStep = if (prefs.contains("textSizeStep")) TextSizeStep.fromIndex(prefs.getInt("textSizeStep", 3)) else null,
            showTabBarLabels = prefs.getBoolean(KEY_SHOW_TAB_BAR_LABELS, false),
            language = prefs.getString("language", "system") ?: "system",
            appIcon = AppIconSwitcher.current(context),
            chosenDeviceName = prefs.getString("chosenDeviceName", null),
            planLimitDisplayMode = PlanLimitDisplayMode.resolve(
                prefs.getString(PlanLimitDisplayMode.STORAGE_KEY, null),
            ),
            returnToSend = prefs.getBoolean(ComposerPreferences.RETURN_TO_SEND_KEY, false),
            runningSendMode = RunningSendMode.resolve(
                prefs.getString(RunningSendMode.STORAGE_KEY, null),
            ),
            starDismissed = prefs.getBoolean("starDismissed", false),
        )
    }

    private fun wireNotificationQuickAnswer() {
        NotificationActionReceiver.onQuickAnswer = { hostId, sessionId, requestId, optionId, allow, onAccepted, onSettled ->
            hostModels[hostId]?.answerFromNotification(
                sessionId = sessionId,
                requestId = requestId,
                allowOptionId = optionId,
                allow = allow,
                onAccepted = onAccepted,
                onSettled = onSettled,
            ) ?: onSettled()
        }
        NotificationActionReceiver.onQuestionAnswer = question@{ hostId, sessionId, requestId, answer, onAccepted, onSettled ->
            val host = hostModels[hostId]
            val typed = answer.text
            if (host != null) {
                host.answerQuestionFromNotification(
                    sessionId = sessionId,
                    requestId = requestId,
                    answer = answer,
                    onAccepted = onAccepted,
                    onSettled = onSettled,
                )
            } else {
                onSettled()
                if (typed == null) return@question
                // The computer is not among the paired ones, or they could not be read yet.
                onAccepted()
                notifications.showTypedAnswerUnused(hostId, sessionId, requestId, TypedAnswer(typed))
            }
        }
    }

    private fun wireLiveUpdatesHooks() {
        // 冷启动先撤销上一已终止进程可能遗留在系统通知栏的孤儿流体云与旧版等待通知，
        // 待拿到远端在线权威快照后再按真实活跃任务重建，杜绝已结束任务继续挂卡计时。
        liveUpdates.cancel()
        notifications.cancelLegacyLiveWaiting()
        notifications.onCancelLiveUpdates = {
            liveUpdateReducer.reset()
            clearAllLiveDigests()
            liveUpdates.cancel()
        }
        notifications.onKeepAlivePreferenceChanged = {
            if (notifications.keepAliveInBackgroundEnabled) {
                keepAliveManuallyStoppedInBackground = false
            }
            syncWidgetsAndLiveNotifications()
        }
        KettuKeepAliveService.liveUpdateProvider = {
            liveUpdates.currentActiveNotification()
        }
        NotificationActionReceiver.onLiveUpdateDismissed = { dismissedKey ->
            scope.launch {
                liveUpdateReducer.dismissTransient(dismissedKey)
                syncWidgetsAndLiveNotifications()
            }
        }
        NotificationActionReceiver.onKeepAliveStoppedByUser = {
            scope.launch {
                onKeepAliveStoppedByUser()
            }
        }
        // Refresh widgets and Live Updates whenever app lock or approval verification changes.
        lock.onAuthFailure = { failure -> showToast(failure.message) }
        scope.launch {
            lock.confirmApprovals.drop(1).collect {
                syncWidgetsAndLiveNotifications()
            }
        }
        scope.launch {
            lock.lockApp.drop(1).collect {
                syncWidgetsAndLiveNotifications()
            }
        }
    }

    /**
     * Shows what a computer says needs the user, as its own window would, while this process
     * lives: by this device's choices for that computer, never for the session on screen, and a
     * finished turn only when no one saw it end.
     */
    fun onAttention(host: HostModel, attention: HostAttention) {
        if (attention.kind == HostAttention.Kind.PERMISSION) requests.rereadSession(host, attention.sessionId)
        if (!notifications.enabled || !notifications.hasPermission()) return
        scope.launch {
            val choices = host.notificationChoices()
            val wanted = when (attention.kind) {
                HostAttention.Kind.PERMISSION -> choices.permission
                HostAttention.Kind.TURN_ENDED -> choices.turnEnded
                HostAttention.Kind.ERROR -> choices.errors
                HostAttention.Kind.ROUTINE_ENDED -> choices.routines
            }
            if (!wanted || attention.sessionId in choices.muted) return@launch
            val summary = host.sessionSummary(attention.sessionId)
            val isReplyAttention = attention.kind == HostAttention.Kind.TURN_ENDED ||
                attention.kind == HostAttention.Kind.ERROR
            if (foregroundState.isInForeground() && host.isShowing(attention.sessionId)) {
                if (isReplyAttention) botReplyCatchUp.markLiveNotified(host.id, attention.sessionId, summary)
                return@launch
            }
            if (attention.kind == HostAttention.Kind.TURN_ENDED &&
                summary != null && summary.attention != SessionAttention.UNREAD
            ) {
                botReplyCatchUp.markLiveNotified(host.id, attention.sessionId, summary)
                return@launch
            }
            val hostName = host.state.value.name
            val agentName = summary?.let { host.state.value.agentName(it.agentId) }
            val soundScenario = ThemeSoundManager.scenarioFor(attention, summary)
            val words = NoticeWords.of(attention)
            if (attention.kind == HostAttention.Kind.PERMISSION) {
                val waitingReqs = requests.state.value
                    .waitingRequestsFor(host.id, attention.sessionId, host.answers.of(attention.sessionId))
                val isQuestionNotice = NotificationReplySupport.isQuestionAttention(attention)
                val cachedDestructiveReq = if (isQuestionNotice) {
                    null
                } else {
                    waitingReqs
                        .filterIsInstance<ThreadRequest.Permission>()
                        .firstOrNull { resolvePermissionRisk(it.permission, it.tool.toolKind) == PermissionRisk.DESTRUCTIVE }
                }
                val cachedQuestionReq = if (isQuestionNotice) {
                    NotificationReplySupport.matchAttentionQuestion(attention, waitingReqs)
                } else {
                    null
                }
                val questionSpec = cachedQuestionReq?.let {
                    NotificationReplySupport.fromPendingQuestions(it.permission.requestId, it.questions)
                }
                val isDestructive = attention.isDestructive || cachedDestructiveReq != null
                val denyRequestId = attention.denyRequestId
                    ?: attention.allowOnce?.requestId
                    ?: cachedDestructiveReq?.permission?.requestId
                    ?: cachedQuestionReq?.permission?.requestId
                val effectiveAllowOnce = if (isDestructive) null else attention.allowOnce
                val approvalKey = "${host.id}:${attention.sessionId}"
                val cleanBody = words.body.trim().takeIf { it.isNotEmpty() }
                val approval = LivePendingApproval(
                    allowOnce = effectiveAllowOnce,
                    summary = cleanBody,
                    isDestructive = isDestructive,
                    denyRequestId = denyRequestId,
                ).heldTo(waitingReqs)
                if (effectiveAllowOnce != null || isDestructive || cleanBody != null) {
                    livePendingApprovalsByKey[approvalKey] = approval
                    syncWidgetsAndLiveNotifications()
                }
                val pendingQuestion = if (isQuestionNotice && questionSpec == null) {
                    KettuNotificationManager.PendingQuestionNotice(
                        attention = attention,
                        hostName = hostName,
                        sessionTitle = words.title,
                        summary = cleanBody.orEmpty(),
                        details = choices.details,
                        agentName = agentName,
                        soundScenario = soundScenario,
                    )
                } else {
                    null
                }
                notifications.showApprovalNotification(
                    hostId = host.id,
                    hostName = hostName,
                    sessionId = attention.sessionId,
                    sessionTitle = words.title,
                    summary = cleanBody.orEmpty(),
                    sentText = attention.body.trim(),
                    allowOnce = effectiveAllowOnce,
                    details = choices.details,
                    requireBiometricForAllow = lock.requiresUnlockToAllowExternally,
                    isDestructive = isDestructive,
                    denyRequestId = denyRequestId,
                    agentName = agentName,
                    questionSpec = questionSpec,
                    soundScenario = soundScenario,
                    kept = approval,
                    pendingQuestion = pendingQuestion,
                )
            } else {
                notifications.showSessionNotification(
                    hostId = host.id,
                    hostName = hostName,
                    sessionId = attention.sessionId,
                    title = words.title,
                    body = words.body,
                    kind = attention.kind,
                    details = choices.details,
                    agentName = agentName,
                    soundScenario = soundScenario,
                    backgroundTasks = BackgroundWords.left(attention, summary),
                )
                if (isReplyAttention) {
                    botReplyCatchUp.markLiveNotified(host.id, attention.sessionId, summary)
                }
            }
            if (summary != null) notifications.sessionChanged(host.id, summary)
        }
    }

    /** Records a live session update already seen elsewhere so reconnect catch-up skips it. */
    internal fun onLiveSessionSummary(host: HostModel, summary: SessionSummary) {
        botReplyCatchUp.markSeenOrHandledOnline(host.id, summary)
    }

    /** Marks a locally opened session as seen for Bot reply catch-up deduplication. */
    internal fun onSessionSeenForCatchUp(host: HostModel, sessionId: String) {
        botReplyCatchUp.markSessionSeen(host.id, sessionId, host.sessionSummary(sessionId))
    }

    /** Marks a locally opened Bot chat as seen for Bot reply catch-up deduplication. */
    internal fun onBotChatSeen(host: HostModel, botId: String, chatSessionId: String?) {
        val resolvedSessionId = chatSessionId?.takeIf { it.isNotBlank() }
            ?: host.state.value.bot(botId)?.let { it.defaultChat?.sessionId ?: it.mainSessionId }
            ?: return
        botReplyCatchUp.markSessionSeen(host.id, resolvedSessionId, host.sessionSummary(resolvedSessionId))
    }

    /** Clears persisted Bot reply catch-up state when a host is removed or forgotten. */
    internal fun onHostForgottenForCatchUp(hostId: String) {
        botCatchUpJobs.remove(hostId)?.cancel()
        botReplyCatchUp.forgetHost(hostId)
    }

    /**
     * Reconciles Bot replies after a host connects or reconnects, posting a one-time single or
     * grouped notification for unseen replies that arrived while disconnected.
     */
    internal fun onHostBotRepliesSynced(host: HostModel) {
        botCatchUpJobs.remove(host.id)?.cancel()
        botCatchUpJobs[host.id] = scope.launch {
            val choices = host.notificationChoices()
            val hostState = host.state.value
            val snapshots = BotReplyCatchUpTracker.collectSnapshots(
                sessions = hostState.sessions,
                bots = hostState.bots,
                mutedSessionIds = choices.muted.toSet(),
                shownSessionIds = host.shownSessionIdsSnapshot(),
                shownBotIds = host.botScreens.shownBotIds,
                appInForeground = foregroundState.isInForeground(),
            )
            val caughtUp = botReplyCatchUp.reconcileOnReconnect(
                hostId = host.id,
                snapshots = snapshots,
                notificationsAllowed = notifications.enabled && notifications.hasPermission(),
                hostTurnEndedAllowed = choices.turnEnded,
            )
            if (caughtUp.isEmpty()) return@launch

            val showsDetails = choices.details && notifications.showLockScreenDetails
            val fetchedBodies = HashMap<String, String>()
            if (showsDetails) {
                for (reply in caughtUp.take(5)) {
                    val cachedReply = host.sessionOutputs.value[reply.sessionId]?.reply
                    val text = if (!cachedReply.isNullOrBlank()) {
                        cachedReply
                    } else if (host.isOnline) {
                        kotlinx.coroutines.withTimeoutOrNull(2_000L) {
                            runCatching { host.client.sessionOutputs(reply.sessionId).reply }.getOrNull()
                        }
                    } else {
                        null
                    }
                    if (!text.isNullOrBlank()) {
                        fetchedBodies[reply.sessionId] = text
                    }
                }
            }

            val plan = BotReplyCatchUpTracker.buildNotificationPlan(
                hostId = host.id,
                hostName = hostState.name,
                replies = caughtUp,
                fetchedBodiesBySession = fetchedBodies,
                showsDetails = showsDetails,
            ) ?: return@launch

            val agentNamesBySession = caughtUp.associate { it.sessionId to hostState.agentName(it.agentId) }
            notifications.showCaughtUpBotReplies(
                hostId = host.id,
                hostName = hostState.name,
                plan = plan,
                details = choices.details,
                agentNamesBySession = agentNamesBySession,
            )
        }
    }

    /** An answer went to a request that no longer waits: says so, and reads what waits now. */
    internal fun onRequestGone(host: HostModel, sessionId: String) {
        requests.rereadSession(host, sessionId)
        val words = KettuStrings.t("This request is no longer waiting, so your answer wasn't used.")
        if (foregroundState.isInForeground()) {
            showToast(words)
        } else {
            notifications.showAnswerNotSent(host.id, sessionId, words)
        }
    }

    /** An answer typed under a notification was not used: a notification of its own keeps the text. */
    internal fun onTypedAnswerUnused(host: HostModel, sessionId: String, requestId: String, answer: TypedAnswer) {
        if (answer.why == TypedAnswer.Unused.GONE) requests.rereadSession(host, sessionId)
        notifications.showTypedAnswerUnused(host.id, sessionId, requestId, answer)
    }

    /**
     * Opens the session of a notification that keeps a typed answer. The text goes into an empty
     * composer, and the notification goes with it; a composer that holds something stays as it is,
     * and so does the notification. One put in before does not come back with an old intent.
     */
    fun openTypedAnswer(hostId: String, sessionId: String, requestId: String, text: String) {
        openExternalSession(hostId, sessionId)
        if (!notifications.keepsTypedAnswer(hostId, sessionId, requestId)) return
        if (hostModels[hostId]?.sessionModel(sessionId)?.fillEmptyDraft(text) == true) {
            notifications.cancelTypedAnswer(hostId, sessionId, requestId)
        }
    }

    /**
     * Once a session's requests were read, takes a request that is not among them off the widgets
     * and notifications, which then show one that waits.
     */
    private fun dropGoneApproval(hostId: String, sessionId: String) {
        val host = hostModels[hostId] ?: return
        val waiting = requests.state.value.waitingRequestsFor(hostId, sessionId, host.answers.of(sessionId))
        val key = "$hostId:$sessionId"
        livePendingApprovalsByKey[key]?.let {
            if (isRequestGone(it.denyRequestId ?: it.allowOnce?.requestId, waiting)) livePendingApprovalsByKey.remove(key, it)
        }
        PendingWidgetApprovalCache.get(hostId, sessionId)?.let {
            if (isRequestGone(it.requestId, waiting)) PendingWidgetApprovalCache.remove(hostId, sessionId)
        }
        val pendingQuestion = notifications.pendingQuestionNotice(hostId, sessionId)
        if (pendingQuestion != null) {
            val matched = NotificationReplySupport.matchAttentionQuestion(pendingQuestion.attention, waiting)
            if (matched != null) {
                val questionSpec = NotificationReplySupport.fromPendingQuestions(
                    matched.permission.requestId,
                    matched.questions,
                )
                val cleanSummary = pendingQuestion.summary.trim().takeIf { it.isNotEmpty() }
                val approval = LivePendingApproval(
                    allowOnce = null,
                    summary = cleanSummary,
                    isDestructive = false,
                    denyRequestId = matched.permission.requestId,
                ).heldTo(waiting)
                livePendingApprovalsByKey[key] = approval
                notifications.showApprovalNotification(
                    hostId = hostId,
                    hostName = pendingQuestion.hostName,
                    sessionId = sessionId,
                    sessionTitle = pendingQuestion.sessionTitle,
                    summary = pendingQuestion.summary,
                    sentText = pendingQuestion.attention.body.trim(),
                    allowOnce = null,
                    details = pendingQuestion.details,
                    requireBiometricForAllow = lock.requiresUnlockToAllowExternally,
                    isDestructive = false,
                    denyRequestId = matched.permission.requestId,
                    agentName = pendingQuestion.agentName,
                    questionSpec = questionSpec,
                    soundScenario = pendingQuestion.soundScenario,
                    silent = true,
                    kept = approval,
                )
                host.sessionSummary(sessionId)?.let { notifications.sessionChanged(hostId, it) }
            }
        }
        if (isRequestGone(notifications.shownRequestId(hostId, sessionId), waiting)) {
            val summary = host.sessionSummary(sessionId)
            val next = waiting.last()
            val nextQuestion = next as? ThreadRequest.Questions
            val nextQuestionSpec = nextQuestion?.let {
                NotificationReplySupport.fromPendingQuestions(it.permission.requestId, it.questions)
            }
            val nextSummary = nextQuestion?.let {
                NotificationReplySupport.questionPromptSummary(it)?.let { q -> KettuStrings.tf("Asks: %@", q) }
            } ?: requestHeadline(next)
            val nextDenyId = when (next) {
                is ThreadRequest.Permission -> next.permission.requestId
                is ThreadRequest.Questions -> next.permission.requestId
                else -> null
            }
            notifications.showApprovalNotification(
                hostId = hostId,
                hostName = host.state.value.name,
                sessionId = sessionId,
                sessionTitle = summary?.title.orEmpty(),
                summary = nextSummary,
                // Allow is offered by the computer's own notice, or once the request is open.
                allowOnce = null,
                details = host.cachedNotificationChoices.details,
                requireBiometricForAllow = lock.requiresUnlockToAllowExternally,
                denyRequestId = nextDenyId,
                agentName = summary?.let { host.state.value.agentName(it.agentId) },
                questionSpec = nextQuestionSpec,
                silent = true,
            )
            if (summary != null) notifications.sessionChanged(hostId, summary)
        }
        syncWidgetsAndLiveNotifications()
    }

    private fun observeRegions() {
        scope.launch {
            _regionSnapshot.value = regions.snapshot()
            regions.changes().collect {
                _regionSnapshot.value = regions.snapshot()
            }
        }
    }

    private fun observeAccountAndHosts() {
        val initialRegionsReady = CompletableDeferred<Unit>()
        scope.launch {
            while (true) {
                if (account.status.value is AccountStatus.SignedIn && foregroundState.isInForeground()) account.check()
                delay(30_000L)
            }
        }
        scope.launch {
            var lastSettledAccountId: String? = (account.status.value as? AccountStatus.SignedIn)?.account?.profile?.id
            var initialized = false
            account.status.collect { status ->
                val transition = PreSignInLocalState.evaluateAccountTransition(status, lastSettledAccountId)
                if (transition.ignoreTransitional) {
                    if (!initialized) {
                        applyRegionsActive()
                        initialRegionsReady.complete(Unit)
                        rebuildVisibleHosts()
                        initialized = true
                    }
                    return@collect
                }
                val signedIn = status is AccountStatus.SignedIn
                if (transition.refreshLocalStateOnSignIn) {
                    // Preserve or adopt local pre-sign-in device name and refresh saved self-hosted
                    // relay discovery entries before syncing client metadata to the account.
                    ensurePreSignInDeviceNamePreserved()
                    refreshOwnRelayDiscoveries()
                }
                if (signedIn && _state.value.localMode) {
                    prefs.edit().putBoolean("localMode", false).apply()
                    _state.update { it.copy(localMode = false) }
                }
                val signedOutReason = (status as? AccountStatus.SignedOut)?.reason
                if (signedOutReason != null) {
                    crashReports.log("account", "signed_out reason=${signedOutReason.rawValue}")
                }
                // Wait for regions.setActive before rebuilding host channels so initial relay
                // dials never observe active == false on cold start or sign-in.
                val newAccountId = transition.nextSettledAccountId
                if (newAccountId != lastSettledAccountId) regions.setActive(false)
                regions.resetWorkspaceChoices()
                if (newAccountId != null) {
                    val prefix="workspace.node.$newAccountId."
                    prefs.all.forEach { (key,value) ->
                        if(key.startsWith(prefix) && value is String) regions.setWorkspaceChoice(value,key.removePrefix(prefix))
                    }
                }
                val route = newAccountId?.let { prefs.getString("workspace.route.$it", "") }.orEmpty()
                regions.setWorkspaceChoice(route)
                applyRegionsActive()
                initialRegionsReady.complete(Unit)
                rebuildVisibleHosts()
                // Notify surviving channels of settled account transitions: drops official Kettu
                // relay sessions on sign-out/account switch while leaving direct LAN and self-hosted
                // relay sessions intact, and wakes disconnected hosts to dial with the new account.
                if (transition.notifyAccountChanged) {
                    hostModels.values.toList().forEach { it.remote?.accountChanged() }
                }
                // Sync device metadata (preserving custom local device name) after launch/sign-in/switch.
                if (signedIn) {
                    scope.launch { account.syncClientMetadata() }
                }
                lastSettledAccountId = transition.nextSettledAccountId
                initialized = true
            }
        }
        scope.launch {
            account.status
                .map { (it as? AccountStatus.SignedIn)?.account?.profile?.avatarUrl }
                .distinctUntilChanged()
                .collectLatest { avatarUrl ->
                    AccountAvatarRegistry.syncForUrl(avatarUrl)
                }
        }
        scope.launch {
            initialRegionsReady.await()
            knownHostStore.hostsFlow.collect {
                val signedIn = account.status.value is AccountStatus.SignedIn
                regions.setActive(signedIn && !_state.value.localMode && _state.value.relayEnabled)
                rebuildVisibleHosts()
            }
        }
    }

    private var regionsSyncJob: Job? = null

    private suspend fun applyRegionsActive() {
        val signedIn = account.status.value is AccountStatus.SignedIn
        val active = signedIn && !_state.value.localMode && _state.value.relayEnabled
        regions.setActive(active)
        hostModels.values.forEach {
            it.refreshRelayPolicy()
            it.maybeBackfillDaemonAccount()
        }
    }

    private fun syncRegionsActive(notifyChannels: Boolean = false) {
        regionsSyncJob?.cancel()
        regionsSyncJob = scope.launch {
            applyRegionsActive()
            if (notifyChannels) {
                hostModels.values.toList().forEach { it.remote?.relayChanged() }
            }
        }
    }

    private fun rebuildVisibleHosts(removedHostIds: Collection<String> = emptyList()) {
        val currentAccountId = (account.status.value as? AccountStatus.SignedIn)?.account?.profile?.id
        val groups = knownHostStore.accountGroups(currentAccountId)
        val desiredIds = groups.current.map { it.id }.toSet()

        // Stop host channels that are no longer visible under the active account.
        val toRemove = hostModels.keys.filter { it !in desiredIds && it !in demoHostIds }
        for (id in toRemove) {
            pairingRequests.onHostDropped(id)
            clearLiveUpdateStateForHost(id)
            taskScreenState.clearInMemoryForHost(id)
            hostModels.remove(id)?.stop()
        }

        // Start channels for newly visible hosts, adopting freshly paired channels to avoid duplicate dials.
        for (known in groups.current) {
            if (known.id !in hostModels) {
                val adopted = pendingAdoptedChannels.remove(known.id)
                val ch = adopted ?: RemoteChannel(
                    host = known,
                    clientProvider = { clientInfo },
                    deviceKey = { deviceKeyStore.key() },
                    store = knownHostStore,
                    relay = buildRelayAccess(),
                    // Use elapsedRealtime() so Doze sleep counts toward host silence detection.
                    nowMonotonicMs = { SystemClock.elapsedRealtime() },
                    peers = peerSystem,
                ).apply { setCellularOnly(lastCellularOnly) }
                hostModels[known.id] = HostModel(known, ch, deviceCache, this, drafts = drafts)
                // After the model listens: a computer on the same network is online within milliseconds.
                if (adopted == null) ch.start()
            }
        }

        val otherCount = groups.otherAccounts.values.sumOf { it.size }
        _state.update { cur ->
            val validFilter = cur.hostFilter?.takeIf { id -> hostModels.containsKey(id) }
            if (validFilter != cur.hostFilter) {
                prefs.edit().remove(KEY_COMPUTER_FILTER).apply()
            }
            cur.copy(
                hosts = orderedVisibleHosts(cur.hostOrder),
                hostFilter = validFilter,
                otherAccountHostCount = otherCount,
            )
        }
        visibleHostsInitialized = true
        syncOwnRelays((toRemove + removedHostIds).distinct())
        syncWidgetsAndLiveNotifications()
    }

    fun buildRelayAccess(): RemoteChannel.RelayAccess = RemoteChannel.RelayAccess(
        main = regions.main,
        // Matches iOS AccountModel: always obtain short-lived relay tokens through regions.token()
        // instead of sending account access tokens directly to relays.
        token = { refused -> regions.token(refused) },
        regions = regions,
        allowed = { !_state.value.localMode && _state.value.relayEnabled },
        isSignedIn = { account.status.value is AccountStatus.SignedIn },
    )

    @Volatile
    private var lastCellularOnly: Boolean = false

    /** 根据当前默认网络能力判断是否处于仅蜂窝移动网络（无 Wi-Fi / 以太网 / VPN）。 */
    private fun isCellularOnlyCapabilities(caps: NetworkCapabilities?): Boolean {
        if (caps == null) return false
        val hasCellular = caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)
        val hasLocalOrVpn = caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
            caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) ||
            caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
        return hasCellular && !hasLocalOrVpn
    }

    private fun clearIdleConnections() {
        // ConnectivityManager 回调运行在 binder 线程，需切回主线程读取 hostModels，并在 IO 线程清理旧连接池
        scope.launch(Dispatchers.IO) {
            runCatching { OkHttpRelaySocket.evictConnections() }
            runCatching { account.workspace?.evictConnections() }
            runCatching { AccountService.evictConnections() }
            runCatching { RelayRegionService.evictConnections() }
            runCatching { Discovery.evictConnections() }
        }
    }

    private fun isCellularOnlyNetwork(cm: ConnectivityManager): Boolean {
        val active = cm.activeNetwork ?: return false
        return isCellularOnlyCapabilities(cm.getNetworkCapabilities(active))
    }

    private fun linkPropertiesFingerprint(lp: LinkProperties): String {
        val iface = lp.interfaceName.orEmpty()
        val addrs = lp.linkAddresses.map { it.toString() }.sorted().joinToString(",")
        val dns = lp.dnsServers.mapNotNull { it.hostAddress }.sorted().joinToString(",")
        return "$iface|$addrs|$dns"
    }

    private fun handleNetworkTransition(decision: NetworkTransitionFilter.Decision) {
        if (decision.transition == NetworkTransitionFilter.Transition.NONE) return
        lastCellularOnly = decision.cellularOnly
        val recoveredOrChanged = decision.transition == NetworkTransitionFilter.Transition.RECOVERED ||
            decision.transition == NetworkTransitionFilter.Transition.CHANGED
        // ConnectivityManager 回调运行在 binder 线程，需切回主线程读取 hostModels，并在 IO 线程清理旧连接池
        scope.launch(Dispatchers.IO) {
            runCatching { OkHttpRelaySocket.evictConnections() }
            runCatching { account.workspace?.evictConnections() }
            runCatching { AccountService.evictConnections() }
            runCatching { AccountAvatarStore.evictConnections() }
            runCatching { RelayRegionService.evictConnections() }
            runCatching { Discovery.evictConnections() }
            if (recoveredOrChanged) {
                runCatching { regions.onNetworkRecovered() }
                runCatching { refreshAccountAvatar(force = false, resetRetry = true, cancelInFlight = true) }
            }
        }
        scope.launch {
            hostModels.values.toList().forEach { it.remote?.networkChanged(cellularOnly = decision.cellularOnly) }
            if (recoveredOrChanged) {
                lastAutoHealAtMs = 0L
                lastAutoHealCooldownMs = OFFLINE_AUTO_HEAL_COOLDOWN_MS
                healOfflineHostsIfNeeded()
            }
        }
    }

    private fun observeNetworkChanges() {
        val cm = context.getSystemService(ConnectivityManager::class.java) ?: return
        val initialNetwork = runCatching { cm.activeNetwork }.getOrNull()
        val initialCellular = runCatching {
            initialNetwork?.let { isCellularOnlyCapabilities(cm.getNetworkCapabilities(it)) } ?: false
        }.getOrDefault(false)
        lastCellularOnly = initialCellular
        val filter = NetworkTransitionFilter(
            initialNetworkHandle = initialNetwork?.networkHandle,
            initialCellularOnly = initialCellular,
        )
        val coordinator = NetworkTransitionCoordinator(
            filter = filter,
            scope = scope,
            clockMs = { SystemClock.elapsedRealtime() },
            onDecision = { decision ->
                lastCellularOnly = decision.cellularOnly
                handleNetworkTransition(decision)
            },
        )
        runCatching {
            cm.registerDefaultNetworkCallback(
                object : ConnectivityManager.NetworkCallback() {
                    override fun onAvailable(network: Network) {
                        val cellular = runCatching {
                            isCellularOnlyCapabilities(cm.getNetworkCapabilities(network))
                        }.getOrDefault(runCatching { isCellularOnlyNetwork(cm) }.getOrDefault(false))
                        coordinator.onAvailable(
                            networkHandle = network.networkHandle,
                            cellularOnly = cellular,
                        )
                    }

                    override fun onLost(network: Network) {
                        val cellular = runCatching { isCellularOnlyNetwork(cm) }.getOrDefault(false)
                        coordinator.onLost(
                            networkHandle = network.networkHandle,
                            cellularOnly = cellular,
                        )
                    }

                    override fun onCapabilitiesChanged(network: Network, networkCapabilities: NetworkCapabilities) {
                        // 仅当「是否仅蜂窝」状态发生翻转时触发切网通知，避免信号强弱波动引起无意义重探
                        val cellular = isCellularOnlyCapabilities(networkCapabilities)
                        coordinator.onCapabilitiesChanged(
                            networkHandle = network.networkHandle,
                            cellularOnly = cellular,
                        )
                    }

                    override fun onLinkPropertiesChanged(network: Network, linkProperties: LinkProperties) {
                        val cellular = runCatching {
                            isCellularOnlyCapabilities(cm.getNetworkCapabilities(network))
                        }.getOrDefault(runCatching { isCellularOnlyNetwork(cm) }.getOrDefault(false))
                        val fingerprint = runCatching { linkPropertiesFingerprint(linkProperties) }.getOrNull()
                        coordinator.onLinkPropertiesChanged(
                            networkHandle = network.networkHandle,
                            linkFingerprint = fingerprint,
                            cellularOnly = cellular,
                        )
                    }
                },
            )
        }
    }

    fun loadDemoHostIfEmpty(bench: Boolean = false) {
        if (hostModels.isNotEmpty()) return
        val nowMs = System.currentTimeMillis().toDouble()
        val demoChannel = FixtureChannel.demo(
            nowMs = nowMs,
            bench = bench,
            includeInboxSamples = !bench,
        )
        this.demoChannel = demoChannel
        val demoKnown = KnownHost(
            name = "MacBook Pro",
            publicKey = ByteArray(32) { (it + 1).toByte() },
            addresses = listOf(DirectAddress("192.168.1.42", 42420)),
            platform = "macOS",
            version = "0.1.22",
            deviceName = Build.MODEL ?: "Pixel 8",
        )
        val model = HostModel(demoKnown, demoChannel, null, this, drafts = drafts)
        demoHostIds += model.id
        hostModels[model.id] = model

        if (!bench) {
            val linuxChannel = FixtureChannel.demoLinux(nowMs = nowMs)
            val linuxKnown = KnownHost(
                name = "Ubuntu Workstation",
                publicKey = ByteArray(32) { (it + 33).toByte() },
                addresses = listOf(DirectAddress("192.168.1.88", 42420)),
                platform = "linux",
                version = "0.1.20",
                deviceName = Build.MODEL ?: "Pixel 8",
            )
            val linuxModel = HostModel(linuxKnown, linuxChannel, null, this, drafts = drafts)
            demoHostIds += linuxModel.id
            hostModels[linuxModel.id] = linuxModel

            val offlineChannel = FixtureChannel(
                fallback = { _, _ -> throw HostRpcException("offline", "Computer is offline") },
            )
            val offlineKnown = KnownHost(
                name = "build-01",
                publicKey = ByteArray(32) { (it + 65).toByte() },
                addresses = listOf(DirectAddress("192.168.1.99", 42420)),
                platform = "linux",
                version = "0.1.22",
                deviceName = Build.MODEL ?: "Pixel 8",
            )
            val offlineModel = HostModel(offlineKnown, offlineChannel, null, this, drafts = drafts)
            offlineModel.loadOfflineDemoLists(
                cached = CachedLists(
                    savedAt = (nowMs - 1_800_000.0).toLong(),
                    projects = listOf(
                        Project(
                            path = "/srv/release-pipeline",
                            name = "release-pipeline",
                            missing = false,
                            lastOpenedAt = nowMs - 2_000_000.0,
                            pinnedAt = nowMs - 2_000_000.0,
                            pinScope = PinScope.SIDEBAR,
                        ),
                        Project(
                            path = "/srv/worker-scripts",
                            name = "worker-scripts",
                            missing = false,
                            lastOpenedAt = nowMs - 5_400_000.0,
                        ),
                    ),
                    noProject = NoProject(sidebarPins = true),
                    sessions = listOf(
                        SessionSummary(
                            id = "sess-offline-1",
                            agentId = "codex",
                            projectPath = "/srv/release-pipeline",
                            scratch = false,
                            title = "Package nightly release",
                            status = SessionStatus.READY,
                            attention = SessionAttention.NONE,
                            permissionCount = 0,
                            createdAt = nowMs - 7_200_000.0,
                            updatedAt = nowMs - 1_900_000.0,
                            origin = SessionOrigin.USER,
                            branch = "release/0.1",
                            pinnedAt = nowMs - 600_000.0,
                            pinScope = PinScope.SIDEBAR,
                        ),
                        SessionSummary(
                            id = "sess-offline-2",
                            agentId = "codex",
                            projectPath = "/srv/worker-scripts",
                            scratch = false,
                            title = "Prune stale container layers",
                            status = SessionStatus.READY,
                            attention = SessionAttention.NONE,
                            permissionCount = 0,
                            createdAt = nowMs - 10_800_000.0,
                            updatedAt = nowMs - 5_400_000.0,
                            origin = SessionOrigin.USER,
                            branch = "main",
                        ),
                    ),
                ),
                lastOnlineAtMs = (nowMs - 1_800_000.0).toLong(),
            )
            demoHostIds += offlineModel.id
            hostModels[offlineModel.id] = offlineModel
        }

        visibleHostsInitialized = true
        _state.update {
            it.copy(
                phase = AppPhase.Main,
                hosts = orderedVisibleHosts(it.hostOrder),
            )
        }
    }

    /** Plays the rest of the bench session's running turn on the demo computer, at an agent's pace. */
    fun playBenchTurn() {
        val channel = demoChannel ?: return
        scope.launch(Dispatchers.Default) { BenchThread.play(channel, System.currentTimeMillis().toDouble()) }
    }

    fun hostById(id: String): HostModel? = hostModels[id]

    fun finishWelcome() {
        _state.update { it.copy(phase = AppPhase.Main, openedPairingLink = null) }
        scope.launch(Dispatchers.IO) {
            prefs.edit().putBoolean("welcomeFinished", true).remove(ONBOARDING_STEPS).commit()
        }
    }

    /** The onboarding's steps as last left, so a launch after Android ended the app comes back to them. */
    fun savedOnboardingSteps(): List<String> =
        prefs.getString(ONBOARDING_STEPS, null)?.split(',')?.filter { it.isNotEmpty() }.orEmpty()

    fun saveOnboardingSteps(steps: List<String>) {
        if (_state.value.phase != AppPhase.Welcome) return
        prefs.edit().putString(ONBOARDING_STEPS, steps.joinToString(",")).apply()
    }

    fun setSection(section: AppSection) {
        val previous = _state.value.section
        _state.update { it.copy(section = section, computerMenuOpen = false) }
        if (previous != section) {
            navigationEpoch += 1L
        }
    }

    fun setHostFilter(hostId: String?) {
        val valid = hostId?.takeIf { it.isNotBlank() && hostModels.containsKey(it) }
        val editor = prefs.edit()
        if (valid == null) editor.remove(KEY_COMPUTER_FILTER) else editor.putString(KEY_COMPUTER_FILTER, valid)
        editor.apply()
        _state.update { it.copy(hostFilter = valid, computerMenuOpen = false) }
    }

    /**
     * Picks a computer (or null for All) from [ComputerPickerSheet] or quick menu:
     * persists the filter across launches, and opens the host page immediately when that computer
     * requires a Kettu desktop update.
     */
    fun pickComputer(hostId: String?) {
        setHostFilter(hostId)
        val picked = hostId?.let { hostModels[it] } ?: return
        if (picked.state.value.needsKettuUpdate) {
            navigateTo(AppRoute.Host(picked.id))
        }
    }

    /** Persists a new per-device order for Home's horizontal Bots strip. */
    fun setHomeBotOrder(keys: List<String>) {
        val cleaned = keys.filter { it.isNotBlank() }.distinct()
        prefs.edit().putString(KEY_HOME_BOT_ORDER, cleaned.joinToString("\n")).apply()
        _state.update { it.copy(homeBotOrder = cleaned) }
    }

    /** Moves [key] immediately before [beforeKey] (or to end when null) in Home's Bots strip. */
    fun moveHomeBot(key: String, beforeKey: String?, currentVisibleKeys: List<String>) {
        if (key == beforeKey) return
        val base = currentVisibleKeys.toMutableList()
        val from = base.indexOf(key)
        if (from < 0) return
        val moved = base.removeAt(from)
        val insertAt = if (beforeKey != null) base.indexOf(beforeKey).takeIf { it >= 0 } ?: base.size else base.size
        base.add(insertAt, moved)
        // Preserve any keys from temporarily hidden/offline hosts at the tail.
        val tail = _state.value.homeBotOrder.filterNot { it in base }
        setHomeBotOrder(base + tail)
    }

    fun setComputerMenuOpen(open: Boolean) {
        _state.update { it.copy(computerMenuOpen = open) }
    }

    fun setHomeGroupMode(mode: HomeGroupMode) {
        prefs.edit().putString("homeGroupMode", if (mode == HomeGroupMode.Project) "project" else "status").apply()
        _state.update { it.copy(homeGroupMode = mode) }
    }

    fun toggleFoldParent(parentKey: String) {
        val next = _state.value.foldedParents.toMutableSet()
        if (!next.add(parentKey)) next.remove(parentKey)
        prefs.edit().putStringSet("foldedParents", HashSet(next)).apply()
        _state.update { it.copy(foldedParents = next) }
    }

    /** 按本机自定义主机顺序排列当前可见主机列表，一处修改同时联动首页、顶栏选择器与电脑管理页。 */
    private fun orderedVisibleHosts(savedOrder: List<String> = _state.value.hostOrder): List<HostModel> =
        HomeSequenceOrder.ordered(
            items = hostModels.values.toList(),
            savedOrder = savedOrder,
            id = { it.id },
        )

    /** 持久化并更新首页项目布局偏好（按电脑分组 / 平铺列表）。 */
    fun setHomeProjectLayout(layout: HomeProjectLayout) {
        if (_state.value.homeProjectLayout == layout) return
        prefs.edit().putString(HomeDisplayStorageKeys.PROJECT_LAYOUT, layout.rawValue).apply()
        _state.update { it.copy(homeProjectLayout = layout) }
    }

    /** 持久化并更新首页项目浏览样式偏好（两层项目列表 / 展开树）。 */
    fun setHomeProjectStyle(style: HomeProjectStyle) {
        if (_state.value.homeProjectStyle == style) return
        prefs.edit().putString(HomeDisplayStorageKeys.PROJECT_STYLE, style.rawValue).apply()
        _state.update { it.copy(homeProjectStyle = style) }
    }

    /** 持久化并更新首页项目排序偏好（自定义 / 最近活跃 / 按名称）。 */
    fun setHomeProjectSort(sort: HomeProjectSort) {
        if (_state.value.homeProjectSort == sort) return
        prefs.edit().putString(HomeDisplayStorageKeys.PROJECT_SORT, sort.rawValue).apply()
        _state.update { it.copy(homeProjectSort = sort) }
    }

    /** 持久化并更新首页是否展示无会话空项目开关。 */
    fun setHomeShowEmptyProjects(show: Boolean) {
        if (_state.value.homeShowEmptyProjects == show) return
        prefs.edit().putBoolean(HomeDisplayStorageKeys.SHOW_EMPTY_PROJECTS, show).apply()
        _state.update { it.copy(homeShowEmptyProjects = show) }
    }

    /** 持久化并更新首页是否显示顶部 Bots 区块开关。 */
    fun setHomeShowBots(show: Boolean) {
        if (_state.value.homeShowBots == show) return
        prefs.edit().putBoolean(HomeDisplayStorageKeys.SHOW_BOTS, show).apply()
        _state.update { it.copy(homeShowBots = show) }
    }

    /** 在首页编辑电脑顺序时重排当前可见主机，保留隐藏或其他账号主机的原槽位并同步联动全 App。 */
    fun moveHost(fromIndex: Int, toIndex: Int) {
        val current = _state.value
        val shownIds = current.hosts.map { it.id }
        val nextOrder = HomeSequenceOrder.move(
            fromIndex = fromIndex,
            toIndex = toIndex,
            shownIds = shownIds,
            savedOrder = current.hostOrder,
        )
        if (nextOrder == current.hostOrder) return
        writeStringListPref(HomeDisplayStorageKeys.HOST_ORDER, nextOrder)
        _state.update { cur ->
            cur.copy(
                hostOrder = nextOrder,
                hosts = orderedVisibleHosts(nextOrder),
            )
        }
    }

    /** 在首页平铺模式编辑顺序时跨主机重排项目并写入本机持久化顺序。 */
    fun moveFlatProject(shownIds: List<String>, fromIndex: Int, toIndex: Int) {
        val current = _state.value
        val nextOrder = HomeSequenceOrder.move(
            fromIndex = fromIndex,
            toIndex = toIndex,
            shownIds = shownIds,
            savedOrder = current.homeFlatProjectOrder,
        )
        if (nextOrder == current.homeFlatProjectOrder) return
        writeStringListPref(HomeDisplayStorageKeys.FLAT_PROJECT_ORDER, nextOrder)
        _state.update { it.copy(homeFlatProjectOrder = nextOrder) }
    }

    /** 将当前可见的平铺顺序写入本机自定义序列，避免从最近活跃或名称排序切入拖拽时列表跳变。 */
    fun seedFlatProjectOrder(shownIds: List<String>) {
        val current = _state.value
        val nextOrder = HomeSequenceOrder.seed(shownIds = shownIds, savedOrder = current.homeFlatProjectOrder)
        if (nextOrder == current.homeFlatProjectOrder) return
        writeStringListPref(HomeDisplayStorageKeys.FLAT_PROJECT_ORDER, nextOrder)
        _state.update { it.copy(homeFlatProjectOrder = nextOrder) }
    }

    /** 设置单个首页分组折叠状态并持久化（如主机分组键 `host:$hostId`）。 */
    fun setHomeFold(key: String, open: Boolean) {
        val current = _state.value.homeFolds
        if (current[key] == open) return
        val next = HashMap(current).apply { put(key, open) }
        writeBooleanMapPref(KEY_HOME_FOLDS, next)
        _state.update { it.copy(homeFolds = next) }
    }

    /** 批量更新首页多个分组的折叠状态（用于菜单内「全部折叠 / 全部展开」）。 */
    fun setHomeFolds(updates: Map<String, Boolean>) {
        if (updates.isEmpty()) return
        val next = HashMap(_state.value.homeFolds).apply { putAll(updates) }
        if (next == _state.value.homeFolds) return
        writeBooleanMapPref(KEY_HOME_FOLDS, next)
        _state.update { it.copy(homeFolds = next) }
    }

    /** 从 SharedPreferences 安全读取字符串序列（JSON 数组格式，兼容空值与异常数据）。 */
    private fun readStringListPref(key: String): List<String> {
        val raw = prefs.getString(key, null) ?: return emptyList()
        return runCatching { KettuJson.decodeFromString<List<String>>(raw) }
            .getOrElse { raw.split('\n').filter { it.isNotBlank() } }
    }

    /** 将字符串序列以 JSON 数组格式写入 SharedPreferences。 */
    private fun writeStringListPref(key: String, value: List<String>) {
        prefs.edit().putString(key, KettuJson.encodeToString(value)).apply()
    }

    /** 从 SharedPreferences 安全读取布尔映射（用于持久化 `homeFolds`）。 */
    private fun readBooleanMapPref(key: String): Map<String, Boolean> {
        val raw = prefs.getString(key, null) ?: return emptyMap()
        return runCatching { KettuJson.decodeFromString<Map<String, Boolean>>(raw) }.getOrDefault(emptyMap())
    }

    /** 将布尔映射以 JSON 对象格式写入 SharedPreferences。 */
    private fun writeBooleanMapPref(key: String, value: Map<String, Boolean>) {
        prefs.edit().putString(key, KettuJson.encodeToString(value)).apply()
    }

    /** Returns true when a Bot has a legacy phone-only pin mark in device preferences. */
    fun isBotLocallyPinned(hostId: String, botId: String): Boolean =
        botPrefsStore.isPinned(hostId, botId)

    /** Toggles whether a Bot is pinned at the top of Bot lists on this device. */
    fun togglePinBot(hostId: String, botId: String) {
        val next = botPrefsStore.togglePin(hostId, botId)
        _state.update { it.copy(pinnedBots = next) }
    }

    /** Explicitly pins or unpins a Bot on this device. */
    fun setBotPinned(hostId: String, botId: String, pinned: Boolean) {
        val next = botPrefsStore.setPinned(hostId, botId, pinned)
        _state.update { it.copy(pinnedBots = next) }
    }

    /** Updates the Bot list sort order across Home and Bots screens. */
    fun setBotSortMode(mode: BotSortMode) {
        if (_state.value.botSortMode == mode) return
        val saved = botPrefsStore.setSortMode(mode)
        _state.update { it.copy(botSortMode = saved) }
    }

    fun setShowFinishedSubAgents(on: Boolean) {
        prefs.edit().putBoolean("showFinishedSubAgents", on).apply()
        _state.update { it.copy(showFinishedSubAgents = on) }
    }

    fun selectWorkspaceRoute(value: String,host:String?=null) {
        val accountId = account.status.value.accountOrNull?.profile?.id ?: return
        val key=if(host==null)"workspace.route.$accountId" else "workspace.node.$accountId.$host"
        prefs.edit().putString(key, value).apply()
        regions.setWorkspaceChoice(value,host)
        hostModels.values.toList().forEach { model ->
            if (host == null || host == model.knownHost.relay?.id) model.remote?.routeSelectionChanged()
        }
    }

    fun setLocalMode(on: Boolean) {
        prefs.edit().putBoolean("localMode", on).apply()
        _state.update { it.copy(localMode = on) }
        syncRegionsActive(notifyChannels = true)
    }

    fun setRelayEnabled(on: Boolean) {
        prefs.edit().putBoolean("relayEnabled", on).apply()
        _state.update { it.copy(relayEnabled = on) }
        syncRegionsActive(notifyChannels = true)
    }

    /** Persists the user's global official relay preference, normalizing any legacy own selection. */
    fun setPreferredRelay(preference: RelayPreference) {
        val normalized = RelayDisplay.normalizeGlobalOfficialPreference(preference)
        if (_state.value.preferredRelay == normalized &&
            prefs.getString("preferredRelay", null) == normalized.rawValue
        ) {
            return
        }
        prefs.edit().putString("preferredRelay", normalized.rawValue).apply()
        _state.update { it.copy(preferredRelay = normalized) }
        scope.launch { regions.setPreference(normalized) }
    }

    /** Loads and normalizes the global official relay preference, migrating legacy own entries. */
    private fun loadNormalizedOfficialPreference(): RelayPreference {
        val stored = RelayPreference.fromRawValue(prefs.getString("preferredRelay", null))
        val normalized = RelayDisplay.normalizeGlobalOfficialPreference(stored)
        if (stored != normalized) {
            prefs.edit().putString("preferredRelay", normalized.rawValue).apply()
        }
        return normalized
    }

    /** Clears removed hosts and registers all active paired host own-relay endpoints with the region service. */
    fun syncOwnRelays(removedHostIds: Collection<String> = emptyList()) {
        val endpoints = hostModels.values.flatMap { it.ownRelayEndpoints }
        val removed = removedHostIds.toList()
        scope.launch {
            for (id in removed) {
                regions.removeHost(id)
            }
            regions.registerOwnRelays(endpoints)
        }
    }

    /** Refreshes latency measurements across all official regions and known own relays. */
    suspend fun refreshRelaySpeeds() {
        val endpoints = hostModels.values.flatMap { it.ownRelayEndpoints }
        regions.registerOwnRelays(endpoints)
        syncRegionsActive()
        regions.setForeground(true)
        regions.failed()
        regions.measureAll()
    }

    fun setAppearance(mode: AppearanceMode) {
        prefs.edit().putString("appearance", mode.key).apply()
        _state.update { it.copy(appearance = mode) }
    }

    fun setTextSizeStep(step: TextSizeStep?) {
        val editor = prefs.edit()
        if (step == null) editor.remove("textSizeStep") else editor.putInt("textSizeStep", step.index)
        editor.apply()
        _state.update { it.copy(textSizeStep = step) }
    }

    /** Controls whether the phone floating bottom tab bar shows text labels beneath icons (defaults to icon-only). */
    fun setShowTabBarLabels(show: Boolean) {
        prefs.edit().putBoolean(KEY_SHOW_TAB_BAR_LABELS, show).apply()
        _state.update { it.copy(showTabBarLabels = show) }
    }

    /** 切换语言（跟随系统 / English / 简体中文）；仅在生效展示语言真正变化时触发全量重组与系统刷新。 */
    fun setLanguage(localeCode: String) {
        val previousLocale = _state.value.language
        if (previousLocale == localeCode && KettuStrings.currentLocale == localeCode) return
        val displayChanged = effectiveLanguageChanged(previousLocale, localeCode)
        KettuStrings.currentLocale = localeCode
        prefs.edit().putString("language", localeCode).apply()
        _state.update {
            it.copy(
                language = localeCode,
                languageVersion = if (displayChanged) it.languageVersion + 1 else it.languageVersion,
            )
        }
        if (displayChanged) {
            notifications.ensureChannels()
            syncWidgetsAndLiveNotifications()
        }
    }

    fun setAppIcon(icon: KettuAppIcon) {
        AppIconSwitcher.apply(context, icon)
        _state.update { it.copy(appIcon = icon) }
        syncWidgetsAndLiveNotifications()
        showToast(KettuStrings.t("App icon updated"))
    }

    fun setChosenDeviceName(name: String?) {
        val trimmed = name?.let { sh.kettu.kit.remote.normalizedDeviceName(it) }
        prefs.edit().apply {
            if (trimmed != null) {
                putString("chosenDeviceName", trimmed)
                putBoolean(KEY_CHOSEN_DEVICE_NAME_RESET, false)
            } else {
                remove("chosenDeviceName")
                putBoolean(KEY_CHOSEN_DEVICE_NAME_RESET, true)
            }
        }.commit()
        _state.update { it.copy(chosenDeviceName = trimmed) }
        if (account.status.value is AccountStatus.SignedIn) {
            scope.launch { account.syncClientMetadata() }
        }
    }

    /**
     * Adopts a custom device name chosen on a paired computer (e.g. post-pairing sheet or device
     * rename) into `chosenDeviceName` when no global device name has been set yet, so first sign-in
     * retains the user's chosen phone name.
     */
    fun adoptDeviceNameIfUnset(name: String?) {
        val adopted = PreSignInLocalState.resolveAdoptedDeviceName(
            currentChosen = _state.value.chosenDeviceName,
            renamedTo = name,
            defaultModel = Build.MODEL,
        ) ?: return
        setChosenDeviceName(adopted)
    }

    /**
     * Preserves any existing `chosenDeviceName`, or adopts an unambiguous custom device name from
     * anonymous (`accountId == null`) paired hosts when unset and not explicitly reset.
     */
    private fun ensurePreSignInDeviceNamePreserved() {
        val existing = prefs.getString("chosenDeviceName", null)
        val explicitlyReset = prefs.getBoolean(KEY_CHOSEN_DEVICE_NAME_RESET, false)
        val resolved = PreSignInLocalState.inferDeviceNameForSignIn(
            chosenDeviceName = existing,
            explicitlyReset = explicitlyReset,
            hosts = knownHostStore.hosts,
            defaultModel = Build.MODEL,
        )
        if (resolved != null && existing != resolved) {
            prefs.edit()
                .putString("chosenDeviceName", resolved)
                .putBoolean(KEY_CHOSEN_DEVICE_NAME_RESET, false)
                .commit()
            _state.update { it.copy(chosenDeviceName = resolved) }
        } else if (existing != null && _state.value.chosenDeviceName != existing) {
            _state.update { it.copy(chosenDeviceName = existing) }
        }
    }

    /** Sets or clears a paired computer's device-local custom alias (`KnownHost.displayName`). */
    fun setHostDisplayName(hostId: String, alias: String?) {
        val host = hostModels[hostId]
        if (host != null) {
            host.updateLocalDisplayName(alias)
        } else {
            knownHostStore.setDisplayName(hostId, alias)
        }
        syncWidgetsAndLiveNotifications()
    }

    /** Persists whether plan limit percentages and rings show Used or Left across app and widgets. */
    fun setPlanLimitDisplayMode(mode: PlanLimitDisplayMode) {
        if (_state.value.planLimitDisplayMode == mode &&
            prefs.getString(PlanLimitDisplayMode.STORAGE_KEY, null) == mode.rawValue
        ) {
            return
        }
        prefs.edit().putString(PlanLimitDisplayMode.STORAGE_KEY, mode.rawValue).apply()
        _state.update { it.copy(planLimitDisplayMode = mode) }
        syncWidgetsAndLiveNotifications()
    }

    /** Persists device-local Return-key send behavior for message composers. */
    fun setReturnToSend(enabled: Boolean) {
        prefs.edit().putBoolean(ComposerPreferences.RETURN_TO_SEND_KEY, enabled).apply()
        _state.update { it.copy(returnToSend = enabled) }
    }

    /** Persists device-local default action when sending while a turn is already running. */
    fun setRunningSendMode(mode: RunningSendMode) {
        prefs.edit().putString(RunningSendMode.STORAGE_KEY, mode.rawValue).apply()
        _state.update { it.copy(runningSendMode = mode) }
    }

    fun dismissStar() {
        prefs.edit().putBoolean("starDismissed", true).apply()
        _state.update { it.copy(starDismissed = true) }
    }

    internal fun preferFilePreview(kind: FilePreviewKind): Boolean =
        filePreviewPrefs.preferPreview(kind)

    internal fun setPreferFilePreview(kind: FilePreviewKind, preferPreview: Boolean) {
        filePreviewPrefs.setPreferPreview(kind, preferPreview)
    }

    fun showToast(
        message: String,
        actionLabel: String? = null,
        actsOnTap: Boolean = false,
        onAction: (() -> Unit)? = null,
    ) {
        _state.update {
            it.copy(
                toast = KettuToast(
                    message = message,
                    actionLabel = actionLabel,
                    onAction = onAction,
                    actsOnTap = actsOnTap,
                ),
            )
        }
    }

    /**
     * Runs a user-triggered action (such as Undo or an optimistic inbox decision) on [AppModel]'s
     * long-lived [SupervisorJob] scope so closing a detail sheet or leaving a screen cannot cancel
     * the in-flight RPC.
     */
    internal fun launchPersistentAction(block: suspend () -> Unit): Job = scope.launch { block() }

    /**
     * Shows a global toast whose action runs on [AppModel]'s long-lived scope so Undo and similar
     * actions still execute after the originating screen or dialog leaves composition.
     */
    fun showAsyncToast(
        message: String,
        actionLabel: String,
        onAction: suspend () -> Unit,
    ) {
        showToast(
            message = message,
            actionLabel = actionLabel,
            onAction = {
                launchPersistentAction(onAction)
            },
        )
    }

    fun dismissToast() {
        _state.update { it.copy(toast = null) }
    }

    fun navigateTo(route: AppRoute) {
        _navigationQueue.value = route
    }

    fun consumePendingRoute() {
        _navigationQueue.value = null
    }

    fun consumePendingExternalNav() {
        _externalNavQueue.value = null
    }

    /** Keeps [AppModel] informed of the active Compose back stacks for warm-launch preservation. */
    fun updateActiveNavigationSnapshot(stacks: Map<AppSection, List<AppRoute>>) {
        val next = stacks.mapValues { it.value.toList() }
        if (next != activeTabStacks) {
            activeTabStacks = next
            navigationEpoch += 1L
        }
    }

    /** Captures the active tab, top route, and navigation epoch so deferred callbacks stay scoped. */
    fun currentNavigationPlace(): NavigationPlace {
        val section = _state.value.section
        return NavigationPlace(
            section = section,
            topRoute = activeTabStacks[section]?.lastOrNull(),
            epoch = navigationEpoch,
        )
    }

    /**
     * Opens a session from an external entry point (notification, Live Update, widget, deep link)
     * with contextual back-stack synthesis via [ExternalNavigationPlanner].
     */
    fun openExternalSession(
        hostId: String,
        sessionId: String,
        hintRoutine: Boolean = false,
        routineIdHint: String? = null,
        routineNameHint: String? = null,
        requestIdHint: String? = null,
    ) {
        if (_state.value.phase == AppPhase.Welcome && hostModels.isNotEmpty()) {
            finishWelcome()
        }
        if (!requestIdHint.isNullOrBlank()) {
            hostModels[hostId]?.sessionModel(sessionId)?.focusPendingRequest(requestIdHint)
        }
        val context = buildExternalSessionContext(hostId, sessionId, routineIdHint = routineIdHint)
        val projectStyle = _state.value.homeProjectStyle
        val currentTab = _state.value.section.toExternalTab()
        val hostStatesById = hostModels.mapValues { it.value.state.value }
        val currentStacks = activeTabStacks.entries.associate { (sec, list) ->
            sec.toExternalTab() to list.map { it.toExternalRoute(hostStatesById) }
        }
        when (
            val action = ExternalNavigationPlanner.planSession(
                currentTab = currentTab,
                currentStacks = currentStacks,
                hostId = hostId,
                sessionId = sessionId,
                context = context,
                hintRoutine = hintRoutine,
                projectStyle = projectStyle,
            )
        ) {
            ExternalNavigationAction.KeepCurrent -> {
                ensureTreeProjectExpandedForExternal(context)
            }
            is ExternalNavigationAction.Replace -> {
                ensureTreeProjectExpandedForExternal(context)
                pendingBackfillSession = if (action.needsBackfill) hostId to sessionId else null
                val section = action.tab.toAppSection()
                val routinesByHost = requests.state.value.routinesByHost
                val routes = action.stack.map {
                    it.toAppRoute(
                        routinesByHost = routinesByHost,
                        routineNameFallback = routineNameHint,
                    )
                }
                _externalNavQueue.value = ExternalNavCommand(
                    section = section,
                    stack = routes,
                    needsBackfill = action.needsBackfill,
                )
            }
        }
    }

    /** Opens a workflow task from an external entry point with contextual project parent stack. */
    fun openExternalTask(hostId: String, taskId: String) {
        if (_state.value.phase == AppPhase.Welcome && hostModels.isNotEmpty()) {
            finishWelcome()
        }
        val hostState = hostModels[hostId]?.state?.value
        val task = hostState?.tasks?.firstOrNull { it.id == taskId }
        val projectPath = task?.projectPath
        val projectKnown = !projectPath.isNullOrEmpty() &&
            hostState.projects.any { it.path == projectPath && it.archivedAt == null }
        val projectStyle = _state.value.homeProjectStyle
        val currentTab = _state.value.section.toExternalTab()
        val hostStatesById = hostModels.mapValues { it.value.state.value }
        val currentStacks = activeTabStacks.entries.associate { (sec, list) ->
            sec.toExternalTab() to list.map { it.toExternalRoute(hostStatesById) }
        }
        when (
            val action = ExternalNavigationPlanner.planTask(
                currentTab = currentTab,
                currentStacks = currentStacks,
                hostId = hostId,
                taskId = taskId,
                projectPath = projectPath,
                projectKnown = projectKnown,
                projectStyle = projectStyle,
            )
        ) {
            ExternalNavigationAction.KeepCurrent -> {
                if (projectStyle == HomeProjectStyle.TREE && !projectPath.isNullOrEmpty() && projectKnown) {
                    setHomeFold(homeProjectFoldKey(hostId, projectPath), true)
                }
            }
            is ExternalNavigationAction.Replace -> {
                if (projectStyle == HomeProjectStyle.TREE && !projectPath.isNullOrEmpty() && projectKnown) {
                    setHomeFold(homeProjectFoldKey(hostId, projectPath), true)
                }
                pendingBackfillSession = null
                val routinesByHost = requests.state.value.routinesByHost
                _externalNavQueue.value = ExternalNavCommand(
                    section = action.tab.toAppSection(),
                    stack = action.stack.map { it.toAppRoute(routinesByHost = routinesByHost) },
                    needsBackfill = false,
                )
            }
        }
    }

    /** Opens Usage tab (pushing a host-scoped page when the active computer filter points elsewhere). */
    fun openExternalUsage(hostId: String? = null) {
        if (_state.value.phase == AppPhase.Welcome && hostModels.isNotEmpty()) {
            finishWelcome()
        }
        val pushScoped = ExternalNavigationPlanner.needsHostScopedPush(hostId, _state.value.hostFilter)
        val stack = if (pushScoped && hostId != null) listOf(AppRoute.Usage(hostId)) else emptyList()
        _externalNavQueue.value = ExternalNavCommand(section = AppSection.Usage, stack = stack)
    }

    /** Opens Routines tab (pushing a host-scoped page when the active computer filter points elsewhere). */
    fun openExternalRoutines(hostId: String? = null) {
        if (_state.value.phase == AppPhase.Welcome && hostModels.isNotEmpty()) {
            finishWelcome()
        }
        val pushScoped = ExternalNavigationPlanner.needsHostScopedPush(hostId, _state.value.hostFilter)
        val stack = if (pushScoped && hostId != null) listOf(AppRoute.Routines(hostId)) else emptyList()
        _externalNavQueue.value = ExternalNavCommand(section = AppSection.Routines, stack = stack)
    }

    /**
     * Silently inserts the resolved parent (Project, NoProject, Bot, Task, or Routine) behind a
     * cold-start session once its [SessionView] or summary finishes loading.
     */
    fun backfillExternalSessionIfNeeded(
        hostId: String,
        sessionId: String,
        view: SessionView? = null,
        routineIdHint: String? = null,
    ) {
        val pending = pendingBackfillSession ?: return
        if (pending.first != hostId || pending.second != sessionId) return
        val context = buildExternalSessionContext(
            hostId = hostId,
            sessionId = sessionId,
            view = view,
            routineIdHint = routineIdHint,
        ) ?: return
        val section = _state.value.section
        val projectStyle = _state.value.homeProjectStyle
        ensureTreeProjectExpandedForExternal(context)
        val currentStack = activeTabStacks[section].orEmpty()
        val hostStatesById = hostModels.mapValues { it.value.state.value }
        val backfilled = ExternalNavigationPlanner.backfillSession(
            tab = section.toExternalTab(),
            currentStack = currentStack.map { it.toExternalRoute(hostStatesById) },
            context = context,
            projectStyle = projectStyle,
        )
        pendingBackfillSession = null
        if (backfilled != null) {
            val routinesByHost = requests.state.value.routinesByHost
            _externalNavQueue.value = ExternalNavCommand(
                section = section,
                stack = backfilled.map { it.toAppRoute(routinesByHost = routinesByHost) },
                needsBackfill = false,
            )
        }
    }

    /** 展开树模式下从外部入口打开普通项目/无项目会话时，自动展开对应项目以便返回首页即见上下文。 */
    private fun ensureTreeProjectExpandedForExternal(context: ExternalSessionContext?) {
        if (_state.value.homeProjectStyle != HomeProjectStyle.TREE || context == null) return
        when (context.origin) {
            SessionOrigin.USER, SessionOrigin.SUBAGENT, SessionOrigin.UNKNOWN, SessionOrigin.TASK -> {
                if (context.scratch) {
                    setHomeFold(homeProjectFoldKey(context.hostId, null), true)
                } else if (context.projectPath.isNotEmpty() && context.projectKnown) {
                    setHomeFold(homeProjectFoldKey(context.hostId, context.projectPath), true)
                }
            }
            else -> Unit
        }
    }

    private fun buildExternalSessionContext(
        hostId: String,
        sessionId: String,
        view: SessionView? = null,
        routineIdHint: String? = null,
    ): ExternalSessionContext? = resolveExternalSessionContext(
        hostId = hostId,
        sessionId = sessionId,
        hostStatesById = hostModels.mapValues { it.value.state.value },
        routinesByHost = requests.state.value.routinesByHost,
        view = view,
        routineIdHint = routineIdHint,
    )

    /** Total waiting permissions across all paired hosts, minus any [excludedCount] for the current scope. */
    fun waitingPermissionCountElsewhere(excludedCount: Int): Int {
        val total = hostModels.values.sumOf { it.state.value.cachedPermissionCount() }
        return ExternalNavigationPlanner.waitingPermissionCountElsewhere(total, excludedCount)
    }

    /** Notifies the pairing controller when a host comes online so it can fetch pending discovery requests. */
    fun onHostConnectedForPairing(host: HostModel) {
        pairingRequests.onHostConnected(HostModelPairingHandle(host))
    }

    /** Refreshes device-cached themes from the active/newly connected host. */
    fun onHostConnectedForThemes(host: HostModel) {
        scope.launch {
            val target = themeStore.targetHost(this@AppModel) ?: host
            if (target.id == host.id || themeStore.state.value.sourceHostId == null) {
                themeStore.refresh(target)
            }
        }
    }

    /** Applies live `themes.changed` push updates from a connected computer. */
    fun onHostThemesChanged(host: HostModel, themes: HostThemes) {
        themeStore.receive(themes = themes, host = host)
    }

    /** Clears pending discovery requests when a host disconnects or is removed. */
    fun onHostDisconnectedForPairing(hostId: String) {
        pairingRequests.onHostDropped(hostId)
    }

    /** Routes `remote.discovery` and `remote.deviceJoined` admin events to [pairingRequests]. */
    fun onHostAdminPairingEvent(host: HostModel, event: HostAdminEvent) {
        pairingRequests.receive(event, HostModelPairingHandle(host))
    }

    /**
     * Brings the pending discovery request for [hostRef] to the front of the approval queue.
     * Accepts a known host ID, Ed25519 push signing ID, or relay host ID.
     */
    fun openDiscoveryRequest(hostRef: String) {
        if (_state.value.phase == AppPhase.Welcome && hostModels.isNotEmpty()) {
            finishWelcome()
        }
        val matched = hostModels.values.firstOrNull { host ->
            host.id == hostRef ||
                host.currentKnownHost.signingId == hostRef ||
                host.relayId == hostRef
        }
        pairingRequests.bringForward(matched?.id ?: hostRef)
    }

    // Sign-out removes the composable that started it before the device key is revoked.
    suspend fun signOutWorkspace() {
        kotlinx.coroutines.withContext(kotlinx.coroutines.NonCancellable) { account.signOut() }
    }

    suspend fun signInWithBrowser(activityContext: Context): AccountStatus = account.status.value

    private val _resumedSignIn = MutableStateFlow<AccountStatus?>(null)

    /** How a sign-in ended whose callback came with no page waiting for it, as after Android ended the app. */
    val resumedSignIn: StateFlow<AccountStatus?> = _resumedSignIn.asStateFlow()

    fun consumeResumedSignIn() {
        _resumedSignIn.value = null
    }

    /**
     * Resolves an App Shortcut or widget quick-entry URI/ID via [ExternalNavigationPlanner.planShortcutUri]
     * and dispatches its navigation command. Returns `true` when matched.
     */
    fun handleShortcutUri(raw: String?): Boolean {
        val plan = ExternalNavigationPlanner.planShortcutUri(raw, _state.value.hostFilter) ?: return false
        applyExternalShortcutPlan(plan)
        return true
    }

    /** Dispatches a structured [ExternalShortcutDestination] via [ExternalNavigationPlanner.planShortcut]. */
    fun openExternalShortcut(destination: ExternalShortcutDestination) {
        val plan = ExternalNavigationPlanner.planShortcut(destination, _state.value.hostFilter)
        applyExternalShortcutPlan(plan)
    }

    private fun applyExternalShortcutPlan(plan: ExternalShortcutPlan) {
        when (val dest = plan.destination) {
            is ExternalShortcutDestination.Usage -> {
                openExternalUsage(dest.hostId)
            }
            ExternalShortcutDestination.ScanPairingCode -> {
                if (_state.value.phase == AppPhase.Welcome) {
                    _state.update { it.copy(openedPairingLink = OpenedPairingLink(null)) }
                } else {
                    _externalNavQueue.value = ExternalNavCommand(
                        section = plan.tab.toAppSection(),
                        stack = listOf(AppRoute.Pairing()),
                    )
                }
            }
            is ExternalShortcutDestination.NewSession -> {
                if (_state.value.phase == AppPhase.Welcome && hostModels.isNotEmpty()) {
                    finishWelcome()
                }
                val preferredHost = dest.hostId?.takeIf { it.isNotBlank() } ?: _state.value.hostFilter
                _externalNavQueue.value = ExternalNavCommand(
                    section = plan.tab.toAppSection(),
                    stack = listOf(AppRoute.NewSession(NewSessionTarget(hostId = preferredHost))),
                )
            }
            ExternalShortcutDestination.Requests -> {
                if (_state.value.phase == AppPhase.Welcome && hostModels.isNotEmpty()) {
                    finishWelcome()
                }
                _externalNavQueue.value = ExternalNavCommand(
                    section = plan.tab.toAppSection(),
                    stack = listOf(AppRoute.Overview),
                )
            }
            is ExternalShortcutDestination.Search -> {
                if (_state.value.phase == AppPhase.Welcome && hostModels.isNotEmpty()) {
                    finishWelcome()
                }
                _externalNavQueue.value = ExternalNavCommand(
                    section = plan.tab.toAppSection(),
                    stack = listOf(AppRoute.Search),
                )
            }
            ExternalShortcutDestination.Home -> {
                if (_state.value.phase == AppPhase.Welcome && hostModels.isNotEmpty()) {
                    finishWelcome()
                }
                _externalNavQueue.value = ExternalNavCommand(
                    section = AppSection.Sessions,
                    stack = emptyList(),
                )
            }
        }
    }

    /**
     * Handles incoming external deep links and in-app `kettu://` links (OAuth callbacks,
     * `https://app.kettu.sh/pair#...` pairing links, `kettu://artifact/<id>[/<place>]`,
     * App Shortcut URIs, and `kettu://session/...`).
     */
    fun handleIncomingUri(uri: Uri, preferredHostId: String? = null) {
        val str = uri.toString()
        if (account.isCallbackAddress(str)) {
            val waiting = pendingOAuthCallback
            if (waiting != null) {
                if (account.matchesActiveSignIn(str)) {
                    completeOAuthCallbackUri(str)
                } else {
                    // Do not let an unrelated callback cancel or consume the active sign-in.
                    ignoreNextResumeOAuthCancel = true
                }
            } else {
                // Process may have restarted while the browser was open; KettuAccount validates state before consuming.
                scope.launch { account.completeSignIn(str)?.let { _resumedSignIn.value = it } }
            }
            return
        }
        // Any other incoming URI bringing the activity forward must not auto-cancel a pending browser sign-in.
        if (pendingOAuthCallback != null) {
            ignoreNextResumeOAuthCancel = true
        }
        val scheme = uri.scheme?.lowercase()
        if (scheme == "kettu") {
            if (handleShortcutUri(str)) return
            handleKettuDeepLink(str, preferredHostId)
            return
        }
        if (scheme == "https" && uri.host in PAIRING_HOSTS &&
            (uri.path == "/pair" || uri.path.orEmpty().startsWith("/pair/"))
        ) {
            val code = uri.encodedFragment?.takeIf { it.isNotEmpty() }
            val needsConfirm = !code.isNullOrBlank()
            if (_state.value.phase == AppPhase.Welcome) {
                // The onboarding opens it over its own step, which Back returns to.
                _state.update {
                    it.copy(
                        openedPairingLink = OpenedPairingLink(
                            code = code,
                            fromExternalLink = needsConfirm,
                        ),
                    )
                }
            } else {
                navigateTo(
                    AppRoute.Pairing(
                        initialLink = code,
                        confirmExternalLink = needsConfirm,
                    ),
                )
            }
        }
    }

    private fun completeOAuthCallbackUri(rawUri: String) {
        oauthResumeCancelJob?.cancel()
        ignoreNextResumeOAuthCancel = false
        val waiting = pendingOAuthCallback
        pendingOAuthCallback = null
        if (waiting == null || !waiting.complete(rawUri)) {
            scope.launch { account.completeSignIn(rawUri)?.let { _resumedSignIn.value = it } }
        }
    }

    private fun handleKettuDeepLink(rawUri: String, preferredHostId: String?) {
        incomingLinkJob?.cancel()
        incomingLinkJob = scope.launch {
            // On cold start from an external link, wait briefly for paired hosts to finish connecting.
            if (hostModels.isNotEmpty() && hostModels.values.none { it.isOnline }) {
                val deadlineMs = SystemClock.elapsedRealtime() + COLD_START_LINK_WAIT_MS
                while (hostModels.values.none { it.isOnline } && SystemClock.elapsedRealtime() < deadlineMs) {
                    delay(100L)
                }
            }
            val handles = hostModels.values.map(::HostModelLinkHandle)
            when (
                val resolution = resolveKettuLink(
                    rawUri = rawUri,
                    hosts = handles,
                    preferredHostId = preferredHostId,
                    hostFilter = _state.value.hostFilter,
                    otherAccountHostCount = _state.value.otherAccountHostCount,
                )
            ) {
                is KettuLinkResolution.OpenRoute -> {
                    val notice = resolution.noticeKey?.let { key ->
                        val arg = resolution.noticeArg
                        if (arg != null) KettuStrings.tf(key, arg) else KettuStrings.t(key)
                    }
                    if (notice != null) showToast(notice)
                    when (val target = resolution.route) {
                        is AppRoute.Session -> openExternalSession(target.ref.hostId, target.ref.sessionId)
                        is AppRoute.Task -> openExternalTask(target.ref.hostId, target.ref.taskId)
                        else -> navigateTo(target)
                    }
                }
                is KettuLinkResolution.OpenProviderImport -> {
                    val notice = resolution.noticeKey?.let { key ->
                        val arg = resolution.noticeArg
                        if (arg != null) KettuStrings.tf(key, arg) else KettuStrings.t(key)
                    }
                    if (notice != null) showToast(notice)
                    _pendingProviderImport.value = resolution.hostId to resolution.draft
                    navigateTo(AppRoute.ModelProviders(resolution.hostId))
                }
                is KettuLinkResolution.Notice -> {
                    val msg = resolution.arg?.let { KettuStrings.tf(resolution.messageKey, it) }
                        ?: KettuStrings.t(resolution.messageKey)
                    showToast(msg)
                }
            }
        }
    }

    /** Transient in-memory holder for `kettu://provider/import` drafts (never persisted to disk). */
    private val _pendingProviderImport = MutableStateFlow<Pair<String, ProviderImportLink>?>(null)
    val pendingProviderImport: StateFlow<Pair<String, ProviderImportLink>?> = _pendingProviderImport.asStateFlow()

    fun consumePendingProviderImport(hostId: String): ProviderImportLink? {
        val current = _pendingProviderImport.value ?: return null
        if (current.first != hostId) return null
        _pendingProviderImport.value = null
        return current.second
    }

    fun consumeOpenedPairingLink() {
        _state.update { it.copy(openedPairingLink = null) }
    }

    /** Activity 回到可见态时调用：立即退出后台态并停止按需保活服务。 */
    fun onActivityStarted() {
        keepAliveManuallyStoppedInBackground = false
        keepAliveGraceTimerJob?.cancel()
        keepAliveGraceTimerJob = null
        foregroundState.onActivityStarted()
        KettuKeepAliveService.stop(context)
        syncWidgetsAndLiveNotifications()
    }

    /** Stop keep-alive, fast-probe channels on resume, refresh install permission and clear any abandoned browser sign-in. */
    fun onActivityResumed() {
        keepAliveManuallyStoppedInBackground = false
        keepAliveGraceTimerJob?.cancel()
        keepAliveGraceTimerJob = null
        foregroundState.onActivityResumed()
        KettuKeepAliveService.stop(context)
        hostModels.values.toList().forEach { it.onActivityResumed() }
        syncWidgetsAndLiveNotifications()
        updater.onActivityResumed()
        if (!BuildConfig.BENCH && updater.state.value !is cn.sparkon.tutti.system.AppUpdateState.Idle) {
            updater.checkForUpdates()
        }
        apkInstaller.onActivityResumed()
        val pending = pendingOAuthCallback ?: return
        if (ignoreNextResumeOAuthCancel) {
            ignoreNextResumeOAuthCancel = false
            return
        }
        oauthResumeCancelJob?.cancel()
        oauthResumeCancelJob = scope.launch {
            delay(600L)
            if (pendingOAuthCallback === pending && !pending.isCompleted) {
                cancelPendingOAuth()
            }
        }
    }

    /** Handles taps on in-app update progress or completion notifications. */
    fun openAppUpdateFromNotification(autoLaunchInstaller: Boolean = false) {
        foregroundState.onOpeningFromNotification()
        updater.onNotificationOpened(autoLaunchInstaller = autoLaunchInstaller)
    }

    /**
     * Activity 即将离开前台时调用（`onUserLeaveHint` / 非配置变更的 `onStop`）：
     * 趁进程仍处于前台退出窗口内评估并按需启动保活服务，避免等到 `ProcessLifecycleOwner.onStop`（约 700ms 后）进入深后台。
     */
    fun onActivityLeavingForeground() {
        foregroundState.onActivityLeavingForeground()
        syncWidgetsAndLiveNotifications(allowKeepAliveStart = true)
    }

    fun cancelPendingOAuth() {
        oauthResumeCancelJob?.cancel()
        ignoreNextResumeOAuthCancel = false
        pendingOAuthCallback?.completeExceptionally(SignInCancelledException())
        pendingOAuthCallback = null
    }

    /** 为未登录 daemon 代签发并挂载账号凭证的执行结果。 */
    internal sealed class DaemonAttachOutcome {
        data object NotNeeded : DaemonAttachOutcome()
        data class Attached(val accountId: String) : DaemonAttachOutcome()
        data class DeviceLimit(val devices: Int?, val maxDevices: Int?) : DaemonAttachOutcome()
        data object OtherAccount : DaemonAttachOutcome()
        data class Failed(val cause: Throwable) : DaemonAttachOutcome()
    }

    /** 判断当前已登录客户端是否需要为目标未登录 daemon 代签发账号并纳入设备额度（纯自建中继豁免）。 */
    internal fun needsDaemonAccountAttach(welcome: Welcome?): Boolean {
        if (_state.value.localMode) return false
        if (account.status.value !is AccountStatus.SignedIn) return false
        if (welcome == null || welcome.account != null) return false
        if (ACCOUNT_ATTACH_FEATURE !in welcome.features) return false
        val daemon = welcome.daemon ?: return false
        return !daemon.ownRelayOnly
    }

    /**
     * 向账号服务申请独立 daemon 凭证并通过加密通道发给对端 daemon；
     * 任一失败、并发撞车或取消场景均立即吊销已签发 refresh_token，避免僵尸设备占用额度。
     */
    internal suspend fun attachDaemonAccount(
        channel: RemoteChannel,
        welcome: Welcome,
        mode: DaemonDelegationMode,
    ): DaemonAttachOutcome {
        if (!needsDaemonAccountAttach(welcome)) return DaemonAttachOutcome.NotNeeded
        val clientInfo = welcome.daemon?.clientInfo ?: return DaemonAttachOutcome.NotNeeded
        val delegated = try {
            account.delegateDaemon(clientInfo, mode)
        } catch (e: AccountServiceException) {
            if (e.code == "device_limit") {
                return DaemonAttachOutcome.DeviceLimit(e.devices, e.maxDevices)
            }
            return DaemonAttachOutcome.Failed(e)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            return DaemonAttachOutcome.Failed(e)
        }

        var keepToken = false
        return try {
            val result = HostClient(channel).accountAttach(delegated)
            when (result.status) {
                AccountAttachResult.Status.ATTACHED -> {
                    keepToken = true
                    channel.markDaemonAccountAttached(delegated.account.id)
                    scope.launch { runCatching { account.check() } }
                    DaemonAttachOutcome.Attached(delegated.account.id)
                }
                AccountAttachResult.Status.ALREADY_SIGNED_IN -> {
                    result.accountId?.let { channel.markDaemonAccountAttached(it) }
                    DaemonAttachOutcome.NotNeeded
                }
                AccountAttachResult.Status.OTHER_ACCOUNT -> DaemonAttachOutcome.OtherAccount
                AccountAttachResult.Status.UNSUPPORTED -> DaemonAttachOutcome.NotNeeded
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            DaemonAttachOutcome.Failed(e)
        } finally {
            if (!keepToken) {
                withContext(NonCancellable) {
                    runCatching { account.revokeDaemon(delegated.refreshToken) }
                }
            }
        }
    }

    /**
     * Pairs via a scanned or pasted pairing link over Noise_IKpsk1 and adopts the established channel.
     * [onConfirming] receives the 6-digit out-of-band verification code once the handshake finishes.
     */
    suspend fun pairWithCode(
        rawCode: String,
        onConfirming: (verificationCode: String) -> Unit = {},
    ): Result<KnownHost> {
        val trimmed = rawCode.trim()
        val parsed = PairingCode.parseLink(trimmed) ?: PairingCode.parseFragment(trimmed) ?: run {
            val shortCode = ShortPairingCode.normalize(trimmed)
                ?: return Result.failure(IllegalArgumentException(KettuStrings.t("Not a valid Kettu pairing code")))
            when (val redeemed = ShortPairingCode.redeem(shortCode, baseUrl = accountService.baseUrl)) {
                is ShortPairingCode.RedeemResult.Ok -> redeemed.code
                is ShortPairingCode.RedeemResult.Failed -> {
                    val error = when (redeemed.reason) {
                        ShortPairingCode.RedeemFailure.INVALID ->
                            IllegalArgumentException(KettuStrings.t("Not a valid Kettu pairing code"))
                        ShortPairingCode.RedeemFailure.NOT_FOUND ->
                            PairingException.CodeNotValid()
                        ShortPairingCode.RedeemFailure.RATE_LIMITED,
                        ShortPairingCode.RedeemFailure.UNREACHABLE,
                        -> PairingException.Unreachable()
                    }
                    return Result.failure(error)
                }
            }
        }
        if (parsed.needsAccount(regions.main) && account.status.value !is AccountStatus.SignedIn) {
            return Result.failure(PairingException.SignedOut())
        }
        // A pairing this device cannot store would only leave the computer with a device too many.
        if (!knownHostStore.open()) return Result.failure(PairingException.Storage())
        val suggestedName = _state.value.chosenDeviceName ?: (Build.MODEL ?: "Android")
        val pairingDevice = PairingDevice(name = suggestedName, model = Build.MODEL ?: "Android")
        val expectedHostId = KnownHost(name = "", publicKey = parsed.hostKey).id
        val alreadyKnown = knownHostStore.hosts.any { it.id == expectedHostId }
        val ch = RemoteChannel(
            pairingCode = parsed,
            device = pairingDevice,
            clientProvider = { clientInfo },
            deviceKey = { deviceKeyStore.key() },
            store = knownHostStore,
            relay = buildRelayAccess(),
            nowMonotonicMs = { SystemClock.elapsedRealtime() },
            peers = peerSystem,
        )
        // 先登记待接管通道，防止 ch.pair() 内部落盘后 hostsFlow 触发 rebuildVisibleHosts 创建第二条重复连接
        pendingAdoptedChannels[expectedHostId] = ch
        return try {
            val paired = ch.pair(confirming = onConfirming)
            val welcome = ch.welcomeState.value
            if (welcome != null && needsDaemonAccountAttach(welcome)) {
                val mode = if (alreadyKnown) DaemonDelegationMode.EXISTING else DaemonDelegationMode.NEW
                val outcome = attachDaemonAccount(ch, welcome, mode)
                suspend fun rollbackNewPairing() {
                    if (!alreadyKnown) {
                        withContext(NonCancellable) {
                            welcome.deviceId?.let { devId ->
                                runCatching { HostClient(ch).removeDevice(devId) }
                            }
                            knownHostStore.remove(paired.id)
                        }
                    }
                }
                when (outcome) {
                    is DaemonAttachOutcome.DeviceLimit -> {
                        rollbackNewPairing()
                        throw PairingException.DeviceLimit(outcome.devices, outcome.maxDevices)
                    }
                    is DaemonAttachOutcome.OtherAccount -> {
                        rollbackNewPairing()
                        throw PairingException.Closing(ClosingReason.OTHER_ACCOUNT)
                    }
                    is DaemonAttachOutcome.Failed -> {
                        if (!alreadyKnown) {
                            rollbackNewPairing()
                            throw PairingException.Unreachable()
                        }
                    }
                    is DaemonAttachOutcome.Attached,
                    is DaemonAttachOutcome.NotNeeded,
                    -> Unit
                }
            }
            val existingStored = knownHostStore.find(ch.host.id)
            val finalPaired = if (existingStored != null) {
                ch.host.preservingLocalStateFrom(
                    existing = existingStored,
                    preserveExistingOwnRelays = ch.welcomeState.value?.relay == null,
                    mainOrigin = regions.main,
                )
            } else {
                ch.host
            }
            // 若该电脑此前已配对（重新配对），用新配对通道替换旧 HostModel
            val existing = hostModels[finalPaired.id]
            if (existing != null && existing.channel !== ch) {
                pendingAdoptedChannels.remove(finalPaired.id)
                hostModels.remove(finalPaired.id)?.stop()
                hostModels[finalPaired.id] = HostModel(finalPaired, ch, deviceCache, this, drafts = drafts)
            }
            runCatching { knownHostStore.save(finalPaired) }.onFailure { throw PairingException.Storage() }
            rebuildVisibleHosts()
            Result.success(finalPaired)
        } catch (e: Throwable) {
            // Closing the channel frees the code on the computer for another try, cancelled or not.
            pendingAdoptedChannels.remove(expectedHostId, ch)
            ch.stop()
            if (e is CancellationException) throw e
            Result.failure(e)
        }
    }

    /**
     * Every computer of the account with its state: the relay's list and the account's clients read
     * at once; null when the account's clients could not be read.
     */
    suspend fun accountComputers(): AccountComputerList? = coroutineScope {
        val listing = async { accountHosts() }
        val reading = async {
            try {
                account.clients()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Throwable) {
                null
            }
        }
        val relay = listing.await()
        val clients = reading.await() ?: return@coroutineScope null
        val accountId = (account.status.value as? AccountStatus.SignedIn)?.account?.profile?.id
        AccountComputerList(
            rows = AccountComputer.merge(
                listed = (relay as? AccountHosts.Listed)?.hosts,
                clients = clients,
                known = knownHostStore.hosts,
                accountId = accountId,
            ),
            relay = relay,
        )
    }

    private var lastAutoHealAtMs: Long = 0L
    private var lastAutoHealCooldownMs: Long = OFFLINE_AUTO_HEAL_COOLDOWN_MS
    private var offlineAutoHealJob: Job? = null

    /** The account's computers the relay lists, the ones this device has among them. */
    private suspend fun accountHosts(): AccountHosts {
        if (_state.value.localMode || !_state.value.relayEnabled) return AccountHosts.Unavailable
        val snapshot = regions.snapshot()
        val mainOrigin = Relay.origin(regions.main) ?: regions.main
        val endpointsByOrigin = buildAccountDiscoveryEndpoints(snapshot, mainOrigin)
            .associateByTo(LinkedHashMap()) { it.origin }
        val token = regions.token()
        // A region relay never gets the account's own token, only a relay token.
        val allowedOrigins = regions.allowed(endpointsByOrigin.keys.toList())
        val endpoints = allowedOrigins.mapNotNull { endpointsByOrigin[it] }
        val result = Discovery.accountHosts(endpoints = endpoints, token = token, pairedPublicKeys = emptySet())
        if (result is AccountHosts.Listed) {
            OfflineRelayAutoHeal.heal(
                discovered = result.hosts,
                knownHostStore = knownHostStore,
                regions = regions,
                main = mainOrigin,
                channelFor = { hostId ->
                    val model = hostModels[hostId]
                    val remote = model?.remote
                    if (remote != null) {
                        OfflineRelayAutoHeal.handle(remote) { model.isOnline }
                    } else {
                        null
                    }
                },
            )
        }
        return result
    }

    /**
     * 解析并加密持久化自建中继发现链接（免登录可用）；
     * 访问密钥通过 [AndroidSecureStore] 硬件加密落盘，UI 状态仅更新非敏感摘要。
     */
    fun saveOwnRelayDiscovery(rawLink: String): SaveOwnRelayDiscoveryResult {
        val result = ownRelayDiscoveryStore.save(rawLink)
        if (result is SaveOwnRelayDiscoveryResult.Saved) {
            refreshOwnRelayDiscoveries()
        }
        return result
    }

    /** Adds or updates one independent self-hosted relay discovery link (up to 8 entries). */
    fun addOwnRelayDiscovery(rawLink: String): SaveOwnRelayDiscoveryResult {
        val result = ownRelayDiscoveryStore.addOrUpdate(rawLink)
        if (result is SaveOwnRelayDiscoveryResult.Saved) {
            refreshOwnRelayDiscoveries()
        }
        return result
    }

    /** Removes a single saved self-hosted relay discovery entry by ID or URL. */
    fun removeOwnRelayDiscovery(idOrUrl: String) {
        if (ownRelayDiscoveryStore.remove(idOrUrl)) {
            refreshOwnRelayDiscoveries()
        }
    }

    /**
     * Reloads saved self-hosted relay discovery summaries from secure storage, leaving existing
     * in-memory summaries intact if AndroidKeyStore experiences a transient read error.
     */
    fun refreshOwnRelayDiscoveries() {
        val fresh = ownRelayDiscoveryStore.summariesOrNull() ?: return
        _state.update { cur ->
            if (cur.ownRelayDiscoveries == fresh && cur.ownRelayDiscovery == fresh.firstOrNull()) {
                cur
            } else {
                cur.copy(ownRelayDiscovery = fresh.firstOrNull(), ownRelayDiscoveries = fresh)
            }
        }
    }

    /** 清除本机保存的全部自建中继发现配置。 */
    fun clearOwnRelayDiscovery() {
        ownRelayDiscoveryStore.clear()
        _state.update { it.copy(ownRelayDiscovery = null, ownRelayDiscoveries = emptyList()) }
    }

    /**
     * Queries all saved self-hosted discovery relays concurrently (each using its own isolated key),
     * deduplicates discovered computers by `relayId`, filters paired hosts, and NEVER touches
     * [OfflineRelayAutoHeal].
     */
    suspend fun ownRelayDiscoveryHosts(): OwnRelayHosts? {
        val links = ownRelayDiscoveryStore.readAll()
        if (links.isEmpty()) return null
        val pairedPublicKeys = knownHostStore.hosts.mapTo(HashSet()) { HexCodec.encode(it.publicKey) }
        return Discovery.ownRelayHostsMany(links = links, pairedPublicKeys = pairedPublicKeys)
    }

    /** Triggers offline relay auto-heal when a host enters Offline or a recoverable Failed state. */
    internal fun onHostNeedsOfflineAutoHeal(host: HostModel) {
        if (!host.needsOfflineAutoHeal()) return
        healOfflineHostsIfNeeded()
    }

    private fun healOfflineHostsIfNeeded() {
        if (account.status.value !is AccountStatus.SignedIn) return
        if (_state.value.localMode || !_state.value.relayEnabled) return
        if (offlineAutoHealJob?.isActive == true) return
        val hasOfflineKnown = hostModels.values.any { it.needsOfflineAutoHeal() }
        if (!hasOfflineKnown) return
        val now = SystemClock.elapsedRealtime()
        if (lastAutoHealAtMs != 0L && (now - lastAutoHealAtMs) < lastAutoHealCooldownMs) return
        offlineAutoHealJob = scope.launch {
            val outcome = runCatching { accountHosts() }.getOrNull()
            val finishedAt = SystemClock.elapsedRealtime()
            when (outcome) {
                is AccountHosts.Listed -> {
                    lastAutoHealAtMs = finishedAt
                    lastAutoHealCooldownMs = OFFLINE_AUTO_HEAL_COOLDOWN_MS
                }
                AccountHosts.Unavailable, null -> {
                    lastAutoHealAtMs = finishedAt
                    lastAutoHealCooldownMs = OFFLINE_AUTO_HEAL_RETRY_COOLDOWN_MS
                }
                AccountHosts.SignedOut -> Unit
            }
        }
    }

    /** Removes a paired host, clears its offline caches, and unregisters its own relay from probing. */
    fun removeHost(hostId: String) {
        onHostForgottenForCatchUp(hostId)
        pairingRequests.onHostDropped(hostId)
        requests.removeHost(hostId)
        agentInbox.removeHost(hostId)
        clearLiveUpdateStateForHost(hostId)
        hostModels.remove(hostId)?.let {
            it.stopSavingDrafts()
            it.stop()
        }
        purgeHostLocalDraftsAndCache(
            hostId = hostId,
            knownHostStore = knownHostStore,
            deviceCache = deviceCache,
            drafts = drafts,
            newSessionDraftStore = newSessionDrafts.store,
            fileEditorDrafts = fileEditorDrafts,
        )
        val remainingPinnedBots = botPrefsStore.removeHost(hostId)
        taskScreenState.removeHost(hostId)
        val curState = _state.value
        val nextHostOrder = HomeSequenceOrder.removing(hostId, curState.hostOrder)
        if (nextHostOrder != curState.hostOrder) {
            writeStringListPref(HomeDisplayStorageKeys.HOST_ORDER, nextHostOrder)
        }
        val nextFlatOrder = HomeSequenceOrder.removingPrefix("$hostId/", curState.homeFlatProjectOrder)
        if (nextFlatOrder != curState.homeFlatProjectOrder) {
            writeStringListPref(HomeDisplayStorageKeys.FLAT_PROJECT_ORDER, nextFlatOrder)
        }
        val hostFoldKey = "host:$hostId"
        val projectFoldPrefix = "project:$hostId/"
        val nextHomeFolds = curState.homeFolds.filterKeys { key ->
            key != hostFoldKey && !key.startsWith(projectFoldPrefix)
        }
        if (nextHomeFolds != curState.homeFolds) {
            writeBooleanMapPref(KEY_HOME_FOLDS, nextHomeFolds)
        }
        _state.update {
            it.copy(
                pinnedBots = remainingPinnedBots,
                hostOrder = nextHostOrder,
                homeFlatProjectOrder = nextFlatOrder,
                homeFolds = nextHomeFolds,
            )
        }
        rebuildVisibleHosts(removedHostIds = listOf(hostId))
    }

    fun onEnterForeground() {
        clearIdleConnections()
        keepAliveManuallyStoppedInBackground = false
        keepAliveGraceTimerJob?.cancel()
        keepAliveGraceTimerJob = null
        foregroundState.onEnterForeground()
        KettuKeepAliveService.stop(context)
        lock.onEnterForeground()
        knownHostStore.open()
        pairingRequests.expire()
        refreshOwnRelayDiscoveries()
        syncOwnRelays()
        val regionsForegroundJob = scope.launch { regions.setForeground(true) }
        // 若当前挂有活跃流体云卡片或跟踪中的运行会话，回到前台强制拉取增量列表以立即核销已结束任务
        val shouldReconcileLive = liveUpdates.hasActiveNotification() ||
            liveUpdateReducer.hasActiveTracking ||
            hostModels.values.any { h ->
                val hostState = h.state.value
                hostState.sessions.any { it.status.isRunning || it.permissionCount > 0 || it.waitsForTasks } ||
                    KeepAlivePolicy.hasActiveBotWork(hostState.bots, hostState.botRequests)
            }
        hostModels.values.forEach { it.onEnterForeground(forceRefresh = shouldReconcileLive) }
        val hosts = hostModels.values.toList()
        requests.rereadSessionAsks(requests.collectAskTargets(hosts, hosts.associate { it.id to it.state.value }))
        syncWidgetsAndLiveNotifications()
        if (account.status.value is AccountStatus.SignedIn) {
            scope.launch {
                account.check()
                refreshAccountAvatar(force = false, resetRetry = true)
            }
            scope.launch {
                regionsForegroundJob.join()
                healOfflineHostsIfNeeded()
            }
        }
    }

    /**
     * Retries or force-revalidates the signed-in account's avatar without discarding any valid
     * durable cached image when the remote host is unreachable or rate-limited.
     */
    suspend fun refreshAccountAvatar(
        force: Boolean = false,
        resetRetry: Boolean = false,
        cancelInFlight: Boolean = false,
    ) {
        val avatarUrl = (account.status.value as? AccountStatus.SignedIn)?.account?.profile?.avatarUrl
        if (avatarUrl.isNullOrBlank()) return
        AccountAvatarRegistry.refresh(
            rawUrl = avatarUrl,
            force = force,
            resetRetry = resetRetry,
            cancelInFlight = cancelInFlight,
        )
    }

    fun onEnterBackground() {
        foregroundState.onEnterBackground()
        lock.onEnterBackground()
        scope.launch { regions.setForeground(false) }
        hostModels.values.forEach { it.onEnterBackground() }
        // 退入后台前立即将防抖队列中的最新项目/会话变更刷入磁盘，防止进程被系统回收后复活旧缓存
        deviceCache.flush()
        drafts.flush()
        newSessionDrafts.store.flush()
        // ProcessLifecycleOwner.onStop 约延迟 700ms 才回调，此时已处深后台：仅维持/更新已启动的保活，不再新起服务
        syncWidgetsAndLiveNotifications(allowKeepAliveStart = false)
        AppIconSwitcher.onLeftScreen(context)
    }

    /** Invoked when the user taps Stop on the background keep-alive notification. */
    internal fun onKeepAliveStoppedByUser() {
        keepAliveManuallyStoppedInBackground = true
        keepAliveGraceTimerJob?.cancel()
        keepAliveGraceTimerJob = null
        KettuKeepAliveService.stop(context)
        syncWidgetsAndLiveNotifications(allowKeepAliveStart = false)
    }

    /** Lets go of the connection held for background tasks once its time is up. */
    private fun scheduleBackgroundHoldEnd() {
        backgroundHoldTimerJob?.cancel()
        val remainingMs = backgroundTaskHold.remainingMs
        backgroundHoldTimerJob = if (remainingMs == null) {
            null
        } else {
            val endsAtMs = SystemClock.elapsedRealtime() + remainingMs
            scope.launch {
                // A delay stands still while the device sleeps, so look at the clock every minute.
                while (true) {
                    val leftMs = endsAtMs - SystemClock.elapsedRealtime()
                    if (leftMs <= 0L) break
                    delay(leftMs.coerceAtMost(60_000L))
                }
                backgroundHoldTimerJob = null
                syncWidgetsAndLiveNotifications(allowKeepAliveStart = false)
            }
        }
    }

    /** Resolves what widgets and the live notification show for a session, and keeps it for them. */
    private fun keepWidgetRequest(h: HostModel, s: SessionSummary): WidgetRequest {
        val waitingReqs = if (s.permissionCount > 0) {
            requests.state.value.waitingRequestsFor(h.id, s.id, h.answers.of(s.id))
        } else {
            emptyList()
        }
        val shown = resolveWidgetRequest(
            live = livePendingApprovalsByKey["${h.id}:${s.id}"],
            waiting = waitingReqs,
            cached = PendingWidgetApprovalCache.get(h.id, s.id),
            fallbackSummary = s.description.orEmpty(),
        )
        val requestId = shown.requestId
        if (s.permissionCount > 0 && !requestId.isNullOrBlank()) {
            PendingWidgetApprovalCache.put(
                CachedPendingApproval(
                    hostId = h.id,
                    sessionId = s.id,
                    requestId = requestId,
                    allowOptionId = shown.allowOptionId,
                    summary = shown.summary,
                    isDestructive = shown.isDestructive,
                    requireBiometricForAllow = lock.requiresUnlockToAllowExternally,
                ),
            )
        } else if (s.permissionCount == 0) {
            PendingWidgetApprovalCache.remove(h.id, s.id)
        }
        return shown
    }

    /** Releases off-screen host session caches under Android memory pressure. */
    fun onTrimMemory(aggressive: Boolean) {
        hostModels.values.toList().forEach { it.trimMemory(aggressive = aggressive) }
        if (aggressive) {
            clearIdleConnections()
        }
    }

    /** Synchronizes Android Live Updates, on-demand keep-alive service, and Glance widgets. */
    fun syncWidgetsAndLiveNotifications(allowKeepAliveStart: Boolean = false) {
        val nowMs = System.currentTimeMillis()
        val allHosts = hostModels.values.toList()
        val appInForeground = foregroundState.isInForeground()
        val keepAliveEnabled = notifications.keepAliveInBackgroundEnabled
        val manuallyStopped = keepAliveManuallyStoppedInBackground

        val waitingSessions = allHosts.flatMap { h ->
            val hostState = h.state.value
            val archivedTaskIds = hostState.tasks.filter { it.archivedAt != null }.mapTo(HashSet()) { it.id }
            hostState.sessions
                .filter {
                    it.permissionCount > 0 &&
                        it.prepared == null &&
                        !hostState.isSessionArchived(it.id) &&
                        it.task?.taskId !in archivedTaskIds
                }
                .map { h to it }
        }
        val runningSessions = allHosts.flatMap { h ->
            val hostState = h.state.value
            val archivedTaskIds = hostState.tasks.filter { it.archivedAt != null }.mapTo(HashSet()) { it.id }
            hostState.sessions
                .filter {
                    it.work == SessionWork.Running &&
                        it.prepared == null &&
                        !hostState.isSessionArchived(it.id) &&
                        it.task?.taskId !in archivedTaskIds
                }
                .map { h to it }
        }
        val keepAliveRunningSessions = allHosts.flatMap { h ->
            val hostState = h.state.value
            val archivedTaskIds = hostState.tasks.filter { it.archivedAt != null }.mapTo(HashSet()) { it.id }
            hostState.sessions
                .filter {
                    (it.status.isRunning || it.status == SessionStatus.STARTING) && !it.waitsForTasks &&
                        it.prepared == null &&
                        !hostState.isSessionArchived(it.id) &&
                        it.task?.taskId !in archivedTaskIds
                }
                .map { h to it }
        }
        val totalWaiting = waitingSessions.sumOf { it.second.permissionCount }

        // 仅允许已完成在线实时同步且未超断线宽限期的主机驱动后台保活与旧版等待横幅，防止冷启动离线缓存复活僵尸通知
        fun isHostEligibleForLiveBackground(h: HostModel): Boolean =
            KeepAlivePolicy.isHostEligibleForBackgroundKeepAlive(
                hasLiveListsSnapshot = h.hasLiveListsSnapshot,
                isOnline = h.isOnline,
                disconnectedAtMs = h.state.value.disconnectedAtMs,
                nowMs = nowMs,
            )

        val liveEligibleWaitingSessions = waitingSessions.filter { (h, _) -> isHostEligibleForLiveBackground(h) }
        val liveEligibleKeepAliveRunningSessions = keepAliveRunningSessions.filter { (h, _) -> isHostEligibleForLiveBackground(h) }
        val liveEligibleTotalWaiting = liveEligibleWaitingSessions.sumOf { it.second.permissionCount }

        val keepAliveRunningCountByHost = liveEligibleKeepAliveRunningSessions.groupingBy { it.first.id }.eachCount()
        val keepAliveWaitingCountByHost = HashMap<String, Int>()
        for ((h, s) in liveEligibleWaitingSessions) {
            keepAliveWaitingCountByHost[h.id] = (keepAliveWaitingCountByHost[h.id] ?: 0) + s.permissionCount
        }
        val keepAliveBotWorkByHost = HashMap<String, BotWorkKeepAliveCounts>()
        for (h in allHosts) {
            if (!isHostEligibleForLiveBackground(h)) continue
            val hostState = h.state.value
            val localRunningIds = liveEligibleKeepAliveRunningSessions
                .asSequence()
                .filter { it.first.id == h.id }
                .mapTo(HashSet()) { it.second.id }
            val localWaitingIds = liveEligibleWaitingSessions
                .asSequence()
                .filter { it.first.id == h.id }
                .mapTo(HashSet()) { it.second.id }
            val localBotOwners = hostState.sessions
                .asSequence()
                .mapNotNull { s -> s.bot?.botId?.let { botId -> s.id to botId } }
                .toMap()
            val counts = KeepAlivePolicy.countActiveBotWork(
                bots = hostState.bots,
                botRequests = hostState.botRequests,
                localRunningSessionIds = localRunningIds,
                localWaitingSessionIds = localWaitingIds,
                localBotSessionOwners = localBotOwners,
            )
            if (counts.total > 0) {
                keepAliveBotWorkByHost[h.id] = counts
            }
        }
        val liveEligibleTotalBotWork = keepAliveBotWorkByHost.values.sumOf { it.total }
        val snapshots = ArrayList<LiveSessionSnapshot>()
        val presentKeys = LinkedHashSet<String>()
        val waitingKeys = LinkedHashSet<String>()
        for (h in allHosts) {
            val hostState = h.state.value
            val choices = h.cachedNotificationChoices
            val agentNames = hostState.agents.associate { it.id to it.name }
            val archivedTaskIds = hostState.tasks.filter { it.archivedAt != null }.mapTo(HashSet()) { it.id }
            val hostHasLive = h.hasLiveListsSnapshot
            val hostDisconnectedAt = hostState.disconnectedAtMs
            val hostLastSyncAt = h.lastLiveSyncTimestampMs
            for (s in hostState.sessions) {
                val key = "${h.id}:${s.id}"
                val isSessionWaiting = s.permissionCount > 0 || s.status == SessionStatus.AWAITING_PERMISSION
                if (isSessionWaiting) {
                    waitingKeys.add(key)
                } else {
                    livePendingApprovalsByKey.remove(key)
                }
                val isTaskArchived = s.task?.taskId?.let { it in archivedTaskIds } == true
                val pendingApproval = if (isSessionWaiting) {
                    val waitingReqs = requests.state.value.waitingRequestsFor(h.id, s.id, h.answers.of(s.id))
                    val base = livePendingApprovalsByKey[key]?.heldTo(waitingReqs)
                    val cachedDestructive = waitingReqs
                        .filterIsInstance<ThreadRequest.Permission>()
                        .firstOrNull { resolvePermissionRisk(it.permission, it.tool.toolKind) == PermissionRisk.DESTRUCTIVE }
                    if (cachedDestructive != null) {
                        LivePendingApproval(
                            allowOnce = null,
                            summary = base?.summary,
                            isDestructive = true,
                            denyRequestId = base?.denyRequestId ?: cachedDestructive.permission.requestId,
                        )
                    } else {
                        base
                    }
                } else {
                    null
                }
                val snap = LiveSessionSnapshot(
                    hostId = h.id,
                    hostName = hostState.name,
                    sessionId = s.id,
                    agentId = s.agentId,
                    agentName = agentNames[s.agentId] ?: s.agentId.substringBefore("~"),
                    title = s.title,
                    description = s.description,
                    status = s.status,
                    attention = s.attention,
                    permissionCount = s.permissionCount,
                    origin = s.origin,
                    missing = s.missing,
                    archived = hostState.isSessionArchived(s.id) || isTaskArchived,
                    prepared = s.prepared != null,
                    updatedAtMs = s.updatedAt.toLong(),
                    turnStartedAtMs = s.turnStartedAt?.toLong(),
                    clockOffsetMs = hostState.clockOffsetMs,
                    plan = s.plan,
                    lastTurn = s.lastTurn,
                    isShowingInForeground = h.isShowing(s.id),
                    choices = choices,
                    hostOnline = h.isOnline,
                    pendingApproval = pendingApproval,
                    hasLiveSnapshot = hostHasLive,
                    hostDisconnectedAtMs = hostDisconnectedAt,
                    hostLastSyncAtMs = hostLastSyncAt,
                    work = s.work,
                )
                snapshots.add(snap)
                presentKeys.add(snap.key)
            }
        }
        livePendingApprovalsByKey.keys.retainAll(waitingKeys)

        pruneLiveDigests(presentKeys)
        val liveFeatureEnabled = notifications.enabled && notifications.liveUpdatesEnabled && notifications.hasPermission()

        // Tasks an agent left running may never end, so the connection is held for them only so long.
        val cardsShown = liveFeatureEnabled && notifications.supportsPromotedLiveUpdates()
        val eligibleHostIds = allHosts.filter(::isHostEligibleForLiveBackground).mapTo(HashSet()) { it.id }
        val backgroundHoldHosts = backgroundTaskHold.hosts(
            waiting = snapshots
                .filter {
                    it.work is SessionWork.Background && it.hostId in eligibleHostIds && !it.archived && !it.prepared
                }
                .map {
                    BackgroundTaskHold.Waiting(
                        hostId = it.hostId,
                        turnOpen = it.status.isRunning,
                        hasCard = cardsShown && liveUpdateReducer.hasBackgroundCard(it),
                    )
                },
            allowed = keepAliveEnabled && !manuallyStopped && notifications.enabled && notifications.hasPermission(),
            inBackground = !appInForeground,
            nowMs = SystemClock.elapsedRealtime(),
        )
        scheduleBackgroundHoldEnd()

        val releasedHosts = HashSet<String>()
        val offlineGraceTimestamps = ArrayList<Long>()
        for (h in allHosts) {
            val hostEligible = isHostEligibleForLiveBackground(h)
            val hostKeepAlive = KeepAlivePolicy.shouldKeepHostConnectedInBackground(
                featureEnabled = keepAliveEnabled,
                hostRunningSessions = keepAliveRunningCountByHost[h.id] ?: 0,
                hostWaitingRequests = keepAliveWaitingCountByHost[h.id] ?: 0,
                hostEligible = hostEligible,
                manuallyStopped = manuallyStopped,
                holdsForBackgroundTasks = h.id in backgroundHoldHosts,
                hostActiveBotWork = keepAliveBotWorkByHost[h.id]?.total ?: 0,
            )
            if (!hostKeepAlive && !appInForeground) releasedHosts += h.id
            h.setBackgroundKeepAlive(hostKeepAlive)
            if (hostKeepAlive && !h.isOnline) {
                h.state.value.disconnectedAtMs?.let { offlineGraceTimestamps.add(it) }
            }
        }
        val nextGraceDelayMs = KeepAlivePolicy.nextOfflineGraceExpiryDelayMs(
            featureEnabled = keepAliveEnabled,
            manuallyStopped = manuallyStopped,
            inBackground = !appInForeground,
            offlineDisconnectedAtMs = offlineGraceTimestamps,
            nowMs = nowMs,
        )
        keepAliveGraceTimerJob?.cancel()
        keepAliveGraceTimerJob = if (nextGraceDelayMs != null) {
            scope.launch {
                delay(nextGraceDelayMs)
                keepAliveGraceTimerJob = null
                syncWidgetsAndLiveNotifications(allowKeepAliveStart = false)
            }
        } else {
            null
        }

        if (notifications.supportsPromotedLiveUpdates()) {
            notifications.cancelLegacyLiveWaiting()
            val reduced = if (liveFeatureEnabled) {
                liveUpdateReducer.reduce(
                    sessions = snapshots,
                    digests = liveDigestsByKey,
                    appInForeground = appInForeground,
                    showLockScreenDetails = notifications.showLockScreenDetails,
                    nowMs = nowMs,
                    requireBiometricForAllow = lock.requiresUnlockToAllowExternally,
                    releasedHosts = releasedHosts,
                )
            } else {
                liveUpdateReducer.reset()
                clearAllLiveDigests()
                LiveUpdateState.Idle
            }
            liveUpdates.render(
                state = reduced,
                enabled = notifications.enabled && notifications.liveUpdatesEnabled,
                hasPermission = notifications.hasPermission(),
                appIcon = _state.value.appIcon,
                nowMs = nowMs,
            )
            if (liveFeatureEnabled && reduced.canFetchDigest && notifications.canPostPromotedNotifications()) {
                maybeFetchLeadDigest(reduced)
            }
        } else {
            val eligibleWaiting = liveEligibleWaitingSessions.filter { (h, s) ->
                val choices = h.cachedNotificationChoices
                choices.permission &&
                    s.id !in choices.muted &&
                    !s.missing &&
                    s.origin != SessionOrigin.SUBAGENT &&
                    !(appInForeground && h.isShowing(s.id))
            }
            val eligibleWaitingCount = eligibleWaiting.sumOf { it.second.permissionCount }
            val firstWaiting = eligibleWaiting.firstOrNull()
            // The loaded request decides over what a notice left behind.
            firstWaiting?.let { (h, s) -> keepWidgetRequest(h, s) }
            notifications.updateLiveWaiting(
                waitingCount = eligibleWaitingCount,
                latestHostId = firstWaiting?.first?.id,
                latestHostName = firstWaiting?.first?.state?.value?.name,
                latestSessionId = firstWaiting?.second?.id,
                latestSessionTitle = firstWaiting?.second?.title,
                latestSummary = firstWaiting?.second?.description,
                details = firstWaiting?.first?.cachedNotificationChoices?.details ?: true,
                requireBiometricForAllow = lock.requiresUnlockToAllowExternally,
            )
        }

        // Sync keep-alive AFTER LiveUpdatesController.render() so API 36+ backgrounding can attach
        // startForeground() directly to the promoted Live Update notification without duplicates.
        KettuKeepAliveService.sync(
            context = context,
            notificationsEnabled = notifications.enabled,
            featureEnabled = keepAliveEnabled,
            hasNotificationPermission = notifications.hasPermission(),
            inBackground = !appInForeground,
            allowStart = allowKeepAliveStart,
            runningSessions = liveEligibleKeepAliveRunningSessions.size,
            holdsForBackgroundTasks = backgroundHoldHosts.isNotEmpty(),
            waitingRequests = liveEligibleTotalWaiting,
            manuallyStopped = manuallyStopped,
            activeBotWork = liveEligibleTotalBotWork,
        )

        val waitingTasks = allHosts.flatMap { h ->
            val hostState = h.state.value
            hostState.tasks
                .filter { it.needsYou && it.archivedAt == null }
                .map { h to it }
        }
        val runningTasks = allHosts.flatMap { h ->
            val hostState = h.state.value
            hostState.tasks
                .filter { it.running && !it.needsYou && it.archivedAt == null }
                .map { h to it }
        }
        val requireUnlockToAllow = lock.requiresUnlockToAllowExternally
        val showLockScreenDetails = notifications.showLockScreenDetails
        val sessionWidgetItems = (waitingSessions + runningSessions)
            .distinctBy { "${it.first.id}:${it.second.id}" }
            .map { (h, s) ->
                val planSummary = s.plan
                val shown = keepWidgetRequest(h, s)
                val isWaiting = s.permissionCount > 0
                val showsDetails = h.cachedNotificationChoices.details && showLockScreenDetails
                val redacted = isWaiting && !showsDetails
                val reqId = shown.requestId
                val allowOptId = if (redacted || requireUnlockToAllow) null else shown.allowOptionId
                val summaryText = if (redacted) "" else shown.summary
                val isDestructive = shown.isDestructive
                WidgetSessionItem(
                    title = s.title.orEmpty().ifBlank { KettuStrings.t("Untitled session") },
                    hostName = h.state.value.name,
                    waiting = isWaiting,
                    running = s.work == SessionWork.Running,
                    hostId = h.id,
                    sessionId = s.id,
                    isTask = false,
                    agentId = s.agentId,
                    planDone = planSummary?.done ?: 0,
                    planTotal = planSummary?.total ?: 0,
                    summary = summaryText,
                    requestId = reqId,
                    allowOptionId = allowOptId,
                    isDestructive = isDestructive,
                    requireBiometricForAllow = requireUnlockToAllow,
                    redacted = redacted,
                )
            }
        val taskWidgetItems = (waitingTasks + runningTasks)
            .distinctBy { "${it.first.id}:${it.second.id}" }
            .map { (h, t) ->
                WidgetSessionItem(
                    title = t.title.ifBlank { t.workflowName.ifBlank { KettuStrings.t("Task") } },
                    hostName = h.state.value.name,
                    waiting = t.needsYou,
                    running = t.running,
                    hostId = h.id,
                    sessionId = t.id,
                    isTask = true,
                    planDone = t.steps.count { it.state == sh.kettu.kit.model.StepState.DONE },
                    planTotal = t.steps.size,
                )
            }
        val topItems = (
            sessionWidgetItems.filter { it.waiting } +
                taskWidgetItems.filter { it.waiting } +
                sessionWidgetItems.filterNot { it.waiting } +
                taskWidgetItems.filterNot { it.waiting }
            ).take(3)

        val planHostInputs = allHosts.map { h ->
            buildWidgetPlanHostInput(
                hostId = h.id,
                agents = h.state.value.agents,
                authoritative = h.hasAuthoritativeAgents || h.isDeviceForgotten,
                nowMs = nowMs,
                formatResetCountdown = ::formatResetCountdown,
            )
        }
        val planDisplayMode = _state.value.planLimitDisplayMode.rawValue
        val hasPairedHosts = allHosts.isNotEmpty()
        val startOfTodayMs = java.util.Calendar.getInstance().apply {
            set(java.util.Calendar.HOUR_OF_DAY, 0)
            set(java.util.Calendar.MINUTE, 0)
            set(java.util.Calendar.SECOND, 0)
            set(java.util.Calendar.MILLISECOND, 0)
        }.timeInMillis
        val finishedToday = allHosts.sumOf { h ->
            val hs = h.state.value
            hs.sessions.count { s ->
                s.prepared == null &&
                    !hs.isSessionArchived(s.id) &&
                    s.work == SessionWork.Ended &&
                    s.permissionCount == 0 &&
                    s.updatedAt.toLong() >= startOfTodayMs
            }
        }
        val combinedWaitingCount = totalWaiting + waitingTasks.size
        enqueueWidgetSync(
            PendingWidgetSync(
                sessionsSnapshot = WidgetSessionsSnapshot(
                    waitingCount = combinedWaitingCount,
                    runningCount = runningSessions.size + runningTasks.size,
                    topSessions = topItems,
                    hasPairedHosts = hasPairedHosts,
                    finishedToday = finishedToday,
                ),
                visibleHostsInitialized = visibleHostsInitialized,
                planHosts = planHostInputs,
                planDisplayMode = planDisplayMode,
            ),
        )
    }

    /** Serializes widget snapshot writes on IO with latest-wins conflation so rapid syncs cannot reorder. */
    private fun enqueueWidgetSync(pending: PendingWidgetSync) {
        synchronized(widgetSyncLock) {
            pendingWidgetSync = pending
            if (widgetSyncJob?.isActive == true) return
            widgetSyncJob = scope.launch(Dispatchers.IO) {
                try {
                    while (true) {
                        val next = synchronized(widgetSyncLock) {
                            val current = pendingWidgetSync
                            pendingWidgetSync = null
                            if (current == null) {
                                widgetSyncJob = null
                            }
                            current
                        } ?: break
                        WidgetSnapshotStore.syncSnapshots(
                            context = context,
                            sessions = next.sessionsSnapshot,
                            visibleHostsInitialized = next.visibleHostsInitialized,
                            planHosts = next.planHosts,
                            planDisplayMode = next.planDisplayMode,
                        )
                    }
                } finally {
                    synchronized(widgetSyncLock) {
                        if (widgetSyncJob === coroutineContext[Job]) {
                            widgetSyncJob = null
                        }
                    }
                }
            }
        }
    }

    /**
     * Event-driven, on-demand digest fetcher for the single current lead session.
     * Runs only when promoted notifications are allowed, details are unredacted, and the host is
     * online: fetches `sessions.outline` at most once per turn start, and `sessions.outputs` only
     * when the plan signature changes or on terminal DONE/ERROR transitions.
     */
    private fun maybeFetchLeadDigest(state: LiveUpdateState) {
        val leadKey = state.leadKey ?: return
        val hostId = state.leadHostId ?: return
        val sessionId = state.leadSessionId ?: return
        val host = hostModels[hostId] ?: return
        if (!host.isOnline) return

        val turnKey = state.digestTurnKey
        if (turnKey != null && liveOutlineFetchedTurnByKey[leadKey] != turnKey) {
            val inflightId = "outline:$turnKey"
            if (liveDigestInFlightKeys.add(inflightId)) {
                liveOutlineFetchedTurnByKey[leadKey] = turnKey
                scope.launch {
                    try {
                        val entries = runCatching { host.client.outline(sessionId) }.getOrNull()
                        if (entries != null && hostModels[hostId] === host) {
                            val latestPrompt = entries.lastOrNull { it.text.isNotBlank() }?.text
                            val cleaned = LiveUpdateMarkdown.summarize(latestPrompt, 140).takeIf { it.isNotBlank() }
                            val prev = liveDigestsByKey[leadKey] ?: LiveSessionDigest()
                            liveDigestsByKey[leadKey] = prev.copy(
                                userPrompt = cleaned,
                                promptTurnKey = turnKey,
                            )
                            syncWidgetsAndLiveNotifications()
                        }
                    } finally {
                        liveDigestInFlightKeys.remove(inflightId)
                    }
                }
            }
        }

        val planSigKey = state.digestPlanSignature
        if (planSigKey != null && liveOutputsFetchedPlanByKey[leadKey] != planSigKey) {
            val inflightId = "outputs_plan:$planSigKey"
            if (liveDigestInFlightKeys.add(inflightId)) {
                liveOutputsFetchedPlanByKey[leadKey] = planSigKey
                val expectedPlanSig = LiveUpdateReducer.planSignature(state.leadPlan)
                scope.launch {
                    try {
                        val outputs = runCatching { host.client.sessionOutputs(sessionId) }.getOrNull()
                        if (outputs != null && hostModels[hostId] === host) {
                            host.recordSessionOutputs(sessionId, outputs)
                            val prev = liveDigestsByKey[leadKey] ?: LiveSessionDigest()
                            liveDigestsByKey[leadKey] = prev.copy(
                                planItems = outputs.plan.orEmpty(),
                                planSignature = expectedPlanSig,
                            )
                            syncWidgetsAndLiveNotifications()
                        }
                    } finally {
                        liveDigestInFlightKeys.remove(inflightId)
                    }
                }
            }
        }

        val terminalKey = state.digestTerminalKey
        if (terminalKey != null && liveOutputsFetchedTerminalByKey[leadKey] != terminalKey) {
            val inflightId = "outputs_terminal:$terminalKey"
            if (liveDigestInFlightKeys.add(inflightId)) {
                liveOutputsFetchedTerminalByKey[leadKey] = terminalKey
                scope.launch {
                    try {
                        val outputs = runCatching { host.client.sessionOutputs(sessionId) }.getOrNull()
                        if (outputs != null && hostModels[hostId] === host) {
                            host.recordSessionOutputs(sessionId, outputs)
                            val summary = LiveUpdateMarkdown.summarize(outputs.reply, 200).takeIf { it.isNotBlank() }
                            val prev = liveDigestsByKey[leadKey] ?: LiveSessionDigest()
                            liveDigestsByKey[leadKey] = prev.copy(
                                replySummary = summary,
                                replyTurnKey = terminalKey,
                                planItems = outputs.plan ?: prev.planItems,
                            )
                            syncWidgetsAndLiveNotifications()
                        }
                    } finally {
                        liveDigestInFlightKeys.remove(inflightId)
                    }
                }
            }
        }
    }

    private fun pruneLiveDigests(presentKeys: Set<String>) {
        liveDigestsByKey.keys.retainAll(presentKeys)
        liveOutlineFetchedTurnByKey.keys.retainAll(presentKeys)
        liveOutputsFetchedPlanByKey.keys.retainAll(presentKeys)
        liveOutputsFetchedTerminalByKey.keys.retainAll(presentKeys)
    }

    /** 用户在本机主动删除会话或任务时静默遗忘对应流体云跟踪态，避免误弹完成态卡片。 */
    internal fun onLiveSessionForgotten(hostId: String, sessionId: String) {
        val key = "$hostId:$sessionId"
        liveUpdateReducer.forgetSession(key)
        liveDigestsByKey.remove(key)
        liveOutlineFetchedTurnByKey.remove(key)
        liveOutputsFetchedPlanByKey.remove(key)
        liveOutputsFetchedTerminalByKey.remove(key)
        livePendingApprovalsByKey.remove(key)
    }

    /**
     * 活跃态流体云心跳续约核验：对当前在线且仍持有运行/待审批会话的主机触发增量列表刷新以确认真实存活；
     * 若全部主机均离线或刷新后已无活跃任务，则立即同步评估退场。
     */
    private fun refreshActiveHostsForLiveUpdates() {
        val activeOnlineHosts = hostModels.values.filter { host ->
            host.isOnline && host.state.value.sessions.any {
                it.status.isRunning || it.permissionCount > 0 || it.waitsForTasks
            }
        }
        activeOnlineHosts.forEach { it.scheduleRefresh() }
        // 无论异步刷新是否成功返回，立即同步重算并衔接下一阶段过期检查，防止刷新失败导致定时器悬空
        syncWidgetsAndLiveNotifications()
    }

    private fun clearLiveUpdateStateForHost(hostId: String) {
        val prefix = "$hostId:"
        liveUpdateReducer.removeHost(hostId)
        liveDigestsByKey.keys.removeAll { it.startsWith(prefix) }
        liveOutlineFetchedTurnByKey.keys.removeAll { it.startsWith(prefix) }
        liveOutputsFetchedPlanByKey.keys.removeAll { it.startsWith(prefix) }
        liveOutputsFetchedTerminalByKey.keys.removeAll { it.startsWith(prefix) }
        liveDigestInFlightKeys.removeAll { it.contains(prefix) }
        livePendingApprovalsByKey.keys.removeAll { it.startsWith(prefix) }
    }

    private fun clearAllLiveDigests() {
        liveDigestsByKey.clear()
        liveOutlineFetchedTurnByKey.clear()
        liveOutputsFetchedPlanByKey.clear()
        liveOutputsFetchedTerminalByKey.clear()
        liveDigestInFlightKeys.clear()
        livePendingApprovalsByKey.clear()
    }

    private fun formatResetCountdown(resetsAtMs: Double): String {
        val remainSec = ((resetsAtMs - System.currentTimeMillis()) / 1000.0).toLong()
        if (remainSec <= 0L) return ""
        val hours = remainSec / 3600L
        val mins = (remainSec % 3600L) / 60L
        val isZh = KettuStrings.isChinese()
        return when {
            hours >= 24L -> {
                val days = hours / 24L
                val remHours = hours % 24L
                if (isZh) {
                    if (remHours > 0L) "${days} 天 ${remHours} 小时" else "${days} 天"
                } else {
                    "${days}d ${remHours}h"
                }
            }
            hours > 0L -> if (isZh) {
                if (mins > 0L) "${hours} 小时 ${mins} 分钟" else "${hours} 小时"
            } else {
                "${hours}h ${mins}m"
            }
            else -> {
                val m = mins.coerceAtLeast(1L)
                if (isZh) "${m} 分钟" else "${m}m"
            }
        }
    }

    /** Clears a local cache bucket on Dispatchers.IO without touching remote sessions or active files. */
    suspend fun clearCache(kind: String): LocalCacheClearResult {
        val result = withContext(Dispatchers.IO) {
            clearLocalCaches(
                kind = kind,
                cacheDir = context.cacheDir,
                deviceCache = deviceCache,
                fileEditorDrafts = fileEditorDrafts,
                onClearSiteIcons = { scope.launch { SiteIconRegistry.clear() } },
                protectedPaths = collectDraftProtectedCachePaths(),
            )
        }
        showToast(clearCacheToastMessage(result))
        return result
    }

    /** Measures one cache bucket under `cacheDir` (call off the main thread). */
    fun cacheSizeBytes(kind: String): Long = measureLocalCacheBucketBytes(kind, context.cacheDir)

    /** Measures all Storage screen buckets on Dispatchers.IO so totals match the sum of rows. */
    suspend fun measureStorageBuckets(): Map<String, Long> = withContext(Dispatchers.IO) {
        measureAllLocalStorageBytes(context.cacheDir)
    }

    /** Returns the sum of every Storage screen bucket on Dispatchers.IO. */
    suspend fun totalStorageBytes(): Long = withContext(Dispatchers.IO) {
        measureAllLocalStorageBytes(context.cacheDir).values.sum()
    }

    private fun collectDraftProtectedCachePaths(): Set<String> {
        val paths = LinkedHashSet<String>()
        paths.addAll(newSessionDrafts.store.referencedFilePaths())
        paths.addAll(drafts.referencedFilePaths())
        val pending = pendingRoute.value
        if (pending is AppRoute.NewSession) {
            pending.target.sharedFiles.forEach { sf ->
                if (sf.path.isNotBlank()) paths.add(sf.path)
            }
        }
        return paths
    }

    companion object {
        const val DEMO_HOST_ID = "demo-local-host"
        private const val ONBOARDING_STEPS = "onboardingSteps"
        private const val KEY_CHOSEN_DEVICE_NAME_RESET = "chosenDeviceNameExplicitlyReset"
        private const val KEY_COMPUTER_FILTER = "computerFilter"
        private const val KEY_HOME_BOT_ORDER = "homeBotOrder"
        private const val KEY_HOME_FOLDS = "homeFolds"
        private const val KEY_PINNED_BOTS = "pinnedBots"
        private const val KEY_BOT_SORT_MODE = "botSortMode"
        private const val KEY_SHOW_TAB_BAR_LABELS = "showTabBarLabelsV2"
        private const val KEY_TASK_DEFAULT_VIEW_MODE = "taskDefaultViewMode"
        private const val KEY_TASK_VIEW_MODES = "taskViewModes"
        private const val KEY_DISMISSED_STOPPED_WORKFLOWS = "dismissedStoppedWorkflows"
        private const val OFFLINE_AUTO_HEAL_COOLDOWN_MS = 60_000L
        private const val OFFLINE_AUTO_HEAL_RETRY_COOLDOWN_MS = 15_000L
        private const val COLD_START_LINK_WAIT_MS = 2_500L
        private val PAIRING_HOSTS = setOf("tutti.sparkon.cn", "kettu.sh", "app.kettu.sh")
    }
}

/** Removes all per-host offline caches and persisted drafts when a computer is removed. */
internal fun purgeHostLocalDraftsAndCache(
    hostId: String,
    knownHostStore: KnownHostStore,
    deviceCache: DeviceCache,
    drafts: DraftStore,
    newSessionDraftStore: NewSessionDraftStore,
    fileEditorDrafts: FileEditorDraftStore,
) {
    knownHostStore.remove(hostId)
    deviceCache.remove(hostId)
    drafts.remove(hostId)
    newSessionDraftStore.removeHost(hostId)
    fileEditorDrafts.removeHost(hostId)
}

private fun AppSection.toExternalTab(): ExternalNavTab = when (this) {
    AppSection.Sessions -> ExternalNavTab.SESSIONS
    AppSection.Artifacts -> ExternalNavTab.ARTIFACTS
    AppSection.Routines -> ExternalNavTab.ROUTINES
    AppSection.Usage -> ExternalNavTab.USAGE
}

private fun ExternalNavTab.toAppSection(): AppSection = when (this) {
    ExternalNavTab.SESSIONS -> AppSection.Sessions
    ExternalNavTab.ARTIFACTS -> AppSection.Artifacts
    ExternalNavTab.ROUTINES -> AppSection.Routines
    ExternalNavTab.USAGE -> AppSection.Usage
}

internal fun resolveExternalSessionContext(
    hostId: String,
    sessionId: String,
    hostStatesById: Map<String, HostUiState>,
    routinesByHost: Map<String, List<sh.kettu.kit.model.Routine>> = emptyMap(),
    view: SessionView? = null,
    routineIdHint: String? = null,
): ExternalSessionContext? {
    val hostState = hostStatesById[hostId]
    val summary = hostState?.sessions?.firstOrNull { it.id == sessionId }
    val routineMatch = routinesByHost[hostId].orEmpty().firstOrNull { r ->
        r.activeRun?.sessionId == sessionId || r.lastRun?.sessionId == sessionId
    }
    val matchedBotBySession = hostState?.bots?.firstOrNull { bot ->
        bot.chatForSessionId(sessionId) != null || bot.mainSessionId == sessionId
    }
    if (
        summary == null &&
        view == null &&
        routineMatch == null &&
        routineIdHint == null &&
        matchedBotBySession == null
    ) {
        return null
    }

    val origin = summary?.origin ?: view?.origin ?: when {
        routineMatch != null || routineIdHint != null -> SessionOrigin.ROUTINE
        matchedBotBySession != null -> SessionOrigin.BOT_MAIN
        else -> SessionOrigin.USER
    }
    val projectPath = summary?.projectPath ?: view?.projectPath ?: routineMatch?.projectPath.orEmpty()
    val scratch = summary?.scratch ?: (
        projectPath.isEmpty() &&
            origin != SessionOrigin.ROUTINE &&
            origin != SessionOrigin.BOT_WORK &&
            origin != SessionOrigin.BOT_MAIN
        )
    val parentId = summary?.parentId ?: view?.parentId
    val taskId = summary?.task?.taskId
    val botRef = summary?.bot ?: view?.bot
    val requestedBotHomeId = botRef?.homeHostId ?: hostId
    val requestedBotId = botRef?.botId
    val (resolvedBotHomeId, resolvedBot) = when {
        !requestedBotId.isNullOrEmpty() -> {
            val onHome = hostStatesById[requestedBotHomeId]?.bot(requestedBotId)
            if (onHome != null) {
                requestedBotHomeId to onHome
            } else {
                val onLocal = hostState?.bot(requestedBotId)
                if (onLocal != null) hostId to onLocal else requestedBotHomeId to null
            }
        }
        origin == SessionOrigin.BOT_MAIN && matchedBotBySession != null -> hostId to matchedBotBySession
        else -> requestedBotHomeId to null
    }
    val botId = requestedBotId ?: resolvedBot?.id
    val botKnown = resolvedBot != null
    val botChatId = if (origin == SessionOrigin.BOT_MAIN && resolvedBot != null) {
        resolvedBot.chatForSessionId(sessionId)?.id
            ?: if (resolvedBot.mainSessionId == sessionId) {
                resolvedBot.defaultChat?.id ?: "main"
            } else {
                null
            }
    } else {
        null
    }
    val projectKnown = !scratch && projectPath.isNotEmpty() &&
        hostState?.projects?.any { it.path == projectPath && it.archivedAt == null } == true

    return ExternalSessionContext(
        hostId = hostId,
        sessionId = sessionId,
        origin = origin,
        projectPath = projectPath,
        scratch = scratch,
        parentId = parentId,
        taskId = taskId,
        botId = botId,
        botHomeHostId = resolvedBotHomeId,
        botChatId = botChatId,
        routineId = routineIdHint ?: routineMatch?.id,
        projectKnown = projectKnown,
        botKnown = botKnown,
    )
}

internal fun AppRoute.toExternalRoute(
    hostStatesById: Map<String, HostUiState> = emptyMap(),
): ExternalNavRoute = when (this) {
    is AppRoute.Project -> ExternalNavRoute.Project(hostId, path)
    is AppRoute.NoProject -> ExternalNavRoute.NoProject(hostId)
    is AppRoute.Session -> ExternalNavRoute.Session(ref.hostId, ref.sessionId)
    is AppRoute.Task -> ExternalNavRoute.Task(ref.hostId, ref.taskId)
    is AppRoute.BotPage -> ExternalNavRoute.Bot(hostId, botId)
    is AppRoute.BotChat -> {
        val bot = hostStatesById[hostId]?.bot(botId)
        val backingSessionId = bot?.chat(chatId)?.sessionId
            ?: if (bot != null && (bot.chats.isNullOrEmpty() || bot.isDefaultChat(chatId))) {
                bot.mainSessionId
            } else {
                null
            }
        ExternalNavRoute.BotChat(
            hostId = hostId,
            botId = botId,
            chatId = chatId,
            sessionId = backingSessionId,
        )
    }
    is AppRoute.RoutineDetail -> ExternalNavRoute.Routine(hostId, routineId)
    is AppRoute.RoutineRun -> ExternalNavRoute.RoutineRun(runRef.hostId, runRef.sessionId)
    else -> ExternalNavRoute.Other
}

internal fun ExternalNavRoute.toAppRoute(
    routinesByHost: Map<String, List<sh.kettu.kit.model.Routine>> = emptyMap(),
    routineNameFallback: String? = null,
): AppRoute = when (this) {
    is ExternalNavRoute.Project -> AppRoute.Project(hostId, path)
    is ExternalNavRoute.NoProject -> AppRoute.NoProject(hostId)
    is ExternalNavRoute.Session -> AppRoute.Session(SessionRef(hostId, sessionId))
    is ExternalNavRoute.Task -> AppRoute.Task(TaskRef(hostId, taskId))
    is ExternalNavRoute.Bot -> AppRoute.BotPage(hostId, botId)
    is ExternalNavRoute.BotChat -> AppRoute.BotChat(hostId = hostId, botId = botId, chatId = chatId)
    is ExternalNavRoute.Routine -> AppRoute.RoutineDetail(hostId, routineId)
    is ExternalNavRoute.RoutineRun -> {
        val routines = routinesByHost[hostId].orEmpty()
        val matched = routines.firstOrNull {
            it.activeRun?.sessionId == sessionId || it.lastRun?.sessionId == sessionId
        }
        AppRoute.RoutineRun(
            RoutineRunRef(
                hostId = hostId,
                routineId = matched?.id.orEmpty(),
                sessionId = sessionId,
                routineName = matched?.name ?: routineNameFallback ?: KettuStrings.t("Routine"),
                runTime = matched?.activeRun?.time ?: matched?.lastRun?.time,
            ),
        )
    }
    ExternalNavRoute.Other -> AppRoute.Overview
}

/** 判断切换语言偏好后，界面实际生效的展示语言或区域标签是否发生变化。 */
internal fun effectiveLanguageChanged(
    previousLocale: String,
    nextLocale: String,
    systemLocale: Locale = Locale.getDefault(),
): Boolean = resolveEffectiveLanguageKey(previousLocale, systemLocale) !=
    resolveEffectiveLanguageKey(nextLocale, systemLocale)

/** 将语言偏好归一化为实际生效的展示语言键，避免中文系统下 system 与 zh-CN 互相误判为语言切换。 */
private fun resolveEffectiveLanguageKey(
    localeCode: String,
    systemLocale: Locale,
): String = when (localeCode) {
    "en" -> "en"
    "zh-CN", "zh-Hans", "zh" -> "zh-Hans"
    "zh-TW", "zh-HK", "zh-MO", "zh-Hant" -> "zh-Hant"
    else -> {
        if (!systemLocale.language.startsWith("zh")) {
            "en"
        } else {
            val tag = systemLocale.toLanguageTag().lowercase(Locale.US)
            val isTraditional = tag.contains("hant") ||
                systemLocale.country.equals("TW", ignoreCase = true) ||
                systemLocale.country.equals("HK", ignoreCase = true) ||
                systemLocale.country.equals("MO", ignoreCase = true)
            if (isTraditional) "zh-Hant" else "zh-Hans"
        }
    }
}

/** 获取当前设备对外展示的有效名称：优先用户自定义名称，否则回退至设备型号或 `"Android"`。 */
internal fun effectiveDeviceName(
    chosen: String?,
    deviceModel: String? = Build.MODEL,
): String = chosen?.trim()?.takeIf { it.isNotEmpty() }
    ?: (deviceModel?.trim()?.takeIf { it.isNotEmpty() } ?: "Android")

/** 构造向账号服务上报的本机客户端元数据（`name`/`os`/`arch`/`version`）。 */
internal fun buildAccountClientInfo(
    chosenDeviceName: String?,
    deviceModel: String? = Build.MODEL,
    androidRelease: String? = Build.VERSION.RELEASE,
    supportedAbis: Array<String>? = Build.SUPPORTED_ABIS,
    versionName: String? = BuildConfig.VERSION_NAME,
): AccountClientInfo = AccountClientInfo(
    name = effectiveDeviceName(chosenDeviceName, deviceModel),
    os = androidRelease?.trim()?.takeIf { it.isNotEmpty() }?.let { "Android $it" } ?: "Android",
    arch = supportedAbis?.firstOrNull()?.trim()?.takeIf { it.isNotEmpty() } ?: "arm64-v8a",
    version = versionName?.trim()?.takeIf { it.isNotEmpty() },
)

/**
 * Builds the deduplicated official relay endpoints queried during same-account host discovery:
 * main relay first, then active local regions, then active verified regions from `knownRegions`
 * (requiring a valid SPKI pin for bare-IP origins).
 */
internal fun buildAccountDiscoveryEndpoints(
    snapshot: RelayRegionService.Snapshot,
    main: String = Relay.MAIN,
): List<RelayEndpoint> {
    val mainOrigin = Relay.origin(main) ?: main
    val endpointsByOrigin = LinkedHashMap<String, RelayEndpoint>()
    val mainRegion = snapshot.findRegionByOrigin(mainOrigin)
    endpointsByOrigin[mainOrigin] = RelayEndpoint(origin = mainOrigin, pin = mainRegion?.pin)
    for (region in snapshot.regions) {
        if (region.state != ListedRegion.State.ACTIVE) continue
        val origin = Relay.origin(region.origin) ?: region.origin
        val validPin = region.pin?.takeIf { RelayRegions.isPin(it) }
        if (Relay.isTrusted(origin, mainOrigin) || validPin != null) {
            endpointsByOrigin.putIfAbsent(origin, RelayEndpoint(origin = origin, pin = validPin))
        }
    }
    for (region in snapshot.knownRegions) {
        if (region.state != ListedRegion.State.ACTIVE) continue
        val origin = Relay.origin(region.origin) ?: region.origin
        val validPin = region.pin?.takeIf { RelayRegions.isPin(it) }
        if (Relay.isTrusted(origin, mainOrigin) || validPin != null) {
            endpointsByOrigin.putIfAbsent(origin, RelayEndpoint(origin = origin, pin = validPin))
        }
    }
    return endpointsByOrigin.values.toList()
}

private fun isProcessLifecycleForeground(): Boolean =
    runCatching {
        ProcessLifecycleOwner.get().lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)
    }.getOrDefault(false)

/**
 * Tracks whether the app currently has a visible foreground Activity.
 *
 * Defaults to background for headless cold starts (notification-action broadcasts, push delivery,
 * or widget refreshes) where no Activity is started, while still recognizing early Activity launch
 * callbacks (`MainActivity.onCreate()` notification opens and `MainActivity.onStart()` before
 * `ProcessLifecycleOwner` catches up) and immediate foreground-exit hints (`onUserLeaveHint` /
 * `onStop`) ahead of `ProcessLifecycleOwner.onStop()`'s ~700ms debounce.
 */
internal class AppForegroundState(
    private val processLifecycleInForeground: () -> Boolean,
) {
    @Volatile
    private var hasForegroundActivity: Boolean = false

    @Volatile
    private var leavingForeground: Boolean = false

    fun isInForeground(): Boolean {
        if (leavingForeground) return false
        return hasForegroundActivity || processLifecycleInForeground()
    }

    val isInBackground: Boolean
        get() = !isInForeground()

    fun onOpeningFromNotification() {
        leavingForeground = false
        hasForegroundActivity = true
    }

    fun onActivityStarted() {
        leavingForeground = false
        hasForegroundActivity = true
    }

    fun onActivityResumed() {
        leavingForeground = false
        hasForegroundActivity = true
    }

    fun onEnterForeground() {
        leavingForeground = false
        hasForegroundActivity = true
    }

    fun onActivityLeavingForeground() {
        leavingForeground = true
        hasForegroundActivity = false
    }

    fun onEnterBackground() {
        leavingForeground = true
        hasForegroundActivity = false
    }
}

/** Snapshot of the currently showing tab, top route, and navigation generation. */
data class NavigationPlace(
    val section: AppSection,
    val topRoute: AppRoute?,
    val epoch: Long = 0L,
)

/**
 * Returns true only when an async action started from [origin] is still looking at that exact
 * place (same tab, same top route, no intervening navigation) and its originating page or sheet
 * is still active ([originStillShowing]).
 */
internal fun shouldApplyDeferredNavigation(
    origin: NavigationPlace,
    current: NavigationPlace,
    originStillShowing: Boolean = true,
): Boolean = originStillShowing && origin == current
