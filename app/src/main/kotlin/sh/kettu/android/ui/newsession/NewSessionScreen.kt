package cn.sparkon.tutti.ui.newsession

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
import androidx.compose.foundation.layout.BoxWithConstraints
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
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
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
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostManagePage
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.MarketTabKind
import cn.sparkon.tutti.app.NewSessionTarget
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.app.TaskRef
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.KettuBrandIcon
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.ConnectionStatusDot
import cn.sparkon.tutti.ui.common.HostFolderBrowserSheet
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuGlassIconButton
import cn.sparkon.tutti.ui.common.KettuSectionHeader
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.LocalKettuHazeState
import cn.sparkon.tutti.ui.common.ProjectIconMark
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.kettuHazeSource
import cn.sparkon.tutti.ui.common.kettuPressScale
import cn.sparkon.tutti.ui.common.rememberKettuHazeState
import cn.sparkon.tutti.ui.composer.AttachmentPickMode
import cn.sparkon.tutti.ui.composer.ComposerAttachmentCardsStrip
import cn.sparkon.tutti.ui.composer.ComposerBottomBackdrop
import cn.sparkon.tutti.ui.composer.ComposerModeIconButton
import cn.sparkon.tutti.ui.composer.ComposerPlusButton
import cn.sparkon.tutti.ui.composer.ComposerSendFace
import cn.sparkon.tutti.ui.composer.HorizontalFitOrCompact
import cn.sparkon.tutti.ui.composer.InlineSlashCommandPopup
import cn.sparkon.tutti.ui.composer.KettuGlassComposerTray
import cn.sparkon.tutti.ui.composer.MAX_ATTACHMENTS_PER_MESSAGE
import cn.sparkon.tutti.ui.composer.MAX_PROMPT_BYTES
import cn.sparkon.tutti.ui.composer.ModelComposerPill
import cn.sparkon.tutti.ui.composer.PermissionModeSheet
import cn.sparkon.tutti.ui.composer.PlusSheetActionRow
import cn.sparkon.tutti.ui.composer.SendFace
import cn.sparkon.tutti.ui.composer.SlashCommandsSheet
import cn.sparkon.tutti.ui.composer.applySlashCommandSelection
import cn.sparkon.tutti.ui.composer.estimatePromptBytes
import cn.sparkon.tutti.ui.composer.filterSlashCommands
import cn.sparkon.tutti.ui.composer.findActiveSlashTrigger
import cn.sparkon.tutti.ui.composer.pickMode
import cn.sparkon.tutti.ui.composer.programmaticDraftValue
import cn.sparkon.tutti.ui.composer.readUriAttachment
import cn.sparkon.tutti.ui.composer.rememberCameraAttachmentPicker
import cn.sparkon.tutti.ui.composer.rememberMultiAttachmentPickers
import cn.sparkon.tutti.ui.home.displayTitle
import cn.sparkon.tutti.ui.home.formatShortAgo
import cn.sparkon.tutti.ui.home.greetingForNow
import cn.sparkon.tutti.ui.home.projectDisplayName
import sh.kettu.kit.client.addAttachment
import sh.kettu.kit.client.addProject
import sh.kettu.kit.client.dismissStar
import sh.kettu.kit.client.gitBranches
import sh.kettu.kit.client.gitStatus
import sh.kettu.kit.client.removeAttachment
import sh.kettu.kit.client.star
import sh.kettu.kit.client.starOpened
import sh.kettu.kit.client.starState
import sh.kettu.kit.client.startTask
import sh.kettu.kit.client.workflows
import sh.kettu.kit.client.worktreeSettings
import sh.kettu.kit.model.AgentStatus
import sh.kettu.kit.model.Attachment
import sh.kettu.kit.model.BranchList
import sh.kettu.kit.model.BranchName
import sh.kettu.kit.model.ConfigOption
import sh.kettu.kit.model.ConfigValue
import sh.kettu.kit.model.ContentRef
import sh.kettu.kit.model.GitHubStarState
import sh.kettu.kit.model.GitStatus
import sh.kettu.kit.model.ModelRating
import sh.kettu.kit.model.NewWorktree
import sh.kettu.kit.model.Pace
import sh.kettu.kit.model.Project
import sh.kettu.kit.model.ProjectWorktreeSettings
import sh.kettu.kit.model.ReturnKeyAction
import sh.kettu.kit.model.ReturnKeyModifiers
import sh.kettu.kit.model.ReturnKeyPolicy
import sh.kettu.kit.model.StepBy
import sh.kettu.kit.model.StepPick
import sh.kettu.kit.model.TaskStart
import sh.kettu.kit.model.UserContent
import sh.kettu.kit.model.WorkflowEntry
import sh.kettu.kit.model.dialStops
import sh.kettu.kit.model.menuAgents
import sh.kettu.kit.model.startValues

/** 新建页底部两种创建模式：普通会话 vs Workflow 需求任务。 */
private enum class ComposeKind { Session, Workflow }

/** Worktree 局部草稿配置。 */
private data class WorktreeChoice(
    val enabled: Boolean = false,
    val base: String? = null,
    val customSlug: String = "",
)

/**
 * 新建会话与启动 Workflow 任务屏幕（1:1 复刻 iOS NewSessionView.swift / WorktreeSheet.swift / StarViews.swift）。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun NewSessionScreen(
    app: AppModel,
    target: NewSessionTarget,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val langVersion = LocalLanguageVersion.current
    val _langGuard = langVersion
    val context = LocalContext.current
    val appContext = context.applicationContext
    val haptic = LocalHapticFeedback.current
    val scope = rememberCoroutineScope()
    val ui by app.state.collectAsState()
    val accountStatus by app.account.status.collectAsState()
    val colors = Palette.colors

    val hostStates = ui.hosts.associate { it.id to it.state.collectAsState().value }

    // 选中的主机（优先 target.hostId -> ui.hostFilter -> 首台在线主机 -> 首台主机）
    var selectedHostId by remember(target.hostId, ui.hostFilter, ui.hosts.map { it.id }) {
        val preferred = target.hostId ?: ui.hostFilter
        val resolved = ui.hosts.firstOrNull { it.id == preferred }
            ?: ui.hosts.firstOrNull { hostStates[it.id]?.linkVisual == HostLinkVisual.Online }
            ?: ui.hosts.firstOrNull()
        mutableStateOf(resolved?.id)
    }
    val selectedHost = remember(selectedHostId, ui.hosts) {
        ui.hosts.firstOrNull { it.id == selectedHostId } ?: ui.hosts.firstOrNull()
    }
    val selectedHostState = selectedHost?.let { hostStates[it.id] }
    val isOnline = selectedHostState?.linkVisual == HostLinkVisual.Online

    // 选中的项目（null 表示 Scratch 无项目）
    var selectedProjectPath by remember(target.projectPath, target.noProject, selectedHostId) {
        val projects = selectedHostState?.projects?.filterNot { it.missing }.orEmpty()
        val initial = when {
            target.noProject -> null
            target.projectPath != null -> target.projectPath
            projects.isNotEmpty() -> projects.maxByOrNull { it.lastOpenedAt }?.path
            else -> null
        }
        mutableStateOf(initial)
    }
    // 桌面端删除当前选中的项目后，自动切换到剩余最近项目或回落为无项目
    LaunchedEffect(selectedHostState?.loaded, selectedHostState?.projects) {
        val current = selectedProjectPath ?: return@LaunchedEffect
        val hostState = selectedHostState ?: return@LaunchedEffect
        if (!hostState.loaded) return@LaunchedEffect
        val available = hostState.projects.filterNot { it.missing }
        if (available.none { it.path == current }) {
            selectedProjectPath = available.maxByOrNull { it.lastOpenedAt }?.path
        }
    }

    // 选中的 Agent
    val availableAgents = remember(selectedHostState?.agents) {
        selectedHostState?.agents?.menuAgents().orEmpty()
    }
    var selectedAgentId by remember(target.agentId, selectedHostId, availableAgents.map { it.id }) {
        val initial = target.agentId?.takeIf { id -> availableAgents.any { it.id == id } }
            ?: availableAgents.firstOrNull { it.isDefault == true }?.id
            ?: availableAgents.firstOrNull()?.id
        mutableStateOf(initial)
    }

    // Worktree 配置与远端 Git 元数据
    var worktree by remember(selectedHostId, selectedProjectPath) { mutableStateOf(WorktreeChoice()) }
    var worktreeSettings by remember(selectedHostId, selectedProjectPath) {
        mutableStateOf(ProjectWorktreeSettings())
    }
    var branchList by remember(selectedHostId, selectedProjectPath) { mutableStateOf<BranchList?>(null) }
    var gitStatus by remember(selectedHostId, selectedProjectPath) { mutableStateOf<GitStatus?>(null) }
    var loadingBranches by remember { mutableStateOf(false) }

    // Prepared-session lifecycle & option overrides (model, permission mode, reasoning effort, speed tier)
    val preparedController = remember(scope) { NewSessionPreparedSessionController(scope) }
    val preparedState by preparedController.state.collectAsState()
    val startKey = newSessionStartKey(selectedHost?.id, selectedAgentId, selectedProjectPath)
    LaunchedEffect(
        selectedHost,
        selectedAgentId,
        selectedProjectPath,
        isOnline,
        selectedHostState?.connectionEpoch,
    ) {
        preparedController.syncTarget(
            host = selectedHost,
            agentId = selectedAgentId,
            projectPath = selectedProjectPath,
            isOnline = isOnline,
            connectionEpoch = selectedHostState?.connectionEpoch ?: 0L,
        )
    }
    DisposableEffect(preparedController) {
        onDispose { preparedController.dispose() }
    }
    val activeOptions = remember(
        selectedHostState?.prepared,
        selectedHostState?.agentOptions,
        selectedAgentId,
        preparedState.preparedForKey,
        preparedState.optionPicks,
        startKey,
    ) {
        resolveNewSessionOptions(
            prepared = selectedHostState?.prepared,
            preparedForKey = preparedState.preparedForKey,
            expectedKey = startKey,
            agentId = selectedAgentId,
            agentOptions = selectedHostState?.agentOptions.orEmpty(),
            picks = preparedState.optionPicks,
        )
    }

    // Workflow 模式状态
    var composeKind by remember { mutableStateOf(ComposeKind.Session) }
    var workflowList by remember(selectedHostId) { mutableStateOf<List<WorkflowEntry>>(emptyList()) }
    var loadingWorkflows by remember { mutableStateOf(false) }
    var selectedWorkflowId by remember(selectedHostId) { mutableStateOf<String?>(null) }
    var selectedPace by remember { mutableStateOf(Pace.BALANCED) }
    var stepPinsExpanded by remember { mutableStateOf(false) }
    val stepPins = remember(selectedWorkflowId) { mutableStateMapOf<String, StepPick>() }

    // 草稿编辑状态（含光标选区与 IME composing）、待发送附件与提交状态
    var draftFieldValue by remember(target.draft) {
        mutableStateOf(programmaticDraftValue(target.draft))
    }
    val draft = draftFieldValue.text
    val editorFocusRequester = remember { FocusRequester() }
    val attachmentsController = remember(scope, appContext) {
        NewSessionAttachmentsController(
            scope = scope,
            storage = AndroidNewSessionAttachmentStorage(appContext),
        )
    }
    val attachmentsState by attachmentsController.state.collectAsState()
    LaunchedEffect(target.sharedFiles) {
        attachmentsController.importSharedFiles(target.sharedFiles)
    }
    DisposableEffect(attachmentsController) {
        onDispose { attachmentsController.dispose() }
    }
    var submitting by remember { mutableStateOf(false) }
    var errorText by remember { mutableStateOf<String?>(null) }

    // Bottom sheets
    var showProjectSheet by remember { mutableStateOf(false) }
    var showFolderBrowser by remember { mutableStateOf(false) }
    var showWorktreeSheet by remember { mutableStateOf(false) }
    var showAttachSheet by remember { mutableStateOf(false) }
    var showCommandsSheet by remember { mutableStateOf(false) }
    var showModeSheet by remember { mutableStateOf(false) }
    var showOptionsSheet by remember { mutableStateOf(false) }

    // 基于当前电脑、项目与智能体解析可用斜杠命令与 Skill 列表，并接入 `/` 实时触发过滤
    val availableSlashCommands = remember(
        selectedHostState?.prepared,
        selectedHostState?.kettuCommands,
        preparedState.preparedForKey,
        startKey,
        selectedAgentId,
        composeKind,
    ) {
        resolveNewSessionSlashCommands(
            prepared = selectedHostState?.prepared,
            preparedForKey = preparedState.preparedForKey,
            expectedKey = startKey,
            agentId = selectedAgentId,
            kettuCommands = selectedHostState?.kettuCommands.orEmpty(),
            isWorkflowMode = composeKind == ComposeKind.Workflow,
        )
    }
    LaunchedEffect(selectedHost?.id, isOnline, composeKind) {
        val h = selectedHost ?: return@LaunchedEffect
        if (!isOnline || composeKind != ComposeKind.Session) return@LaunchedEffect
        h.refreshKettuCommands()
    }
    val activeSlashTrigger = remember(draftFieldValue, availableSlashCommands, composeKind) {
        if (composeKind != ComposeKind.Session) {
            null
        } else {
            findActiveSlashTrigger(draftFieldValue, availableSlashCommands)
        }
    }
    LaunchedEffect(activeSlashTrigger != null, selectedHost?.id, isOnline, composeKind) {
        val h = selectedHost ?: return@LaunchedEffect
        if (activeSlashTrigger != null && isOnline && composeKind == ComposeKind.Session) {
            h.refreshKettuCommands()
        }
    }
    val inlineSlashCommands = remember(activeSlashTrigger, availableSlashCommands) {
        val trigger = activeSlashTrigger ?: return@remember emptyList()
        filterSlashCommands(availableSlashCommands, trigger.query, limit = 8)
    }

    LaunchedEffect(composeKind, selectedHost?.id, selectedAgentId) {
        // 切换电脑、智能体或模式时清理旧的发送失败横幅，避免误导。
        errorText = null
    }

    LaunchedEffect(composeKind) {
        if (composeKind == ComposeKind.Workflow) {
            showAttachSheet = false
            showCommandsSheet = false
            showModeSheet = false
        }
    }

    fun stagePickedUris(uris: List<Uri>, mode: AttachmentPickMode) {
        if (uris.isEmpty()) return
        errorText = null
        val loads: List<suspend () -> Triple<ByteArray, String, String>> = uris.map { uri ->
            suspend {
                withContext(Dispatchers.IO) { readUriAttachment(appContext, uri, mode) }
            }
        }
        attachmentsController.addPickedBatch(
            loads = loads,
            onAdded = { haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove) },
        )
    }

    val attachmentPickers = rememberMultiAttachmentPickers(
        onImagesPicked = { uris -> stagePickedUris(uris, AttachmentPickMode.IMAGE) },
        onFilesPicked = { uris -> stagePickedUris(uris, AttachmentPickMode.FILE) },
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

    val selectedAgent = remember(availableAgents, selectedAgentId) {
        availableAgents.firstOrNull { it.id == selectedAgentId }
    }
    val pillsState = remember(activeOptions, selectedAgentId, selectedAgent?.name, composeKind) {
        resolveNewSessionComposerPills(
            options = activeOptions,
            agentId = selectedAgentId,
            agentName = selectedAgent?.name,
            includeMode = composeKind == ComposeKind.Session,
        )
    }

    // 温和 GitHub Star 状态
    var starState by remember(selectedHostId) { mutableStateOf<GitHubStarState?>(null) }
    var starring by remember { mutableStateOf(false) }

    // 加载所选项目的 Git 分支与 Worktree 模板配置
    LaunchedEffect(selectedHost?.id, selectedProjectPath, isOnline) {
        val h = selectedHost ?: return@LaunchedEffect
        val path = selectedProjectPath ?: return@LaunchedEffect
        if (!isOnline) return@LaunchedEffect
        loadingBranches = true
        runCatching { h.client.worktreeSettings(path) }.onSuccess { worktreeSettings = it }
        runCatching { h.client.gitStatus(path) }.onSuccess { status ->
            gitStatus = status
            if (worktree.base == null) {
                val base = status.head.branch ?: status.defaultBranch
                if (base != null) worktree = worktree.copy(base = base)
            }
        }
        runCatching { h.client.gitBranches(path) }.onSuccess { list ->
            branchList = list
            if (worktree.base == null) {
                val cur = list.branches.firstOrNull { it.current }?.name ?: list.branches.firstOrNull()?.name
                if (cur != null) worktree = worktree.copy(base = cur)
            }
        }
        loadingBranches = false
    }

    // 切换到 Workflow 模式时拉取主机 Workflow 列表
    LaunchedEffect(composeKind, selectedHost?.id, isOnline) {
        val h = selectedHost ?: return@LaunchedEffect
        if (composeKind != ComposeKind.Workflow || !isOnline) return@LaunchedEffect
        loadingWorkflows = true
        runCatching { h.client.workflows() }
            .onSuccess { entries ->
                val usable = entries.filter { it.usable }
                workflowList = usable
                if (selectedWorkflowId == null || usable.none { it.id == selectedWorkflowId }) {
                    selectedWorkflowId = usable.firstOrNull()?.id
                }
            }
        loadingWorkflows = false
    }

    // 拉取 GitHub Star 状态（仅当未关闭提醒时）
    LaunchedEffect(selectedHost?.id, isOnline, ui.starDismissed) {
        val h = selectedHost ?: return@LaunchedEffect
        if (ui.starDismissed || !isOnline) return@LaunchedEffect
        runCatching { h.client.starState() }.onSuccess { starState = it }
    }

    // 最近 3 条可快速继续的会话
    val recentPickups = remember(selectedHostState?.sessions, selectedHost) {
        val h = selectedHost ?: return@remember emptyList()
        val st = selectedHostState ?: return@remember emptyList()
        st.visibleSessions
            .sortedByDescending { it.updatedAt }
            .take(3)
            .map { h to it }
    }

    val selectedWorkflow = remember(workflowList, selectedWorkflowId) {
        workflowList.firstOrNull { it.id == selectedWorkflowId }
    }

    // Worktree 完整分支名实时校验
    val customFullBranch = remember(worktree.customSlug, worktreeSettings.branchTemplate) {
        BranchName.named(worktree.customSlug.trim().ifEmpty { null }, worktreeSettings.branchTemplate)
    }
    val branchError = remember(worktree.enabled, customFullBranch) {
        if (worktree.enabled && customFullBranch != null) BranchName.problem(customFullBranch) else null
    }

    // 提交新建会话或启动 Workflow 任务
    fun submit() {
        val h = selectedHost ?: return
        val promptText = draft.trim()
        val stagedSnapshot = attachmentsController.state.value
        if ((promptText.isEmpty() && stagedSnapshot.isEmpty) || stagedSnapshot.isBusy || submitting) return
        if (composeKind == ComposeKind.Workflow && stagedSnapshot.isNotEmpty) return
        if (!isOnline) {
            errorText = KettuStrings.t("This computer is offline.")
            return
        }
        val agentId = selectedAgentId
        if (agentId == null) {
            errorText = KettuStrings.t("Choose an agent first.")
            return
        }
        if (branchError != null) {
            errorText = KettuStrings.tf("Invalid branch name: %@", branchError)
            return
        }
        if (composeKind == ComposeKind.Session &&
            estimatePromptBytes(promptText, stagedSnapshot.previewAttachments) > MAX_PROMPT_BYTES
        ) {
            errorText = KettuStrings.t("The message is over 20 MB with its attachments. Remove some to send.")
            return
        }

        submitting = true
        errorText = null
        scope.launch {
            preparedController.awaitSettled()
            val latestPrep = preparedController.state.value
            val latestHostState = h.state.value
            val latestKey = newSessionStartKey(h.id, agentId, selectedProjectPath)
            val latestOptions = resolveNewSessionOptions(
                prepared = latestHostState.prepared,
                preparedForKey = latestPrep.preparedForKey,
                expectedKey = latestKey,
                agentId = agentId,
                agentOptions = latestHostState.agentOptions,
                picks = latestPrep.optionPicks,
            )
            val startOpts = latestOptions.startValues(latestPrep.optionPicks)
            val preparedId = latestPrep.matchedPreparedId(latestKey)
            if (composeKind == ComposeKind.Workflow) {
                val wf = selectedWorkflow
                val path = selectedProjectPath
                if (wf == null || path == null) {
                    errorText = KettuStrings.t("Workflow tasks require a project and a workflow.")
                    submitting = false
                    return@launch
                }
                val wt = if (worktree.enabled && worktree.base != null) {
                    TaskStart.Worktree(base = worktree.base!!, branch = customFullBranch)
                } else {
                    null
                }
                val req = TaskStart(
                    projectPath = path,
                    workflowId = wf.id,
                    text = promptText,
                    pace = selectedPace,
                    agentId = agentId,
                    options = startOpts,
                    pins = stepPins.toMap().takeIf { it.isNotEmpty() },
                    worktree = wt,
                )
                runCatching { h.client.startTask(req) }
                    .onSuccess { created ->
                        h.refreshAll()
                        submitting = false
                        onNavigate(AppRoute.Task(TaskRef(h.id, created.id)))
                    }
                    .onFailure { err ->
                        errorText = err.message ?: KettuStrings.t("Could not start task")
                        submitting = false
                    }
            } else {
                val wt = if (worktree.enabled && selectedProjectPath != null && worktree.base != null) {
                    NewWorktree(base = worktree.base!!, branch = customFullBranch)
                } else {
                    null
                }
                val pendingItems = stagedSnapshot.items
                val uploaded = mutableListOf<Attachment>()
                runCatching {
                    // Stream one attachment at a time so only one raw file is held in memory.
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
                    }
                    h.client.createSession(
                        agentId = agentId,
                        projectPath = selectedProjectPath,
                        options = startOpts,
                        prompt = content,
                        preparedId = preparedId,
                        worktree = wt,
                    )
                }.onSuccess { created ->
                    if (preparedId != null && created.id == preparedId) {
                        preparedController.markAdopted(h, created.id)
                    }
                    attachmentsController.markSent(pendingItems.map { it.id }.toSet())
                    h.refreshAll()
                    submitting = false
                    onNavigate(AppRoute.Session(SessionRef(h.id, created.id)))
                }.onFailure { err ->
                    // The host keeps an uploaded file until it is sent or removed; a retry uploads it again.
                    uploaded.forEach { att -> launch { runCatching { h.client.removeAttachment(att.id) } } }
                    errorText = err.message ?: KettuStrings.t("Could not create session")
                    submitting = false
                }
            }
        }
    }

    val hazeState = rememberKettuHazeState()
    val density = LocalDensity.current
    var bottomTrayHeightPx by remember { mutableIntStateOf(0) }
    val listBottomPadding = with(density) { bottomTrayHeightPx.toDp() } + 10.dp

    CompositionLocalProvider(LocalKettuHazeState provides hazeState) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app)
            .statusBarsPadding(),
    ) {
        // Top bar: unified circular glass Close button + title + Session/Workflow switcher
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(54.dp)
                .padding(start = 8.dp, end = 14.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            KettuGlassIconButton(
                icon = KettuIcon.Close,
                contentDescription = KettuStrings.t("Close"),
                onClick = onBack,
                iconSize = 17.dp,
                hazeState = null,
            )
            Text(
                text = if (composeKind == ComposeKind.Workflow) {
                    KettuStrings.t("New task")
                } else {
                    KettuStrings.t("New session")
                },
                style = KettuType.navTitle,
                color = colors.ink,
                modifier = Modifier.weight(1f),
            )
            // Session / Workflow quick switcher capsule
            Row(
                modifier = Modifier
                    .clip(RoundedCornerShape(999.dp))
                    .background(colors.subtle)
                    .padding(3.dp),
                horizontalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                listOf(
                    ComposeKind.Session to KettuStrings.t("Session"),
                    ComposeKind.Workflow to KettuStrings.t("Workflow"),
                ).forEach { (kind, label) ->
                    val active = composeKind == kind
                    Box(
                        modifier = Modifier
                            .clip(RoundedCornerShape(999.dp))
                            .background(if (active) colors.card else Color.Transparent)
                            .clickable { composeKind = kind }
                            .padding(horizontal = 11.dp, vertical = 5.dp),
                    ) {
                        Text(
                            text = label,
                            style = KettuType.pill,
                            color = if (active) colors.ink else colors.ink3,
                        )
                    }
                }
            }
        }

        // Scrollable configuration body (Haze source) + floating Liquid Glass composer overlay
        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth(),
        ) {
        LazyColumn(
            modifier = Modifier
                .fillMaxSize()
                .imePadding()
                .kettuHazeSource(hazeState),
            contentPadding = PaddingValues(
                start = 16.dp,
                end = 16.dp,
                top = 10.dp,
                bottom = listBottomPadding,
            ),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            // Brand greeting header when starting a fresh session with an empty draft
            if (composeKind == ComposeKind.Session && draft.isBlank()) {
                item(key = "hero_greeting") {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(top = 6.dp, bottom = 4.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        KettuBrandIcon(size = 42.dp, elevated = true)
                        Text(
                            text = greetingForNow(accountStatus.accountOrNull?.profile?.name),
                            style = KettuType.proseGreeting,
                            color = colors.ink,
                            textAlign = TextAlign.Center,
                        )
                    }
                }

                // 最近继续快捷卡片（Pick up where you left off）
                if (recentPickups.isNotEmpty()) {
                    item(key = "pickups") {
                        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            Text(
                                text = KettuStrings.t("Pick up where you left off"),
                                style = KettuType.section,
                                color = colors.ink3,
                                modifier = Modifier.padding(horizontal = 2.dp),
                            )
                            LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                items(recentPickups, key = { it.second.id }) { (h, s) ->
                                    val st = hostStates[h.id]
                                    KettuCard(
                                        modifier = Modifier
                                            .width(210.dp)
                                            .clickable { onNavigate(AppRoute.Session(SessionRef(h.id, s.id))) },
                                        padding = PaddingValues(12.dp),
                                    ) {
                                        Row(
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(7.dp),
                                        ) {
                                            AgentMark(agentId = s.agentId, size = 16.dp)
                                            Text(
                                                text = s.displayTitle,
                                                style = KettuType.buttonSmall.copy(fontWeight = FontWeight.SemiBold),
                                                color = colors.ink,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                                modifier = Modifier.weight(1f),
                                            )
                                        }
                                        Spacer(Modifier.height(4.dp))
                                        Text(
                                            text = buildList {
                                                add(
                                                    if (s.scratch) KettuStrings.t("No project")
                                                    else st?.projectDisplayName(s.projectPath) ?: s.projectPath.substringAfterLast('/'),
                                                )
                                                add(formatShortAgo(s.updatedAt))
                                            }.joinToString(" · "),
                                            style = KettuType.tag,
                                            color = colors.ink3,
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

            // 无电脑引导
            if (ui.hosts.isEmpty()) {
                item(key = "no_hosts") {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Text(
                            text = KettuStrings.t("Pair a computer first"),
                            style = KettuType.rowTitle,
                            color = colors.ink,
                        )
                        Spacer(Modifier.height(4.dp))
                        Text(
                            text = KettuStrings.t("Sessions run on your computer. Add one to start working."),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                        Spacer(Modifier.height(12.dp))
                        KettuButton(
                            text = KettuStrings.t("Add a computer"),
                            icon = KettuIcon.Plus,
                            onClick = { onNavigate(AppRoute.AddComputer) },
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }
            } else {
                // 1. 电脑选择（多主机时展示横向切换）
                if (ui.hosts.size > 1) {
                    item(key = "host_picker") {
                        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            Text(
                                text = KettuStrings.t("Computer"),
                                style = KettuType.section,
                                color = colors.ink3,
                            )
                            LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                items(ui.hosts, key = { it.id }) { h ->
                                    val st = hostStates[h.id]
                                    val chosen = h.id == selectedHost?.id
                                    val online = st?.linkVisual == HostLinkVisual.Online
                                    Row(
                                        modifier = Modifier
                                            .clip(RoundedCornerShape(10.dp))
                                            .background(if (chosen) colors.controlTint else colors.card)
                                            .border(
                                                width = if (chosen) 1.dp else 0.5.dp,
                                                color = if (chosen) colors.control else colors.line,
                                                shape = RoundedCornerShape(10.dp),
                                            )
                                            .clickable(enabled = online) { selectedHostId = h.id }
                                            .padding(horizontal = 12.dp, vertical = 9.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(7.dp),
                                    ) {
                                        HostSystemIcon(
                                            system = st?.platform,
                                            size = 15.dp,
                                            tint = if (online) colors.ink else colors.disabled,
                                        )
                                        Text(
                                            text = st?.name ?: h.knownHost.name,
                                            style = KettuType.buttonSmall,
                                            color = if (online) colors.ink else colors.disabled,
                                        )
                                        ConnectionStatusDot(state = st?.linkVisual ?: HostLinkVisual.Offline, size = 6.dp)
                                    }
                                }
                            }
                        }
                    }
                }

                // 2. 项目与 Worktree 卡片
                item(key = "project_worktree") {
                    KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                        // 项目选择行
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable { showProjectSheet = true }
                                .padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            if (selectedProjectPath == null) {
                                KettuIconView(
                                    icon = KettuIcon.Sparkles,
                                    size = 18.dp,
                                    tint = colors.ink2,
                                )
                            } else {
                                ProjectIconMark(
                                    icon = selectedHostState?.projectIcon(selectedProjectPath),
                                    size = 18.dp,
                                    defaultTint = colors.folder,
                                    iconDefaultTint = colors.iconInk,
                                    isRepository = selectedProjectPath?.let { path ->
                                        selectedHostState?.project(path)?.isRepository == true
                                    } == true,
                                )
                            }
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = KettuStrings.t("Project"),
                                    style = KettuType.tag,
                                    color = colors.ink3,
                                )
                                Text(
                                    text = if (selectedProjectPath == null) {
                                        KettuStrings.t("Scratch (no project)")
                                    } else {
                                        selectedHostState?.projectDisplayName(selectedProjectPath!!)
                                            ?: selectedProjectPath!!.substringAfterLast('/')
                                    },
                                    style = KettuType.rowTitle,
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            KettuIconView(icon = KettuIcon.ChevronRight, size = 16.dp, tint = colors.faint)
                        }

                        // Worktree 设置行（选择了具体项目时展示）
                        if (selectedProjectPath != null) {
                            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable { showWorktreeSheet = true }
                                    .padding(horizontal = 14.dp, vertical = 12.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                KettuIconView(
                                    icon = KettuIcon.Branch,
                                    size = 18.dp,
                                    tint = if (worktree.enabled) colors.control else colors.ink2,
                                )
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(
                                        text = KettuStrings.t("Working directory"),
                                        style = KettuType.tag,
                                        color = colors.ink3,
                                    )
                                    val desc = if (!worktree.enabled) {
                                        val curBranch = gitStatus?.head?.branch
                                        if (curBranch != null) "${KettuStrings.t("Local")} · $curBranch" else KettuStrings.t("Local")
                                    } else {
                                        val branchLabel = customFullBranch ?: KettuStrings.t("Auto branch")
                                        val baseLabel = worktree.base ?: "HEAD"
                                        "${KettuStrings.t("New worktree")} · $branchLabel ($baseLabel)"
                                    }
                                    Text(
                                        text = desc,
                                        style = KettuType.buttonSmall,
                                        color = if (branchError != null) colors.dangerStrong else colors.ink,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                                if (worktree.enabled) {
                                    KettuTag(
                                        text = KettuStrings.t("Worktree"),
                                        color = colors.control,
                                        background = colors.controlTint,
                                    )
                                }
                                KettuIconView(icon = KettuIcon.ChevronRight, size = 16.dp, tint = colors.faint)
                            }
                        }
                    }
                }

                // 3A. 普通模式：Agent 网格选择
                if (composeKind == ComposeKind.Session) {
                    item(key = "agent_grid") {
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text(
                                text = KettuStrings.t("Agent"),
                                style = KettuType.section,
                                color = colors.ink3,
                            )
                            if (availableAgents.isEmpty()) {
                                KettuCard(modifier = Modifier.fillMaxWidth()) {
                                    Text(
                                        text = KettuStrings.t("No agents installed on this computer"),
                                        style = KettuType.rowTitle,
                                        color = colors.ink,
                                    )
                                    Spacer(Modifier.height(4.dp))
                                    Text(
                                        text = KettuStrings.t("Install Claude Code, Codex, Gemini CLI or OpenCode to start a session."),
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                    )
                                    Spacer(Modifier.height(12.dp))
                                    selectedHost?.let { h ->
                                        KettuButton(
                                            text = KettuStrings.t("Install agents"),
                                            icon = KettuIcon.Package,
                                            onClick = { onNavigate(AppRoute.HostManage(h.id, HostManagePage.Harnesses)) },
                                            modifier = Modifier.fillMaxWidth(),
                                        )
                                    }
                                }
                            } else {
                                // 两列圆角 Agent 卡片网格
                                val rows = availableAgents.chunked(2)
                                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                    rows.forEach { pair ->
                                        Row(
                                            modifier = Modifier.fillMaxWidth(),
                                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                                        ) {
                                            pair.forEach { agent ->
                                                AgentPickCard(
                                                    agent = agent,
                                                    selected = agent.id == selectedAgentId,
                                                    onClick = { selectedAgentId = agent.id },
                                                    modifier = Modifier.weight(1f),
                                                )
                                            }
                                            if (pair.size == 1) {
                                                Spacer(Modifier.weight(1f))
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                } else {
                    // 3B. Workflow 任务模式：工作流选择 + Pace + Who does each step
                    item(key = "workflow_section") {
                        WorkflowTaskConfigSection(
                            host = selectedHost,
                            workflows = workflowList,
                            loading = loadingWorkflows,
                            selectedWorkflowId = selectedWorkflowId,
                            onSelectWorkflow = { selectedWorkflowId = it },
                            pace = selectedPace,
                            onSelectPace = { selectedPace = it },
                            agents = availableAgents,
                            pinsExpanded = stepPinsExpanded,
                            onTogglePins = { stepPinsExpanded = !stepPinsExpanded },
                            stepPins = stepPins,
                            onNavigateMarketplace = {
                                selectedHost?.let { h ->
                                    onNavigate(AppRoute.Marketplace(h.id, MarketTabKind.Discover, initialFilter = "workflows"))
                                }
                            },
                        )
                    }
                }

                // 4. 温和 GitHub Star 卡片
                val shouldShowStar = !ui.starDismissed && draft.isBlank() && attachmentsState.isEmpty &&
                    starState != null && starState?.starred == false
                if (shouldShowStar && selectedHost != null) {
                    item(key = "star_card") {
                        GitHubStarPromptCard(
                            starring = starring,
                            canStarViaGh = starState?.gh == true,
                            onStar = {
                                starring = true
                                scope.launch {
                                    if (starState?.gh == true) {
                                        runCatching { selectedHost.client.star() }
                                            .onSuccess {
                                                starState = GitHubStarState(gh = true, starred = true)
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
                                    starring = false
                                }
                            },
                            onDismiss = {
                                app.dismissStar()
                                scope.launch { runCatching { selectedHost.client.dismissStar() } }
                            },
                        )
                    }
                }
            }
        }

        // Bottom concentric 30dp / 25dp Liquid Glass composer tray floating over Haze source
        ComposerBottomBackdrop(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .fillMaxWidth()
                .imePadding()
                .onSizeChanged { bottomTrayHeightPx = it.height },
            fadeHeight = 16.dp,
            surfaceColor = colors.app,
            applyBottomInsets = true,
        ) {
            if (!errorText.isNullOrBlank()) {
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
                        Text(
                            text = errorText!!,
                            style = KettuType.facts,
                            color = colors.dangerStrong,
                        )
                    }
                }
            }

            if (composeKind == ComposeKind.Workflow && attachmentsState.isNotEmpty) {
                Text(
                    text = KettuStrings.t("A task takes text only: remove the attachments to send it."),
                    style = KettuType.facts,
                    color = colors.ink3,
                    modifier = Modifier.padding(horizontal = 14.dp, vertical = 4.dp),
                )
            }

            // 复用已有会话的内联 `/` 斜杠命令与 Skill 候选浮层，点选时仅插入或替换触发段，保留原正文草稿
            AnimatedVisibility(
                visible = inlineSlashCommands.isNotEmpty(),
                enter = expandVertically() + fadeIn(),
                exit = shrinkVertically() + fadeOut(),
            ) {
                InlineSlashCommandPopup(
                    commands = inlineSlashCommands,
                    onPick = { cmd ->
                        draftFieldValue = applySlashCommandSelection(
                            current = draftFieldValue,
                            chosen = cmd,
                            availableCommands = availableSlashCommands,
                            trigger = activeSlashTrigger,
                        )
                        errorText = null
                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                    },
                )
            }

            KettuGlassComposerTray(
                modifier = Modifier.padding(top = 4.dp),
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
                    onRemoveAttachment = {
                        // 移除附件后同步清除旧的发送报错横幅，避免删光附件仍残留超限提示。
                        errorText = null
                        attachmentsController.remove(it)
                    },
                    onDismissErrors = { attachmentsController.dismissErrors() },
                    modifier = Modifier.padding(horizontal = 4.dp),
                )

                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 6.dp)
                        .heightIn(min = 38.dp, max = 140.dp),
                ) {
                    if (draft.isEmpty()) {
                        Text(
                            text = if (composeKind == ComposeKind.Workflow) {
                                KettuStrings.t("Describe the requirement for this workflow…")
                            } else {
                                KettuStrings.t("What would you like to work on?")
                            },
                            style = KettuType.body,
                            color = colors.faint,
                        )
                    }
                    val canReturnSubmit = (draft.isNotBlank() || attachmentsState.isNotEmpty) &&
                        !attachmentsState.isBusy && !submitting && isOnline &&
                        selectedAgentId != null && branchError == null &&
                        (
                            composeKind == ComposeKind.Session ||
                                (selectedWorkflow != null && selectedProjectPath != null && attachmentsState.isEmpty)
                            )
                    BasicTextField(
                        value = draftFieldValue,
                        onValueChange = {
                            draftFieldValue = it
                            errorText = null
                        },
                        textStyle = KettuType.body.copy(color = colors.ink),
                        cursorBrush = SolidColor(colors.control),
                        maxLines = 6,
                        keyboardOptions = KeyboardOptions(
                            imeAction = if (ui.returnToSend) ImeAction.Send else ImeAction.Default,
                        ),
                        keyboardActions = KeyboardActions(
                            onSend = {
                                if (ui.returnToSend && canReturnSubmit) {
                                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                    submit()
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
                                    returnToSend = ui.returnToSend,
                                    hasSubmitHandler = canReturnSubmit,
                                    isComposing = draftFieldValue.composition != null,
                                    modifiers = ReturnKeyModifiers(
                                        shift = keyEvent.isShiftPressed,
                                        alt = keyEvent.isAltPressed,
                                        meta = keyEvent.isMetaPressed,
                                        ctrl = keyEvent.isCtrlPressed,
                                    ),
                                )
                                if (action == ReturnKeyAction.SUBMIT) {
                                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                    submit()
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
                    if (composeKind == ComposeKind.Session) {
                        ComposerPlusButton(
                            contentDescription = KettuStrings.t("Add attachments"),
                            enabled = !submitting,
                            onClick = {
                                haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                showAttachSheet = true
                            },
                        )
                    } else {
                        Spacer(Modifier.width(4.dp))
                    }

                    pillsState.mode?.let { modePill ->
                        ComposerModeIconButton(
                            modeValue = modePill.value,
                            modeName = modePill.rawLabel,
                            open = showModeSheet,
                            enabled = !submitting,
                            onClick = { showModeSheet = true },
                        )
                    }

                    // Right-aligned bare model chip (zero horizontalScroll clipping)
                    val modelPill = pillsState.model
                    if (modelPill != null) {
                        BoxWithConstraints(
                            modifier = Modifier.weight(1f),
                            contentAlignment = Alignment.CenterEnd,
                        ) {
                            val availableWidth = maxWidth
                            val modelChip: @Composable (Boolean) -> Unit = { compactSpeed ->
                                ModelComposerPill(
                                    agentId = selectedAgentId ?: "claude-code",
                                    modelName = modelPill.modelName,
                                    activeSpeed = modelPill.activeSpeed,
                                    effortLabel = modelPill.effortLabel,
                                    ultracodeOn = modelPill.ultracodeOn,
                                    compactSpeed = compactSpeed,
                                    online = isOnline,
                                    open = showOptionsSheet,
                                    onClick = { showOptionsSheet = true },
                                )
                            }
                            if (modelPill.activeSpeed?.isSelect == true) {
                                HorizontalFitOrCompact(
                                    availableWidth = availableWidth,
                                    full = { modelChip(false) },
                                    compact = { modelChip(true) },
                                )
                            } else {
                                modelChip(false)
                            }
                        }
                    } else {
                        Spacer(Modifier.weight(1f))
                    }

                    // Trailing send button anchored on the rightmost edge
                    val canSend = (draft.isNotBlank() || attachmentsState.isNotEmpty) &&
                        !attachmentsState.isBusy && !submitting && isOnline &&
                        selectedAgentId != null && branchError == null &&
                        (
                            composeKind == ComposeKind.Session ||
                                (selectedWorkflow != null && selectedProjectPath != null && attachmentsState.isEmpty)
                            )
                    val sendLabel = if (composeKind == ComposeKind.Workflow) {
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
                                submit()
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        if (submitting) {
                            Box(
                                modifier = Modifier
                                    .size(34.dp)
                                    .clip(CircleShape)
                                    .background(colors.inkFill),
                                contentAlignment = Alignment.Center,
                            ) {
                                cn.sparkon.tutti.ui.common.DotMatrix(
                                    size = 14.dp,
                                    color = colors.onFill,
                                    animated = true,
                                )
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
    }
    }

    // 项目选择 BottomSheet
    if (showProjectSheet) {
        val projects = selectedHostState?.projects?.filterNot { it.missing }.orEmpty()
        ModalBottomSheet(
            onDismissRequest = { showProjectSheet = false },
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            containerColor = colors.card,
        ) {
            ProjectPickerSheetContent(
                projects = projects,
                selectedPath = selectedProjectPath,
                hostName = selectedHostState?.name ?: selectedHost?.knownHost?.name,
                canBrowseHost = selectedHost != null && isOnline,
                allowScratch = composeKind == ComposeKind.Session,
                onBrowseFolder = {
                    showProjectSheet = false
                    showFolderBrowser = true
                },
                onSelect = { path ->
                    selectedProjectPath = path
                    if (path == null) worktree = WorktreeChoice()
                    showProjectSheet = false
                },
            )
        }
    }

    // 浏览电脑任意目录并打开/添加为项目（1:1 复刻 iOS HostFolderBrowser.swift）
    if (showFolderBrowser && selectedHost != null) {
        val h = selectedHost
        val hostDisplayName = selectedHostState?.name ?: h.knownHost.name
        HostFolderBrowserSheet(
            host = h,
            actionLabel = KettuStrings.t("Open"),
            verbLabel = KettuStrings.t("Opens"),
            note = if (KettuStrings.isChinese()) {
                "项目保存在 $hostDisplayName 上，不会复制到这台设备；智能体会直接在电脑上读写。"
            } else {
                "The project stays on $hostDisplayName and is not copied to this device; the agent reads and writes it there."
            },
            onDismiss = { showFolderBrowser = false },
            onChoose = { pickedPath ->
                val added = h.client.addProject(pickedPath)
                // 添加成功后立即切换当前选中项目，并在外层协程异步刷新项目列表，避免阻塞弹窗关闭或被取消丢失选中态
                selectedProjectPath = added.path
                scope.launch { h.refreshAll() }
            },
        )
    }

    // Worktree 与分支选择 BottomSheet（1:1 复刻 iOS WorktreeSheet.swift）
    if (showWorktreeSheet && selectedProjectPath != null) {
        ModalBottomSheet(
            onDismissRequest = { showWorktreeSheet = false },
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            containerColor = colors.card,
        ) {
            WorktreeSheetContent(
                choice = worktree,
                settings = worktreeSettings,
                branchList = branchList,
                gitStatus = gitStatus,
                loading = loadingBranches,
                onChange = { worktree = it },
                onDone = { showWorktreeSheet = false },
            )
        }
    }

    // Attachment picker sheet (photo library, camera, local files, slash commands)
    if (showAttachSheet && composeKind == ComposeKind.Session) {
        NewSessionAttachmentSheet(
            hasCamera = cameraPicker.isAvailable,
            hasCommands = availableSlashCommands.isNotEmpty(),
            onPickImages = {
                showAttachSheet = false
                attachmentPickers.pickImages()
            },
            onTakePhoto = {
                showAttachSheet = false
                cameraPicker.capturePhoto()
            },
            onPickFiles = {
                showAttachSheet = false
                attachmentPickers.pickFiles()
            },
            onOpenCommands = {
                showAttachSheet = false
                selectedHost?.takeIf { isOnline }?.let { h ->
                    scope.launch { h.refreshKettuCommands() }
                }
                showCommandsSheet = true
            },
            onDismiss = { showAttachSheet = false },
        )
    }

    // 复用已有会话的斜杠命令与 Skill 选择弹窗，点选时保留原有正文草稿
    if (showCommandsSheet && composeKind == ComposeKind.Session) {
        SlashCommandsSheet(
            commands = availableSlashCommands,
            onPick = { cmd ->
                draftFieldValue = applySlashCommandSelection(
                    current = draftFieldValue,
                    chosen = cmd,
                    availableCommands = availableSlashCommands,
                )
                errorText = null
                showCommandsSheet = false
                haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                runCatching { editorFocusRequester.requestFocus() }
            },
            onDismiss = { showCommandsSheet = false },
        )
    }

    // Standalone permission mode sheet
    val activeModePill = pillsState.mode
    if (showModeSheet && activeModePill != null) {
        val modeOption = activeModePill.option
        PermissionModeSheet(
            option = modeOption,
            running = false,
            onSelect = { chosen ->
                val choice = modeOption.choices.orEmpty().firstOrNull { it.value == chosen }
                val apply = {
                    preparedController.pickOption(
                        host = selectedHost,
                        agentId = selectedAgentId,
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
            onDismiss = { showModeSheet = false },
        )
    }

    // Model, reasoning effort, and speed tier options sheet
    if (showOptionsSheet && pillsState.modelSheetOptions.isNotEmpty()) {
        ModalBottomSheet(
            onDismissRequest = { showOptionsSheet = false },
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            containerColor = colors.card,
        ) {
            AgentOptionsSheetContent(
                agentId = selectedAgentId,
                options = pillsState.modelSheetOptions,
                isOnline = isOnline,
                loadingOptions = preparedState.isRefreshingOptions,
                onPick = { optId, value ->
                    val opt = pillsState.modelSheetOptions.firstOrNull { it.id == optId }
                    val choice = opt?.choices?.firstOrNull { it.value == (value as? ConfigValue.Text)?.value }
                    if (opt?.category == ConfigOption.Category.MODE && choice != null) {
                        scope.pickMode(app.lock, choice, (opt.value as? ConfigValue.Text)?.value) {
                            preparedController.pickOption(selectedHost, selectedAgentId, optId, value)
                        }
                    } else {
                        preparedController.pickOption(selectedHost, selectedAgentId, optId, value)
                    }
                },
                onDone = { showOptionsSheet = false },
            )
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun NewSessionAttachmentSheet(
    hasCamera: Boolean,
    hasCommands: Boolean,
    onPickImages: () -> Unit,
    onTakePhoto: () -> Unit,
    onPickFiles: () -> Unit,
    onOpenCommands: () -> Unit,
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
            if (hasCommands) {
                PlusSheetActionRow(
                    icon = KettuIcon.Slash,
                    title = KettuStrings.t("Slash commands"),
                    subtitle = KettuStrings.t("Browse available session commands"),
                    onClick = onOpenCommands,
                )
            }
        }
    }
}

// ============================================================================
// 子组件：Agent 卡片、Workflow 配置、WorktreeSheet、选项 Sheet、Star 卡片
// ============================================================================

@Composable
private fun AgentPickCard(
    agent: AgentStatus,
    selected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(12.dp)
    Row(
        modifier = modifier
            .clip(shape)
            .background(if (selected) colors.controlTint else colors.card)
            .border(if (selected) 1.2.dp else 0.5.dp, if (selected) colors.control else colors.line, shape)
            .clickable(onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 11.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(9.dp),
    ) {
        AgentMark(agentId = agent.id, size = 22.dp)
        Column(modifier = Modifier.weight(1f)) {
            Text(
                text = agent.name,
                style = KettuType.buttonSmall.copy(fontWeight = FontWeight.SemiBold),
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            val sub = agent.account?.tier ?: agent.account?.label ?: if (agent.listedInstalled) KettuStrings.t("Ready") else KettuStrings.t("CLI")
            Text(
                text = sub,
                style = KettuType.tag,
                color = colors.ink3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        if (selected) {
            KettuIconView(icon = KettuIcon.Check, size = 15.dp, tint = colors.control)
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

    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(
            text = KettuStrings.t("Workflow"),
            style = KettuType.section,
            color = colors.ink3,
        )

        if (loading) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                modifier = Modifier.padding(vertical = 8.dp),
            ) {
                CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp, color = colors.control)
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

            // Pace 档位切换
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(text = KettuStrings.t("Pace"), style = KettuType.section, color = colors.ink3)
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

            // Who does each step 折叠卡片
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
                                        item(key = "${step.id}/auto") {
                                            val isAuto = picked == null
                                            Row(
                                                modifier = Modifier
                                                    .clip(RoundedCornerShape(999.dp))
                                                    .background(if (isAuto) colors.violetTint else colors.subtle)
                                                    .border(
                                                        0.5.dp,
                                                        if (isAuto) colors.violet else colors.line,
                                                        RoundedCornerShape(999.dp),
                                                    )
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
                                        items(agents, key = { "${step.id}/${it.id}" }) { agent ->
                                            val isChosen = picked?.agentId == agent.id
                                            Row(
                                                modifier = Modifier
                                                    .clip(RoundedCornerShape(999.dp))
                                                    .background(if (isChosen) colors.controlTint else colors.subtle)
                                                    .border(
                                                        0.5.dp,
                                                        if (isChosen) colors.control else colors.line,
                                                        RoundedCornerShape(999.dp),
                                                    )
                                                    .clickable { stepPins[step.id] = StepPick(agentId = agent.id) }
                                                    .padding(horizontal = 10.dp, vertical = 5.dp),
                                                verticalAlignment = Alignment.CenterVertically,
                                                horizontalArrangement = Arrangement.spacedBy(5.dp),
                                            ) {
                                                AgentMark(agentId = agent.id, size = 14.dp)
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
private fun ProjectPickerSheetContent(
    projects: List<Project>,
    selectedPath: String?,
    hostName: String?,
    canBrowseHost: Boolean,
    allowScratch: Boolean,
    onBrowseFolder: () -> Unit,
    onSelect: (String?) -> Unit,
) {
    val colors = Palette.colors
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .navigationBarsPadding()
            .padding(bottom = 16.dp),
    ) {
        Text(
            text = KettuStrings.t("Choose project"),
            style = KettuType.navTitle,
            color = colors.ink,
            modifier = Modifier.padding(horizontal = 20.dp, vertical = 8.dp),
        )

        // 顶部突出「打开电脑上的文件夹」入口（支持直接浏览电脑文件系统目录并添加为项目）
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 6.dp)
                .clip(RoundedCornerShape(13.dp))
                .background(if (canBrowseHost) colors.primaryBg else colors.subtle)
                .border(
                    0.5.dp,
                    if (canBrowseHost) colors.control.copy(alpha = 0.35f) else colors.line,
                    RoundedCornerShape(13.dp),
                )
                .clickable(enabled = canBrowseHost, onClick = onBrowseFolder)
                .padding(horizontal = 14.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(11.dp),
        ) {
            KettuIconView(
                icon = KettuIcon.FolderOpen,
                size = 19.dp,
                tint = if (canBrowseHost) colors.control else colors.disabled,
            )
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = if (KettuStrings.isChinese()) "打开电脑上的文件夹…" else "Open folder on computer…",
                    style = KettuType.rowTitle,
                    color = if (canBrowseHost) colors.control else colors.disabled,
                )
                Text(
                    text = if (canBrowseHost) {
                        val computer = hostName?.takeIf { it.isNotBlank() } ?: KettuStrings.t("your computer")
                        if (KettuStrings.isChinese()) "浏览 $computer 上的任意目录" else "Browse any folder on $computer"
                    } else {
                        KettuStrings.t("This computer is offline.")
                    },
                    style = KettuType.facts,
                    color = if (canBrowseHost) colors.ink3 else colors.disabled,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            KettuIconView(
                icon = KettuIcon.ChevronRight,
                size = 15.dp,
                tint = if (canBrowseHost) colors.control else colors.disabled,
            )
        }

        Spacer(Modifier.height(4.dp))
        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

        LazyColumn(modifier = Modifier.heightIn(max = 380.dp)) {
            if (allowScratch) {
                item(key = "scratch") {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable { onSelect(null) }
                            .padding(horizontal = 20.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.Sparkles, size = 18.dp, tint = colors.ink2)
                        Column(modifier = Modifier.weight(1f)) {
                            Text(text = KettuStrings.t("Scratch (no project)"), style = KettuType.rowTitle, color = colors.ink)
                            Text(text = KettuStrings.t("Temporary folder for quick tasks"), style = KettuType.facts, color = colors.ink3)
                        }
                        if (selectedPath == null) {
                            KettuIconView(icon = KettuIcon.Check, size = 18.dp, tint = colors.control)
                        }
                    }
                }
            }
            items(projects.sortedByDescending { it.lastOpenedAt }, key = { it.path }) { p ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { onSelect(p.path) }
                        .padding(horizontal = 20.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    ProjectIconMark(
                        icon = p.icon,
                        size = 18.dp,
                        defaultTint = colors.folder,
                        iconDefaultTint = colors.iconInk,
                        isRepository = p.isRepository,
                    )
                    Column(modifier = Modifier.weight(1f)) {
                        Text(text = p.name, style = KettuType.rowTitle, color = colors.ink)
                        Text(
                            text = p.path,
                            style = KettuType.facts,
                            color = colors.ink3,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    if (selectedPath == p.path) {
                        KettuIconView(icon = KettuIcon.Check, size = 18.dp, tint = colors.control)
                    }
                }
            }
        }
    }
}

/** 1:1 复刻 iOS WorktreeSheet.swift：Local / New worktree 分段、分支搜索过滤、模板拼接与实时校验。 */
@Composable
private fun WorktreeSheetContent(
    choice: WorktreeChoice,
    settings: ProjectWorktreeSettings,
    branchList: BranchList?,
    gitStatus: GitStatus?,
    loading: Boolean,
    onChange: (WorktreeChoice) -> Unit,
    onDone: () -> Unit,
) {
    val colors = Palette.colors
    var branchFilter by remember { mutableStateOf("") }
    val (prefix, suffix) = remember(settings.branchTemplate) { BranchName.frame(settings.branchTemplate) }
    val previewFull = remember(choice.customSlug, settings.branchTemplate) {
        BranchName.named(choice.customSlug.trim().ifEmpty { null }, settings.branchTemplate)
    }
    val validationError = remember(previewFull) {
        previewFull?.let { BranchName.problem(it) }
    }

    val uncommitted = remember(gitStatus) {
        val c = gitStatus?.changes ?: return@remember 0
        c.staged + c.unstaged + c.untracked
    }

    val q = branchFilter.trim().lowercase()
    val localBranches = remember(branchList, q) {
        branchList?.branches.orEmpty()
            .filter { q.isEmpty() || it.name.lowercase().contains(q) }
            .sortedByDescending { it.current }
    }
    val remoteBranches = remember(branchList, q) {
        branchList?.remoteBranches.orEmpty()
            .filter { q.isEmpty() || it.name.lowercase().contains(q) }
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .navigationBarsPadding()
            .padding(horizontal = 20.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                text = KettuStrings.t("Working directory"),
                style = KettuType.navTitle,
                color = colors.ink,
                modifier = Modifier.weight(1f),
            )
            KettuButton(
                text = KettuStrings.t("Done"),
                compact = true,
                enabled = !choice.enabled || validationError == null,
                onClick = onDone,
            )
        }

        KettuSegmentedControl(
            options = listOf(
                false to KettuStrings.t("Local"),
                true to KettuStrings.t("New worktree"),
            ),
            selected = choice.enabled,
            onSelect = { enabled -> onChange(choice.copy(enabled = enabled)) },
            modifier = Modifier.fillMaxWidth(),
        )

        if (!choice.enabled) {
            Text(
                text = KettuStrings.t("Work directly in the project's current folder and branch."),
                style = KettuType.facts,
                color = colors.ink2,
                modifier = Modifier.padding(vertical = 8.dp),
            )
            Spacer(Modifier.height(12.dp))
        } else {
            // 未提交改动温和提示
            if (uncommitted > 0) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(colors.warningTint)
                        .padding(horizontal = 12.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Alert, size = 15.dp, tint = colors.warning)
                    SelectionContainer(modifier = Modifier.weight(1f)) {
                        Text(
                            text = KettuStrings.tf("%lld uncommitted changes in the local folder won't be copied to the worktree.", uncommitted),
                            style = KettuType.facts,
                            color = colors.warning,
                        )
                    }
                }
            }

            // 分支名输入（留空为紫星 Auto，输入自定义 slug 并实时校验）
            Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(text = KettuStrings.t("Branch"), style = KettuType.section, color = colors.ink3)
                    if (choice.customSlug.isBlank()) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(3.dp),
                            modifier = Modifier
                                .clip(RoundedCornerShape(6.dp))
                                .background(colors.violetTint)
                                .padding(horizontal = 6.dp, vertical = 2.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.Sparkles, size = 11.dp, tint = colors.violet)
                            Text(text = KettuStrings.t("Auto"), style = KettuType.tag, color = colors.violet)
                        }
                    }
                }
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(colors.subtle)
                        .border(
                            0.8.dp,
                            if (validationError != null) colors.dangerStrong else colors.line,
                            RoundedCornerShape(10.dp),
                        )
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (prefix.isNotEmpty() && choice.customSlug.isNotBlank()) {
                        Text(text = prefix, style = KettuType.code, color = colors.ink3)
                    }
                    Box(modifier = Modifier.weight(1f)) {
                        if (choice.customSlug.isEmpty()) {
                            Text(
                                text = KettuStrings.t("Auto-named from first message"),
                                style = KettuType.facts,
                                color = colors.faint,
                            )
                        }
                        BasicTextField(
                            value = choice.customSlug,
                            onValueChange = { onChange(choice.copy(customSlug = it)) },
                            singleLine = true,
                            textStyle = KettuType.code.copy(color = colors.ink),
                            cursorBrush = SolidColor(colors.control),
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                    if (suffix.isNotEmpty() && choice.customSlug.isNotBlank()) {
                        Text(text = suffix, style = KettuType.code, color = colors.ink3)
                    }
                }
                if (validationError != null) {
                    SelectionContainer {
                        Text(
                            text = KettuStrings.tf("Invalid branch name: %@", validationError),
                            style = KettuType.tag,
                            color = colors.dangerStrong,
                        )
                    }
                }
            }

            // Based on 分支列表（支持本地与远程搜索过滤）
            Text(text = KettuStrings.t("Based on"), style = KettuType.section, color = colors.ink3)
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(10.dp))
                    .background(colors.subtle)
                    .padding(horizontal = 10.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                KettuIconView(icon = KettuIcon.Search, size = 15.dp, tint = colors.ink3)
                Box(modifier = Modifier.weight(1f)) {
                    if (branchFilter.isEmpty()) {
                        Text(text = KettuStrings.t("Filter branches…"), style = KettuType.facts, color = colors.faint)
                    }
                    BasicTextField(
                        value = branchFilter,
                        onValueChange = { branchFilter = it },
                        singleLine = true,
                        textStyle = KettuType.facts.copy(color = colors.ink),
                        cursorBrush = SolidColor(colors.control),
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }

            if (loading) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(100.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    CircularProgressIndicator(modifier = Modifier.size(22.dp), strokeWidth = 2.dp, color = colors.control)
                }
            } else {
                LazyColumn(modifier = Modifier.heightIn(max = 260.dp)) {
                    if (localBranches.isNotEmpty()) {
                        item(key = "hdr_local") {
                            Text(
                                text = KettuStrings.t("Local branches"),
                                style = KettuType.tag,
                                color = colors.ink3,
                                modifier = Modifier.padding(vertical = 4.dp),
                            )
                        }
                        items(localBranches, key = { "loc/${it.name}" }) { b ->
                            val picked = choice.base == b.name
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(8.dp))
                                    .clickable { onChange(choice.copy(base = b.name)) }
                                    .padding(horizontal = 8.dp, vertical = 9.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                KettuIconView(icon = KettuIcon.Branch, size = 14.dp, tint = colors.ink2)
                                Text(
                                    text = b.name,
                                    style = KettuType.code,
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f),
                                )
                                if (b.current) {
                                    KettuTag(
                                        text = KettuStrings.t("Current (branch)"),
                                        color = colors.control,
                                        background = colors.controlTint,
                                    )
                                }
                                if (picked) {
                                    KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control)
                                }
                            }
                        }
                    }
                    if (remoteBranches.isNotEmpty()) {
                        item(key = "hdr_remote") {
                            Text(
                                text = KettuStrings.t("Remote branches"),
                                style = KettuType.tag,
                                color = colors.ink3,
                                modifier = Modifier.padding(top = 8.dp, bottom = 4.dp),
                            )
                        }
                        items(remoteBranches, key = { "rem/${it.name}" }) { b ->
                            val picked = choice.base == b.name
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(8.dp))
                                    .clickable { onChange(choice.copy(base = b.name)) }
                                    .padding(horizontal = 8.dp, vertical = 9.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                KettuIconView(icon = KettuIcon.Cloud, size = 14.dp, tint = colors.ink3)
                                Text(
                                    text = b.name,
                                    style = KettuType.code,
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f),
                                )
                                if (picked) {
                                    KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control)
                                }
                            }
                        }
                    }
                }
            }
            Spacer(Modifier.height(8.dp))
        }
    }
}

/** Session options sheet for model, permission mode, reasoning effort, and speed / service-tier settings. */
@Composable
private fun AgentOptionsSheetContent(
    agentId: String?,
    options: List<ConfigOption>,
    isOnline: Boolean,
    loadingOptions: Boolean,
    onPick: (String, ConfigValue) -> Unit,
    onDone: () -> Unit,
) {
    val colors = Palette.colors
    val orderedOptions = remember(options) { orderNewSessionOptionsForSheet(options) }
    val showCodexSpeedNotice = remember(agentId, options, isOnline, loadingOptions) {
        shouldShowCodexSpeedUnavailableNotice(
            agentId = agentId,
            options = options,
            isOnline = isOnline,
            loadingOptions = loadingOptions,
        )
    }
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .navigationBarsPadding()
            .padding(horizontal = 20.dp, vertical = 8.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                text = KettuStrings.t("Session options"),
                style = KettuType.navTitle,
                color = colors.ink,
                modifier = Modifier.weight(1f),
            )
            KettuButton(text = KettuStrings.t("Done"), compact = true, onClick = onDone)
        }
        Spacer(Modifier.height(10.dp))
        LazyColumn(
            modifier = Modifier.heightIn(max = 460.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
            contentPadding = PaddingValues(bottom = 16.dp),
        ) {
            if (loadingOptions) {
                item(key = "__loading_model_options") {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        CircularProgressIndicator(
                            modifier = Modifier.size(13.dp),
                            strokeWidth = 1.8.dp,
                            color = colors.control,
                        )
                        Text(
                            text = KettuStrings.t("Checking options for this model…"),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                }
            }
            items(orderedOptions, key = { it.id }) { opt ->
                if (opt.isBoolean) {
                    val checked = (opt.value as? ConfigValue.Bool)?.value == true
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text(text = opt.name, style = KettuType.rowTitle, color = colors.ink)
                            opt.description?.takeIf { it.isNotBlank() }?.let {
                                Text(text = it, style = KettuType.facts, color = colors.ink3)
                            }
                        }
                        KettuSwitch(
                            checked = checked,
                            onCheckedChange = { onPick(opt.id, ConfigValue.Bool(it)) },
                        )
                    }
                } else if (opt.category == ConfigOption.Category.THOUGHT_LEVEL && opt.isSelect) {
                    val dial = dialStops(opt)
                    val selectedStop = dial.stops.firstOrNull { it.value == dial.shown }
                    val choiceHint = selectedStop?.description?.takeIf { it.isNotBlank() }
                        ?: opt.description?.takeIf { it.isNotBlank() }
                    Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Text(
                                text = opt.name,
                                style = KettuType.section,
                                color = colors.ink3,
                                maxLines = 1,
                            )
                            if (choiceHint != null) {
                                Text(
                                    text = choiceHint,
                                    style = KettuType.tag.copy(fontWeight = FontWeight.Normal),
                                    color = colors.faint,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    textAlign = TextAlign.End,
                                    modifier = Modifier.weight(1f),
                                )
                            }
                        }
                        KettuSegmentedControl(
                            options = dial.stops.map { it.value to it.name },
                            selected = dial.shown.orEmpty(),
                            onSelect = { onPick(opt.id, ConfigValue.Text(it)) },
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                } else if (opt.isModelConfigSelect || opt.isSpeedSelect) {
                    val choices = opt.choices.orEmpty()
                    val currentVal = opt.stringValue.orEmpty()
                    val choiceHint = opt.activeChoice?.description?.takeIf { it.isNotBlank() }
                        ?: opt.description?.takeIf { it.isNotBlank() }
                    Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Text(
                                text = opt.name,
                                style = KettuType.section,
                                color = colors.ink3,
                                maxLines = 1,
                            )
                            if (choiceHint != null) {
                                Text(
                                    text = choiceHint,
                                    style = KettuType.tag.copy(fontWeight = FontWeight.Normal),
                                    color = colors.faint,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    textAlign = TextAlign.End,
                                    modifier = Modifier.weight(1f),
                                )
                            }
                        }
                        KettuSegmentedControl(
                            options = choices.map { it.value to it.name },
                            selected = currentVal,
                            onSelect = { onPick(opt.id, ConfigValue.Text(it)) },
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                } else {
                    val choices = opt.choices.orEmpty()
                    val currentVal = (opt.value as? ConfigValue.Text)?.value
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(text = opt.name, style = KettuType.section, color = colors.ink3)
                        choices.forEach { c ->
                            val selected = c.value == currentVal
                            val rating = if (opt.category == ConfigOption.Category.MODEL) ModelRating.ofRow(c) else null
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(10.dp))
                                    .background(if (selected) colors.controlTint else colors.subtle)
                                    .clickable { onPick(opt.id, ConfigValue.Text(c.value)) }
                                    .padding(horizontal = 12.dp, vertical = 10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(
                                        text = c.name,
                                        style = KettuType.buttonSmall.copy(fontWeight = FontWeight.SemiBold),
                                        color = colors.ink,
                                    )
                                    c.description?.takeIf { it.isNotBlank() }?.let {
                                        Text(
                                            text = it,
                                            style = KettuType.tag,
                                            color = colors.ink3,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                    if (rating != null) {
                                        Spacer(Modifier.height(4.dp))
                                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                            RatingDots(label = KettuStrings.t("Speed"), value = rating.speed)
                                            RatingDots(label = KettuStrings.t("Quality"), value = rating.quality)
                                            RatingDots(label = KettuStrings.t("Cost"), value = rating.cost)
                                        }
                                    }
                                }
                                if (selected) {
                                    KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control)
                                }
                            }
                        }
                    }
                }
            }
            if (showCodexSpeedNotice) {
                item(key = "__codex_speed_unavailable") {
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text(
                            text = KettuStrings.t("Speed"),
                            style = KettuType.section,
                            color = colors.ink3,
                        )
                        Text(
                            text = KettuStrings.t(
                                "Not available for this model. Switch to a Codex model that supports speed tiers, or update Tutti on your computer.",
                            ),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun RatingDots(label: String, value: Int) {
    val colors = Palette.colors
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(3.dp)) {
        Text(text = label, style = KettuType.tag, color = colors.ink3)
        for (i in 1..5) {
            Box(
                modifier = Modifier
                    .size(4.5.dp)
                    .clip(CircleShape)
                    .background(if (i <= value) colors.ink2 else colors.line),
            )
        }
    }
}

/** 温和 GitHub Star 邀请卡片（可一键加星或永久收起）。 */
@Composable
private fun GitHubStarPromptCard(
    starring: Boolean,
    canStarViaGh: Boolean,
    onStar: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    KettuCard(modifier = Modifier.fillMaxWidth()) {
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
                Text(
                    text = KettuStrings.t("Enjoying Kettu?"),
                    style = KettuType.rowTitle,
                    color = colors.ink,
                )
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
