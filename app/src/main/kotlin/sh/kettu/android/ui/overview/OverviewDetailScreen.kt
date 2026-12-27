package cn.sparkon.tutti.ui.overview

import android.net.Uri
import androidx.browser.customtabs.CustomTabsIntent
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.app.TaskRef
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.LinkConfirmationDialog
import cn.sparkon.tutti.ui.common.deliverableFileDisplayName
import cn.sparkon.tutti.ui.common.openDeliverableFile
import cn.sparkon.tutti.ui.home.HomeChild
import cn.sparkon.tutti.ui.home.HomeNode
import cn.sparkon.tutti.ui.home.buildHostHomeTree
import cn.sparkon.tutti.ui.home.displayTitle
import cn.sparkon.tutti.ui.home.formatRelativeClock
import cn.sparkon.tutti.ui.home.formatShortAgo
import cn.sparkon.tutti.ui.home.hostHomeDerivedCache
import cn.sparkon.tutti.ui.home.projectDisplayName
import cn.sparkon.tutti.ui.main.RegisterTabletWorkbenchHeader
import cn.sparkon.tutti.ui.main.SecondaryTopBar
import sh.kettu.kit.client.task
import sh.kettu.kit.model.BlockedReason
import sh.kettu.kit.model.LastTurn
import sh.kettu.kit.model.PlanItem
import sh.kettu.kit.model.SessionOutputs
import sh.kettu.kit.model.StepState
import sh.kettu.kit.model.TaskDeliveryEntry
import sh.kettu.kit.model.TaskNeed
import sh.kettu.kit.model.TaskStatus
import sh.kettu.kit.model.TaskView
import sh.kettu.kit.model.formatWorkflowQuestionPreview

/** Work bucket used by Home greeting ready counts and [OverviewDetailScreen]. */
internal enum class OverviewBucket {
    NeedsYou,
    Ready,
    Running,
    /** Replied, while background tasks go on: neither running nor ready. */
    Background,
    Stopped,
}

/** Classifies a [HomeNode] into its [OverviewBucket]. */
internal fun classifyOverviewBucket(
    node: HomeNode,
    outputs: SessionOutputs? = null,
    nowMs: Long = System.currentTimeMillis(),
): OverviewBucket {
    if (node.needsYou) return OverviewBucket.NeedsYou
    if (node.running || node.task?.status == TaskStatus.RUNNING) return OverviewBucket.Running
    if (node.waitsOnBackground) return OverviewBucket.Background

    val task = node.task
    if (task != null) {
        return when (task.status) {
            TaskStatus.DONE -> OverviewBucket.Ready
            else -> OverviewBucket.Stopped
        }
    }

    val session = node.session ?: return OverviewBucket.Stopped
    if (session.isOverviewFailed()) return OverviewBucket.Stopped

    val hasDeliverable = !session.prs.isNullOrEmpty() || session.pr != null ||
        (outputs?.artifacts?.isNotEmpty() == true)
    val planDone = session.isOverviewPlanDone()
    val recentlyActive = (nowMs - session.updatedAt.toLong()) <= OVERVIEW_RECENTLY_ACTIVE_WINDOW_MS
    return if (hasDeliverable || planDone || (session.endedReason == LastTurn.Reason.END_TURN && recentlyActive)) {
        OverviewBucket.Ready
    } else {
        OverviewBucket.Stopped
    }
}

/** Counts NeedsYou items across [hosts] using cached Home trees. */
internal fun computeOverviewAttentionCount(hosts: List<Pair<HostModel, HostUiState>>): Int {
    var count = 0
    for ((host, state) in hosts) {
        count += hostHomeDerivedCache(host, state).overviewAttentionCount
    }
    return count
}

private data class OverviewDetailItem(
    val node: HomeNode,
    val bucket: OverviewBucket,
    val outputs: SessionOutputs? = null,
    val taskView: TaskView? = null,
) {
    val title: String get() = node.session?.displayTitle ?: node.task?.title ?: KettuStrings.t("Untitled")
    val updatedAt: Double get() = node.updatedAt
    val projectLabel: String
        get() = if (node.scratch) KettuStrings.t("No project") else node.hostState.projectDisplayName(node.projectPath)

    val prUrls: List<String>
        get() = buildList {
            node.session?.prs?.forEach { add(it.url) }
            node.session?.pr?.url?.let { if (it !in this) add(it) }
            outputs?.references?.filter { "/pull/" in it }?.forEach { if (it !in this) add(it) }
            taskView?.deliverables?.filterIsInstance<TaskDeliveryEntry.Deliverable.PullRequest>()
                ?.forEach { if (it.url !in this) add(it.url) }
        }

    val summaryLine: String?
        get() {
            taskView?.needs?.firstOrNull()?.let { need ->
                return describeDetailTaskNeed(need, taskView)
            }
            node.task?.askingQuestionStep?.question?.let(::formatWorkflowQuestionPreview)?.let { return it }
            outputs?.reply?.lineSequence()?.firstOrNull { it.isNotBlank() }?.let { return it.trim() }
            node.session?.description?.takeIf { it.isNotBlank() }?.let { return it }
            return taskView?.text?.lineSequence()?.firstOrNull { it.isNotBlank() }?.trim()
        }
}

/** Detail page for `AppRoute.OverviewDetail(hostId, parentId)`. */
@Composable
fun OverviewDetailScreen(
    app: AppModel,
    hostId: String,
    parentId: String,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
    embedded: Boolean = false,
) {
    val langVersion = LocalLanguageVersion.current
    @Suppress("UNUSED_VARIABLE")
    val langGuard = langVersion
    val context = LocalContext.current
    val colors = Palette.colors
    val host = remember(hostId) { app.hostById(hostId) }
    var pendingExternalUrl by remember { mutableStateOf<String?>(null) }

    val hostState = host?.state?.collectAsState()?.value
    val hostOutputs = host?.sessionOutputs?.collectAsState()?.value.orEmpty()
    val node = remember(host, hostState, parentId) {
        if (host != null && hostState != null) {
            buildHostHomeTree(host, hostState).firstOrNull { it.parentId == parentId }
        } else {
            null
        }
    }

    val headerTitle = when {
        node == null -> KettuStrings.t("Details")
        node.isTask -> KettuStrings.t("Task overview")
        else -> KettuStrings.t("Session overview")
    }
    RegisterTabletWorkbenchHeader(
        enabled = embedded,
        title = headerTitle,
        subtitle = hostState?.name?.takeIf { it.isNotBlank() },
    )

    if (host == null || hostState == null) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .background(colors.desk)
                .navigationBarsPadding(),
        ) {
            if (!embedded) {
                SecondaryTopBar(title = KettuStrings.t("Overview"), onBack = onBack)
            }
            Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text(text = KettuStrings.t("Computer not found"), style = KettuType.body, color = colors.ink3)
            }
        }
        return
    }

    val outputs = node?.session?.id?.let { hostOutputs[it] }
    var taskView by remember { mutableStateOf<TaskView?>(null) }

    LaunchedEffect(hostId, parentId, hostState.linkVisual, hostState.connectionEpoch) {
        if (hostState.linkVisual != HostLinkVisual.Online) return@LaunchedEffect
        val target = buildHostHomeTree(host, hostState).firstOrNull { it.parentId == parentId } ?: return@LaunchedEffect
        if (target.session != null) {
            host.fetchSessionOutputsIfNeeded(
                sessionId = target.session.id,
                sessionUpdatedAt = target.session.updatedAt,
                force = true,
            )
        } else if (target.task != null) {
            runCatching { host.client.task(target.task.id) }.onSuccess { taskView = it }
        }
    }

    var nowMs by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(Unit) {
        while (true) {
            delay(30_000L)
            nowMs = System.currentTimeMillis()
        }
    }

    if (node == null) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .background(colors.desk)
                .navigationBarsPadding(),
        ) {
            if (!embedded) {
                SecondaryTopBar(title = KettuStrings.t("Overview"), onBack = onBack)
            }
            Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text(text = KettuStrings.t("Session or task no longer exists"), style = KettuType.body, color = colors.ink3)
            }
        }
        return
    }

    val item = remember(node, outputs, taskView, nowMs) {
        OverviewDetailItem(
            node = node,
            bucket = classifyOverviewBucket(node, outputs, nowMs),
            outputs = outputs,
            taskView = taskView,
        )
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk),
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            if (!embedded) {
                SecondaryTopBar(
                    title = if (node.isTask) KettuStrings.t("Task overview") else KettuStrings.t("Session overview"),
                    subtitle = hostState.name,
                    onBack = onBack,
                )
            }

            LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 14.dp, bottom = 104.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                item(key = "detail_hero") {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            OverviewDetailBucketBadge(item.bucket)
                            Spacer(Modifier.weight(1f))
                            Text(
                                text = formatRelativeClock(item.updatedAt),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        }
                        Spacer(Modifier.height(10.dp))
                        Text(text = item.title, style = KettuType.hello, color = colors.ink)
                        Spacer(Modifier.height(8.dp))
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            HostSystemIcon(system = hostState.platform, size = 14.dp, tint = colors.ink3)
                            Text(
                                text = "${hostState.name} · ${item.projectLabel}",
                                style = KettuType.facts,
                                color = colors.ink2,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        val branch = node.session?.branch ?: node.task?.branch
                        if (!branch.isNullOrBlank()) {
                            Spacer(Modifier.height(4.dp))
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                KettuIconView(icon = KettuIcon.Branch, size = 13.dp, tint = colors.ink3)
                                Text(text = branch, style = KettuType.code, color = colors.ink2)
                            }
                        }
                    }
                }

                item.summaryLine?.let { summary ->
                    item(key = "detail_summary") {
                        KettuCard(modifier = Modifier.fillMaxWidth()) {
                            Text(text = KettuStrings.t("Summary"), style = KettuType.section, color = colors.ink3)
                            Spacer(Modifier.height(6.dp))
                            Text(text = summary, style = KettuType.body, color = colors.ink)
                        }
                    }
                }

                val deliverables = taskView?.deliverables.orEmpty()
                val artifacts = outputs?.artifacts.orEmpty()
                if (item.prUrls.isNotEmpty() || artifacts.isNotEmpty() || deliverables.isNotEmpty()) {
                    item(key = "detail_outputs") {
                        KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                            Text(
                                text = KettuStrings.t("To take"),
                                style = KettuType.section,
                                color = colors.ink3,
                                modifier = Modifier.padding(start = 14.dp, end = 14.dp, top = 12.dp, bottom = 6.dp),
                            )
                            item.prUrls.forEach { url ->
                                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clickable { pendingExternalUrl = url }
                                        .padding(horizontal = 14.dp, vertical = 11.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    KettuIconView(icon = KettuIcon.Pr, size = 17.dp, tint = colors.ghOpen)
                                    Text(
                                        text = url.removePrefix("https://github.com/"),
                                        style = KettuType.buttonSmall,
                                        color = colors.ink,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        modifier = Modifier.weight(1f),
                                    )
                                    KettuIconView(icon = KettuIcon.External, size = 14.dp, tint = colors.faint)
                                }
                            }
                            artifacts.forEach { art ->
                                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clickable { onNavigate(AppRoute.Artifact(host.id, art.id)) }
                                        .padding(horizontal = 14.dp, vertical = 11.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    KettuIconView(icon = KettuIcon.Artifacts, size = 17.dp, tint = colors.control)
                                    Text(
                                        text = art.title.ifBlank { KettuStrings.t("Artifact") },
                                        style = KettuType.buttonSmall,
                                        color = colors.ink,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        modifier = Modifier.weight(1f),
                                    )
                                    KettuIconView(icon = KettuIcon.ChevronRight, size = 15.dp, tint = colors.faint)
                                }
                            }
                            deliverables.forEach { d ->
                                when (d) {
                                    is TaskDeliveryEntry.Deliverable.Document -> {
                                        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                        Row(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .clickable { onNavigate(AppRoute.Artifact(host.id, d.artifactId)) }
                                                .padding(horizontal = 14.dp, vertical = 11.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                                        ) {
                                            KettuIconView(icon = KettuIcon.Doc, size = 17.dp, tint = colors.control)
                                            Text(text = d.title, style = KettuType.buttonSmall, color = colors.ink, modifier = Modifier.weight(1f))
                                            KettuIconView(icon = KettuIcon.ChevronRight, size = 15.dp, tint = colors.faint)
                                        }
                                    }
                                    is TaskDeliveryEntry.Deliverable.File -> {
                                        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                        val deliverableProjectPath = taskView?.summary?.projectPath?.takeIf { it.isNotBlank() } ?: node.projectPath
                                        Row(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .clickable {
                                                    openDeliverableFile(
                                                        hostId = host.id,
                                                        projectPath = deliverableProjectPath,
                                                        rawPath = d.path,
                                                        onNavigate = onNavigate,
                                                        onError = { app.showToast(it) },
                                                    )
                                                }
                                                .padding(horizontal = 14.dp, vertical = 11.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                                        ) {
                                            KettuIconView(icon = KettuIcon.File, size = 17.dp, tint = colors.ink2)
                                            Column(modifier = Modifier.weight(1f)) {
                                                Text(text = d.title.ifBlank { deliverableFileDisplayName(d.path) }, style = KettuType.buttonSmall, color = colors.ink)
                                                Text(text = d.path, style = KettuType.code, color = colors.ink3, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                            }
                                            KettuIconView(icon = KettuIcon.ChevronRight, size = 15.dp, tint = colors.faint)
                                        }
                                    }
                                    is TaskDeliveryEntry.Deliverable.Link -> {
                                        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                        Row(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .clickable { pendingExternalUrl = d.url }
                                                .padding(horizontal = 14.dp, vertical = 11.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                                        ) {
                                            KettuIconView(icon = KettuIcon.Link, size = 17.dp, tint = colors.control)
                                            Text(text = d.title, style = KettuType.buttonSmall, color = colors.ink, modifier = Modifier.weight(1f))
                                            KettuIconView(icon = KettuIcon.External, size = 14.dp, tint = colors.faint)
                                        }
                                    }
                                    is TaskDeliveryEntry.Deliverable.PullRequest -> Unit
                                }
                            }
                        }
                    }
                }

                val taskSteps = node.task?.steps.orEmpty()
                val planItems = outputs?.plan.orEmpty()
                if (taskSteps.isNotEmpty() || planItems.isNotEmpty()) {
                    item(key = "detail_steps") {
                        KettuCard(modifier = Modifier.fillMaxWidth()) {
                            Text(text = KettuStrings.t("Steps"), style = KettuType.section, color = colors.ink3)
                            Spacer(Modifier.height(10.dp))
                            if (taskSteps.isNotEmpty()) {
                                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                    taskSteps.forEach { step ->
                                        val (icon, tint) = when (step.state) {
                                            StepState.DONE -> KettuIcon.CheckCircle to colors.ok
                                            StepState.RUNNING -> KettuIcon.Play to colors.fox
                                            StepState.NEEDS_YOU -> KettuIcon.AlertCircle to colors.limitWarn
                                            StepState.ERROR -> KettuIcon.XCircle to colors.dangerStrong
                                            else -> KettuIcon.Circle to colors.faint
                                        }
                                        Row(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .clip(RoundedCornerShape(8.dp))
                                                .clickable(enabled = step.sessionId != null) {
                                                    step.sessionId?.let { sid ->
                                                        onNavigate(AppRoute.Session(SessionRef(host.id, sid)))
                                                    }
                                                }
                                                .padding(vertical = 4.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                                        ) {
                                            KettuIconView(icon = icon, size = 16.dp, tint = tint)
                                            Text(text = step.name, style = KettuType.buttonSmall, color = colors.ink, modifier = Modifier.weight(1f))
                                            step.agentId?.let { AgentMark(agentId = it, size = 16.dp) }
                                        }
                                    }
                                }
                            } else {
                                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                    planItems.forEach { step ->
                                        val (icon, tint) = when (step.status) {
                                            PlanItem.Status.COMPLETED -> KettuIcon.CheckCircle to colors.ok
                                            PlanItem.Status.IN_PROGRESS -> KettuIcon.Play to colors.fox
                                            PlanItem.Status.PENDING -> KettuIcon.Circle to colors.faint
                                        }
                                        Row(
                                            verticalAlignment = Alignment.Top,
                                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                                        ) {
                                            KettuIconView(icon = icon, size = 16.dp, tint = tint, modifier = Modifier.padding(top = 2.dp))
                                            Text(
                                                text = step.content,
                                                style = KettuType.facts,
                                                color = if (step.status == PlanItem.Status.COMPLETED) colors.ink3 else colors.ink,
                                                modifier = Modifier.weight(1f),
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                if (node.children.isNotEmpty() || node.subagents.isNotEmpty()) {
                    item(key = "detail_subsessions") {
                        KettuCard(modifier = Modifier.fillMaxWidth()) {
                            Text(text = KettuStrings.t("Sub-sessions"), style = KettuType.section, color = colors.ink3)
                            Spacer(Modifier.height(10.dp))
                            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                node.children.forEach { child ->
                                    DetailBranchRow(
                                        child = child,
                                        onClick = {
                                            child.sessionId?.let { sid ->
                                                onNavigate(AppRoute.Session(SessionRef(host.id, sid)))
                                            }
                                        },
                                    )
                                }
                                node.subagents.forEach { sub ->
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .clip(RoundedCornerShape(8.dp))
                                            .background(colors.subtle)
                                            .clickable { onNavigate(AppRoute.Session(SessionRef(host.id, sub.id))) }
                                            .padding(horizontal = 10.dp, vertical = 8.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        AgentMark(
                                            agentId = sub.agentId,
                                            size = 16.dp,
                                            color = node.hostState.agentColor(sub.agentId),
                                            dotRingColor = colors.subtle,
                                        )
                                        Text(
                                            text = sub.displayTitle,
                                            style = KettuType.facts,
                                            color = colors.ink,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                            modifier = Modifier.weight(1f),
                                        )
                                        Text(text = formatShortAgo(sub.updatedAt), style = KettuType.tag, color = colors.faint)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        Column(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .fillMaxWidth()
                .background(colors.app)
                .navigationBarsPadding(),
        ) {
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 12.dp),
            ) {
                KettuButton(
                    text = if (node.isTask) KettuStrings.t("Open task") else KettuStrings.t("Open session"),
                    icon = if (node.isTask) KettuIcon.Workflow else KettuIcon.Chat,
                    style = KettuButtonStyle.InkFill,
                    onClick = {
                        when {
                            node.session != null -> onNavigate(AppRoute.Session(SessionRef(node.host.id, node.session.id)))
                            node.task != null -> onNavigate(AppRoute.Task(TaskRef(node.host.id, node.task.id)))
                        }
                    },
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }

    pendingExternalUrl?.let { url ->
        LinkConfirmationDialog(
            url = url,
            onConfirm = {
                pendingExternalUrl = null
                runCatching {
                    CustomTabsIntent.Builder().build().launchUrl(context, Uri.parse(url))
                }
            },
            onDismiss = { pendingExternalUrl = null },
        )
    }
}

@Composable
private fun DetailBranchRow(child: HomeChild, onClick: () -> Unit) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(8.dp))
            .background(colors.subtle)
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        KettuIconView(
            icon = if (child.startedHere) KettuIcon.Chat else KettuIcon.Subsession,
            size = 15.dp,
            tint = colors.iconInk,
        )
        val rowLabel = when {
            child.startedHere -> KettuStrings.t("Started here")
            child.step != null && child.roundNumber != null -> KettuStrings.tf("%@ · Round %lld", child.step.name, child.roundNumber)
            else -> child.session?.displayTitle ?: child.step?.name ?: KettuStrings.t("Untitled")
        }
        Text(
            text = rowLabel,
            style = KettuType.facts,
            color = colors.ink,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        child.session?.updatedAt?.let { ts ->
            Text(text = formatShortAgo(ts), style = KettuType.tag, color = colors.faint)
        }
    }
}

@Composable
private fun OverviewDetailBucketBadge(bucket: OverviewBucket) {
    val colors = Palette.colors
    val (label, fg, bg) = when (bucket) {
        OverviewBucket.NeedsYou -> Triple(KettuStrings.t("Needs you"), colors.att, colors.attTint)
        OverviewBucket.Ready -> Triple(KettuStrings.t("Ready to deliver"), colors.success, colors.successTint)
        OverviewBucket.Running -> Triple(KettuStrings.t("Running"), colors.fox, colors.attTint)
        OverviewBucket.Background ->
            Triple(KettuStrings.t("Still running in background"), colors.ink2, colors.subtle)
        OverviewBucket.Stopped -> Triple(KettuStrings.t("Stopped"), colors.ink2, colors.subtle)
    }
    KettuTag(text = label, color = fg, background = bg)
}

private fun describeDetailTaskNeed(need: TaskNeed, view: TaskView): String {
    val stepName = need.stepIdOrNull?.let { view.workflow.stepName(it) } ?: ""
    return when (need) {
        is TaskNeed.Person -> KettuStrings.tf("Your input is needed for %@", stepName)
        is TaskNeed.Review -> KettuStrings.tf("Ready for your review: %@", stepName)
        is TaskNeed.Asking -> need.question?.takeIf { it.isNotBlank() }?.let(::formatWorkflowQuestionPreview)
            ?: KettuStrings.tf("Agent is asking in %@", stepName)
        is TaskNeed.Blocked -> when (val r = need.reason) {
            is BlockedReason.Limit -> KettuStrings.tf("Paused at limit for %@", r.agentId)
            is BlockedReason.Unusable -> KettuStrings.tf("%@ unavailable: %@", r.agentId, r.why)
            BlockedReason.NoAgent -> KettuStrings.t("No available agent for this step")
            BlockedReason.NoPicker -> KettuStrings.t("Waiting for agent selection")
            is BlockedReason.Picking -> KettuStrings.t("Picking the next agent…")
            BlockedReason.Unknown -> KettuStrings.tf("Blocked at %@", stepName)
        }
        is TaskNeed.Stuck -> need.detail?.takeIf { it.isNotBlank() } ?: KettuStrings.tf("Stuck at %@", stepName)
        is TaskNeed.EndMerge -> need.error?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Merge conflicts need attention")
        is TaskNeed.CircuitBreaker -> KettuStrings.t("Task paused by circuit breaker")
        TaskNeed.Unknown -> KettuStrings.t("Needs your attention")
    }
}
