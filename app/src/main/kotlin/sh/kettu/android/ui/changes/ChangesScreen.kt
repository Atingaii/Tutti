package cn.sparkon.tutti.ui.changes

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.Canvas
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
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.app.runCatchingActive
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuMonoFont
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.LazyListKeyUtils
import cn.sparkon.tutti.ui.common.KettuGlassStyle
import cn.sparkon.tutti.ui.common.KettuSectionHeader
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.kettuSwitchRow
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.LinkConfirmationDialog
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.filesText
import cn.sparkon.tutti.ui.common.kettuGlass
import cn.sparkon.tutti.ui.files.GitStatusBadge
import cn.sparkon.tutti.ui.files.highlightSingleLine
import cn.sparkon.tutti.ui.main.RegisterTabletWorkbenchHeader
import cn.sparkon.tutti.ui.main.SecondaryTopBar
import cn.sparkon.tutti.ui.main.TabletWorkbenchHeaderAction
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
import sh.kettu.kit.client.gitPublishRepository
import sh.kettu.kit.client.gitPull
import sh.kettu.kit.client.gitPullRequestDraft
import sh.kettu.kit.client.gitPush
import sh.kettu.kit.client.gitSwitchBranch
import sh.kettu.kit.client.gitTools
import sh.kettu.kit.core.str
import sh.kettu.kit.highlight.CodeLanguage
import sh.kettu.kit.model.BranchInfo
import sh.kettu.kit.model.ChangeStatus
import sh.kettu.kit.model.ChangedFile
import sh.kettu.kit.model.CommitDetails
import sh.kettu.kit.model.CommitSummary
import sh.kettu.kit.model.DiffLine
import sh.kettu.kit.model.FileDiff
import sh.kettu.kit.model.FilePath
import sh.kettu.kit.model.GitHubCLIState
import sh.kettu.kit.model.GitJourneyStep
import sh.kettu.kit.model.GitNextStep
import sh.kettu.kit.model.GitStatus
import sh.kettu.kit.model.GitSyncKind
import sh.kettu.kit.model.GitSyncReason
import sh.kettu.kit.model.GitTools
import sh.kettu.kit.model.GitWaitingReason
import sh.kettu.kit.model.LineDiff
import sh.kettu.kit.model.PullRequest
import sh.kettu.kit.model.compareUrl
import sh.kettu.kit.model.continueCommand
import sh.kettu.kit.model.failingRuns
import sh.kettu.kit.model.journey
import sh.kettu.kit.model.nextStep
import sh.kettu.kit.model.pushTarget
import sh.kettu.kit.model.pushesToDefault
import sh.kettu.kit.model.syncPlan
import sh.kettu.kit.model.unpushedCount
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.roundToInt

// ============================================================================
// Git Changes Panel & Unified Diff Viewer
// (1:1 parity with hi-fi `g6-workbench` & iOS PR #222 ChangesPage / DiffPage)
// ============================================================================

/**
 * Project-scoped Changes panel:
 * - Branch header card + Fetch + 5-step progress journey strip
 * - Flat checkable changed-files list (NO Staged/Unstaged split, NO inline commit box)
 * - Pull Request card with check run bar, tally, review badge, and failing check row
 * - Branch commit tree with push divider AND expandable commits to inspect changed files
 * - Sticky bottom Next-step dock (Commit/Push/Pull/Publish/Create PR/Ask agent)
 * - Works directly from a Project even when [sessionRef] is null.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ChangesPanelScreen(
    app: AppModel,
    host: HostModel,
    projectPath: String,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
    sessionRef: SessionRef? = null,
    embedded: Boolean = false,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    val scope = rememberCoroutineScope()
    val gitWatch = rememberChangesGitWatch(host = host, projectPath = projectPath)

    var status by remember(host, projectPath) { mutableStateOf<GitStatus?>(null) }
    var files by remember(host, projectPath) { mutableStateOf<List<ChangedFile>>(emptyList()) }
    var unticked by remember(host, projectPath) { mutableStateOf<Set<String>>(emptySet()) }
    var pullRequest by remember(host, projectPath) { mutableStateOf<PullRequest?>(null) }
    var tools by remember(host, projectPath) { mutableStateOf<GitTools?>(null) }
    var branches by remember(host, projectPath) { mutableStateOf<List<BranchInfo>>(emptyList()) }
    var loading by remember(host, projectPath) { mutableStateOf(true) }
    var loadError by remember(host, projectPath) { mutableStateOf<String?>(null) }
    var busyAction by remember { mutableStateOf<String?>(null) }
    var actionError by remember { mutableStateOf<String?>(null) }
    var copiedContinue by remember { mutableStateOf(false) }

    var showAllCommits by remember(host, projectPath) { mutableStateOf(false) }
    val expandedCommits = remember(host, projectPath) { mutableStateMapOf<String, Boolean>() }
    val commitDetailsMap = remember(host, projectPath) { mutableStateMapOf<String, CommitDetails>() }

    // Modals & confirmation dialogs
    var commitSheetAndPush by remember { mutableStateOf<Boolean?>(null) }
    var showBranchSheet by remember { mutableStateOf(false) }
    var showCreatePrSheet by remember { mutableStateOf(false) }
    var showPushDefaultConfirm by remember { mutableStateOf(false) }
    var showPublishBranchConfirm by remember { mutableStateOf(false) }
    var showPublishRepoDialog by remember { mutableStateOf(false) }
    var publishRepoName by remember { mutableStateOf("") }
    var discardingFiles by remember { mutableStateOf<List<ChangedFile>>(emptyList()) }
    var pendingExternalUrl by remember { mutableStateOf<String?>(null) }

    suspend fun loadAll(silent: Boolean = false) {
        if (!silent) loading = true
        loadError = null
        try {
            val st = gitWatch.loadStatus()
            status = st
            if (st.repo != null) {
                val changedList = host.client.gitChanges(projectPath)
                files = changedList
                val existing = changedList.map { it.path }.toSet()
                unticked = unticked.intersect(existing)
                pullRequest = runCatching { host.client.currentPullRequest(projectPath) }.getOrNull()
                tools = runCatching { host.client.gitTools() }.getOrNull()
                branches = runCatching { host.client.gitBranches(projectPath).branches }.getOrDefault(emptyList())
            } else {
                files = emptyList()
                pullRequest = null
            }
        } catch (e: CancellationException) {
            throw e
        } catch (err: Throwable) {
            loadError = err.message ?: KettuStrings.t("Couldn't load the changes")
        } finally {
            loading = false
        }
    }

    LaunchedEffect(gitWatch) {
        loadAll(silent = false)
    }

    LaunchedEffect(gitWatch) {
        host.channel.events.collect { raw ->
            val type = raw.payload.str("type") ?: raw.name
            if (type == "git.changed") {
                loadAll(silent = true)
            }
        }
    }

    fun performGitAction(label: String, successToast: String? = null, block: suspend () -> GitStatus) {
        if (busyAction != null) return
        busyAction = label
        actionError = null
        scope.launch {
            try {
                val updated = block()
                status = updated
                loadAll(silent = true)
                if (successToast != null) app.showToast(successToast)
            } catch (e: CancellationException) {
                throw e
            } catch (err: Throwable) {
                actionError = err.message ?: KettuStrings.t("Operation failed")
            } finally {
                busyAction = null
            }
        }
    }

    fun handOffToSession(action: GitNextStep.Action) {
        val currentStatus = status ?: return
        val prompt = buildHandOffPrompt(action, currentStatus, pullRequest, files) ?: return
        val ref = sessionRef
        if (ref != null) {
            val session = host.sessionModel(ref.sessionId)
            val cur = session.state.value.draft
            val next = if (cur.isEmpty() || cur.last().isWhitespace()) cur + prompt else "$cur $prompt"
            session.updateDraft(next)
            app.showToast(KettuStrings.t("Added to composer"))
            onBack()
        } else {
            clipboard.setText(AnnotatedString(prompt))
            app.showToast(KettuStrings.t("Copied prompt"))
        }
    }

    fun performStepAction(action: GitNextStep.Action) {
        val currentStatus = status ?: return
        when (action) {
            GitNextStep.Action.COMMIT -> commitSheetAndPush = false
            GitNextStep.Action.COMMIT_AND_PUSH -> commitSheetAndPush = true
            GitNextStep.Action.HAND_OFF_CONFLICTS,
            GitNextStep.Action.HAND_OFF_REBASE,
            GitNextStep.Action.HAND_OFF_FIX,
            -> handOffToSession(action)
            GitNextStep.Action.COPY_CONTINUE -> {
                val cmd = currentStatus.continueCommand ?: return
                clipboard.setText(AnnotatedString(cmd))
                copiedContinue = true
                scope.launch {
                    delay(1500)
                    copiedContinue = false
                }
            }
            GitNextStep.Action.PULL -> {
                performGitAction("pull", KettuStrings.t("Pulled")) { host.client.gitPull(projectPath) }
            }
            GitNextStep.Action.PUSH -> {
                val target = currentStatus.pushTarget
                if (currentStatus.pushesToDefault(GitSyncKind.PUSH)) {
                    showPushDefaultConfirm = true
                } else if (target?.remote != null && target.branch != null) {
                    performGitAction("push", KettuStrings.t("Pushed")) {
                        host.client.gitPush(projectPath, target.remote!!, target.branch!!)
                    }
                }
            }
            GitNextStep.Action.PUBLISH_BRANCH -> showPublishBranchConfirm = true
            GitNextStep.Action.PUBLISH_REPO -> {
                publishRepoName = currentStatus.repo?.root?.substringAfterLast('/').orEmpty()
                showPublishRepoDialog = true
            }
            GitNextStep.Action.CREATE_PR -> showCreatePrSheet = true
            GitNextStep.Action.OPEN_COMPARE -> {
                currentStatus.compareUrl?.let { pendingExternalUrl = it }
            }
            GitNextStep.Action.OPEN_PR,
            GitNextStep.Action.MERGE_ON_GITHUB,
            -> {
                pullRequest?.url?.let { pendingExternalUrl = it }
            }
            GitNextStep.Action.SWITCH_DEFAULT -> {
                val def = currentStatus.defaultBranch ?: return
                performGitAction("switch", KettuStrings.tf("Switched to %@", def)) {
                    host.client.gitSwitchBranch(projectPath, def, create = false)
                }
            }
        }
    }

    val hostUi by host.state.collectAsState()
    val hostName = hostUi.name
    val projectName = hostUi.projectName(projectPath).ifBlank { projectPath.substringAfterLast('/').ifBlank { projectPath } }
    val currentStatus = status
    val ghState = tools?.gh?.state
    val nextStep = remember(currentStatus, pullRequest, ghState) {
        currentStatus?.nextStep(pullRequest = pullRequest, gh = ghState)
    }
    val tickedFiles = remember(files, unticked) { files.filter { it.path !in unticked } }
    val sessionBranch = remember(host, sessionRef, hostUi.sessions) {
        sessionRef?.let { ref -> host.sessionSummary(ref.sessionId)?.worktree?.branch }
    }

    RegisterTabletWorkbenchHeader(
        enabled = embedded,
        subtitle = projectName,
        actions = listOf(
            TabletWorkbenchHeaderAction(
                id = "changes_refresh",
                icon = KettuIcon.Refresh,
                contentDescription = KettuStrings.t("Refresh"),
                loading = loading && currentStatus != null,
                onClick = { scope.launch { loadAll(silent = false) } },
            ),
        ),
    )

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app)
            .navigationBarsPadding(),
    ) {
        if (!embedded) {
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
                            .clickable { scope.launch { loadAll(silent = false) } },
                        contentAlignment = Alignment.Center,
                    ) {
                        if (loading && currentStatus != null) {
                            DotMatrix(size = 14.dp, color = colors.fox, animated = true)
                        } else {
                            KettuIconView(icon = KettuIcon.Refresh, size = 16.dp, tint = colors.ink)
                        }
                    }
                },
            )
        }

        Box(modifier = Modifier.weight(1f).fillMaxWidth()) {
            when {
                loading && currentStatus == null -> {
                    Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        DotMatrix(size = 20.dp, color = colors.fox, animated = true)
                    }
                }
                loadError != null && currentStatus == null -> {
                    Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            KettuIconView(icon = KettuIcon.Alert, size = 32.dp, tint = colors.faint)
                            Text(text = loadError.orEmpty(), style = KettuType.body, color = colors.ink3)
                            KettuButton(
                                text = KettuStrings.t("Try again"),
                                compact = true,
                                onClick = { scope.launch { loadAll(silent = false) } },
                            )
                        }
                    }
                }
                currentStatus?.repo == null -> {
                    Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            KettuIconView(icon = KettuIcon.Branch, size = 34.dp, tint = colors.faint)
                            Text(text = KettuStrings.t("Not a Git repository"), style = KettuType.navTitle, color = colors.ink)
                            Text(
                                text = KettuStrings.tf(
                                    "%@ is a plain folder on %@, so there are no changes to show. Files still lists everything in it.",
                                    projectName,
                                    hostName,
                                ),
                                style = KettuType.facts,
                                color = colors.ink3,
                                textAlign = TextAlign.Center,
                            )
                            Text(
                                text = "git init",
                                style = KettuType.code,
                                color = colors.ink,
                                modifier = Modifier
                                    .clip(RoundedCornerShape(8.dp))
                                    .background(colors.subtle)
                                    .padding(horizontal = 12.dp, vertical = 7.dp),
                            )
                            Text(
                                text = KettuStrings.t("Run it in the terminal, or ask the agent to."),
                                style = KettuType.tag,
                                color = colors.ink3,
                            )
                        }
                    }
                }
                else -> {
                    LazyColumn(
                        modifier = Modifier.fillMaxSize(),
                        contentPadding = PaddingValues(
                            start = 16.dp,
                            end = 16.dp,
                            top = 10.dp,
                            bottom = 24.dp,
                        ),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        // Branch header card + Fetch + 5-step progress journey strip
                        item(key = "branch_card") {
                            BranchHeaderCard(
                                status = currentStatus,
                                pullRequest = pullRequest,
                                gh = ghState,
                                fetching = busyAction == "fetch",
                                onSwitchBranch = { showBranchSheet = true },
                                onFetch = {
                                    performGitAction("fetch", KettuStrings.t("Fetched")) {
                                        host.client.gitFetch(projectPath)
                                    }
                                },
                            )
                        }

                        // Flat checkable uncommitted files list (NO Staged/Unstaged split, NO inline commit box)
                        if (files.isEmpty()) {
                            item(key = "clean_tree") {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 4.dp, vertical = 6.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    KettuIconView(icon = KettuIcon.CheckCircle, size = 18.dp, tint = colors.ok)
                                    Text(
                                        text = KettuStrings.t("No uncommitted changes"),
                                        style = KettuType.body,
                                        color = colors.ink3,
                                    )
                                }
                            }
                        } else {
                            item(key = "files_header") {
                                val allTicked = tickedFiles.size == files.size
                                val someTicked = tickedFiles.isNotEmpty() && !allTicked
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 4.dp, vertical = 2.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    GitTickBox(
                                        checked = allTicked,
                                        partial = someTicked,
                                        onClick = {
                                            unticked = if (allTicked) files.map { it.path }.toSet() else emptySet()
                                        },
                                    )
                                    Text(
                                        text = filesText(files.size),
                                        style = KettuType.rowTitle.copy(fontWeight = FontWeight.Medium),
                                        color = colors.ink,
                                    )
                                    DiffCountsView(
                                        insertions = currentStatus.changes.insertions,
                                        deletions = currentStatus.changes.deletions,
                                    )
                                    Spacer(Modifier.weight(1f))
                                    val canDiscard = tickedFiles.isNotEmpty() && busyAction == null && currentStatus.operation == null
                                    Text(
                                        text = KettuStrings.t("Discard…"),
                                        style = KettuType.buttonSmall,
                                        color = if (canDiscard) colors.ink2 else colors.disabled,
                                        modifier = Modifier
                                            .clip(RoundedCornerShape(8.dp))
                                            .clickable(enabled = canDiscard) { discardingFiles = tickedFiles }
                                            .padding(horizontal = 8.dp, vertical = 5.dp),
                                    )
                                }
                            }
                            item(key = "files_card") {
                                KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                                    files.forEachIndexed { idx, file ->
                                        if (idx > 0) {
                                            HorizontalDivider(
                                                modifier = Modifier.padding(start = 44.dp),
                                                thickness = 0.5.dp,
                                                color = colors.lineSubtle,
                                            )
                                        }
                                        val isTicked = file.path !in unticked
                                        FlatChangedFileRow(
                                            file = file,
                                            ticked = isTicked,
                                            onToggleTick = {
                                                unticked = if (isTicked) unticked + file.path else unticked - file.path
                                            },
                                            onOpenDiff = {
                                                onNavigate(AppRoute.DiffViewer(host.id, projectPath, file.path))
                                            },
                                            onDiscardSingle = { discardingFiles = listOf(file) },
                                        )
                                    }
                                }
                            }
                        }

                        // Pull request card (with check run bar, tally, review pill, failing check banner)
                        val pr = pullRequest
                        if (pr != null) {
                            item(key = "pr_header") {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 4.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Text(
                                        text = KettuStrings.t("Pull request"),
                                        style = KettuType.section,
                                        color = colors.ink3,
                                    )
                                    Spacer(Modifier.weight(1f))
                                    Row(
                                        modifier = Modifier
                                            .clip(RoundedCornerShape(6.dp))
                                            .clickable { pendingExternalUrl = pr.url }
                                            .padding(horizontal = 6.dp, vertical = 3.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                                    ) {
                                        Text(
                                            text = KettuStrings.t("Open on GitHub"),
                                            style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                                            color = colors.primaryInk,
                                        )
                                        KettuIconView(icon = KettuIcon.External, size = 13.dp, tint = colors.primaryInk)
                                    }
                                }
                            }
                            item(key = "pr_card") {
                                BranchPullRequestCard(
                                    pr = pr,
                                    showAskToFix = nextStep?.kind != GitNextStep.Kind.FIX_CHECKS,
                                    onAskToFix = { handOffToSession(GitNextStep.Action.HAND_OFF_FIX) },
                                    onOpenUrl = { pendingExternalUrl = it },
                                )
                            }
                        }

                        // Commits tree with push divider + expandable commits to inspect changed files
                        val behind = currentStatus.upstream?.behind ?: 0
                        if (currentStatus.commits.isNotEmpty() || behind > 0) {
                            item(key = "commits_header") {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 4.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Text(
                                        text = "${KettuStrings.t("On this branch")} · ${currentStatus.commits.size}",
                                        style = KettuType.section,
                                        color = colors.ink3,
                                    )
                                    Spacer(Modifier.weight(1f))
                                    Text(
                                        text = KettuStrings.t("newest first"),
                                        style = KettuType.tag,
                                        color = colors.faint,
                                    )
                                }
                            }
                            item(key = "commits_tree") {
                                BranchCommitTreeCard(
                                    status = currentStatus,
                                    gh = ghState,
                                    showAll = showAllCommits,
                                    pushing = busyAction == "push" || busyAction == "publish",
                                    expandedCommits = expandedCommits,
                                    commitDetailsMap = commitDetailsMap,
                                    onShowAll = { showAllCommits = true },
                                    onPushAction = ::performStepAction,
                                    onToggleCommit = { commit ->
                                        val next = !(expandedCommits[commit.oid] ?: false)
                                        expandedCommits[commit.oid] = next
                                        if (next && commitDetailsMap[commit.oid] == null) {
                                            scope.launch {
                                                runCatching { host.client.gitCommit(projectPath, commit.oid) }
                                                    .onSuccess { commitDetailsMap[commit.oid] = it }
                                            }
                                        }
                                    },
                                    onOpenFile = { path ->
                                        onNavigate(AppRoute.FileViewer(host.id, projectPath, path, null))
                                    },
                                )
                            }
                        }
                    }
                }
            }
        }

        // Sticky bottom Next-step dock (hi-fi D1 / g6-workbench)
        if (currentStatus?.repo != null && nextStep != null) {
            NextStepDockBar(
                step = nextStep,
                status = currentStatus,
                busyAction = busyAction,
                copied = copiedContinue,
                onPerform = ::performStepAction,
            )
        }
    }

    // Modal Commit Sheet (AI drafted message + ticked files + Commit / Commit and push)
    val commitPush = commitSheetAndPush
    if (commitPush != null && currentStatus != null) {
        ModalBottomSheet(
            onDismissRequest = { if (busyAction == null) commitSheetAndPush = null },
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            containerColor = colors.card,
        ) {
            CommitModalSheet(
                host = host,
                projectPath = projectPath,
                status = currentStatus,
                files = files,
                unticked = unticked,
                andPushLead = commitPush,
                busy = busyAction != null,
                onToggleTick = { path ->
                    unticked = if (path in unticked) unticked - path else unticked + path
                },
                onCommit = { message, pushAfter ->
                    val paths = files.filter { it.path !in unticked }.map { it.path }
                    val needsPublish = currentStatus.upstream == null
                    scope.launch {
                        busyAction = if (pushAfter) "push" else "commit"
                        try {
                            host.client.gitCommitChanges(projectPath, message, paths)
                            if (pushAfter) {
                                val target = currentStatus.pushTarget
                                if (needsPublish && target?.remote != null) {
                                    host.client.gitPublishBranch(projectPath, target.remote!!)
                                } else if (target?.remote != null && target.branch != null) {
                                    host.client.gitPush(projectPath, target.remote!!, target.branch!!)
                                }
                            }
                            commitSheetAndPush = null
                            loadAll(silent = true)
                            app.showToast(if (pushAfter) KettuStrings.t("Committed and pushed") else KettuStrings.t("Committed"))
                        } catch (e: CancellationException) {
                            throw e
                        } catch (err: Throwable) {
                            actionError = err.message ?: KettuStrings.t("Commit failed")
                        } finally {
                            busyAction = null
                        }
                    }
                },
            )
        }
    }

    // Switch Branch Sheet
    if (showBranchSheet && currentStatus != null) {
        ModalBottomSheet(
            onDismissRequest = { showBranchSheet = false },
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            containerColor = colors.card,
        ) {
            SwitchBranchModalSheet(
                currentBranch = currentStatus.head.branch,
                defaultBranch = currentStatus.defaultBranch,
                sessionBranch = sessionBranch,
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

    // Create Pull Request Sheet
    if (showCreatePrSheet && currentStatus != null) {
        ModalBottomSheet(
            onDismissRequest = { showCreatePrSheet = false },
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            containerColor = colors.card,
        ) {
            CreatePullRequestModalSheet(
                host = host,
                projectPath = projectPath,
                status = currentStatus,
                branches = branches.map { it.name }.filter { it != currentStatus.head.branch },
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

    // Push to default branch confirmation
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

    // Publish branch confirmation
    if (showPublishBranchConfirm && currentStatus != null) {
        AlertDialog(
            onDismissRequest = { showPublishBranchConfirm = false },
            containerColor = colors.card,
            title = {
                Text(
                    text = KettuStrings.tf("Publish %@?", currentStatus.head.branch.orEmpty()),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
            },
            text = {
                Text(
                    text = KettuStrings.tf(
                        "This branch isn’t on a remote yet. Kettu will push it to %@ and track it.",
                        currentStatus.push?.remote.orEmpty(),
                    ),
                    style = KettuType.body,
                    color = colors.ink2,
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        showPublishBranchConfirm = false
                        val remote = currentStatus.push?.remote ?: currentStatus.remote?.name ?: "origin"
                        performGitAction("publish", KettuStrings.t("Branch published")) {
                            host.client.gitPublishBranch(projectPath, remote)
                        }
                    },
                ) {
                    Text(KettuStrings.t("Publish"), color = colors.control)
                }
            },
            dismissButton = {
                TextButton(onClick = { showPublishBranchConfirm = false }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }

    // Publish repository to GitHub dialog
    if (showPublishRepoDialog) {
        AlertDialog(
            onDismissRequest = { showPublishRepoDialog = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Publish to GitHub"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        text = KettuStrings.t("Publish creates a GitHub repository and pushes this branch."),
                        style = KettuType.facts,
                        color = colors.ink2,
                    )
                    OutlinedTextField(
                        value = publishRepoName,
                        onValueChange = { publishRepoName = it },
                        singleLine = true,
                        label = { Text(KettuStrings.t("Repository name")) },
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            },
            confirmButton = {
                val trimmed = publishRepoName.trim()
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    TextButton(
                        enabled = trimmed.isNotEmpty(),
                        onClick = {
                            showPublishRepoDialog = false
                            performGitAction("publish", KettuStrings.t("Repository published")) {
                                host.client.gitPublishRepository(projectPath, trimmed, isPublic = false)
                            }
                        },
                    ) {
                        Text(KettuStrings.t("Private"), color = colors.control)
                    }
                    TextButton(
                        enabled = trimmed.isNotEmpty(),
                        onClick = {
                            showPublishRepoDialog = false
                            performGitAction("publish", KettuStrings.t("Repository published")) {
                                host.client.gitPublishRepository(projectPath, trimmed, isPublic = true)
                            }
                        },
                    ) {
                        Text(KettuStrings.t("Public"), color = colors.control)
                    }
                }
            },
            dismissButton = {
                TextButton(onClick = { showPublishRepoDialog = false }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }

    // Discard confirmation dialog (single or multiple ticked files)
    if (discardingFiles.isNotEmpty()) {
        val list = discardingFiles
        val title = if (list.size == 1) {
            KettuStrings.tf("Discard the changes to %@?", FilePath.name(list.first().path))
        } else {
            KettuStrings.tf("Discard the changes to %lld files?", list.size)
        }
        AlertDialog(
            onDismissRequest = { discardingFiles = emptyList() },
            containerColor = colors.card,
            title = { Text(title, style = KettuType.navTitle, color = colors.ink) },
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
                        val paths = list.map { it.path }
                        discardingFiles = emptyList()
                        performGitAction("discard", KettuStrings.t("Changes discarded")) {
                            host.client.gitDiscard(projectPath, paths)
                        }
                    },
                ) {
                    Text(KettuStrings.t("Discard"), color = colors.dangerStrong)
                }
            },
            dismissButton = {
                TextButton(onClick = { discardingFiles = emptyList() }) {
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
// Unified Diff Viewer (DiffViewerScreen — hi-fi aligned, no Changes|Full / Stage)
// ============================================================================

/**
 * Compact unified diff viewer with dual line-number gutter, hunk headers,
 * collapsible unchanged stretches (`Show N unchanged lines`), and prev/next file navigation.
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

    var currentPath by remember(host.id, projectPath, filePath) { mutableStateOf(filePath) }
    var allChangedFiles by remember(host.id, projectPath) { mutableStateOf<List<ChangedFile>>(emptyList()) }
    var fileDiff by remember(host.id, projectPath, currentPath) { mutableStateOf<FileDiff?>(null) }
    var lineDiff by remember(host.id, projectPath, currentPath) { mutableStateOf<LineDiff?>(null) }
    var loading by remember(host.id, projectPath, currentPath) { mutableStateOf(true) }
    var errorText by remember(host.id, projectPath, currentPath) { mutableStateOf<String?>(null) }
    val expandedGaps = remember(currentPath) { mutableStateMapOf<Int, Boolean>() }

    LaunchedEffect(host.id, projectPath) {
        allChangedFiles = runCatching { host.client.gitChanges(projectPath) }.getOrDefault(emptyList())
    }

    suspend fun loadDiff(path: String) {
        loading = true
        errorText = null
        runCatchingActive {
            val raw = host.client.fileDiff(projectPath, path, oldPath = null)
            fileDiff = raw
            if (!raw.binary && !raw.tooLarge) {
                lineDiff = withContext(Dispatchers.Default) {
                    LineDiff.compute(raw.oldText, raw.newText, context = 3)
                }
            } else {
                lineDiff = null
            }
        }.onFailure { err ->
            errorText = err.message ?: KettuStrings.t("Couldn't load diff")
        }
        loading = false
    }

    LaunchedEffect(host.id, projectPath, currentPath) {
        loadDiff(currentPath)
    }

    val currentIndex = remember(allChangedFiles, currentPath) {
        allChangedFiles.indexOfFirst { it.path == currentPath }
    }
    val currentFile = remember(allChangedFiles, currentIndex) {
        allChangedFiles.getOrNull(currentIndex)
    }
    val language = remember(currentPath) { CodeLanguage.fromPath(currentPath) }
    val diff = lineDiff

    val subtitle = remember(currentPath, currentIndex, allChangedFiles.size) {
        val folder = FilePath.folder(currentPath)
        val place = if (currentIndex >= 0 && allChangedFiles.size > 1) {
            KettuStrings.tf("%lld of %lld", currentIndex + 1, allChangedFiles.size)
        } else {
            null
        }
        listOfNotNull(folder.takeIf { it.isNotEmpty() }, place).joinToString(" · ")
            .ifEmpty { projectPath.substringAfterLast('/') }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app)
            .navigationBarsPadding(),
    ) {
        SecondaryTopBar(
            title = FilePath.name(currentPath),
            subtitle = subtitle,
            onBack = onBack,
            trailing = {
                if (allChangedFiles.size > 1 && currentIndex >= 0) {
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                        val canPrev = currentIndex > 0
                        val canNext = currentIndex < allChangedFiles.lastIndex
                        Box(
                            modifier = Modifier
                                .size(34.dp)
                                .clip(CircleShape)
                                .background(colors.card)
                                .border(0.5.dp, colors.line, CircleShape)
                                .clickable(enabled = canPrev) {
                                    currentPath = allChangedFiles[currentIndex - 1].path
                                },
                            contentAlignment = Alignment.Center,
                        ) {
                            KettuIconView(
                                icon = KettuIcon.ChevronUp,
                                size = 16.dp,
                                tint = if (canPrev) colors.ink else colors.disabled,
                            )
                        }
                        Box(
                            modifier = Modifier
                                .size(34.dp)
                                .clip(CircleShape)
                                .background(colors.card)
                                .border(0.5.dp, colors.line, CircleShape)
                                .clickable(enabled = canNext) {
                                    currentPath = allChangedFiles[currentIndex + 1].path
                                },
                            contentAlignment = Alignment.Center,
                        ) {
                            KettuIconView(
                                icon = KettuIcon.ChevronDown,
                                size = 16.dp,
                                tint = if (canNext) colors.ink else colors.disabled,
                            )
                        }
                    }
                }
            },
        )

        // Compact status + line counts header strip
        if (diff != null || currentFile != null) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.subtle)
                    .padding(horizontal = 16.dp, vertical = 7.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                currentFile?.let { f ->
                    GitStatusBadge(status = f.status)
                    Text(
                        text = changeStatusLabel(f.status),
                        style = KettuType.facts,
                        color = colors.ink3,
                    )
                }
                Spacer(Modifier.weight(1f))
                if (diff != null) {
                    DiffCountsView(insertions = diff.insertions, deletions = diff.deletions)
                }
            }
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
        }

        when {
            loading -> {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    DotMatrix(size = 20.dp, color = colors.fox, animated = true)
                }
            }
            errorText != null -> {
                Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        SelectionContainer {
                            Text(text = errorText.orEmpty(), style = KettuType.body, color = colors.dangerStrong)
                        }
                        KettuButton(
                            text = KettuStrings.t("Try again"),
                            compact = true,
                            onClick = { scope.launch { loadDiff(currentPath) } },
                        )
                    }
                }
            }
            fileDiff?.binary == true -> {
                Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                    Text(text = KettuStrings.t("A binary file's change is not shown."), style = KettuType.body, color = colors.ink3)
                }
            }
            fileDiff?.tooLarge == true -> {
                Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                    Text(
                        text = KettuStrings.t("One side of this change is over 1 MB, so it is only described here."),
                        style = KettuType.body,
                        color = colors.ink3,
                    )
                }
            }
            diff == null || diff.hunks.isEmpty() -> {
                Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                    Text(text = KettuStrings.t("Both sides of this file are the same now."), style = KettuType.body, color = colors.ink3)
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
                                            onExpand = { expandedGaps[hunkIdx] = true },
                                        )
                                    }
                                    item(key = "hunk_hdr_$hunkIdx") {
                                        DiffHunkHeaderRow(header = hunk.header)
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

// ============================================================================
// Branch Card, 5-Step Journey, File Row, PR Card, Commit Tree & Next-Step Dock
// ============================================================================

@Composable
private fun BranchHeaderCard(
    status: GitStatus,
    pullRequest: PullRequest?,
    gh: GitHubCLIState?,
    fetching: Boolean,
    onSwitchBranch: () -> Unit,
    onFetch: () -> Unit,
) {
    val colors = Palette.colors
    val branchName = status.head.branch
        ?: if (status.head.detached && status.head.oid != null) {
            KettuStrings.tf("Detached at %@", status.head.oid!!.take(7))
        } else {
            KettuStrings.t("No commits yet")
        }
    val fetchedNote = when {
        status.lastFetchedAt != null -> KettuStrings.tf("fetched %@", formatRelativeAgo(status.lastFetchedAt!!))
        status.remote == null -> KettuStrings.t("No remote")
        else -> KettuStrings.t("never fetched")
    }
    val base = status.defaultBranch ?: status.base?.name
    val subtitle = if (base != null && base != status.head.branch) {
        KettuStrings.tf("from %@ · %@", base, fetchedNote)
    } else {
        fetchedNote
    }

    KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(14.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(34.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .background(colors.subtle),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(icon = KettuIcon.Branch, size = 18.dp, tint = colors.ink)
            }
            Column(
                modifier = Modifier
                    .weight(1f)
                    .clip(RoundedCornerShape(8.dp))
                    .clickable(onClick = onSwitchBranch)
                    .padding(vertical = 2.dp),
            ) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(
                        text = branchName,
                        style = KettuType.rowTitle.copy(fontWeight = FontWeight.Medium),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false),
                    )
                    KettuIconView(icon = KettuIcon.UnfoldMore, size = 15.dp, tint = colors.ink3)
                }
                Text(
                    text = subtitle,
                    style = KettuType.facts,
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            val canFetch = !fetching && status.remote != null
            Row(
                modifier = Modifier
                    .clip(RoundedCornerShape(10.dp))
                    .background(colors.subtle)
                    .clickable(enabled = canFetch, onClick = onFetch)
                    .padding(horizontal = 10.dp, vertical = 7.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                if (fetching) {
                    DotMatrix(size = 13.dp, color = colors.fox, animated = true)
                } else {
                    KettuIconView(icon = KettuIcon.Refresh, size = 14.dp, tint = if (canFetch) colors.ink else colors.disabled)
                }
                Text(
                    text = KettuStrings.t("Fetch"),
                    style = KettuType.buttonSmall,
                    color = if (canFetch) colors.ink else colors.disabled,
                )
            }
        }
        Spacer(Modifier.height(14.dp))
        GitJourneyStrip(steps = status.journey(pullRequest = pullRequest, gh = gh))
    }
}

@Composable
private fun GitJourneyStrip(steps: List<GitJourneyStep>) {
    val colors = Palette.colors
    Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.Top) {
        steps.forEachIndexed { idx, step ->
            val (fill, halo, ink) = when (step.tone) {
                GitJourneyStep.Tone.TODO -> Triple(colors.card, null, colors.disabled)
                GitJourneyStep.Tone.HOLD -> Triple(colors.warning, colors.warning.copy(alpha = 0.16f), Color.White)
                GitJourneyStep.Tone.NOW -> Triple(colors.control, colors.primaryBg, Color.White)
                GitJourneyStep.Tone.DONE -> Triple(colors.ok, null, Color.White)
                GitJourneyStep.Tone.FAIL -> Triple(colors.dangerStrong, colors.dangerStrong.copy(alpha = 0.16f), Color.White)
                GitJourneyStep.Tone.MERGED -> Triple(colors.ghMerged, null, Color.White)
            }
            val leftLit = idx > 0 && (steps[idx - 1].tone == GitJourneyStep.Tone.DONE || step.tone == GitJourneyStep.Tone.DONE)
            val rightLit = step.tone == GitJourneyStep.Tone.DONE
            Column(
                modifier = Modifier.weight(1f),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Box(modifier = Modifier.fillMaxWidth().height(28.dp), contentAlignment = Alignment.Center) {
                    Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .height(2.dp)
                                .background(
                                    when {
                                        idx == 0 -> Color.Transparent
                                        leftLit -> colors.ok.copy(alpha = 0.45f)
                                        else -> colors.line
                                    },
                                ),
                        )
                        Spacer(Modifier.width(24.dp))
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .height(2.dp)
                                .background(
                                    when {
                                        idx == steps.lastIndex -> Color.Transparent
                                        rightLit -> colors.ok.copy(alpha = 0.45f)
                                        else -> colors.line
                                    },
                                ),
                        )
                    }
                    if (halo != null) {
                        Box(modifier = Modifier.size(30.dp).clip(CircleShape).background(halo))
                    }
                    Box(
                        modifier = Modifier
                            .size(22.dp)
                            .clip(CircleShape)
                            .background(fill)
                            .then(
                                if (step.tone == GitJourneyStep.Tone.TODO) {
                                    Modifier.border(1.5.dp, colors.line, CircleShape)
                                } else {
                                    Modifier
                                },
                            ),
                        contentAlignment = Alignment.Center,
                    ) {
                        if (step.count != null) {
                            Text(
                                text = step.count.toString(),
                                style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                                color = ink,
                            )
                        } else {
                            val icon = if (step.tone == GitJourneyStep.Tone.DONE) {
                                KettuIcon.Check
                            } else {
                                when (step.id) {
                                    GitJourneyStep.Id.UNCOMMITTED -> KettuIcon.FileEdit
                                    GitJourneyStep.Id.LOCAL -> KettuIcon.Commit
                                    GitJourneyStep.Id.PUSHED -> KettuIcon.Upload
                                    GitJourneyStep.Id.PR -> KettuIcon.Pr
                                    GitJourneyStep.Id.MERGE -> KettuIcon.Merge
                                }
                            }
                            KettuIconView(icon = icon, size = 12.dp, tint = ink)
                        }
                    }
                }
                Spacer(Modifier.height(5.dp))
                Text(
                    text = journeyStepLabel(step.label),
                    style = KettuType.tag.copy(fontWeight = if (step.tone == GitJourneyStep.Tone.TODO) FontWeight.Normal else FontWeight.Medium),
                    color = if (step.tone == GitJourneyStep.Tone.TODO) colors.ink3 else colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    text = journeyStepNote(step.note).ifEmpty { "—" },
                    style = KettuType.tag,
                    color = when (step.tone) {
                        GitJourneyStep.Tone.FAIL -> colors.danger
                        GitJourneyStep.Tone.TODO -> colors.faint
                        else -> colors.ink3
                    },
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

@Composable
private fun GitTickBox(
    checked: Boolean,
    partial: Boolean = false,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val filled = checked || partial
    Box(
        modifier = Modifier
            .size(20.dp)
            .clip(RoundedCornerShape(6.dp))
            .background(if (filled) colors.control else Color.Transparent)
            .border(1.5.dp, if (filled) Color.Transparent else colors.lineStrong, RoundedCornerShape(6.dp))
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        if (checked) {
            KettuIconView(icon = KettuIcon.Check, size = 13.dp, tint = Color.White)
        } else if (partial) {
            Box(
                modifier = Modifier
                    .width(9.dp)
                    .height(2.dp)
                    .clip(CircleShape)
                    .background(Color.White),
            )
        }
    }
}

@Composable
private fun FlatChangedFileRow(
    file: ChangedFile,
    ticked: Boolean,
    onToggleTick: () -> Unit,
    onOpenDiff: () -> Unit,
    onDiscardSingle: () -> Unit,
) {
    val colors = Palette.colors
    val deleted = file.status == ChangeStatus.DELETED
    val ins = file.insertions ?: 0
    val del = file.deletions ?: 0
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onOpenDiff)
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        GitTickBox(checked = ticked, onClick = onToggleTick)
        GitStatusBadge(status = file.status)
        Column(modifier = Modifier.weight(1f)) {
            Text(
                text = FilePath.name(file.path),
                style = KettuType.rowTitle.copy(
                    textDecoration = if (deleted) TextDecoration.LineThrough else TextDecoration.None,
                ),
                color = if (deleted) colors.ink3 else colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            val dir = FilePath.folder(file.path)
            if (dir.isNotEmpty()) {
                Text(
                    text = dir,
                    style = KettuType.facts,
                    color = colors.faint,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        if (ins > 0 || del > 0) {
            DiffCountsView(insertions = ins, deletions = del)
            ChangeWeightBar(insertions = ins, deletions = del)
        }
        Box(
            modifier = Modifier
                .size(28.dp)
                .clip(CircleShape)
                .clickable(onClick = onDiscardSingle),
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(icon = KettuIcon.Undo, size = 15.dp, tint = colors.ink3)
        }
    }
}

@Composable
private fun DiffCountsView(insertions: Int, deletions: Int) {
    val colors = Palette.colors
    Row(horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) {
        if (insertions > 0) {
            Text(
                text = "+$insertions",
                fontFamily = KettuMonoFont,
                fontSize = 12.sp,
                fontWeight = FontWeight.Medium,
                color = colors.ok,
            )
        }
        if (deletions > 0) {
            Text(
                text = "−$deletions",
                fontFamily = KettuMonoFont,
                fontSize = 12.sp,
                fontWeight = FontWeight.Medium,
                color = colors.dangerStrong,
            )
        }
    }
}

@Composable
private fun ChangeWeightBar(insertions: Int, deletions: Int) {
    val colors = Palette.colors
    val total = insertions + deletions
    val addedBoxes = if (total == 0) 0 else (5.0 * insertions / total).roundToInt()
    Row(horizontalArrangement = Arrangement.spacedBy(2.dp)) {
        repeat(5) { idx ->
            Box(
                modifier = Modifier
                    .size(5.5.dp)
                    .clip(RoundedCornerShape(1.5.dp))
                    .background(
                        when {
                            total == 0 -> colors.line
                            idx < addedBoxes -> colors.added
                            else -> colors.removed
                        },
                    ),
            )
        }
    }
}

@Composable
private fun BranchPullRequestCard(
    pr: PullRequest,
    showAskToFix: Boolean,
    onAskToFix: () -> Unit,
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

    KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(14.dp)) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clickable { onOpenUrl(pr.url) },
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(7.dp),
            ) {
                KettuIconView(icon = stateIcon, size = 16.dp, tint = stateColor)
                Text(
                    text = "#${pr.number}",
                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                    color = colors.ink,
                )
                KettuTag(text = stateLabel, color = stateColor, background = stateColor.copy(alpha = 0.13f))
                Spacer(Modifier.weight(1f))
                Text(
                    text = formatCommitDate(pr.createdAt),
                    style = KettuType.tag,
                    color = colors.ink3,
                )
            }
            Text(
                text = pr.title,
                style = KettuType.rowTitle.copy(fontWeight = FontWeight.Medium),
                color = colors.ink,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }

        if (pr.checks.total > 0) {
            Spacer(Modifier.height(10.dp))
            Row(
                modifier = Modifier.fillMaxWidth().height(6.dp),
                horizontalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                if (pr.checks.passed > 0) {
                    Box(
                        modifier = Modifier
                            .weight(pr.checks.passed.toFloat())
                            .height(6.dp)
                            .clip(CircleShape)
                            .background(colors.ok),
                    )
                }
                if (pr.checks.failed > 0) {
                    Box(
                        modifier = Modifier
                            .weight(pr.checks.failed.toFloat())
                            .height(6.dp)
                            .clip(CircleShape)
                            .background(colors.dangerStrong),
                    )
                }
                if (pr.checks.pending > 0) {
                    Box(
                        modifier = Modifier
                            .weight(pr.checks.pending.toFloat())
                            .height(6.dp)
                            .clip(CircleShape)
                            .background(colors.warning),
                    )
                }
            }
        }

        Spacer(Modifier.height(8.dp))
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            if (pr.checks.total > 0) {
                val summary = buildList {
                    add(KettuStrings.tf("%lld/%lld passed", pr.checks.passed, pr.checks.total))
                    if (pr.checks.failed > 0) add("${pr.checks.failed} ${KettuStrings.t("failed")}")
                    if (pr.checks.pending > 0) add("${pr.checks.pending} ${KettuStrings.t("running")}")
                }.joinToString(" · ")
                Text(
                    text = summary,
                    style = KettuType.facts,
                    color = if (pr.checks.failed > 0) colors.danger else colors.ink2,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
            } else {
                Spacer(Modifier.weight(1f))
            }
            when (pr.review) {
                PullRequest.Review.APPROVED -> KettuTag(
                    text = KettuStrings.t("Approved"),
                    color = colors.ok,
                    background = colors.ok.copy(alpha = 0.13f),
                )
                PullRequest.Review.CHANGES_REQUESTED -> KettuTag(
                    text = KettuStrings.t("Changes requested"),
                    color = colors.dangerStrong,
                    background = colors.dangerTint,
                )
                PullRequest.Review.REVIEW_REQUIRED -> KettuTag(
                    text = KettuStrings.t("Review required"),
                    color = colors.warning,
                    background = colors.warningTint,
                )
                else -> Unit
            }
        }

        val failedRun = pr.checks.runs.firstOrNull { it.outcome == PullRequest.CheckRun.Outcome.FAILED }
        if (failedRun != null) {
            Spacer(Modifier.height(10.dp))
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(11.dp))
                    .background(colors.dangerTint)
                    .clickable { failedRun.url?.let(onOpenUrl) }
                    .padding(horizontal = 10.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                KettuIconView(icon = KettuIcon.XCircle, size = 16.dp, tint = colors.dangerStrong)
                Text(
                    text = KettuStrings.tf("%@ failed", failedRun.name),
                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                    color = colors.danger,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                if (showAskToFix) {
                    Text(
                        text = KettuStrings.t("Ask the agent to fix"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                        modifier = Modifier
                            .clip(RoundedCornerShape(8.dp))
                            .background(colors.card)
                            .clickable(onClick = onAskToFix)
                            .padding(horizontal = 9.dp, vertical = 5.dp),
                    )
                }
            }
        }
    }
}

@Composable
private fun BranchCommitTreeCard(
    status: GitStatus,
    gh: GitHubCLIState?,
    showAll: Boolean,
    pushing: Boolean,
    expandedCommits: Map<String, Boolean>,
    commitDetailsMap: Map<String, CommitDetails>,
    onShowAll: () -> Unit,
    onPushAction: (GitNextStep.Action) -> Unit,
    onToggleCommit: (CommitSummary) -> Unit,
    onOpenFile: (String) -> Unit,
) {
    val colors = Palette.colors
    val local = remember(status.commits) { status.commits.filter { !it.pushed } }
    val pushed = remember(status.commits) { status.commits.filter { it.pushed } }
    val shownLocal = if (showAll) local else local.take(3)
    val shownPushed = if (showAll) pushed else pushed.take(1)
    val behind = status.upstream?.behind ?: 0
    val remoteName = status.pushTarget?.remote ?: status.remote?.name.orEmpty()

    val syncPlan = remember(status, gh) { status.syncPlan(gh = gh) }
    val pushInlineAction: GitNextStep.Action? = if (syncPlan.push.enabled && behind == 0) {
        when (syncPlan.push.kind) {
            GitSyncKind.PUSH -> GitNextStep.Action.PUSH
            GitSyncKind.PUBLISH_BRANCH -> GitNextStep.Action.PUBLISH_BRANCH
            GitSyncKind.PUBLISH_REPO -> GitNextStep.Action.PUBLISH_REPO
            else -> null
        }
    } else {
        null
    }

    KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(vertical = 8.dp)) {
        if (behind > 0) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 14.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Box(modifier = Modifier.size(6.dp).clip(CircleShape).background(colors.faint))
                Text(
                    text = if (behind == 1) {
                        KettuStrings.tf("1 new commit on %@", remoteName)
                    } else {
                        KettuStrings.tf("%lld new commits on %@", behind, remoteName)
                    },
                    style = KettuType.facts,
                    color = colors.ink3,
                    modifier = Modifier.weight(1f),
                )
                Text(text = KettuStrings.t("not pulled yet"), style = KettuType.tag, color = colors.faint)
            }
        }

        shownLocal.forEachIndexed { idx, commit ->
            ExpandableCommitRow(
                commit = commit,
                isFirst = idx == 0 && behind == 0,
                isLast = false,
                expanded = expandedCommits[commit.oid] == true,
                details = commitDetailsMap[commit.oid],
                onToggle = { onToggleCommit(commit) },
                onOpenFile = onOpenFile,
            )
        }

        if (local.size > shownLocal.size) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable(onClick = onShowAll)
                    .padding(horizontal = 14.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Box(modifier = Modifier.width(16.dp), contentAlignment = Alignment.Center) {
                    Box(modifier = Modifier.size(5.dp).clip(CircleShape).background(colors.faint))
                }
                Text(
                    text = KettuStrings.tf("%lld more local commits", local.size - shownLocal.size),
                    style = KettuType.facts,
                    color = colors.ink3,
                )
            }
        }

        // Dashed push line separating local commits from pushed ones
        if (status.operation == null) {
            val unpushed = status.unpushedCount
            val published = status.upstream != null
            val attention = (unpushed > 0 || !published) && behind == 0
            val chipLabel = when {
                status.push?.kind == "noRemote" -> KettuStrings.t("No remote yet")
                !published -> KettuStrings.tf("Not on %@ yet", remoteName)
                unpushed > 0 -> "$remoteName · ${KettuStrings.tf("%lld only on this computer", unpushed)}"
                behind > 0 -> "$remoteName · ${KettuStrings.tf("%lld behind", behind)}"
                else -> "$remoteName · ${KettuStrings.t("in sync")}"
            }
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 14.dp, vertical = 6.dp),
                contentAlignment = Alignment.CenterStart,
            ) {
                Canvas(modifier = Modifier.fillMaxWidth().height(1.5.dp)) {
                    drawLine(
                        color = colors.lineStrong,
                        start = Offset(0f, size.height / 2f),
                        end = Offset(size.width, size.height / 2f),
                        strokeWidth = size.height,
                        pathEffect = PathEffect.dashPathEffect(floatArrayOf(10f, 10f)),
                    )
                }
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Box(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(colors.card)
                            .border(
                                1.dp,
                                if (attention) colors.control.copy(alpha = 0.28f) else colors.line,
                                CircleShape,
                            )
                            .padding(horizontal = 10.dp, vertical = 4.dp),
                    ) {
                        Text(
                            text = chipLabel,
                            style = KettuType.tag.copy(fontWeight = if (attention) FontWeight.Medium else FontWeight.Normal),
                            color = if (attention) colors.primaryInk else colors.ink2,
                            maxLines = 1,
                        )
                    }
                    Spacer(Modifier.weight(1f))
                    if (pushInlineAction != null) {
                        Row(
                            modifier = Modifier
                                .clip(RoundedCornerShape(9.dp))
                                .background(colors.subtle)
                                .clickable(enabled = !pushing) { onPushAction(pushInlineAction) }
                                .padding(horizontal = 10.dp, vertical = 5.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(5.dp),
                        ) {
                            if (pushing) {
                                DotMatrix(size = 12.dp, color = colors.control, animated = true)
                            } else {
                                KettuIconView(icon = KettuIcon.ArrowUp, size = 13.dp, tint = colors.primaryInk)
                            }
                            Text(
                                text = when (pushInlineAction) {
                                    GitNextStep.Action.PUSH -> KettuStrings.t("Push")
                                    GitNextStep.Action.PUBLISH_BRANCH -> KettuStrings.t("Publish")
                                    else -> KettuStrings.t("Publish…")
                                },
                                style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                                color = colors.primaryInk,
                            )
                        }
                    }
                }
            }
        }

        shownPushed.forEachIndexed { idx, commit ->
            val hasBase = status.defaultBranch != null && status.head.branch != status.defaultBranch
            ExpandableCommitRow(
                commit = commit,
                isFirst = false,
                isLast = idx == shownPushed.lastIndex && pushed.size == shownPushed.size && !hasBase,
                expanded = expandedCommits[commit.oid] == true,
                details = commitDetailsMap[commit.oid],
                onToggle = { onToggleCommit(commit) },
                onOpenFile = onOpenFile,
            )
        }

        if (pushed.size > shownPushed.size) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable(onClick = onShowAll)
                    .padding(horizontal = 14.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Box(modifier = Modifier.width(16.dp), contentAlignment = Alignment.Center) {
                    Box(modifier = Modifier.size(5.dp).clip(CircleShape).background(colors.faint))
                }
                Text(
                    text = KettuStrings.tf("%lld more pushed commits", pushed.size - shownPushed.size),
                    style = KettuType.facts,
                    color = colors.ink3,
                )
            }
        }

        val base = status.defaultBranch
        if (base != null && status.head.branch != base) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 14.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Box(modifier = Modifier.width(16.dp), contentAlignment = Alignment.Center) {
                    Box(
                        modifier = Modifier
                            .size(11.dp)
                            .clip(RoundedCornerShape(3.dp))
                            .background(colors.subtle)
                            .border(1.5.dp, colors.faint, RoundedCornerShape(3.dp)),
                    )
                }
                Text(
                    text = KettuStrings.tf("from %@", base),
                    style = KettuType.facts,
                    color = colors.ink3,
                )
            }
        }
    }
}

@Composable
private fun ExpandableCommitRow(
    commit: CommitSummary,
    isFirst: Boolean,
    isLast: Boolean,
    expanded: Boolean,
    details: CommitDetails?,
    onToggle: () -> Unit,
    onOpenFile: (String) -> Unit,
) {
    val colors = Palette.colors
    Column(modifier = Modifier.fillMaxWidth()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clickable(onClick = onToggle)
                .padding(horizontal = 14.dp, vertical = 7.dp),
            verticalAlignment = Alignment.Top,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.width(16.dp)) {
                Box(
                    modifier = Modifier
                        .width(1.5.dp)
                        .height(6.dp)
                        .background(if (isFirst) Color.Transparent else colors.lineStrong),
                )
                Box(
                    modifier = Modifier
                        .size(11.dp)
                        .clip(CircleShape)
                        .background(if (commit.pushed) colors.ink3 else colors.app)
                        .then(
                            if (!commit.pushed) Modifier.border(2.dp, colors.control, CircleShape)
                            else Modifier,
                        ),
                )
                if (!isLast) {
                    Box(
                        modifier = Modifier
                            .width(1.5.dp)
                            .height(20.dp)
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
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(text = commit.oid.take(7), style = KettuType.tag, color = colors.control)
                    Text(text = formatCommitDate(commit.authoredAt), style = KettuType.tag, color = colors.ink3)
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
                verticalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                if (details == null) {
                    DotMatrix(size = 14.dp, color = colors.fox, animated = true)
                } else {
                    if (!details.body.isNullOrBlank()) {
                        Text(text = details.body!!, style = KettuType.facts, color = colors.ink2)
                    }
                    details.files.forEach { ch ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(8.dp))
                                .clickable { onOpenFile(ch.path) }
                                .padding(horizontal = 6.dp, vertical = 5.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            GitStatusBadge(status = ch.status)
                            Text(
                                text = ch.path,
                                style = KettuType.facts,
                                color = colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f),
                            )
                            DiffCountsView(insertions = ch.insertions ?: 0, deletions = ch.deletions ?: 0)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun NextStepDockBar(
    step: GitNextStep,
    status: GitStatus,
    busyAction: String?,
    copied: Boolean,
    onPerform: (GitNextStep.Action) -> Unit,
) {
    val colors = Palette.colors
    val (title, note) = nextStepWords(step, status)
    val (icon, tint, tintBg) = nextStepMark(step, colors)
    val handsOff = listOfNotNull(step.primary, step.secondary).any {
        it.action == GitNextStep.Action.HAND_OFF_FIX ||
            it.action == GitNextStep.Action.HAND_OFF_CONFLICTS ||
            it.action == GitNextStep.Action.HAND_OFF_REBASE
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 12.dp, vertical = 8.dp)
            .kettuGlass(shape = RoundedCornerShape(20.dp), style = KettuGlassStyle.Tray)
            .padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(34.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .background(tintBg),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(icon = icon, size = 18.dp, tint = tint)
            }
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = title,
                    style = KettuType.rowTitle.copy(fontWeight = FontWeight.Medium),
                    color = colors.ink,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    text = note,
                    style = KettuType.facts,
                    color = colors.ink3,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }

        val primary = step.primary
        val secondary = step.secondary
        if (primary != null) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (secondary != null) {
                    KettuButton(
                        text = nextStepButtonLabel(secondary, step, status, copied),
                        icon = nextStepButtonIcon(secondary.action, copied),
                        style = KettuButtonStyle.Subtle,
                        enabled = secondary.enabled && busyAction == null,
                        onClick = { onPerform(secondary.action) },
                        modifier = Modifier.weight(1f),
                    )
                }
                KettuButton(
                    text = nextStepButtonLabel(primary, step, status, copied),
                    icon = nextStepButtonIcon(primary.action, copied),
                    style = KettuButtonStyle.Primary,
                    enabled = primary.enabled && busyAction == null,
                    onClick = { onPerform(primary.action) },
                    modifier = Modifier.weight(1f),
                )
            }
        }

        if (handsOff) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                KettuIconView(icon = KettuIcon.Chat, size = 13.dp, tint = colors.ink3)
                Text(
                    text = KettuStrings.t("Puts a sentence in the composer. Sends nothing."),
                    style = KettuType.tag,
                    color = colors.ink3,
                )
            }
        }
    }
}

// ============================================================================
// Modal Sheets: Commit, Create Pull Request, Switch Branch
// ============================================================================

@Composable
private fun CommitModalSheet(
    host: HostModel,
    projectPath: String,
    status: GitStatus,
    files: List<ChangedFile>,
    unticked: Set<String>,
    andPushLead: Boolean,
    busy: Boolean,
    onToggleTick: (String) -> Unit,
    onCommit: (message: String, pushAfter: Boolean) -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    var subject by remember { mutableStateOf("") }
    var details by remember { mutableStateOf("") }
    var draftedPair by remember { mutableStateOf<Pair<String, String>?>(null) }
    var drafting by remember { mutableStateOf(false) }

    val ticked = remember(files, unticked) { files.filter { it.path !in unticked } }
    val canPush = status.pushTarget != null
    val fullMessage = remember(subject, details) {
        val h = subject.trim()
        val b = details.trim()
        if (b.isEmpty()) h else "$h\n\n$b"
    }
    val ready = subject.trim().isNotEmpty() && ticked.isNotEmpty() && !busy

    suspend fun draftMessage(force: Boolean = false) {
        if ((!force && subject.isNotEmpty()) || ticked.isEmpty()) return
        drafting = true
        runCatching { host.client.gitCommitMessage(projectPath, ticked.map { it.path }) }
            .onSuccess { raw ->
                val parts = raw.split("\n", limit = 2)
                val head = parts.firstOrNull().orEmpty().trim()
                val body = parts.getOrNull(1).orEmpty().trim()
                subject = head
                details = body
                draftedPair = head to body
            }
        drafting = false
    }

    LaunchedEffect(Unit) { draftMessage(force = false) }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .imePadding()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(
            text = KettuStrings.tf("Commit to %@", status.head.branch.orEmpty()),
            style = KettuType.navTitle,
            color = colors.ink,
        )

        // Message card with redraft button in corner
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(12.dp))
                .background(colors.subtle)
                .border(0.5.dp, colors.line, RoundedCornerShape(12.dp))
                .padding(12.dp),
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.padding(end = 36.dp)) {
                Box {
                    if (subject.isEmpty()) {
                        Text(KettuStrings.t("Summary"), style = KettuType.rowTitle, color = colors.faint)
                    }
                    BasicTextField(
                        value = subject,
                        onValueChange = { subject = it },
                        textStyle = KettuType.rowTitle.copy(color = colors.ink, fontWeight = FontWeight.Medium),
                        cursorBrush = SolidColor(colors.control),
                        maxLines = 3,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                Box {
                    if (details.isEmpty()) {
                        Text(KettuStrings.t("Description"), style = KettuType.body, color = colors.faint)
                    }
                    BasicTextField(
                        value = details,
                        onValueChange = { details = it },
                        textStyle = KettuType.body.copy(color = colors.ink2),
                        cursorBrush = SolidColor(colors.control),
                        maxLines = 6,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
            Box(
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .size(30.dp)
                    .clip(RoundedCornerShape(9.dp))
                    .background(colors.card)
                    .clickable(enabled = !drafting && ticked.isNotEmpty()) {
                        scope.launch { draftMessage(force = true) }
                    },
                contentAlignment = Alignment.Center,
            ) {
                if (drafting) {
                    DotMatrix(size = 13.dp, color = colors.fox, animated = true)
                } else {
                    KettuIconView(icon = KettuIcon.Refresh, size = 15.dp, tint = colors.iconInk)
                }
            }
        }

        val unchangedDraft = draftedPair?.let { it.first == subject && it.second == details } == true
        if (drafting || unchangedDraft) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                KettuIconView(icon = KettuIcon.Sparkles, size = 13.dp, tint = colors.ink3)
                Text(
                    text = if (drafting) KettuStrings.t("Drafting…") else KettuStrings.t("Drafted from the ticked files"),
                    style = KettuType.tag,
                    color = colors.ink3,
                )
            }
        }

        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(text = KettuStrings.t("Files"), style = KettuType.section, color = colors.ink3)
            Spacer(Modifier.weight(1f))
            Text(
                text = KettuStrings.tf("%lld of %lld files", ticked.size, files.size),
                style = KettuType.tag,
                color = colors.ink3,
            )
        }

        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            files.forEach { file ->
                val isTicked = file.path !in unticked
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(8.dp))
                        .clickable { onToggleTick(file.path) }
                        .padding(vertical = 6.dp, horizontal = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    GitTickBox(checked = isTicked, onClick = { onToggleTick(file.path) })
                    GitStatusBadge(status = file.status)
                    Text(
                        text = FilePath.name(file.path),
                        style = KettuType.body,
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    DiffCountsView(insertions = file.insertions ?: 0, deletions = file.deletions ?: 0)
                }
            }
        }

        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (canPush) {
                KettuButton(
                    text = if (status.upstream == null) KettuStrings.t("Commit and publish branch") else KettuStrings.t("Commit and push"),
                    icon = KettuIcon.ArrowUp,
                    style = if (andPushLead) KettuButtonStyle.Primary else KettuButtonStyle.Subtle,
                    enabled = ready,
                    onClick = { onCommit(fullMessage, true) },
                    modifier = Modifier.weight(1f),
                )
            }
            KettuButton(
                text = KettuStrings.t("Commit"),
                style = if (andPushLead && canPush) KettuButtonStyle.Subtle else KettuButtonStyle.Primary,
                enabled = ready,
                onClick = { onCommit(fullMessage, false) },
                modifier = Modifier.weight(1f),
            )
        }
        Spacer(Modifier.height(10.dp))
    }
}

@Composable
private fun CreatePullRequestModalSheet(
    host: HostModel,
    projectPath: String,
    status: GitStatus,
    branches: List<String>,
    onCreated: (PullRequest) -> Unit,
    onError: (String) -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val headBranch = status.head.branch.orEmpty()
    val defaultBase = status.defaultBranch ?: "main"

    var title by remember { mutableStateOf(suggestPrTitle(headBranch, status.commits.map { it.subject })) }
    var body by remember { mutableStateOf("") }
    var base by remember { mutableStateOf(defaultBase) }
    var draft by remember { mutableStateOf(false) }
    var drafting by remember { mutableStateOf(false) }
    var creating by remember { mutableStateOf(false) }
    val unpushed = status.upstream?.ahead ?: 0

    LaunchedEffect(base) {
        if (base.isEmpty() || base == headBranch) return@LaunchedEffect
        drafting = true
        runCatching { host.client.gitPullRequestDraft(projectPath, base) }
            .onSuccess { drafted ->
                if (drafted.title.isNotBlank()) title = drafted.title
                if (drafted.body.isNotBlank()) body = drafted.body
            }
        drafting = false
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .imePadding()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(text = KettuStrings.t("Create pull request"), style = KettuType.navTitle, color = colors.ink)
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
            maxLines = 7,
            label = { Text(KettuStrings.t("Description")) },
            modifier = Modifier.fillMaxWidth(),
        )
        if (drafting) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                DotMatrix(size = 12.dp, color = colors.fox, animated = true)
                Text(text = KettuStrings.t("Drafting…"), style = KettuType.tag, color = colors.ink3)
            }
        }
        val baseChoices = remember(branches, base) { (branches + base).filter { it.isNotEmpty() }.distinct().sorted() }
        if (baseChoices.isNotEmpty()) {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(text = KettuStrings.t("Base"), style = KettuType.section, color = colors.ink3)
                Row(
                    modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    baseChoices.forEach { b ->
                        val selected = b == base
                        Box(
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(if (selected) colors.primaryBg else colors.subtle)
                                .clickable { base = b }
                                .padding(horizontal = 12.dp, vertical = 6.dp),
                        ) {
                            Text(
                                text = b,
                                style = KettuType.tag.copy(fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal),
                                color = if (selected) colors.primaryInk else colors.ink2,
                            )
                        }
                    }
                }
            }
        }
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(12.dp))
                .background(colors.subtle)
                .kettuSwitchRow(
                    checked = draft,
                    onCheckedChange = { draft = it },
                )
                .padding(horizontal = 12.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = KettuStrings.t("Open as a draft"),
                style = KettuType.rowTitle,
                color = colors.ink,
                modifier = Modifier.weight(1f),
            )
            KettuSwitch(checked = draft, onCheckedChange = { draft = it }, decorative = true)
        }
        if (unpushed > 0) {
            Text(
                text = KettuStrings.t("Pushes first, since the branch has commits that aren't on GitHub."),
                style = KettuType.facts,
                color = colors.ink3,
            )
        }
        KettuButton(
            text = KettuStrings.t("Create pull request"),
            icon = KettuIcon.Pr,
            enabled = !creating && title.trim().isNotEmpty() && base.isNotEmpty() && base != headBranch,
            onClick = {
                creating = true
                scope.launch {
                    runCatching {
                        if (unpushed > 0) {
                            val target = status.pushTarget
                            if (status.upstream == null && target?.remote != null) {
                                host.client.gitPublishBranch(projectPath, target.remote!!)
                            } else if (target?.remote != null && target.branch != null) {
                                host.client.gitPush(projectPath, target.remote!!, target.branch!!)
                            }
                        }
                        val created = host.client.gitCreatePullRequest(
                            projectPath = projectPath,
                            title = title.trim(),
                            body = body.trim(),
                            base = base,
                            draft = draft,
                        )
                        onCreated(created)
                    }.onFailure { err ->
                        onError(err.message ?: KettuStrings.t("Couldn't create pull request"))
                    }
                    creating = false
                }
            },
            modifier = Modifier.fillMaxWidth(),
        )
        Spacer(Modifier.height(10.dp))
    }
}

@Composable
private fun SwitchBranchModalSheet(
    currentBranch: String?,
    defaultBranch: String?,
    sessionBranch: String?,
    branches: List<BranchInfo>,
    busy: Boolean,
    onSwitch: (name: String, create: Boolean) -> Unit,
) {
    val colors = Palette.colors
    var query by remember { mutableStateOf("") }
    var showNewDialog by remember { mutableStateOf(false) }
    var newName by remember { mutableStateOf("") }

    val trimmed = query.trim()
    val filtered = remember(branches, trimmed) {
        if (trimmed.isEmpty()) branches else branches.filter { it.name.contains(trimmed, ignoreCase = true) }
    }
    val exactMatch = remember(branches, trimmed) { branches.any { it.name == trimmed } }
    val ownBranch = remember(filtered, sessionBranch) { sessionBranch?.let { sb -> filtered.firstOrNull { it.name == sb } } }
    val recentBranches = remember(filtered, sessionBranch) { filtered.filter { it.name != sessionBranch } }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .imePadding()
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Text(text = KettuStrings.t("Switch branch"), style = KettuType.navTitle, color = colors.ink)
        OutlinedTextField(
            value = query,
            onValueChange = { query = it },
            singleLine = true,
            placeholder = { Text(KettuStrings.t("Find or create a branch")) },
            modifier = Modifier.fillMaxWidth(),
        )
        LazyColumn(
            modifier = Modifier.fillMaxWidth().height(340.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            if (trimmed.isNotEmpty() && !exactMatch) {
                item(key = "create_inline") {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(10.dp))
                            .background(colors.primaryBg)
                            .clickable(enabled = !busy) { onSwitch(trimmed, true) }
                            .padding(horizontal = 12.dp, vertical = 11.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.Plus, size = 16.dp, tint = colors.primaryInk)
                        Text(
                            text = KettuStrings.tf("Create %@ from here", trimmed),
                            style = KettuType.rowTitle.copy(fontWeight = FontWeight.Medium),
                            color = colors.primaryInk,
                        )
                    }
                }
            }
            if (ownBranch != null) {
                item(key = "sec_session") {
                    KettuSectionHeader(title = KettuStrings.t("This session"))
                }
                item(key = "own:${ownBranch.name}") {
                    BranchListRow(ownBranch, defaultBranch, busy) { onSwitch(ownBranch.name, false) }
                }
            }
            if (recentBranches.isNotEmpty()) {
                item(key = "sec_recent") {
                    KettuSectionHeader(title = KettuStrings.t("Recent"))
                }
                items(LazyListKeyUtils.deduplicateByKey(recentBranches) { it.name }, key = { "recent:${it.name}" }) { b ->
                    BranchListRow(b, defaultBranch, busy) { onSwitch(b.name, false) }
                }
            }
            item(key = "new_branch_btn") {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .clickable(enabled = !busy) {
                            newName = ""
                            showNewDialog = true
                        }
                        .padding(horizontal = 12.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Plus, size = 16.dp, tint = colors.control)
                    Text(text = KettuStrings.t("New branch from here…"), style = KettuType.rowTitle, color = colors.control)
                }
            }
        }
    }

    if (showNewDialog) {
        val candidate = newName.trim()
        AlertDialog(
            onDismissRequest = { showNewDialog = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("New branch"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        text = KettuStrings.tf("Starts from %@ and switches to it; uncommitted changes come along.", currentBranch.orEmpty()),
                        style = KettuType.facts,
                        color = colors.ink2,
                    )
                    OutlinedTextField(
                        value = newName,
                        onValueChange = { newName = it },
                        singleLine = true,
                        placeholder = { Text(KettuStrings.t("Name")) },
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            },
            confirmButton = {
                TextButton(
                    enabled = candidate.isNotEmpty(),
                    onClick = {
                        showNewDialog = false
                        onSwitch(candidate, true)
                    },
                ) {
                    Text(KettuStrings.t("Create branch"), color = if (candidate.isNotEmpty()) colors.control else colors.disabled)
                }
            },
            dismissButton = {
                TextButton(onClick = { showNewDialog = false }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }
}

@Composable
private fun BranchListRow(
    branch: BranchInfo,
    defaultBranch: String?,
    busy: Boolean,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val elsewhere = branch.worktree != null && !branch.current
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .alpha(if (elsewhere) 0.45f else 1f)
            .clickable(enabled = !elsewhere && !branch.current && !busy, onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        KettuIconView(icon = KettuIcon.Branch, size = 16.dp, tint = colors.ink3)
        Text(
            text = branch.name,
            style = KettuType.rowTitle,
            color = colors.ink,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        if (branch.name == defaultBranch) {
            Text(text = KettuStrings.t("default"), style = KettuType.tag, color = colors.ink3)
        } else if (elsewhere) {
            Text(text = KettuStrings.t("in a worktree"), style = KettuType.tag, color = colors.ink3)
        }
        if (branch.current) {
            KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control)
        }
    }
}

// ============================================================================
// Diff Line & Hunk Components
// ============================================================================

@Composable
private fun DiffHunkHeaderRow(header: String) {
    val colors = Palette.colors
    Text(
        text = header,
        fontFamily = KettuMonoFont,
        fontSize = 11.sp,
        color = colors.ink3,
        maxLines = 1,
        modifier = Modifier
            .fillMaxWidth()
            .background(colors.subtle)
            .padding(horizontal = 12.dp, vertical = 5.dp),
    )
}

@Composable
private fun DiffGapRow(hiddenCount: Int, onExpand: () -> Unit) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(colors.app)
            .clickable(onClick = onExpand)
            .padding(horizontal = 12.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        KettuIconView(icon = KettuIcon.UpDown, size = 14.dp, tint = colors.ink3)
        Text(
            text = KettuStrings.tf("Show %lld unchanged lines", hiddenCount),
            style = KettuType.tag,
            color = colors.ink3,
        )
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
    val edgeColor = when (line.kind) {
        DiffLine.Kind.ADDED -> colors.ghOpen
        DiffLine.Kind.REMOVED -> colors.ghClosed
        DiffLine.Kind.CONTEXT -> Color.Transparent
    }
    val sign = when (line.kind) {
        DiffLine.Kind.ADDED -> "+"
        DiffLine.Kind.REMOVED -> "−"
        DiffLine.Kind.CONTEXT -> " "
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
        Box(
            modifier = Modifier
                .width(3.dp)
                .height(20.dp)
                .background(edgeColor),
        )
        Text(
            text = (line.oldNumber?.toString() ?: "").padStart(gutterDigits, ' '),
            fontFamily = KettuMonoFont,
            fontSize = 10.5.sp,
            color = colors.faint,
            textAlign = TextAlign.End,
            modifier = Modifier.padding(start = 5.dp, end = 5.dp),
        )
        Text(
            text = (line.newNumber?.toString() ?: "").padStart(gutterDigits, ' '),
            fontFamily = KettuMonoFont,
            fontSize = 10.5.sp,
            color = colors.faint,
            textAlign = TextAlign.End,
            modifier = Modifier.padding(end = 6.dp),
        )
        Text(
            text = sign,
            fontFamily = KettuMonoFont,
            fontSize = 11.5.sp,
            fontWeight = FontWeight.SemiBold,
            color = if (line.kind == DiffLine.Kind.CONTEXT) colors.faint else edgeColor,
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
// Git Copy & Formatting Helpers (aligned with iOS GitWords.swift)
// ============================================================================

private fun journeyStepLabel(label: GitJourneyStep.Label): String = when (label) {
    GitJourneyStep.Label.Uncommitted -> KettuStrings.t("Changes")
    GitJourneyStep.Label.Conflicts -> KettuStrings.t("Conflicts")
    GitJourneyStep.Label.Local -> KettuStrings.t("Not pushed")
    GitJourneyStep.Label.ToPull -> KettuStrings.t("To pull")
    GitJourneyStep.Label.Pushed -> KettuStrings.t("Pushed")
    GitJourneyStep.Label.Remote -> KettuStrings.t("Remote")
    GitJourneyStep.Label.Pr -> KettuStrings.t("PR")
    is GitJourneyStep.Label.PrNumber -> "PR #${label.number}"
    GitJourneyStep.Label.Merge -> KettuStrings.t("Merge")
    GitJourneyStep.Label.Merged -> KettuStrings.t("Merged")
}

private fun journeyStepNote(note: GitJourneyStep.Note?): String = when (note) {
    null -> ""
    is GitJourneyStep.Note.Files -> filesText(note.count)
    is GitJourneyStep.Note.Commits -> KettuStrings.tf("%lld commits", note.count)
    GitJourneyStep.Note.Published -> KettuStrings.t("Published")
    GitJourneyStep.Note.NotPublished -> KettuStrings.t("Not published")
    GitJourneyStep.Note.SignIn -> KettuStrings.t("Sign in")
    GitJourneyStep.Note.InstallGh -> KettuStrings.t("Needs gh")
    GitJourneyStep.Note.Passed -> KettuStrings.t("Passed")
    GitJourneyStep.Note.Draft -> KettuStrings.t("Draft")
    GitJourneyStep.Note.Closed -> KettuStrings.t("Closed")
    GitJourneyStep.Note.Open -> KettuStrings.t("Open (state)")
    GitJourneyStep.Note.Ready -> KettuStrings.t("Ready")
    is GitJourneyStep.Note.CheckFailed -> KettuStrings.tf("%@ failed", note.name)
    is GitJourneyStep.Note.ChecksPassed -> KettuStrings.tf("%lld/%lld passed", note.passed, note.total)
    is GitJourneyStep.Note.At -> formatCommitDate(note.millis)
}

private fun nextStepWords(step: GitNextStep, status: GitStatus): Pair<String, String> {
    val v = step.values
    val opName = when (step.operation) {
        GitStatus.Operation.Kind.MERGE -> KettuStrings.t("Merge")
        GitStatus.Operation.Kind.REBASE -> KettuStrings.t("Rebase")
        GitStatus.Operation.Kind.CHERRY_PICK -> KettuStrings.t("Cherry-pick")
        GitStatus.Operation.Kind.REVERT -> KettuStrings.t("Revert")
        else -> KettuStrings.t("The operation")
    }
    return when (step.kind) {
        GitNextStep.Kind.CONFLICTS -> {
            val title = if (step.operation != null) {
                if (v.count == 1) {
                    KettuStrings.tf("%@ stopped on 1 conflicting file", opName)
                } else {
                    KettuStrings.tf("%@ stopped on %lld conflicting files", opName, v.count)
                }
            } else {
                KettuStrings.tf("%lld files have conflicts", v.count)
            }
            title to KettuStrings.t("Resolve them and carry on. Kettu doesn't merge changes for you.")
        }
        GitNextStep.Kind.CONTINUE -> {
            KettuStrings.tf("%@ is waiting to continue", opName) to
                KettuStrings.t("The conflicts are resolved. Continue it from the terminal.")
        }
        GitNextStep.Kind.COMMIT -> {
            val counts = if (v.insertions + v.deletions > 0) "+${v.insertions} −${v.deletions}" else ""
            val ctx = when (v.context) {
                "checks" -> KettuStrings.tf("%@ failed on the pull request, push the fix with it", v.name)
                "unpublished" -> KettuStrings.t("new branch, not pushed yet")
                else -> ""
            }
            val note = listOf(counts, ctx).filter { it.isNotEmpty() }.joinToString(" · ")
                .ifEmpty { KettuStrings.t("Not committed yet") }
            KettuStrings.tf("Commit %lld changed files", v.count) to note
        }
        GitNextStep.Kind.NO_BRANCH -> {
            if (step.variant == "detached") {
                KettuStrings.t("Detached HEAD") to KettuStrings.t("Check out a branch to pull or push.")
            } else {
                KettuStrings.t("No commits yet") to KettuStrings.t("The first commit starts the branch.")
            }
        }
        GitNextStep.Kind.PUBLISH_REPO -> {
            val note = when (step.primary?.reason) {
                GitSyncReason.GH_MISSING -> KettuStrings.t("Install the GitHub CLI to publish this repository to GitHub.")
                GitSyncReason.GH_SIGNED_OUT -> KettuStrings.t("Sign in to the GitHub CLI with gh auth login to publish this repository.")
                else -> KettuStrings.t("Publish creates a GitHub repository and pushes this branch.")
            }
            KettuStrings.t("Publish this repository to GitHub") to note
        }
        GitNextStep.Kind.BLOCKED -> {
            KettuStrings.t("This branch can't be pushed from here") to
                KettuStrings.t("Push from the terminal, naming where it goes.")
        }
        GitNextStep.Kind.DIVERGED -> {
            KettuStrings.tf("This branch and %@ have each moved on", v.upstream) to
                KettuStrings.t("Pull only fast-forwards and push never forces, so rebase or merge first.")
        }
        GitNextStep.Kind.PULL -> {
            KettuStrings.tf("Pull %lld new commits", v.count) to
                KettuStrings.tf("%@ has commits this branch doesn't.", v.upstream)
        }
        GitNextStep.Kind.PUSH -> {
            val note = when (step.variant) {
                "pr" -> KettuStrings.t("Push first, then open a pull request.")
                "updatesPr" -> KettuStrings.tf("Pull request #%lld updates with the push.", v.number)
                else -> if (v.count == 1) {
                    KettuStrings.t("It is only on this computer.")
                } else {
                    KettuStrings.t("They are only on this computer.")
                }
            }
            val title = if (v.count == 1) {
                KettuStrings.tf("Push 1 commit to %@", v.remote)
            } else {
                KettuStrings.tf("Push %lld commits to %@", v.count, v.remote)
            }
            title to note
        }
        GitNextStep.Kind.PUBLISH_BRANCH -> {
            KettuStrings.tf("Publish the branch to %@", v.remote) to
                KettuStrings.tf("%lld commits are only on this computer.", v.count)
        }
        GitNextStep.Kind.CREATE_PR -> {
            val note = if (step.variant == null) {
                KettuStrings.tf("Open one into %@ to get checks and a review.", v.base)
            } else {
                KettuStrings.tf("Open one into %@ on GitHub.", v.base)
            }
            KettuStrings.t("Create a pull request") to note
        }
        GitNextStep.Kind.FIX_CHECKS -> {
            val title = if (v.count > 1) {
                KettuStrings.tf("%lld checks failed", v.count)
            } else {
                KettuStrings.tf("The %@ check failed", v.name)
            }
            title to KettuStrings.tf("Pull request #%lld can't merge until they pass.", v.number)
        }
        GitNextStep.Kind.WAITING -> {
            when (GitWaitingReason.entries.firstOrNull { it.rawValue == step.variant }) {
                GitWaitingReason.DRAFT -> KettuStrings.t("The pull request is a draft") to KettuStrings.t("Mark it ready for review on GitHub.")
                GitWaitingReason.CONFLICTS -> KettuStrings.tf("Conflicts with %@", v.base) to KettuStrings.t("They need resolving before it can merge.")
                GitWaitingReason.CHECKS -> KettuStrings.t("Waiting for checks") to KettuStrings.t("It can merge once they pass.")
                GitWaitingReason.REVIEW -> KettuStrings.t("Waiting for a review") to KettuStrings.t("It can merge once it is approved.")
                GitWaitingReason.CHANGES -> KettuStrings.t("Changes were requested") to KettuStrings.t("Address them, then ask for another review.")
                else -> KettuStrings.t("The pull request can't merge yet") to KettuStrings.t("Open it on GitHub to see what blocks it.")
            }
        }
        GitNextStep.Kind.MERGE -> {
            val parts = listOfNotNull(
                if (v.count > 0) KettuStrings.tf("%lld checks passed", v.count) else null,
                if (v.approved) KettuStrings.t("approved") else null,
                KettuStrings.tf("no conflicts with %@", v.base),
            ).joinToString(" · ")
            KettuStrings.t("Ready to merge") to parts
        }
        GitNextStep.Kind.MERGED -> {
            KettuStrings.tf("Merged into %@", v.base) to KettuStrings.tf("This branch's work is in %@.", v.base)
        }
        GitNextStep.Kind.CLOSED -> {
            KettuStrings.t("The pull request was closed") to KettuStrings.t("It was closed without merging.")
        }
        GitNextStep.Kind.UP_TO_DATE -> {
            val note = if (step.variant == "synced") {
                KettuStrings.tf("Up to date with %@.", v.upstream)
            } else {
                KettuStrings.tf("Changes you make on %@ show up here.", status.head.branch.orEmpty())
            }
            KettuStrings.t("All up to date") to note
        }
    }
}

private fun nextStepMark(
    step: GitNextStep,
    colors: cn.sparkon.tutti.theme.KettuColors,
): Triple<KettuIcon, Color, Color> {
    val icon = when (step.kind) {
        GitNextStep.Kind.CONFLICTS, GitNextStep.Kind.CONTINUE, GitNextStep.Kind.BLOCKED -> KettuIcon.Alert
        GitNextStep.Kind.COMMIT -> KettuIcon.Commit
        GitNextStep.Kind.NO_BRANCH, GitNextStep.Kind.DIVERGED -> KettuIcon.Branch
        GitNextStep.Kind.PUBLISH_REPO, GitNextStep.Kind.PUBLISH_BRANCH -> KettuIcon.Upload
        GitNextStep.Kind.PULL -> KettuIcon.ArrowDown
        GitNextStep.Kind.PUSH -> KettuIcon.ArrowUp
        GitNextStep.Kind.CREATE_PR -> KettuIcon.Pr
        GitNextStep.Kind.FIX_CHECKS -> KettuIcon.XCircle
        GitNextStep.Kind.WAITING -> KettuIcon.Clock
        GitNextStep.Kind.MERGE, GitNextStep.Kind.UP_TO_DATE -> KettuIcon.CheckCircle
        GitNextStep.Kind.MERGED -> KettuIcon.Merge
        GitNextStep.Kind.CLOSED -> KettuIcon.PrClosed
    }
    return when (step.tone) {
        GitNextStep.Tone.PRIMARY -> Triple(icon, colors.primaryInk, colors.primaryBg)
        GitNextStep.Tone.DANGER -> Triple(icon, colors.dangerStrong, colors.dangerTint)
        GitNextStep.Tone.WARNING -> Triple(icon, colors.warning, colors.warningTint)
        GitNextStep.Tone.SUCCESS -> Triple(icon, colors.ok, colors.ok.copy(alpha = 0.14f))
        GitNextStep.Tone.MERGED -> Triple(icon, colors.ghMerged, colors.ghMerged.copy(alpha = 0.14f))
        GitNextStep.Tone.QUIET -> Triple(icon, colors.ink2, colors.subtle)
    }
}

private fun nextStepButtonLabel(
    button: GitNextStep.Button,
    step: GitNextStep,
    status: GitStatus,
    copied: Boolean,
): String = when (button.action) {
    GitNextStep.Action.COMMIT -> KettuStrings.t("Commit…")
    GitNextStep.Action.COMMIT_AND_PUSH -> if (step.variant == "publish") {
        KettuStrings.t("Commit and publish branch")
    } else {
        KettuStrings.t("Commit and push")
    }
    GitNextStep.Action.HAND_OFF_CONFLICTS -> KettuStrings.t("Ask the agent to resolve")
    GitNextStep.Action.HAND_OFF_REBASE -> KettuStrings.t("Ask the agent to rebase")
    GitNextStep.Action.HAND_OFF_FIX -> KettuStrings.t("Ask the agent to fix")
    GitNextStep.Action.COPY_CONTINUE -> if (copied) KettuStrings.t("Copied") else KettuStrings.tf("Copy %@", status.continueCommand.orEmpty())
    GitNextStep.Action.PULL -> if (button.count > 0 && step.kind == GitNextStep.Kind.DIVERGED) {
        KettuStrings.tf("Pull %lld", button.count)
    } else {
        KettuStrings.t("Pull")
    }
    GitNextStep.Action.PUSH -> KettuStrings.tf("Push %lld commits", button.count)
    GitNextStep.Action.PUBLISH_BRANCH -> KettuStrings.t("Publish branch")
    GitNextStep.Action.PUBLISH_REPO -> KettuStrings.t("Publish…")
    GitNextStep.Action.CREATE_PR -> KettuStrings.t("Create pull request…")
    GitNextStep.Action.OPEN_COMPARE -> KettuStrings.t("Open on GitHub")
    GitNextStep.Action.OPEN_PR -> when (step.kind) {
        GitNextStep.Kind.MERGED -> KettuStrings.t("View pull request")
        GitNextStep.Kind.MERGE -> KettuStrings.t("Open pull request")
        else -> KettuStrings.t("Open on GitHub")
    }
    GitNextStep.Action.MERGE_ON_GITHUB -> KettuStrings.t("Merge on GitHub")
    GitNextStep.Action.SWITCH_DEFAULT -> KettuStrings.tf("Switch to %@", step.values.base)
}

private fun nextStepButtonIcon(action: GitNextStep.Action, copied: Boolean): KettuIcon? = when (action) {
    GitNextStep.Action.COMMIT -> null
    GitNextStep.Action.COMMIT_AND_PUSH,
    GitNextStep.Action.PUSH,
    GitNextStep.Action.PUBLISH_BRANCH,
    GitNextStep.Action.PUBLISH_REPO,
    -> KettuIcon.ArrowUp
    GitNextStep.Action.HAND_OFF_CONFLICTS,
    GitNextStep.Action.HAND_OFF_REBASE,
    GitNextStep.Action.HAND_OFF_FIX,
    -> KettuIcon.Magic
    GitNextStep.Action.COPY_CONTINUE -> if (copied) KettuIcon.Check else KettuIcon.Copy
    GitNextStep.Action.PULL -> KettuIcon.ArrowDown
    GitNextStep.Action.CREATE_PR -> KettuIcon.Pr
    GitNextStep.Action.OPEN_COMPARE,
    GitNextStep.Action.OPEN_PR,
    GitNextStep.Action.MERGE_ON_GITHUB,
    -> KettuIcon.External
    GitNextStep.Action.SWITCH_DEFAULT -> KettuIcon.Branch
}

private fun buildHandOffPrompt(
    action: GitNextStep.Action,
    status: GitStatus,
    pr: PullRequest?,
    files: List<ChangedFile>,
): String? {
    val branch = status.head.branch.orEmpty()
    return when (action) {
        GitNextStep.Action.HAND_OFF_FIX -> {
            val currentPr = pr ?: return null
            val names = currentPr.failingRuns
            if (names.size > 1) {
                KettuStrings.tf(
                    "These checks failed on pull request #%lld: %@. Please read their logs and fix them.",
                    currentPr.number,
                    names.take(4).joinToString(", "),
                )
            } else {
                KettuStrings.tf(
                    "The %@ check failed on pull request #%lld. Please read its log and fix it.",
                    names.firstOrNull().orEmpty(),
                    currentPr.number,
                )
            }
        }
        GitNextStep.Action.HAND_OFF_CONFLICTS -> {
            val conflicted = files.filter { it.status == ChangeStatus.CONFLICTED }
            val named = conflicted.take(5).joinToString(", ") { it.path }
            if (named.isEmpty()) {
                KettuStrings.tf("%@ has conflicts. Please resolve them.", branch)
            } else {
                KettuStrings.tf("%@ has conflicts in %@. Please resolve them.", branch, named)
            }
        }
        GitNextStep.Action.HAND_OFF_REBASE -> {
            val upstream = status.upstream?.name.orEmpty()
            KettuStrings.tf(
                "%@ and %@ have each gained commits. Please rebase %@ onto %@ and resolve any conflicts.",
                branch,
                upstream,
                branch,
                upstream,
            )
        }
        else -> null
    }
}

private fun suggestPrTitle(branch: String, subjects: List<String>): String {
    if (subjects.size == 1) return subjects[0]
    val stripped = branch.replace(Regex("^[^/]+/"), "").replace(Regex("[-_]+"), " ").trim().ifEmpty { branch }
    return stripped.replaceFirstChar { it.uppercase() }
}

private fun changeStatusLabel(status: ChangeStatus): String = when (status) {
    ChangeStatus.MODIFIED -> KettuStrings.t("Modified")
    ChangeStatus.ADDED -> KettuStrings.t("Added")
    ChangeStatus.DELETED -> KettuStrings.t("Deleted")
    ChangeStatus.RENAMED -> KettuStrings.t("Renamed")
    ChangeStatus.COPIED -> KettuStrings.t("Copied")
    ChangeStatus.UNTRACKED -> KettuStrings.t("New file")
    ChangeStatus.CONFLICTED -> KettuStrings.t("Conflicted")
    ChangeStatus.TYPECHANGE -> KettuStrings.t("Type changed")
    ChangeStatus.OTHER -> KettuStrings.t("Changed")
}

private fun formatCommitDate(epochMs: Double): String {
    if (epochMs <= 0.0) return ""
    val fmt = SimpleDateFormat("MMM d", if (KettuStrings.isChinese()) Locale.SIMPLIFIED_CHINESE else Locale.US)
    return fmt.format(Date(epochMs.toLong()))
}

private fun formatRelativeAgo(epochMs: Double): String {
    val diffSec = ((System.currentTimeMillis() - epochMs.toLong()) / 1000L).coerceAtLeast(0L)
    return when {
        diffSec < 60L -> KettuStrings.t("just now")
        diffSec < 3600L -> KettuStrings.tf("%lldm ago", diffSec / 60L)
        diffSec < 86400L -> KettuStrings.tf("%lldh ago", diffSec / 3600L)
        else -> KettuStrings.tf("%lldd ago", diffSec / 86400L)
    }
}
