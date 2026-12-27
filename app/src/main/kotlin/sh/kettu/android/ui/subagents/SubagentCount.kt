package cn.sparkon.tutti.ui.subagents

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.sheetProtectedBody
import cn.sparkon.tutti.ui.swarm.SwarmUiCoordinator
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.SwarmSidebarMember
import sh.kettu.kit.model.deriveSwarmSidebarMembers
import sh.kettu.kit.model.subagentRunning

/** How many sub-agents of a session run now; a tap lists them. Nothing shows while none runs. */
@Composable
internal fun SubagentCountBadge(
    app: AppModel,
    host: HostModel,
    sessionId: String,
    onNavigate: (AppRoute) -> Unit,
) {
    val hostState by host.state.collectAsState()
    val count = remember(hostState.sessions, sessionId) { hostState.subagents.runningCount(sessionId) }
    var open by rememberSaveable(host.id, sessionId) { mutableStateOf(false) }
    if (count > 0) {
        val colors = Palette.colors
        val spoken = KettuStrings.tf("^[%lld sub-agent](inflect: true) running", count)
        Row(
            modifier = Modifier
                .heightIn(min = 18.dp)
                .clip(RoundedCornerShape(6.dp))
                .background(colors.subtle)
                .clickable(role = Role.Button) { open = true }
                .padding(horizontal = 5.dp)
                .clearAndSetSemantics { contentDescription = spoken },
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(2.5.dp),
        ) {
            KettuIconView(icon = KettuIcon.Cells, size = 11.dp, tint = colors.ink3)
            Text(
                text = count.toString(),
                style = KettuType.tag.copy(fontSize = 11.sp, fontWeight = FontWeight.Medium).tabular,
                color = colors.ink2,
                maxLines = 1,
                softWrap = false,
            )
        }
    }
    // Stays open when the last one ends while it is looked at.
    if (open) {
        SubagentsSheet(app = app, host = host, sessionId = sessionId, onNavigate = onNavigate, onDismiss = { open = false })
    }
}

/** The members of a Swarm among [subagents], by their session, for the marks they have there. */
@Composable
internal fun rememberSwarmMembers(
    host: HostModel,
    parent: SessionSummary?,
    subagents: List<SessionSummary>,
): Map<String, SwarmSidebarMember> {
    val snapshot = parent?.let { SwarmUiCoordinator.cachedSnapshot(host.id, it.id) }
    return remember(parent, snapshot, subagents) {
        deriveSwarmSidebarMembers(
            hasSwarm = parent?.swarm != null || snapshot != null,
            snapshot = snapshot,
            subagents = subagents,
        ).mapNotNull { member -> member.sessionId?.let { it to member } }.toMap()
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SubagentsSheet(
    app: AppModel,
    host: HostModel,
    sessionId: String,
    onNavigate: (AppRoute) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val hostState by host.state.collectAsState()
    val appState by app.state.collectAsState()
    val showFinished = appState.showFinishedSubAgents
    val all = remember(hostState.sessions, sessionId) { hostState.subagents.of(sessionId) }
    val count = remember(hostState.sessions, sessionId) { hostState.subagents.runningCount(sessionId) }
    val shown = remember(all, showFinished) {
        val (running, finished) = all.partition { it.subagentRunning }
        running.sortedByDescending { it.permissionCount > 0 } +
            if (showFinished) finished.sortedByDescending { it.updatedAt } else emptyList()
    }
    val swarmMembers = rememberSwarmMembers(host, hostState.session(sessionId), all)

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 20.dp, end = 20.dp, bottom = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(
                text = KettuStrings.t("Sub-agents of this session"),
                style = KettuType.rowTitle.copy(fontWeight = FontWeight.SemiBold),
                color = colors.ink,
                modifier = Modifier
                    .weight(1f)
                    .semantics { heading() },
            )
            if (count > 0) {
                Text(
                    text = KettuStrings.tf("%lld running", count),
                    style = KettuType.body.copy(fontSize = 15.sp).tabular,
                    color = colors.ink3,
                )
            }
        }
        LazyColumn(
            modifier = Modifier
                .weight(1f, fill = false)
                .sheetProtectedBody(),
        ) {
            if (shown.isEmpty()) {
                item(key = "none") {
                    Text(
                        text = KettuStrings.t("No running sub-agents"),
                        style = KettuType.facts,
                        color = colors.ink3,
                        modifier = Modifier.padding(horizontal = 20.dp, vertical = 14.dp),
                    )
                }
            }
            items(shown, key = { it.id }) { session ->
                SubagentRow(
                    host = host,
                    hostState = hostState,
                    session = session,
                    swarmMember = swarmMembers[session.id],
                    modifier = Modifier
                        .clickable {
                            onDismiss()
                            onNavigate(AppRoute.Session(SessionRef(host.id, session.id)))
                        }
                        .padding(horizontal = 20.dp, vertical = 9.dp),
                )
            }
        }
        HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp, modifier = Modifier.padding(top = 6.dp))
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .toggleable(value = showFinished, role = Role.Switch, onValueChange = app::setShowFinishedSubAgents)
                .padding(horizontal = 20.dp, vertical = 14.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(
                text = KettuStrings.t("Show finished sub-agents"),
                style = KettuType.body.copy(fontSize = 15.sp),
                color = colors.ink,
                modifier = Modifier.weight(1f),
            )
            KettuSwitch(
                checked = showFinished,
                onCheckedChange = app::setShowFinishedSubAgents,
                modifier = Modifier.clearAndSetSemantics {},
            )
        }
    }
}
