package cn.sparkon.tutti.ui.board

import androidx.compose.animation.AnimatedVisibility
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
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionAnswers
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.app.runCatchingActive
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuMonoFont
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.artifacts.artifactKindPalette
import cn.sparkon.tutti.ui.artifacts.artifactKindShortName
import cn.sparkon.tutti.ui.common.Dialog
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuSectionHeader
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.kettuSwitchRow
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.ProjectIconMark
import cn.sparkon.tutti.ui.composer.pickMode
import cn.sparkon.tutti.ui.files.buildHighlightedLines
import cn.sparkon.tutti.ui.home.isWorking
import cn.sparkon.tutti.ui.main.RegisterTabletWorkbenchHeader
import cn.sparkon.tutti.ui.main.SecondaryTopBar
import cn.sparkon.tutti.ui.main.TabletWorkbenchHeaderAction
import cn.sparkon.tutti.ui.requests.buildPermissionRequestPresentation
import cn.sparkon.tutti.ui.requests.requestHeadline
import cn.sparkon.tutti.ui.subagents.SubagentRow
import cn.sparkon.tutti.ui.subagents.rememberSwarmMembers
import sh.kettu.kit.client.BackgroundTaskOutput
import sh.kettu.kit.client.artifacts
import sh.kettu.kit.client.modelRequestRaw
import sh.kettu.kit.client.modelRequests
import sh.kettu.kit.client.modelRequestsOverview
import sh.kettu.kit.client.stopTask
import sh.kettu.kit.client.taskOutput
import sh.kettu.kit.highlight.CodeLanguage
import sh.kettu.kit.model.ArtifactSummary
import sh.kettu.kit.model.BackgroundTask
import sh.kettu.kit.model.ConfigOption
import sh.kettu.kit.model.ConfigValue
import sh.kettu.kit.model.ModelRequest
import sh.kettu.kit.model.ModelRequestRaw
import sh.kettu.kit.model.ModelRequestsOverview
import sh.kettu.kit.model.SessionProviderArg
import sh.kettu.kit.model.RequestTurn
import sh.kettu.kit.model.RequestsSystem
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.ThreadEntry
import sh.kettu.kit.model.ThreadRequest
import sh.kettu.kit.model.ToolEntry
import sh.kettu.kit.model.UserContent
import sh.kettu.kit.model.menuAgents
import sh.kettu.kit.model.startValues
import sh.kettu.kit.model.waitsForTasks
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

// ============================================================================
// 会话 Board / Sub-sessions / 新建子会话 / Model Requests 面板
// （1:1 复刻 iOS BoardPage / SubSessionsPage / NewSubSessionPage / RequestsPage）
// ============================================================================

private val PrettyJson = Json {
    prettyPrint = true
    prettyPrintIndent = "  "
}

// ----------------------------------------------------------------------------
// 1. BoardPanelScreen（后台任务与进行中工作看板）
// ----------------------------------------------------------------------------

/**
 * 会话 Board 面板。
 *
 * 展示 Now（运行中后台命令、等待审批或进行中子 Agent）与 Earlier（已结束后台命令与子 Agent）以及本会话产出的 Artifacts；
 * 展开任意后台命令调用 `host.client.taskOutput` 实时查看末尾 8 KiB 等宽输出，并提供 Stop 按钮调用 `host.client.stopTask`。
 */
@Composable
fun BoardPanelScreen(
    app: AppModel,
    host: HostModel,
    sessionRef: SessionRef,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
    embedded: Boolean = false,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val hostUi by host.state.collectAsState()
    val sessionModel = remember(host.id, sessionRef.sessionId) { host.sessionModel(sessionRef.sessionId) }
    val sessionUi by sessionModel.state.collectAsState()

    var artifacts by remember(host.id, sessionRef.sessionId) { mutableStateOf<List<ArtifactSummary>>(emptyList()) }
    var expandedTaskId by remember { mutableStateOf<String?>(null) }
    val taskOutputs = remember { mutableStateMapOf<String, BackgroundTaskOutput>() }
    val loadingOutputs = remember { mutableStateMapOf<String, Boolean>() }
    var stoppingTaskId by remember { mutableStateOf<String?>(null) }

    // 首次载入确保会话视图与 Artifacts 数据齐全
    LaunchedEffect(host.id, sessionRef.sessionId) {
        if (sessionUi.sessionView == null) {
            sessionModel.reloadSnapshot()
        }
        runCatching {
            artifacts = host.client.artifacts().filter { it.sessionId == sessionRef.sessionId && it.deletedAt == null }
        }
    }

    // 展开某后台命令时拉取实时日志；若命令正在运行则每 3 秒自动轮询更新
    val bgTasks = sessionUi.sessionView?.background.orEmpty()
    val expandedTask = remember(bgTasks, expandedTaskId) { bgTasks.firstOrNull { it.id == expandedTaskId } }
    LaunchedEffect(expandedTaskId, expandedTask?.status) {
        val tid = expandedTaskId ?: return@LaunchedEffect
        suspend fun fetchOnce() {
            loadingOutputs[tid] = taskOutputs[tid] == null
            runCatching { host.client.taskOutput(sessionRef.sessionId, tid) }
                .onSuccess { taskOutputs[tid] = it }
            loadingOutputs[tid] = false
        }
        fetchOnce()
        while (isActive && expandedTask?.status == BackgroundTask.Status.RUNNING) {
            delay(3_000)
            fetchOnce()
        }
    }

    // 归类本会话的子 Agent 与后台命令
    val subAgents = remember(hostUi.sessions, sessionRef.sessionId) {
        hostUi.sessions.filter {
            it.parentId == sessionRef.sessionId &&
                it.origin == SessionOrigin.SUBAGENT &&
                it.prepared == null &&
                !hostUi.isSessionArchived(it.id)
        }
    }
    val swarmMembers = rememberSwarmMembers(host, hostUi.session(sessionRef.sessionId), subAgents)
    val requestSnapshot by app.requests.state.collectAsState()
    val answers by host.answers.state.collectAsState()
    val waitingAgents = remember(subAgents) { subAgents.filter { it.permissionCount > 0 } }
    val runningAgents = remember(subAgents) {
        subAgents.filter { it.permissionCount == 0 && (it.isWorking || it.waitsForTasks) }
    }
    val endedAgents = remember(subAgents) {
        subAgents.filter { it.permissionCount == 0 && !it.isWorking && !it.waitsForTasks }
            .sortedByDescending { it.updatedAt }
    }
    val runningTasks = remember(bgTasks) {
        bgTasks.filter { it.status == BackgroundTask.Status.RUNNING }.sortedByDescending { it.startedAt }
    }
    val finishedTasks = remember(bgTasks) {
        bgTasks.filter { it.status != BackgroundTask.Status.RUNNING }.sortedByDescending { it.endedAt ?: it.startedAt }
    }

    val runningTotal = runningAgents.size + runningTasks.size
    val subtitle = buildList {
        if (runningTotal > 0) add(KettuStrings.tf("%lld running", runningTotal))
        if (waitingAgents.isNotEmpty()) add(KettuStrings.tf("%lld needs you", waitingAgents.size))
    }.joinToString(" · ").ifEmpty { null }

    val refreshBoard: () -> Unit = {
        sessionModel.reloadSnapshot()
        scope.launch {
            host.refreshAll()
            runCatching {
                artifacts = host.client.artifacts().filter {
                    it.sessionId == sessionRef.sessionId && it.deletedAt == null
                }
            }
        }
    }

    RegisterTabletWorkbenchHeader(
        enabled = embedded,
        subtitle = subtitle,
        actions = listOf(
            TabletWorkbenchHeaderAction(
                id = "board_refresh",
                icon = KettuIcon.Refresh,
                contentDescription = KettuStrings.t("Refresh"),
                onClick = refreshBoard,
            ),
        ),
    )

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        if (!embedded) {
            SecondaryTopBar(
                title = KettuStrings.t("Board"),
                subtitle = subtitle,
                onBack = onBack,
                trailing = {
                    Box(
                        modifier = Modifier
                            .size(36.dp)
                            .clip(CircleShape)
                            .background(colors.card)
                            .border(0.5.dp, colors.line, CircleShape)
                            .clickable(onClick = refreshBoard),
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(icon = KettuIcon.Refresh, size = 16.dp, tint = colors.ink)
                    }
                },
            )
        }

        val isEmpty = subAgents.isEmpty() && bgTasks.isEmpty() && artifacts.isEmpty()
        if (isEmpty) {
            Box(modifier = Modifier.fillMaxSize().padding(28.dp), contentAlignment = Alignment.Center) {
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Board, size = 34.dp, tint = colors.faint)
                    Text(text = KettuStrings.t("Nothing on the board"), style = KettuType.navTitle, color = colors.ink)
                    Text(
                        text = KettuStrings.t("Sub-agents, commands the agent leaves running and the artifacts it writes show here."),
                        style = KettuType.facts,
                        color = colors.ink3,
                    )
                }
            }
        } else {
            LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(horizontal = 16.dp, vertical = 12.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                // Now 分区
                if (waitingAgents.isNotEmpty() || runningAgents.isNotEmpty() || runningTasks.isNotEmpty()) {
                    item(key = "now_head") {
                        KettuSectionHeader(
                            title = KettuStrings.t("Now (board section)"),
                            count = waitingAgents.size + runningAgents.size + runningTasks.size,
                            modifier = Modifier.padding(horizontal = 0.dp),
                        )
                    }
                    item(key = "now_card") {
                        KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                            var rowIndex = 0
                            waitingAgents.forEach { ag ->
                                if (rowIndex++ > 0) HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                val open = { onNavigate(AppRoute.Session(SessionRef(host.id, ag.id))) }
                                val ask = remember(requestSnapshot, answers, hostUi.botRequests, ag.id) {
                                    requestSnapshot.waitingRequestsFor(
                                        host.id,
                                        ag.id,
                                        answers[ag.id] ?: SessionAnswers(),
                                        hostUi.botRequests,
                                    ).firstOrNull()
                                }
                                SubagentRow(
                                    host = host,
                                    hostState = hostUi,
                                    session = ag,
                                    surface = colors.attTint.compositeOver(colors.card),
                                    swarmMember = swarmMembers[ag.id],
                                    asks = ask?.let { requestAskText(it, hostUi.name) }
                                        ?: AnnotatedString(KettuStrings.t("Waiting for you (board)")),
                                    trailing = { KettuButton(text = KettuStrings.t("Review"), compact = true, onClick = open) },
                                    modifier = Modifier
                                        .background(colors.attTint)
                                        .clickable(onClick = open)
                                        .padding(horizontal = 14.dp, vertical = 11.dp),
                                )
                            }
                            runningAgents.forEach { ag ->
                                if (rowIndex++ > 0) HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                SubagentRow(
                                    host = host,
                                    hostState = hostUi,
                                    session = ag,
                                    swarmMember = swarmMembers[ag.id],
                                    modifier = Modifier
                                        .clickable { onNavigate(AppRoute.Session(SessionRef(host.id, ag.id))) }
                                        .padding(horizontal = 14.dp, vertical = 11.dp),
                                )
                            }
                            runningTasks.forEach { task ->
                                if (rowIndex++ > 0) HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                BackgroundTaskBoardItem(
                                    task = task,
                                    startedAtMs = hostUi.phoneTime(task.startedAt),
                                    expanded = expandedTaskId == task.id,
                                    output = taskOutputs[task.id],
                                    loadingOutput = loadingOutputs[task.id] == true,
                                    stopping = stoppingTaskId == task.id,
                                    onToggleExpand = {
                                        expandedTaskId = if (expandedTaskId == task.id) null else task.id
                                    },
                                    onRefreshOutput = {
                                        scope.launch {
                                            loadingOutputs[task.id] = true
                                            runCatching { host.client.taskOutput(sessionRef.sessionId, task.id) }
                                                .onSuccess { taskOutputs[task.id] = it }
                                            loadingOutputs[task.id] = false
                                        }
                                    },
                                    onStop = {
                                        stoppingTaskId = task.id
                                        scope.launch {
                                            runCatching {
                                                host.client.stopTask(sessionRef.sessionId, task.id)
                                                sessionModel.reloadSnapshot()
                                                app.showToast(KettuStrings.t("Stopped"))
                                            }.onFailure { err ->
                                                app.showToast(err.message ?: KettuStrings.t("Could not stop task"))
                                            }
                                            stoppingTaskId = null
                                        }
                                    },
                                    onCopyOutput = { text ->
                                        app.showToast(KettuStrings.t("Copied"))
                                    },
                                )
                            }
                        }
                    }
                }

                // Earlier 分区（已完成后台任务与已结束子 Agent）
                if (endedAgents.isNotEmpty() || finishedTasks.isNotEmpty()) {
                    item(key = "earlier_head") {
                        KettuSectionHeader(
                            title = KettuStrings.t("Earlier (board section)"),
                            count = endedAgents.size + finishedTasks.size,
                            modifier = Modifier.padding(horizontal = 0.dp),
                        )
                    }
                    if (endedAgents.isNotEmpty()) {
                        item(key = "earlier_agents_head") {
                            BoardGroupHeader(KettuIcon.Cells, KettuStrings.t("Sub-agents"), endedAgents.size)
                        }
                        items(endedAgents, key = { "ended_${it.id}" }) { ag ->
                            SubagentRow(
                                host = host,
                                hostState = hostUi,
                                session = ag,
                                surface = colors.desk,
                                swarmMember = swarmMembers[ag.id],
                                modifier = Modifier
                                    .clip(RoundedCornerShape(10.dp))
                                    .clickable { onNavigate(AppRoute.Session(SessionRef(host.id, ag.id))) }
                                    .padding(horizontal = 4.dp, vertical = 2.dp),
                            )
                        }
                    }
                    if (finishedTasks.isNotEmpty()) {
                        item(key = "earlier_tasks_head") {
                            BoardGroupHeader(KettuIcon.Terminal, KettuStrings.t("Commands"), finishedTasks.size)
                        }
                        item(key = "earlier_tasks_card") {
                            KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                                finishedTasks.forEachIndexed { idx, task ->
                                    if (idx > 0) HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                    BackgroundTaskBoardItem(
                                        task = task,
                                        startedAtMs = hostUi.phoneTime(task.startedAt),
                                        expanded = expandedTaskId == task.id,
                                        output = taskOutputs[task.id],
                                        loadingOutput = loadingOutputs[task.id] == true,
                                        stopping = false,
                                        onToggleExpand = {
                                            expandedTaskId = if (expandedTaskId == task.id) null else task.id
                                        },
                                        onRefreshOutput = {
                                            scope.launch {
                                                loadingOutputs[task.id] = true
                                                runCatching { host.client.taskOutput(sessionRef.sessionId, task.id) }
                                                    .onSuccess { taskOutputs[task.id] = it }
                                                loadingOutputs[task.id] = false
                                            }
                                        },
                                        onStop = {},
                                        onCopyOutput = { app.showToast(KettuStrings.t("Copied")) },
                                    )
                                }
                            }
                        }
                    }
                }

                // 本会话生成的 Artifacts
                if (artifacts.isNotEmpty()) {
                    item(key = "artifacts_head") {
                        KettuSectionHeader(
                            title = KettuStrings.t("Artifacts"),
                            count = artifacts.size,
                            modifier = Modifier.padding(horizontal = 0.dp),
                        )
                    }
                    item(key = "artifacts_card") {
                        KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                            artifacts.forEachIndexed { idx, art ->
                                val kindPal = artifactKindPalette(art.kind)
                                if (idx > 0) HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clickable { onNavigate(AppRoute.Artifact(host.id, art.id)) }
                                        .padding(horizontal = 14.dp, vertical = 11.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    KettuIconView(icon = kindPal.symbolIcon, size = 17.dp, tint = kindPal.color)
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(
                                            text = art.title,
                                            style = KettuType.rowTitle,
                                            color = colors.ink,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        Text(
                                            text = "${artifactKindShortName(art.kind)} · v${art.version}",
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                        )
                                    }
                                    KettuIconView(icon = KettuIcon.ChevronRight, size = 15.dp, tint = colors.faint)
                                }
                            }
                        }
                    }
                }

                item { Spacer(Modifier.height(14.dp)) }
            }
        }
    }
}

/** What a request asks for, with the command, file or tool in the letters of code. */
@Composable
private fun requestAskText(request: ThreadRequest, computerName: String): AnnotatedString {
    val asked = (request as? ThreadRequest.Permission)?.let { buildPermissionRequestPresentation(it) }
    val target = asked?.targetText?.lineSequence()?.firstOrNull { it.isNotBlank() }?.trim()
    val (words, code) = when {
        asked == null -> return AnnotatedString(requestHeadline(request, computerName))
        asked.toolKind == ToolEntry.Kind.EXECUTE && target != null -> "Wants to run %@" to target
        asked.toolKind == ToolEntry.Kind.EDIT && target != null -> "Wants to edit %@" to target
        asked.toolKind == ToolEntry.Kind.DELETE && target != null -> "Wants to delete %@" to target
        asked.toolKind == ToolEntry.Kind.MOVE && target != null -> "Wants to move %@" to target
        asked.toolName != null -> "Wants to use %@" to asked.toolName
        else -> return AnnotatedString(asked.headline)
    }
    val text = KettuStrings.tf(words, code)
    val at = text.indexOf(code)
    return buildAnnotatedString {
        append(text)
        if (at >= 0) addStyle(SpanStyle(fontFamily = KettuMonoFont, fontSize = 12.5.sp), at, at + code.length)
    }
}

/** Names one kind of what ended on the Board. */
@Composable
private fun BoardGroupHeader(icon: KettuIcon, title: String, count: Int) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 4.dp)
            .semantics(mergeDescendants = true) { heading() },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        KettuIconView(icon = icon, size = 17.dp, tint = colors.iconInk)
        Text(text = title, style = KettuType.rowTitle.copy(fontSize = 15.sp), color = colors.ink)
        Text(text = count.toString(), style = KettuType.facts.tabular, color = colors.ink3)
    }
}

@Composable
private fun BackgroundTaskBoardItem(
    task: BackgroundTask,
    startedAtMs: Double,
    expanded: Boolean,
    output: BackgroundTaskOutput?,
    loadingOutput: Boolean,
    stopping: Boolean,
    onToggleExpand: () -> Unit,
    onRefreshOutput: () -> Unit,
    onStop: () -> Unit,
    onCopyOutput: (String) -> Unit,
) {
    val colors = Palette.colors
    val clipboard = LocalClipboardManager.current
    val isRunning = task.status == BackgroundTask.Status.RUNNING
    val statusColor = when (task.status) {
        BackgroundTask.Status.RUNNING -> colors.fox
        BackgroundTask.Status.COMPLETED -> colors.ok
        BackgroundTask.Status.FAILED -> colors.dangerStrong
        BackgroundTask.Status.STOPPED, BackgroundTask.Status.OTHER -> colors.ink3
    }

    Column(modifier = Modifier.fillMaxWidth()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clickable(onClick = onToggleExpand)
                .padding(horizontal = 14.dp, vertical = 11.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            KettuIconView(icon = KettuIcon.Terminal, size = 18.dp, tint = statusColor)
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = task.command?.takeIf { it.isNotBlank() } ?: task.title,
                    style = KettuType.mono.copy(fontWeight = FontWeight.Medium),
                    color = colors.ink,
                    maxLines = if (expanded) 3 else 1,
                    overflow = TextOverflow.Ellipsis,
                )
                val meta = buildList {
                    add(
                        when (task.status) {
                            BackgroundTask.Status.RUNNING -> KettuStrings.tf("Running %@", formatElapsedSince(startedAtMs))
                            BackgroundTask.Status.COMPLETED -> KettuStrings.t("Completed")
                            BackgroundTask.Status.FAILED -> KettuStrings.t("Failed")
                            BackgroundTask.Status.STOPPED -> KettuStrings.t("Stopped")
                            BackgroundTask.Status.OTHER -> task.status.rawValue
                        },
                    )
                    if (!task.summary.isNullOrBlank()) add(task.summary!!)
                }.joinToString(" · ")
                Text(
                    text = meta,
                    style = KettuType.facts,
                    color = if (task.status == BackgroundTask.Status.FAILED) colors.dangerStrong else colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            if (isRunning) {
                KettuButton(
                    text = KettuStrings.t("Stop"),
                    style = KettuButtonStyle.Danger,
                    compact = true,
                    enabled = !stopping,
                    onClick = onStop,
                )
            } else {
                KettuIconView(
                    icon = if (expanded) KettuIcon.ChevronUp else KettuIcon.ChevronDown,
                    size = 15.dp,
                    tint = colors.ink3,
                )
            }
        }

        // 展开后的末尾 8 KiB 等宽日志输出区
        AnimatedVisibility(visible = expanded) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(Color(0xFF101319))
                    .padding(12.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Text(
                        text = if (output?.truncated == true) {
                            KettuStrings.t("Showing last 8 KiB (truncated)")
                        } else {
                            KettuStrings.t("Output")
                        },
                        style = KettuType.tag,
                        color = Color(0xFF9AA3B2),
                        modifier = Modifier.weight(1f),
                    )
                    Text(
                        text = KettuStrings.t("Refresh"),
                        style = KettuType.tag,
                        color = colors.control,
                        modifier = Modifier.clickable(onClick = onRefreshOutput),
                    )
                    if (output != null && output.output.isNotEmpty()) {
                        Text(
                            text = KettuStrings.t("Copy"),
                            style = KettuType.tag,
                            color = Color(0xFFD1D7E2),
                            modifier = Modifier.clickable {
                                clipboard.setText(AnnotatedString(output.output))
                                onCopyOutput(output.output)
                            },
                        )
                    }
                }
                when {
                    loadingOutput -> {
                        DotMatrix(size = 14.dp, color = colors.fox, animated = true)
                    }
                    output == null || output.output.isBlank() -> {
                        Text(
                            text = KettuStrings.t("No output yet"),
                            fontFamily = KettuMonoFont,
                            style = KettuType.code,
                            color = Color(0xFF8B94A6),
                        )
                    }
                    else -> {
                        SelectionContainer {
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .heightIn(max = 260.dp)
                                    .verticalScroll(rememberScrollState())
                                    .horizontalScroll(rememberScrollState()),
                            ) {
                                Text(
                                    text = output.output,
                                    fontFamily = KettuMonoFont,
                                    style = KettuType.code,
                                    color = Color(0xFFE6EAF0),
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

// ----------------------------------------------------------------------------
// 2. SubSessionsPanelScreen（子会话与子 Agent 分组面板）
// ----------------------------------------------------------------------------

/**
 * 会话的子会话与子 Agent 列表面板。
 *
 * 按来源分为用户发起子会话（`origin == USER`）与子 Agent（`origin == SUBAGENT`），
 * 待用户审批条目置顶提醒；点击任意行进入对应会话，右上角 `+` 进入新建子会话页。
 */
@Composable
fun SubSessionsPanelScreen(
    app: AppModel,
    host: HostModel,
    sessionRef: SessionRef,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
    embedded: Boolean = false,
) {
    val colors = Palette.colors
    val hostUi by host.state.collectAsState()

    val children = remember(hostUi.sessions, sessionRef.sessionId) {
        hostUi.sessions
            .filter {
                it.parentId == sessionRef.sessionId &&
                    it.prepared == null &&
                    !hostUi.isSessionArchived(it.id)
            }
            .sortedWith(compareByDescending<SessionSummary> { it.permissionCount > 0 }.thenByDescending { it.updatedAt })
    }
    val userSubs = remember(children) { children.filter { it.origin != SessionOrigin.SUBAGENT } }
    val subAgents = remember(children) { children.filter { it.origin == SessionOrigin.SUBAGENT } }
    val parentSummary = remember(hostUi.sessions, sessionRef.sessionId) {
        hostUi.sessions.firstOrNull { it.id == sessionRef.sessionId }
    }
    val swarmMembers = rememberSwarmMembers(host, parentSummary, subAgents)
    val parentModel = remember(host.id, sessionRef.sessionId) { host.sessionModel(sessionRef.sessionId) }
    val parentState by parentModel.state.collectAsState()
    LaunchedEffect(parentModel) {
        if (parentState.sessionView == null) parentModel.reloadSnapshot()
    }
    // Sub-sessions the agent started are in its thread; the host's list does not tell them apart.
    val startedByAgent = remember(parentState.entries) {
        parentState.entries.mapNotNullTo(HashSet()) { (it as? ThreadEntry.Subagent)?.entry?.takeIf { e -> e.startedSession }?.sessionId }
    }
    val waitingCount = remember(children) { children.count { it.permissionCount > 0 } }
    val runningCount = remember(children) {
        children.count { it.permissionCount == 0 && it.isWorking }
    }

    val subtitle = buildList {
        if (waitingCount > 0) add(KettuStrings.tf("%lld needs you", waitingCount))
        if (runningCount > 0) add(KettuStrings.tf("%lld running", runningCount))
    }.joinToString(" · ").ifEmpty { null }

    RegisterTabletWorkbenchHeader(
        enabled = embedded,
        subtitle = subtitle,
        actions = listOf(
            TabletWorkbenchHeaderAction(
                id = "subsessions_new",
                icon = KettuIcon.Plus,
                contentDescription = KettuStrings.t("New sub-session"),
                onClick = { onNavigate(AppRoute.NewSubSession(sessionRef)) },
            ),
        ),
    )

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        if (!embedded) {
            SecondaryTopBar(
                title = KettuStrings.t("Sub-sessions"),
                subtitle = subtitle,
                onBack = onBack,
                trailing = {
                    Box(
                        modifier = Modifier
                            .size(36.dp)
                            .clip(CircleShape)
                            .background(colors.card)
                            .border(0.5.dp, colors.line, CircleShape)
                            .clickable { onNavigate(AppRoute.NewSubSession(sessionRef)) },
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(icon = KettuIcon.Plus, size = 18.dp, tint = colors.ink)
                    }
                },
            )
        }

        if (children.isEmpty()) {
            Box(modifier = Modifier.fillMaxSize().padding(28.dp), contentAlignment = Alignment.Center) {
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Subsession, size = 34.dp, tint = colors.faint)
                    Text(text = KettuStrings.t("No sub-sessions"), style = KettuType.navTitle, color = colors.ink)
                    Text(
                        text = KettuStrings.t("Sessions you start from here and sub-agents spawned by this session show up here."),
                        style = KettuType.facts,
                        color = colors.ink3,
                    )
                    KettuButton(
                        text = KettuStrings.t("New sub-session"),
                        icon = KettuIcon.Plus,
                        onClick = { onNavigate(AppRoute.NewSubSession(sessionRef)) },
                    )
                }
            }
        } else {
            LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(horizontal = 16.dp, vertical = 12.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                if (userSubs.isNotEmpty()) {
                    item(key = "user_subs_head") {
                        KettuSectionHeader(
                            title = KettuStrings.t("Sub-sessions"),
                            count = userSubs.size,
                            modifier = Modifier.padding(horizontal = 0.dp),
                        )
                    }
                    item(key = "user_subs_card") {
                        KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                            userSubs.forEachIndexed { idx, s ->
                                if (idx > 0) HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                SubagentRow(
                                    host = host,
                                    hostState = hostUi,
                                    session = s,
                                    surface = if (s.permissionCount > 0) colors.attTint.compositeOver(colors.card) else colors.card,
                                    startedByYou = s.origin == SessionOrigin.USER && parentState.sessionView != null && s.id !in startedByAgent,
                                    modifier = Modifier
                                        .background(if (s.permissionCount > 0) colors.attTint else Color.Transparent)
                                        .clickable { onNavigate(AppRoute.Session(SessionRef(host.id, s.id))) }
                                        .padding(horizontal = 14.dp, vertical = 11.dp),
                                )
                            }
                        }
                    }
                }

                if (subAgents.isNotEmpty()) {
                    item(key = "subagents_head") {
                        KettuSectionHeader(
                            title = KettuStrings.t("Sub-agents"),
                            count = subAgents.size,
                            modifier = Modifier.padding(horizontal = 0.dp),
                        )
                    }
                    item(key = "subagents_card") {
                        KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                            subAgents.forEachIndexed { idx, s ->
                                if (idx > 0) HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                SubagentRow(
                                    host = host,
                                    hostState = hostUi,
                                    session = s,
                                    surface = if (s.permissionCount > 0) colors.attTint.compositeOver(colors.card) else colors.card,
                                    swarmMember = swarmMembers[s.id],
                                    modifier = Modifier
                                        .background(if (s.permissionCount > 0) colors.attTint else Color.Transparent)
                                        .clickable { onNavigate(AppRoute.Session(SessionRef(host.id, s.id))) }
                                        .padding(horizontal = 14.dp, vertical = 11.dp),
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

// ----------------------------------------------------------------------------
// 3. NewSubSessionScreen（发起新子会话）
// ----------------------------------------------------------------------------

/**
 * 新建子会话页。
 *
 * 允许选择目标 Agent、是否沿用父会话项目目录与模式，输入首条指令后调用
 * `host.client.createSession(..., parentId = parentRef.sessionId)` 创建并直达该新子会话。
 */
@Composable
fun NewSubSessionScreen(
    app: AppModel,
    host: HostModel,
    parentRef: SessionRef,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val hostUi by host.state.collectAsState()

    val parentSummary = remember(hostUi.sessions, parentRef.sessionId) {
        hostUi.sessions.firstOrNull { it.id == parentRef.sessionId }
    }
    val availableAgents = remember(hostUi.agents) { hostUi.agents.menuAgents() }

    var selectedAgentId by remember(parentSummary?.agentId, availableAgents) {
        mutableStateOf(
            parentSummary?.agentId?.takeIf { id -> availableAgents.any { it.id == id } }
                ?: availableAgents.firstOrNull()?.id
                ?: parentSummary?.agentId.orEmpty(),
        )
    }
    var inheritProject by remember(parentSummary?.projectPath) { mutableStateOf(parentSummary?.scratch != true) }
    var chosenProjectPath by remember(parentSummary?.projectPath) {
        mutableStateOf(parentSummary?.folder ?: hostUi.projects.firstOrNull()?.path)
    }
    var selectedModeValue by remember(selectedAgentId) { mutableStateOf<String?>(null) }
    var promptDraft by remember { mutableStateOf("") }
    var creating by remember { mutableStateOf(false) }
    var errorText by remember { mutableStateOf<String?>(null) }

    val agentOptions = remember(hostUi.agentOptions, selectedAgentId) {
        hostUi.agentOptions.firstOrNull { it.agentId == selectedAgentId }
    }
    val startProvider = remember(hostUi.providers, hostUi.agentProviders, selectedAgentId) {
        hostUi.defaultProviderView(selectedAgentId)
    }
    val startConfig = remember(agentOptions, startProvider, hostUi.providers) {
        hostUi.served(
            options = agentOptions?.startConfig().orEmpty(),
            provider = startProvider,
            agentId = selectedAgentId,
            picks = emptyMap(),
        )
    }
    val modeOption = remember(startConfig) {
        startConfig.firstOrNull { it.category == ConfigOption.Category.MODE && !it.isBoolean }
    }
    val currentModeVal = selectedModeValue ?: (modeOption?.value as? ConfigValue.Text)?.value

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding()
            .imePadding(),
    ) {
        SecondaryTopBar(
            title = KettuStrings.t("New sub-session"),
            subtitle = parentSummary?.title?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Parent session"),
            onBack = onBack,
        )

        Column(
            modifier = Modifier
                .weight(1f)
                .verticalScroll(rememberScrollState())
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            // 1. 选择目标 Agent
            KettuCard(modifier = Modifier.fillMaxWidth()) {
                Text(text = KettuStrings.t("Agent"), style = KettuType.section, color = colors.ink3)
                Spacer(Modifier.height(10.dp))
                if (availableAgents.isEmpty()) {
                    Text(text = KettuStrings.t("No available agents"), style = KettuType.facts, color = colors.ink3)
                } else {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        availableAgents.forEach { agent ->
                            val selected = agent.id == selectedAgentId
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(10.dp))
                                    .background(if (selected) colors.controlTint else colors.subtle)
                                    .border(
                                        0.5.dp,
                                        if (selected) colors.control else Color.Transparent,
                                        RoundedCornerShape(10.dp),
                                    )
                                    .clickable {
                                        selectedAgentId = agent.id
                                        selectedModeValue = null
                                    }
                                    .padding(horizontal = 12.dp, vertical = 10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                AgentMark(agentId = agent.id, size = 20.dp)
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(text = agent.name, style = KettuType.rowTitle, color = colors.ink)
                                    val subLabel = if (hostUi.isOfficialDisabled(agent.id)) {
                                        val provNames = hostUi.boundProviders(agent.id).map { it.provider.name }
                                        if (provNames.isNotEmpty()) provNames.joinToString(" · ") else KettuStrings.t("No sources")
                                    } else {
                                        agent.account?.label?.takeIf { it.isNotBlank() }
                                    }
                                    subLabel?.let { lbl ->
                                        Text(text = lbl, style = KettuType.facts, color = colors.ink3)
                                    }
                                }
                                if (selected) {
                                    KettuIconView(icon = KettuIcon.Check, size = 18.dp, tint = colors.control)
                                }
                            }
                        }
                    }
                }
            }

            // 2. 项目目录与权限模式配置
            KettuCard(modifier = Modifier.fillMaxWidth()) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .kettuSwitchRow(
                            checked = inheritProject,
                            onCheckedChange = { inheritProject = it },
                        ),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = KettuStrings.t("Use parent session's folder"),
                            style = KettuType.rowTitle,
                            color = colors.ink,
                        )
                        Text(
                            text = parentSummary?.folder?.substringAfterLast('/') ?: KettuStrings.t("No project"),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                    KettuSwitch(
                        checked = inheritProject,
                        onCheckedChange = { inheritProject = it },
                        decorative = true,
                    )
                }

                if (!inheritProject && hostUi.projects.isNotEmpty()) {
                    Spacer(Modifier.height(10.dp))
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        val isScratch = chosenProjectPath == null
                        KettuTag(
                            text = KettuStrings.t("No project"),
                            color = if (isScratch) colors.primaryInk else colors.ink2,
                            background = if (isScratch) colors.primaryBg else colors.subtle,
                            modifier = Modifier.clickable { chosenProjectPath = null },
                        )
                        hostUi.projects.forEach { proj ->
                            val picked = chosenProjectPath == proj.path
                            Row(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(6.dp))
                                    .background(if (picked) colors.primaryBg else colors.subtle)
                                    .clickable { chosenProjectPath = proj.path }
                                    .padding(horizontal = 7.dp, vertical = 3.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(4.dp),
                            ) {
                                ProjectIconMark(
                                    icon = proj.icon,
                                    size = 12.dp,
                                    defaultTint = if (picked) colors.primaryInk else colors.folder,
                                    iconDefaultTint = if (picked) colors.primaryInk else colors.iconInk,
                                )
                                Text(
                                    text = proj.name,
                                    style = KettuType.tag,
                                    color = if (picked) colors.primaryInk else colors.ink2,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    }
                }

                if (modeOption != null && !modeOption.choices.isNullOrEmpty()) {
                    Spacer(Modifier.height(12.dp))
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                    Spacer(Modifier.height(10.dp))
                    Text(text = modeOption.name, style = KettuType.section, color = colors.ink3)
                    Spacer(Modifier.height(8.dp))
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        modeOption.choices!!.forEach { choice ->
                            val active = choice.value == currentModeVal
                            Box(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(9.dp))
                                    .background(if (active) colors.primaryBg else colors.subtle)
                                    .border(
                                        0.5.dp,
                                        if (active) colors.control else colors.line,
                                        RoundedCornerShape(9.dp),
                                    )
                                    .clickable {
                                        scope.pickMode(app.lock, choice, currentModeVal) { selectedModeValue = choice.value }
                                    }
                                    .padding(horizontal = 10.dp, vertical = 6.dp),
                            ) {
                                Text(
                                    text = choice.name,
                                    style = KettuType.tag.copy(fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal),
                                    color = if (active) colors.primaryInk else colors.ink,
                                )
                            }
                        }
                    }
                }
            }

            // 3. 首条指令输入框
            KettuCard(modifier = Modifier.fillMaxWidth()) {
                Text(text = KettuStrings.t("First message"), style = KettuType.section, color = colors.ink3)
                Spacer(Modifier.height(8.dp))
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(colors.subtle)
                        .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                        .padding(12.dp),
                ) {
                    if (promptDraft.isEmpty()) {
                        Text(
                            text = KettuStrings.t("Describe what this sub-session should do…"),
                            style = KettuType.body,
                            color = colors.faint,
                        )
                    }
                    BasicTextField(
                        value = promptDraft,
                        onValueChange = {
                            promptDraft = it
                            errorText = null
                        },
                        textStyle = KettuType.body.copy(color = colors.ink),
                        cursorBrush = SolidColor(colors.control),
                        minLines = 4,
                        maxLines = 8,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
                if (!errorText.isNullOrBlank()) {
                    Spacer(Modifier.height(8.dp))
                    SelectionContainer {
                        Text(text = errorText!!, style = KettuType.facts, color = colors.dangerStrong)
                    }
                }
            }
        }

        // 底部确认创建按钮
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .background(colors.card)
                .border(0.5.dp, colors.line)
                .padding(horizontal = 16.dp, vertical = 12.dp),
        ) {
            KettuButton(
                text = if (creating) KettuStrings.t("Starting…") else KettuStrings.t("Start sub-session"),
                icon = KettuIcon.Send,
                enabled = !creating && selectedAgentId.isNotBlank() && promptDraft.isNotBlank(),
                onClick = {
                    val promptText = promptDraft.trim()
                    if (promptText.isEmpty()) return@KettuButton
                    creating = true
                    errorText = null
                    scope.launch {
                        val picks = buildMap<String, ConfigValue> {
                            if (modeOption != null && currentModeVal != null) {
                                put(modeOption.id, ConfigValue.Text(currentModeVal))
                            }
                        }
                        val options = startConfig.startValues(picks)
                        val targetProject = if (inheritProject) {
                            if (parentSummary?.scratch == true) null else parentSummary?.projectPath
                        } else {
                            chosenProjectPath
                        }
                        runCatching {
                            val created = host.client.createSession(
                                agentId = selectedAgentId,
                                projectPath = targetProject,
                                options = options,
                                prompt = listOf(UserContent.Text(promptText)),
                                parentId = parentRef.sessionId,
                                provider = startProvider?.let { SessionProviderArg.Provider(it) },
                            )
                            host.refreshAll()
                            onNavigate(AppRoute.Session(SessionRef(host.id, created.id)))
                        }.onFailure { err ->
                            errorText = err.message ?: KettuStrings.t("Could not create sub-session")
                        }
                        creating = false
                    }
                },
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}

// ----------------------------------------------------------------------------
// 4. ModelRequestsPanelScreen（模型原始请求检视面板）
// ----------------------------------------------------------------------------

/**
 * 会话模型请求检视面板。
 *
 * 调用 `host.client.modelRequestsOverview` 与 `host.client.modelRequests` 展示总览统计与分页列表，
 * 点击任意请求可展开查看发送/接收摘要并调用 `host.client.modelRequestRaw` 弹窗展示缩进美化 JSON 与一键复制。
 */
@Composable
fun ModelRequestsPanelScreen(
    app: AppModel,
    host: HostModel,
    sessionRef: SessionRef,
    onBack: () -> Unit,
    embedded: Boolean = false,
) {
    val colors = Palette.colors
    val clipboard = LocalClipboardManager.current
    val scope = rememberCoroutineScope()

    var overview by remember(host.id, sessionRef.sessionId) { mutableStateOf<ModelRequestsOverview?>(null) }
    var turns by remember(host.id, sessionRef.sessionId) { mutableStateOf<List<RequestTurn>>(emptyList()) }
    var beforeCursor by remember(host.id, sessionRef.sessionId) { mutableStateOf<String?>(null) }
    var sourceName by remember(host.id, sessionRef.sessionId) { mutableStateOf<String?>(null) }

    var loading by remember(host.id, sessionRef.sessionId) { mutableStateOf(true) }
    var loadingOlder by remember { mutableStateOf(false) }
    var unavailable by remember(host.id, sessionRef.sessionId) { mutableStateOf(false) }
    var errorText by remember(host.id, sessionRef.sessionId) { mutableStateOf<String?>(null) }

    var expandedRequestId by remember { mutableStateOf<String?>(null) }
    var systemExpanded by remember { mutableStateOf(false) }

    // 原始 JSON 检视对话框状态
    var inspectingRequest by remember { mutableStateOf<ModelRequest?>(null) }
    var rawPayload by remember { mutableStateOf<ModelRequestRaw?>(null) }
    var loadingRaw by remember { mutableStateOf(false) }
    var rawError by remember { mutableStateOf<String?>(null) }

    suspend fun loadInitial() {
        loading = true
        unavailable = false
        errorText = null
        runCatching {
            val ov = host.client.modelRequestsOverview(sessionRef.sessionId)
            val page = host.client.modelRequests(sessionRef.sessionId, before = null)
            if (ov == null && page == null) {
                unavailable = true
            } else {
                overview = ov
                turns = page?.turns.orEmpty()
                beforeCursor = page?.before
                sourceName = page?.source ?: ov?.source
            }
        }.onFailure { err ->
            errorText = err.message ?: KettuStrings.t("Couldn't read the requests")
        }
        loading = false
    }

    suspend fun loadOlder() {
        val cursor = beforeCursor ?: return
        if (loadingOlder) return
        loadingOlder = true
        runCatchingActive {
            val page = host.client.modelRequests(sessionRef.sessionId, before = cursor)
            if (page != null) {
                val existingIds = turns.map { it.id }.toSet()
                val older = page.turns.filterNot { it.id in existingIds }
                turns = older + turns
                beforeCursor = page.before
            } else {
                beforeCursor = null
            }
        }.onFailure { err ->
            app.showToast(err.message ?: KettuStrings.t("Could not load earlier turns"))
        }
        loadingOlder = false
    }

    fun openRawDialog(req: ModelRequest, full: Boolean = false) {
        inspectingRequest = req
        loadingRaw = true
        rawError = null
        scope.launch {
            runCatching {
                rawPayload = host.client.modelRequestRaw(sessionRef.sessionId, req.raw, full = full)
            }.onFailure { err ->
                rawError = err.message ?: KettuStrings.t("Could not read raw request")
            }
            loadingRaw = false
        }
    }

    LaunchedEffect(host.id, sessionRef.sessionId) {
        loadInitial()
    }

    val totalCount = overview?.requests ?: turns.sumOf { it.requests.size }
    val subtitle = if (!loading && !unavailable) KettuStrings.tf("%lld requests", totalCount) else null

    RegisterTabletWorkbenchHeader(
        enabled = embedded,
        subtitle = subtitle,
        actions = listOf(
            TabletWorkbenchHeaderAction(
                id = "requests_refresh",
                icon = KettuIcon.Refresh,
                contentDescription = KettuStrings.t("Refresh"),
                onClick = { scope.launch { loadInitial() } },
            ),
        ),
    )

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        if (!embedded) {
            SecondaryTopBar(
                title = KettuStrings.t("Requests"),
                subtitle = subtitle,
                onBack = onBack,
                trailing = {
                    Box(
                        modifier = Modifier
                            .size(36.dp)
                            .clip(CircleShape)
                            .background(colors.card)
                            .border(0.5.dp, colors.line, CircleShape)
                            .clickable { scope.launch { loadInitial() } },
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(icon = KettuIcon.Refresh, size = 16.dp, tint = colors.ink)
                    }
                },
            )
        }

        when {
            loading -> {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    DotMatrix(size = 20.dp, color = colors.fox, animated = true)
                }
            }
            unavailable -> {
                Box(modifier = Modifier.fillMaxSize().padding(28.dp), contentAlignment = Alignment.Center) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        KettuIconView(icon = KettuIcon.Activity, size = 34.dp, tint = colors.faint)
                        Text(text = KettuStrings.t("Not available for this agent yet"), style = KettuType.navTitle, color = colors.ink)
                        Text(
                            text = KettuStrings.t("Kettu can't read this agent's record of its sessions yet."),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                }
            }
            errorText != null -> {
                Box(modifier = Modifier.fillMaxSize().padding(28.dp), contentAlignment = Alignment.Center) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        KettuIconView(icon = KettuIcon.Alert, size = 32.dp, tint = colors.faint)
                        SelectionContainer {
                            Text(text = errorText.orEmpty(), style = KettuType.body, color = colors.ink2)
                        }
                        KettuButton(text = KettuStrings.t("Retry"), compact = true, onClick = { scope.launch { loadInitial() } })
                    }
                }
            }
            else -> {
                // 为所有请求分配递增序号
                var globalSeq = 0
                val numberedTurns = remember(turns) {
                    turns.map { t ->
                        t to t.requests.map { r ->
                            globalSeq++
                            globalSeq to r
                        }
                    }
                }

                LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(horizontal = 16.dp, vertical = 12.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    if (!sourceName.isNullOrBlank()) {
                        item(key = "source_line") {
                            Text(
                                text = KettuStrings.tf("Read from %@.", sourceName!!),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        }
                    }

                    // 总览统计卡（请求数 / Input / Cached / Output / API Cost）
                    item(key = "overview_totals") {
                        RequestsOverviewCard(overview = overview, fallbackCount = totalCount)
                    }

                    // 系统提示词与工具概览卡
                    val sys = overview?.system
                    if (sys != null) {
                        item(key = "system_card") {
                            RequestsSystemCard(
                                system = sys,
                                expanded = systemExpanded,
                                onToggle = { systemExpanded = !systemExpanded },
                            )
                        }
                    }

                    // 加载更早轮次分页按钮
                    if (beforeCursor != null) {
                        item(key = "load_older") {
                            Box(modifier = Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                                KettuButton(
                                    text = if (loadingOlder) KettuStrings.t("Loading earlier turns…") else KettuStrings.t("Load earlier turns"),
                                    style = KettuButtonStyle.Subtle,
                                    compact = true,
                                    enabled = !loadingOlder,
                                    onClick = { scope.launch { loadOlder() } },
                                )
                            }
                        }
                    }

                    if (numberedTurns.isEmpty()) {
                        item(key = "empty_turns") {
                            KettuCard(modifier = Modifier.fillMaxWidth()) {
                                Text(
                                    text = KettuStrings.t("No requests yet"),
                                    style = KettuType.body,
                                    color = colors.ink3,
                                )
                            }
                        }
                    } else {
                        numberedTurns.forEach { (turn, numberedReqs) ->
                            item(key = "turn_head_${turn.id}") {
                                val turnIndex = turn.index ?: overview?.turns?.get(turn.id)
                                Row(
                                    modifier = Modifier.fillMaxWidth().padding(top = 4.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    Text(
                                        text = turnIndex?.let { KettuStrings.tf("Turn %lld", it) } ?: KettuStrings.t("Turn"),
                                        style = KettuType.section.copy(fontWeight = FontWeight.SemiBold),
                                        color = colors.ink,
                                    )
                                    if (turn.prompt.isNotBlank()) {
                                        Text(
                                            text = turn.prompt,
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                            modifier = Modifier.weight(1f),
                                        )
                                    } else {
                                        Spacer(Modifier.weight(1f))
                                    }
                                    Text(
                                        text = KettuStrings.tf("%lld req", turn.requests.size),
                                        style = KettuType.tag,
                                        color = colors.ink3,
                                    )
                                }
                            }

                            items(numberedReqs, key = { "${turn.id}_${it.second.id}_${it.first}" }) { (seq, req) ->
                                ModelRequestRowCard(
                                    seq = seq,
                                    request = req,
                                    expanded = expandedRequestId == req.id,
                                    onToggle = {
                                        expandedRequestId = if (expandedRequestId == req.id) null else req.id
                                    },
                                    onViewRaw = { openRawDialog(req, full = false) },
                                )
                            }
                        }
                    }

                    item { Spacer(Modifier.height(14.dp)) }
                }
            }
        }
    }

    // 原始请求/响应 JSON 弹窗
    if (inspectingRequest != null) {
        val req = inspectingRequest!!
        val prettyText = remember(rawPayload) {
            rawPayload?.let { payload ->
                runCatching { PrettyJson.encodeToString(JsonArray(payload.records)) }
                    .getOrElse { payload.records.joinToString("\n\n") { it.toString() } }
            }.orEmpty()
        }
        val highlightedJsonLines = remember(prettyText, colors.isDark) {
            if (prettyText.isBlank()) emptyList()
            else buildHighlightedLines(prettyText, CodeLanguage.JSON, colors)
        }

        Dialog(
            onDismissRequest = {
                inspectingRequest = null
                rawPayload = null
            },
            properties = DialogProperties(usePlatformDefaultWidth = false),
        ) {
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .background(colors.app)
                    .navigationBarsPadding(),
            ) {
                SecondaryTopBar(
                    title = req.model ?: KettuStrings.t("Raw JSON"),
                    subtitle = req.requestId ?: req.id,
                    onBack = {
                        inspectingRequest = null
                        rawPayload = null
                    },
                    trailing = {
                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            if (rawPayload?.folded == true) {
                                KettuButton(
                                    text = KettuStrings.t("Full (content)"),
                                    style = KettuButtonStyle.Subtle,
                                    compact = true,
                                    onClick = { openRawDialog(req, full = true) },
                                )
                            }
                            KettuButton(
                                text = KettuStrings.t("Copy"),
                                icon = KettuIcon.Copy,
                                compact = true,
                                enabled = prettyText.isNotBlank(),
                                onClick = {
                                    clipboard.setText(AnnotatedString(prettyText))
                                    app.showToast(KettuStrings.t("Copied"))
                                },
                            )
                        }
                    },
                )
                when {
                    loadingRaw -> {
                        Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                            DotMatrix(size = 20.dp, color = colors.fox, animated = true)
                        }
                    }
                    rawError != null -> {
                        Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                            SelectionContainer {
                                Text(text = rawError.orEmpty(), style = KettuType.body, color = colors.dangerStrong)
                            }
                        }
                    }
                    else -> {
                        val hScroll = rememberScrollState()
                        SelectionContainer {
                            LazyColumn(
                                modifier = Modifier
                                    .fillMaxSize()
                                    .background(colors.codeBlock)
                                    .horizontalScroll(hScroll),
                                contentPadding = PaddingValues(12.dp),
                            ) {
                                items(highlightedJsonLines.size, key = { it }) { idx ->
                                    Text(
                                        text = highlightedJsonLines[idx],
                                        style = KettuType.code,
                                        color = colors.ink,
                                        softWrap = false,
                                        maxLines = 1,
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

@Composable
private fun RequestsOverviewCard(overview: ModelRequestsOverview?, fallbackCount: Int) {
    val colors = Palette.colors
    val tokens = overview?.tokens
    val cells = listOf(
        KettuStrings.t("Requests") to (overview?.requests ?: fallbackCount).toString(),
        KettuStrings.t("Input") to (tokens?.inputTotal?.let(::formatCompactCount) ?: "—"),
        KettuStrings.t("Cached") to (tokens?.cacheRead?.let(::formatCompactCount) ?: "—"),
        KettuStrings.t("Output") to (tokens?.output?.let(::formatCompactCount) ?: "—"),
        KettuStrings.t("Cost") to (overview?.costUsd?.let { String.format(Locale.US, "$%.3f", it) } ?: "—"),
    )
    KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(horizontal = 8.dp, vertical = 12.dp)) {
        Row(modifier = Modifier.fillMaxWidth()) {
            cells.forEachIndexed { idx, (label, value) ->
                if (idx > 0) {
                    Box(
                        modifier = Modifier
                            .width(0.5.dp)
                            .height(34.dp)
                            .background(colors.line),
                    )
                }
                Column(
                    modifier = Modifier
                        .weight(1f)
                        .padding(horizontal = 6.dp),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Text(
                        text = label,
                        style = KettuType.tag,
                        color = colors.ink3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = value,
                        style = KettuType.rowTitle.copy(fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
    }
}

@Composable
private fun RequestsSystemCard(
    system: RequestsSystem,
    expanded: Boolean,
    onToggle: () -> Unit,
) {
    val colors = Palette.colors
    val totalChars = system.blocks.sumOf { it.chars }
    val totalTools = system.toolCount ?: system.groups.sumOf { it.tools.size }

    KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(13.dp)) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clickable(onClick = onToggle),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            KettuIconView(icon = KettuIcon.Doc, size = 18.dp, tint = colors.control)
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = if (system.kind == "instructions") {
                        KettuStrings.t("Instructions")
                    } else {
                        KettuStrings.t("System prompt and tools")
                    },
                    style = KettuType.rowTitle,
                    color = colors.ink,
                )
                Text(
                    text = KettuStrings.tf(
                        "%lld blocks · %@ chars · %lld tools",
                        system.blocks.size,
                        formatCompactInt(totalChars),
                        totalTools,
                    ),
                    style = KettuType.facts,
                    color = colors.ink3,
                )
            }
            KettuIconView(
                icon = if (expanded) KettuIcon.ChevronUp else KettuIcon.ChevronDown,
                size = 15.dp,
                tint = colors.ink3,
            )
        }
        AnimatedVisibility(visible = expanded) {
            Column(
                modifier = Modifier.padding(top = 10.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                system.blocks.forEachIndexed { idx, block ->
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(8.dp))
                            .background(colors.subtle)
                            .padding(8.dp),
                    ) {
                        Text(
                            text = KettuStrings.tf("Block %lld (%@ chars)", idx + 1, formatCompactInt(block.chars)),
                            style = KettuType.tag,
                            color = colors.ink3,
                        )
                        Text(
                            text = block.preview,
                            style = KettuType.code,
                            color = colors.ink,
                            maxLines = 4,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                if (system.groups.isNotEmpty()) {
                    Text(text = KettuStrings.t("Tool groups"), style = KettuType.tag, color = colors.ink3)
                    system.groups.forEach { g ->
                        Text(
                            text = "• ${g.name} (${g.tools.size}): ${g.tools.take(5).joinToString(", ")}",
                            style = KettuType.facts,
                            color = colors.ink2,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun ModelRequestRowCard(
    seq: Int,
    request: ModelRequest,
    expanded: Boolean,
    onToggle: () -> Unit,
    onViewRaw: () -> Unit,
) {
    val colors = Palette.colors
    val statusColor = when (request.status) {
        ModelRequest.Status.DONE -> colors.ok
        ModelRequest.Status.RUNNING -> colors.fox
        ModelRequest.Status.FAILED -> colors.dangerStrong
        ModelRequest.Status.OTHER -> colors.ink3
    }
    val durationText = if (request.sentAt != null && request.endedAt != null && request.endedAt!! >= request.sentAt!!) {
        val ms = (request.endedAt!! - request.sentAt!!).toLong()
        if (ms < 1000L) "${ms}ms" else String.format(Locale.US, "%.1fs", ms / 1000.0)
    } else {
        "—"
    }

    KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(13.dp)) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clickable(onClick = onToggle),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(
                text = "#$seq",
                style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                color = colors.ink3,
            )
            Box(
                modifier = Modifier
                    .size(7.dp)
                    .clip(CircleShape)
                    .background(statusColor),
            )
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = request.model ?: KettuStrings.t("Model request"),
                    style = KettuType.rowTitle,
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                val tokenSummary = buildList {
                    request.tokens.inputTotal?.let { add("In ${formatCompactCount(it)}") }
                    request.tokens.cacheRead?.takeIf { it > 0L }?.let { add("Cache ${formatCompactCount(it)}") }
                    request.tokens.output?.let { add("Out ${formatCompactCount(it)}") }
                    add(durationText)
                }.joinToString(" · ")
                Text(
                    text = tokenSummary,
                    style = KettuType.facts,
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            KettuIconView(
                icon = if (expanded) KettuIcon.ChevronUp else KettuIcon.ChevronDown,
                size = 15.dp,
                tint = colors.ink3,
            )
        }

        if (request.actions.isNotEmpty()) {
            Spacer(Modifier.height(6.dp))
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                request.actions.forEach { act ->
                    KettuTag(
                        text = if (act.count > 1) "${act.label} ×${act.count}" else act.label,
                        color = colors.ink2,
                        background = colors.subtle,
                    )
                }
            }
        }

        AnimatedVisibility(visible = expanded) {
            Column(
                modifier = Modifier.padding(top = 10.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

                if (!request.error.isNullOrBlank()) {
                    SelectionContainer {
                        Text(text = request.error!!, style = KettuType.facts, color = colors.dangerStrong)
                    }
                }

                if (request.sent.isNotEmpty()) {
                    Text(text = KettuStrings.t("Sent"), style = KettuType.tag, color = colors.ink3)
                    request.sent.take(6).forEach { part ->
                        Text(
                            text = "${part.label}: ${part.preview}",
                            style = KettuType.code,
                            color = colors.ink2,
                            maxLines = 3,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }

                if (request.received.isNotEmpty()) {
                    Text(text = KettuStrings.t("Received"), style = KettuType.tag, color = colors.ink3)
                    request.received.take(6).forEach { part ->
                        Text(
                            text = "${part.label}: ${part.preview}",
                            style = KettuType.code,
                            color = colors.ink,
                            maxLines = 3,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }

                if (request.raw.isNotBlank()) {
                    KettuButton(
                        text = KettuStrings.t("View raw JSON"),
                        icon = KettuIcon.Code,
                        style = KettuButtonStyle.Primary,
                        compact = true,
                        onClick = onViewRaw,
                    )
                }
            }
        }
    }
}

// ============================================================================
// 共享时间与紧凑数字格式化工具
// ============================================================================

private fun formatElapsedSince(startedAtMs: Double): String {
    val isZh = KettuStrings.isChinese()
    if (startedAtMs <= 0.0) return if (isZh) "0 秒" else "0s"
    val sec = ((System.currentTimeMillis() - startedAtMs.toLong()) / 1000L).coerceAtLeast(0L)
    return when {
        sec < 60L -> if (isZh) "${sec} 秒" else "${sec}s"
        sec < 3600L -> if (isZh) "${sec / 60L} 分 ${sec % 60L} 秒" else "${sec / 60L}m ${sec % 60L}s"
        else -> if (isZh) "${sec / 3600L} 小时 ${(sec % 3600L) / 60L} 分钟" else "${sec / 3600L}h ${(sec % 3600L) / 60L}m"
    }
}

private fun formatShortClock(epochMs: Double): String {
    if (epochMs <= 0.0) return ""
    val locale = if (KettuStrings.isChinese()) Locale.SIMPLIFIED_CHINESE else Locale.US
    val fmt = SimpleDateFormat("MM-dd HH:mm", locale)
    return fmt.format(Date(epochMs.toLong()))
}

private fun formatCompactInt(value: Int): String = formatCompactCount(value.toLong())

private fun formatCompactCount(value: Long): String {
    val sign = if (value < 0L) "-" else ""
    val absVal = kotlin.math.abs(value.toDouble())
    return when {
        absVal >= 1_000_000_000_000.0 -> String.format(Locale.US, "%s%.2fT", sign, absVal / 1_000_000_000_000.0)
        absVal >= 1_000_000_000.0 -> String.format(Locale.US, "%s%.2fB", sign, absVal / 1_000_000_000.0)
        absVal >= 1_000_000.0 -> String.format(Locale.US, "%s%.1fM", sign, absVal / 1_000_000.0)
        absVal >= 1_000.0 -> String.format(Locale.US, "%s%.1fk", sign, absVal / 1_000.0)
        else -> value.toString()
    }
}
