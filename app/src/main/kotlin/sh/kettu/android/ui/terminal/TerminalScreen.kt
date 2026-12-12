package cn.sparkon.tutti.ui.terminal

import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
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
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.fragment.app.FragmentActivity
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonObject
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuMonoFont
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.SiteIconBadge
import cn.sparkon.tutti.ui.main.SecondaryTopBar
import sh.kettu.kit.core.str
import sh.kettu.kit.model.SessionBrowserTab
import sh.kettu.kit.model.TerminalEvent
import sh.kettu.kit.model.TerminalInfo
import sh.kettu.kit.model.TerminalTabs
import sh.kettu.kit.terminal.TerminalEmulator
import sh.kettu.kit.terminal.TerminalStreamCoordinator

// ============================================================================
// 主机终端面板（1:1 复刻 iOS TerminalPage / TerminalScreen / KeyBar / TerminalLock）
// ============================================================================

private val TerminalBg = Color(0xFF0E1015)
private val TerminalSurface = Color(0xFF171A21)
private val TerminalLine = Color(0xFF282D38)
private val TerminalFg = Color(0xFFE6EAF0)
private val TerminalMuted = Color(0xFF8B94A6)

/**
 * 远程主机终端面板。
 *
 * 支持生物识别安全锁（离开超过 5 分钟自动加锁）、多标签终端管理与新建、ANSI SGR/光标控制序列完整彩色渲染、
 * Agent 占用时的 Take over / Hand back 接管控制、字号/清屏以及键盘上方专业终端快捷键条。
 */
@Composable
fun TerminalPanelScreen(
    app: AppModel,
    host: HostModel,
    sessionRef: SessionRef,
    onBack: () -> Unit,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    val haptic = LocalHapticFeedback.current
    val scope = rememberCoroutineScope()
    val hostUi by host.state.collectAsState()
    val browserTabs = hostUi.browserTabsBySession[sessionRef.sessionId].orEmpty()
    var showBrowserTabs by remember(sessionRef) { mutableStateOf(false) }
    LaunchedEffect(browserTabs.isEmpty()) {
        if (browserTabs.isEmpty()) showBrowserTabs = false
    }

    val sessionSummary = remember(hostUi.sessions, sessionRef.sessionId) {
        hostUi.sessions.firstOrNull { it.id == sessionRef.sessionId }
    }
    val projectPath = sessionSummary?.folder
        ?: hostUi.projects.firstOrNull()?.path
        ?: ""

    // 终端生物识别锁状态
    var locked by remember { mutableStateOf(app.lock.isTerminalLocked()) }

    val tabsState = remember(host.id, projectPath) { TerminalTabs() }
    var terminals by remember(host.id, projectPath) { mutableStateOf<List<TerminalInfo>>(emptyList()) }
    var staleIds by remember(host.id, projectPath) { mutableStateOf<Set<String>>(emptySet()) }
    var selectedId by remember(host.id, projectPath) { mutableStateOf<String?>(null) }

    // 每个终端独立的 VT100 仿真流协调器、合批刷帧任务、滚动偏移与重绘版本号
    val coordinators = remember(host.id) { HashMap<String, TerminalStreamCoordinator>() }
    val flushJobs = remember(host.id) { HashMap<String, Job>() }
    val flushDueAtMs = remember(host.id) { HashMap<String, Long>() }
    val screenRevisions = remember(host.id) { mutableStateMapOf<String, Int>() }
    val scrollOffsets = remember(host.id) { mutableStateMapOf<String, Int>() }
    var viewportGridSize by remember(host.id) { mutableStateOf<TerminalGridSize?>(null) }
    var resizeJob by remember(host.id) { mutableStateOf<Job?>(null) }

    var loading by remember(host.id, projectPath) { mutableStateOf(true) }
    var errorText by remember(host.id, projectPath) { mutableStateOf<String?>(null) }
    var switchingControl by remember { mutableStateOf(false) }

    var fontSizeSp by remember { mutableIntStateOf(13) }
    var ctrlSticky by remember { mutableStateOf(false) }
    var altSticky by remember { mutableStateOf(false) }
    var commandInput by remember { mutableStateOf("") }

    var renamingTarget by remember { mutableStateOf<TerminalInfo?>(null) }
    var renameDraft by remember { mutableStateOf("") }

    fun publishTabs() {
        terminals = tabsState.terminals
        staleIds = tabsState.stale
        if (selectedId == null || terminals.none { it.id == selectedId }) {
            selectedId = terminals.firstOrNull { it.sessionId == sessionRef.sessionId }?.id
                ?: terminals.firstOrNull()?.id
        }
    }

    fun isTerminalStale(id: String): Boolean {
        val info = terminals.firstOrNull { it.id == id }
        return info == null || info.exitCode != null || id in staleIds
    }

    fun coordinatorOf(id: String): TerminalStreamCoordinator =
        coordinators.getOrPut(id) {
            val size = viewportGridSize
            TerminalStreamCoordinator(
                initialCols = size?.cols ?: TerminalEmulator.DEFAULT_COLS,
                initialRows = size?.rows ?: TerminalEmulator.DEFAULT_ROWS,
            )
        }

    fun bumpRevision(id: String) {
        screenRevisions[id] = (screenRevisions[id] ?: 0) + 1
    }

    fun cancelFlush(id: String) {
        flushJobs.remove(id)?.cancel()
        flushDueAtMs.remove(id)
    }

    fun scheduleFlush(id: String, delayMs: Long = TerminalStreamCoordinator.OUTPUT_BATCH_MS) {
        val now = System.currentTimeMillis()
        val targetDue = now + delayMs
        val existingJob = flushJobs[id]
        val existingDue = flushDueAtMs[id]
        if (existingJob?.isActive == true && existingDue != null && existingDue <= targetDue) {
            return
        }
        existingJob?.cancel()
        flushDueAtMs[id] = targetDue
        flushJobs[id] = scope.launch {
            delay(delayMs)
            flushJobs.remove(id)
            flushDueAtMs.remove(id)
            val coord = coordinators[id] ?: return@launch
            val result = coord.flushPending(System.currentTimeMillis())
            if (result.ackChars > 0) {
                scope.launch { runCatching { host.terminals.ack(id, result.ackChars) } }
            }
            if (result.publishFrame) {
                if (coord.emulator.usingAltScreen && (scrollOffsets[id] ?: 0) != 0) {
                    scrollOffsets[id] = 0
                }
                bumpRevision(id)
            } else if (result.syncFallbackDelayMs > 0L) {
                scheduleFlush(id, result.syncFallbackDelayMs)
            }
        }
    }

    fun syncTerminalSize(id: String, cols: Int, rows: Int, immediate: Boolean) {
        val coord = coordinatorOf(id)
        if (coord.resizeLocal(cols, rows)) {
            bumpRevision(id)
        }
        if (isTerminalStale(id) || !coord.needsRemoteResize(cols, rows)) return
        resizeJob?.cancel()
        if (immediate) {
            coord.markRemoteResizeSent(cols, rows)
            scope.launch {
                runCatching { host.terminals.resize(id, cols, rows) }
                    .onFailure { coord.invalidateRemoteResize(cols, rows) }
            }
        } else {
            resizeJob = scope.launch {
                delay(TerminalStreamCoordinator.RESIZE_DEBOUNCE_MS)
                if (selectedId != id || isTerminalStale(id)) return@launch
                if (!coord.needsRemoteResize(cols, rows)) return@launch
                coord.markRemoteResizeSent(cols, rows)
                runCatching { host.terminals.resize(id, cols, rows) }
                    .onFailure { coord.invalidateRemoteResize(cols, rows) }
            }
        }
    }

    suspend fun attachTerminal(id: String, forceReattach: Boolean = false) {
        val coord = coordinatorOf(id)
        val generation = if (forceReattach) {
            cancelFlush(id)
            coord.beginReattach()
        } else {
            coord.tryBeginAttach() ?: return
        }
        viewportGridSize?.let { size ->
            coord.resizeLocal(size.cols, size.rows)
        }
        runCatching {
            val replay = host.terminals.attach(id)
            val result = coord.completeAttach(generation, replay, System.currentTimeMillis())
            if (result.applied) {
                if (result.ackChars > 0) {
                    scope.launch { runCatching { host.terminals.ack(id, result.ackChars) } }
                }
                scrollOffsets[id] = 0
                if (result.publishFrame) {
                    bumpRevision(id)
                }
                viewportGridSize?.let { size ->
                    if (selectedId == id) {
                        syncTerminalSize(id, size.cols, size.rows, immediate = true)
                    }
                }
            }
        }.onFailure { err ->
            val result = coord.failAttach(generation)
            if (result.applied && result.publishFrame) {
                bumpRevision(id)
            }
            errorText = err.message
        }
    }

    suspend fun createNewTerminal() {
        runCatching {
            val size = viewportGridSize
            val cols = size?.cols ?: TerminalEmulator.DEFAULT_COLS
            val rows = size?.rows ?: TerminalEmulator.DEFAULT_ROWS
            val created = host.terminals.create(
                projectPath = projectPath,
                cols = cols,
                rows = rows,
                sessionId = sessionRef.sessionId,
            )
            val coord = coordinatorOf(created.id)
            coord.resizeLocal(cols, rows)
            coord.markRemoteResizeSent(cols, rows)
            tabsState.upsert(created)
            publishTabs()
            selectedId = created.id
            attachTerminal(created.id)
        }.onFailure { err ->
            errorText = err.message ?: KettuStrings.t("Could not create terminal")
        }
    }

    suspend fun loadTerminals() {
        loading = terminals.isEmpty()
        errorText = null
        runCatching {
            val list = host.terminals.list(projectPath.takeIf { it.isNotBlank() })
            tabsState.listed(list)
            publishTabs()
            if (tabsState.terminals.isEmpty() && projectPath.isNotBlank()) {
                createNewTerminal()
            } else {
                selectedId?.let { attachTerminal(it) }
            }
        }.onFailure { err ->
            errorText = err.message ?: KettuStrings.t("Terminals are unavailable")
        }
        loading = false
    }

    // 离开终端页面时记录时间戳，并取消所有待执行的帧刷入与防抖 resize 协程
    DisposableEffect(host.id) {
        onDispose {
            app.lock.onLeaveTerminal()
            resizeJob?.cancel()
            resizeJob = null
            flushJobs.values.forEach { it.cancel() }
            flushJobs.clear()
            flushDueAtMs.clear()
        }
    }

    // Load terminals and open browser tabs attached to this session on entry.
    LaunchedEffect(host.id, projectPath, sessionRef.sessionId) {
        host.refreshBrowserTabs(sessionRef.sessionId)
        loadTerminals()
    }

    // 切换当前标签时自动附着流并同步当前视口尺寸给远端 PTY
    LaunchedEffect(selectedId) {
        val id = selectedId ?: return@LaunchedEffect
        attachTerminal(id)
        viewportGridSize?.let { size ->
            syncTerminalSize(id, size.cols, size.rows, immediate = true)
        }
    }

    // 订阅主机终端事件流（terminal.data / terminal.replay / terminal.info / terminal.removed）
    LaunchedEffect(host.id) {
        host.channel.events.collect { raw ->
            val obj = raw.payload as? JsonObject ?: return@collect
            val type = obj.str("type") ?: raw.name
            if (!type.startsWith("terminal.")) return@collect
            val event = runCatching { TerminalEvent.fromJson(obj) }.getOrNull() ?: return@collect
            when (event) {
                is TerminalEvent.Data -> {
                    val coord = coordinatorOf(event.id)
                    if (coord.enqueueData(event.data)) {
                        scheduleFlush(event.id)
                    }
                }
                is TerminalEvent.Replay -> {
                    cancelFlush(event.id)
                    val coord = coordinatorOf(event.id)
                    if (coord.applyReplay(event.replay)) {
                        scrollOffsets[event.id] = 0
                        bumpRevision(event.id)
                    }
                }
                is TerminalEvent.Info -> {
                    if (projectPath.isBlank() || event.info.projectPath == projectPath) {
                        tabsState.upsert(event.info)
                        publishTabs()
                    }
                }
                is TerminalEvent.Removed -> {
                    cancelFlush(event.id)
                    tabsState.remove(event.id)
                    coordinators.remove(event.id)
                    scrollOffsets.remove(event.id)
                    screenRevisions.remove(event.id)
                    publishTabs()
                }
                is TerminalEvent.Other -> Unit
            }
        }
    }

    val activeTerminal = remember(terminals, selectedId) {
        terminals.firstOrNull { it.id == selectedId }
    }
    val activeHeldByAgent = activeTerminal?.control?.heldByAgent == true
    val activeHeldByYou = activeTerminal?.control?.heldByYou == true
    val activeIsStale = activeTerminal != null && (activeTerminal.exitCode != null || activeTerminal.id in staleIds)

    fun sendBytes(raw: String) {
        val term = activeTerminal ?: return
        if (locked || activeHeldByAgent || activeIsStale) return
        val transformed = applyStickyModifiers(raw, ctrlSticky, altSticky)
        if (ctrlSticky || altSticky) {
            ctrlSticky = false
            altSticky = false
        }
        scope.launch {
            runCatching { host.terminals.input(term.id, transformed) }
                .onFailure { err -> app.showToast(err.message ?: KettuStrings.t("Failed to send input")) }
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app)
            .navigationBarsPadding()
            .imePadding(),
    ) {
        SecondaryTopBar(
            title = if (showBrowserTabs) KettuStrings.t("Browser tabs") else KettuStrings.t("Terminal"),
            subtitle = projectPath.substringAfterLast('/').ifBlank { hostUi.name },
            onBack = onBack,
            trailing = {
                if (!showBrowserTabs) {
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                        // Decrease / increase terminal font size
                        Box(
                            modifier = Modifier
                                .size(34.dp)
                                .clip(CircleShape)
                                .background(colors.card)
                                .border(0.5.dp, colors.line, CircleShape)
                                .clickable { fontSizeSp = (fontSizeSp - 1).coerceAtLeast(10) },
                            contentAlignment = Alignment.Center,
                        ) {
                            Text("A-", style = KettuType.tag, color = colors.ink)
                        }
                        Box(
                            modifier = Modifier
                                .size(34.dp)
                                .clip(CircleShape)
                                .background(colors.card)
                                .border(0.5.dp, colors.line, CircleShape)
                                .clickable { fontSizeSp = (fontSizeSp + 1).coerceAtMost(18) },
                            contentAlignment = Alignment.Center,
                        ) {
                            Text("A+", style = KettuType.tag, color = colors.ink)
                        }
                        // Clear active terminal buffer
                        Box(
                            modifier = Modifier
                                .size(34.dp)
                                .clip(CircleShape)
                                .background(colors.card)
                                .border(0.5.dp, colors.line, CircleShape)
                                .clickable {
                                    activeTerminal?.let { t ->
                                        coordinatorOf(t.id).clearDisplay()
                                        scrollOffsets[t.id] = 0
                                        bumpRevision(t.id)
                                    }
                                },
                            contentAlignment = Alignment.Center,
                        ) {
                            KettuIconView(icon = KettuIcon.Trash, size = 15.dp, tint = colors.ink)
                        }
                    }
                } else {
                    Box(
                        modifier = Modifier
                            .size(34.dp)
                            .clip(CircleShape)
                            .background(colors.card)
                            .border(0.5.dp, colors.line, CircleShape)
                            .clickable { host.refreshBrowserTabs(sessionRef.sessionId) },
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(icon = KettuIcon.Refresh, size = 15.dp, tint = colors.ink)
                    }
                }
            },
        )

        // Terminal and session browser tab strip
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(colors.app)
                .horizontalScroll(rememberScrollState())
                .padding(horizontal = 12.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            terminals.forEach { term ->
                val isSelected = !showBrowserTabs && term.id == selectedId
                val isEnded = term.exitCode != null || term.id in staleIds
                Row(
                    modifier = Modifier
                        .clip(RoundedCornerShape(10.dp))
                        .background(if (isSelected) TerminalSurface else colors.subtle)
                        .border(
                            0.5.dp,
                            if (isSelected) colors.control.copy(alpha = 0.65f) else colors.line,
                            RoundedCornerShape(10.dp),
                        )
                        .clickable {
                            if (isSelected) {
                                renamingTarget = term
                                renameDraft = term.name
                            } else {
                                showBrowserTabs = false
                                selectedId = term.id
                            }
                        }
                        .padding(horizontal = 10.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    if (term.owner != null) {
                        AgentMark(agentId = term.owner!!.agentId, size = 13.dp)
                    } else {
                        Box(
                            modifier = Modifier
                                .size(7.dp)
                                .clip(CircleShape)
                                .background(
                                    when {
                                        isEnded -> colors.faint
                                        term.busy -> colors.fox
                                        else -> colors.online
                                    },
                                ),
                        )
                    }
                    Text(
                        text = term.name,
                        style = KettuType.tag.copy(fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Medium),
                        color = if (isSelected) Color.White else colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (isSelected) {
                        KettuIconView(
                            icon = KettuIcon.Close,
                            size = 12.dp,
                            tint = TerminalMuted,
                            modifier = Modifier.clickable {
                                scope.launch {
                                    runCatching { host.terminals.kill(term.id) }
                                    cancelFlush(term.id)
                                    tabsState.remove(term.id)
                                    coordinators.remove(term.id)
                                    scrollOffsets.remove(term.id)
                                    screenRevisions.remove(term.id)
                                    publishTabs()
                                }
                            },
                        )
                    }
                }
            }

            // 新建终端按钮
            Box(
                modifier = Modifier
                    .size(30.dp)
                    .clip(RoundedCornerShape(9.dp))
                    .background(colors.primaryBg)
                    .clickable(enabled = !locked) {
                        showBrowserTabs = false
                        scope.launch { createNewTerminal() }
                    },
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(icon = KettuIcon.Plus, size = 15.dp, tint = colors.primaryInk)
            }

            // Open desktop browser tabs surface switcher (shown whenever the session has open browser tabs)
            if (browserTabs.isNotEmpty()) {
                Row(
                    modifier = Modifier
                        .clip(RoundedCornerShape(10.dp))
                        .background(if (showBrowserTabs) colors.controlTint else colors.subtle)
                        .border(
                            0.5.dp,
                            if (showBrowserTabs) colors.control.copy(alpha = 0.65f) else colors.line,
                            RoundedCornerShape(10.dp),
                        )
                        .clickable { showBrowserTabs = true }
                        .padding(horizontal = 10.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    KettuIconView(
                        icon = KettuIcon.Browser,
                        size = 13.dp,
                        tint = if (showBrowserTabs) colors.control else colors.ink2,
                    )
                    Text(
                        text = KettuStrings.tf("Browser (%lld)", browserTabs.size),
                        style = KettuType.tag.copy(
                            fontWeight = if (showBrowserTabs) FontWeight.SemiBold else FontWeight.Medium,
                        ),
                        color = if (showBrowserTabs) colors.control else colors.ink,
                        maxLines = 1,
                    )
                }
            }
        }

        if (showBrowserTabs) {
            BrowserTabsSurface(
                tabs = browserTabs,
                onMention = { tab ->
                    host.sessionModel(sessionRef.sessionId).referenceBrowserTab(tab)
                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                    app.showToast(KettuStrings.tf("Referenced %@", tab.mentionToken))
                    onBack()
                },
                onOpenUrl = { url ->
                    runCatching {
                        context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
                    }.onFailure {
                        app.showToast(KettuStrings.t("Cannot open link"))
                    }
                },
                onCopyUrl = { url ->
                    clipboard.setText(AnnotatedString(url))
                    app.showToast(KettuStrings.t("Copied"))
                },
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth(),
            )
        } else {
        // Agent 占用 / 用户接管 控制状态条
        if (activeTerminal != null && !locked && (activeTerminal.owner != null || activeHeldByAgent || activeHeldByYou)) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(if (activeHeldByAgent) colors.attTint else colors.controlTint)
                    .padding(horizontal = 14.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                activeTerminal.owner?.let { owner ->
                    AgentMark(agentId = owner.agentId, size = 16.dp)
                }
                Text(
                    text = when {
                        activeHeldByAgent -> KettuStrings.t("Agent is using this terminal")
                        activeHeldByYou -> KettuStrings.t("You took over this terminal")
                        else -> KettuStrings.t("Opened by agent")
                    },
                    style = KettuType.facts,
                    color = if (activeHeldByAgent) colors.att else colors.primaryInk,
                    modifier = Modifier.weight(1f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (activeHeldByAgent) {
                    KettuButton(
                        text = KettuStrings.t("Take over"),
                        style = KettuButtonStyle.Primary,
                        compact = true,
                        enabled = !switchingControl,
                        onClick = {
                            switchingControl = true
                            scope.launch {
                                runCatching { host.terminals.takeOver(activeTerminal.id) }
                                    .onFailure { app.showToast(it.message ?: KettuStrings.t("Failed")) }
                                switchingControl = false
                            }
                        },
                    )
                } else if (activeHeldByYou) {
                    KettuButton(
                        text = KettuStrings.t("Hand back"),
                        style = KettuButtonStyle.Subtle,
                        compact = true,
                        enabled = !switchingControl,
                        onClick = {
                            switchingControl = true
                            scope.launch {
                                runCatching { host.terminals.handBack(activeTerminal.id) }
                                    .onFailure { app.showToast(it.message ?: KettuStrings.t("Failed")) }
                                switchingControl = false
                            }
                        },
                    )
                }
            }
        }

        // 终端主输出视口（叠加安全锁遮罩）
        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
                .background(TerminalBg),
        ) {
            when {
                loading && activeTerminal == null -> {
                    Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        DotMatrix(size = 18.dp, color = colors.fox, animated = true)
                    }
                }
                activeTerminal == null -> {
                    Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                        Column(
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.Terminal, size = 34.dp, tint = TerminalMuted)
                            SelectionContainer {
                                Text(
                                    text = errorText ?: KettuStrings.t("No terminals open"),
                                    style = KettuType.body,
                                    color = TerminalFg,
                                )
                            }
                            KettuButton(
                                text = KettuStrings.t("New terminal"),
                                icon = KettuIcon.Plus,
                                compact = true,
                                onClick = { scope.launch { createNewTerminal() } },
                            )
                        }
                    }
                }
                else -> {
                    val rev = screenRevisions[activeTerminal.id] ?: 0
                    val activeScrollOffset = scrollOffsets[activeTerminal.id] ?: 0
                    val snapshot = remember(activeTerminal.id, rev, activeScrollOffset) {
                        coordinatorOf(activeTerminal.id).emulator.snapshot(activeScrollOffset)
                    }

                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .then(if (locked) Modifier.blur(12.dp) else Modifier),
                    ) {
                        TerminalCanvasView(
                            snapshot = snapshot,
                            fontSizeSp = fontSizeSp,
                            defaultBg = TerminalBg,
                            defaultFg = TerminalFg,
                            scrollOffset = snapshot.scrollOffset,
                            onScrollOffsetChange = { nextOffset ->
                                scrollOffsets[activeTerminal.id] = nextOffset
                            },
                            onGridSizeChanged = { cols, rows ->
                                val isFirstMeasure = viewportGridSize == null
                                viewportGridSize = TerminalGridSize(cols, rows)
                                syncTerminalSize(
                                    id = activeTerminal.id,
                                    cols = cols,
                                    rows = rows,
                                    immediate = isFirstMeasure,
                                )
                            },
                            onCopyVisibleText = { text ->
                                clipboard.setText(AnnotatedString(text))
                                haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                app.showToast(KettuStrings.t("Copied"))
                            },
                            modifier = Modifier.fillMaxSize(),
                        )

                        if (!snapshot.hasReceivedOutput) {
                            Text(
                                text = "${activeTerminal.shell} — ${KettuStrings.t("Ready")}",
                                fontFamily = KettuMonoFont,
                                fontSize = fontSizeSp.sp,
                                color = TerminalMuted,
                                modifier = Modifier.padding(horizontal = 10.dp, vertical = 8.dp),
                            )
                        }
                    }

                    // 终端已退出时提供重启横幅
                    if (activeIsStale && !locked) {
                        Row(
                            modifier = Modifier
                                .align(Alignment.BottomCenter)
                                .padding(12.dp)
                                .clip(RoundedCornerShape(12.dp))
                                .background(TerminalSurface)
                                .border(0.5.dp, TerminalLine, RoundedCornerShape(12.dp))
                                .padding(horizontal = 14.dp, vertical = 9.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Text(
                                text = activeTerminal.exitCode?.let { KettuStrings.tf("Process exited (%lld)", it) }
                                    ?: KettuStrings.t("Terminal disconnected"),
                                style = KettuType.facts,
                                color = TerminalMuted,
                                modifier = Modifier.weight(1f),
                            )
                            KettuButton(
                                text = KettuStrings.t("Restart"),
                                icon = KettuIcon.Refresh,
                                compact = true,
                                onClick = {
                                    scope.launch {
                                        runCatching {
                                            val restarted = host.terminals.restart(activeTerminal.id)
                                            tabsState.upsert(restarted)
                                            publishTabs()
                                            attachTerminal(restarted.id, forceReattach = true)
                                        }.onFailure { err ->
                                            app.showToast(err.message ?: KettuStrings.t("Restart failed"))
                                        }
                                    }
                                },
                            )
                        }
                    }
                }
            }

            // 生物识别安全锁卡片覆盖层
            if (locked) {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(Color.Black.copy(alpha = 0.62f))
                        .padding(24.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Column(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(48.dp)
                                    .clip(CircleShape)
                                    .background(colors.controlTint),
                                contentAlignment = Alignment.Center,
                            ) {
                                KettuIconView(icon = KettuIcon.Lock, size = 24.dp, tint = colors.control)
                            }
                            Text(
                                text = KettuStrings.t("Terminal is locked"),
                                style = KettuType.navTitle,
                                color = colors.ink,
                            )
                            Text(
                                text = KettuStrings.t("Verify your identity to view and type in your computer's terminal."),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                            KettuButton(
                                text = KettuStrings.t("Unlock terminal"),
                                icon = KettuIcon.Fingerprint,
                                onClick = {
                                    val act = context.findFragmentActivity()
                                    if (act != null) {
                                        app.lock.unlockTerminal(act, KettuStrings.t("Unlock terminal")) {
                                            locked = false
                                        }
                                    } else {
                                        locked = false
                                    }
                                },
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                    }
                }
            }
        }

        // 底部快捷键条与命令输入发送栏
        if (!locked) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(TerminalSurface)
                    .border(0.5.dp, TerminalLine),
            ) {
                // 可横滑终端快捷键条
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState())
                        .padding(horizontal = 8.dp, vertical = 6.dp),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    TerminalShortcutKey("Esc") {
                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        sendBytes("\u001B")
                    }
                    TerminalShortcutKey("Tab") {
                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        sendBytes("\t")
                    }
                    TerminalShortcutKey("Ctrl", active = ctrlSticky) {
                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        ctrlSticky = !ctrlSticky
                    }
                    TerminalShortcutKey("Alt", active = altSticky) {
                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        altSticky = !altSticky
                    }
                    val arrowKey: (Char) -> String = { dir ->
                        activeTerminal?.let { coordinatorOf(it.id).encodeArrowKey(dir) } ?: "\u001B[$dir"
                    }
                    TerminalShortcutKey("↑") { sendBytes(arrowKey('A')) }
                    TerminalShortcutKey("↓") { sendBytes(arrowKey('B')) }
                    TerminalShortcutKey("←") { sendBytes(arrowKey('D')) }
                    TerminalShortcutKey("→") { sendBytes(arrowKey('C')) }
                    TerminalShortcutKey("^C", danger = true) {
                        haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                        sendBytes("\u0003")
                    }
                    TerminalShortcutKey("^D") { sendBytes("\u0004") }
                    TerminalShortcutKey("|") { sendBytes("|") }
                    TerminalShortcutKey("/") { sendBytes("/") }
                    TerminalShortcutKey("-") { sendBytes("-") }
                    TerminalShortcutKey("~") { sendBytes("~") }
                }

                HorizontalDivider(thickness = 0.5.dp, color = TerminalLine)

                // 命令文本输入发送栏
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 10.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    val canType = activeTerminal != null && !activeHeldByAgent && !activeIsStale
                    Box(
                        modifier = Modifier
                            .weight(1f)
                            .clip(RoundedCornerShape(10.dp))
                            .background(TerminalBg)
                            .border(0.5.dp, TerminalLine, RoundedCornerShape(10.dp))
                            .padding(horizontal = 11.dp, vertical = 9.dp),
                    ) {
                        if (commandInput.isEmpty()) {
                            Text(
                                text = when {
                                    activeHeldByAgent -> KettuStrings.t("Tap Take over to type…")
                                    ctrlSticky -> KettuStrings.t("Ctrl+ active — type a key…")
                                    altSticky -> KettuStrings.t("Alt+ active — type a key…")
                                    else -> KettuStrings.t("Type a command…")
                                },
                                fontFamily = KettuMonoFont,
                                fontSize = 13.sp,
                                color = TerminalMuted,
                            )
                        }
                        BasicTextField(
                            value = commandInput,
                            onValueChange = { next ->
                                // Ctrl 或 Alt 粘滞键打开时，键入单字符立刻发送控制序列
                                if ((ctrlSticky || altSticky) && next.length == 1 && commandInput.isEmpty()) {
                                    sendBytes(next)
                                    commandInput = ""
                                } else {
                                    commandInput = next
                                }
                            },
                            enabled = canType,
                            singleLine = true,
                            textStyle = KettuType.code.copy(color = TerminalFg),
                            cursorBrush = SolidColor(colors.control),
                            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
                            keyboardActions = KeyboardActions(
                                onSend = {
                                    val payload = commandInput
                                    commandInput = ""
                                    sendBytes("$payload\r")
                                },
                            ),
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }

                    // 发送并回车按钮
                    Box(
                        modifier = Modifier
                            .size(38.dp)
                            .clip(RoundedCornerShape(10.dp))
                            .background(if (canType) colors.control else TerminalLine)
                            .clickable(enabled = canType) {
                                val payload = commandInput
                                commandInput = ""
                                sendBytes("$payload\r")
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(icon = KettuIcon.Send, size = 16.dp, tint = Color.White)
                    }
                }
            }
        }
        }
    }

    // 重命名终端标签弹窗
    if (renamingTarget != null) {
        val target = renamingTarget!!
        AlertDialog(
            onDismissRequest = { renamingTarget = null },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Rename terminal"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                OutlinedTextField(
                    value = renameDraft,
                    onValueChange = { renameDraft = it },
                    singleLine = true,
                    placeholder = { Text(target.shell) },
                    modifier = Modifier.fillMaxWidth(),
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val nextName = renameDraft.trim()
                        renamingTarget = null
                        scope.launch {
                            runCatching {
                                val updated = host.terminals.rename(target.id, nextName)
                                tabsState.upsert(updated)
                                publishTabs()
                            }
                        }
                    },
                ) {
                    Text(KettuStrings.t("Save"), color = colors.control)
                }
            },
            dismissButton = {
                TextButton(onClick = { renamingTarget = null }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun BrowserTabsSurface(
    tabs: List<SessionBrowserTab>,
    onMention: (SessionBrowserTab) -> Unit,
    onOpenUrl: (String) -> Unit,
    onCopyUrl: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val haptic = LocalHapticFeedback.current
    Column(
        modifier = modifier
            .background(colors.desk),
    ) {
        Text(
            text = KettuStrings.t("Tap a tab to reference it in your message."),
            style = KettuType.facts,
            color = colors.ink3,
            modifier = Modifier.padding(horizontal = 16.dp, vertical = 10.dp),
        )
        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(horizontal = 16.dp, vertical = 4.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            items(items = tabs, key = { it.id }) { tab ->
                var menuOpen by remember(tab.id) { mutableStateOf(false) }
                Box {
                    KettuCard(
                        modifier = Modifier
                            .fillMaxWidth()
                            .combinedClickable(
                                onClick = { onMention(tab) },
                                onLongClick = {
                                    haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                    menuOpen = true
                                },
                            ),
                        padding = PaddingValues(horizontal = 12.dp, vertical = 10.dp),
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            SiteIconBadge(
                                url = tab.webUrl,
                                size = 24.dp,
                                cornerRadius = 6.dp,
                                fallbackIcon = KettuIcon.Browser,
                                fallbackTint = colors.ink2,
                            )
                            Column(
                                modifier = Modifier.weight(1f),
                                verticalArrangement = Arrangement.spacedBy(2.dp),
                            ) {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    Text(
                                        text = tab.displayName,
                                        style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                        color = colors.ink,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        modifier = Modifier.weight(1f, fill = false),
                                    )
                                    if (tab.active) {
                                        Box(
                                            modifier = Modifier
                                                .size(7.dp)
                                                .clip(CircleShape)
                                                .background(colors.online),
                                        )
                                    }
                                    when (tab.opener) {
                                        SessionBrowserTab.Opener.USER -> KettuTag(
                                            text = KettuStrings.t("Opened by you"),
                                            color = colors.paneYouInk,
                                            background = colors.controlTint,
                                        )
                                        SessionBrowserTab.Opener.AGENT -> KettuTag(
                                            text = KettuStrings.t("Opened by agent"),
                                            color = colors.paneAgentInk,
                                            background = colors.attTint,
                                        )
                                        else -> Unit
                                    }
                                }
                                tab.subtitle?.let { sub ->
                                    Text(
                                        text = sub,
                                        style = KettuType.tag,
                                        color = colors.ink3,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                            Text(
                                text = tab.mentionToken,
                                style = KettuType.code.copy(fontSize = 11.sp),
                                color = colors.control,
                                maxLines = 1,
                            )
                            Box(
                                modifier = Modifier
                                    .size(28.dp)
                                    .clip(CircleShape)
                                    .clickable { menuOpen = true },
                                contentAlignment = Alignment.Center,
                            ) {
                                KettuIconView(icon = KettuIcon.More, size = 15.dp, tint = colors.ink3)
                            }
                        }
                    }

                    DropdownMenu(
                        expanded = menuOpen,
                        onDismissRequest = { menuOpen = false },
                        modifier = Modifier.background(colors.card),
                    ) {
                        DropdownMenuItem(
                            text = { Text(KettuStrings.t("Reference in message"), style = KettuType.body, color = colors.ink) },
                            leadingIcon = { KettuIconView(icon = KettuIcon.At, size = 16.dp, tint = colors.control) },
                            onClick = {
                                menuOpen = false
                                onMention(tab)
                            },
                        )
                        tab.webUrl?.let { webUrl ->
                            DropdownMenuItem(
                                text = { Text(KettuStrings.t("Open in browser"), style = KettuType.body, color = colors.ink) },
                                leadingIcon = { KettuIconView(icon = KettuIcon.External, size = 16.dp, tint = colors.iconInk) },
                                onClick = {
                                    menuOpen = false
                                    onOpenUrl(webUrl)
                                },
                            )
                            DropdownMenuItem(
                                text = { Text(KettuStrings.t("Copy link"), style = KettuType.body, color = colors.ink) },
                                leadingIcon = { KettuIconView(icon = KettuIcon.Copy, size = 16.dp, tint = colors.iconInk) },
                                onClick = {
                                    menuOpen = false
                                    onCopyUrl(webUrl)
                                },
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun TerminalShortcutKey(
    label: String,
    active: Boolean = false,
    danger: Boolean = false,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val bg = when {
        active -> colors.control
        danger -> colors.dangerStrong.copy(alpha = 0.22f)
        else -> Color(0xFF252A36)
    }
    val fg = when {
        active -> Color.White
        danger -> Color(0xFFFF8080)
        else -> TerminalFg
    }
    Box(
        modifier = Modifier
            .clip(RoundedCornerShape(7.dp))
            .background(bg)
            .border(0.5.dp, if (active) colors.control else TerminalLine, RoundedCornerShape(7.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 6.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = label,
            fontFamily = KettuMonoFont,
            fontSize = 12.sp,
            fontWeight = FontWeight.Medium,
            color = fg,
        )
    }
}

internal fun applyStickyModifiers(input: String, ctrl: Boolean, alt: Boolean): String {
    if (input.isEmpty() || (!ctrl && !alt)) return input
    val ch = input[0]
    val rest = input.substring(1)
    val base = if (ctrl) {
        val upper = ch.uppercaseChar()
        when {
            ch == ' ' -> "\u0000"
            upper in '@'..'_' || upper in 'A'..'Z' -> (upper.code and 0x1F).toChar().toString()
            ch == '?' -> "\u007F"
            else -> ch.toString()
        }
    } else {
        ch.toString()
    }
    return (if (alt) "\u001B$base" else base) + rest
}

private fun Context.findFragmentActivity(): FragmentActivity? {
    var cur: Context? = this
    while (cur is ContextWrapper) {
        if (cur is FragmentActivity) return cur
        cur = cur.baseContext
    }
    return cur as? FragmentActivity
}
