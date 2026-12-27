package cn.sparkon.tutti.ui.overview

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
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionPanelKind
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuMarkdown
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.LazyListKeyUtils
import cn.sparkon.tutti.ui.artifacts.artifactKindPalette
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.home.formatShortAgo
import sh.kettu.kit.client.artifactFile
import sh.kettu.kit.client.readArtifact
import sh.kettu.kit.client.task
import sh.kettu.kit.model.AgentInboxArtifact
import sh.kettu.kit.model.ArtifactContent
import sh.kettu.kit.model.ArtifactKind
import sh.kettu.kit.model.DiffLine
import sh.kettu.kit.model.PlanItem
import sh.kettu.kit.model.SessionOutputs
import sh.kettu.kit.model.StepState
import sh.kettu.kit.model.TaskView
import sh.kettu.kit.model.ThreadEntry
import sh.kettu.kit.model.ThreadState

/**
 * Clickable context chips rendered in the Decision Stage body (`Changes diff`, `Artifact`, `Recent thread`).
 * Tapping any chip opens [OverviewContextBottomSheet] directly on the matching tab.
 */
@Composable
internal fun ReviewContextChipsRow(
    diffFileCount: Int,
    diffAdded: Int,
    diffRemoved: Int,
    artifacts: List<AgentInboxArtifact>,
    hasThread: Boolean,
    onOpenDiff: () -> Unit,
    onOpenArtifact: (String) -> Unit,
    onOpenThread: () -> Unit,
    modifier: Modifier = Modifier,
) {
    if (diffFileCount == 0 && artifacts.isEmpty() && !hasThread) return
    val colors = Palette.colors

    Row(
        modifier = modifier
            .fillMaxWidth()
            .horizontalScroll(rememberScrollState()),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (diffFileCount > 0) {
            ContextChipPill(
                icon = KettuIcon.Code,
                label = KettuStrings.tf("Changes diff (%lld)", diffFileCount.toLong()),
                trailing = if (diffAdded > 0 || diffRemoved > 0) {
                    {
                        Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                            if (diffAdded > 0) {
                                Text("+$diffAdded", style = KettuType.code.tabular, color = colors.added)
                            }
                            if (diffRemoved > 0) {
                                Text("−$diffRemoved", style = KettuType.code.tabular, color = colors.removed)
                            }
                        }
                    }
                } else {
                    null
                },
                onClick = onOpenDiff,
            )
        }
        artifacts.take(2).forEach { art ->
            val chipKind = ArtifactKind.fromWireKind(art.kind)
            ContextChipPill(
                icon = artifactKindPalette(chipKind).symbolIcon,
                label = KettuStrings.tf("Artifact · %@", art.title),
                onClick = { onOpenArtifact(art.id) },
            )
        }
        if (artifacts.size > 2) {
            ContextChipPill(
                icon = KettuIcon.Artifacts,
                label = KettuStrings.tf("Artifacts (%lld)", artifacts.size.toLong()),
                onClick = { onOpenArtifact(artifacts.first().id) },
            )
        }
        if (hasThread) {
            ContextChipPill(
                icon = KettuIcon.Comment,
                label = KettuStrings.t("Recent thread"),
                onClick = onOpenThread,
            )
        }
    }
}

@Composable
private fun ContextChipPill(
    icon: KettuIcon,
    label: String,
    trailing: (@Composable () -> Unit)? = null,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .clip(RoundedCornerShape(8.dp))
            .background(colors.subtle)
            .border(0.5.dp, colors.line, RoundedCornerShape(8.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        KettuIconView(icon = icon, size = 13.dp, tint = colors.ink2)
        Text(
            text = label,
            style = KettuType.facts.copy(fontSize = 12.sp, fontWeight = FontWeight.Medium),
            color = colors.ink,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        trailing?.invoke()
    }
}

/**
 * Native Material 3 half-screen [ModalBottomSheet] providing on-demand context preview
 * (`Changes diff` / `Artifact preview` / `Recent thread`) without leaving the decision stage.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun OverviewContextBottomSheet(
    subject: OverviewContextSubject,
    initialTab: OverviewContextTab,
    initialArtifactId: String?,
    sessionOutputs: SessionOutputs?,
    cachedTaskView: TaskView?,
    onDismiss: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val colors = Palette.colors
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = false)
    val density = LocalDensity.current
    val screenHeightDp = with(density) { LocalWindowInfo.current.containerSize.height.toDp().value.toInt().coerceAtLeast(360) }

    var activeTab by remember(subject, initialTab) { mutableStateOf(initialTab) }
    var selectedArtifactId by remember(subject, initialArtifactId) { mutableStateOf(initialArtifactId) }
    var threadState by remember(subject.host.id, subject.sessionId) { mutableStateOf<ThreadState?>(null) }
    var threadLoading by remember(subject.host.id, subject.sessionId) { mutableStateOf(false) }
    var loadedTaskView by remember(subject.host.id, subject.taskId, cachedTaskView) { mutableStateOf(cachedTaskView) }
    var artifactContent by remember { mutableStateOf<ArtifactContent?>(null) }
    var artifactPreviewMarkdown by remember { mutableStateOf<String?>(null) }
    var artifactLoading by remember { mutableStateOf(false) }

    // Load thread snapshot lazily when the sheet opens for diff or recent thread.
    LaunchedEffect(subject.host.id, subject.sessionId) {
        val sid = subject.sessionId ?: return@LaunchedEffect
        if (!subject.host.isOnline) return@LaunchedEffect
        threadLoading = true
        val snap = runCatching { subject.host.client.open(sid) }.getOrNull()
        if (snap != null) {
            threadState = ThreadState.fromSnapshot(snap)
        }
        threadLoading = false
    }

    // Load task view if needed for workflow steps & document artifacts.
    LaunchedEffect(subject.host.id, subject.taskId) {
        val tid = subject.taskId ?: return@LaunchedEffect
        if (loadedTaskView != null || !subject.host.isOnline) return@LaunchedEffect
        loadedTaskView = runCatching { subject.host.client.task(tid) }.getOrNull()
    }

    val diffFiles = remember(threadState, subject.projectPath, subject.focusEntryId) {
        extractOverviewDiffFiles(threadState, subject.projectPath, subject.focusEntryId)
    }
    val recentMessages = remember(threadState) {
        extractOverviewRecentMessages(threadState)
    }
    val artifacts = remember(subject.extraArtifacts, loadedTaskView, sessionOutputs) {
        val byId = LinkedHashMap<String, AgentInboxArtifact>()
        subject.extraArtifacts.forEach { byId[it.id] = it }
        loadedTaskView?.rounds?.forEach { round ->
            round.document?.let { doc ->
                byId.putIfAbsent(doc.artifactId, AgentInboxArtifact(id = doc.artifactId, title = doc.title))
            }
        }
        sessionOutputs?.artifacts?.forEach { art ->
            byId.putIfAbsent(art.id, AgentInboxArtifact(id = art.id, title = art.title))
        }
        byId.values.toList()
    }
    val activeArtifact = remember(artifacts, selectedArtifactId) {
        artifacts.firstOrNull { it.id == selectedArtifactId } ?: artifacts.firstOrNull()
    }

    LaunchedEffect(activeTab, activeArtifact?.id, subject.host.id) {
        if (activeTab != OverviewContextTab.Artifact) return@LaunchedEffect
        val art = activeArtifact ?: run {
            artifactContent = null
            artifactPreviewMarkdown = null
            return@LaunchedEffect
        }
        if (!subject.host.isOnline) return@LaunchedEffect
        artifactLoading = true
        artifactPreviewMarkdown = null
        val loaded = runCatching { subject.host.client.readArtifact(art.id, art.version) }.getOrNull()
        artifactContent = loaded
        if (loaded != null && !loaded.isUnknown) {
            val mdFile = loaded.files.firstOrNull {
                it.path.endsWith(".md", ignoreCase = true) || it.path.endsWith(".txt", ignoreCase = true)
            }
            if (mdFile != null) {
                artifactPreviewMarkdown = runCatching {
                    subject.host.client.artifactFile(art.id, loaded.version, mdFile.path).decodeToString()
                }.getOrNull()
            } else if (loaded.html.isNotBlank()) {
                artifactPreviewMarkdown = loaded.html
                    .replace(Regex("<style[^>]*>[\\s\\S]*?</style>", RegexOption.IGNORE_CASE), "")
                    .replace(Regex("<script[^>]*>[\\s\\S]*?</script>", RegexOption.IGNORE_CASE), "")
                    .replace(Regex("<[^>]+>"), " ")
                    .replace(Regex("\\s+"), " ")
                    .trim()
                    .take(1500)
                    .takeIf { it.isNotBlank() }
            }
        }
        artifactLoading = false
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = colors.card,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 320.dp, max = (screenHeightDp * 0.72f).dp)
                .navigationBarsPadding(),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                KettuSegmentedControl(
                    options = listOf(
                        OverviewContextTab.Diff to KettuStrings.t("Changes diff"),
                        OverviewContextTab.Artifact to KettuStrings.t("Artifact preview"),
                        OverviewContextTab.Thread to KettuStrings.t("Recent thread"),
                    ),
                    selected = activeTab,
                    onSelect = { activeTab = it },
                    modifier = Modifier.weight(1f),
                )
            }

            Spacer(Modifier.height(8.dp))
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

            when (activeTab) {
                OverviewContextTab.Diff -> ContextDiffTabBody(
                    diffFiles = diffFiles,
                    subject = subject,
                    loading = threadLoading,
                    onOpenGit = {
                        onDismiss()
                        val sid = subject.sessionId
                        if (sid != null) {
                            onNavigate(AppRoute.SessionPanel(SessionRef(subject.host.id, sid), SessionPanelKind.Changes))
                        } else if (subject.projectPath.isNotBlank()) {
                            onNavigate(AppRoute.ProjectPanel(subject.host.id, subject.projectPath, SessionPanelKind.Changes))
                        }
                    },
                )
                OverviewContextTab.Artifact -> ContextArtifactTabBody(
                    artifacts = artifacts,
                    activeArtifact = activeArtifact,
                    content = artifactContent,
                    previewMarkdown = artifactPreviewMarkdown,
                    loading = artifactLoading,
                    onSelectArtifact = { selectedArtifactId = it },
                    onOpenFull = { artId ->
                        onDismiss()
                        onNavigate(AppRoute.Artifact(subject.host.id, artId))
                    },
                )
                OverviewContextTab.Thread -> ContextThreadTabBody(
                    subject = subject,
                    sessionOutputs = sessionOutputs,
                    taskView = loadedTaskView,
                    recentMessages = recentMessages,
                    loading = threadLoading,
                )
            }
        }
    }
}

@Composable
private fun ContextDiffTabBody(
    diffFiles: List<OverviewParsedDiffFile>,
    subject: OverviewContextSubject,
    loading: Boolean,
    onOpenGit: () -> Unit,
) {
    val colors = Palette.colors
    if (loading && diffFiles.isEmpty() && subject.delivery == null) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .padding(32.dp),
            contentAlignment = Alignment.Center,
        ) {
            CircularProgressIndicator(strokeWidth = 2.dp, modifier = Modifier.size(22.dp), color = colors.ink3)
        }
        return
    }
    if (diffFiles.isEmpty() && (subject.delivery?.files ?: 0) <= 0) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .padding(32.dp),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                text = KettuStrings.t("No code diff for this item"),
                style = KettuType.facts,
                color = colors.ink3,
            )
        }
        return
    }

    val diffKeys = remember(diffFiles) {
        LazyListKeyUtils.uniqueScopedKeys("diff", diffFiles) { it.path }
    }

    LazyColumn(
        modifier = Modifier.fillMaxWidth(),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        if (diffFiles.isEmpty() && subject.delivery != null) {
            val d = subject.delivery
            item(key = "delivery_summary") {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(colors.subtle)
                        .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                        .padding(12.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text("+${d.added ?: 0}", style = KettuType.code.tabular, color = colors.added)
                        Text("−${d.removed ?: 0}", style = KettuType.code.tabular, color = colors.removed)
                        Text(
                            KettuStrings.tf("%lld files (overview)", (d.files ?: 0).toLong()),
                            style = KettuType.facts,
                            color = colors.ink2,
                        )
                    }
                    if (!d.base.isNullOrBlank()) {
                        Text(
                            text = "${KettuStrings.t("Base branch")}: ${d.base}",
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                }
            }
        } else {
            itemsIndexed(diffFiles, key = { idx, _ -> diffKeys[idx] }) { _, file ->
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(colors.card)
                        .border(0.5.dp, colors.line, RoundedCornerShape(10.dp)),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .background(colors.subtle)
                            .padding(horizontal = 10.dp, vertical = 7.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Text(
                            text = file.displayPath,
                            style = KettuType.code.copy(fontSize = 12.sp),
                            color = colors.ink,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                        if (file.added > 0) {
                            Text("+${file.added}", style = KettuType.code.tabular, color = colors.added)
                        }
                        if (file.removed > 0) {
                            Text("−${file.removed}", style = KettuType.code.tabular, color = colors.removed)
                        }
                    }
                    if (file.lines.isNotEmpty()) {
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .horizontalScroll(rememberScrollState())
                                .padding(vertical = 4.dp),
                        ) {
                            file.lines.forEach { dl ->
                                val lineBg = when (dl.kind) {
                                    DiffLine.Kind.ADDED -> colors.diffAdd
                                    DiffLine.Kind.REMOVED -> colors.diffDel
                                    DiffLine.Kind.CONTEXT -> Color.Transparent
                                }
                                val lineFg = when (dl.kind) {
                                    DiffLine.Kind.ADDED -> colors.added
                                    DiffLine.Kind.REMOVED -> colors.removed
                                    DiffLine.Kind.CONTEXT -> colors.ink2
                                }
                                Text(
                                    text = dl.text,
                                    style = KettuType.code.copy(fontSize = 11.5.sp),
                                    color = lineFg,
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .background(lineBg)
                                        .padding(horizontal = 10.dp, vertical = 1.dp),
                                )
                            }
                        }
                    }
                }
            }
        }

        if (subject.sessionId != null || subject.projectPath.isNotBlank()) {
            item(key = "open_git") {
                KettuButton(
                    text = KettuStrings.t("View full diff in Git"),
                    icon = KettuIcon.Branch,
                    style = KettuButtonStyle.Subtle,
                    compact = true,
                    onClick = onOpenGit,
                )
            }
        }
    }
}

@Composable
private fun ContextArtifactTabBody(
    artifacts: List<AgentInboxArtifact>,
    activeArtifact: AgentInboxArtifact?,
    content: ArtifactContent?,
    previewMarkdown: String?,
    loading: Boolean,
    onSelectArtifact: (String) -> Unit,
    onOpenFull: (String) -> Unit,
) {
    val colors = Palette.colors
    if (activeArtifact == null) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .padding(32.dp),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                text = KettuStrings.t("No artifacts linked to this item"),
                style = KettuType.facts,
                color = colors.ink3,
            )
        }
        return
    }

    LazyColumn(
        modifier = Modifier.fillMaxWidth(),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        if (artifacts.size > 1) {
            item(key = "art_pills") {
                LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    items(LazyListKeyUtils.deduplicateByKey(artifacts) { it.id }, key = { "art:${it.id}" }) { art ->
                        val selected = art.id == activeArtifact.id
                        Box(
                            modifier = Modifier
                                .clip(RoundedCornerShape(999.dp))
                                .background(if (selected) colors.inkFill else colors.subtle)
                                .border(0.5.dp, if (selected) colors.inkFill else colors.line, RoundedCornerShape(999.dp))
                                .clickable { onSelectArtifact(art.id) }
                                .padding(horizontal = 10.dp, vertical = 5.dp),
                        ) {
                            Text(
                                text = art.title,
                                style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                                color = if (selected) colors.onFill else colors.ink2,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                }
            }
        }

        item(key = "art_bar") {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(
                    text = activeArtifact.title,
                    style = KettuType.rowTitle.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                KettuButton(
                    text = KettuStrings.t("Open full viewer"),
                    icon = KettuIcon.External,
                    style = KettuButtonStyle.Subtle,
                    compact = true,
                    onClick = { onOpenFull(activeArtifact.id) },
                )
            }
        }

        item(key = "art_preview") {
            if (loading) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(vertical = 24.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    CircularProgressIndicator(strokeWidth = 2.dp, modifier = Modifier.size(20.dp), color = colors.ink3)
                }
            } else {
                val previewText = previewMarkdown?.trim()?.takeIf { it.isNotEmpty() }
                val isUnknown = content?.isUnknown == true ||
                    (content == null && activeArtifact.kind != null && ArtifactKind.fromWireKind(activeArtifact.kind) == ArtifactKind.UNKNOWN)
                if (isUnknown) {
                    val rawType = content?.unknownTypeName ?: activeArtifact.kind?.trim()?.takeIf { it.isNotEmpty() }
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(10.dp))
                            .background(colors.subtle)
                            .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                            .padding(14.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Text(
                            text = KettuStrings.t("This Kettu can't show it yet"),
                            style = KettuType.rowTitle,
                            color = colors.ink,
                        )
                        Text(
                            text = KettuStrings.t("It was made with a newer Kettu. Update this app to see it, or open it on your computer."),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                        if (rawType != null) {
                            Text(
                                text = rawType.take(32),
                                style = KettuType.tag,
                                color = colors.ink2,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                } else if (previewText != null) {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(10.dp))
                            .background(colors.subtle)
                            .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                            .padding(12.dp),
                    ) {
                        KettuMarkdown(markdown = previewText.take(4000))
                    }
                } else {
                    val meta = buildList {
                        val rawType = content?.type?.name?.takeIf { it.isNotBlank() }
                            ?: activeArtifact.kind?.takeIf { it.isNotBlank() }
                        val resolvedKind = ArtifactKind.fromWireKind(rawType)
                        if (rawType != null) {
                            add(
                                if (resolvedKind != ArtifactKind.UNKNOWN) {
                                    cn.sparkon.tutti.ui.artifacts.artifactKindShortName(resolvedKind)
                                } else {
                                    rawType
                                },
                            )
                        }
                        content?.version?.let { add("v$it") }
                        val count = content?.files?.size ?: 0
                        if (count > 0) add(KettuStrings.tf("%lld files (overview)", count.toLong()))
                    }.joinToString(" · ")
                    Text(
                        text = meta.ifBlank { KettuStrings.t("Artifact") },
                        style = KettuType.facts,
                        color = colors.ink3,
                    )
                }
            }
        }
    }
}

@Composable
private fun ContextThreadTabBody(
    subject: OverviewContextSubject,
    sessionOutputs: SessionOutputs?,
    taskView: TaskView?,
    recentMessages: List<OverviewRecentMessage>,
    loading: Boolean,
) {
    val colors = Palette.colors
    val taskSummary = subject.taskId?.let { tid -> subject.hostState.tasks.firstOrNull { it.id == tid } }
    val goal = taskView?.text?.trim()?.takeIf { it.isNotEmpty() }
        ?: sessionOutputs?.reply?.lineSequence()?.firstOrNull { it.isNotBlank() }?.trim()

    val steps: List<Triple<String, Boolean, Boolean>> = remember(taskSummary, sessionOutputs) {
        when {
            taskSummary != null -> taskSummary.steps.map { step ->
                Triple(
                    step.name.ifBlank { step.id },
                    step.state == StepState.DONE,
                    step.state == StepState.RUNNING || step.state == StepState.NEEDS_YOU,
                )
            }
            !sessionOutputs?.plan.isNullOrEmpty() -> sessionOutputs!!.plan!!.map { p ->
                Triple(
                    p.content,
                    p.status == PlanItem.Status.COMPLETED,
                    p.status == PlanItem.Status.IN_PROGRESS,
                )
            }
            else -> emptyList()
        }
    }

    if (loading && goal == null && steps.isEmpty() && recentMessages.isEmpty()) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .padding(32.dp),
            contentAlignment = Alignment.Center,
        ) {
            CircularProgressIndicator(strokeWidth = 2.dp, modifier = Modifier.size(22.dp), color = colors.ink3)
        }
        return
    }

    if (goal == null && steps.isEmpty() && recentMessages.isEmpty()) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .padding(32.dp),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                text = KettuStrings.t("No recent conversation messages yet"),
                style = KettuType.facts,
                color = colors.ink3,
            )
        }
        return
    }

    val recentMessageKeys = remember(recentMessages) {
        LazyListKeyUtils.uniqueScopedKeys("msg", recentMessages) { it.id }
    }

    LazyColumn(
        modifier = Modifier.fillMaxWidth(),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (goal != null) {
            item(key = "goal") {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(
                        text = KettuStrings.t("Current goal"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                        color = colors.ink3,
                    )
                    Text(
                        text = goal,
                        style = KettuType.body,
                        color = colors.ink,
                    )
                }
            }
        }
        if (steps.isNotEmpty()) {
            item(key = "steps") {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(
                        text = KettuStrings.t("Steps"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                        color = colors.ink3,
                    )
                    steps.forEach { (label, done, active) ->
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(14.dp)
                                    .clip(CircleShape)
                                    .background(
                                        when {
                                            done -> colors.successTint
                                            active -> colors.attTint
                                            else -> colors.subtle
                                        },
                                    )
                                    .border(
                                        0.5.dp,
                                        when {
                                            done -> colors.success
                                            active -> colors.attDot
                                            else -> colors.line
                                        },
                                        CircleShape,
                                    ),
                                contentAlignment = Alignment.Center,
                            ) {
                                if (done) {
                                    KettuIconView(icon = KettuIcon.Check, size = 9.dp, tint = colors.success)
                                }
                            }
                            Text(
                                text = label,
                                style = KettuType.facts,
                                color = if (done) colors.ink3 else colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                }
            }
        }
        itemsIndexed(recentMessages, key = { idx, _ -> recentMessageKeys[idx] }) { _, msg ->
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(10.dp))
                    .background(if (msg.isUser) colors.subtle else colors.card)
                    .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                    .padding(10.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = if (msg.isUser) KettuStrings.t("You") else KettuStrings.t("Agent"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                        color = colors.ink2,
                    )
                    msg.atMs?.let { ts ->
                        Text(
                            text = formatShortAgo(ts.toDouble()),
                            style = KettuType.tag.tabular,
                            color = colors.ink3,
                        )
                    }
                }
                Text(
                    text = msg.text,
                    style = KettuType.body.copy(fontSize = 13.sp),
                    color = colors.ink,
                    maxLines = 8,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}
