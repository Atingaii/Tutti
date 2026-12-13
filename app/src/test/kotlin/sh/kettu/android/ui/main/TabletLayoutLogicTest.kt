package cn.sparkon.tutti.ui.main

import androidx.compose.ui.input.key.Key
import androidx.compose.ui.unit.dp
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.SessionPanelKind
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.ui.bots.BotPanelSection

class TabletLayoutLogicTest {

    @Test
    fun `resolveTabletLayoutMode matches Compact, Medium, and Wide boundary widths`() {
        assertEquals(TabletLayoutMode.Compact, resolveTabletLayoutMode(599.dp))
        assertEquals(TabletLayoutMode.Medium, resolveTabletLayoutMode(600.dp))
        assertEquals(TabletLayoutMode.Medium, resolveTabletLayoutMode(800.dp))
        assertEquals(TabletLayoutMode.Medium, resolveTabletLayoutMode(1039.dp))
        assertEquals(TabletLayoutMode.Wide, resolveTabletLayoutMode(1040.dp))
        assertEquals(TabletLayoutMode.Wide, resolveTabletLayoutMode(1280.dp))

        assertEquals(TABLET_SIDEBAR_WIDTH, resolveTabletSidebarWidth(showingYou = false))
        assertEquals(TABLET_YOU_SIDEBAR_WIDTH, resolveTabletSidebarWidth(showingYou = true))

        assertTrue(shouldDockTabletColumn3(TabletLayoutMode.Wide, isFullScreenArtifact = false))
        assertFalse(shouldDockTabletColumn3(TabletLayoutMode.Wide, isFullScreenArtifact = true))
        assertFalse(shouldDockTabletColumn3(TabletLayoutMode.Medium, isFullScreenArtifact = false))
    }

    @Test
    fun `TabletWorkbenchState manages panel navigation, sidebar modes, and context switches`() {
        val state = TabletWorkbenchState()
        assertFalse(state.isOpen)
        assertTrue(state.isSidebarVisible(TabletLayoutMode.Wide))
        assertFalse(state.isSidebarVisible(TabletLayoutMode.Medium))

        state.toggleSidebar(TabletLayoutMode.Medium)
        assertTrue(state.isSidebarVisible(TabletLayoutMode.Medium))
        state.closeSidebarIfMedium(TabletLayoutMode.Medium)
        assertFalse(state.isSidebarVisible(TabletLayoutMode.Medium))

        state.open(SessionPanelKind.Changes)
        assertTrue(state.isOpen)
        assertEquals(SessionPanelKind.Changes, state.selectedPanel)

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
}
