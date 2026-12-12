package cn.sparkon.tutti.ui.changes

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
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
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuColors
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuSectionHeader
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.LinkConfirmationDialog
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.files.GitStatusBadge
import cn.sparkon.tutti.ui.files.highlightSingleLine
import cn.sparkon.tutti.ui.main.SecondaryTopBar
import sh.kettu.kit.client.currentPullRequest
import sh.kettu.kit.client.fileDiff
import sh.kettu.kit.client.gitBranches
import sh.kettu.kit.client.gitChanges
import sh.kettu.kit.client.gitCommit
import sh.kettu.kit.client.gitCommitChanges
import sh.kettu.kit.client.gitCommitMessage
import sh.kettu.kit.client.gitCreatePullRequest
import sh.kettu.kit.client.gitDiscard
import sh.kettu.kit.client.gitFetch
import sh.kettu.kit.client.gitPublishBranch
import sh.kettu.kit.client.gitPull
import sh.kettu.kit.client.gitPullRequestDraft
import sh.kettu.kit.client.gitPush
import sh.kettu.kit.client.gitStatus
import sh.kettu.kit.client.gitSwitchBranch
import sh.kettu.kit.client.gitTools
import sh.kettu.kit.client.gitUnwatch
import sh.kettu.kit.highlight.CodeLanguage
import sh.kettu.kit.model.BranchList
import sh.kettu.kit.model.ChangeStatus
import sh.kettu.kit.model.ChangedFile
import sh.kettu.kit.model.CommitDetails
import sh.kettu.kit.model.CommitSummary
import sh.kettu.kit.model.DiffLine
import sh.kettu.kit.model.FileDiff
import sh.kettu.kit.model.FilePath
import sh.kettu.kit.model.GitEvent
import sh.kettu.kit.model.GitJourneyStep
import sh.kettu.kit.model.GitStatus
import sh.kettu.kit.model.GitSyncKind
import sh.kettu.kit.model.GitTools
import sh.kettu.kit.model.LineDiff
import sh.kettu.kit.model.PullRequest
import sh.kettu.kit.model.journey
import sh.kettu.kit.model.pushTarget
import sh.kettu.kit.model.pushesToDefault
import sh.kettu.kit.model.syncPlan
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.UUID

// ============================================================================
// Git 变更面板与紧凑红绿代码差异查看器（1:1 复刻 iOS ChangesPage / DiffPage）
// ============================================================================

/** 在 ChangesPanelScreen 与 DiffViewerScreen 间共享的勾选（暂存纳入本次提交）状态池。 */
internal object ChangesStageSelection {
    private val selectedByProject = mutableStateMapOf<String, Set<String>>()
    private val initializedProjects = HashSet<String>()

    fun key(hostId: String, projectPath: String): String = "$hostId\u0000$projectPath"

    fun syncWithFiles(hostId: String, projectPath: String, paths: List<String>): Set<String> {
        val k = key(hostId, projectPath)
        val valid = paths.toSet()
        val current = if (k !in initializedProjects) {
            initializedProjects.add(k)
            valid
        } else {
            (selectedByProject[k] ?: emptySet()).intersect(valid)
        }
        selectedByProject[k] = current
        return current
    }

    fun isStaged(hostId: String, projectPath: String, filePath: String): Boolean =
        filePath in (selectedByProject[key(hostId, projectPath)] ?: emptySet())

    fun setStaged(hostId: String, projectPath: String, filePath: String, staged: Boolean) {
        val k = key(hostId, projectPath)
        initializedProjects.add(k)
        val cur = selectedByProject[k] ?: emptySet()
        selectedByProject[k] = if (staged) cur + filePath else cur - filePath
    }

    fun setAll(hostId: String, projectPath: String, paths: Set<String>) {
        val k = key(hostId, projectPath)
        initializedProjects.add(k)
        selectedByProject[k] = paths
    }

    fun get(hostId: String, projectPath: String): Set<String> =
        selectedByProject[key(hostId, projectPath)] ?: emptySet()
}

/**
 * 项目 Git 变更面板。
 *
 * 包含分支胶囊与切换/新建 Sheet、5 步 Git 进度线（`GitSteps`）、Staged / Unstaged / Untracked 变更清单、
 * 内嵌提交说明与 AI 自动起草、Commit / Push / Pull / Create PR 操作、关联 PR 卡片与近期提交历史树。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ChangesPanelScreen(
    app: AppModel,
    host: HostModel,
    projectPath: String,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val watcherId = remember { UUID.randomUUID().toString() }

    var status by remember(host.id, projectPath) { mutableStateOf<GitStatus?>(null) }
    var changes by remember(host.id, projectPath) { mutableStateOf<List<ChangedFile>>(emptyList()) }
    var branches by remember(host.id, projectPath) { mutableStateOf<BranchList?>(null) }
    var tools by remember(host.id, projectPath) { mutableStateOf<GitTools?>(null) }
    var pullRequest by remember(host.id, projectPath) { mutableStateOf<PullRequest?>(null) }

    var loading by remember(host.id, projectPath) { mutableStateOf(true) }
    var loadError by remember(host.id, projectPath) { mutableStateOf<String?>(null) }
    var busyAction by remember { mutableStateOf<String?>(null) }
    var actionError by remember { mutableStateOf<String?>(null) }

    var commitMessage by remember(host.id, projectPath) { mutableStateOf("") }
    var draftingMessage by remember { mutableStateOf(false) }

    var showBranchSheet by remember { mutableStateOf(false) }
    var showCreatePrSheet by remember { mutableStateOf(false) }
    var showPushDefaultConfirm by remember { mutableStateOf(false) }
    var discardTarget by remember { mutableStateOf<ChangedFile?>(null) }
    var pendingExternalUrl by remember { mutableStateOf<String?>(null) }

    // 近期提交树展开详情缓存
    val commitDetailsMap = remember { mutableStateMapOf<String, CommitDetails>() }
    var expandedCommitOid by remember { mutableStateOf<String?>(null) }

    suspend fun loadAll(silent: Boolean = false) {
        if (!silent && status == null) loading = true
        loadError = null
        runCatching {
            val st = host.client.gitStatus(projectPath, watcher = watcherId)
            status = st
            if (st.repo != null) {
                val ch = runCatching { host.client.gitChanges(projectPath) }.getOrDefault(emptyList())
                changes = ch
                ChangesStageSelection.syncWithFiles(host.id, projectPath, ch.map { it.path })
                branches = runCatching { host.client.gitBranches(projectPath) }.getOrNull()
                tools = runCatching { host.client.gitTools() }.getOrNull()
                pullRequest = runCatching { host.client.currentPullRequest(projectPath) }.getOrNull()
            } else {
                changes = emptyList()
                pullRequest = null
            }
        }.onFailure { err ->
            if (status == null) loadError = err.message ?: KettuStrings.t("Couldn't load the changes")
        }
        loading = false
    }

    LaunchedEffect(host.id, projectPath) {
        loadAll()
    }

    // 实时监听主机推送的 git.changed 与 git.pr 事件
    LaunchedEffect(host.id, projectPath) {
        host.channel.events.collect { raw ->
            val ev = GitEvent.fromJson(raw.payload) ?: return@collect
            if (ev.projectPath != projectPath) return@collect
            when (ev) {
                is GitEvent.Changed -> {
                    status = ev.status
                    val ch = runCatching { host.client.gitChanges(projectPath) }.getOrDefault(changes)
                    changes = ch
                    ChangesStageSelection.syncWithFiles(host.id, projectPath, ch.map { it.path })
                }
                is GitEvent.PullRequestUpdated -> {
                    pullRequest = ev.pr
                }
            }
        }
    }

    DisposableEffect(host.id, projectPath) {
        onDispose {
            scope.launch { runCatching { host.client.gitUnwatch(projectPath, watcherId) } }
        }
    }

    fun performGitAction(label: String, successToast: String? = null, block: suspend () -> GitStatus?) {
        if (busyAction != null) return
        busyAction = label
        scope.launch {
            runCatching {
                val updated = block()
                if (updated != null) status = updated
                loadAll(silent = true)
                if (!successToast.isNullOrBlank()) app.showToast(successToast)
            }.onFailure { err ->
                actionError = err.message ?: KettuStrings.t("Couldn't do that")
            }
            busyAction = null
        }
    }

    val currentStatus = status
    val stagedSet = ChangesStageSelection.get(host.id, projectPath)
    val stagedFiles = remember(changes, stagedSet) { changes.filter { it.path in stagedSet } }
    val unstagedTracked = remember(changes, stagedSet) {
        changes.filter { it.path !in stagedSet && it.status != ChangeStatus.UNTRACKED }
    }
    val untrackedFiles = remember(changes, stagedSet) {
        changes.filter { it.path !in stagedSet && it.status == ChangeStatus.UNTRACKED }
    }
    val projectName = remember(projectPath) { projectPath.substringAfterLast('/').ifBlank { projectPath } }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding()
            .imePadding(),
    ) {
        SecondaryTopBar(
            title = KettuStrings.t("Changes"),
            subtitle = projectName,
            onBack = onBack,
            trailing = {
                Box(
                    modifier = Modifier
                        .size(36.dp)
                        .clip(CircleShape)
                        .background(colors.card)
                        .border(0.5.dp, colors.line, CircleShape)
                        .clickable(enabled = busyAction == null) {
                            performGitAction("fetch", KettuStrings.t("Fetched")) {
                                host.client.gitFetch(projectPath)
                            }
                        },
                    contentAlignment = Alignment.Center,
                ) {
                    if (busyAction == "fetch") {
                        CircularProgressIndicator(modifier = Modifier.size(15.dp), strokeWidth = 2.dp, color = colors.control)
                    } else {
                        KettuIconView(icon = KettuIcon.Refresh, size = 16.dp, tint = colors.ink)
                    }
                }
            },
        )

        when {
            loading && currentStatus == null -> {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = colors.control)
                }
            }
            loadError != null && currentStatus == null -> {
                Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        KettuIconView(icon = KettuIcon.Alert, size = 32.dp, tint = colors.faint)
                        SelectionContainer {
                            Column(
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Text(text = KettuStrings.t("Couldn't load the changes"), style = KettuType.navTitle, color = colors.ink)
                                Text(text = loadError.orEmpty(), style = KettuType.facts, color = colors.ink3)
                            }
                        }
                        KettuButton(text = KettuStrings.t("Try again"), compact = true, onClick = { scope.launch { loadAll() } })
                    }
                }
            }
            currentStatus?.repo == null -> {
                Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Column(
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            KettuIconView(icon = KettuIcon.Branch, size = 30.dp, tint = colors.faint)
                            Text(text = KettuStrings.t("Not a Git repository"), style = KettuType.navTitle, color = colors.ink)
                            Text(
                                text = KettuStrings.t("Initialize Git in the terminal or ask an agent to run git init."),
                                style = KettuType.facts,
                                color = colors.ink3,
                                textAlign = TextAlign.Center,
                            )
                        }
                    }
                }
            }
            else -> {
                val syncPlan = remember(currentStatus, tools) { currentStatus.syncPlan(tools?.gh?.state) }
                val journeySteps = remember(currentStatus, pullRequest, tools) {
                    currentStatus.journey(pullRequest, tools?.gh?.state)
                }

                LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(horizontal = 16.dp, vertical = 12.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    // 1. 分支胶囊 + 5 步 Git 进度线卡片
                    item(key = "branch_card") {
                        KettuCard(modifier = Modifier.fillMaxWidth()) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                // 分支胶囊（点击弹出切换/新建分支面板）
                                Row(
                                    modifier = Modifier
                                        .clip(RoundedCornerShape(999.dp))
                                        .background(colors.subtle)
                                        .border(0.5.dp, colors.line, RoundedCornerShape(999.dp))
                                        .clickable { showBranchSheet = true }
                                        .padding(horizontal = 11.dp, vertical = 6.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    KettuIconView(icon = KettuIcon.Branch, size = 14.dp, tint = colors.control)
                                    Text(
                                        text = currentStatus.head.branch
                                            ?: currentStatus.head.oid?.take(7)
                                            ?: KettuStrings.t("Detached HEAD"),
                                        style = KettuType.buttonSmall,
                                        color = colors.ink,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    KettuIconView(icon = KettuIcon.ChevronDown, size = 13.dp, tint = colors.ink3)
                                }

                                val ahead = currentStatus.upstream?.ahead ?: 0
                                val behind = currentStatus.upstream?.behind ?: 0
                                if (ahead > 0) {
                                    KettuTag(text = "↑$ahead", color = colors.control, background = colors.controlTint)
                                }
                                if (behind > 0) {
                                    KettuTag(text = "↓$behind", color = colors.warning, background = colors.warningTint)
                                }
                                Spacer(Modifier.weight(1f))
                            }

                            Spacer(Modifier.height(14.dp))
                            GitJourneyStrip(steps = journeySteps)

                            // 同步操作行：Pull / Push / Create PR
                            Spacer(Modifier.height(14.dp))
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                val pullLabel = if (syncPlan.pull.count > 0) {
                                    "${KettuStrings.t("Pull")} (${syncPlan.pull.count})"
                                } else {
                                    KettuStrings.t("Pull")
                                }
                                KettuButton(
                                    text = pullLabel,
                                    icon = KettuIcon.Download,
                                    style = if (syncPlan.pull.next) KettuButtonStyle.Primary else KettuButtonStyle.Subtle,
                                    compact = true,
                                    enabled = syncPlan.pull.enabled && busyAction == null,
                                    onClick = {
                                        performGitAction("pull", KettuStrings.t("Pulled")) {
                                            host.client.gitPull(projectPath)
                                        }
                                    },
                                    modifier = Modifier.weight(1f),
                                )

                                val pushLabel = when (syncPlan.push.kind) {
                                    GitSyncKind.PUBLISH_BRANCH -> KettuStrings.t("Publish")
                                    else -> if (syncPlan.push.count > 0) {
                                        "${KettuStrings.t("Push")} (${syncPlan.push.count})"
                                    } else {
                                        KettuStrings.t("Push")
                                    }
                                }
                                KettuButton(
                                    text = pushLabel,
                                    icon = KettuIcon.Upload,
                                    style = if (syncPlan.push.next) KettuButtonStyle.Primary else KettuButtonStyle.Subtle,
                                    compact = true,
                                    enabled = syncPlan.push.enabled && busyAction == null,
                                    onClick = {
                                        if (currentStatus.pushesToDefault(syncPlan.push.kind)) {
                                            showPushDefaultConfirm = true
                                        } else {
                                            val target = currentStatus.pushTarget
                                            if (syncPlan.push.kind == GitSyncKind.PUBLISH_BRANCH && target?.remote != null) {
                                                performGitAction("push", KettuStrings.t("Branch published")) {
                                                    host.client.gitPublishBranch(projectPath, target.remote!!)
                                                }
                                            } else if (target?.remote != null && target.branch != null) {
                                                performGitAction("push", KettuStrings.t("Pushed")) {
                                                    host.client.gitPush(projectPath, target.remote!!, target.branch!!)
                                                }
                                            }
                                        }
                                    },
                                    modifier = Modifier.weight(1f),
                                )

                                if (pullRequest == null && currentStatus.remote?.github != null &&
                                    currentStatus.head.branch != null &&
                                    currentStatus.head.branch != currentStatus.defaultBranch
                                ) {
                                    KettuButton(
                                        text = KettuStrings.t("PR"),
                                        icon = KettuIcon.Pr,
                                        style = KettuButtonStyle.Subtle,
                                        compact = true,
                                        enabled = busyAction == null,
                                        onClick = { showCreatePrSheet = true },
                                    )
                                }
                            }
                        }
                    }

                    // 2. 内嵌提交卡片（有未提交变更时展示）
                    if (changes.isNotEmpty()) {
                        item(key = "commit_box") {
                            KettuCard(modifier = Modifier.fillMaxWidth()) {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    Text(
                                        text = KettuStrings.t("Commit message"),
                                        style = KettuType.section,
                                        color = colors.ink3,
                                        modifier = Modifier.weight(1f),
                                    )
                                    // AI 自动起草提交说明按钮
                                    Row(
                                        modifier = Modifier
                                            .clip(RoundedCornerShape(999.dp))
                                            .background(colors.violetTint)
                                            .clickable(enabled = !draftingMessage && stagedFiles.isNotEmpty()) {
                                                draftingMessage = true
                                                scope.launch {
                                                    val paths = stagedFiles.map { it.path }
                                                    val generated = runCatching {
                                                        host.client.gitCommitMessage(projectPath, paths)
                                                    }.getOrElse {
                                                        fallbackDraftCommitMessage(stagedFiles)
                                                    }
                                                    if (generated.isNotBlank()) commitMessage = generated
                                                    draftingMessage = false
                                                }
                                            }
                                            .padding(horizontal = 9.dp, vertical = 4.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                                    ) {
                                        KettuIconView(icon = KettuIcon.Sparkles, size = 13.dp, tint = colors.violet)
                                        Text(
                                            text = if (draftingMessage) KettuStrings.t("Drafting…") else KettuStrings.t("Draft with AI"),
                                            style = KettuType.tag,
                                            color = colors.violet,
                                        )
                                    }
                                }

                                Spacer(Modifier.height(8.dp))
                                Box(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(10.dp))
                                        .background(colors.subtle)
                                        .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                                        .padding(10.dp),
                                ) {
                                    if (commitMessage.isEmpty()) {
                                        Text(
                                            text = KettuStrings.t("Summarize your changes…"),
                                            style = KettuType.body,
                                            color = colors.faint,
                                        )
                                    }
                                    BasicTextField(
                                        value = commitMessage,
                                        onValueChange = { commitMessage = it },
                                        textStyle = KettuType.body.copy(color = colors.ink),
                                        cursorBrush = SolidColor(colors.control),
                                        minLines = 2,
                                        maxLines = 5,
                                        modifier = Modifier.fillMaxWidth(),
                                    )
                                }

                                Spacer(Modifier.height(10.dp))
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    val canCommit = commitMessage.isNotBlank() && stagedFiles.isNotEmpty() && busyAction == null
                                    KettuButton(
                                        text = KettuStrings.tf("Commit (%lld)", stagedFiles.size),
                                        icon = KettuIcon.Commit,
                                        style = KettuButtonStyle.Primary,
                                        compact = true,
                                        enabled = canCommit,
                                        onClick = {
                                            val msg = commitMessage.trim()
                                            val paths = stagedFiles.map { it.path }
                                            performGitAction("commit", KettuStrings.t("Committed")) {
                                                val res = host.client.gitCommitChanges(projectPath, msg, paths)
                                                commitMessage = ""
                                                res
                                            }
                                        },
                                        modifier = Modifier.weight(1f),
                                    )
                                    val target = currentStatus.pushTarget
                                    if (target?.remote != null && target.branch != null) {
                                        KettuButton(
                                            text = KettuStrings.t("Commit & Push"),
                                            icon = KettuIcon.Upload,
                                            style = KettuButtonStyle.Subtle,
                                            compact = true,
                                            enabled = canCommit,
                                            onClick = {
                                                val msg = commitMessage.trim()
                                                val paths = stagedFiles.map { it.path }
                                                performGitAction("commitPush", KettuStrings.t("Committed and pushed")) {
                                                    host.client.gitCommitChanges(projectPath, msg, paths)
                                                    commitMessage = ""
                                                    if (target.setUpstream == true) {
                                                        host.client.gitPublishBranch(projectPath, target.remote!!)
                                                    } else {
                                                        host.client.gitPush(projectPath, target.remote!!, target.branch!!)
                                                    }
                                                }
                                            },
                                        )
                                    }
                                }
                            }
                        }
                    }

                    // 3. Staged / Unstaged / Untracked 变更清单
                    if (stagedFiles.isNotEmpty()) {
                        item(key = "staged_header") {
                            KettuSectionHeader(
                                title = KettuStrings.t("Staged"),
                                count = stagedFiles.size,
                                modifier = Modifier.padding(horizontal = 0.dp),
                                trailing = {
                                    Text(
                                        text = KettuStrings.t("Unstage all"),
                                        style = KettuType.tag,
                                        color = colors.control,
                                        modifier = Modifier.clickable {
                                            ChangesStageSelection.setAll(host.id, projectPath, emptySet())
                                        },
                                    )
                                },
                            )
                        }
                        item(key = "staged_card") {
                            ChangedFilesGroupCard(
                                files = stagedFiles,
                                staged = true,
                                onToggleStage = { f ->
                                    ChangesStageSelection.setStaged(host.id, projectPath, f.path, false)
                                },
                                onOpenDiff = { f ->
                                    onNavigate(AppRoute.DiffViewer(host.id, projectPath, f.path))
                                },
                                onDiscard = { f -> discardTarget = f },
                            )
                        }
                    }

                    if (unstagedTracked.isNotEmpty()) {
                        item(key = "unstaged_header") {
                            KettuSectionHeader(
                                title = KettuStrings.t("Unstaged"),
                                count = unstagedTracked.size,
                                modifier = Modifier.padding(horizontal = 0.dp),
                                trailing = {
                                    Text(
                                        text = KettuStrings.t("Stage all"),
                                        style = KettuType.tag,
                                        color = colors.control,
                                        modifier = Modifier.clickable {
                                            ChangesStageSelection.setAll(host.id, projectPath, changes.map { it.path }.toSet())
                                        },
                                    )
                                },
                            )
                        }
                        item(key = "unstaged_card") {
                            ChangedFilesGroupCard(
                                files = unstagedTracked,
                                staged = false,
                                onToggleStage = { f ->
                                    ChangesStageSelection.setStaged(host.id, projectPath, f.path, true)
                                },
                                onOpenDiff = { f ->
                                    onNavigate(AppRoute.DiffViewer(host.id, projectPath, f.path))
                                },
                                onDiscard = { f -> discardTarget = f },
                            )
                        }
                    }

                    if (untrackedFiles.isNotEmpty()) {
                        item(key = "untracked_header") {
                            KettuSectionHeader(
                                title = KettuStrings.t("Untracked"),
                                count = untrackedFiles.size,
                                modifier = Modifier.padding(horizontal = 0.dp),
                            )
                        }
                        item(key = "untracked_card") {
                            ChangedFilesGroupCard(
                                files = untrackedFiles,
                                staged = false,
                                onToggleStage = { f ->
                                    ChangesStageSelection.setStaged(host.id, projectPath, f.path, true)
                                },
                                onOpenDiff = { f ->
                                    onNavigate(AppRoute.DiffViewer(host.id, projectPath, f.path))
                                },
                                onDiscard = { f -> discardTarget = f },
                            )
                        }
                    }

                    if (changes.isEmpty()) {
                        item(key = "clean_tree") {
                            KettuCard(modifier = Modifier.fillMaxWidth()) {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    KettuIconView(icon = KettuIcon.CheckCircle, size = 18.dp, tint = colors.ok)
                                    Text(
                                        text = KettuStrings.t("Working tree is clean"),
                                        style = KettuType.body,
                                        color = colors.ink2,
                                    )
                                }
                            }
                        }
                    }

                    // 4. 关联 Pull Request 卡片
                    val pr = pullRequest
                    if (pr != null) {
                        item(key = "pr_header") {
                            KettuSectionHeader(
                                title = KettuStrings.t("Pull request"),
                                modifier = Modifier.padding(horizontal = 0.dp),
                            )
                        }
                        item(key = "pr_card") {
                            PullRequestCard(
                                pr = pr,
                                onOpenUrl = { url -> pendingExternalUrl = url },
                            )
                        }
                    }

                    // 5. 近期提交历史树
                    if (currentStatus.commits.isNotEmpty()) {
                        item(key = "commits_header") {
                            KettuSectionHeader(
                                title = KettuStrings.t("Commits"),
                                count = currentStatus.commits.size,
                                modifier = Modifier.padding(horizontal = 0.dp),
                            )
                        }
                        item(key = "commits_card") {
                            KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(vertical = 8.dp)) {
                                currentStatus.commits.forEachIndexed { idx, commit ->
                                    val expanded = expandedCommitOid == commit.oid
                                    val details = commitDetailsMap[commit.oid]
                                    CommitTreeRow(
                                        commit = commit,
                                        isFirst = idx == 0,
                                        isLast = idx == currentStatus.commits.lastIndex,
                                        expanded = expanded,
                                        details = details,
                                        onClick = {
                                            if (expanded) {
                                                expandedCommitOid = null
                                            } else {
                                                expandedCommitOid = commit.oid
                                                if (details == null) {
                                                    scope.launch {
                                                        runCatching { host.client.gitCommit(projectPath, commit.oid) }
                                                            .onSuccess { commitDetailsMap[commit.oid] = it }
                                                    }
                                                }
                                            }
                                        },
                                        onOpenFile = { path ->
                                            onNavigate(AppRoute.FileViewer(host.id, projectPath, path))
                                        },
                                    )
                                }
                            }
                        }
                    }

                    item { Spacer(Modifier.height(16.dp)) }
                }
            }
        }
    }

    // 分支切换与新建底部面板
    if (showBranchSheet && currentStatus != null) {
        ModalBottomSheet(
            onDismissRequest = { showBranchSheet = false },
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            containerColor = colors.card,
        ) {
            BranchSwitchSheet(
                currentBranch = currentStatus.head.branch,
                branches = branches,
                busy = busyAction != null,
                onSwitch = { name, create ->
                    showBranchSheet = false
                    performGitAction(
                        label = "switch",
                        successToast = if (create) KettuStrings.tf("Created %@", name) else KettuStrings.tf("Switched to %@", name),
                    ) {
                        host.client.gitSwitchBranch(projectPath, name, create)
                    }
                },
            )
        }
    }

    // 创建 Pull Request 底部面板
    if (showCreatePrSheet && currentStatus != null) {
        ModalBottomSheet(
            onDismissRequest = { showCreatePrSheet = false },
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            containerColor = colors.card,
        ) {
            CreatePullRequestSheet(
                host = host,
                projectPath = projectPath,
                defaultBase = currentStatus.defaultBranch ?: "main",
                headBranch = currentStatus.head.branch.orEmpty(),
                onCreated = { createdPr ->
                    pullRequest = createdPr
                    showCreatePrSheet = false
                    app.showToast(KettuStrings.tf("Created PR #%lld", createdPr.number))
                    scope.launch { loadAll(silent = true) }
                },
                onError = { err -> actionError = err },
            )
        }
    }

    // 推送到默认分支确认弹窗
    if (showPushDefaultConfirm && currentStatus != null) {
        AlertDialog(
            onDismissRequest = { showPushDefaultConfirm = false },
            containerColor = colors.card,
            title = {
                Text(
                    text = KettuStrings.tf("Push to %@?", currentStatus.head.branch.orEmpty()),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
            },
            text = {
                Text(
                    text = KettuStrings.t("This is the repository's default branch. The commits go straight to it on the remote."),
                    style = KettuType.body,
                    color = colors.ink2,
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        showPushDefaultConfirm = false
                        val target = currentStatus.pushTarget
                        if (target?.remote != null && target.branch != null) {
                            performGitAction("push", KettuStrings.t("Pushed")) {
                                host.client.gitPush(projectPath, target.remote!!, target.branch!!)
                            }
                        }
                    },
                ) {
                    Text(KettuStrings.t("Push"), color = colors.control)
                }
            },
            dismissButton = {
                TextButton(onClick = { showPushDefaultConfirm = false }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }

    // 丢弃变更确认弹窗
    if (discardTarget != null) {
        val targetFile = discardTarget!!
        AlertDialog(
            onDismissRequest = { discardTarget = null },
            containerColor = colors.card,
            title = {
                Text(
                    text = KettuStrings.tf("Discard the changes to %@?", FilePath.name(targetFile.path)),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
            },
            text = {
                Text(
                    text = KettuStrings.t("The files go back to how the last commit has them, or are deleted if they are new. This can’t be undone."),
                    style = KettuType.body,
                    color = colors.ink2,
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        discardTarget = null
                        performGitAction("discard", KettuStrings.t("Changes discarded")) {
                            host.client.gitDiscard(projectPath, listOf(targetFile.path))
                        }
                    },
                ) {
                    Text(KettuStrings.t("Discard"), color = colors.dangerStrong)
                }
            },
            dismissButton = {
                TextButton(onClick = { discardTarget = null }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }

    if (actionError != null) {
        AlertDialog(
            onDismissRequest = { actionError = null },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Couldn't do that"), style = KettuType.navTitle, color = colors.ink) },
            text = { Text(actionError.orEmpty(), style = KettuType.body, color = colors.ink2) },
            confirmButton = {
                TextButton(onClick = { actionError = null }) {
                    Text(KettuStrings.t("OK"), color = colors.control)
                }
            },
        )
    }

    if (pendingExternalUrl != null) {
        val url = pendingExternalUrl!!
        LinkConfirmationDialog(
            url = url,
            onConfirm = {
                pendingExternalUrl = null
                runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) }
            },
            onDismiss = { pendingExternalUrl = null },
        )
    }
}

// ============================================================================
// 紧凑红绿高亮代码差异查看器（DiffViewerScreen）
// ============================================================================

private enum class DiffViewMode { Hunks, Full }

/**
 * 单文件代码差异查看器。
 *
 * 读取该文件新旧内容并由 `LineDiff.compute` 计算精确行级 Diff，
 * 渲染紧凑红绿高亮行号（旧行号 / 新行号 / `+` / `-`）可横向滚动差异视图，并支持一键 Stage / Unstage。
 */
@Composable
fun DiffViewerScreen(
    app: AppModel,
    host: HostModel,
    projectPath: String,
    filePath: String,
    onBack: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()

    var fileDiff by remember(host.id, projectPath, filePath) { mutableStateOf<FileDiff?>(null) }
    var lineDiff by remember(host.id, projectPath, filePath) { mutableStateOf<LineDiff?>(null) }
    var loading by remember(host.id, projectPath, filePath) { mutableStateOf(true) }
    var errorText by remember(host.id, projectPath, filePath) { mutableStateOf<String?>(null) }
    var viewMode by remember { mutableStateOf(DiffViewMode.Hunks) }
    val expandedGaps = remember(filePath) { mutableStateMapOf<Int, Boolean>() }

    var isStaged by remember(host.id, projectPath, filePath) {
        mutableStateOf(ChangesStageSelection.isStaged(host.id, projectPath, filePath))
    }

    suspend fun loadDiff() {
        loading = true
        errorText = null
        runCatching {
            val raw = host.client.fileDiff(projectPath, filePath, oldPath = null)
            fileDiff = raw
            if (!raw.binary && !raw.tooLarge) {
                lineDiff = withContext(Dispatchers.Default) {
                    LineDiff.compute(raw.oldText, raw.newText, context = 3)
                }
            }
        }.onFailure { err ->
            errorText = err.message ?: KettuStrings.t("Couldn't load diff")
        }
        loading = false
    }

    LaunchedEffect(host.id, projectPath, filePath) {
        loadDiff()
    }

    val language = remember(filePath) { CodeLanguage.fromPath(filePath) }
    val diff = lineDiff

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app)
            .navigationBarsPadding(),
    ) {
        SecondaryTopBar(
            title = FilePath.name(filePath),
            subtitle = FilePath.folder(filePath).ifEmpty { projectPath.substringAfterLast('/') },
            onBack = onBack,
            trailing = {
                Text(
                    text = if (isStaged) KettuStrings.t("Unstage") else KettuStrings.t("Stage"),
                    style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                    color = if (isStaged) colors.ink else colors.primaryInk,
                    modifier = Modifier
                        .clip(RoundedCornerShape(999.dp))
                        .background(if (isStaged) colors.subtle else colors.primaryBg)
                        .clickable {
                            isStaged = !isStaged
                            ChangesStageSelection.setStaged(host.id, projectPath, filePath, isStaged)
                            app.showToast(if (isStaged) KettuStrings.t("Staged for commit") else KettuStrings.t("Unstaged"))
                        }
                        .padding(horizontal = 10.dp, vertical = 6.dp),
                )
            },
        )

        // 统计行与 Hunks / Full 切换
        if (diff != null) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.subtle)
                    .padding(horizontal = 14.dp, vertical = 7.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(
                    text = "+${diff.insertions}",
                    style = KettuType.code.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.added,
                )
                Text(
                    text = "-${diff.deletions}",
                    style = KettuType.code.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.removed,
                )
                Spacer(Modifier.weight(1f))
                KettuSegmentedControl(
                    options = listOf(
                        DiffViewMode.Hunks to KettuStrings.t("Changes"),
                        DiffViewMode.Full to KettuStrings.t("Full"),
                    ),
                    selected = viewMode,
                    onSelect = { viewMode = it },
                    modifier = Modifier.width(156.dp),
                )
            }
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
        }

        when {
            loading -> {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = colors.control)
                }
            }
            errorText != null -> {
                Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        SelectionContainer {
                            Text(text = errorText.orEmpty(), style = KettuType.body, color = colors.dangerStrong)
                        }
                        KettuButton(text = KettuStrings.t("Try again"), compact = true, onClick = { scope.launch { loadDiff() } })
                    }
                }
            }
            fileDiff?.binary == true -> {
                Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                    Text(text = KettuStrings.t("Binary file changed"), style = KettuType.body, color = colors.ink3)
                }
            }
            fileDiff?.tooLarge == true -> {
                Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                    Text(text = KettuStrings.t("Diff is too large to display"), style = KettuType.body, color = colors.ink3)
                }
            }
            diff == null || diff.lines.isEmpty() -> {
                Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                    Text(text = KettuStrings.t("No differences"), style = KettuType.body, color = colors.ink3)
                }
            }
            else -> {
                val hScroll = rememberScrollState()
                val gutterW = remember(diff.lines.size) {
                    diff.lines.size.coerceAtLeast(1).toString().length.coerceAtLeast(3)
                }
                SelectionContainer {
                    LazyColumn(
                        modifier = Modifier
                            .fillMaxSize()
                            .background(colors.codeBlock)
                            .horizontalScroll(hScroll),
                        contentPadding = PaddingValues(vertical = 8.dp),
                    ) {
                        if (viewMode == DiffViewMode.Full || diff.hunks.isEmpty()) {
                            items(diff.lines.size, key = { it }) { i ->
                                DiffCodeLineRow(
                                    line = diff.lines[i],
                                    gutterDigits = gutterW,
                                    language = language,
                                )
                            }
                        } else {
                            diff.hunks.forEachIndexed { hunkIdx, hunk ->
                                val gap = diff.gapBefore(hunkIdx)
                                if (!gap.isEmpty()) {
                                    if (expandedGaps[hunkIdx] == true) {
                                        items(gap.toList(), key = { "gap_${hunkIdx}_$it" }) { idx ->
                                            DiffCodeLineRow(diff.lines[idx], gutterW, language)
                                        }
                                    } else {
                                        item(key = "gap_btn_$hunkIdx") {
                                            DiffGapRow(
                                                hiddenCount = gap.last - gap.first + 1,
                                                header = hunk.header,
                                                onExpand = { expandedGaps[hunkIdx] = true },
                                            )
                                        }
                                    }
                                } else {
                                    item(key = "hunk_hdr_$hunkIdx") {
                                        DiffHunkHeaderRow(header = hunk.header)
                                    }
                                }
                                items(hunk.range.toList(), key = { "hunk_${hunkIdx}_$it" }) { idx ->
                                    DiffCodeLineRow(diff.lines[idx], gutterW, language)
                                }
                            }
                            val tailGap = diff.trailingGap
                            if (!tailGap.isEmpty()) {
                                if (expandedGaps[-1] == true) {
                                    items(tailGap.toList(), key = { "tail_$it" }) { idx ->
                                        DiffCodeLineRow(diff.lines[idx], gutterW, language)
                                    }
                                } else {
                                    item(key = "tail_gap_btn") {
                                        DiffGapRow(
                                            hiddenCount = tailGap.last - tailGap.first + 1,
                                            header = null,
                                            onExpand = { expandedGaps[-1] = true },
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

@Composable
private fun DiffHunkHeaderRow(header: String) {
    val colors = Palette.colors
    Text(
        text = header,
        style = KettuType.code,
        color = colors.control,
        modifier = Modifier
            .fillMaxWidth()
            .background(colors.controlTint)
            .padding(horizontal = 12.dp, vertical = 4.dp),
    )
}

@Composable
private fun DiffGapRow(hiddenCount: Int, header: String?, onExpand: () -> Unit) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(colors.subtle)
            .clickable(onClick = onExpand)
            .padding(horizontal = 12.dp, vertical = 5.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        KettuIconView(icon = KettuIcon.UnfoldMore, size = 14.dp, tint = colors.control)
        Text(
            text = KettuStrings.tf("Show %lld hidden lines", hiddenCount),
            style = KettuType.tag,
            color = colors.control,
        )
        if (!header.isNullOrBlank()) {
            Text(text = header, style = KettuType.tag, color = colors.ink3)
        }
    }
}

@Composable
private fun DiffCodeLineRow(
    line: DiffLine,
    gutterDigits: Int,
    language: CodeLanguage?,
) {
    val colors = Palette.colors
    val rowBg = when (line.kind) {
        DiffLine.Kind.ADDED -> colors.diffAdd
        DiffLine.Kind.REMOVED -> colors.diffDel
        DiffLine.Kind.CONTEXT -> Color.Transparent
    }
    val sign = when (line.kind) {
        DiffLine.Kind.ADDED -> "+"
        DiffLine.Kind.REMOVED -> "-"
        DiffLine.Kind.CONTEXT -> " "
    }
    val signColor = when (line.kind) {
        DiffLine.Kind.ADDED -> colors.added
        DiffLine.Kind.REMOVED -> colors.removed
        DiffLine.Kind.CONTEXT -> colors.faint
    }
    val highlighted = remember(line.text, language, colors.isDark) {
        highlightSingleLine(line.text, language, colors)
    }

    Row(
        modifier = Modifier
            .background(rowBg)
            .padding(end = 20.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // 旧行号
        Text(
            text = (line.oldNumber?.toString() ?: "").padStart(gutterDigits, ' '),
            style = KettuType.code,
            color = colors.faint,
            textAlign = TextAlign.End,
            modifier = Modifier.padding(start = 8.dp, end = 6.dp),
        )
        // 新行号
        Text(
            text = (line.newNumber?.toString() ?: "").padStart(gutterDigits, ' '),
            style = KettuType.code,
            color = colors.faint,
            textAlign = TextAlign.End,
            modifier = Modifier.padding(end = 8.dp),
        )
        // + / - / 空格 标识
        Text(
            text = sign,
            style = KettuType.code.copy(fontWeight = FontWeight.SemiBold),
            color = signColor,
            modifier = Modifier.padding(end = 6.dp),
        )
        Text(
            text = highlighted,
            style = KettuType.code,
            color = colors.ink,
            softWrap = false,
            maxLines = 1,
        )
    }
}

// ============================================================================
// 5 步 Git 进度线、变更文件卡片、PR 卡片、提交树与弹窗
// ============================================================================

@Composable
private fun GitJourneyStrip(steps: List<GitJourneyStep>) {
    val colors = Palette.colors
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.Top,
    ) {
        steps.forEachIndexed { idx, step ->
            val toneColor = when (step.tone) {
                GitJourneyStep.Tone.DONE -> colors.ok
                GitJourneyStep.Tone.NOW -> colors.control
                GitJourneyStep.Tone.HOLD -> colors.warning
                GitJourneyStep.Tone.FAIL -> colors.dangerStrong
                GitJourneyStep.Tone.MERGED -> colors.ghMerged
                GitJourneyStep.Tone.TODO -> colors.faint
            }
            Column(
                modifier = Modifier.weight(1f),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Box(
                        modifier = Modifier
                            .weight(1f)
                            .height(1.5.dp)
                            .background(if (idx == 0) Color.Transparent else colors.line),
                    )
                    Box(
                        modifier = Modifier
                            .size(22.dp)
                            .clip(CircleShape)
                            .background(
                                if (step.tone == GitJourneyStep.Tone.TODO) colors.subtle else toneColor.copy(alpha = 0.16f),
                            )
                            .border(1.dp, toneColor, CircleShape),
                        contentAlignment = Alignment.Center,
                    ) {
                        if (step.count != null) {
                            Text(
                                text = step.count.toString(),
                                style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                                color = toneColor,
                            )
                        } else {
                            val icon = when (step.tone) {
                                GitJourneyStep.Tone.DONE -> KettuIcon.Check
                                GitJourneyStep.Tone.MERGED -> KettuIcon.Merge
                                GitJourneyStep.Tone.FAIL -> KettuIcon.Close
                                else -> KettuIcon.Dot
                            }
                            KettuIconView(icon = icon, size = 12.dp, tint = toneColor)
                        }
                    }
                    Box(
                        modifier = Modifier
                            .weight(1f)
                            .height(1.5.dp)
                            .background(if (idx == steps.lastIndex) Color.Transparent else colors.line),
                    )
                }
                Spacer(Modifier.height(5.dp))
                Text(
                    text = journeyStepLabel(step.label),
                    style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                    color = if (step.tone == GitJourneyStep.Tone.TODO) colors.ink3 else colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                val noteStr = journeyStepNote(step.note)
                Text(
                    text = noteStr.ifEmpty { "—" },
                    style = KettuType.tag,
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

@Composable
private fun ChangedFilesGroupCard(
    files: List<ChangedFile>,
    staged: Boolean,
    onToggleStage: (ChangedFile) -> Unit,
    onOpenDiff: (ChangedFile) -> Unit,
    onDiscard: (ChangedFile) -> Unit,
) {
    val colors = Palette.colors
    KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
        files.forEachIndexed { idx, file ->
            if (idx > 0) {
                HorizontalDivider(
                    modifier = Modifier.padding(start = 44.dp),
                    thickness = 0.5.dp,
                    color = colors.lineSubtle,
                )
            }
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable { onOpenDiff(file) }
                    .padding(horizontal = 12.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                // 勾选框（控制是否纳入下次提交）
                Box(
                    modifier = Modifier
                        .size(22.dp)
                        .clip(RoundedCornerShape(6.dp))
                        .background(if (staged) colors.control else Color.Transparent)
                        .border(1.5.dp, if (staged) colors.control else colors.lineStrong, RoundedCornerShape(6.dp))
                        .clickable { onToggleStage(file) },
                    contentAlignment = Alignment.Center,
                ) {
                    if (staged) {
                        KettuIconView(icon = KettuIcon.Check, size = 14.dp, tint = Color.White)
                    }
                }

                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = FilePath.name(file.path),
                        style = KettuType.rowTitle,
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    val dir = FilePath.folder(file.path)
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                        if (dir.isNotEmpty()) {
                            Text(
                                text = dir,
                                style = KettuType.facts,
                                color = colors.ink3,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f, fill = false),
                            )
                        }
                        if ((file.insertions ?: 0) > 0) {
                            Text(text = "+${file.insertions}", style = KettuType.tag, color = colors.added)
                        }
                        if ((file.deletions ?: 0) > 0) {
                            Text(text = "-${file.deletions}", style = KettuType.tag, color = colors.removed)
                        }
                    }
                }

                GitStatusBadge(status = file.status)

                // 丢弃变更按钮
                Box(
                    modifier = Modifier
                        .size(28.dp)
                        .clip(CircleShape)
                        .clickable { onDiscard(file) },
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.Undo, size = 15.dp, tint = colors.ink3)
                }
            }
        }
    }
}

@Composable
private fun PullRequestCard(
    pr: PullRequest,
    onOpenUrl: (String) -> Unit,
) {
    val colors = Palette.colors
    val (stateLabel, stateColor, stateIcon) = when (pr.state) {
        PullRequest.State.OPEN -> Triple(KettuStrings.t("Open (state)"), colors.ghOpen, KettuIcon.Pr)
        PullRequest.State.DRAFT -> Triple(KettuStrings.t("Draft"), colors.ghDraft, KettuIcon.PrDraft)
        PullRequest.State.MERGED -> Triple(KettuStrings.t("Merged"), colors.ghMerged, KettuIcon.Merge)
        PullRequest.State.CLOSED -> Triple(KettuStrings.t("Closed"), colors.ghClosed, KettuIcon.PrClosed)
        PullRequest.State.OTHER -> Triple(pr.state.rawValue, colors.info, KettuIcon.Pr)
    }

    KettuCard(
        modifier = Modifier
            .fillMaxWidth()
            .clickable { onOpenUrl(pr.url) },
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            KettuIconView(icon = stateIcon, size = 18.dp, tint = stateColor)
            Text(
                text = "#${pr.number}",
                style = KettuType.rowTitle.copy(fontWeight = FontWeight.SemiBold),
                color = stateColor,
            )
            KettuTag(text = stateLabel, color = stateColor, background = stateColor.copy(alpha = 0.12f))
            Spacer(Modifier.weight(1f))
            KettuIconView(icon = KettuIcon.External, size = 15.dp, tint = colors.ink3)
        }
        Spacer(Modifier.height(6.dp))
        Text(
            text = pr.title,
            style = KettuType.rowTitle,
            color = colors.ink,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
        )
        Spacer(Modifier.height(4.dp))
        Text(
            text = "${pr.head} → ${pr.base}",
            style = KettuType.code,
            color = colors.ink3,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        if (pr.checks.total > 0) {
            Spacer(Modifier.height(8.dp))
            val checkColor = when (pr.checks.state) {
                PullRequest.Checks.State.PASSING -> colors.ok
                PullRequest.Checks.State.FAILING -> colors.dangerStrong
                PullRequest.Checks.State.PENDING -> colors.warning
                PullRequest.Checks.State.NONE -> colors.ink3
            }
            Text(
                text = KettuStrings.tf("Checks: %lld/%lld passed", pr.checks.passed, pr.checks.total),
                style = KettuType.facts,
                color = checkColor,
            )
        }
    }
}

@Composable
private fun CommitTreeRow(
    commit: CommitSummary,
    isFirst: Boolean,
    isLast: Boolean,
    expanded: Boolean,
    details: CommitDetails?,
    onClick: () -> Unit,
    onOpenFile: (String) -> Unit,
) {
    val colors = Palette.colors
    val dotColor = if (commit.pushed) colors.ok else colors.control

    Column(modifier = Modifier.fillMaxWidth()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clickable(onClick = onClick)
                .padding(horizontal = 14.dp, vertical = 7.dp),
            verticalAlignment = Alignment.Top,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            // 左侧提交树节点与轨道线
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                modifier = Modifier.width(16.dp),
            ) {
                Box(
                    modifier = Modifier
                        .width(1.5.dp)
                        .height(6.dp)
                        .background(if (isFirst) Color.Transparent else colors.lineStrong),
                )
                Box(
                    modifier = Modifier
                        .size(9.dp)
                        .clip(CircleShape)
                        .background(dotColor),
                )
                if (!isLast) {
                    Box(
                        modifier = Modifier
                            .width(1.5.dp)
                            .height(22.dp)
                            .background(colors.lineStrong),
                    )
                }
            }

            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = commit.subject,
                    style = KettuType.rowTitle,
                    color = colors.ink,
                    maxLines = if (expanded) 4 else 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Spacer(Modifier.height(2.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(text = commit.oid.take(7), style = KettuType.tag, color = colors.control)
                    Text(text = formatCommitDate(commit.authoredAt), style = KettuType.tag, color = colors.ink3)
                    if (!commit.pushed) {
                        KettuTag(text = KettuStrings.t("Local"), color = colors.control, background = colors.controlTint)
                    }
                }
            }
            KettuIconView(
                icon = if (expanded) KettuIcon.ChevronUp else KettuIcon.ChevronDown,
                size = 15.dp,
                tint = colors.ink3,
            )
        }

        if (expanded) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 40.dp, end = 14.dp, bottom = 8.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                if (details == null) {
                    CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp, color = colors.control)
                } else {
                    if (details.body.isNotBlank()) {
                        Text(text = details.body, style = KettuType.facts, color = colors.ink2)
                    }
                    Text(
                        text = KettuStrings.tf("%@ · %lld files", details.authorName, details.files.size),
                        style = KettuType.tag,
                        color = colors.ink3,
                    )
                    details.files.forEach { cf ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(8.dp))
                                .background(colors.subtle)
                                .clickable { onOpenFile(cf.path) }
                                .padding(horizontal = 8.dp, vertical = 6.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            Text(
                                text = cf.path,
                                style = KettuType.code,
                                color = colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f),
                            )
                            GitStatusBadge(status = cf.status)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun BranchSwitchSheet(
    currentBranch: String?,
    branches: BranchList?,
    busy: Boolean,
    onSwitch: (branch: String, create: Boolean) -> Unit,
) {
    val colors = Palette.colors
    var newBranchName by remember { mutableStateOf("") }
    var filter by remember { mutableStateOf("") }

    val localBranches = remember(branches, filter) {
        val list = branches?.branches.orEmpty()
        if (filter.isBlank()) list else list.filter { it.name.contains(filter, ignoreCase = true) }
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(max = 540.dp)
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 20.dp, vertical = 8.dp)
            .navigationBarsPadding(),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Text(text = KettuStrings.t("Switch branch"), style = KettuType.navTitle, color = colors.ink)

        // 新建分支区
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            OutlinedTextField(
                value = newBranchName,
                onValueChange = { newBranchName = it },
                singleLine = true,
                placeholder = { Text(KettuStrings.t("New branch name…")) },
                modifier = Modifier.weight(1f),
            )
            KettuButton(
                text = KettuStrings.t("Create"),
                icon = KettuIcon.Plus,
                compact = true,
                enabled = !busy && newBranchName.trim().isNotEmpty(),
                onClick = { onSwitch(newBranchName.trim(), true) },
            )
        }

        // 筛选现有分支
        OutlinedTextField(
            value = filter,
            onValueChange = { filter = it },
            singleLine = true,
            placeholder = { Text(KettuStrings.t("Filter branches…")) },
            modifier = Modifier.fillMaxWidth(),
        )

        if (localBranches.isEmpty()) {
            Text(text = KettuStrings.t("No branches found"), style = KettuType.facts, color = colors.ink3)
        } else {
            localBranches.forEach { b ->
                val isCurrent = b.current || b.name == currentBranch
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(if (isCurrent) colors.controlTint else colors.subtle)
                        .clickable(enabled = !busy && !isCurrent) { onSwitch(b.name, false) }
                        .padding(horizontal = 12.dp, vertical = 11.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Branch, size = 16.dp, tint = if (isCurrent) colors.control else colors.ink2)
                    Column(modifier = Modifier.weight(1f)) {
                        Text(text = b.name, style = KettuType.rowTitle, color = colors.ink, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        if (b.oid != null) {
                            Text(text = b.oid!!.take(7), style = KettuType.tag, color = colors.ink3)
                        }
                    }
                    if (isCurrent) {
                        KettuIconView(icon = KettuIcon.Check, size = 17.dp, tint = colors.control)
                    }
                }
            }
        }
        Spacer(Modifier.height(12.dp))
    }
}

@Composable
private fun CreatePullRequestSheet(
    host: HostModel,
    projectPath: String,
    defaultBase: String,
    headBranch: String,
    onCreated: (PullRequest) -> Unit,
    onError: (String) -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    var title by remember { mutableStateOf("") }
    var body by remember { mutableStateOf("") }
    var base by remember { mutableStateOf(defaultBase) }
    var draft by remember { mutableStateOf(false) }
    var drafting by remember { mutableStateOf(false) }
    var creating by remember { mutableStateOf(false) }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 20.dp, vertical = 8.dp)
            .navigationBarsPadding(),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(
                text = KettuStrings.t("Create pull request"),
                style = KettuType.navTitle,
                color = colors.ink,
                modifier = Modifier.weight(1f),
            )
            KettuButton(
                text = if (drafting) KettuStrings.t("Drafting…") else KettuStrings.t("Draft with AI"),
                icon = KettuIcon.Sparkles,
                style = KettuButtonStyle.Subtle,
                compact = true,
                enabled = !drafting && !creating,
                onClick = {
                    drafting = true
                    scope.launch {
                        runCatching { host.client.gitPullRequestDraft(projectPath, base) }
                            .onSuccess { d ->
                                title = d.title
                                body = d.body
                            }
                            .onFailure { err -> onError(err.message ?: KettuStrings.t("Could not draft PR")) }
                        drafting = false
                    }
                },
            )
        }

        Text(text = "$headBranch → $base", style = KettuType.code, color = colors.ink3)

        OutlinedTextField(
            value = base,
            onValueChange = { base = it },
            singleLine = true,
            label = { Text(KettuStrings.t("Base branch")) },
            modifier = Modifier.fillMaxWidth(),
        )
        OutlinedTextField(
            value = title,
            onValueChange = { title = it },
            singleLine = true,
            label = { Text(KettuStrings.t("Title")) },
            modifier = Modifier.fillMaxWidth(),
        )
        OutlinedTextField(
            value = body,
            onValueChange = { body = it },
            minLines = 3,
            maxLines = 6,
            label = { Text(KettuStrings.t("Description")) },
            modifier = Modifier.fillMaxWidth(),
        )
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = KettuStrings.t("Create as draft"),
                style = KettuType.body,
                color = colors.ink,
                modifier = Modifier.weight(1f),
            )
            KettuSwitch(checked = draft, onCheckedChange = { draft = it })
        }

        KettuButton(
            text = if (creating) KettuStrings.t("Creating…") else KettuStrings.t("Create pull request"),
            icon = KettuIcon.Pr,
            enabled = !creating && title.isNotBlank() && base.isNotBlank(),
            onClick = {
                creating = true
                scope.launch {
                    runCatching {
                        host.client.gitCreatePullRequest(
                            projectPath = projectPath,
                            title = title.trim(),
                            body = body.trim(),
                            base = base.trim(),
                            draft = draft,
                        )
                    }.onSuccess { onCreated(it) }
                        .onFailure { onError(it.message ?: KettuStrings.t("Could not create PR")) }
                    creating = false
                }
            },
            modifier = Modifier.fillMaxWidth(),
        )
        Spacer(Modifier.height(12.dp))
    }
}

private fun fallbackDraftCommitMessage(files: List<ChangedFile>): String {
    if (files.isEmpty()) return ""
    if (files.size == 1) {
        val f = files.first()
        val verb = when (f.status) {
            ChangeStatus.ADDED, ChangeStatus.UNTRACKED -> "Add"
            ChangeStatus.DELETED -> "Remove"
            ChangeStatus.RENAMED -> "Rename"
            else -> "Update"
        }
        return "$verb ${FilePath.name(f.path)}"
    }
    val names = files.take(3).joinToString(", ") { FilePath.name(it.path) }
    val more = if (files.size > 3) " and ${files.size - 3} more files" else ""
    return "Update $names$more"
}

private fun journeyStepLabel(label: GitJourneyStep.Label): String = when (label) {
    GitJourneyStep.Label.Uncommitted -> KettuStrings.t("Changes")
    GitJourneyStep.Label.Conflicts -> KettuStrings.t("Conflicts")
    GitJourneyStep.Label.Local -> KettuStrings.t("Local")
    GitJourneyStep.Label.ToPull -> KettuStrings.t("To pull")
    GitJourneyStep.Label.Pushed -> KettuStrings.t("Pushed")
    GitJourneyStep.Label.Remote -> KettuStrings.t("Remote")
    GitJourneyStep.Label.Pr -> KettuStrings.t("PR")
    GitJourneyStep.Label.Merge -> KettuStrings.t("Merge")
    GitJourneyStep.Label.Merged -> KettuStrings.t("Merged")
    is GitJourneyStep.Label.PrNumber -> "#${label.number}"
}

private fun journeyStepNote(note: GitJourneyStep.Note?): String = when (note) {
    null -> ""
    is GitJourneyStep.Note.Files -> "${note.count}f"
    is GitJourneyStep.Note.Commits -> "${note.count}c"
    GitJourneyStep.Note.Published -> KettuStrings.t("Synced")
    GitJourneyStep.Note.NotPublished -> KettuStrings.t("Local")
    GitJourneyStep.Note.SignIn -> KettuStrings.t("Sign in")
    GitJourneyStep.Note.InstallGh -> "gh"
    GitJourneyStep.Note.Passed -> KettuStrings.t("Passed")
    GitJourneyStep.Note.Draft -> KettuStrings.t("Draft")
    GitJourneyStep.Note.Closed -> KettuStrings.t("Closed")
    GitJourneyStep.Note.Open -> KettuStrings.t("Open (state)")
    GitJourneyStep.Note.Ready -> KettuStrings.t("Ready")
    is GitJourneyStep.Note.CheckFailed -> note.name.ifBlank { KettuStrings.t("Failed") }
    is GitJourneyStep.Note.ChecksPassed -> "${note.passed}/${note.total}"
    is GitJourneyStep.Note.At -> formatCommitDate(note.millis)
}

private fun formatCommitDate(epochMs: Double): String {
    if (epochMs <= 0.0) return ""
    val locale = if (KettuStrings.isChinese()) Locale.SIMPLIFIED_CHINESE else Locale.US
    val fmt = SimpleDateFormat("MM-dd HH:mm", locale)
    return fmt.format(Date(epochMs.toLong()))
}
