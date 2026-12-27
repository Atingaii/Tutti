package cn.sparkon.tutti.ui.main

import androidx.compose.ui.input.key.Key
import androidx.compose.ui.unit.dp
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.AppSection
import cn.sparkon.tutti.app.NewSessionTarget
import cn.sparkon.tutti.app.SessionPanelKind
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.app.YouSubPage
import cn.sparkon.tutti.theme.DarkKettuColors
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.LightKettuColors
import cn.sparkon.tutti.ui.bots.BotPanelSection
import cn.sparkon.tutti.ui.common.PHONE_TOP_BAR_HEIGHT_DP
import cn.sparkon.tutti.ui.workbench.WorkbenchPanel
import cn.sparkon.tutti.ui.workbench.toSessionPanelKind
import sh.kettu.kit.model.PluginPanelId

class TabletLayoutLogicTest {

    @Test
    fun `resolveTabletLayoutMode matches Compact, Medium, Docked, and Wide boundary widths`() {
        assertEquals(TabletLayoutMode.Compact, resolveTabletLayoutMode(599.dp))
        assertEquals(TabletLayoutMode.Medium, resolveTabletLayoutMode(600.dp))
        assertEquals(TabletLayoutMode.Medium, resolveTabletLayoutMode(749.dp))
        assertEquals(TabletLayoutMode.Medium, resolveTabletLayoutMode(819.dp))
        assertEquals(TabletLayoutMode.Docked, resolveTabletLayoutMode(820.dp))
        assertEquals(TabletLayoutMode.Docked, resolveTabletLayoutMode(900.dp))
        assertEquals(TabletLayoutMode.Docked, resolveTabletLayoutMode(1099.dp))
        assertEquals(TabletLayoutMode.Wide, resolveTabletLayoutMode(1100.dp))
        assertEquals(TabletLayoutMode.Wide, resolveTabletLayoutMode(1280.dp))

        assertFalse(canDockTwoColumns(TabletLayoutMode.Compact))
        assertFalse(canDockTwoColumns(TabletLayoutMode.Medium))
        assertTrue(canDockTwoColumns(TabletLayoutMode.Docked))
        assertTrue(canDockTwoColumns(TabletLayoutMode.Wide))
        assertFalse(canDockThreeColumns(TabletLayoutMode.Docked))
        assertTrue(canDockThreeColumns(TabletLayoutMode.Wide))

        assertEquals(TABLET_COMPACT_SIDEBAR_WIDTH, resolveTabletSidebarWidth(900.dp, showingYou = false))
        assertEquals(TABLET_SIDEBAR_WIDTH, resolveTabletSidebarWidth(1280.dp, showingYou = false))
        assertEquals(TABLET_COMPACT_YOU_SIDEBAR_WIDTH, resolveTabletSidebarWidth(900.dp, showingYou = true))
        assertEquals(TABLET_YOU_SIDEBAR_WIDTH, resolveTabletSidebarWidth(1280.dp, showingYou = true))

        assertEquals(TABLET_COMPACT_WORKBENCH_WIDTH, resolveDockedColumn3Width(TabletLayoutMode.Docked))
        assertEquals(TABLET_WORKBENCH_WIDTH, resolveDockedColumn3Width(TabletLayoutMode.Wide))

        assertTrue(shouldDockTabletColumn3(TabletLayoutMode.Wide, isFullScreenArtifact = false))
        assertTrue(shouldDockTabletColumn3(TabletLayoutMode.Docked, isFullScreenArtifact = false))
        assertFalse(shouldDockTabletColumn3(TabletLayoutMode.Wide, isFullScreenArtifact = true))
        assertFalse(shouldDockTabletColumn3(TabletLayoutMode.Medium, isFullScreenArtifact = false))

        assertEquals(TABLET_SIDEBAR_WIDTH, resolveMediumSidebarWidth(749.dp, showingYou = false))
        assertEquals(TABLET_SIDEBAR_WIDTH, resolveMediumSidebarWidth(600.dp, showingYou = false))
        assertEquals(280.dp, resolveMediumSidebarWidth(340.dp, showingYou = false))
        assertEquals(TABLET_WORKBENCH_WIDTH, resolveFloatingColumn3Width(749.dp))
        assertEquals(TABLET_WORKBENCH_WIDTH, resolveFloatingColumn3Width(600.dp))
        assertEquals(372.dp, resolveFloatingColumn3Width(400.dp))
    }

    @Test
    fun `single-sidebar docking, 2-column yield, primary detail routing, and sidebar toggle cover all tiers`() {
        // Medium (600..<820dp, unfolded foldables & narrow splits): never docks Column 1, renders every
        // primary section directly at root, and always exposes the top-leading drawer toggle.
        for (section in AppSection.entries) {
            assertFalse(
                shouldDockTabletSidebar(
                    mode = TabletLayoutMode.Medium,
                    sidebarOpenWide = true,
                    column3DockedOpen = false,
                ),
            )
            assertTrue(
                shouldShowPrimaryInDetail(
                    hasDetailRoute = false,
                    showsDockedSidebar = false,
                    selectedSection = section,
                ),
            )
        }
        assertTrue(shouldShowTabletSidebarToggle(TabletLayoutMode.Medium))
        assertFalse(shouldShowTabletSidebarToggle(TabletLayoutMode.Medium, isFullScreenArtifact = true))
        assertFalse(shouldShowTabletSidebarToggle(TabletLayoutMode.Compact))

        // Docked (820..<1100dp): docks unified sidebar across all sections, yielding cleanly when Column 3 opens.
        assertTrue(
            shouldDockTabletSidebar(
                mode = TabletLayoutMode.Docked,
                sidebarOpenWide = true,
                column3DockedOpen = false,
            ),
        )
        assertFalse(
            shouldDockTabletSidebar(
                mode = TabletLayoutMode.Docked,
                sidebarOpenWide = true,
                column3DockedOpen = true,
            ),
        )
        assertTrue(shouldShowTabletSidebarToggle(TabletLayoutMode.Docked))

        // Wide (>= 1100dp): keeps unified sidebar docked simultaneously alongside docked Column 3.
        assertTrue(
            shouldDockTabletSidebar(
                mode = TabletLayoutMode.Wide,
                sidebarOpenWide = true,
                column3DockedOpen = true,
            ),
        )
        assertFalse(
            shouldDockTabletSidebar(
                mode = TabletLayoutMode.Wide,
                sidebarOpenWide = true,
                column3DockedOpen = false,
                isFullScreenArtifact = true,
            ),
        )
        // Sessions root shows empty detail state when docked, and falls back to Home when collapsed.
        assertFalse(
            shouldShowPrimaryInDetail(
                hasDetailRoute = false,
                showsDockedSidebar = true,
                selectedSection = AppSection.Sessions,
            ),
        )
        assertTrue(
            shouldShowPrimaryInDetail(
                hasDetailRoute = false,
                showsDockedSidebar = false,
                selectedSection = AppSection.Sessions,
            ),
        )
        // Non-Sessions sections render directly in Column 2 even while the unified sidebar stays docked.
        for (section in listOf(AppSection.Artifacts, AppSection.Routines, AppSection.Usage)) {
            assertTrue(
                shouldShowPrimaryInDetail(
                    hasDetailRoute = false,
                    showsDockedSidebar = true,
                    selectedSection = section,
                ),
            )
        }
    }

    @Test
    fun `resolveTabletSidebarNavigationStack replaces session roots while preserving modal and You bases`() {
        val s1 = AppRoute.Session(SessionRef("h1", "s1"))
        val s2 = AppRoute.Session(SessionRef("h1", "s2"))
        val newSession = AppRoute.NewSession(NewSessionTarget(hostId = "h1"))

        assertEquals(
            listOf(s2),
            resolveTabletSidebarNavigationStack(listOf(s1), s2, sidebarShowsYou = false),
        )
        assertEquals(
            listOf(s1, newSession),
            resolveTabletSidebarNavigationStack(listOf(s1), newSession, sidebarShowsYou = false),
        )
        assertEquals(
            listOf(s1, AppRoute.You),
            resolveTabletSidebarNavigationStack(listOf(s1), AppRoute.You, sidebarShowsYou = false),
        )

        val appearance = AppRoute.YouPage(YouSubPage.Appearance)
        val notifications = AppRoute.YouPage(YouSubPage.Notifications)
        assertEquals(
            listOf(s1, AppRoute.You, appearance),
            resolveTabletSidebarNavigationStack(listOf(s1, AppRoute.You), appearance, sidebarShowsYou = true),
        )
        assertEquals(
            listOf(s1, AppRoute.You, notifications),
            resolveTabletSidebarNavigationStack(
                listOf(s1, AppRoute.You, appearance),
                notifications,
                sidebarShowsYou = true,
            ),
        )
    }

    @Test
    fun `TabletWorkbenchState manages panel navigation, 2-column yield, sidebar modes, and context switches`() {
        val state = TabletWorkbenchState()
        assertFalse(state.isOpen)
        assertTrue(state.isSidebarVisible(TabletLayoutMode.Wide))
        assertTrue(state.isSidebarVisible(TabletLayoutMode.Docked))
        assertFalse(state.isSidebarVisible(TabletLayoutMode.Medium))

        state.toggleSidebar(TabletLayoutMode.Medium)
        assertTrue(state.isSidebarVisible(TabletLayoutMode.Medium))
        state.closeSidebarIfMedium(TabletLayoutMode.Medium)
        assertFalse(state.isSidebarVisible(TabletLayoutMode.Medium))

        state.open(SessionPanelKind.Changes)
        assertTrue(state.isOpen)
        assertEquals(SessionPanelKind.Changes, state.selectedPanel)
        // Docked 2-column yield: opening Column 3 hides sidebar; toggling sidebar back closes Column 3.
        assertFalse(state.isSidebarVisible(TabletLayoutMode.Docked, hasColumn3Context = true))
        state.toggleSidebar(TabletLayoutMode.Docked, hasColumn3Context = true)
        assertFalse(state.isOpen)
        assertTrue(state.isSidebarVisible(TabletLayoutMode.Docked, hasColumn3Context = true))

        state.open(SessionPanelKind.Changes)
        state.backToGrid()
        assertTrue(state.isOpen)
        assertNull(state.selectedPanel)

        // Switching to a different session resets selectedPanel back to the Workbench grid.
        state.open(SessionPanelKind.Terminal)
        val s1 = TabletColumn3Context.Session(SessionRef("h1", "s1"), "One")
        val s2 = TabletColumn3Context.Session(SessionRef("h1", "s2"), "Two")
        state.onContextChanged(s1, s2)
        assertTrue(state.isOpen)
        assertNull(state.selectedPanel)

        // Selecting an Overview detail opens Column 3 and stores the selection; leaving Overview clears it.
        state.selectOverviewDetail("h1", "p1")
        assertEquals(TabletOverviewSelection("h1", "p1"), state.overviewDetail)
        state.onContextChanged(TabletColumn3Context.Overview, TabletColumn3Context.Bot("h1", "b1", "Dev"))
        assertNull(state.overviewDetail)
        assertEquals(BotPanelSection.Tasks, state.selectedBotTab)

        // Switching to None closes Column 3 cleanly.
        state.selectedBotTab = BotPanelSection.Memory
        state.onContextChanged(TabletColumn3Context.Bot("h1", "b1", "Dev"), TabletColumn3Context.None)
        assertFalse(state.isOpen)
        assertNull(state.selectedPanel)
    }

    @Test
    fun `matchTabletKeyStroke resolves Android Ctrl, Shift, Alt chords and gates digit keys on text input`() {
        assertEquals(
            TabletShortcutAction.NewSession,
            matchTabletKeyStroke(Key.N, isCtrl = true, isShift = false, isAlt = false),
        )
        assertEquals(
            TabletShortcutAction.GoBack,
            matchTabletKeyStroke(Key.DirectionLeft, isCtrl = false, isShift = false, isAlt = true),
        )
        assertEquals(
            TabletShortcutAction.ToggleHelp,
            matchTabletKeyStroke(Key.Slash, isCtrl = true, isShift = false, isAlt = false),
        )
        assertEquals(
            TabletShortcutAction.PreviousSession,
            matchTabletKeyStroke(Key.LeftBracket, isCtrl = true, isShift = true, isAlt = false),
        )
        assertEquals(
            TabletShortcutAction.NextSession,
            matchTabletKeyStroke(Key.RightBracket, isCtrl = true, isShift = true, isAlt = false),
        )
        assertEquals(
            TabletShortcutAction.ToggleTerminal,
            matchTabletKeyStroke(Key.Grave, isCtrl = true, isShift = false, isAlt = false),
        )
        assertEquals(
            TabletShortcutAction.NewTerminal,
            matchTabletKeyStroke(Key.Grave, isCtrl = true, isShift = true, isAlt = false),
        )
        assertEquals(
            TabletShortcutAction.StopActiveSession,
            matchTabletKeyStroke(Key.Escape, isCtrl = false, isShift = false, isAlt = false),
        )
        assertEquals(
            TabletShortcutAction.AnswerRequest(3),
            matchTabletKeyStroke(Key.Three, isCtrl = false, isShift = false, isAlt = false, textInputActive = false),
        )
        assertNull(
            matchTabletKeyStroke(Key.Three, isCtrl = false, isShift = false, isAlt = false, textInputActive = true),
        )
        assertNull(
            matchTabletKeyStroke(Key.Escape, isCtrl = false, isShift = false, isAlt = false, textInputActive = true),
        )
        // With Ctrl it is a shortcut in a text field too.
        assertEquals(
            TabletShortcutAction.FocusComposer,
            matchTabletKeyStroke(Key.L, isCtrl = true, isShift = false, isAlt = false, textInputActive = true),
        )
    }

    @Test
    fun `a digit is only taken when a request on screen uses it`() {
        val digit = TabletShortcutAction.AnswerRequest(2)
        assertFalse(dispatchTabletShortcut(digit, TabletKeyboardShortcutHandlers()))

        val answered = mutableListOf<Int>()
        val withRequest = TabletKeyboardShortcutHandlers(answerRequest = { it <= 3 && answered.add(it) })
        assertTrue(dispatchTabletShortcut(digit, withRequest))
        assertFalse(dispatchTabletShortcut(TabletShortcutAction.AnswerRequest(4), withRequest))
        assertEquals(listOf(2), answered)
        assertTrue(dispatchTabletShortcut(TabletShortcutAction.NewSession, TabletKeyboardShortcutHandlers()))
    }

    @Test
    fun `filterTabletShortcuts filters by category and search query`() {
        val all = filterTabletShortcuts(query = "", selectedCategory = null, labelResolver = { it })
        assertEquals(4, all.size)

        val terminalOnly = filterTabletShortcuts(
            query = "",
            selectedCategory = TabletShortcutCategory.Terminal,
            labelResolver = { it },
        )
        assertEquals(setOf(TabletShortcutCategory.Terminal), terminalOnly.keys)
        assertEquals(3, terminalOnly[TabletShortcutCategory.Terminal]?.size)

        val byKey = filterTabletShortcuts(query = "ctrl+k", selectedCategory = null, labelResolver = { it })
        assertEquals(1, byKey[TabletShortcutCategory.General]?.size)
        assertEquals("Search", byKey[TabletShortcutCategory.General]?.first()?.labelKey)
    }

    @Test
    fun `TabletWorkbenchState manages plugin panels alongside built-in panels and clears on navigation`() {
        val state = TabletWorkbenchState()
        val pluginId = PluginPanelId(pluginId = "linear", viewId = "issues")

        assertFalse(state.hasSelectedPanel)
        state.open(SessionPanelKind.Swarm)
        state.toggleSwarmMaximized()
        assertTrue(state.isSwarmMaximized)

        // Opening a plugin panel supersedes the built-in panel and exits Swarm maximize mode.
        state.openPluginPanel(pluginId)
        assertTrue(state.isOpen)
        assertTrue(state.hasSelectedPanel)
        assertNull(state.selectedPanel)
        assertEquals(pluginId, state.selectedPluginPanel)
        assertFalse(state.isSwarmMaximized)

        // Opening a built-in panel clears the active plugin panel.
        state.open(SessionPanelKind.Files)
        assertEquals(SessionPanelKind.Files, state.selectedPanel)
        assertNull(state.selectedPluginPanel)

        // Returning to grid clears both panel slots.
        state.openPluginPanel(pluginId)
        state.backToGrid()
        assertTrue(state.isOpen)
        assertFalse(state.hasSelectedPanel)
        assertNull(state.selectedPluginPanel)

        // Switching sessions resets plugin panel drill-in back to the Workbench grid.
        state.openPluginPanel(pluginId)
        val s1 = TabletColumn3Context.Session(SessionRef("h1", "s1"), "One")
        val s2 = TabletColumn3Context.Session(SessionRef("h1", "s2"), "Two")
        state.onContextChanged(s1, s2)
        assertTrue(state.isOpen)
        assertNull(state.selectedPluginPanel)

        // Switching to None closes Column 3 and clears plugin panel state.
        state.openPluginPanel(pluginId)
        state.onContextChanged(s2, TabletColumn3Context.None)
        assertFalse(state.isOpen)
        assertNull(state.selectedPluginPanel)
    }

    @Test
    fun `WorkbenchPanel toSessionPanelKind maps every built-in panel and leaves plugin panels null`() {
        assertEquals(SessionPanelKind.Swarm, WorkbenchPanel.Swarm.toSessionPanelKind())
        assertEquals(SessionPanelKind.Files, WorkbenchPanel.Files.toSessionPanelKind())
        assertEquals(SessionPanelKind.Changes, WorkbenchPanel.Changes.toSessionPanelKind())
        assertEquals(SessionPanelKind.Terminal, WorkbenchPanel.Terminal.toSessionPanelKind())
        assertEquals(SessionPanelKind.Browser, WorkbenchPanel.Browser.toSessionPanelKind())
        assertEquals(SessionPanelKind.Devices, WorkbenchPanel.Devices.toSessionPanelKind())
        assertEquals(SessionPanelKind.Computer, WorkbenchPanel.Computer.toSessionPanelKind())
        assertEquals(SessionPanelKind.Board, WorkbenchPanel.Board.toSessionPanelKind())
        assertEquals(SessionPanelKind.SubSessions, WorkbenchPanel.SubSessions.toSessionPanelKind())
        assertEquals(SessionPanelKind.Requests, WorkbenchPanel.Requests.toSessionPanelKind())
        assertEquals(SessionPanelKind.Artifacts, WorkbenchPanel.Artifacts.toSessionPanelKind())
        assertNull(WorkbenchPanel.PluginPanel(PluginPanelId("linear", "issues")).toSessionPanelKind())
    }

    @Test
    fun `TabletWorkbenchHeaderSlot guards clears by owner key across panel switches`() {
        val slot = TabletWorkbenchHeaderSlot()
        val ownerA = Any()
        val ownerB = Any()

        val contribA = TabletWorkbenchHeaderContribution(ownerKey = ownerA, subtitle = "Repo A")
        val contribB = TabletWorkbenchHeaderContribution(ownerKey = ownerB, subtitle = "Repo B")

        slot.publish(contribA)
        assertEquals(contribA, slot.contribution)

        // Panel B publishes before Panel A's DisposableEffect.onDispose runs: A must not clear B.
        slot.publish(contribB)
        slot.clear(ownerA)
        assertEquals(contribB, slot.contribution)

        // Matching owner clears cleanly.
        slot.clear(ownerB)
        assertNull(slot.contribution)
    }

    @Test
    fun `resolveTabletWorkbenchHeaderModel enforces single-layer header contract and 2-action cap`() {
        fun fakeAction(id: String) = TabletWorkbenchHeaderAction(
            id = id,
            icon = KettuIcon.Refresh,
            contentDescription = id,
            onClick = {},
        )

        val threeActions = listOf(fakeAction("a1"), fakeAction("a2"), fakeAction("a3"))
        val sessionCtx = TabletColumn3Context.Session(ref = SessionRef("h1", "s1"), title = "Refactor layout")

        // Grid state ignores any lingering panel contribution and hides the drill-in back button.
        val gridModel = resolveTabletWorkbenchHeaderModel(
            context = sessionCtx,
            selectedPanel = null,
            selectedPluginPanel = null,
            hasOverviewDetail = false,
            floating = false,
            contribution = TabletWorkbenchHeaderContribution(
                ownerKey = "stale",
                title = "Stale Panel",
                subtitle = "Stale Subtitle",
                actions = threeActions,
            ),
            workbenchLabel = "Workbench",
            botFallbackLabel = "Bot",
            detailsLabel = "Details",
            panelTitleResolver = { it.name },
        )
        assertEquals("Workbench", gridModel.title)
        assertEquals("Refactor layout", gridModel.subtitle)
        assertFalse(gridModel.showBackButton)
        assertFalse(gridModel.acceptsContribution)
        assertFalse(gridModel.showSwarmExpand)
        assertTrue(gridModel.visibleActions.isEmpty())

        // Drilled-in built-in panel shows `<` back icon, panel title + contribution subtitle, and caps actions at 2.
        val filesModel = resolveTabletWorkbenchHeaderModel(
            context = sessionCtx,
            selectedPanel = SessionPanelKind.Files,
            selectedPluginPanel = null,
            hasOverviewDetail = false,
            floating = false,
            contribution = TabletWorkbenchHeaderContribution(
                ownerKey = "files",
                subtitle = "android",
                actions = threeActions,
            ),
            workbenchLabel = "Workbench",
            botFallbackLabel = "Bot",
            detailsLabel = "Details",
            panelTitleResolver = { it.name },
        )
        assertEquals("Files", filesModel.title)
        assertEquals("android", filesModel.subtitle)
        assertTrue(filesModel.showBackButton)
        assertTrue(filesModel.acceptsContribution)
        assertFalse(filesModel.showSwarmExpand)
        assertEquals(listOf("a1", "a2"), filesModel.visibleActions.map { it.id })

        // Swarm exposes expand button only when docked (not floating).
        val dockedSwarm = resolveTabletWorkbenchHeaderModel(
            context = sessionCtx,
            selectedPanel = SessionPanelKind.Swarm,
            selectedPluginPanel = null,
            hasOverviewDetail = false,
            floating = false,
            contribution = TabletWorkbenchHeaderContribution(ownerKey = "swarm", subtitle = "Release Swarm"),
            workbenchLabel = "Workbench",
            botFallbackLabel = "Bot",
            detailsLabel = "Details",
            panelTitleResolver = { it.name },
        )
        assertTrue(dockedSwarm.showSwarmExpand)
        assertEquals("Release Swarm", dockedSwarm.subtitle)

        val floatingSwarm = resolveTabletWorkbenchHeaderModel(
            context = sessionCtx,
            selectedPanel = SessionPanelKind.Swarm,
            selectedPluginPanel = null,
            hasOverviewDetail = false,
            floating = true,
            contribution = null,
            workbenchLabel = "Workbench",
            botFallbackLabel = "Bot",
            detailsLabel = "Details",
            panelTitleResolver = { it.name },
        )
        assertFalse(floatingSwarm.showSwarmExpand)

        // Plugin panel falls back to viewId and honors dynamic nested title overrides + 2-action cap.
        val pluginId = PluginPanelId("linear", "issues")
        val pluginFallback = resolveTabletWorkbenchHeaderModel(
            context = sessionCtx,
            selectedPanel = null,
            selectedPluginPanel = pluginId,
            hasOverviewDetail = false,
            floating = false,
            contribution = null,
            workbenchLabel = "Workbench",
            botFallbackLabel = "Bot",
            detailsLabel = "Details",
            panelTitleResolver = { it.name },
        )
        assertEquals("issues", pluginFallback.title)
        assertTrue(pluginFallback.showBackButton)

        val pluginNested = resolveTabletWorkbenchHeaderModel(
            context = sessionCtx,
            selectedPanel = null,
            selectedPluginPanel = pluginId,
            hasOverviewDetail = false,
            floating = false,
            contribution = TabletWorkbenchHeaderContribution(
                ownerKey = "plugin",
                title = "Issue #311",
                subtitle = "Linear",
                actions = threeActions,
            ),
            workbenchLabel = "Workbench",
            botFallbackLabel = "Bot",
            detailsLabel = "Details",
            panelTitleResolver = { it.name },
        )
        assertEquals("Issue #311", pluginNested.title)
        assertEquals("Linear", pluginNested.subtitle)
        assertEquals(2, pluginNested.visibleActions.size)

        // Bot column shows Bot name + host name subtitle (never redundant tab title) and at most 2 actions.
        val botCtx = TabletColumn3Context.Bot(hostId = "h1", botId = "b1", name = "DevBot", hostName = "Mac Studio")
        val botInitial = resolveTabletWorkbenchHeaderModel(
            context = botCtx,
            selectedPanel = null,
            selectedPluginPanel = null,
            hasOverviewDetail = false,
            floating = false,
            contribution = null,
            workbenchLabel = "Workbench",
            botFallbackLabel = "Bot",
            detailsLabel = "Details",
            panelTitleResolver = { it.name },
        )
        assertEquals("DevBot", botInitial.title)
        assertEquals("Mac Studio", botInitial.subtitle)
        assertFalse(botInitial.showBackButton)
        assertTrue(botInitial.acceptsContribution)

        val botLive = resolveTabletWorkbenchHeaderModel(
            context = botCtx,
            selectedPanel = null,
            selectedPluginPanel = null,
            hasOverviewDetail = false,
            floating = false,
            contribution = TabletWorkbenchHeaderContribution(
                ownerKey = "bot",
                subtitle = "Mac Studio Pro",
                actions = threeActions,
            ),
            workbenchLabel = "Workbench",
            botFallbackLabel = "Bot",
            detailsLabel = "Details",
            panelTitleResolver = { it.name },
        )
        assertEquals("Mac Studio Pro", botLive.subtitle)
        assertEquals(2, botLive.visibleActions.size)

        // Overview placeholder ignores stale contributions; active detail accepts title + host subtitle.
        val overviewEmpty = resolveTabletWorkbenchHeaderModel(
            context = TabletColumn3Context.Overview,
            selectedPanel = null,
            selectedPluginPanel = null,
            hasOverviewDetail = false,
            floating = false,
            contribution = TabletWorkbenchHeaderContribution(ownerKey = "stale", title = "Stale", subtitle = "Host"),
            workbenchLabel = "Workbench",
            botFallbackLabel = "Bot",
            detailsLabel = "Details",
            panelTitleResolver = { it.name },
        )
        assertEquals("Details", overviewEmpty.title)
        assertNull(overviewEmpty.subtitle)
        assertFalse(overviewEmpty.acceptsContribution)

        val overviewDetail = resolveTabletWorkbenchHeaderModel(
            context = TabletColumn3Context.Overview,
            selectedPanel = null,
            selectedPluginPanel = null,
            hasOverviewDetail = true,
            floating = false,
            contribution = TabletWorkbenchHeaderContribution(
                ownerKey = "overview",
                title = "Session overview",
                subtitle = "Mac Studio",
            ),
            workbenchLabel = "Workbench",
            botFallbackLabel = "Bot",
            detailsLabel = "Details",
            panelTitleResolver = { it.name },
        )
        assertEquals("Session overview", overviewDetail.title)
        assertEquals("Mac Studio", overviewDetail.subtitle)
        assertFalse(overviewDetail.showBackButton)
        assertTrue(overviewDetail.acceptsContribution)
    }

    @Test
    fun `resolveTabletWorkbenchHeaderStyle aligns docked chrome with columns 1 and 2 while preserving floating cards`() {
        val docked = resolveTabletWorkbenchHeaderStyle(floating = false)
        assertEquals(PHONE_TOP_BAR_HEIGHT_DP, docked.heightDp)
        assertEquals(54, docked.heightDp)
        assertEquals(TabletWorkbenchHeaderSurfaceRole.App, docked.surfaceRole)
        assertEquals(TabletWorkbenchHeaderDividerRole.LineSubtle, docked.dividerRole)
        assertTrue(docked.applyTopSafeInset)
        assertEquals(LightKettuColors.app, docked.surfaceColor(LightKettuColors))
        assertEquals(DarkKettuColors.app, docked.surfaceColor(DarkKettuColors))
        assertNotEquals(DarkKettuColors.card, docked.surfaceColor(DarkKettuColors))
        assertEquals(LightKettuColors.lineSubtle, docked.dividerColor(LightKettuColors))
        assertEquals(DarkKettuColors.lineSubtle, docked.dividerColor(DarkKettuColors))

        val floating = resolveTabletWorkbenchHeaderStyle(floating = true)
        assertEquals(TABLET_WORKBENCH_FLOATING_HEADER_HEIGHT_DP, floating.heightDp)
        assertEquals(52, floating.heightDp)
        assertEquals(TabletWorkbenchHeaderSurfaceRole.Card, floating.surfaceRole)
        assertEquals(TabletWorkbenchHeaderDividerRole.Line, floating.dividerRole)
        assertFalse(floating.applyTopSafeInset)
        assertEquals(LightKettuColors.card, floating.surfaceColor(LightKettuColors))
        assertEquals(DarkKettuColors.card, floating.surfaceColor(DarkKettuColors))
        assertEquals(LightKettuColors.line, floating.dividerColor(LightKettuColors))
        assertEquals(DarkKettuColors.line, floating.dividerColor(DarkKettuColors))
    }
}
