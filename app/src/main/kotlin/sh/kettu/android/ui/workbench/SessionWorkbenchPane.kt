package cn.sparkon.tutti.ui.workbench

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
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
import cn.sparkon.tutti.ui.board.BoardPanelScreen
import cn.sparkon.tutti.ui.board.ModelRequestsPanelScreen
import cn.sparkon.tutti.ui.board.SubSessionsPanelScreen
import cn.sparkon.tutti.ui.changes.ChangesPanelScreen
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.consumeTopSafeInsets
import cn.sparkon.tutti.ui.files.FilesPanelScreen
import cn.sparkon.tutti.ui.live.BrowserLiveScreen
import cn.sparkon.tutti.ui.live.ComputerLiveScreen
import cn.sparkon.tutti.ui.live.SurfaceInitialFocus
import cn.sparkon.tutti.ui.live.SurfacesPanelScreen
import cn.sparkon.tutti.ui.main.LocalTabletDetailHasBack
import cn.sparkon.tutti.ui.main.LocalTabletSidebarDocked
import cn.sparkon.tutti.ui.main.LocalTabletSidebarOpen
import cn.sparkon.tutti.ui.main.LocalTabletSidebarToggle
import cn.sparkon.tutti.ui.main.LocalTabletWorkbenchHeaderSlot
import cn.sparkon.tutti.ui.main.TABLET_WORKBENCH_HEADER_MAX_ACTIONS
import cn.sparkon.tutti.ui.main.TabletWorkbenchHeaderSlot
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
            val headerSlot = remember(current) { TabletWorkbenchHeaderSlot() }
            val contribution = headerSlot.contribution
            val resolvedTitle = contribution?.title?.takeIf { it.isNotBlank() } ?: workbenchPanelTitle(current)
            val resolvedSubtitle = contribution?.subtitle?.takeIf { it.isNotBlank() }
            val visibleActions = contribution?.actions.orEmpty().take(TABLET_WORKBENCH_HEADER_MAX_ACTIONS)

            // Single-layer drill-in header matching TabletWorkbenchHeader contract: pure `<` icon,
            // left-aligned title/subtitle, and up to 2 declarative trailing actions.
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.card)
                    .height(52.dp)
                    .padding(start = 8.dp, end = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(34.dp)
                        .clip(CircleShape)
                        .semantics {
                            role = Role.Button
                            contentDescription = KettuStrings.t("Back")
                        }
                        .clickable {
                            val backOverride = contribution?.onBackOverride
                            if (backOverride != null) {
                                backOverride()
                            } else {
                                activePanel = null
                            }
                        },
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.Back, size = 18.dp, tint = colors.ink)
                }
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(1.dp),
                ) {
                    Text(
                        text = resolvedTitle,
                        style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (!resolvedSubtitle.isNullOrBlank()) {
                        Text(
                            text = resolvedSubtitle,
                            style = KettuType.facts.copy(fontSize = 12.sp),
                            color = colors.ink3,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                visibleActions.forEach { action ->
                    key(action.id) {
                        Box {
                            Box(
                                modifier = Modifier
                                    .size(34.dp)
                                    .clip(CircleShape)
                                    .semantics {
                                        role = Role.Button
                                        contentDescription = action.contentDescription
                                    }
                                    .clickable(enabled = action.enabled, onClick = action.onClick),
                                contentAlignment = Alignment.Center,
                            ) {
                                if (action.loading) {
                                    DotMatrix(size = 14.dp, color = colors.fox, animated = true)
                                } else {
                                    KettuIconView(
                                        icon = action.icon,
                                        size = 18.dp,
                                        tint = if (action.enabled) colors.ink2 else colors.faint,
                                    )
                                }
                            }
                            action.menuContent?.invoke()
                        }
                    }
                }
            }
            HorizontalDivider(thickness = 0.5.dp, color = colors.line)

            CompositionLocalProvider(
                LocalTabletSidebarToggle provides null,
                LocalTabletSidebarOpen provides false,
                LocalTabletSidebarDocked provides false,
                LocalTabletDetailHasBack provides false,
                LocalTabletWorkbenchHeaderSlot provides headerSlot,
            ) {
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .fillMaxWidth()
                        .consumeTopSafeInsets(),
                ) {
                    val returnToGrid: () -> Unit = { activePanel = null }
                    when (current) {
                        WorkbenchPanel.Files -> FilesPanelScreen(
                            app = app,
                            host = host,
                            projectPath = projectPath,
                            onBack = returnToGrid,
                            onNavigate = onNavigate,
                            sessionRef = sessionRef,
                            embedded = true,
                        )
                        WorkbenchPanel.Changes -> ChangesPanelScreen(
                            app = app,
                            host = host,
                            projectPath = projectPath,
                            onBack = returnToGrid,
                            onNavigate = onNavigate,
                            sessionRef = sessionRef,
                            embedded = true,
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
                                embedded = true,
                            )
                        }
                        WorkbenchPanel.SubSessions -> if (sessionRef != null) {
                            SubSessionsPanelScreen(
                                app = app,
                                host = host,
                                sessionRef = sessionRef,
                                onBack = returnToGrid,
                                onNavigate = onNavigate,
                                embedded = true,
                            )
                        }
                        WorkbenchPanel.Requests -> if (sessionRef != null) {
                            ModelRequestsPanelScreen(
                                app = app,
                                host = host,
                                sessionRef = sessionRef,
                                onBack = returnToGrid,
                                embedded = true,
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
