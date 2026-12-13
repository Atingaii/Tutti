package cn.sparkon.tutti.ui.workbench

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.board.BoardPanelScreen
import cn.sparkon.tutti.ui.board.ModelRequestsPanelScreen
import cn.sparkon.tutti.ui.board.SubSessionsPanelScreen
import cn.sparkon.tutti.ui.changes.ChangesPanelScreen
import cn.sparkon.tutti.ui.files.FilesPanelScreen
import cn.sparkon.tutti.ui.live.BrowserLiveScreen
import cn.sparkon.tutti.ui.live.ComputerLiveScreen
import cn.sparkon.tutti.ui.live.SurfaceInitialFocus
import cn.sparkon.tutti.ui.live.SurfacesPanelScreen
import cn.sparkon.tutti.ui.plugins.PluginPanelScreen
import cn.sparkon.tutti.ui.swarm.SwarmPanelScreen

// ============================================================================
// Reusable Tablet 3rd-Column Workbench Pane (D1 / `TabletWorkbench.swift`)
// ============================================================================

/**
 * Reusable Tablet 3rd-column Workbench container exported for Integration.
 *
 * Shows the 13-tile Workbench grid + session actions when [selectedPanel] is null,
 * and swaps inline to any selected panel (`Files`, `Changes`, `Terminal`, `Browser`,
 * `Devices`, `Computer`, `Board`, `Sub-sessions`, `Requests`, `Artifacts`, `Swarm`,
 * or native `PluginPanel`) with a `< Workbench` return bar.
 */
@Composable
fun SessionWorkbenchPane(
    app: AppModel,
    host: HostModel,
    sessionRef: SessionRef?,
    projectPath: String,
    title: String,
    initialPanel: WorkbenchPanel? = null,
    summary: WorkbenchLiveSummary? = null,
    onSelectAction: (WorkbenchSessionAction) -> Unit,
    onNavigate: (AppRoute) -> Unit,
    onOpenPluginSettings: ((pluginId: String) -> Unit)? = null,
    onClosePane: (() -> Unit)? = null,
    showGridHeader: Boolean = true,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    var activePanel by remember(host.id, sessionRef, projectPath, initialPanel) {
        mutableStateOf(initialPanel)
    }

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(colors.desk),
    ) {
        val current = activePanel
        if (current == null) {
            SessionWorkbenchContent(
                app = app,
                host = host,
                sessionRef = sessionRef,
                title = title,
                summary = summary,
                showHeader = showGridHeader,
                onSelectPanel = { activePanel = it },
                onSelectAction = onSelectAction,
                onOpenMarketplace = { onNavigate(AppRoute.Marketplace(host.id)) },
                onClose = onClosePane,
                modifier = Modifier.fillMaxSize(),
            )
        } else {
            // Compact `< Workbench` return bar at the top of the Tablet 3rd column
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.card)
                    .padding(horizontal = 10.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Row(
                    modifier = Modifier
                        .clip(RoundedCornerShape(8.dp))
                        .clickable { activePanel = null }
                        .padding(horizontal = 6.dp, vertical = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Back, size = 16.dp, tint = colors.control)
                    Text(
                        text = KettuStrings.t("Workbench"),
                        style = KettuType.buttonSmall.copy(fontWeight = FontWeight.Medium),
                        color = colors.control,
                    )
                }
                Text(
                    text = workbenchPanelTitle(current),
                    style = KettuType.rowTitle.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
            }
            HorizontalDivider(thickness = 0.5.dp, color = colors.line)

            Box(modifier = Modifier.weight(1f).fillMaxWidth()) {
                val returnToGrid: () -> Unit = { activePanel = null }
                when (current) {
                    WorkbenchPanel.Files -> FilesPanelScreen(
                        app = app,
                        host = host,
                        projectPath = projectPath,
                        onBack = returnToGrid,
                        onNavigate = onNavigate,
                        sessionRef = sessionRef,
                    )
                    WorkbenchPanel.Changes -> ChangesPanelScreen(
                        app = app,
                        host = host,
                        projectPath = projectPath,
                        onBack = returnToGrid,
                        onNavigate = onNavigate,
                        sessionRef = sessionRef,
                    )
                    WorkbenchPanel.Terminal -> if (sessionRef != null) {
                        SurfacesPanelScreen(
                            app = app,
                            host = host,
                            sessionRef = sessionRef,
                            onBack = returnToGrid,
                            initialFocus = SurfaceInitialFocus.Terminal,
                            embedded = true,
                        )
                    }
                    WorkbenchPanel.Devices -> if (sessionRef != null) {
                        SurfacesPanelScreen(
                            app = app,
                            host = host,
                            sessionRef = sessionRef,
                            onBack = returnToGrid,
                            initialFocus = SurfaceInitialFocus.Device,
                            embedded = true,
                        )
                    }
                    WorkbenchPanel.Browser -> if (sessionRef != null) {
                        BrowserLiveScreen(
                            app = app,
                            host = host,
                            sessionRef = sessionRef,
                            onBack = returnToGrid,
                            embedded = true,
                        )
                    }
                    WorkbenchPanel.Computer -> if (sessionRef != null) {
                        ComputerLiveScreen(
                            app = app,
                            host = host,
                            sessionRef = sessionRef,
                            onBack = returnToGrid,
                            embedded = true,
                        )
                    }
                    WorkbenchPanel.Board -> if (sessionRef != null) {
                        BoardPanelScreen(
                            app = app,
                            host = host,
                            sessionRef = sessionRef,
                            onBack = returnToGrid,
                            onNavigate = onNavigate,
                        )
                    }
                    WorkbenchPanel.SubSessions -> if (sessionRef != null) {
                        SubSessionsPanelScreen(
                            app = app,
                            host = host,
                            sessionRef = sessionRef,
                            onBack = returnToGrid,
                            onNavigate = onNavigate,
                        )
                    }
                    WorkbenchPanel.Requests -> if (sessionRef != null) {
                        ModelRequestsPanelScreen(
                            app = app,
                            host = host,
                            sessionRef = sessionRef,
                            onBack = returnToGrid,
                        )
                    }
                    WorkbenchPanel.Artifacts -> if (sessionRef != null) {
                        SessionWorkbenchArtifactsPane(
                            app = app,
                            host = host,
                            sessionRef = sessionRef,
                            projectPath = projectPath,
                            onBack = returnToGrid,
                            onNavigate = onNavigate,
                            embedded = true,
                        )
                    }
                    WorkbenchPanel.Swarm -> if (sessionRef != null) {
                        SwarmPanelScreen(
                            app = app,
                            host = host,
                            sessionRef = sessionRef,
                            onBack = returnToGrid,
                            onNavigate = onNavigate,
                            embedded = true,
                        )
                    }
                    is WorkbenchPanel.PluginPanel -> PluginPanelScreen(
                        app = app,
                        host = host,
                        panelId = current.panelId,
                        onBack = returnToGrid,
                        sessionRef = sessionRef,
                        projectPath = projectPath,
                        onOpenPluginSettings = onOpenPluginSettings,
                        onRemovedFromWorkbench = returnToGrid,
                        embedded = true,
                    )
                }
            }
        }
    }
}

private fun workbenchPanelTitle(panel: WorkbenchPanel): String = when (panel) {
    WorkbenchPanel.Swarm -> KettuStrings.t("Swarm")
    WorkbenchPanel.Files -> KettuStrings.t("Files")
    WorkbenchPanel.Changes -> KettuStrings.t("Changes")
    WorkbenchPanel.Terminal -> KettuStrings.t("Terminal")
    WorkbenchPanel.Browser -> KettuStrings.t("Browser")
    WorkbenchPanel.Devices -> KettuStrings.t("Devices")
    WorkbenchPanel.Computer -> KettuStrings.t("Computer")
    WorkbenchPanel.Board -> KettuStrings.t("Board")
    WorkbenchPanel.SubSessions -> KettuStrings.t("Sub-sessions")
    WorkbenchPanel.Requests -> KettuStrings.t("Requests")
    WorkbenchPanel.Artifacts -> KettuStrings.t("Artifacts")
    is WorkbenchPanel.PluginPanel -> panel.panelId.viewId
}
