package cn.sparkon.tutti.ui.main
import cn.sparkon.tutti.ui.common.ProvideThreadRefs
import cn.sparkon.tutti.ui.common.topSafeInsetPadding

import androidx.appcompat.app.AppCompatActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.AppSection
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionPanelKind
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.KettuProtectedSurface
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.artifacts.ArtifactViewerScreen
import cn.sparkon.tutti.ui.artifacts.ArtifactsTabScreen
import cn.sparkon.tutti.ui.board.BoardPanelScreen
import cn.sparkon.tutti.ui.board.ModelRequestsPanelScreen
import cn.sparkon.tutti.ui.board.NewSubSessionScreen
import cn.sparkon.tutti.ui.board.SubSessionsPanelScreen
import cn.sparkon.tutti.ui.bots.BotChannelEntryScreen
import cn.sparkon.tutti.ui.bots.BotChatScreen
import cn.sparkon.tutti.ui.bots.BotDoneIssuesScreen
import cn.sparkon.tutti.ui.bots.BotPageScreen
import cn.sparkon.tutti.ui.bots.BotPanelScreen
import cn.sparkon.tutti.ui.bots.BotSettingsScreen
import cn.sparkon.tutti.ui.bots.BotTaskDetailScreen
import cn.sparkon.tutti.ui.bots.BotWebhookDetailScreen
import cn.sparkon.tutti.ui.bots.BotWorkRecordScreen
import cn.sparkon.tutti.ui.bots.BotsListScreen
import cn.sparkon.tutti.ui.bots.NewBotScreen
import cn.sparkon.tutti.ui.changes.ChangesPanelScreen
import cn.sparkon.tutti.ui.changes.DiffViewerScreen
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuGlassIconButton
import cn.sparkon.tutti.ui.files.FileViewerScreen
import cn.sparkon.tutti.ui.files.FilesPanelScreen
import cn.sparkon.tutti.ui.home.HomeScreen
import cn.sparkon.tutti.ui.hosts.AddComputerScreen
import cn.sparkon.tutti.ui.hosts.AgentDetailScreen
import cn.sparkon.tutti.ui.hosts.ArchivedSessionsRedesignScreen
import cn.sparkon.tutti.ui.hosts.HarnessDetailScreen
import cn.sparkon.tutti.ui.hosts.HarnessLogScreen
import cn.sparkon.tutti.ui.hosts.HostDashboardScreen
import cn.sparkon.tutti.ui.hosts.HostLoadScreen
import cn.sparkon.tutti.ui.hosts.HostManageScreen
import cn.sparkon.tutti.ui.hosts.HostNotificationsScreen
import cn.sparkon.tutti.ui.hosts.HostProjectsScreen
import cn.sparkon.tutti.ui.hosts.HostSessionsScreen
import cn.sparkon.tutti.ui.hosts.HostSettingsScreen
import cn.sparkon.tutti.ui.hosts.HostsListScreen
import cn.sparkon.tutti.ui.hosts.ModelProvidersScreen
import cn.sparkon.tutti.ui.hosts.PairingScreen
import cn.sparkon.tutti.ui.hosts.SshServersScreen
import cn.sparkon.tutti.ui.live.BrowserLiveScreen
import cn.sparkon.tutti.ui.live.ComputerLiveScreen
import cn.sparkon.tutti.ui.live.SurfaceInitialFocus
import cn.sparkon.tutti.ui.live.SurfacesPanelScreen
import cn.sparkon.tutti.ui.marketplace.MarketBuiltinScreen
import cn.sparkon.tutti.ui.marketplace.MarketItemScreen
import cn.sparkon.tutti.ui.marketplace.MarketListingScreen
import cn.sparkon.tutti.ui.marketplace.MarketPublisherScreen
import cn.sparkon.tutti.ui.marketplace.MarketSkillDetailScreen
import cn.sparkon.tutti.ui.marketplace.MarketYouScreen
import cn.sparkon.tutti.ui.marketplace.MarketplaceScreen
import cn.sparkon.tutti.ui.marketplace.McpServerDetailScreen
import cn.sparkon.tutti.ui.marketplace.ThemeHomeScreen
import cn.sparkon.tutti.ui.marketplace.PluginHomeScreen
import cn.sparkon.tutti.ui.marketplace.WorkflowDetailScreen
import cn.sparkon.tutti.ui.plugins.PluginPanelScreen
import cn.sparkon.tutti.ui.projects.ProjectPageScreen
import cn.sparkon.tutti.ui.projects.ProjectWorktreeSettingsScreen
import cn.sparkon.tutti.ui.projects.ProjectWorktreesScreen
import cn.sparkon.tutti.ui.remotedesktop.RemoteDesktopScreen
import cn.sparkon.tutti.ui.routines.NewRoutineScreen
import cn.sparkon.tutti.ui.routines.RoutineDetailScreen
import cn.sparkon.tutti.ui.routines.RoutinesTabScreen
import cn.sparkon.tutti.ui.settings.LanguageScreen
import cn.sparkon.tutti.ui.settings.PhoneReportScreen
import cn.sparkon.tutti.ui.settings.ThemeLibraryScreen
import cn.sparkon.tutti.ui.settings.YouScreen
import cn.sparkon.tutti.ui.settings.YouSubPageScreen
import cn.sparkon.tutti.ui.swarm.SwarmPanelScreen
import cn.sparkon.tutti.ui.tasks.TaskDocumentScreen
import cn.sparkon.tutti.ui.tasks.TaskScreen
import cn.sparkon.tutti.ui.usage.PlanLimitsDetailScreen
import cn.sparkon.tutti.ui.usage.UsageTabScreen
import cn.sparkon.tutti.ui.workbench.SessionWorkbenchArtifactsPane
import sh.kettu.kit.model.PluginPanelId

/**
 * 全量主 Tab 内容分发入口（Sessions / Artifacts / Routines / Usage 全部已真实接线）。
 */
@Composable
fun SecondaryTabPlaceholder(
    section: AppSection,
    app: AppModel,
    onNavigate: (AppRoute) -> Unit,
) {
    // 监听语言版本号确保语言切换时即时重组
    @Suppress("UNUSED_VARIABLE")
    val langVersion = LocalLanguageVersion.current

    when (section) {
        AppSection.Sessions -> HomeScreen(app = app, onNavigate = onNavigate)
        AppSection.Artifacts -> ArtifactsTabScreen(app = app, onNavigate = onNavigate)
        AppSection.Routines -> RoutinesTabScreen(app = app, onNavigate = onNavigate)
        AppSection.Usage -> UsageTabScreen(app = app, onNavigate = onNavigate)
    }
}

/**
 * 全应用二级与功能路由统一分发容器（1:1 覆盖所有 `AppRoute` 真实页面，零占位页面）。
 */
@Composable
fun SecondaryRouteHost(
    app: AppModel,
    route: AppRoute,
    activity: AppCompatActivity,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    @Suppress("UNUSED_VARIABLE")
    val langVersion = LocalLanguageVersion.current
    val appState by app.state.collectAsState()

    fun resolveHost(hostId: String) = appState.hosts.firstOrNull { it.id == hostId } ?: app.hostById(hostId)

    when (route) {
        is AppRoute.SessionPanel -> {
            val host = resolveHost(route.ref.hostId)
            if (host == null) {
                HostMissingFallback(onBack = onBack)
            } else {
                val summary = host.sessionSummary(route.ref.sessionId)
                val sessionModel = host.sessionModel(route.ref.sessionId)
                val sessionUi by sessionModel.state.collectAsState()
                val hostUi by host.state.collectAsState()
                val projectPath = summary?.folder
                    ?: sessionUi.sessionView?.projectPath
                    ?: hostUi.projects.firstOrNull()?.path
                    ?: ""
                when (route.kind) {
                    SessionPanelKind.Files -> FilesPanelScreen(
                        app = app,
                        host = host,
                        projectPath = projectPath,
                        onBack = onBack,
                        onNavigate = onNavigate,
                        sessionRef = route.ref,
                    )
                    SessionPanelKind.Changes -> ChangesPanelScreen(
                        app = app,
                        host = host,
                        projectPath = projectPath,
                        onBack = onBack,
                        onNavigate = onNavigate,
                        sessionRef = route.ref,
                    )
                    SessionPanelKind.Terminal -> SurfacesPanelScreen(
                        app = app,
                        host = host,
                        sessionRef = route.ref,
                        onBack = onBack,
                        initialFocus = SurfaceInitialFocus.Terminal,
                        initialTerminalId = route.terminalId,
                    )
                    SessionPanelKind.Browser -> BrowserLiveScreen(
                        app = app,
                        host = host,
                        sessionRef = route.ref,
                        onBack = onBack,
                    )
                    SessionPanelKind.Devices -> SurfacesPanelScreen(
                        app = app,
                        host = host,
                        sessionRef = route.ref,
                        onBack = onBack,
                        initialFocus = SurfaceInitialFocus.Device,
                    )
                    SessionPanelKind.Computer -> ComputerLiveScreen(
                        app = app,
                        host = host,
                        sessionRef = route.ref,
                        onBack = onBack,
                    )
                    SessionPanelKind.Board -> BoardPanelScreen(
                        app = app,
                        host = host,
                        sessionRef = route.ref,
                        onBack = onBack,
                        onNavigate = onNavigate,
                    )
                    SessionPanelKind.SubSessions -> SubSessionsPanelScreen(
                        app = app,
                        host = host,
                        sessionRef = route.ref,
                        onBack = onBack,
                        onNavigate = onNavigate,
                    )
                    SessionPanelKind.Requests -> ModelRequestsPanelScreen(
                        app = app,
                        host = host,
                        sessionRef = route.ref,
                        onBack = onBack,
                    )
                    SessionPanelKind.Artifacts -> SessionWorkbenchArtifactsPane(
                        app = app,
                        host = host,
                        sessionRef = route.ref,
                        projectPath = projectPath,
                        onBack = onBack,
                        onNavigate = onNavigate,
                    )
                    SessionPanelKind.Swarm -> SwarmPanelScreen(
                        app = app,
                        host = host,
                        sessionRef = route.ref,
                        onBack = onBack,
                        onNavigate = onNavigate,
                    )
                }
            }
        }

        is AppRoute.ProjectPanel -> {
            val host = resolveHost(route.hostId)
            if (host == null) {
                HostMissingFallback(onBack = onBack)
            } else {
                when (route.kind) {
                    SessionPanelKind.Changes -> ChangesPanelScreen(
                        app = app,
                        host = host,
                        projectPath = route.projectPath,
                        onBack = onBack,
                        onNavigate = onNavigate,
                        sessionRef = null,
                    )
                    else -> FilesPanelScreen(
                        app = app,
                        host = host,
                        projectPath = route.projectPath,
                        onBack = onBack,
                        onNavigate = onNavigate,
                        sessionRef = null,
                    )
                }
            }
        }

        is AppRoute.PluginPanel -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                PluginPanelScreen(
                    app = app,
                    host = host,
                    panelId = PluginPanelId(route.pluginId, route.viewId),
                    onBack = onBack,
                    sessionRef = route.sessionId?.let { SessionRef(route.hostId, it) },
                    projectPath = route.projectPath,
                    onOpenPluginSettings = { pid -> onNavigate(AppRoute.PluginHome(route.hostId, pid)) },
                    onRemovedFromWorkbench = onBack,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.FileViewer -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                FileViewerScreen(
                    app = app,
                    host = host,
                    projectPath = route.projectPath,
                    filePath = route.filePath,
                    initialLine = route.line,
                    onBack = onBack,
                    onNavigate = onNavigate,
                    startInEditMode = route.startInEditMode,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.DiffViewer -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                DiffViewerScreen(
                    app = app,
                    host = host,
                    projectPath = route.projectPath,
                    filePath = route.filePath,
                    onBack = onBack,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.Task -> {
            val host = resolveHost(route.ref.hostId)
            if (host != null) {
                TaskScreen(
                    app = app,
                    host = host,
                    taskRef = route.ref,
                    onBack = onBack,
                    onNavigate = onNavigate,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.TaskDocument -> {
            val host = resolveHost(route.ref.hostId)
            if (host != null) {
                TaskDocumentScreen(
                    app = app,
                    host = host,
                    taskRef = route.ref,
                    roundId = route.roundId,
                    onBack = onBack,
                    onNavigate = onNavigate,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.NewSubSession -> {
            val host = resolveHost(route.parent.hostId)
            if (host != null) {
                NewSubSessionScreen(
                    app = app,
                    host = host,
                    parentRef = route.parent,
                    onBack = onBack,
                    onNavigate = onNavigate,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.PhoneReport -> PhoneReportScreen(
            app = app,
            includeCrash = route.includeCrash,
            onBack = onBack,
        )

        is AppRoute.Hosts -> HostsListScreen(
            app = app,
            onBack = onBack,
            onNavigate = onNavigate,
        )

        is AppRoute.AddComputer, is AppRoute.Pairing -> TuttiAddComputer(app, onBack)

        is AppRoute.Host -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                HostDashboardScreen(
                    app = app,
                    host = host,
                    onBack = onBack,
                    onNavigate = onNavigate,
                    onOpenProviders = { onNavigate(AppRoute.ModelProviders(host.id)) },
                    onOpenSshServers = { onNavigate(AppRoute.SshServers(host.id)) },
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.HostProjects -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                HostProjectsScreen(app = app, host = host, onBack = onBack, onNavigate = onNavigate)
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.HostSessions -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                HostSessionsScreen(
                    app = app,
                    host = host,
                    filter = route.filter,
                    onBack = onBack,
                    onNavigate = onNavigate,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.HostSettings -> {
            HostSettingsScreen(
                app = app,
                initialHostId = route.hostId,
                onBack = onBack,
                onNavigate = onNavigate,
            )
        }

        is AppRoute.ArchivedSessions -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                ArchivedSessionsRedesignScreen(
                    app = app,
                    host = host,
                    initialProjectPath = route.projectPath,
                    initialNoProject = route.noProject,
                    onBack = onBack,
                    onNavigate = onNavigate,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.HostManage -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                HostManageScreen(
                    app = app,
                    host = host,
                    page = route.page,
                    recordedFrom = route.recordedFrom,
                    recordedTo = route.recordedTo,
                    onBack = onBack,
                    onNavigate = onNavigate,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.AgentDetail -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                AgentDetailScreen(app = app, host = host, agentId = route.agentId, onBack = onBack)
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.HarnessDetail -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                HarnessDetailScreen(
                    app = app,
                    host = host,
                    harnessId = route.harnessId,
                    onBack = onBack,
                    onNavigate = onNavigate,
                    onOpenLog = { onNavigate(AppRoute.HarnessLog(host.id, route.harnessId)) },
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.HarnessLog -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                HarnessLogScreen(
                    app = app,
                    host = host,
                    harnessId = route.harnessId,
                    onBack = onBack,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.ModelProviders -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                ModelProvidersScreen(
                    app = app,
                    host = host,
                    onBack = onBack,
                    onNavigate = onNavigate,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.SshServers -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                SshServersScreen(
                    app = app,
                    host = host,
                    onBack = onBack,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.HostNotifications -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                HostNotificationsScreen(app = app, host = host, onBack = onBack)
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.HostLoad -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                HostLoadScreen(app = app, host = host, onBack = onBack)
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.Project -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                ProjectPageScreen(
                    app = app,
                    host = host,
                    initialPath = route.path,
                    onBack = onBack,
                    onNavigate = onNavigate,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.NoProject -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                ProjectPageScreen(
                    app = app,
                    host = host,
                    initialPath = null,
                    onBack = onBack,
                    onNavigate = onNavigate,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.ProjectWorktreeSettings -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                ProjectWorktreeSettingsScreen(
                    host = host,
                    projectPath = route.path,
                    onBack = onBack,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.ProjectWorktrees -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                ProjectWorktreesScreen(
                    host = host,
                    projectPath = route.path,
                    onBack = onBack,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.Routines -> RoutinesTabScreen(
            app = app,
            hostIdFilter = route.hostId,
            onBack = onBack,
            onNavigate = onNavigate,
        )

        is AppRoute.RoutineDetail -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                RoutineDetailScreen(
                    app = app,
                    host = host,
                    routineId = route.routineId,
                    onBack = onBack,
                    onNavigate = onNavigate,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.NewRoutine -> NewRoutineScreen(
            app = app,
            initialHostId = route.hostId,
            onBack = onBack,
            onNavigate = onNavigate,
        )

        is AppRoute.Usage -> UsageTabScreen(
            app = app,
            hostIdFilter = route.hostId,
            onBack = onBack,
            onNavigate = onNavigate,
        )

        is AppRoute.PlanLimits -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                PlanLimitsDetailScreen(
                    app = app,
                    host = host,
                    cardKey = route.cardKey,
                    onBack = onBack,
                    onNavigate = onNavigate,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.Marketplace -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                MarketplaceScreen(
                    app = app,
                    host = host,
                    initialTab = route.tab,
                    initialFilter = route.initialFilter,
                    onBack = onBack,
                    onNavigate = onNavigate,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.MarketItem -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                MarketItemScreen(
                    app = app,
                    host = host,
                    itemKind = route.itemKind,
                    itemId = route.itemId,
                    onBack = onBack,
                    onNavigate = onNavigate,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.MarketYou -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                MarketYouScreen(
                    app = app,
                    host = host,
                    onBack = onBack,
                    onNavigate = onNavigate,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.MarketListing -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                MarketListingScreen(
                    app = app,
                    host = host,
                    listingId = route.listingId,
                    onBack = onBack,
                    onNavigate = onNavigate,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.MarketPublisher -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                MarketPublisherScreen(
                    app = app,
                    host = host,
                    handle = route.handle,
                    onBack = onBack,
                    onNavigate = onNavigate,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.PluginHome -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                PluginHomeScreen(
                    app = app,
                    host = host,
                    pluginId = route.pluginId,
                    onBack = onBack,
                    onNavigate = onNavigate,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.InstalledThemeDetail -> {
            val host = route.hostId?.let(::resolveHost)
                ?: appState.hosts.firstOrNull { it.isOnline }
                ?: appState.hosts.firstOrNull()
            ThemeHomeScreen(
                app = app,
                host = host,
                themeId = route.themeId,
                onBack = onBack,
                onNavigate = onNavigate,
            )
        }

        is AppRoute.McpServerDetail -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                McpServerDetailScreen(
                    app = app,
                    host = host,
                    serverId = route.serverId,
                    onBack = onBack,
                    onNavigate = onNavigate,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.MarketSkillDetail -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                MarketSkillDetailScreen(
                    app = app,
                    host = host,
                    skillId = route.skillId,
                    onBack = onBack,
                    onNavigate = onNavigate,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.MarketBuiltin -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                MarketBuiltinScreen(
                    app = app,
                    host = host,
                    onBack = onBack,
                    onNavigate = onNavigate,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.WorkflowDetail -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                WorkflowDetailScreen(
                    app = app,
                    host = host,
                    workflowId = route.workflowId,
                    onBack = onBack,
                    onNavigate = onNavigate,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.Artifact -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                ArtifactViewerScreen(
                    app = app,
                    host = host,
                    artifactId = route.artifactId,
                    initialSheet = route.initialSheet,
                    initialPlace = route.initialPlace,
                    onBack = onBack,
                    onNavigate = onNavigate,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.RemoteDesktop -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                RemoteDesktopScreen(
                    app = app,
                    host = host,
                    onBack = onBack,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.You -> YouScreen(
            app = app,
            activity = activity,
            onBack = onBack,
            onNavigate = onNavigate,
        )

        is AppRoute.YouPage -> YouSubPageScreen(
            app = app,
            activity = activity,
            page = route.page,
            onBack = onBack,
            onNavigate = onNavigate,
        )

        is AppRoute.ThemeLibrary -> ThemeLibraryScreen(
            app = app,
            themeStore = app.themeStore,
            onBack = onBack,
            onNavigate = onNavigate,
        )

        is AppRoute.Language -> LanguageScreen(
            app = app,
            onBack = onBack,
        )

        is AppRoute.Bots -> BotsListScreen(
            app = app,
            onBack = onBack,
            onNavigate = onNavigate,
        )

        is AppRoute.BotPage -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                BotPageScreen(
                    app = app,
                    host = host,
                    botId = route.botId,
                    onNavigate = onNavigate,
                    onBack = onBack,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.BotChat -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                ProvideThreadRefs(app = app, host = host, onNavigate = onNavigate) {
                    BotChatScreen(
                        app = app,
                        host = host,
                        botId = route.botId,
                        chatId = route.chatId,
                        draftQuote = route.draftQuote,
                        onBack = onBack,
                        onNavigate = onNavigate,
                    )
                }
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.BotPanel -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                BotPanelScreen(
                    app = app,
                    host = host,
                    botId = route.botId,
                    section = route.section,
                    onNavigate = onNavigate,
                    onBack = onBack,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.BotWorkRecord -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                BotWorkRecordScreen(
                    app = app,
                    host = host,
                    botId = route.botId,
                    onNavigate = onNavigate,
                    onBack = onBack,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.BotDoneIssues -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                BotDoneIssuesScreen(
                    app = app,
                    host = host,
                    botId = route.botId,
                    onNavigate = onNavigate,
                    onBack = onBack,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.BotTaskDetail -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                BotTaskDetailScreen(
                    app = app,
                    host = host,
                    botId = route.botId,
                    requestId = route.requestId,
                    onNavigate = onNavigate,
                    onBack = onBack,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.BotSettings -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                BotSettingsScreen(
                    app = app,
                    host = host,
                    botId = route.botId,
                    initialTab = route.tab,
                    onNavigate = onNavigate,
                    onBack = onBack,
                    onDeleted = onBack,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.BotChannelEntry -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                BotChannelEntryScreen(
                    app = app,
                    host = host,
                    botId = route.botId,
                    channelKey = route.channelKey,
                    onBack = onBack,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.BotWebhookDetail -> {
            val host = resolveHost(route.hostId)
            if (host != null) {
                BotWebhookDetailScreen(
                    app = app,
                    host = host,
                    botId = route.botId,
                    webhookId = route.webhookId,
                    onBack = onBack,
                )
            } else {
                HostMissingFallback(onBack = onBack)
            }
        }

        is AppRoute.NewBot -> NewBotScreen(
            app = app,
            initialHostId = route.hostId,
            prefill = route.prefill,
            startWithTemplates = route.startWithTemplates,
            onCreated = { hostId, botId ->
                onBack()
                onNavigate(AppRoute.BotPage(hostId, botId))
            },
            onBack = onBack,
        )

        // 以下主路由已由 KettuAppRoot.RouteDispatcher 优先处理，此处保底返回
        is AppRoute.Session,
        is AppRoute.RoutineRun,
        is AppRoute.Search,
        is AppRoute.Overview,
        is AppRoute.OverviewDetail,
        is AppRoute.NewSession,
        -> HostMissingFallback(onBack = onBack)
    }
}

/** Shared secondary navigation top bar with symmetric 48dp leading/trailing slots for exact title centering. */
@Composable
internal fun SecondaryTopBar(
    title: String,
    subtitle: String? = null,
    onBack: () -> Unit,
    trailing: (@Composable () -> Unit)? = null,
) {
    val colors = Palette.colors
    val tabletSidebarToggle = LocalTabletSidebarToggle.current
    val tabletSidebarOpen = LocalTabletSidebarOpen.current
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
                .padding(horizontal = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                if (tabletSidebarToggle != null) {
                    TabletSidebarToggleButton(
                        isOpen = tabletSidebarOpen,
                        onClick = tabletSidebarToggle,
                    )
                }
                KettuGlassIconButton(
                    icon = KettuIcon.Back,
                    contentDescription = KettuStrings.t("Back"),
                    onClick = onBack,
                    hazeState = null,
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
        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
    }
}

/** 当目标电脑已移除或不可用时的安全回退页。 */
@Composable
private fun HostMissingFallback(onBack: () -> Unit) {
    val colors = Palette.colors
    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app),
    ) {
        SecondaryTopBar(title = KettuStrings.t("Computer"), onBack = onBack)
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            KettuIconView(icon = KettuIcon.Laptop, size = 34.dp, tint = colors.ink3)
            Spacer(Modifier.height(12.dp))
            Text(
                text = KettuStrings.t("This computer is no longer paired."),
                style = KettuType.rowTitle,
                color = colors.ink,
            )
            Spacer(Modifier.height(16.dp))
            KettuButton(
                text = KettuStrings.t("Back"),
                style = KettuButtonStyle.Subtle,
                onClick = onBack,
            )
        }
    }
}
