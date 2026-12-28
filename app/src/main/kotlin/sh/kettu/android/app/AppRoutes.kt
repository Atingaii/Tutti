package cn.sparkon.tutti.app

import kotlinx.serialization.Serializable
import cn.sparkon.tutti.ui.bots.BotPanelSection
import cn.sparkon.tutti.ui.bots.BotSettingsTab
import cn.sparkon.tutti.ui.bots.NewBotPrefill
import sh.kettu.kit.model.PermissionScope

/** Top-level navigation tabs matching iOS AppSection order. */
enum class AppSection {
    Sessions,
    Artifacts,
    Routines,
    Usage,
}

/** 会话引用。 */
@Serializable
data class SessionRef(
    val hostId: String,
    val sessionId: String,
)

/** Reference to a routine run's session carrying banner metadata (matches iOS `RoutineRunRef`). */
@Serializable
data class RoutineRunRef(
    val hostId: String,
    val routineId: String,
    val sessionId: String,
    val routineName: String,
    val runTime: Double? = null,
    val level: PermissionScope.Level = PermissionScope.Level.READ,
)

/** Workflow 需求任务引用。 */
@Serializable
data class TaskRef(
    val hostId: String,
    val taskId: String,
)

/** 新建会话目标参数（支持从项目、分享面板或主按钮带入预填信息）。 */
@Serializable
data class NewSessionTarget(
    val hostId: String? = null,
    val projectPath: String? = null,
    val agentId: String? = null,
    val draft: String = "",
    /** The user wrote [draft], as with a share's note, so it is kept like what they type on the page. */
    val draftIsTyped: Boolean = false,
    val sharedFiles: List<SharedFile> = emptyList(),
    val noProject: Boolean = false,
)

/** A file shared from another app, copied into the app's cache while the grant to read it lasted. */
@Serializable
data class SharedFile(
    val path: String,
    val name: String,
    val mimeType: String? = null,
)

/** 主机页内管理子页面枚举。 */
enum class HostManagePage {
    Agents,
    Harnesses,
    RemoteAccess,
    HostFiles,
    CloudSync,
    Updates,
    Memory,
    Sharing,
    ComputerUse,
    ReportProblem,
}

/** You（头像设置页）下的各子页面枚举。 */
enum class YouSubPage {
    Account,
    Name,
    Connection,
    Input,
    Notifications,
    Appearance,
    AppIcon,
    Security,
    Storage,
    Help,
    WhatsNew,
    About,
    Acknowledgements,
}

/** 会话项目面板类型（对齐桌面与 iOS 统一面板菜单）。 */
enum class SessionPanelKind {
    Files,
    Changes,
    Terminal,
    Browser,
    Devices,
    Computer,
    Board,
    SubSessions,
    Requests,
    Artifacts,
    Swarm,
}

/** Top-level Marketplace spaces (Discover and Installed). */
enum class MarketTabKind {
    Discover,
    Installed,
}

/** 全应用导航路由密封类型，1:1 覆盖 iOS AppRoute 全部页面。 */
// Serializable, as each tab's pages are saved for a recreated activity or a process death.
@Serializable
sealed interface AppRoute {
    @Serializable data class Session(val ref: SessionRef) : AppRoute
    @Serializable data class SessionPanel(
        val ref: SessionRef,
        val kind: SessionPanelKind,
        /** The terminal to show first, when [kind] is [SessionPanelKind.Terminal]. */
        val terminalId: String? = null,
    ) : AppRoute
    @Serializable data class ProjectPanel(
        val hostId: String,
        val projectPath: String,
        val kind: SessionPanelKind,
    ) : AppRoute
    @Serializable data class PluginPanel(
        val hostId: String,
        val pluginId: String,
        val viewId: String,
        val sessionId: String? = null,
        val projectPath: String = "",
    ) : AppRoute
    @Serializable data class FileViewer(
        val hostId: String,
        val projectPath: String,
        val filePath: String,
        val line: Int? = null,
        val startInEditMode: Boolean = false,
    ) : AppRoute
    @Serializable data class DiffViewer(val hostId: String, val projectPath: String, val filePath: String) : AppRoute
    @Serializable data class Task(val ref: TaskRef) : AppRoute
    @Serializable data class TaskDocument(val ref: TaskRef, val roundId: String) : AppRoute
    @Serializable data object Search : AppRoute
    @Serializable data object Overview : AppRoute
    @Serializable data class OverviewDetail(val hostId: String, val parentId: String) : AppRoute
    @Serializable data class NewSession(val target: NewSessionTarget = NewSessionTarget()) : AppRoute
    @Serializable data class NewSubSession(val parent: SessionRef) : AppRoute
    @Serializable data class PhoneReport(val includeCrash: Boolean = false) : AppRoute
    @Serializable data object Hosts : AppRoute
    @Serializable data object AddComputer : AppRoute
    @Serializable data class Pairing(
        val initialLink: String? = null,
        val confirmExternalLink: Boolean = false,
    ) : AppRoute
    @Serializable data class Host(val hostId: String) : AppRoute
    @Serializable data class HostProjects(val hostId: String) : AppRoute
    @Serializable data class HostSessions(val hostId: String, val filter: String = "all") : AppRoute
    @Serializable data class HostSettings(val hostId: String) : AppRoute
    @Serializable data class ArchivedSessions(
        val hostId: String,
        val projectPath: String? = null,
        val noProject: Boolean = false,
    ) : AppRoute
    @Serializable data class HostManage(
        val hostId: String,
        val page: HostManagePage,
        val recordedFrom: Double? = null,
        val recordedTo: Double? = null,
    ) : AppRoute
    @Serializable data class AgentDetail(val hostId: String, val agentId: String) : AppRoute
    @Serializable data class HarnessDetail(val hostId: String, val harnessId: String) : AppRoute
    @Serializable data class HarnessLog(val hostId: String, val harnessId: String) : AppRoute
    @Serializable data class ModelProviders(val hostId: String) : AppRoute
    @Serializable data class SshServers(val hostId: String) : AppRoute
    @Serializable data class HostNotifications(val hostId: String) : AppRoute
    @Serializable data class HostLoad(val hostId: String) : AppRoute
    @Serializable data class RemoteDesktop(val hostId: String) : AppRoute
    @Serializable data class Project(val hostId: String, val path: String) : AppRoute
    @Serializable data class NoProject(val hostId: String) : AppRoute
    @Serializable data class ProjectWorktreeSettings(val hostId: String, val path: String) : AppRoute
    @Serializable data class ProjectWorktrees(val hostId: String, val path: String) : AppRoute
    @Serializable data class Routines(val hostId: String? = null) : AppRoute
    @Serializable data class RoutineDetail(val hostId: String, val routineId: String) : AppRoute
    @Serializable data class RoutineRun(val runRef: RoutineRunRef) : AppRoute
    @Serializable data class NewRoutine(val hostId: String? = null) : AppRoute
    @Serializable data class Usage(val hostId: String? = null) : AppRoute
    @Serializable data class PlanLimits(val hostId: String, val cardKey: String) : AppRoute
    @Serializable data class Marketplace(
        val hostId: String,
        val tab: MarketTabKind = MarketTabKind.Discover,
        val initialFilter: String? = null,
    ) : AppRoute
    @Serializable data class MarketItem(
        val hostId: String,
        val itemKind: String,
        val itemId: String,
    ) : AppRoute
    @Serializable data class MarketYou(val hostId: String) : AppRoute
    @Serializable data class MarketListing(val hostId: String, val listingId: String) : AppRoute
    @Serializable data class MarketPublisher(val hostId: String, val handle: String) : AppRoute
    @Serializable data class PluginHome(val hostId: String, val pluginId: String) : AppRoute
    @Serializable data class InstalledThemeDetail(val hostId: String? = null, val themeId: String) : AppRoute
    @Serializable data class McpServerDetail(val hostId: String, val serverId: String) : AppRoute
    @Serializable data class MarketSkillDetail(val hostId: String, val skillId: String) : AppRoute
    @Serializable data class MarketBuiltin(val hostId: String) : AppRoute
    @Serializable data class WorkflowDetail(val hostId: String, val workflowId: String) : AppRoute
    @Serializable data class Artifact(
        val hostId: String,
        val artifactId: String,
        val initialSheet: String? = null,
        val initialPlace: String? = null,
    ) : AppRoute
    @Serializable data object You : AppRoute
    @Serializable data class YouPage(val page: YouSubPage) : AppRoute
    @Serializable data object ThemeLibrary : AppRoute
    @Serializable data object Language : AppRoute
    @Serializable data object Bots : AppRoute
    @Serializable data class BotPage(val hostId: String, val botId: String) : AppRoute
    @Serializable data class BotChat(
        val hostId: String,
        val botId: String,
        val chatId: String = "main",
        val draftQuote: String? = null,
    ) : AppRoute
    @Serializable data class BotPanel(
        val hostId: String,
        val botId: String,
        val section: BotPanelSection = BotPanelSection.Tasks,
    ) : AppRoute
    @Serializable data class BotWorkRecord(val hostId: String, val botId: String) : AppRoute
    @Serializable data class BotDoneIssues(val hostId: String, val botId: String) : AppRoute
    @Serializable data class BotTaskDetail(
        val hostId: String,
        val botId: String,
        val requestId: String,
    ) : AppRoute
    @Serializable data class BotSettings(
        val hostId: String,
        val botId: String,
        val tab: BotSettingsTab = BotSettingsTab.Brain,
    ) : AppRoute
    @Serializable data class BotChannelEntry(
        val hostId: String,
        val botId: String,
        val channelKey: String,
    ) : AppRoute
    @Serializable data class BotWebhookDetail(
        val hostId: String,
        val botId: String,
        val webhookId: String,
    ) : AppRoute
    @Serializable data class NewBot(
        val hostId: String? = null,
        val prefill: NewBotPrefill? = null,
        val startWithTemplates: Boolean = false,
    ) : AppRoute
}
