package cn.sparkon.tutti.ui.newsession
import cn.sparkon.tutti.ui.common.topSafeInsetPadding

import android.net.Uri
import androidx.browser.customtabs.CustomTabsIntent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isAltPressed
import androidx.compose.ui.input.key.isCtrlPressed
import androidx.compose.ui.input.key.isMetaPressed
import androidx.compose.ui.input.key.isShiftPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.AppSection
import cn.sparkon.tutti.app.HostManagePage
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.MarketTabKind
import cn.sparkon.tutti.app.NewSessionTarget
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.app.TaskRef
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.LazyListKeyUtils
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuGlassIconButton
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.LocalKettuHazeState
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.kettuHazeSource
import cn.sparkon.tutti.ui.common.kettuPressScale
import cn.sparkon.tutti.ui.common.rememberKettuHazeState
import cn.sparkon.tutti.ui.composer.AttachmentPickMode
import cn.sparkon.tutti.ui.composer.ComposerAttachmentCardsStrip
import cn.sparkon.tutti.ui.composer.ComposerBottomBackdrop
import cn.sparkon.tutti.ui.composer.ComposerModeAndModel
import cn.sparkon.tutti.ui.composer.ComposerModeIconButton
import cn.sparkon.tutti.ui.composer.ComposerPlusButton
import cn.sparkon.tutti.ui.composer.ComposerSendFace
import cn.sparkon.tutti.ui.composer.InlineSlashCommandPopup
import cn.sparkon.tutti.ui.composer.KettuGlassComposerTray
import cn.sparkon.tutti.ui.composer.MAX_ATTACHMENTS_PER_MESSAGE
import cn.sparkon.tutti.ui.composer.MAX_PROMPT_BYTES
import cn.sparkon.tutti.ui.composer.ModelComposerPill
import cn.sparkon.tutti.ui.composer.ModelPickerSheet
import cn.sparkon.tutti.ui.composer.PermissionModeSheet
import cn.sparkon.tutti.ui.composer.PluginMentionGroup
import cn.sparkon.tutti.ui.composer.PlusSheetActionRow
import cn.sparkon.tutti.ui.composer.SendFace
import cn.sparkon.tutti.ui.composer.SlashCommandsSheet
import cn.sparkon.tutti.ui.composer.SlashTrigger
import cn.sparkon.tutti.ui.composer.applySlashCommandSelection
import cn.sparkon.tutti.ui.composer.estimatePromptBytes
import cn.sparkon.tutti.ui.composer.filterSlashCommands
import cn.sparkon.tutti.ui.composer.findActiveSlashTrigger
import cn.sparkon.tutti.ui.composer.pickMode
import cn.sparkon.tutti.ui.composer.programmaticDraftValue
import cn.sparkon.tutti.ui.composer.readUriAttachment
import cn.sparkon.tutti.ui.composer.rememberCameraAttachmentPicker
import cn.sparkon.tutti.ui.composer.rememberMultiAttachmentPickers
import cn.sparkon.tutti.ui.projects.ImportSessionsSheet
import cn.sparkon.tutti.ui.projects.ProjectFolderBrowserSheet
import cn.sparkon.tutti.ui.projects.ProjectRpcActions
import sh.kettu.kit.client.addAttachment
import sh.kettu.kit.client.addProject
import sh.kettu.kit.client.artifacts
import sh.kettu.kit.client.dismissStar
import sh.kettu.kit.client.files
import sh.kettu.kit.client.gitBranches
import sh.kettu.kit.client.gitStatus
import sh.kettu.kit.client.kettuRoles
import sh.kettu.kit.client.removeAttachment
import sh.kettu.kit.client.searchMentions
import sh.kettu.kit.client.star
import sh.kettu.kit.client.starOpened
import sh.kettu.kit.client.starState
import sh.kettu.kit.client.startTask
import sh.kettu.kit.client.workflows
import sh.kettu.kit.client.worktreeSettings
import sh.kettu.kit.model.AgentDefaultProviderChoice
import sh.kettu.kit.model.AgentStatus
import sh.kettu.kit.model.Attachment
import sh.kettu.kit.model.SessionProviderArg
import sh.kettu.kit.model.SessionProviderView
import sh.kettu.kit.model.BranchList
import sh.kettu.kit.model.BranchName
import sh.kettu.kit.model.ConfigOption
import sh.kettu.kit.model.ConfigValue
import sh.kettu.kit.model.ContentRef
import sh.kettu.kit.model.GitHubStarState
import sh.kettu.kit.model.GitStatus
import sh.kettu.kit.model.KettuRole
import sh.kettu.kit.model.NewSessionPlace
import sh.kettu.kit.model.NewWorktree
import sh.kettu.kit.model.Pace
import sh.kettu.kit.model.PathFilter
import sh.kettu.kit.model.PluginMentionItem
import sh.kettu.kit.model.PluginMentionRef
import sh.kettu.kit.model.PluginMentionResult
import sh.kettu.kit.model.Project
import sh.kettu.kit.model.ProjectWorktreeSettings
import sh.kettu.kit.model.ReturnKeyAction
import sh.kettu.kit.model.ReturnKeyModifiers
import sh.kettu.kit.model.ReturnKeyPolicy
import sh.kettu.kit.model.RoleSuggests
import sh.kettu.kit.model.SlashCommand
import sh.kettu.kit.model.StepBy
import sh.kettu.kit.model.StepPick
import sh.kettu.kit.model.TaskStart
import sh.kettu.kit.model.UserContent
import sh.kettu.kit.model.WorkflowEntry
import sh.kettu.kit.model.harnessOf
import sh.kettu.kit.model.menuAgents
import sh.kettu.kit.model.startValues
import sh.kettu.kit.remote.RelayRegionService

/** Top-level creation mode: single agent Session vs multi-step Workflow task. */
private enum class ComposeKind { Session, Workflow }

/** Modal sheets opened from New Session. */
private enum class NewSessionSheetKind {
    None,
    Computer,
    Project,
    FolderBrowser,
    Worktree,
    Agent,
    Attach,
    Commands,
    Mode,
    Model,
}

/**
 * Stable state holder for New Session form selections, async metadata, mentions, and sheets.
 * Keeping mutable fields on a `@Stable` holder avoids monolithic local-variable state inside a
 * single `@Composable` body and simplifies cross-computer state transitions.
 */
@Stable
private class NewSessionFormState(
    val initialHostId: String?,
    initialProjectPath: String?,
    initialNoProject: Boolean,
    initialAgentId: String?,
    initialAgentUserSelected: Boolean,
    initialPendingExplicitAgentId: String?,
    initialDraft: String,
    initialPluginMentions: List<PluginMentionRef>,
    /** The computer of the draft the page opened with, kept while it is offline too. */
    val draftHostId: String?,
) {
    var nowMs by mutableLongStateOf(System.currentTimeMillis())
    var selectedHostId by mutableStateOf(initialHostId)
    var noProject by mutableStateOf(initialNoProject)
    var projectNeedsChoice by mutableStateOf(false)
    var projectSwitchNote by mutableStateOf<String?>(null)
    var selectedProjectPath by mutableStateOf(initialProjectPath)

    var agentNeedsChoice by mutableStateOf(false)
    var agentSwitchNote by mutableStateOf<String?>(null)
    var selectedAgentId by mutableStateOf(initialAgentId)
    var agentUserSelected by mutableStateOf(initialAgentUserSelected)
    var pendingExplicitAgentId by mutableStateOf(initialPendingExplicitAgentId)
    var draftProvider by mutableStateOf<SessionProviderArg?>(null)

    var hostRoles by mutableStateOf<List<KettuRole>>(emptyList())
    var activeRole by mutableStateOf<KettuRole?>(null)
    var pendingRoleModel by mutableStateOf<String?>(null)
    var pendingRoleEffort by mutableStateOf<String?>(null)

    var latestArtifacts by mutableStateOf<List<NewSessionArtifactItem>>(emptyList())

    var worktree by mutableStateOf(WorktreeChoice())
    var worktreeSettings by mutableStateOf(ProjectWorktreeSettings())
    var branchList by mutableStateOf<BranchList?>(null)
    var gitStatus by mutableStateOf<GitStatus?>(null)
    var loadingBranches by mutableStateOf(false)

    var composeKind by mutableStateOf(ComposeKind.Session)
    var workflowList by mutableStateOf<List<WorkflowEntry>>(emptyList())
    var loadingWorkflows by mutableStateOf(false)
    var selectedWorkflowId by mutableStateOf<String?>(null)
    var selectedPace by mutableStateOf(Pace.BALANCED)
    var stepPinsExpanded by mutableStateOf(false)
    val stepPins = mutableStateMapOf<String, StepPick>()

    var draftFieldValue by mutableStateOf(programmaticDraftValue(initialDraft))
    var pendingPluginMentions by mutableStateOf(initialPluginMentions)
    var projectFiles by mutableStateOf<List<String>>(emptyList())
    var loadingProjectFiles by mutableStateOf(false)
    var projectFilesLoadedKey by mutableStateOf<String?>(null)
    var pluginMentionGroups by mutableStateOf<List<PluginMentionGroup>>(emptyList())
    var loadingPluginMentions by mutableStateOf(false)

    var starState by mutableStateOf<GitHubStarState?>(null)
    var starring by mutableStateOf(false)

    var submitting by mutableStateOf(false)
    var errorText by mutableStateOf<String?>(null)

    var activeSheet by mutableStateOf(NewSessionSheetKind.None)
    var importingProject by mutableStateOf<Project?>(null)
    var bottomTrayHeightPx by mutableIntStateOf(0)

    val effectiveProjectPath: String?
        get() = if (noProject || projectNeedsChoice) null else selectedProjectPath

    val effectiveAgentId: String?
        get() = if (agentNeedsChoice) null else selectedAgentId

    fun resetGitState() {
        worktree = WorktreeChoice()
        worktreeSettings = ProjectWorktreeSettings()
        branchList = null
        gitStatus = null
    }

    fun selectProject(path: String?) {
        selectedProjectPath = path
        noProject = path == null
        projectNeedsChoice = false
        projectSwitchNote = null
        if (path == null) worktree = WorktreeChoice()
    }

    fun selectAgent(status: AgentStatus) {
        if (status.id != selectedAgentId || agentNeedsChoice) {
            selectedAgentId = status.id
            draftProvider = null
            activeRole = null
            pendingRoleModel = null
            pendingRoleEffort = null
        }
        agentUserSelected = true
        pendingExplicitAgentId = null
        agentNeedsChoice = false
        agentSwitchNote = null
    }

    fun markAgentUserSelected() {
        if (!agentNeedsChoice && selectedAgentId != null) {
            agentUserSelected = true
            pendingExplicitAgentId = null
        }
    }

    fun applyReconciledAgent(reconciled: NewSessionAgentReconciliation) {
        if (reconciled.agentChanged) {
            selectedAgentId = reconciled.agentId
            draftProvider = null
            activeRole = null
            pendingRoleModel = null
            pendingRoleEffort = null
        }
        agentUserSelected = reconciled.agentUserSelected
        if (reconciled.agentUserSelected) {
            pendingExplicitAgentId = null
        }
    }

    fun selectRole(role: KettuRole, usableAgents: List<AgentStatus>) {
        val suggested = role.suggests.agent?.let { aid ->
            usableAgents.firstOrNull { it.id == aid }
                ?: usableAgents.firstOrNull { harnessOf(it.id).equals(aid, ignoreCase = true) }
        }
        if (suggested != null) {
            if (suggested.id != selectedAgentId || agentNeedsChoice) {
                draftProvider = null
            }
            selectedAgentId = suggested.id
            agentUserSelected = true
            pendingExplicitAgentId = null
            agentNeedsChoice = false
            agentSwitchNote = null
        }
        activeRole = role
        pendingRoleModel = role.suggests.model
        pendingRoleEffort = role.suggests.effort
    }

    fun switchHost(
        nextHost: HostModel,
        prevHostId: String?,
        prevHostState: HostUiState?,
        nextHostState: HostUiState,
    ) {
        if (nextHost.id == (prevHostId ?: selectedHostId)) return
        val prevProjPath = if (projectNeedsChoice || noProject) null else selectedProjectPath
        val prevProjName = prevProjPath?.let { p ->
            prevHostState?.projects?.firstOrNull { it.path == p }?.name ?: ProjectRpcActions.folderName(p)
        }
        val prevAid = if (agentNeedsChoice) null else selectedAgentId
        val prevAgentName = prevAid?.let { aid ->
            prevHostState?.agents?.firstOrNull { it.id == aid }?.name ?: aid
        }

        pendingPluginMentions = emptyList()
        draftProvider = null
        pendingExplicitAgentId = null
        activeRole = null
        pendingRoleModel = null
        pendingRoleEffort = null
        stepPins.clear()
        resetGitState()
        errorText = null

        val resolved = resolveCrossComputerSwitch(
            prevNoProject = noProject,
            prevProjectPath = prevProjPath,
            prevProjectName = prevProjName,
            prevAgentId = prevAid,
            prevAgentName = prevAgentName,
            targetHostName = nextHostState.name,
            targetProjects = nextHostState.projects,
            targetUsableAgents = nextHostState.agents.menuAgents(),
            prevAgentExplicit = agentUserSelected,
            targetDefaultAgentId = nextHostState.defaultAgentId,
            targetDisabledAgentIds = nextHostState.disabledAgentIds,
        )
        selectedHostId = nextHost.id
        selectedProjectPath = resolved.projectPath
        noProject = resolved.noProject
        projectNeedsChoice = resolved.projectNeedsChoice
        projectSwitchNote = resolved.projectSwitchNote
        selectedAgentId = resolved.agentId
        agentNeedsChoice = resolved.agentNeedsChoice
        agentSwitchNote = resolved.agentSwitchNote
        agentUserSelected = resolved.agentUserSelected
    }
}

/**
 * New Session & New Task screen aligned 1:1 with the approved v21 block layout (`g2-new` & iOS PR #222).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun NewSessionScreen(
    app: AppModel,
    target: NewSessionTarget,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    @Suppress("UNUSED_VARIABLE")
    val langVersion = LocalLanguageVersion.current
    val context = LocalContext.current
    val appContext = context.applicationContext
    val haptic = LocalHapticFeedback.current
    val scope = rememberCoroutineScope()
    val ui by app.state.collectAsState()
    val regionSnapshot by app.regionSnapshot.collectAsState()
    val accountStatus by app.account.status.collectAsState()
    val colors = Palette.colors

    val hostStates = ui.hosts.associate { it.id to it.state.collectAsState().value }
    val onlineHosts = remember(ui.hosts, hostStates) {
        ui.hosts.filter { hostStates[it.id]?.effectiveLinkVisual() == HostLinkVisual.Online }
    }

    val drafts = app.newSessionDrafts
    val savedDraftId = rememberSaveable(target) { mutableStateOf<String?>(null) }
    val opened = remember(target) {
        drafts.open(savedDraftId.value, target).also { savedDraftId.value = it.draft.id }
    }

    val form = remember(opened) {
        val draftPlace = opened.draft.place.takeIf { opened.restored }
        val preferred = draftPlace?.hostId ?: target.hostId ?: ui.hostFilter
        val resolvedHost = ui.hosts.firstOrNull { it.id == draftPlace?.hostId }
            ?: onlineHosts.firstOrNull { it.id == preferred }
            ?: onlineHosts.firstOrNull()
            ?: ui.hosts.firstOrNull { it.id == preferred }
            ?: ui.hosts.firstOrNull()
        val initHostState = resolvedHost?.let { hostStates[it.id] }
        val initProjects = initHostState?.projects?.filterNot { it.missing || it.archivedAt != null }.orEmpty()
        val initProjPath = when {
            draftPlace?.noProject == true -> null
            draftPlace?.projectPath != null -> draftPlace.projectPath
            target.noProject -> null
            target.projectPath != null -> target.projectPath
            initProjects.isNotEmpty() -> initProjects.maxByOrNull { it.lastOpenedAt }?.path
            else -> null
        }
        val initNoProj = (draftPlace?.noProject ?: target.noProject) || (initProjPath == null && initHostState?.loaded == true && initProjects.isEmpty())
        val initAgents = initHostState?.agents?.menuAgents().orEmpty()
        val explicitTargetAgent = target.agentId?.trim()?.takeIf { it.isNotEmpty() }
        val initAgent = resolveNewSessionAgentId(
            usableAgents = initAgents,
            configuredDefaultAgentId = initHostState?.defaultAgentId,
            explicitAgentId = explicitTargetAgent,
            disabledAgentIds = initHostState?.disabledAgentIds.orEmpty(),
        )
        val explicitMatched = explicitTargetAgent != null && initAgent == explicitTargetAgent
        val keepPendingExplicit = !explicitMatched && explicitTargetAgent != null && initHostState?.loaded != true
        NewSessionFormState(
            initialHostId = draftPlace?.hostId ?: resolvedHost?.id,
            initialProjectPath = initProjPath,
            initialNoProject = initNoProj,
            initialAgentId = initAgent,
            initialAgentUserSelected = explicitMatched,
            initialPendingExplicitAgentId = if (keepPendingExplicit) explicitTargetAgent else null,
            initialDraft = opened.draft.text,
            initialPluginMentions = opened.draft.pluginMentions,
            draftHostId = draftPlace?.hostId,
        )
    }

    LaunchedEffect(Unit) {
        while (true) {
            delay(30_000L)
            form.nowMs = System.currentTimeMillis()
        }
    }

    val selectedHost = remember(form.selectedHostId, onlineHosts, ui.hosts) {
        ui.hosts.firstOrNull { it.id == form.selectedHostId && it.id == form.draftHostId }
            ?: onlineHosts.firstOrNull { it.id == form.selectedHostId }
            ?: onlineHosts.firstOrNull()
            ?: ui.hosts.firstOrNull { it.id == form.selectedHostId }
            ?: ui.hosts.firstOrNull()
    }
    val selectedHostState = selectedHost?.let { hostStates[it.id] }
    val isOnline = selectedHostState?.effectiveLinkVisual(form.nowMs) == HostLinkVisual.Online
    val effectiveProjectPath = form.effectiveProjectPath
    val usableAgents = remember(selectedHostState?.agents) {
        selectedHostState?.agents?.menuAgents().orEmpty()
    }
    val allVisibleAgentsCount = remember(selectedHostState?.agents, usableAgents) {
        selectedHostState?.agents.orEmpty().count { agent ->
            agent in usableAgents ||
                NewSessionAgentFormat.isOutdatedForNewSession(agent) ||
                NewSessionAgentFormat.isTurnedOff(agent) ||
                NewSessionAgentFormat.isNotInstalled(agent)
        }
    }
    val effectiveAgentId = form.effectiveAgentId
    val selectedAgent = remember(usableAgents, effectiveAgentId) {
        usableAgents.firstOrNull { it.id == effectiveAgentId }
    }

    // Reconcile initial/removed project & agent selections
    LaunchedEffect(selectedHost?.id, selectedHostState?.loaded, selectedHostState?.projects) {
        val st = selectedHostState ?: return@LaunchedEffect
        if (!st.loaded || form.projectNeedsChoice || form.noProject) return@LaunchedEffect
        val available = st.projects.filterNot { it.missing || it.archivedAt != null }
        val current = form.selectedProjectPath
        if (current == null) {
            val first = available.maxByOrNull { it.lastOpenedAt }?.path
            if (first != null) form.selectedProjectPath = first else form.noProject = true
        } else if (available.none { it.path == current }) {
            form.selectedProjectPath = available.maxByOrNull { it.lastOpenedAt }?.path
            if (form.selectedProjectPath == null) form.noProject = true
        }
    }
    LaunchedEffect(selectedHost?.id, isOnline, selectedHostState?.hostSettingsLoaded) {
        val h = selectedHost ?: return@LaunchedEffect
        if (isOnline && selectedHostState?.hostSettingsLoaded != true) {
            h.refreshHostSettings()
        }
    }
    LaunchedEffect(
        selectedHost?.id,
        selectedHostState?.loaded,
        usableAgents,
        selectedHostState?.defaultAgentId,
        selectedHostState?.disabledAgentIds,
        form.agentNeedsChoice,
    ) {
        if (form.submitting) return@LaunchedEffect
        val explicitTarget = form.pendingExplicitAgentId.takeIf { selectedHost?.id == form.initialHostId }
        val reconciled = reconcileNewSessionAgent(
            currentAgentId = form.selectedAgentId,
            agentNeedsChoice = form.agentNeedsChoice,
            agentUserSelected = form.agentUserSelected,
            usableAgents = usableAgents,
            configuredDefaultAgentId = selectedHostState?.defaultAgentId,
            disabledAgentIds = selectedHostState?.disabledAgentIds.orEmpty(),
            explicitTargetAgentId = explicitTarget,
        )
        if (reconciled.agentChanged || reconciled.agentUserSelected != form.agentUserSelected) {
            form.applyReconciledAgent(reconciled)
        }
        if (selectedHostState?.loaded == true && form.pendingExplicitAgentId != null) {
            form.pendingExplicitAgentId = null
        }
    }

    // Roles
    LaunchedEffect(selectedHost?.id, isOnline) {
        val h = selectedHost ?: return@LaunchedEffect
        if (!isOnline) {
            form.hostRoles = emptyList()
            return@LaunchedEffect
        }
        form.hostRoles = runCatching { h.client.kettuRoles() }.getOrDefault(emptyList())
    }

    // Latest artifacts across online hosts
    val onlineHostIdsKey = onlineHosts.joinToString(",") { it.id }
    LaunchedEffect(onlineHostIdsKey) {
        if (onlineHosts.isEmpty()) {
            form.latestArtifacts = emptyList()
            return@LaunchedEffect
        }
        val fetched = coroutineScope {
            onlineHosts.map { host ->
                async {
                    val st = host.state.value
                    runCatching { host.client.artifacts(deleted = false) }
                        .getOrDefault(emptyList())
                        .filter { it.deletedAt == null }
                        .map { art -> NewSessionArtifactItem(host = host, hostState = st, artifact = art) }
                }
            }.awaitAll().flatten()
        }
        form.latestArtifacts = fetched.sortedByDescending { it.artifact.updatedAt }.take(6)
    }

    // Prepared-session lifecycle
    val preparedController = remember(scope) { NewSessionPreparedSessionController(scope) }
    val preparedState by preparedController.state.collectAsState()
    val startKey = newSessionStartKey(selectedHost?.id, effectiveAgentId, effectiveProjectPath)
    LaunchedEffect(selectedHost, effectiveAgentId, effectiveProjectPath, isOnline, selectedHostState?.connectionEpoch) {
        preparedController.syncTarget(
            host = selectedHost,
            agentId = effectiveAgentId,
            projectPath = effectiveProjectPath,
            isOnline = isOnline,
            connectionEpoch = selectedHostState?.connectionEpoch ?: 0L,
        )
    }
    DisposableEffect(preparedController) { onDispose { preparedController.dispose() } }

    val startProvider = remember(
        form.draftProvider,
        effectiveAgentId,
        selectedHostState?.providers,
        selectedHostState?.agentProviders,
    ) {
        val state = selectedHostState
        if (state != null && effectiveAgentId != null) {
            newSessionProvider(form.draftProvider, state, effectiveAgentId)
        } else {
            null
        }
    }
    val activeOptions = remember(
        selectedHostState?.prepared,
        selectedHostState?.agentOptions,
        selectedHostState?.providers,
        startProvider,
        effectiveAgentId,
        preparedState.preparedForKey,
        preparedState.optionPicks,
        startKey,
    ) {
        resolveNewSessionOptions(
            prepared = selectedHostState?.prepared,
            preparedForKey = preparedState.preparedForKey,
            expectedKey = startKey,
            agentId = effectiveAgentId,
            agentOptions = selectedHostState?.agentOptions.orEmpty(),
            picks = preparedState.optionPicks,
            provider = startProvider,
            providers = selectedHostState?.providers.orEmpty(),
        )
    }

    // Apply Role suggested model & effort
    LaunchedEffect(activeOptions, form.pendingRoleModel, form.pendingRoleEffort) {
        val h = selectedHost ?: return@LaunchedEffect
        val aid = effectiveAgentId ?: return@LaunchedEffect
        form.pendingRoleModel?.let { wanted ->
            val modelOpt = activeOptions.firstOrNull { it.category == ConfigOption.Category.MODEL && !it.isBoolean }
            val matched = RoleSuggests.choice(wanted, modelOpt)
            if (modelOpt != null && matched != null) {
                preparedController.pickOption(h, aid, modelOpt.id, ConfigValue.Text(matched))
                form.pendingRoleModel = null
            }
        }
        form.pendingRoleEffort?.let { wanted ->
            val effortOpt = activeOptions.firstOrNull { it.category == ConfigOption.Category.THOUGHT_LEVEL && !it.isBoolean }
            val matched = RoleSuggests.choice(wanted, effortOpt)
            if (effortOpt != null && matched != null) {
                preparedController.pickOption(h, aid, effortOpt.id, ConfigValue.Text(matched))
                form.pendingRoleEffort = null
            }
        }
    }

    // Attachments controller & pickers
    val editorFocusRequester = remember { FocusRequester() }
    val attachmentsController = remember(opened) { drafts.attachments(opened.draft.id).also { it.dismissErrors() } }
    val attachmentsState by attachmentsController.state.collectAsState()
    LaunchedEffect(opened) {
        if (!opened.restored) attachmentsController.importSharedFiles(target.sharedFiles)
    }

    // Keep the draft with the place it is written for
    val draftText = form.draftFieldValue.text
    val draftPlace = selectedHost?.takeIf { form.selectedHostId == null || it.id == form.selectedHostId }?.let {
        NewSessionPlace(hostId = it.id, projectPath = effectiveProjectPath, noProject = form.noProject)
    }
    val adding = attachmentsState.isBusy || attachmentsState.isNotEmpty
    LaunchedEffect(opened, draftText, form.pendingPluginMentions, draftPlace, adding) {
        drafts.keep(opened.draft.id, target, draftText, form.pendingPluginMentions, draftPlace, adding)
    }
    DisposableEffect(drafts) { onDispose { drafts.store.flush() } }

    val attachmentPickers = rememberMultiAttachmentPickers(
        onImagesPicked = { uris ->
            stagePickedUris(uris, AttachmentPickMode.IMAGE, appContext, attachmentsController, form) {
                haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
            }
        },
        onFilesPicked = { uris ->
            stagePickedUris(uris, AttachmentPickMode.FILE, appContext, attachmentsController, form) {
                haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
            }
        },
        onLauncherUnavailable = { msg -> attachmentsController.reportError(msg) },
    )
    val cameraPicker = rememberCameraAttachmentPicker(
        onPhotoCaptured = { uri, cleanup ->
            val cur = attachmentsController.state.value
            if (cur.items.size + cur.processing >= MAX_ATTACHMENTS_PER_MESSAGE) {
                cleanup()
                attachmentsController.reportError(
                    KettuStrings.tf("Up to %lld attachments per message.", MAX_ATTACHMENTS_PER_MESSAGE),
                )
                return@rememberCameraAttachmentPicker
            }
            attachmentsController.addPickedBatch(
                loads = listOf(
                    suspend {
                        withContext(Dispatchers.IO) {
                            try {
                                readUriAttachment(appContext, uri, AttachmentPickMode.IMAGE)
                            } finally {
                                cleanup()
                            }
                        }
                    },
                ),
                onAdded = { haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove) },
            )
        },
        onError = { msg -> attachmentsController.reportError(msg) },
    )

    // Slash commands `/`
    val availableSlashCommands = remember(
        selectedHostState?.prepared,
        selectedHostState?.kettuCommands,
        preparedState.preparedForKey,
        startKey,
        effectiveAgentId,
        form.composeKind,
    ) {
        resolveNewSessionSlashCommands(
            prepared = selectedHostState?.prepared,
            preparedForKey = preparedState.preparedForKey,
            expectedKey = startKey,
            agentId = effectiveAgentId,
            kettuCommands = selectedHostState?.kettuCommands.orEmpty(),
            isWorkflowMode = form.composeKind == ComposeKind.Workflow,
        )
    }
    LaunchedEffect(selectedHost?.id, isOnline, form.composeKind) {
        val h = selectedHost ?: return@LaunchedEffect
        if (isOnline && form.composeKind == ComposeKind.Session) h.refreshKettuCommands()
    }
    val activeSlashTrigger = remember(form.draftFieldValue, availableSlashCommands, form.composeKind) {
        if (form.composeKind != ComposeKind.Session) null
        else findActiveSlashTrigger(form.draftFieldValue, availableSlashCommands)
    }
    val inlineSlashCommands = remember(activeSlashTrigger, availableSlashCommands) {
        val trigger = activeSlashTrigger ?: return@remember emptyList()
        filterSlashCommands(availableSlashCommands, trigger.query, limit = 8)
    }

    // `@` mentions (files + plugin mention sources)
    val pluginMentionSources = selectedHostState?.pluginMentionSources.orEmpty()
    val canMention = form.composeKind == ComposeKind.Session && isOnline &&
        (effectiveProjectPath != null || pluginMentionSources.isNotEmpty())
    val activeAtTrigger = remember(form.draftFieldValue, inlineSlashCommands, canMention) {
        if (!canMention || inlineSlashCommands.isNotEmpty()) null
        else findActiveAtTrigger(form.draftFieldValue)
    }
    val filesScopeKey = "${selectedHost?.id.orEmpty()}|${effectiveProjectPath.orEmpty()}"
    LaunchedEffect(activeAtTrigger != null, filesScopeKey, isOnline) {
        val h = selectedHost ?: return@LaunchedEffect
        val path = effectiveProjectPath ?: return@LaunchedEffect
        if (activeAtTrigger == null || !isOnline || form.projectFilesLoadedKey == filesScopeKey) return@LaunchedEffect
        form.loadingProjectFiles = true
        runCatching { h.client.files(path) }
            .onSuccess { list ->
                form.projectFiles = list.paths
                form.projectFilesLoadedKey = filesScopeKey
            }
        form.loadingProjectFiles = false
    }
    val inlineMentionFiles = remember(activeAtTrigger?.query, form.projectFiles, effectiveProjectPath) {
        val trigger = activeAtTrigger ?: return@remember emptyList()
        if (effectiveProjectPath == null || form.projectFiles.isEmpty()) return@remember emptyList()
        val q = trigger.query.trim()
        if (q.isEmpty()) form.projectFiles.take(8) else PathFilter.filter(q, form.projectFiles, 8).matches.map { it.path }
    }
    LaunchedEffect(activeAtTrigger?.query, selectedHost?.id, pluginMentionSources, isOnline) {
        val h = selectedHost
        val trigger = activeAtTrigger
        if (h == null || trigger == null || !isOnline || pluginMentionSources.isEmpty()) {
            form.pluginMentionGroups = emptyList()
            form.loadingPluginMentions = false
            return@LaunchedEffect
        }
        delay(120L)
        form.loadingPluginMentions = true
        val results = coroutineScope {
            pluginMentionSources.map { (pluginRef, decl) ->
                async {
                    runCatching {
                        h.client.searchMentions(
                            pluginId = pluginRef.pluginId,
                            source = decl.id,
                            query = trigger.query,
                        )
                    }.fold(
                        onSuccess = { res ->
                            when (res) {
                                is PluginMentionResult.Found -> PluginMentionGroup(pluginRef, decl, res.items)
                                is PluginMentionResult.Failed -> PluginMentionGroup(
                                    pluginRef,
                                    decl,
                                    emptyList(),
                                    res.error.detail ?: res.error.code,
                                )
                            }
                        },
                        onFailure = { err -> PluginMentionGroup(pluginRef, decl, emptyList(), err.message) },
                    )
                }
            }.awaitAll()
        }
        form.pluginMentionGroups = results
        form.loadingPluginMentions = false
    }

    LaunchedEffect(form.draftFieldValue.text) {
        val text = form.draftFieldValue.text
        if (form.pendingPluginMentions.isNotEmpty()) {
            form.pendingPluginMentions = form.pendingPluginMentions.filter { text.contains("@${it.word}") }
        }
    }

    // Git metadata & workflows & star state
    LaunchedEffect(selectedHost?.id, effectiveProjectPath, isOnline) {
        val h = selectedHost ?: return@LaunchedEffect
        val path = effectiveProjectPath
        if (path == null || !isOnline) {
            form.resetGitState()
            return@LaunchedEffect
        }
        form.loadingBranches = true
        runCatching { h.client.worktreeSettings(path) }.onSuccess { form.worktreeSettings = it }
        runCatching { h.client.gitStatus(path) }.onSuccess { status ->
            form.gitStatus = status
            if (form.worktree.base == null) {
                val base = status.head.branch ?: status.defaultBranch
                if (base != null) form.worktree = form.worktree.copy(base = base)
            }
        }
        runCatching { h.client.gitBranches(path) }.onSuccess { list ->
            form.branchList = list
            if (form.worktree.base == null) {
                val cur = list.branches.firstOrNull { it.current }?.name ?: list.branches.firstOrNull()?.name
                if (cur != null) form.worktree = form.worktree.copy(base = cur)
            }
        }
        form.loadingBranches = false
    }

    LaunchedEffect(form.composeKind, selectedHost?.id, isOnline) {
        val h = selectedHost ?: return@LaunchedEffect
        if (form.composeKind != ComposeKind.Workflow || !isOnline) return@LaunchedEffect
        form.loadingWorkflows = true
        runCatching { h.client.workflows() }
            .onSuccess { entries ->
                val usable = entries.filter { it.usable }
                form.workflowList = usable
                if (form.selectedWorkflowId == null || usable.none { it.id == form.selectedWorkflowId }) {
                    form.selectedWorkflowId = usable.firstOrNull()?.id
                }
            }
        form.loadingWorkflows = false
    }

    LaunchedEffect(selectedHost?.id, isOnline, ui.starDismissed) {
        val h = selectedHost ?: return@LaunchedEffect
        if (ui.starDismissed || !isOnline) return@LaunchedEffect
        runCatching { h.client.starState() }.onSuccess { form.starState = it }
    }

    LaunchedEffect(form.composeKind, selectedHost?.id, effectiveAgentId) {
        form.errorText = null
    }
    LaunchedEffect(preparedState.error) {
        preparedState.error?.let { form.errorText = it }
    }
    LaunchedEffect(form.composeKind) {
        if (form.composeKind == ComposeKind.Workflow && form.activeSheet in setOf(
                NewSessionSheetKind.Attach,
                NewSessionSheetKind.Commands,
                NewSessionSheetKind.Mode,
                NewSessionSheetKind.Model,
            )
        ) {
            form.activeSheet = NewSessionSheetKind.None
        }
    }

    val pillsState = remember(activeOptions, effectiveAgentId, selectedAgent?.name, form.composeKind) {
        resolveNewSessionComposerPills(
            options = activeOptions,
            agentId = effectiveAgentId,
            agentName = selectedAgent?.name,
            includeMode = form.composeKind == ComposeKind.Session,
        )
    }
    val selectedWorkflow = remember(form.workflowList, form.selectedWorkflowId) {
        form.workflowList.firstOrNull { it.id == form.selectedWorkflowId }
    }
    val customFullBranch = remember(form.worktree.customSlug, form.worktreeSettings.branchTemplate) {
        BranchName.named(form.worktree.customSlug.trim().ifEmpty { null }, form.worktreeSettings.branchTemplate)
    }
    val branchError = remember(form.worktree.enabled, customFullBranch) {
        if (form.worktree.enabled && customFullBranch != null) BranchName.problem(customFullBranch) else null
    }
    val noAgent = selectedHost != null && isOnline && usableAgents.isEmpty() && form.composeKind == ComposeKind.Session
    val canSend = (form.draftFieldValue.text.isNotBlank() || attachmentsState.isNotEmpty) &&
        !attachmentsState.isBusy &&
        !form.submitting &&
        isOnline &&
        !form.projectNeedsChoice &&
        effectiveAgentId != null &&
        branchError == null &&
        (
            form.composeKind == ComposeKind.Session ||
                (selectedWorkflow != null && effectiveProjectPath != null && attachmentsState.isEmpty)
            )

    val onSubmit: () -> Unit = {
        submitNewSession(
            scope = scope,
            host = selectedHost,
            isOnline = isOnline,
            form = form,
            selectedWorkflow = selectedWorkflow,
            customFullBranch = customFullBranch,
            branchError = branchError,
            preparedController = preparedController,
            attachmentsController = attachmentsController,
            onSent = {
                form.draftFieldValue = programmaticDraftValue("")
                form.pendingPluginMentions = emptyList()
                drafts.sent(opened.draft.id)
            },
            onNavigate = onNavigate,
        )
    }

    val hazeState = rememberKettuHazeState()
    val density = LocalDensity.current
    val listBottomPadding = with(density) { form.bottomTrayHeightPx.toDp() } + 14.dp

    CompositionLocalProvider(LocalKettuHazeState provides hazeState) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .background(colors.app)
                .topSafeInsetPadding(),
        ) {
            // Top bar: circular glass Close + centered Session | Workflow segmented control
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(54.dp)
                    .padding(horizontal = 8.dp),
            ) {
                KettuGlassIconButton(
                    icon = KettuIcon.Close,
                    contentDescription = KettuStrings.t("Close"),
                    onClick = onBack,
                    iconSize = 17.dp,
                    hazeState = null,
                    modifier = Modifier.align(Alignment.CenterStart),
                )
                if (onlineHosts.isNotEmpty()) {
                    KettuSegmentedControl(
                        options = listOf(
                            ComposeKind.Session to KettuStrings.t("Session"),
                            ComposeKind.Workflow to KettuStrings.t("Workflow"),
                        ),
                        selected = form.composeKind,
                        onSelect = { form.composeKind = it },
                        modifier = Modifier
                            .align(Alignment.Center)
                            .widthIn(min = 176.dp, max = 210.dp),
                    )
                } else {
                    Text(
                        text = KettuStrings.t("New session"),
                        style = KettuType.navTitle,
                        color = colors.ink,
                        modifier = Modifier.align(Alignment.Center),
                    )
                }
            }

            Box(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth(),
            ) {
                NewSessionBodyList(
                    app = app,
                    form = form,
                    hosts = ui.hosts,
                    onlineHosts = onlineHosts,
                    hostStates = hostStates,
                    selectedHost = selectedHost,
                    selectedHostState = selectedHostState,
                    usableAgents = usableAgents,
                    allVisibleAgentsCount = allVisibleAgentsCount,
                    noAgent = noAgent,
                    customFullBranch = customFullBranch,
                    branchError = branchError,
                    profileName = accountStatus.accountOrNull?.profile?.name,
                    starDismissed = ui.starDismissed,
                    attachmentsEmpty = attachmentsState.isEmpty,
                    regionSnapshot = regionSnapshot,
                    listBottomPadding = listBottomPadding,
                    onSwitchHost = { next ->
                        val nextState = hostStates[next.id] ?: next.state.value
                        form.switchHost(next, selectedHost?.id, selectedHostState, nextState)
                    },
                    onBack = onBack,
                    onNavigate = onNavigate,
                    modifier = Modifier
                        .fillMaxSize()
                        .imePadding()
                        .kettuHazeSource(hazeState),
                )

                NewSessionComposerBar(
                    form = form,
                    selectedHost = selectedHost,
                    selectedHostState = selectedHostState,
                    onlineHosts = onlineHosts,
                    isOnline = isOnline,
                    returnToSend = ui.returnToSend,
                    noAgent = noAgent,
                    canSend = canSend,
                    pillsState = pillsState,
                    attachmentsState = attachmentsState,
                    availableSlashCommands = availableSlashCommands,
                    activeSlashTrigger = activeSlashTrigger,
                    inlineSlashCommands = inlineSlashCommands,
                    activeAtTrigger = activeAtTrigger,
                    inlineMentionFiles = inlineMentionFiles,
                    editorFocusRequester = editorFocusRequester,
                    onRemoveAttachment = { id ->
                        form.errorText = null
                        attachmentsController.remove(id)
                    },
                    onDismissAttachmentErrors = { attachmentsController.dismissErrors() },
                    onSubmit = onSubmit,
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .fillMaxWidth()
                        .imePadding()
                        .onSizeChanged { form.bottomTrayHeightPx = it.height },
                )
            }
        }
    }

    NewSessionModalSheets(
        app = app,
        scope = scope,
        form = form,
        hosts = ui.hosts,
        hostStates = hostStates,
        selectedHost = selectedHost,
        selectedHostState = selectedHostState,
        isOnline = isOnline,
        usableAgents = usableAgents,
        canMention = canMention,
        availableSlashCommands = availableSlashCommands,
        pillsState = pillsState,
        preparedState = preparedState,
        preparedController = preparedController,
        regionSnapshot = regionSnapshot,
        hasCamera = cameraPicker.isAvailable,
        editorFocusRequester = editorFocusRequester,
        onPickImages = { attachmentPickers.pickImages() },
        onTakePhoto = { cameraPicker.capturePhoto() },
        onPickFiles = { attachmentPickers.pickFiles() },
        onNavigate = onNavigate,
    )
}

private fun stagePickedUris(
    uris: List<Uri>,
    mode: AttachmentPickMode,
    appContext: android.content.Context,
    attachmentsController: NewSessionAttachmentsController,
    form: NewSessionFormState,
    onAdded: () -> Unit,
) {
    if (uris.isEmpty()) return
    form.errorText = null
    val loads: List<suspend () -> Triple<ByteArray, String, String>> = uris.map { uri ->
        suspend { withContext(Dispatchers.IO) { readUriAttachment(appContext, uri, mode) } }
    }
    attachmentsController.addPickedBatch(loads = loads, onAdded = onAdded)
}

private fun submitNewSession(
    scope: CoroutineScope,
    host: HostModel?,
    isOnline: Boolean,
    form: NewSessionFormState,
    selectedWorkflow: WorkflowEntry?,
    customFullBranch: String?,
    branchError: String?,
    preparedController: NewSessionPreparedSessionController,
    attachmentsController: NewSessionAttachmentsController,
    onSent: suspend () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val h = host ?: return
    val promptText = form.draftFieldValue.text.trim()
    val stagedSnapshot = attachmentsController.state.value
    if ((promptText.isEmpty() && stagedSnapshot.isEmpty) || stagedSnapshot.isBusy || form.submitting) return
    if (form.composeKind == ComposeKind.Workflow && stagedSnapshot.isNotEmpty) return
    if (!isOnline) {
        form.errorText = KettuStrings.t("This computer is offline.")
        return
    }
    if (form.projectNeedsChoice) {
        form.errorText = KettuStrings.t("Choose a project")
        return
    }
    val agentId = form.effectiveAgentId
    if (agentId == null) {
        form.errorText = KettuStrings.t("Choose an agent first.")
        return
    }
    if (branchError != null) {
        form.errorText = KettuStrings.tf("Invalid branch name: %@", branchError)
        return
    }
    if (form.composeKind == ComposeKind.Session &&
        estimatePromptBytes(promptText, stagedSnapshot.previewAttachments) > MAX_PROMPT_BYTES
    ) {
        form.errorText = KettuStrings.t("The message is over 20 MB with its attachments. Remove some to send.")
        return
    }

    val effectiveProjectPath = form.effectiveProjectPath
    val composeKind = form.composeKind
    val worktreeSnapshot = form.worktree
    val paceSnapshot = form.selectedPace
    val pinsSnapshot = form.stepPins.toMap().takeIf { it.isNotEmpty() }
    val pluginRefsSnapshot = form.pendingPluginMentions
    val roleRef = form.activeRole?.ref

    form.submitting = true
    form.errorText = null
    scope.launch {
        preparedController.awaitSettled()
        val latestPrep = preparedController.state.value
        val latestHostState = h.state.value
        val latestKey = newSessionStartKey(h.id, agentId, effectiveProjectPath)
        val startProvider = newSessionProvider(form.draftProvider, latestHostState, agentId)
        val latestOptions = resolveNewSessionOptions(
            prepared = latestHostState.prepared,
            preparedForKey = latestPrep.preparedForKey,
            expectedKey = latestKey,
            agentId = agentId,
            agentOptions = latestHostState.agentOptions,
            picks = latestPrep.optionPicks,
            provider = startProvider,
            providers = latestHostState.providers,
        )
        val startOpts = latestOptions.startValues(latestPrep.optionPicks)
        val preparedId = latestPrep.matchedPreparedId(latestKey)

        if (composeKind == ComposeKind.Workflow) {
            if (selectedWorkflow == null || effectiveProjectPath == null) {
                form.errorText = KettuStrings.t("Workflow tasks require a project and a workflow.")
                form.submitting = false
                return@launch
            }
            val wt = if (worktreeSnapshot.enabled && worktreeSnapshot.base != null) {
                TaskStart.Worktree(base = worktreeSnapshot.base, branch = customFullBranch)
            } else null
            val req = TaskStart(
                projectPath = effectiveProjectPath,
                workflowId = selectedWorkflow.id,
                text = promptText,
                pace = paceSnapshot,
                agentId = agentId,
                options = startOpts,
                pins = pinsSnapshot,
                worktree = wt,
            )
            // Once asked for, its answer is waited for though the page is closed, so what was sent is not kept.
            runCatching { withContext(NonCancellable) { h.client.startTask(req).also { onSent() } } }
                .onSuccess { created ->
                    h.refreshAll()
                    form.submitting = false
                    onNavigate(AppRoute.Task(TaskRef(h.id, created.id)))
                }
                .onFailure { err ->
                    form.errorText = err.message ?: KettuStrings.t("Could not start task")
                    form.submitting = false
                }
        } else {
            val wt = if (worktreeSnapshot.enabled && effectiveProjectPath != null && worktreeSnapshot.base != null) {
                NewWorktree(base = worktreeSnapshot.base, branch = customFullBranch)
            } else null
            val pendingItems = stagedSnapshot.items
            val uploaded = mutableListOf<Attachment>()
            runCatching {
                uploaded += attachmentsController.uploadAll(
                    items = pendingItems,
                    upload = { bytes, mimeType, name, thumb ->
                        h.client.addAttachment(bytes = bytes, mimeType = mimeType, name = name, thumb = thumb)
                    },
                    rollback = { attId -> h.client.removeAttachment(attId) },
                )
                val content = buildList {
                    if (promptText.isNotEmpty()) add(UserContent.Text(promptText))
                    uploaded.forEach { add(UserContent.Ref(ContentRef.AttachmentRef(it))) }
                    pluginRefsSnapshot.forEach { add(UserContent.Ref(ContentRef.Plugin(it))) }
                }
                val effectiveDraftProvider = form.draftProvider?.takeUnless {
                    it is SessionProviderArg.Official && h.isOfficialDisabled(agentId)
                }
                val providerArg = effectiveDraftProvider
                    ?: h.defaultProviderView(agentId)?.let { SessionProviderArg.Provider(it) }
                withContext(NonCancellable) {
                    h.client.createSession(
                        agentId = agentId,
                        projectPath = effectiveProjectPath,
                        options = startOpts,
                        prompt = content,
                        preparedId = preparedId,
                        worktree = wt,
                        role = roleRef,
                        provider = providerArg,
                    ).also { onSent() }
                }
            }.onSuccess { created ->
                if (preparedId != null && created.id == preparedId) {
                    preparedController.markAdopted(h, created.id)
                }
                h.refreshAll()
                form.submitting = false
                onNavigate(AppRoute.Session(SessionRef(h.id, created.id)))
            }.onFailure { err ->
                uploaded.forEach { att -> launch { runCatching { h.client.removeAttachment(att.id) } } }
                form.errorText = err.message ?: KettuStrings.t("Could not create session")
                form.submitting = false
            }
        }
    }
}

@Composable
private fun NewSessionBodyList(
    app: AppModel,
    form: NewSessionFormState,
    hosts: List<HostModel>,
    onlineHosts: List<HostModel>,
    hostStates: Map<String, HostUiState>,
    selectedHost: HostModel?,
    selectedHostState: HostUiState?,
    usableAgents: List<AgentStatus>,
    allVisibleAgentsCount: Int,
    noAgent: Boolean,
    customFullBranch: String?,
    branchError: String?,
    profileName: String?,
    starDismissed: Boolean,
    attachmentsEmpty: Boolean,
    regionSnapshot: RelayRegionService.Snapshot,
    listBottomPadding: Dp,
    onSwitchHost: (HostModel) -> Unit,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val draft = form.draftFieldValue.text

    LazyColumn(
        modifier = modifier,
        contentPadding = PaddingValues(top = 4.dp, bottom = listBottomPadding),
        verticalArrangement = Arrangement.spacedBy(18.dp),
    ) {
        if (form.composeKind == ComposeKind.Session) {
            item(key = "hero") {
                NewSessionHero(
                    hosts = hosts,
                    hostStates = hostStates,
                    profileName = profileName,
                    nowMs = form.nowMs,
                )
            }
        }

        if (onlineHosts.isEmpty() || selectedHost == null || selectedHostState == null) {
            item(key = "no_host") {
                NewSessionNoHostCard(
                    pairedHosts = hosts,
                    hostStates = hostStates,
                    regionSnapshot = regionSnapshot,
                    relayMain = app.regions.main,
                    nowMs = form.nowMs,
                    onAddComputer = { onNavigate(AppRoute.AddComputer) },
                )
            }
        } else {
            if (form.composeKind == ComposeKind.Session && draft.isBlank()) {
                item(key = "pick_up") {
                    NewSessionPickUpRow(
                        hosts = hosts,
                        hostStates = hostStates,
                        nowMs = form.nowMs,
                        onOpenSession = { hid, sid -> onNavigate(AppRoute.Session(SessionRef(hid, sid))) },
                    )
                }
                if (form.latestArtifacts.isNotEmpty()) {
                    item(key = "latest_artifacts") {
                        NewSessionLatestArtifactsRow(
                            artifacts = form.latestArtifacts,
                            nowMs = form.nowMs,
                            onOpenArtifact = { hid, artId -> onNavigate(AppRoute.Artifact(hid, artId)) },
                            onViewAll = {
                                app.setSection(AppSection.Artifacts)
                                onBack()
                            },
                        )
                    }
                }
            }

            if (hosts.size > 1) {
                item(key = "computer_block") {
                    NewSessionComputerBlock(
                        pairedHosts = hosts,
                        hostStates = hostStates,
                        selectedHostId = selectedHost.id,
                        onSelectHost = onSwitchHost,
                        onOpenAllComputers = { form.activeSheet = NewSessionSheetKind.Computer },
                    )
                }
            }

            item(key = "project_block") {
                NewSessionProjectBlock(
                    hostState = selectedHostState,
                    projectPath = form.effectiveProjectPath,
                    noProject = form.noProject,
                    projectNeedsChoice = form.projectNeedsChoice,
                    workflowMode = form.composeKind == ComposeKind.Workflow,
                    gitStatus = form.gitStatus,
                    inWorktree = form.worktree.enabled,
                    worktreeBase = form.worktree.base,
                    customFullBranch = customFullBranch,
                    branchError = branchError,
                    switchNote = form.projectSwitchNote,
                    onOpenProject = { form.activeSheet = NewSessionSheetKind.Project },
                    onOpenWorktree = { form.activeSheet = NewSessionSheetKind.Worktree },
                )
            }

            if (form.composeKind == ComposeKind.Session) {
                if (noAgent) {
                    item(key = "agent_guide") {
                        NewSessionAgentGuideCard(
                            host = selectedHost,
                            hostState = selectedHostState,
                            onOpenAgentDetail = { aid -> onNavigate(AppRoute.AgentDetail(selectedHost.id, aid)) },
                            onOpenManageAgents = {
                                onNavigate(AppRoute.HostManage(selectedHost.id, HostManagePage.Harnesses))
                            },
                        )
                    }
                } else {
                    item(key = "agent_block") {
                        NewSessionAgentBlock(
                            hostState = selectedHostState,
                            usableAgents = usableAgents,
                            allVisibleAgentsCount = allVisibleAgentsCount,
                            selectedAgentId = form.effectiveAgentId,
                            agentNeedsChoice = form.agentNeedsChoice,
                            activeRole = form.activeRole,
                            hasRoles = form.hostRoles.isNotEmpty(),
                            switchNote = form.agentSwitchNote,
                            onSelectAgent = { form.selectAgent(it) },
                            onSignInAgent = { status ->
                                onNavigate(AppRoute.AgentDetail(selectedHost.id, status.id))
                            },
                            onOpenAllAgents = { form.activeSheet = NewSessionSheetKind.Agent },
                        )
                    }
                }
            } else if (form.effectiveProjectPath == null) {
                item(key = "wf_need_project") {
                    Text(
                        text = KettuStrings.t("Choose a project above to run a workflow."),
                        style = KettuType.facts,
                        color = colors.ink3,
                        modifier = Modifier.padding(horizontal = 20.dp),
                    )
                }
            } else {
                item(key = "workflow_section") {
                    WorkflowTaskConfigSection(
                        host = selectedHost,
                        workflows = form.workflowList,
                        loading = form.loadingWorkflows,
                        selectedWorkflowId = form.selectedWorkflowId,
                        onSelectWorkflow = { form.selectedWorkflowId = it },
                        pace = form.selectedPace,
                        onSelectPace = { form.selectedPace = it },
                        agents = usableAgents,
                        pinsExpanded = form.stepPinsExpanded,
                        onTogglePins = { form.stepPinsExpanded = !form.stepPinsExpanded },
                        stepPins = form.stepPins,
                        onNavigateMarketplace = {
                            onNavigate(
                                AppRoute.Marketplace(
                                    selectedHost.id,
                                    MarketTabKind.Discover,
                                    initialFilter = "workflows",
                                ),
                            )
                        },
                    )
                }
            }

            val shouldShowStar = form.composeKind == ComposeKind.Session &&
                !starDismissed &&
                draft.isBlank() &&
                attachmentsEmpty &&
                form.starState != null &&
                form.starState?.starred == false
            if (shouldShowStar) {
                item(key = "star_card") {
                    GitHubStarPromptCard(
                        starring = form.starring,
                        canStarViaGh = form.starState?.gh == true,
                        onStar = {
                            form.starring = true
                            scope.launch {
                                if (form.starState?.gh == true) {
                                    runCatching { selectedHost.client.star() }
                                        .onSuccess {
                                            form.starState = GitHubStarState(gh = true, starred = true)
                                            app.dismissStar()
                                            app.showToast(KettuStrings.t("Thank you for starring Kettu!"))
                                        }
                                        .onFailure {
                                            runCatching {
                                                selectedHost.client.starOpened()
                                                CustomTabsIntent.Builder().build()
                                                    .launchUrl(context, Uri.parse("https://github.com/Atingaii/Tutti"))
                                            }
                                        }
                                } else {
                                    runCatching { selectedHost.client.starOpened() }
                                    runCatching {
                                        CustomTabsIntent.Builder().build()
                                            .launchUrl(context, Uri.parse("https://github.com/Atingaii/Tutti"))
                                    }
                                    app.dismissStar()
                                }
                                form.starring = false
                            }
                        },
                        onDismiss = {
                            app.dismissStar()
                            scope.launch { runCatching { selectedHost.client.dismissStar() } }
                        },
                        modifier = Modifier.padding(horizontal = 16.dp),
                    )
                }
            }
        }
    }
}

@Composable
private fun NewSessionComposerBar(
    form: NewSessionFormState,
    selectedHost: HostModel?,
    selectedHostState: HostUiState?,
    onlineHosts: List<HostModel>,
    isOnline: Boolean,
    returnToSend: Boolean,
    noAgent: Boolean,
    canSend: Boolean,
    pillsState: NewSessionComposerPillsState,
    attachmentsState: NewSessionAttachmentsState,
    availableSlashCommands: List<SlashCommand>,
    activeSlashTrigger: SlashTrigger?,
    inlineSlashCommands: List<SlashCommand>,
    activeAtTrigger: AtMentionTrigger?,
    inlineMentionFiles: List<String>,
    editorFocusRequester: FocusRequester,
    onRemoveAttachment: (String) -> Unit,
    onDismissAttachmentErrors: () -> Unit,
    onSubmit: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val haptic = LocalHapticFeedback.current
    val draft = form.draftFieldValue.text
    val effectiveAgentId = form.effectiveAgentId

    ComposerBottomBackdrop(
        modifier = modifier,
        fadeHeight = 16.dp,
        surfaceColor = colors.app,
        applyBottomInsets = true,
    ) {
        form.errorText?.takeIf { it.isNotBlank() }?.let { err ->
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 12.dp, vertical = 4.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .background(colors.dangerTint)
                    .border(0.5.dp, colors.dangerBorder, RoundedCornerShape(10.dp))
                    .padding(horizontal = 12.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                KettuIconView(icon = KettuIcon.AlertCircle, size = 15.dp, tint = colors.dangerStrong)
                SelectionContainer(modifier = Modifier.weight(1f)) {
                    Text(text = err, style = KettuType.facts, color = colors.dangerStrong)
                }
            }
        }

        if (form.composeKind == ComposeKind.Workflow && attachmentsState.isNotEmpty) {
            Text(
                text = KettuStrings.t("A task takes text only: remove the attachments to send it."),
                style = KettuType.facts,
                color = colors.ink3,
                modifier = Modifier.padding(horizontal = 14.dp, vertical = 4.dp),
            )
        }

        AnimatedVisibility(
            visible = inlineSlashCommands.isNotEmpty(),
            enter = expandVertically() + fadeIn(),
            exit = shrinkVertically() + fadeOut(),
        ) {
            InlineSlashCommandPopup(
                commands = inlineSlashCommands,
                onPick = { cmd ->
                    form.draftFieldValue = applySlashCommandSelection(
                        current = form.draftFieldValue,
                        chosen = cmd,
                        availableCommands = availableSlashCommands,
                        trigger = activeSlashTrigger,
                    )
                    form.errorText = null
                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                },
            )
        }

        val showMentionPopup = activeAtTrigger != null &&
            inlineSlashCommands.isEmpty() &&
            (
                inlineMentionFiles.isNotEmpty() ||
                    form.pluginMentionGroups.any { it.items.isNotEmpty() || !it.failure.isNullOrBlank() } ||
                    form.loadingProjectFiles ||
                    form.loadingPluginMentions
                )
        AnimatedVisibility(
            visible = showMentionPopup,
            enter = expandVertically() + fadeIn(),
            exit = shrinkVertically() + fadeOut(),
        ) {
            NewSessionMentionPopup(
                files = inlineMentionFiles,
                pluginGroups = form.pluginMentionGroups,
                loading = form.loadingProjectFiles || form.loadingPluginMentions,
                onPickFile = { path ->
                    form.draftFieldValue = applyAtMentionSelection(
                        current = form.draftFieldValue,
                        token = path,
                        trigger = activeAtTrigger,
                    )
                    form.errorText = null
                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                },
                onPickPlugin = { group, item ->
                    val ref = group.toRef(item)
                    form.draftFieldValue = applyAtMentionSelection(
                        current = form.draftFieldValue,
                        token = ref.word,
                        trigger = activeAtTrigger,
                    )
                    form.pendingPluginMentions = (form.pendingPluginMentions + ref).distinctBy {
                        "${it.pluginId}:${it.source}:${it.item}"
                    }
                    form.errorText = null
                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                },
            )
        }

        KettuGlassComposerTray(
            modifier = Modifier
                .padding(top = 4.dp)
                .alpha(if (onlineHosts.isEmpty()) 0.45f else 1f),
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 8.dp, end = 8.dp, top = 12.dp, bottom = 5.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                ComposerAttachmentCardsStrip(
                    attachments = attachmentsState.previewAttachments,
                    uploadingCount = attachmentsState.processing,
                    errors = attachmentsState.errors,
                    onRemoveAttachment = onRemoveAttachment,
                    onDismissErrors = onDismissAttachmentErrors,
                    modifier = Modifier.padding(horizontal = 4.dp),
                )

                if (form.pendingPluginMentions.isNotEmpty()) {
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = 4.dp),
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        items(
                            items = form.pendingPluginMentions,
                            key = { "${it.pluginId}:${it.source}:${it.item}" },
                        ) { ref ->
                            Row(
                                modifier = Modifier
                                    .clip(CircleShape)
                                    .background(colors.controlTint)
                                    .border(0.5.dp, colors.control.copy(alpha = 0.3f), CircleShape)
                                    .padding(horizontal = 9.dp, vertical = 4.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(5.dp),
                            ) {
                                KettuIconView(icon = KettuIcon.At, size = 11.dp, tint = colors.control)
                                Text(
                                    text = ref.name.ifBlank { ref.word },
                                    style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                                    color = colors.control,
                                    maxLines = 1,
                                )
                                Box(
                                    modifier = Modifier
                                        .size(16.dp)
                                        .clip(CircleShape)
                                        .clickable {
                                            form.pendingPluginMentions = form.pendingPluginMentions.filterNot {
                                                it.pluginId == ref.pluginId &&
                                                    it.source == ref.source &&
                                                    it.item == ref.item
                                            }
                                        },
                                    contentAlignment = Alignment.Center,
                                ) {
                                    KettuIconView(icon = KettuIcon.Close, size = 10.dp, tint = colors.control)
                                }
                            }
                        }
                    }
                }

                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 6.dp)
                        .heightIn(min = 38.dp, max = 140.dp),
                ) {
                    if (draft.isEmpty()) {
                        Text(
                            text = if (form.composeKind == ComposeKind.Workflow) {
                                KettuStrings.t("Describe the requirement for this workflow…")
                            } else {
                                KettuStrings.t("Describe a task…")
                            },
                            style = KettuType.body,
                            color = colors.faint,
                        )
                    }
                    BasicTextField(
                        value = form.draftFieldValue,
                        onValueChange = {
                            form.draftFieldValue = it
                            form.errorText = null
                        },
                        enabled = onlineHosts.isNotEmpty(),
                        textStyle = KettuType.body.copy(color = colors.ink),
                        cursorBrush = SolidColor(colors.control),
                        maxLines = 6,
                        keyboardOptions = KeyboardOptions(
                            imeAction = if (returnToSend) ImeAction.Send else ImeAction.Default,
                        ),
                        keyboardActions = KeyboardActions(
                            onSend = {
                                if (returnToSend && canSend) {
                                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                    onSubmit()
                                }
                            },
                        ),
                        modifier = Modifier
                            .fillMaxWidth()
                            .focusRequester(editorFocusRequester)
                            .onPreviewKeyEvent { keyEvent ->
                                if (keyEvent.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                                if (keyEvent.key != Key.Enter && keyEvent.key != Key.NumPadEnter) {
                                    return@onPreviewKeyEvent false
                                }
                                val action = ReturnKeyPolicy.resolveHardwareReturn(
                                    returnToSend = returnToSend,
                                    hasSubmitHandler = canSend,
                                    isComposing = form.draftFieldValue.composition != null,
                                    modifiers = ReturnKeyModifiers(
                                        shift = keyEvent.isShiftPressed,
                                        alt = keyEvent.isAltPressed,
                                        meta = keyEvent.isMetaPressed,
                                        ctrl = keyEvent.isCtrlPressed,
                                    ),
                                )
                                if (action == ReturnKeyAction.SUBMIT) {
                                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                    onSubmit()
                                    true
                                } else {
                                    false
                                }
                            },
                    )
                }

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    if (form.composeKind == ComposeKind.Session) {
                        ComposerPlusButton(
                            contentDescription = KettuStrings.t("Add attachments"),
                            enabled = !form.submitting && isOnline,
                            onClick = {
                                haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                form.activeSheet = NewSessionSheetKind.Attach
                            },
                        )
                    } else {
                        Spacer(Modifier.width(4.dp))
                    }

                    val agentOfficialDisabled = effectiveAgentId != null &&
                        selectedHostState?.isOfficialDisabled(effectiveAgentId) == true
                    val agentBoundProviders = if (effectiveAgentId != null) {
                        selectedHostState?.boundProviders(effectiveAgentId).orEmpty()
                    } else {
                        emptyList()
                    }
                    val showModelPill = effectiveAgentId != null && (
                        pillsState.model != null ||
                            (form.composeKind == ComposeKind.Session && (agentBoundProviders.isNotEmpty() || agentOfficialDisabled))
                        )
                    ComposerModeAndModel(
                        modifier = Modifier.weight(1f),
                        mode = { showLabel ->
                            pillsState.mode?.let { modePill ->
                                ComposerModeIconButton(
                                    modeValue = modePill.value,
                                    modeName = modePill.rawLabel,
                                    open = form.activeSheet == NewSessionSheetKind.Mode,
                                    enabled = !form.submitting && isOnline,
                                    showShortLabel = showLabel,
                                    onClick = { form.activeSheet = NewSessionSheetKind.Mode },
                                )
                            }
                        },
                        model = { compact ->
                            when {
                                form.composeKind == ComposeKind.Session && form.agentNeedsChoice -> {
                                    Text(
                                        text = KettuStrings.t("Choose agent"),
                                        style = KettuType.buttonSmall.copy(fontSize = 14.sp, fontWeight = FontWeight.Medium),
                                        color = colors.control,
                                        modifier = Modifier
                                            .clip(RoundedCornerShape(8.dp))
                                            .clickable { form.activeSheet = NewSessionSheetKind.Agent }
                                            .padding(horizontal = 8.dp, vertical = 6.dp),
                                    )
                                }
                                form.composeKind == ComposeKind.Session && noAgent -> {
                                    Text(
                                        text = KettuStrings.t("No agent"),
                                        style = KettuType.buttonSmall,
                                        color = colors.faint,
                                        modifier = Modifier.padding(horizontal = 8.dp),
                                    )
                                }
                                showModelPill -> {
                                    val activeNewProv = selectedHostState?.let {
                                        newSessionProvider(form.draftProvider, it, effectiveAgentId!!)
                                    }
                                    val display = resolveNewSessionModelDisplay(
                                        hostState = selectedHostState,
                                        agentId = effectiveAgentId!!,
                                        options = pillsState.modelSheetOptions,
                                        provider = activeNewProv,
                                        pillsState = pillsState,
                                    )
                                    ModelComposerPill(
                                        agentId = display.agentId,
                                        modelName = display.modelName,
                                        origin = display.origin,
                                        activeSpeed = display.activeSpeed,
                                        effortLabel = display.effortLabel,
                                        ultracodeOn = display.ultracodeOn,
                                        compactSpeed = compact,
                                        online = isOnline,
                                        open = form.activeSheet == NewSessionSheetKind.Model,
                                        onClick = { form.activeSheet = NewSessionSheetKind.Model },
                                    )
                                }
                            }
                        },
                    )

                    val sendLabel = if (form.composeKind == ComposeKind.Workflow) {
                        KettuStrings.t("Start task")
                    } else {
                        KettuStrings.t("Start session")
                    }
                    val sendInteraction = remember { MutableInteractionSource() }
                    Box(
                        modifier = Modifier
                            .size(width = 40.dp, height = 40.dp)
                            .semantics {
                                contentDescription = sendLabel
                                role = Role.Button
                            }
                            .clip(CircleShape)
                            .clickable(
                                interactionSource = sendInteraction,
                                indication = null,
                                enabled = canSend,
                            ) {
                                haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                onSubmit()
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        if (form.submitting) {
                            Box(
                                modifier = Modifier
                                    .size(34.dp)
                                    .clip(CircleShape)
                                    .background(colors.inkFill),
                                contentAlignment = Alignment.Center,
                            ) {
                                DotMatrix(size = 14.dp, color = colors.onFill, animated = true)
                            }
                        } else {
                            ComposerSendFace(
                                face = if (canSend) SendFace.Send else SendFace.Idle,
                                modifier = Modifier.kettuPressScale(
                                    pressedScale = 0.90f,
                                    enabled = canSend,
                                    interactionSource = sendInteraction,
                                ),
                            )
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun NewSessionModalSheets(
    app: AppModel,
    scope: CoroutineScope,
    form: NewSessionFormState,
    hosts: List<HostModel>,
    hostStates: Map<String, HostUiState>,
    selectedHost: HostModel?,
    selectedHostState: HostUiState?,
    isOnline: Boolean,
    usableAgents: List<AgentStatus>,
    canMention: Boolean,
    availableSlashCommands: List<SlashCommand>,
    pillsState: NewSessionComposerPillsState,
    preparedState: NewSessionPreparedState,
    preparedController: NewSessionPreparedSessionController,
    regionSnapshot: RelayRegionService.Snapshot,
    hasCamera: Boolean,
    editorFocusRequester: FocusRequester,
    onPickImages: () -> Unit,
    onTakePhoto: () -> Unit,
    onPickFiles: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val colors = Palette.colors
    val haptic = LocalHapticFeedback.current
    val dismissSheet = { form.activeSheet = NewSessionSheetKind.None }

    when (form.activeSheet) {
        NewSessionSheetKind.None -> Unit
        NewSessionSheetKind.Computer -> {
            NewSessionComputerSheet(
                pairedHosts = hosts,
                hostStates = hostStates,
                selectedHostId = selectedHost?.id,
                regionSnapshot = regionSnapshot,
                relayMain = app.regions.main,
                nowMs = form.nowMs,
                onSelect = { next ->
                    val nextState = hostStates[next.id] ?: next.state.value
                    form.switchHost(next, selectedHost?.id, selectedHostState, nextState)
                },
                onDismiss = dismissSheet,
            )
        }
        NewSessionSheetKind.Project -> {
            if (selectedHost != null && selectedHostState != null) {
                NewSessionProjectSheet(
                    hostState = selectedHostState,
                    selectedPath = form.effectiveProjectPath,
                    noProject = form.noProject,
                    projectNeedsChoice = form.projectNeedsChoice,
                    allowNoProject = form.composeKind == ComposeKind.Session,
                    canBrowseHost = isOnline,
                    onSelect = { form.selectProject(it) },
                    onOpenFolder = { form.activeSheet = NewSessionSheetKind.FolderBrowser },
                    onImportSessions = {
                        val targetProj = form.effectiveProjectPath?.let { p ->
                            selectedHostState.projects.firstOrNull { it.path == p }
                        } ?: selectedHostState.projects.firstOrNull { !it.missing && it.archivedAt == null }
                        form.activeSheet = NewSessionSheetKind.None
                        form.importingProject = targetProj
                    },
                    onDismiss = dismissSheet,
                )
            }
        }
        NewSessionSheetKind.FolderBrowser -> {
            if (selectedHost != null && selectedHostState != null) {
                val h = selectedHost
                ProjectFolderBrowserSheet(
                    host = h,
                    actionLabel = KettuStrings.t("Open"),
                    verbLabel = KettuStrings.t("Opens"),
                    note = KettuStrings.tf(
                        "The project stays on %@ and is not copied to this device; the agent reads and writes it there.",
                        selectedHostState.name,
                    ),
                    onDismiss = dismissSheet,
                    onChoose = { pickedPath ->
                        val added = h.client.addProject(pickedPath)
                        form.selectProject(added.path)
                        scope.launch { h.refreshAll() }
                    },
                )
            }
        }
        NewSessionSheetKind.Worktree -> {
            val path = form.effectiveProjectPath
            if (selectedHost != null && path != null) {
                ModalBottomSheet(
                    onDismissRequest = dismissSheet,
                    sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
                    containerColor = colors.card,
                ) {
                    NewSessionWorktreeSheetContent(
                        choice = form.worktree,
                        settings = form.worktreeSettings,
                        branchList = form.branchList,
                        gitStatus = form.gitStatus,
                        loading = form.loadingBranches,
                        onChange = { form.worktree = it },
                        onOpenWorktreeSettings = {
                            dismissSheet()
                            onNavigate(AppRoute.ProjectWorktreeSettings(selectedHost.id, path))
                        },
                        onDone = dismissSheet,
                    )
                }
            }
        }
        NewSessionSheetKind.Agent -> {
            if (selectedHost != null && selectedHostState != null) {
                NewSessionAgentSheet(
                    host = selectedHost,
                    hostState = selectedHostState,
                    selectedAgentId = form.effectiveAgentId,
                    agentNeedsChoice = form.agentNeedsChoice,
                    roles = form.hostRoles,
                    activeRoleRef = form.activeRole?.ref,
                    onSelectAgent = { form.selectAgent(it) },
                    onSelectRole = { form.selectRole(it, usableAgents) },
                    onSignIn = { status -> onNavigate(AppRoute.AgentDetail(selectedHost.id, status.id)) },
                    onOpenAgentDetail = { status -> onNavigate(AppRoute.AgentDetail(selectedHost.id, status.id)) },
                    onManageAgents = { onNavigate(AppRoute.HostManage(selectedHost.id, HostManagePage.Harnesses)) },
                    onDismiss = dismissSheet,
                )
            }
        }
        NewSessionSheetKind.Attach -> {
            NewSessionAttachmentSheet(
                hasCamera = hasCamera,
                canMention = canMention,
                hasCommands = availableSlashCommands.isNotEmpty(),
                onPickImages = {
                    dismissSheet()
                    onPickImages()
                },
                onTakePhoto = {
                    dismissSheet()
                    onTakePhoto()
                },
                onPickFiles = {
                    dismissSheet()
                    onPickFiles()
                },
                onInsertMention = {
                    dismissSheet()
                    val cur = form.draftFieldValue
                    val caret = cur.selection.end.coerceIn(0, cur.text.length)
                    val before = cur.text.substring(0, caret)
                    val after = cur.text.substring(caret)
                    val sep = if (before.isEmpty() || before.last().isWhitespace()) "" else " "
                    form.draftFieldValue = programmaticDraftValue("$before$sep@$after", cursor = before.length + sep.length + 1)
                    runCatching { editorFocusRequester.requestFocus() }
                },
                onOpenCommands = {
                    selectedHost?.takeIf { isOnline }?.let { h ->
                        scope.launch { h.refreshKettuCommands() }
                    }
                    form.activeSheet = NewSessionSheetKind.Commands
                },
                onSwitchToWorkflow = {
                    dismissSheet()
                    form.composeKind = ComposeKind.Workflow
                },
                onDismiss = dismissSheet,
            )
        }
        NewSessionSheetKind.Commands -> {
            SlashCommandsSheet(
                commands = availableSlashCommands,
                onPick = { cmd ->
                    form.draftFieldValue = applySlashCommandSelection(
                        current = form.draftFieldValue,
                        chosen = cmd,
                        availableCommands = availableSlashCommands,
                    )
                    form.errorText = null
                    dismissSheet()
                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                    runCatching { editorFocusRequester.requestFocus() }
                },
                onDismiss = dismissSheet,
            )
        }
        NewSessionSheetKind.Mode -> {
            val modeOption = pillsState.mode?.option
            if (modeOption != null) {
                PermissionModeSheet(
                    option = modeOption,
                    running = false,
                    onSelect = { chosen ->
                        val choice = modeOption.choices.orEmpty().firstOrNull { it.value == chosen }
                        val apply = {
                            preparedController.pickOption(
                                host = selectedHost,
                                agentId = form.effectiveAgentId,
                                optionId = modeOption.id,
                                value = ConfigValue.Text(chosen),
                            )
                        }
                        if (choice == null) {
                            apply()
                        } else {
                            scope.pickMode(
                                lock = app.lock,
                                choice = choice,
                                current = (modeOption.value as? ConfigValue.Text)?.value,
                                pick = apply,
                            )
                        }
                    },
                    onDismiss = dismissSheet,
                )
            }
        }
        NewSessionSheetKind.Model -> {
            val aid = form.effectiveAgentId
            val sheetOfficialDisabled = aid != null && selectedHostState?.isOfficialDisabled(aid) == true
            val sheetHasBoundProviders = aid != null && selectedHostState?.boundProviders(aid).orEmpty().isNotEmpty()
            if (selectedHost != null && aid != null &&
                (pillsState.modelSheetOptions.isNotEmpty() || sheetHasBoundProviders || sheetOfficialDisabled)
            ) {
                val activeNewProv = selectedHostState?.let { newSessionProvider(form.draftProvider, it, aid) }
                ModelPickerSheet(
                    agentId = aid,
                    host = selectedHost,
                    options = pillsState.modelSheetOptions,
                    running = false,
                    isOnline = isOnline,
                    loading = preparedState.isRefreshingOptions,
                    activeProvider = activeNewProv,
                    baseProvider = activeNewProv,
                    hasTurns = false,
                    onPickProvider = { selection ->
                        val officialDisabled = selectedHost.isOfficialDisabled(aid)
                        if (selection.provider != null || !officialDisabled) {
                            form.markAgentUserSelected()
                            val nextArg = if (selection.provider != null) {
                                SessionProviderArg.Provider(
                                    SessionProviderView(
                                        providerId = selection.provider.id,
                                        model = selection.modelId,
                                        protocol = selection.protocol,
                                    ),
                                )
                            } else {
                                SessionProviderArg.Official
                            }
                            form.draftProvider = nextArg
                            // Ahead of the model: the prepared session lists its account's models only once on it.
                            preparedController.setProvider(selectedHost, nextArg)
                            val agentCfg = selectedHost.agentProviderConfig(aid)
                            if (selection.provider != null) {
                                if (agentCfg.bindings.any { it.providerId == selection.provider.id }) {
                                    selectedHost.rememberAgentModelSelection(
                                        aid,
                                        AgentDefaultProviderChoice.provider(selection.provider.id, selection.modelId),
                                    )
                                }
                            } else {
                                val modelOpt = pillsState.modelSheetOptions
                                    .firstOrNull { it.category == ConfigOption.Category.MODEL && !it.isBoolean }
                                if (modelOpt != null) {
                                    preparedController.pickOption(
                                        selectedHost,
                                        aid,
                                        modelOpt.id,
                                        ConfigValue.Text(selection.modelId),
                                    )
                                }
                                if (!officialDisabled && (agentCfg.defaultSelection?.isProvider == true || agentCfg.bindings.isNotEmpty())) {
                                    selectedHost.rememberAgentModelSelection(
                                        aid,
                                        AgentDefaultProviderChoice.official(selection.modelId),
                                    )
                                }
                            }
                        }
                    },
                    onSetOption = { optId, value ->
                        form.markAgentUserSelected()
                        val opt = pillsState.modelSheetOptions.firstOrNull { it.id == optId }
                        val choice = opt?.choices?.firstOrNull { it.value == (value as? ConfigValue.Text)?.value }
                        if (opt?.category == ConfigOption.Category.MODE && choice != null) {
                            scope.pickMode(app.lock, choice, (opt.value as? ConfigValue.Text)?.value) {
                                preparedController.pickOption(selectedHost, aid, optId, value)
                            }
                        } else {
                            preparedController.pickOption(selectedHost, aid, optId, value)
                        }
                    },
                    onSwitchAgent = { nextAgentId ->
                        usableAgents.firstOrNull { it.id == nextAgentId }?.let { form.selectAgent(it) }
                        dismissSheet()
                    },
                    onDismiss = dismissSheet,
                )
            }
        }
    }

    form.importingProject?.let { proj ->
        val h = selectedHost
        if (h != null) {
            ImportSessionsSheet(
                host = h,
                project = proj,
                onDismiss = { form.importingProject = null },
                onImported = { count ->
                    app.showToast(KettuStrings.tf("Imported %d sessions", count))
                },
            )
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun NewSessionAttachmentSheet(
    hasCamera: Boolean,
    canMention: Boolean,
    hasCommands: Boolean,
    onPickImages: () -> Unit,
    onTakePhoto: () -> Unit,
    onPickFiles: () -> Unit,
    onInsertMention: () -> Unit,
    onOpenCommands: () -> Unit,
    onSwitchToWorkflow: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.raised,
        shape = RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 14.dp)
                .padding(bottom = 26.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Text(
                text = KettuStrings.t("Add to message"),
                style = KettuType.section,
                color = colors.ink3,
                modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp),
            )
            PlusSheetActionRow(
                icon = KettuIcon.Image,
                title = KettuStrings.t("Photo library"),
                subtitle = KettuStrings.t("Attach photos from this device"),
                onClick = onPickImages,
            )
            if (hasCamera) {
                PlusSheetActionRow(
                    icon = KettuIcon.Camera,
                    title = KettuStrings.t("Take photo"),
                    subtitle = KettuStrings.t("Capture a new photo with the camera"),
                    onClick = onTakePhoto,
                )
            }
            PlusSheetActionRow(
                icon = KettuIcon.Attach,
                title = KettuStrings.t("Choose files"),
                subtitle = KettuStrings.t("Upload files to the host"),
                onClick = onPickFiles,
            )
            if (canMention || hasCommands) {
                HorizontalDivider(
                    thickness = 0.5.dp,
                    color = colors.lineSubtle,
                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp),
                )
            }
            if (canMention) {
                PlusSheetActionRow(
                    icon = KettuIcon.At,
                    title = KettuStrings.t("Mention"),
                    subtitle = KettuStrings.t("Reference project files or plugin items"),
                    onClick = onInsertMention,
                )
            }
            if (hasCommands) {
                PlusSheetActionRow(
                    icon = KettuIcon.Slash,
                    title = KettuStrings.t("Slash commands"),
                    subtitle = KettuStrings.t("Browse available session commands"),
                    onClick = onOpenCommands,
                )
            }
            HorizontalDivider(
                thickness = 0.5.dp,
                color = colors.lineSubtle,
                modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp),
            )
            PlusSheetActionRow(
                icon = KettuIcon.Workflow,
                title = KettuStrings.t("Workflow"),
                subtitle = KettuStrings.t("Run a multi-step task on a new worktree"),
                onClick = onSwitchToWorkflow,
            )
        }
    }
}

@Composable
private fun WorkflowTaskConfigSection(
    host: HostModel?,
    workflows: List<WorkflowEntry>,
    loading: Boolean,
    selectedWorkflowId: String?,
    onSelectWorkflow: (String) -> Unit,
    pace: Pace,
    onSelectPace: (Pace) -> Unit,
    agents: List<AgentStatus>,
    pinsExpanded: Boolean,
    onTogglePins: () -> Unit,
    stepPins: MutableMap<String, StepPick>,
    onNavigateMarketplace: () -> Unit,
) {
    val colors = Palette.colors
    val selectedEntry = workflows.firstOrNull { it.id == selectedWorkflowId }
    val agentSteps = selectedEntry?.workflow?.steps?.filter { it.by == StepBy.AGENT }.orEmpty()

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(
            text = KettuStrings.t("Workflow"),
            style = KettuType.section.copy(fontSize = 13.sp, fontWeight = FontWeight.SemiBold),
            color = colors.ink3,
            modifier = Modifier.padding(horizontal = 2.dp),
        )

        if (loading) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                modifier = Modifier.padding(vertical = 8.dp),
            ) {
                DotMatrix(size = 13.dp, color = colors.fox, animated = true)
                Text(text = KettuStrings.t("Loading workflows…"), style = KettuType.facts, color = colors.ink3)
            }
        } else if (workflows.isEmpty()) {
            KettuCard(modifier = Modifier.fillMaxWidth()) {
                Text(
                    text = KettuStrings.t("No workflows installed yet"),
                    style = KettuType.rowTitle,
                    color = colors.ink,
                )
                Spacer(Modifier.height(4.dp))
                Text(
                    text = KettuStrings.t("Install a workflow from Marketplace to run multi-step tasks."),
                    style = KettuType.facts,
                    color = colors.ink3,
                )
                if (host != null) {
                    Spacer(Modifier.height(12.dp))
                    KettuButton(
                        text = KettuStrings.t("Browse Marketplace"),
                        icon = KettuIcon.Marketplace,
                        onClick = onNavigateMarketplace,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
        } else {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                workflows.forEach { entry ->
                    val active = entry.id == selectedWorkflowId
                    val (wfName, wfDesc) = entry.workflow?.text() ?: (entry.name to "")
                    KettuCard(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable { onSelectWorkflow(entry.id) },
                        backgroundColor = if (active) colors.controlTint else colors.card,
                        borderColor = if (active) colors.control else colors.line,
                        padding = PaddingValues(12.dp),
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            KettuIconView(
                                icon = KettuIcon.Workflow,
                                size = 18.dp,
                                tint = if (active) colors.control else colors.ink2,
                            )
                            Column(modifier = Modifier.weight(1f)) {
                                Text(text = wfName, style = KettuType.rowTitle, color = colors.ink)
                                if (wfDesc.isNotBlank()) {
                                    Text(
                                        text = wfDesc,
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                        maxLines = 2,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                            KettuTag(
                                text = KettuStrings.tf("%lld steps", entry.workflow?.steps?.size ?: 0),
                                color = colors.ink2,
                                background = colors.subtle,
                            )
                        }
                    }
                }
            }

            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(
                    text = KettuStrings.t("Pace"),
                    style = KettuType.section.copy(fontSize = 13.sp, fontWeight = FontWeight.SemiBold),
                    color = colors.ink3,
                    modifier = Modifier.padding(horizontal = 2.dp),
                )
                KettuSegmentedControl(
                    options = listOf(
                        Pace.QUICK to KettuStrings.t("Quick"),
                        Pace.BALANCED to KettuStrings.t("Balanced"),
                        Pace.THOROUGH to KettuStrings.t("Thorough"),
                    ),
                    selected = pace,
                    onSelect = onSelectPace,
                    modifier = Modifier.fillMaxWidth(),
                )
            }

            if (agentSteps.isNotEmpty() && agents.isNotEmpty()) {
                KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable(onClick = onTogglePins)
                            .padding(horizontal = 14.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Text(
                            text = KettuStrings.t("Who does each step"),
                            style = KettuType.rowTitle,
                            color = colors.ink,
                            modifier = Modifier.weight(1f),
                        )
                        val pinnedCount = stepPins.size
                        Text(
                            text = if (pinnedCount == 0) KettuStrings.t("Auto") else KettuStrings.tf("%lld pinned", pinnedCount),
                            style = KettuType.facts,
                            color = if (pinnedCount == 0) colors.violet else colors.control,
                        )
                        KettuIconView(
                            icon = if (pinsExpanded) KettuIcon.ChevronUp else KettuIcon.ChevronDown,
                            size = 15.dp,
                            tint = colors.faint,
                        )
                    }
                    AnimatedVisibility(visible = pinsExpanded) {
                        Column(
                            modifier = Modifier.padding(start = 14.dp, end = 14.dp, bottom = 12.dp),
                            verticalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                            agentSteps.forEach { step ->
                                val picked = stepPins[step.id]
                                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                    Text(text = step.name, style = KettuType.buttonSmall, color = colors.ink)
                                    LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                        item(key = "auto:${step.id}") {
                                            val isAuto = picked == null
                                            Row(
                                                modifier = Modifier
                                                    .clip(CircleShape)
                                                    .background(if (isAuto) colors.violetTint else colors.subtle)
                                                    .border(0.5.dp, if (isAuto) colors.violet else colors.line, CircleShape)
                                                    .clickable { stepPins.remove(step.id) }
                                                    .padding(horizontal = 10.dp, vertical = 5.dp),
                                                verticalAlignment = Alignment.CenterVertically,
                                                horizontalArrangement = Arrangement.spacedBy(4.dp),
                                            ) {
                                                KettuIconView(icon = KettuIcon.Sparkles, size = 12.dp, tint = colors.violet)
                                                Text(
                                                    text = KettuStrings.t("Auto"),
                                                    style = KettuType.pill,
                                                    color = if (isAuto) colors.violet else colors.ink2,
                                                )
                                            }
                                        }
                                        items(
                                            LazyListKeyUtils.deduplicateByKey(agents) { it.id },
                                            key = { "agent:${step.id}:${it.id}" },
                                        ) { agent ->
                                            val isChosen = picked?.agentId == agent.id
                                            Row(
                                                modifier = Modifier
                                                    .clip(CircleShape)
                                                    .background(if (isChosen) colors.controlTint else colors.subtle)
                                                    .border(0.5.dp, if (isChosen) colors.control else colors.line, CircleShape)
                                                    .clickable { stepPins[step.id] = StepPick(agentId = agent.id) }
                                                    .padding(horizontal = 10.dp, vertical = 5.dp),
                                                verticalAlignment = Alignment.CenterVertically,
                                                horizontalArrangement = Arrangement.spacedBy(5.dp),
                                            ) {
                                                AgentMark(
                                                    agentId = agent.id,
                                                    size = 14.dp,
                                                    color = agent.color,
                                                    dotRingColor = if (isChosen) {
                                                        colors.controlTint.compositeOver(colors.card)
                                                    } else {
                                                        colors.subtle
                                                    },
                                                )
                                                Text(
                                                    text = agent.name,
                                                    style = KettuType.pill,
                                                    color = if (isChosen) colors.control else colors.ink,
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
    }
}

@Composable
private fun GitHubStarPromptCard(
    starring: Boolean,
    canStarViaGh: Boolean,
    onStar: () -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    KettuCard(modifier = modifier.fillMaxWidth()) {
        Row(
            verticalAlignment = Alignment.Top,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(34.dp)
                    .clip(RoundedCornerShape(9.dp))
                    .background(colors.warningTint),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(icon = KettuIcon.StarFill, size = 18.dp, tint = colors.limitWarn)
            }
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(text = KettuStrings.t("Enjoying Kettu?"), style = KettuType.rowTitle, color = colors.ink)
                Text(
                    text = KettuStrings.t("A star on GitHub helps others discover the project."),
                    style = KettuType.facts,
                    color = colors.ink3,
                )
            }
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
        Spacer(Modifier.height(10.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            KettuButton(
                text = if (starring) KettuStrings.t("Starring…") else if (canStarViaGh) KettuStrings.t("Star on GitHub") else KettuStrings.t("Open GitHub"),
                icon = KettuIcon.Github,
                compact = true,
                enabled = !starring,
                onClick = onStar,
            )
            KettuButton(
                text = KettuStrings.t("Not now"),
                style = KettuButtonStyle.Ghost,
                compact = true,
                onClick = onDismiss,
            )
        }
    }
}
