package cn.sparkon.tutti.ui.projects

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.LazyListKeyUtils
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.sheetProtectedBody
import cn.sparkon.tutti.ui.home.formatRelativeClock
import sh.kettu.kit.client.importSession
import sh.kettu.kit.client.importableSessions
import sh.kettu.kit.model.AgentStatus
import sh.kettu.kit.model.ImportableSession
import sh.kettu.kit.model.Project
import sh.kettu.kit.model.menuAgents

private data class ImportAgentListState(
    val sessions: List<ImportableSession> = emptyList(),
    val nextCursor: String? = null,
    val loading: Boolean = true,
    val error: String? = null,
)

/**
 * Sheet discovering and importing external agent sessions (e.g., started in a terminal) for
 * [project] on [host], matching iOS `ImportSessionsSheet.swift`.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ImportSessionsSheet(
    host: HostModel,
    project: Project,
    onDismiss: () -> Unit,
    onImported: (Int) -> Unit = {},
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val hostState by host.state.collectAsState()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)

    val agents = remember(hostState.agents) {
        hostState.agents.menuAgents().filter { it.capabilities?.listSessions == true }
    }
    val lists = remember { mutableStateMapOf<String, ImportAgentListState>() }
    var chosenAgentId by remember { mutableStateOf<String?>(null) }
    var selectedKeys by remember { mutableStateOf<Set<String>>(emptySet()) }
    var running by remember { mutableStateOf(false) }
    var failedByKey by remember { mutableStateOf<Map<String, String>>(emptyMap()) }

    fun itemKey(agentId: String, acpSessionId: String): String = "$agentId\n$acpSessionId"

    LaunchedEffect(agents.map { it.id }, project.path) {
        agents.forEach { a ->
            if (!lists.containsKey(a.id)) lists[a.id] = ImportAgentListState(loading = true)
        }
        coroutineScope {
            agents.map { agent ->
                async {
                    runCatching { host.client.importableSessions(agent.id, project.path) }
                        .onSuccess { page ->
                            lists[agent.id] = ImportAgentListState(
                                sessions = LazyListKeyUtils.deduplicateImportableSessions(page.sessions),
                                nextCursor = page.nextCursor,
                                loading = false,
                                error = null,
                            )
                        }
                        .onFailure { err ->
                            lists[agent.id] = ImportAgentListState(
                                loading = false,
                                error = err.message ?: KettuStrings.t("Could not read sessions"),
                            )
                        }
                }
            }.forEach { it.await() }
        }
    }

    val shownAgentId = chosenAgentId?.takeIf { id -> agents.any { it.id == id } }
        ?: agents.firstOrNull { lists[it.id]?.sessions?.isNotEmpty() == true }?.id
        ?: agents.firstOrNull()?.id
    val shownAgent: AgentStatus? = shownAgentId?.let { id -> agents.firstOrNull { it.id == id } }
    val shownList = shownAgentId?.let { lists[it] }

    val selectableInShown = remember(shownAgentId, shownList?.sessions) {
        if (shownAgentId == null) emptyList()
        else shownList?.sessions.orEmpty()
            .filter { !it.imported }
            .map { itemKey(shownAgentId, it.acpSessionId) }
    }

    val allSelectedItems = remember(agents, lists.toMap(), selectedKeys) {
        agents.flatMap { agent ->
            lists[agent.id]?.sessions.orEmpty()
                .filter { !it.imported && itemKey(agent.id, it.acpSessionId) in selectedKeys }
                .map { agent.id to it }
        }
    }

    ModalBottomSheet(
        onDismissRequest = { if (!running) onDismiss() },
        sheetState = sheetState,
        containerColor = colors.app,
        dragHandle = null,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(max = 620.dp)
                .navigationBarsPadding(),
        ) {
            // Header
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 14.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                val closeLabel = KettuStrings.t("Close")
                Box(
                    modifier = Modifier
                        .size(34.dp)
                        .semantics {
                            contentDescription = closeLabel
                            role = Role.Button
                        }
                        .clip(CircleShape)
                        .background(colors.subtle)
                        .clickable(enabled = !running, onClickLabel = closeLabel, role = Role.Button, onClick = onDismiss),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.Close, size = 15.dp, tint = colors.ink2)
                }
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = KettuStrings.t("Import sessions"),
                        style = KettuType.navTitle.copy(fontSize = 17.sp),
                        color = colors.ink,
                    )
                    Text(
                        text = project.name,
                        style = KettuType.facts,
                        color = colors.ink3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            HorizontalDivider(thickness = 0.5.dp, color = colors.line)

            LazyColumn(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth()
                    .sheetProtectedBody(),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                item(key = "intro") {
                    Text(
                        text = KettuStrings.t("Sessions your agents already have for this folder, such as ones started in a terminal."),
                        style = KettuType.facts,
                        color = colors.ink3,
                        modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 12.dp),
                    )
                }

                if (agents.isEmpty()) {
                    item(key = "no_agents") {
                        Text(
                            text = KettuStrings.t("No agent here can list its sessions."),
                            style = KettuType.facts,
                            color = colors.ink3,
                            modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp),
                        )
                    }
                } else {
                    item(key = "agent_grid") {
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp, vertical = 4.dp),
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            agents.chunked(3).forEach { rowAgents ->
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    rowAgents.forEach { agent ->
                                        val isSelected = agent.id == shownAgentId
                                        val st = lists[agent.id]
                                        val openSessions = st?.sessions.orEmpty().filter { !it.imported }
                                        val pickedCount = openSessions.count {
                                            itemKey(agent.id, it.acpSessionId) in selectedKeys
                                        }
                                        val statusLabel = when {
                                            st == null || (st.loading && st.sessions.isEmpty()) -> KettuStrings.t("Reading…")
                                            openSessions.isEmpty() -> KettuStrings.t("None (value)")
                                            pickedCount > 0 -> KettuStrings.tf("%d / %d selected", pickedCount, openSessions.size)
                                            else -> KettuStrings.tf("%d to import", openSessions.size)
                                        }
                                        val shape = RoundedCornerShape(14.dp)
                                        Surface(
                                            modifier = Modifier
                                                .weight(1f)
                                                .clip(shape)
                                                .clickable { chosenAgentId = agent.id },
                                            shape = shape,
                                            color = colors.card,
                                            border = BorderStroke(
                                                width = if (isSelected) 1.5.dp else 0.5.dp,
                                                color = if (isSelected) colors.control else colors.line,
                                            ),
                                        ) {
                                            Column(
                                                modifier = Modifier.padding(horizontal = 9.dp, vertical = 9.dp),
                                                verticalArrangement = Arrangement.spacedBy(3.dp),
                                            ) {
                                                Row(
                                                    verticalAlignment = Alignment.CenterVertically,
                                                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                                                ) {
                                                    AgentMark(agentId = agent.id, size = 15.dp)
                                                    Text(
                                                        text = agent.name,
                                                        style = KettuType.buttonSmall,
                                                        color = colors.ink,
                                                        maxLines = 1,
                                                        overflow = TextOverflow.Ellipsis,
                                                    )
                                                }
                                                Text(
                                                    text = statusLabel,
                                                    style = KettuType.tag,
                                                    color = if (isSelected) colors.primaryInk else colors.ink3,
                                                    maxLines = 1,
                                                    overflow = TextOverflow.Ellipsis,
                                                )
                                            }
                                        }
                                    }
                                    repeat(3 - rowAgents.size) {
                                        Spacer(modifier = Modifier.weight(1f))
                                    }
                                }
                            }
                        }
                    }
                }

                if (shownAgent != null) {
                    item(key = "section_header") {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp, vertical = 6.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(
                                text = shownAgent.name,
                                style = KettuType.section,
                                color = colors.ink2,
                            )
                            Spacer(modifier = Modifier.weight(1f))
                            if (selectableInShown.isNotEmpty()) {
                                val allSelected = selectableInShown.all { it in selectedKeys }
                                Text(
                                    text = if (allSelected) {
                                        KettuStrings.t("Select none")
                                    } else {
                                        KettuStrings.tf("Select all %d", selectableInShown.size)
                                    },
                                    style = KettuType.buttonSmall,
                                    color = colors.primaryInk,
                                    modifier = Modifier
                                        .clip(RoundedCornerShape(8.dp))
                                        .clickable(enabled = !running) {
                                            selectedKeys = if (allSelected) {
                                                selectedKeys - selectableInShown.toSet()
                                            } else {
                                                selectedKeys + selectableInShown
                                            }
                                        }
                                        .padding(horizontal = 8.dp, vertical = 4.dp),
                                )
                            }
                        }
                    }

                    val st = shownList
                    when {
                        st == null || (st.loading && st.sessions.isEmpty()) -> {
                            item(key = "loading") {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(24.dp),
                                    horizontalArrangement = Arrangement.Center,
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    DotMatrix(size = 16.dp, color = colors.fox)
                                }
                            }
                        }
                        st.error != null -> {
                            item(key = "err") {
                                Text(
                                    text = st.error,
                                    style = KettuType.facts,
                                    color = colors.danger,
                                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                                )
                            }
                        }
                        st.sessions.isEmpty() -> {
                            item(key = "empty_agent") {
                                Text(
                                    text = KettuStrings.t("No importable sessions found for this folder."),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp),
                                )
                            }
                        }
                        else -> {
                            val uniqueSessions = LazyListKeyUtils.deduplicateImportableSessions(st.sessions)
                            items(
                                items = uniqueSessions,
                                key = { LazyListKeyUtils.scopedKey("import_$shownAgentId", it.acpSessionId) },
                            ) { session ->
                                val key = itemKey(shownAgentId, session.acpSessionId)
                                val checked = key in selectedKeys
                                val errText = failedByKey[key]
                                Surface(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 16.dp)
                                        .clip(RoundedCornerShape(14.dp))
                                        .clickable(enabled = !session.imported && !running) {
                                            selectedKeys = if (checked) selectedKeys - key else selectedKeys + key
                                        },
                                    shape = RoundedCornerShape(14.dp),
                                    color = colors.card,
                                    border = BorderStroke(0.5.dp, colors.line),
                                ) {
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .alpha(if (session.imported) 0.55f else 1f)
                                            .padding(horizontal = 12.dp, vertical = 11.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                                    ) {
                                        Box(
                                            modifier = Modifier
                                                .size(22.dp)
                                                .clip(CircleShape)
                                                .background(if (checked || session.imported) colors.control else colors.subtle)
                                                .border(
                                                    width = 1.dp,
                                                    color = if (checked || session.imported) colors.control else colors.line,
                                                    shape = CircleShape,
                                                ),
                                            contentAlignment = Alignment.Center,
                                        ) {
                                            if (checked || session.imported) {
                                                KettuIconView(icon = KettuIcon.Check, size = 12.dp, tint = Color.White)
                                            }
                                        }
                                        Column(
                                            modifier = Modifier.weight(1f),
                                            verticalArrangement = Arrangement.spacedBy(3.dp),
                                        ) {
                                            Text(
                                                text = session.title?.takeIf { it.isNotBlank() }
                                                    ?: session.acpSessionId,
                                                style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                                color = colors.ink,
                                                maxLines = 2,
                                                overflow = TextOverflow.Ellipsis,
                                            )
                                            Row(
                                                verticalAlignment = Alignment.CenterVertically,
                                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                                            ) {
                                                session.updatedTime?.let { ts ->
                                                    Text(
                                                        text = formatRelativeClock(ts),
                                                        style = KettuType.tag,
                                                        color = colors.ink3,
                                                    )
                                                }
                                                if (session.imported) {
                                                    KettuTag(text = KettuStrings.t("Imported"))
                                                } else if (session.held == true) {
                                                    KettuTag(text = KettuStrings.t("Copy"))
                                                }
                                            }
                                            if (errText != null) {
                                                Text(
                                                    text = errText,
                                                    style = KettuType.tag,
                                                    color = colors.danger,
                                                )
                                            }
                                        }
                                    }
                                }
                            }

                            if (st.nextCursor != null) {
                                item(key = "load_more") {
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .padding(vertical = 8.dp),
                                        horizontalArrangement = Arrangement.Center,
                                    ) {
                                        if (st.loading) {
                                            DotMatrix(size = 14.dp, color = colors.fox)
                                        } else {
                                            KettuButton(
                                                text = KettuStrings.t("Show older sessions"),
                                                style = KettuButtonStyle.Ghost,
                                                compact = true,
                                                enabled = !running,
                                                onClick = {
                                                    val cursor = st.nextCursor
                                                    lists[shownAgentId] = st.copy(loading = true)
                                                    scope.launch {
                                                        runCatching {
                                                            host.client.importableSessions(
                                                                agentId = shownAgentId,
                                                                projectPath = project.path,
                                                                cursor = cursor,
                                                            )
                                                        }.onSuccess { more ->
                                                            lists[shownAgentId] = st.copy(
                                                                sessions = LazyListKeyUtils.deduplicateImportableSessions(
                                                                    existing = st.sessions,
                                                                    incoming = more.sessions,
                                                                ),
                                                                nextCursor = more.nextCursor,
                                                                loading = false,
                                                            )
                                                        }.onFailure {
                                                            lists[shownAgentId] = st.copy(loading = false)
                                                        }
                                                    }
                                                },
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Bottom action footer
            HorizontalDivider(thickness = 0.5.dp, color = colors.line)
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 12.dp),
            ) {
                KettuButton(
                    text = if (running) {
                        KettuStrings.t("Importing…")
                    } else if (allSelectedItems.isEmpty()) {
                        KettuStrings.t("Import")
                    } else {
                        KettuStrings.tf("Import %d sessions", allSelectedItems.size)
                    },
                    style = KettuButtonStyle.Primary,
                    enabled = allSelectedItems.isNotEmpty() && !running,
                    onClick = {
                        running = true
                        failedByKey = emptyMap()
                        scope.launch {
                            var importedCount = 0
                            val errors = HashMap<String, String>()
                            for ((agentId, session) in allSelectedItems) {
                                val key = itemKey(agentId, session.acpSessionId)
                                runCatching {
                                    host.client.importSession(
                                        agentId = agentId,
                                        projectPath = project.path,
                                        acpSessionId = session.acpSessionId,
                                        fork = session.held == true,
                                    )
                                }.onSuccess {
                                    importedCount++
                                    selectedKeys = selectedKeys - key
                                }.onFailure { err ->
                                    errors[key] = err.message ?: KettuStrings.t("Import failed")
                                }
                            }
                            failedByKey = errors
                            running = false
                            if (importedCount > 0) {
                                host.scheduleRefresh()
                                onImported(importedCount)
                            }
                            if (errors.isEmpty() && importedCount > 0) {
                                onDismiss()
                            }
                        }
                    },
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }
}
